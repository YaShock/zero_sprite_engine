package world

import eng ".."
import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"

// The eye's picture after exposure (2026-12-15, nme/LIGHT_CURVE.md, the design case): AgX Base
// forms the picture (the scene's range onto a display, the highlight shoulder, bright colours to
// white), then Wanat & Mantiuk 2014 retarget that picture from the scene's own brightness to the
// display's (night: brightness, contrast, colour as measured; by day close to identity).
//
// AgX: Sobotka's picture formation as Blender ships it (its OCIO config's view "AgX", = "AgX Base
// Rec.1886" on the sRGB display): linear Rec.709 to Linear FilmLight E-Gamut, log2 over -12.47393
// to +12.5260688, Blender's AgX_Base_sRGB.cube (57^3, tetrahedral; computed from its formula by the
// engine, src/engine/agx.odin, with this look), its Rec.1886 code values to display-linear (^2.4).
// Checked against Blender's own output of a Cycles render: within half an 8-bit level
// (2026-12-15). The "minimal AgX" fit (three.js, Godot) used first was 8-10 levels brighter: it is
// the older AgX and decodes with 2.2. eye_apply.slang reads the same LUT.
//
// W&M (ACM TOG 33(4), sec. 4.1.1): one tone curve T (log10 cd/m² of the source, log10 cd/m² on the
// display) minimising (G - Gt(l) - T'(l) G + Gt_display(T(l)))² + τ (l - T(l))² (Kulikowski 1976's
// contrast matching; G 0.4, τ 1e-4), T rising, within the display's black and white; saliency
// weights 1 (theirs for video). The source: the AgX picture on a display of the scene's own
// brightness (its mid grey at the scene's adapting luminance la), 1000:1 as the target. Thresholds:
// Wuerger et al. 2020's peak sensitivity, scaled as W&M's (0.4% at 100 cd/m²).
// The monitor: ZSE_WORLD_DISPLAY_NITS (default 100, BT.1886/BT.2035's SDR reference), black white/1000
// (ZSE_WORLD_DISPLAY_BLACK).
DISPLAY_NITS_DEFAULT :: 100
DISPLAY_CONTRAST :: 1000
CURVE_NODES :: 24
CURVE_G :: 0.4
CURVE_TAU :: 1e-4

Display_Curve :: struct {
	range: [4]f32, // x the night step's first log10 scene luminance, y its step, z the display's black, w its white (cd/m²)
	scale: [4]f32, // x: the photopic reference over the scene's level (LA_REF / la, at least 1); y: AgX's mid grey (display-relative)
	t:     [28]f32, // the night step's nodes (log10 of the factor on AgX's picture), CURVE_NODES + 1 used
}

display_white :: proc() -> (white, black: f32) {
	white = DISPLAY_NITS_DEFAULT
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_DISPLAY_NITS")); ok && v > 0 do white = v
	black = white / DISPLAY_CONTRAST
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_DISPLAY_BLACK")); ok && v > 0 do black = v
	return
}

AGX_LUT_N :: 57
// The user, 2026-12-15: AgX with contrast 1.25 and the white point 1.2 (the stops above mid grey
// x1.2, the noon white card ~230). ZSE_WORLD_AGX_LOOK names another: base (AgX Base, as ZSE_WORLD_EYE=agx, the
// Cycles check, Blender's own view, has it), c<contrast x 100>, with _w<white point> (c125: contrast
// 1.25 without the white point; c120 is Blender's "AgX - Medium High Contrast")
AGX_LOOK_DEFAULT :: "c125_w1.2"
// linear Rec.709 to Linear FilmLight E-Gamut (rows; the config's XYZ to E-Gamut times Rec.709 to XYZ)
AGX_IN :: matrix[3, 3]f32{
	0.559371130, 0.304783259, 0.135845563,
	0.076220705, 0.787971829, 0.135807478,
	0.065526697, 0.164546750, 0.769926534,
}
agx_lut: []f32 // r, g, b a node, red fastest (the .cube's order)

agx_lut_load :: proc() -> []f32 {
	if agx_lut != nil do return agx_lut
	look := eng.env("ZSE_WORLD_AGX_LOOK")
	if look == "" do look = "base" if eng.env("ZSE_WORLD_EYE") == "agx" else AGX_LOOK_DEFAULT
	contrast, white, ok := agx_look_parse(look)
	if !ok {
		fmt.eprintfln(
			"eye: ZSE_WORLD_AGX_LOOK=%s is not base, c<contrast x 100> or c<contrast x 100>_w<white point>",
			look,
		)
		os.exit(1)
	}
	fmt.printfln("eye: AgX contrast %g, white point %g", contrast, white)
	agx_lut = eng.agx_table_data({contrast, white})
	return agx_lut
}

// ZSE_WORLD_AGX_LOOK's names: base, c125 (contrast 1.25), c125_w1.2 (and the white point 1.2)
agx_look_parse :: proc(name: string) -> (contrast, white: f64, ok: bool) {
	if name == "base" do return 1, 1, true
	if !strings.has_prefix(name, "c") do return
	c, _, w := strings.partition(name[1:], "_w")
	percent := strconv.parse_f64(c) or_return
	white = 1
	if w != "" do white = strconv.parse_f64(w) or_return
	return percent / 100, white, percent > 0 && white > 0
}

// Blender's AgX Base: scene-referred linear Rec.709 (mid grey 0.18) to display-linear Rec.709
agx :: proc(c: [3]f32) -> [3]f32 {
	lut := agx_lut_load()
	N :: AGX_LUT_N
	e := AGX_IN * c
	t: [3]f32
	for k in 0 ..< 3 do t[k] = clamp((math.log2(max(e[k], 1e-30)) + 12.47393) / 25.0, 0, 1) * (N - 1)
	i0: [3]int
	f: [3]f32
	for k in 0 ..< 3 {
		i0[k] = min(int(t[k]), N - 2)
		f[k] = t[k] - f32(i0[k])
	}
	at :: proc(lut: []f32, r, g, b: int) -> [3]f32 {
		n := ((b * N + g) * N + r) * 3
		return {lut[n], lut[n + 1], lut[n + 2]}
	}
	// tetrahedral: from the corner (0,0,0) along the axes in order of their fractions to (1,1,1)
	o := [3]int{0, 1, 2}
	if f[o[0]] < f[o[1]] do o[0], o[1] = o[1], o[0]
	if f[o[1]] < f[o[2]] do o[1], o[2] = o[2], o[1]
	if f[o[0]] < f[o[1]] do o[0], o[1] = o[1], o[0]
	p := i0
	v := at(lut, p.x, p.y, p.z) * (1 - f[o[0]])
	p[o[0]] += 1
	v += at(lut, p.x, p.y, p.z) * (f[o[0]] - f[o[1]])
	p[o[1]] += 1
	v += at(lut, p.x, p.y, p.z) * (f[o[1]] - f[o[2]])
	p[o[2]] += 1
	v += at(lut, p.x, p.y, p.z) * f[o[2]]
	for k in 0 ..< 3 do v[k] = math.pow(clamp(v[k], 0, 1), 2.4)
	return v
}

// Contrast threshold (Michelson) for an eye adapted to luminance a (cd/m²)
contrast_threshold :: proc(a: f32) -> f32 {
	LOG_L :: [5]f32{-1.69897, -0.69897, 0.30103, 1.30103, 2.30103} // 0.02 .. 200 cd/m²
	LOG_S :: [5]f32{1.5967, 1.9495, 2.2767, 2.3703, 2.4098} // log10(Smax x 5.049)
	x := math.log10(max(a, 1e-12))
	s: f32
	ll, ls := LOG_L, LOG_S
	if x <= ll[0] {
		s = ls[0] + 0.3528 * (x - ll[0]) // below the data its lowest decade's slope
	} else if x >= ll[4] {
		s = ls[4] // Weber above
	} else {
		i := 0
		for x > ll[i + 1] do i += 1
		s = ls[i] + (ls[i + 1] - ls[i]) * (x - ll[i]) / (ll[i + 1] - ll[i])
	}
	return min(1 / math.pow(10, s), 0.99)
}

// The log contrast threshold at log10 luminance l for an eye adapted to it (W&M's La = L; 2026-12-17, the user:
// the scene side's floor, CURVE_EYE_DOWN 0.3 log under the adapting level, E3i's and unverified, removed)
@(private = "file")
log_threshold :: proc(l: f32) -> f32 {
	lum := math.pow(10, l)
	m := min(contrast_threshold(lum), 0.99)
	return 0.5 * math.log10((1 + m) / (1 - m))
}

// The photopic reference (cd/m²): where both measured models reach their top, Wuerger et al.'s
// sensitivities flat (Weber) from 200 cd/m² and W&M's saturation matched against a 200 cd/m²
// reference. A scene adapted at or above it shows as AgX's picture alone.
LA_REF :: 200

// W&M's tone curve (sec. 4.1.1) for source log10 luminances l0 + i d (cd/m², each seen adapted to
// itself) onto a display of white and black: the nodes, log10 cd/m² shown
@(private = "file")
wm_curve :: proc(l0, d, white, black: f32) -> (t: [CURVE_NODES + 1]f32) {
	N :: CURVE_NODES
	dmin, dmax := math.log10(black), math.log10(white)
	l, gs: [N + 1]f32
	for i in 0 ..= N {
		l[i] = l0 + f32(i) * d
		gs[i] = log_threshold(l[i])
	}
	cost :: proc(t, l, gs: ^[N + 1]f32, d: f32) -> f32 {
		f: f32
		for i in 0 ..< N {
			r := CURVE_G - gs[i] - (t[i + 1] - t[i]) / d * CURVE_G + log_threshold(t[i])
			f += r * r
		}
		for i in 0 ..= N do f += CURVE_TAU * (l[i] - t[i]) * (l[i] - t[i])
		return f * d
	}
	// start: the contrasts matched exactly, the curve placed as near the source as the display lets
	// it (τ's pull), squeezed if past the display's range
	for i in 0 ..< N do t[i + 1] = t[i] + d * max(0, 1 - (gs[i] - log_threshold(t[i])) / CURVE_G)
	if t[N] - t[0] > dmax - dmin do for i in 0 ..= N do t[i] = t[i] * (dmax - dmin) / (t[N] - t[0])
	shift := clamp(l[N] - t[N], dmin - t[0], dmax - t[N])
	for i in 0 ..= N do t[i] += shift
	// then gradient steps, kept rising and within the display, the step grown or halved by the cost
	f := cost(&t, &l, &gs, d)
	step: f32 = 0.05
	for _ in 0 ..< 4000 {
		gr: [N + 1]f32
		for i in 0 ..< N {
			gd := log_threshold(t[i])
			r := CURVE_G - gs[i] - (t[i + 1] - t[i]) / d * CURVE_G + gd
			dg := (log_threshold(t[i] + 1e-3) - gd) / 1e-3
			gr[i] += 2 * r * (CURVE_G / d + dg)
			gr[i + 1] -= 2 * r * CURVE_G / d
		}
		n: [N + 1]f32
		for i in 0 ..= N {
			n[i] = clamp(t[i] - step * d * (gr[i] - 2 * CURVE_TAU * (l[i] - t[i])), dmin, dmax)
			if i > 0 do n[i] = max(n[i], n[i - 1])
		}
		if fn := cost(&n, &l, &gs, d); fn < f {
			t, f = n, fn
			step *= 1.2
		} else {
			step *= 0.5
		}
		if step < 1e-7 do break
	}
	return
}

// The night step for a scene adapted to la cd/m² (2026-12-15, the user's option 1; LIGHT_CURVE.md):
// W&M's curve for the scene's real light (Tn) and for the same scene at the photopic reference (Td,
// every luminance times LA_REF / la), both over AgX's window round mid grey (-12.47 to +4.03 stops)
// onto the real display. The step: at each scene luminance AgX's picture times 10^(Tn - Td), what
// the eye loses at the scene's light against daylight on the same display (Td's own squeeze, the
// range onto the display, cancels: AgX owns that). Identity by day; kept rising (AgX's slope plus
// the step's never below 0)
display_curve :: proc(la, white, black: f32) -> (c: Display_Curve) {
	N :: CURVE_NODES
	mg := agx({0.18, 0.18, 0.18})
	mid := 0.2126 * mg.x + 0.7152 * mg.y + 0.0722 * mg.z // AgX's mid grey, display-relative
	g := math.log10(la)
	l0 := g + math.log10(f32(1) / 0.18) - 12.47393 * math.log10(f32(2))
	d := (16.5 * math.log10(f32(2))) / N
	shift := max(0, math.log10(f32(LA_REF)) - g)
	c.range = {l0, d, black, white}
	c.scale = {math.pow(10, shift), mid, 0, 0}
	if shift == 0 do return // photopic: AgX's picture as it is (the step's nodes 0)
	tn := wm_curve(l0, d, white, black)
	td := wm_curve(l0 + shift, d, white, black)
	prev: f32 = -1e30
	for i in 0 ..= N {
		v := math.pow(10, l0 + f32(i) * d - g) * 0.18 // the scene-referred grey AgX sees
		a := agx({v, v, v})
		la_ := math.log10(max(0.2126 * a.x + 0.7152 * a.y + 0.0722 * a.z, 1e-6))
		r := tn[i] - td[i]
		r = max(r, prev - la_) // kept rising
		c.t[i] = r
		prev = la_ + r
		if eng.env("ZSE_WORLD_CURVE_DEBUG") == "on" do fmt.printfln("wm %2d  scene %7.3f  night %7.3f  day %7.3f  AgX %7.3f  step %7.3f", i, l0 + f32(i) * d, tn[i], td[i], la_ + math.log10(white), r)
	}
	return
}

// The night step at scene luminance lum (cd/m²): the factor on AgX's picture
display_at :: proc(c: ^Display_Curve, lum: f32) -> f32 {
	x := clamp((math.log10(max(lum, 1e-12)) - c.range.x) / c.range.y, 0, CURVE_NODES)
	i := min(int(x), CURVE_NODES - 1)
	return math.pow(10, c.t[i] + (c.t[i + 1] - c.t[i]) * (x - f32(i)))
}
