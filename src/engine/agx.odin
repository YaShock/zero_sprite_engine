package engine

import "core:fmt"
import "core:hash"
import "core:math"
import "core:os"
import "core:thread"

// Blender's AgX as a table computed from its formula, the one place the tone map's curve
// (TONE_MAP_SHADER, agx_table) and the 3D world's eye (src/engine/world/display.odin, eye_apply.slang)
// come from. The formula is Eary Chow's AgX generator for Blender (github.com/EaryChow/AgX_LUT_Gen,
// AgXBasesRGB.py and AgXBaseRec2020.py, after Troy Sobotka's AgX), which wrote the
// AgX_Base_sRGB.cube that Blender's OCIO config reads; its looks follow that config ("AgX Log",
// GradingPrimaryTransform). Checked against the tables NME baked from Blender (the cube itself, and
// through Blender's OCIO for the look): within 2e-5 for AgX Base and 1.2e-4 for contrast 1.25
// and white 1.2, on every node.
//
// The table: AGX_NODES³ nodes, r, g, b each, red fastest (a .cube's order). Its input is linear
// FilmLight E-Gamut, log2 over -12.47393 to +12.5260688 (25 stops round mid grey 0.18:
// AGX_LOG_MIN, AGX_LOG_RANGE), read tetrahedrally; its output is the Rec.1886 code value of an
// sRGB display (display-linear = v^2.4).
AGX_NODES :: 57
AGX_LOG_MIN :: -12.47393
AGX_LOG_RANGE :: 12.5260688117 - AGX_LOG_MIN

// A look on AgX Base: Blender's contrast step (its contrast looks' GradingPrimaryTransform, log
// style, saturation 1, pivot -0.2, in "AgX Log"; contrast 1.2 is "AgX - Medium High Contrast") and
// a white point, the stops above mid grey times `white` before AgX (each E-Gamut channel's: full
// white comes at 1/white of the stops). {1, 1} is AgX Base as Blender ships it.
AgxLook :: struct {
	contrast: f64,
	white:    f64,
}

AGX_BASE :: AgxLook{1, 1}
// The 3D world's look and the tone map's (NME, 2026-12-15: the noon white card at about 230)
AGX_DEFAULT :: AgxLook{1.25, 1.2}

// The table of a look, allocated with `allocator`: read from the cache (the user's cache
// directory, zero_sprite_engine/agx), or baked and written there. The file's name is a hash of
// this file's source and the look, so a change to the formula bakes it again.
agx_table_data :: proc(look: AgxLook, allocator := context.allocator) -> []f32 {
	N :: AGX_NODES
	SOURCE :: #load("agx.odin")
	look := look
	a := hash.fnv64a(SOURCE)
	b := hash.fnv64a(([^]u8)(&look)[:size_of(look)], a)
	dir := fmt.tprintf("%s/zero_sprite_engine/agx", cache_base_dir())
	path := fmt.tprintf("%s/%016x%016x.bin", dir, a, b)
	if data, err := os.read_entire_file(path, context.temp_allocator);
	   err == nil && len(data) == N * N * N * 12 {
		table := make([]f32, N * N * N * 3, allocator)
		copy(([^]u8)(raw_data(table))[:len(data)], data)
		return table
	}
	table := agx_bake(look, allocator)
	if os.make_directory_all(dir) == nil || os.exists(dir) {
		part := fmt.tprintf("%s.%d.part", path, os.get_pid())
		if os.write_entire_file(part, ([^]u8)(raw_data(table))[:len(table) * 4]) == nil {
			_ = os.rename(part, path) // whole or not at all, if two programs bake at once
		}
	}
	return table
}

// The table of a look, allocated with `allocator`. It takes about 0.1 s of work (0.25 s in a
// debug build), spread over up to AGX_THREADS threads.
agx_bake :: proc(look: AgxLook, allocator := context.allocator) -> []f32 {
	N :: AGX_NODES
	m := agx_matrices()
	job := AgxJob {
		m    = &m,
		look = look,
		base = make([]f32, N * N * N * 3, allocator),
	}
	agx_run(&job, .Base)
	if look == AGX_BASE {
		return job.base
	}
	job.guard = make(
		[]f32,
		AGX_GUARD_NODES * AGX_GUARD_NODES * AGX_GUARD_NODES * 3,
		context.temp_allocator,
	)
	job.table = make([]f32, N * N * N * 3, allocator)
	agx_run(&job, .Guard)
	agx_run(&job, .Look)
	delete(job.base, allocator)
	return job.table
}

AGX_THREADS :: 8
// Blender applies the lower guard rail of "AgX Log" as a table of this many nodes a side
@(private = "file")
AGX_GUARD_NODES :: 37

@(private = "file")
AgxStage :: enum {
	Base, // AgX Base's table
	Guard, // the guard rail's table, for a look
	Look, // the look's table, from both
}

@(private = "file")
AgxJob :: struct {
	m:                  ^AgxMatrices,
	look:               AgxLook,
	stage:              AgxStage,
	base, guard, table: []f32,
	threads:            int,
}

// A stage over the table's blue axis, its slices dealt out to the threads in turn
@(private = "file")
agx_run :: proc(job: ^AgxJob, stage: AgxStage) {
	job.stage = stage
	job.threads = clamp(os.get_processor_core_count(), 1, AGX_THREADS)
	threads: [AGX_THREADS]^thread.Thread
	for t in 1 ..< job.threads {
		threads[t] = thread.create_and_start_with_poly_data2(job, t, agx_slice)
	}
	agx_slice(job, 0)
	for t in 1 ..< job.threads {
		thread.join(threads[t])
		thread.destroy(threads[t])
	}
}

@(private = "file")
agx_slice :: proc(job: ^AgxJob, slice: int) {
	n := AGX_GUARD_NODES if job.stage == .Guard else AGX_NODES
	m := job.m
	for b := slice; b < n; b += job.threads { 	// interleaved: the bright end costs more
		for g in 0 ..< n {
			for r in 0 ..< n {
				u := [3]f64{f64(r), f64(g), f64(b)} / f64(n - 1)
				v: [3]f64
				out: []f32
				switch job.stage {
				case .Base:
					v, out = agx_form(m, agx_log_decode(u)), job.base
				case .Guard:
					c :=
						m.rec2020_egamut *
						agx_guard_rec2020(m, m.egamut_rec2020 * agx_log_decode(u))
					v, out = agx_log_encode(c), job.guard
				case .Look:
					v, out = agx_look(job, u), job.table
				}
				i := ((b * n + g) * n + r) * 3
				out[i], out[i + 1], out[i + 2] = f32(v.r), f32(v.g), f32(v.b)
			}
		}
	}
}

// A look's node, as Blender's OCIO applies the look before the view: the white point on the
// E-Gamut stops, the light into "AgX Log" (the lower guard rail as Blender's table, Rec.2020, the
// inset, log2), the contrast round the pivot there, back out (without the guard rail), then AgX
// Base's table
@(private = "file")
agx_look :: proc(job: ^AgxJob, u: [3]f64) -> [3]f64 {
	PIVOT :: 0.5 + -0.2 * 0.5 // GradingPrimary's log pivot -0.2: mid grey in "AgX Log"
	m := job.m
	grey := math.log2(f64(0.18))
	w := u
	for k in 0 ..< 3 {
		l := w[k] * AGX_LOG_RANGE + AGX_LOG_MIN
		if l > grey do l = grey + job.look.white * (l - grey)
		w[k] = (l - AGX_LOG_MIN) / AGX_LOG_RANGE
	}
	c := m.egamut_rec2020 * agx_log_decode(agx_tetrahedral(job.guard, AGX_GUARD_NODES, w))
	x := agx_log_encode(m.inset * c)
	for k in 0 ..< 3 do x[k] = (x[k] - PIVOT) * job.look.contrast + PIVOT
	e := m.rec2020_egamut * (m.inset_inverse * agx_log_decode(x))
	return agx_tetrahedral(job.base, AGX_NODES, agx_log_encode(e))
}

@(private = "file")
Mat3 :: matrix[3, 3]f64

@(private = "file")
AgxMatrices :: struct {
	egamut_rec2020, rec2020_egamut, rec2020_rec709, rec709_rec2020: Mat3,
	inset, inset_inverse, outset:                                   Mat3,
	sigmoid_y, sigmoid_toe, sigmoid_shoulder:                       f64,
}

// The generator's matrices: E-Gamut and Rec.2020 through XYZ (its own numbers), the inset and
// outset made from Rec.2020's primaries rotated and pulled towards white (working_space.py);
// and the sigmoid's constants
@(private = "file")
agx_matrices :: proc() -> (m: AgxMatrices) {
	EGAMUT_XYZ :: matrix[3, 3]f64{
		0.7053968501, 0.1640413283, 0.08101774865,
		0.2801307241, 0.8202066415, -0.1003373656,
		-0.1037815116, -0.07290725703, 1.265746519,
	}
	XYZ_REC2020 :: matrix[3, 3]f64{
		1.7166634277958805, -0.3556733197301399, -0.2533680878902478,
		-0.6666738361988869, 1.6164557398246981, 0.0157682970961337,
		0.0176424817849772, -0.0427769763827532, 0.9422432810184308,
	}
	REC2020_XYZ :: matrix[3, 3]f64{
		0.6369535067850740, 0.1446191846692331, 0.1688558539228734,
		0.2626983389565560, 0.6780087657728165, 0.0592928952706273,
		0.0000000000000000, 0.0280731358475570, 1.0608272349505707,
	}
	XYZ_REC709 :: matrix[3, 3]f64{
		3.2410032329763587, -1.5373989694887855, -0.4986158819963629,
		-0.9692242522025164, 1.8759299836951759, 0.0415542263400847,
		0.0556394198519755, -0.2040112061239099, 1.0571489771875333,
	}
	m.egamut_rec2020 = XYZ_REC2020 * EGAMUT_XYZ
	m.rec2020_egamut = linalg_inverse(m.egamut_rec2020)
	m.rec2020_rec709 = XYZ_REC709 * REC2020_XYZ
	rec2020 := [3][2]f64{{0.708, 0.292}, {0.170, 0.797}, {0.131, 0.046}}
	rec709 := [3][2]f64{{0.64, 0.33}, {0.30, 0.60}, {0.15, 0.06}}
	rgb_xyz := primaries_matrix(rec2020)
	xyz_rgb := linalg_inverse(rgb_xyz)
	m.rec709_rec2020 = xyz_rgb * primaries_matrix(rec709) // the sRGB guard rail's luminance
	m.inset =
		xyz_rgb *
		working_space(
			rec2020,
			{2.13976149, -1.22827335, -3.05174246},
			{0.32965205, 0.28051336, 0.12475368},
		)
	m.inset_inverse = linalg_inverse(m.inset)
	m.sigmoid_y = math.pow(f64(0.18), 1 / 2.4)
	m.sigmoid_toe = -sigmoid_scale(1 - SIGMOID_X, 1 - m.sigmoid_y)
	m.sigmoid_shoulder = sigmoid_scale(SIGMOID_X, m.sigmoid_y)
	m.outset = linalg_inverse(
		xyz_rgb * working_space(rec2020, {0, 0, 0}, {0.32317438, 0.28325605, 0.0374326}),
	)
	return
}

@(private = "file")
D65 :: [2]f64{0.3127, 0.3290}

// RGB to XYZ of primaries' chromaticities with D65 white (colour's normalised primary matrix)
@(private = "file")
primaries_matrix :: proc(p: [3][2]f64) -> Mat3 {
	m: Mat3
	for i in 0 ..< 3 {
		m[0, i], m[1, i], m[2, i] = p[i].x, p[i].y, 1 - p[i].x - p[i].y
	}
	w := [3]f64{D65.x / D65.y, 1, (1 - D65.x - D65.y) / D65.y}
	s := linalg_inverse(m) * w
	for i in 0 ..< 3 {
		for j in 0 ..< 3 do m[j, i] *= s[i]
	}
	return m
}

// working_space.py's create_workingspace: each primary pushed out from white, turned by `rotate`
// degrees round it, met with the gamut's edge, then pulled `scale` of the way towards white
@(private = "file")
working_space :: proc(gamut: [3][2]f64, rotate, scale: [3]f64) -> Mat3 {
	moved: [3][2]f64
	for i in 0 ..< 3 {
		a := math.to_radians(rotate[i])
		d := 4 * (gamut[i] - D65)
		far :=
			D65 +
			[2]f64{math.cos(a) * d.x - math.sin(a) * d.y, math.sin(a) * d.x + math.cos(a) * d.y}
		hit := D65
		for k in 0 ..< 3 {
			// the segment far to white against the edge from gamut[k] to the next
			p, r := far, D65 - far
			q, s := gamut[k], gamut[(k + 1) % 3] - gamut[k]
			den := r.x * s.y - r.y * s.x
			if abs(den) < 1e-15 do continue
			t := ((q - p).x * s.y - (q - p).y * s.x) / den
			v := ((q - p).x * r.y - (q - p).y * r.x) / den
			if t >= -1e-12 && t <= 1 + 1e-12 && v >= -1e-12 && v <= 1 + 1e-12 do hit = p + t * r
		}
		moved[i] = D65 + (1 - scale[i]) * (hit - D65)
	}
	return primaries_matrix(moved)
}

@(private = "file")
linalg_inverse :: proc(m: Mat3) -> Mat3 {
	c: Mat3
	c[0, 0] = m[1, 1] * m[2, 2] - m[1, 2] * m[2, 1]
	c[0, 1] = m[0, 2] * m[2, 1] - m[0, 1] * m[2, 2]
	c[0, 2] = m[0, 1] * m[1, 2] - m[0, 2] * m[1, 1]
	c[1, 0] = m[1, 2] * m[2, 0] - m[1, 0] * m[2, 2]
	c[1, 1] = m[0, 0] * m[2, 2] - m[0, 2] * m[2, 0]
	c[1, 2] = m[0, 2] * m[1, 0] - m[0, 0] * m[1, 2]
	c[2, 0] = m[1, 0] * m[2, 1] - m[1, 1] * m[2, 0]
	c[2, 1] = m[0, 1] * m[2, 0] - m[0, 0] * m[2, 1]
	c[2, 2] = m[0, 0] * m[1, 1] - m[0, 1] * m[1, 0]
	det := m[0, 0] * c[0, 0] + m[0, 1] * c[1, 0] + m[0, 2] * c[2, 0]
	for i in 0 ..< 3 {
		for j in 0 ..< 3 do c[i, j] /= det
	}
	return c
}

// The table's log2 encoding, normalized: 0.18 · 2^(25u - 10) ↔ u
@(private = "file")
agx_log_decode :: proc(u: [3]f64) -> [3]f64 {
	return {
		math.pow(2, u.x * AGX_LOG_RANGE + AGX_LOG_MIN),
		math.pow(2, u.y * AGX_LOG_RANGE + AGX_LOG_MIN),
		math.pow(2, u.z * AGX_LOG_RANGE + AGX_LOG_MIN),
	}
}

@(private = "file")
agx_log_encode :: proc(c: [3]f64) -> [3]f64 {
	e: [3]f64
	for k in 0 ..< 3 do e[k] = (math.log2(max(c[k], 1e-300)) - AGX_LOG_MIN) / AGX_LOG_RANGE
	return e
}

// The luminance weights of the generator that made Blender's table (Rec.2020 under CIE 2015's
// functions and a black body at 6504 K; its later D65 weights differ by up to 0.08 on the table)
@(private = "file")
LUMA :: [3]f64{0.2658180370250449, 0.59846986045365, 0.1357121025213052}

// The lower guard rail in Rec.2020 (luminance_compenstation_bt2020.py): negatives offset away,
// the luminance brought back down to the original's, each counted with the opponent colour's
@(private = "file")
agx_guard_rec2020 :: proc(m: ^AgxMatrices, c: [3]f64) -> [3]f64 {
	luma :: proc(c: [3]f64) -> f64 {return c.r * LUMA.r + c.g * LUMA.g + c.b * LUMA.b}
	opposed :: proc(c: [3]f64) -> f64 {
		top := max(c.r, c.g, c.b)
		inv := [3]f64{top - c.r, top - c.g, top - c.b}
		return max(inv.r, inv.g, inv.b) - luma(inv) + luma(c)
	}
	y := opposed(c)
	o := c + max(-min(c.r, c.g, c.b), 0)
	y_new := opposed(o)
	return o * (y / y_new) if y_new > y else o
}

// The same in Rec.709 (luminance_compenstation_srgb.py): luminance counted in Rec.2020, the
// opponent's part faded in only for small luminances (its weight Y^0.08); no compensation where
// the luminance is negative (the generator's NaN)
@(private = "file")
agx_guard_rec709 :: proc(m: ^AgxMatrices, c: [3]f64) -> [3]f64 {
	luma :: proc(m: ^AgxMatrices, c: [3]f64) -> f64 {
		w := m.rec709_rec2020 * c
		return w.r * LUMA.r + w.g * LUMA.g + w.b * LUMA.b
	}
	compensated :: proc(m: ^AgxMatrices, c: [3]f64) -> (f64, bool) {
		y := luma(m, c)
		if y < 0 do return 0, false
		top := max(c.r, c.g, c.b)
		inv := [3]f64{top - c.r, top - c.g, top - c.b}
		opposed := max(inv.r, inv.g, inv.b) - luma(m, inv) + y
		return opposed + clamp(math.pow(y, 0.08), 0, 1) * (y - opposed), true
	}
	y, ok := compensated(m, c)
	o := c + max(-min(c.r, c.g, c.b), 0)
	y_new, ok_new := compensated(m, o)
	if !ok || !ok_new || y_new <= y do return o
	return o * (y / max(y_new, 1e-100))
}

// Jed Smith's tunable sigmoid as AgX uses it (sigmoid.py: no linear section's length, limits 0
// and 1): the pivot at -10 stops of the -10 to +6.5 range, mid grey's 2.4-encoded value out,
// slope 2.4, toe and shoulder powers 1.5; its scales come from agx_matrices
@(private = "file")
SIGMOID_LOW :: -10.0
@(private = "file")
SIGMOID_HIGH :: 6.5
@(private = "file")
SIGMOID_SLOPE :: 2.4
@(private = "file")
SIGMOID_POWER :: 1.5
@(private = "file")
SIGMOID_X :: -SIGMOID_LOW / (SIGMOID_HIGH - SIGMOID_LOW)

// The sigmoid's scale towards a limit (1, 1) from a transition point
@(private = "file")
sigmoid_scale :: proc(transition_x, transition_y: f64) -> f64 {
	a := math.pow(SIGMOID_SLOPE * (1 - transition_x), -SIGMOID_POWER)
	b := math.pow(SIGMOID_SLOPE * (1 - transition_x) / (1 - transition_y), SIGMOID_POWER) - 1
	return math.pow(a * b, -1 / SIGMOID_POWER)
}

@(private = "file")
agx_sigmoid :: proc(m: ^AgxMatrices, x: f64) -> f64 {
	if x == SIGMOID_X do return m.sigmoid_y
	s := m.sigmoid_toe if x < SIGMOID_X else m.sigmoid_shoulder
	z := SIGMOID_SLOPE * (x - SIGMOID_X) / s
	return s * z / math.pow(1 + math.pow(z, SIGMOID_POWER), 1 / SIGMOID_POWER) + m.sigmoid_y
}

@(private = "file")
rgb_to_hsv :: proc(c: [3]f64) -> [3]f64 {
	top, bottom := max(c.r, c.g, c.b), min(c.r, c.g, c.b)
	d := top - bottom
	s := d / top if top != 0 else 0
	if d == 0 do return {0, s, top}
	h: f64
	if top == c.r {
		h = (c.g - c.b) / d
	} else if top == c.g {
		h = 2 + (c.b - c.r) / d
	} else {
		h = 4 + (c.r - c.g) / d
	}
	h /= 6
	return {h - math.floor(h), s, top}
}

@(private = "file")
hsv_to_rgb :: proc(c: [3]f64) -> [3]f64 {
	h, s, v := c.x * 6, c.y, c.z
	i := int(math.floor(h)) %% 6
	f := h - math.floor(h)
	p, q, t := v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
	switch i {
	case 0:
		return {v, t, p}
	case 1:
		return {q, v, p}
	case 2:
		return {p, v, t}
	case 3:
		return {p, q, v}
	case 4:
		return {t, p, v}
	}
	return {v, p, q}
}

// AgX Base sRGB's formation of one node (AgXBasesRGB.py): E-Gamut light to Rec.2020, the guard
// rail, the inset, log2 over -10 to +6.5 stops, the sigmoid, back to light, 40% of the hue the
// inset gave kept, the outset, Rec.709, its guard rail, the 2.4 encoding, clipped
@(private = "file")
agx_form :: proc(m: ^AgxMatrices, egamut: [3]f64) -> [3]f64 {
	c := agx_guard_rec2020(m, m.egamut_rec2020 * egamut)
	c = m.inset * c
	before := rgb_to_hsv(c)
	for k in 0 ..< 3 {
		x := (math.log2(c[k] / 0.18) + 10) / 16.5
		y := agx_sigmoid(m, x)
		c[k] = math.pow(y, 2.4) if y >= 0 else 0
	}
	after := rgb_to_hsv(c)
	h := after.x
	if h - before.x > 0.5 {
		h -= 1
	} else if h - before.x < -0.5 {
		h += 1
	}
	h = before.x + 0.4 * (h - before.x)
	after.x = h - math.floor(h)
	c = m.outset * hsv_to_rgb(after)
	c = agx_guard_rec709(m, m.rec2020_rec709 * c)
	for k in 0 ..< 3 {
		v := math.pow(c[k], 1 / 2.4) if c[k] >= 0 else 0
		c[k] = clamp(v, 0, 1) if !math.is_nan(v) else 0 // the generator's NaN written as 0
	}
	return c
}

// A table's value at u (0..1 each), tetrahedrally, as OCIO reads a .cube
@(private = "file")
agx_tetrahedral :: proc(table: []f32, n: int, u: [3]f64) -> [3]f64 {
	p, f: [3]f64
	i: [3]int
	for k in 0 ..< 3 {
		p[k] = clamp(u[k], 0, 1) * f64(n - 1)
		i[k] = min(int(p[k]), n - 2)
		f[k] = p[k] - f64(i[k])
	}
	at :: proc(t: []f32, n: int, q: [3]int) -> [3]f64 {
		j := ((q.z * n + q.y) * n + q.x) * 3
		return {f64(t[j]), f64(t[j + 1]), f64(t[j + 2])}
	}
	o := [3]int{0, 1, 2}
	if f[o[0]] < f[o[1]] do o[0], o[1] = o[1], o[0]
	if f[o[1]] < f[o[2]] do o[1], o[2] = o[2], o[1]
	if f[o[0]] < f[o[1]] do o[0], o[1] = o[1], o[0]
	q := i
	v := at(table, n, q) * (1 - f[o[0]])
	q[o[0]] += 1
	v += at(table, n, q) * (f[o[0]] - f[o[1]])
	q[o[1]] += 1
	v += at(table, n, q) * (f[o[1]] - f[o[2]])
	q[o[2]] += 1
	v += at(table, n, q) * f[o[2]]
	return v
}
