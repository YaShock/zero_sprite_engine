package gen

// Masonry (2026-12-25, the user: "create the stone wall parts from real 'stone' sub-objects and align them properly to
// each other"): walls laid from one unit, the stone, a solid of its own. Nothing here knows of houses: give it faces
// (a wall's, a skirt's, a pillar's four), their holes and corners, and it lays them.
//
//   stone_shape    the unit: a rounded, uneven block that fills a box (a superellipsoid cut into facets: `round` 2 a
//                  pebble, 3-4 a field stone, 10 a dressed block)
//   masonry_lay    a ring of faces in courses: the corners first (one block each, seen from both sides, its long arm on
//                  the one and the other face in turn), then each course between them, its joints off those below, a
//                  stone here and there two courses high or two thin ones on each other; one long stone over each hole
//
// The stones' joints follow shared, slightly slanting lines, so neighbours fit. They stand on a bed (the wall itself, or a
// box behind them) that shows between them as the mortar. Same numbers, same wall.

import sh "../shape"
import "core:math"
import "core:math/linalg"

Masonry :: struct {
	kind:      string, // "boulders" (boulders.odin) or "courses" (masonry_lay)
	stone:     [2]f32, // a stone's mean length and height, m
	vary:      f32, // how much both vary (a share)
	joint:     f32, // m between stones
	out:       [2]f32, // m: how far the stones stand out of the bed, least and most
	round:     f32, // the stones' shape (above)
	uneven:    f32, // 0..1: how much their faces and joints wander
	corner:    [2]f32, // a corner stone's long arm, least and most, m
	chink:     f32, // boulders: a gap with room for a stone of this radius (m) gets one (0: mortar only)
	least:     f32, // boulders, m: no stone smaller across, but for those that fill a gap (chink)
	thick:     f32, // m: how deep the corner stones go into the wall (less than the wall's thickness)
	materials: []string, // the stones', one drawn for each
	mortar:    string, // the bed's
	fill:      f32, // boulders, m: how thick the mortar lies over the bed, between the stones (they move out by half of it)
}

// A face to lay: from o (at y = 0, on the bed's surface) along `along` (level), `out` its outward normal
Masonry_Face :: struct {
	o, along, out: [3]f32,
	length:        f32,
	corner:        [2]int, // at its start and end: the number of a corner of masonry_lay's, -1: none
	holes:         [dynamic][4]f32, // u0, u1, y0, y1
}

// A corner where two faces meet: at (on both beds), the outward normals of the two
Masonry_Corner :: struct {
	at, na, nb: [3]f32,
}

@(private)
rnd :: proc(k: ^u32) -> f32 {
	k^ += 1
	return f32(sh.pcg(k^ * 0x9e3779b9)) / 4294967296.0
}
@(private)
rnd_in :: proc(k: ^u32, lo, hi: f32) -> f32 {return lo + (hi - lo) * rnd(k)}

// One stone in the box center ± half (its axes turn's columns). hidden: the sides (-x, +x, -y, +y, -z, +z) no one sees: left
// square there. face: the sides that are its faces (domed). slant: how its ends (-x, +x) and beds (-y, +y) lean, as tangents.
stone_shape :: proc(
	center, half: [3]f32,
	turn: matrix[3, 3]f32,
	round, uneven: f32,
	hidden, face: [6]bool,
	slant: [4]f32,
	material: int,
	k: ^u32,
	allocator := context.allocator,
) -> sh.Shape {
	planes := make([dynamic][4]f32, 0, 32, allocator)
	q := round / (round - 1)
	support :: proc(half, d: [3]f32, q: f32) -> f32 { 	// how far the superellipsoid reaches along d
		return math.pow(
			math.pow(abs(half.x * d.x), q) +
			math.pow(abs(half.y * d.y), q) +
			math.pow(abs(half.z * d.z), q),
			1 / q,
		)
	}
	for sx in -1 ..= 1 do for sy in -1 ..= 1 do for sz in -1 ..= 1 {
		s := [3]f32{f32(sx), f32(sy), f32(sz)}
		n := abs(sx) + abs(sy) + abs(sz)
		if n == 0 do continue
		unseen := false
		for c, a in ([3]int{sx, sy, sz}) do if c != 0 && hidden[2 * a + (1 if c > 0 else 0)] do unseen = true
		if n > 1 && unseen do continue
		if n == 1 { 	// the six sides
			d, a := s, 0 if sx != 0 else 1 if sy != 0 else 2
			side := 2 * a + (1 if s[a] > 0 else 0)
			if side < 2 do d.y = slant[side]
			else if side < 4 do d.x = slant[side]
			else if face[side] do d += {rnd_in(k, -0.09, 0.09), rnd_in(k, -0.09, 0.09), 0} * uneven
			d = linalg.normalize(d)
			append(&planes, [4]f32{d.x, d.y, d.z, half[a] * abs(d[a])})
			continue
		}
		d := linalg.normalize(s / half) // the edges and corners, rounded
		d = linalg.normalize(d + {rnd_in(k, -0.2, 0.2), rnd_in(k, -0.2, 0.2), rnd_in(k, -0.2, 0.2)} * uneven)
		append(&planes, [4]f32{d.x, d.y, d.z, support(half, d, q) * (1 - 0.1 * uneven * rnd(k))})
	}
	for f, side in face { 	// each face domed: four shallow facets
		if !f do continue
		a := side / 2
		for i in 0 ..< 4 {
			b := (a + 1 + i / 2) % 3
			t: [3]f32
			t[a] = 1 if side % 2 == 1 else -1
			t[b] = rnd_in(k, 0.3, 0.6) * (1 if i % 2 == 0 else -1)
			d := linalg.normalize(t / half)
			d = linalg.normalize(
				d + {rnd_in(k, -0.1, 0.1), rnd_in(k, -0.1, 0.1), rnd_in(k, -0.1, 0.1)} * uneven,
			)
			append(
				&planes,
				[4]f32{d.x, d.y, d.z, support(half, d, q) * (1 - 0.05 * uneven * rnd(k))},
			)
		}
	}
	size := half
	size.x += half.y * max(abs(slant[0]), abs(slant[1]))
	size.y += half.x * max(abs(slant[2]), abs(slant[3]))
	return {
		kind = .Convex,
		material = material,
		core = material,
		center = center,
		size = size + 1e-3,
		turn = turn,
		planes = planes[:],
		relief = true,
	}
}

// Lays the faces from y0 to y1 (one ring: their corners share their stones). materials: the numbers of m.materials.
masonry_lay :: proc(
	out: ^[dynamic]sh.Shape,
	m: Masonry,
	materials: []int,
	faces: []Masonry_Face,
	corners: []Masonry_Corner,
	y0, y1: f32,
	seed: u32,
	allocator := context.allocator,
) {
	k := sh.pcg(seed + 1)
	up := [3]f32{0, 1, 0}
	gap := m.joint / 2
	// the courses' lines: their heights vary, the nearest ones moved to the holes' sills and heads
	n := max(1, int(math.round((y1 - y0) / m.stone.y)))
	line := make([]f32, n + 1, context.temp_allocator)
	fixed := make([]bool, n + 1, context.temp_allocator)
	for i in 1 ..= n do line[i] = line[i - 1] + 1 + rnd_in(&k, -m.vary, m.vary)
	for &y in line do y = y0 + y / line[n] * (y1 - y0) if n > 0 else y0
	line[n] = y1
	fixed[0], fixed[n] = true, true
	for f in faces do for h in f.holes do for y in h.zw {
		if y < y0 + 0.14 || y > y1 - 0.14 do continue // (a door sill low in the first course: no line of its own)
		best := -1
		for i in 1 ..< n do if !fixed[i] && (best < 0 || abs(line[i] - y) < abs(line[best] - y)) do best = i
		done := false
		for i in 0 ..= n do if fixed[i] && abs(line[i] - y) < 0.05 do done = true
		if best >= 0 && !done do line[best], fixed[best] = y, true
	}
	for i in 1 ..< n do if !fixed[i] { 	// the others between them again
		a, b := i - 1, i + 1
		for !fixed[b] do b += 1
		if line[i] < line[a] + 0.09 || line[i] > line[b] - 0.09 do line[i] = line[a] + (line[b] - line[a]) / f32(b - a)
	}
	// the corners: each course one stone, its arms along the two faces (the course's hole there for the rest)
	arms := make([][2]f32, len(corners) * n, context.temp_allocator)
	for c, ci in corners {
		odd := int(rnd(&k) * 2)
		for i in 0 ..< n {
			long := rnd_in(&k, m.corner.x, m.corner.y)
			on_a := (i + odd) % 2 == 0 // its long arm runs along face a (which lies against -nb)
			a := [2]f32{long, m.thick} if on_a else {m.thick, long}
			arms[ci * n + i] = a
			ha, hb := rnd_in(&k, m.out.x, m.out.y), rnd_in(&k, m.out.x, m.out.y)
			// its axes: na, up and nb, right-handed
			ax, az := c.na, c.nb
			lo := [3]f32{-a.y, line[i] + gap, -a.x}
			hi := [3]f32{ha, line[i + 1] - gap, hb}
			if linalg.dot(linalg.cross(ax, up), az) < 0 {
				ax, az = az, ax
				lo.x, lo.z = lo.z, lo.x
				hi.x, hi.z = hi.z, hi.x
			}
			arm_x := lo.x < -m.thick - 1e-3 // (the far end of its long arm is a joint, its other inner side unseen)
			if arm_x do lo.x += gap
			else do lo.z += gap
			mid, half := (lo + hi) / 2, (hi - lo) / 2
			turn := matrix[3, 3]f32{
				ax.x, 0, az.x,
				ax.y, 1, az.y,
				ax.z, 0, az.z,
			}
			append(
				out,
				stone_shape(
					c.at + ax * mid.x + up * mid.y + az * mid.z,
					half,
					turn,
					m.round + 1.2,
					m.uneven * 0.8,
					{!arm_x, false, false, false, arm_x, false},
					{false, true, false, false, false, true},
					{},
					materials[int(rnd(&k) * f32(len(materials))) % len(materials)],
					&k,
					allocator,
				),
			)
		}
	}
	// the faces, course by course
	for f, fi in faces {
		right := linalg.cross(up, f.out)
		way := linalg.dot(right, f.along) // +1 or -1
		turn := matrix[3, 3]f32{
			right.x, 0, f.out.x,
			right.y, 1, f.out.y,
			right.z, 0, f.out.z,
		}
		wave := rnd(&k) * 100
		bed :: proc(
			m: Masonry,
			line: []f32,
			fixed: []bool,
			i: int,
			u, wave: f32,
		) -> (
			y, slope: f32,
		) { 	// a course's line: it wanders a little
			if fixed[i] do return line[i], 0
			amp, w := 0.05 * m.uneven * m.stone.y, wave + f32(i) * 2.4
			return line[i] + amp * math.sin(u * 2.1 + w), amp * 2.1 * math.cos(u * 2.1 + w)
		}
		put :: proc(
			out: ^[dynamic]sh.Shape,
			m: Masonry,
			materials: []int,
			f: Masonry_Face,
			turn: matrix[3, 3]f32,
			way: f32,
			u0, u1, y0, y1: f32,
			slant: [4]f32,
			k: ^u32,
			allocator := context.allocator,
		) {
			gap := m.joint / 2
			a, b := u0 + gap, u1 - gap
			c, d := y0 + gap, y1 - gap
			if b - a < 0.05 || d - c < 0.04 do return
			high := rnd_in(k, m.out.x, m.out.y)
			back := min(m.thick, 0.06) // (into the bed)
			half := [3]f32{(b - a) / 2, (d - c) / 2, (high + back) / 2}
			mid :=
				f.o + f.along * ((a + b) / 2) + {0, (c + d) / 2, 0} + f.out * ((high - back) / 2)
			s := slant if way > 0 else {slant[1], slant[0], -slant[2], -slant[3]}
			if way < 0 do s[0], s[1] = s[0], s[1]
			append(
				out,
				stone_shape(
					mid,
					half,
					turn,
					m.round,
					m.uneven,
					{false, false, false, false, true, false},
					{false, false, false, false, false, true},
					s,
					materials[int(rnd(k) * f32(len(materials))) % len(materials)],
					k,
					allocator,
				),
			)
		}
		below := make([dynamic]f32, context.temp_allocator) // the joints under this course
		tall := make([dynamic][2]f32, context.temp_allocator) // where stones of the course below stand into this one
		for i in 0 ..< n {
			joints := make([dynamic]f32, context.temp_allocator)
			next := make([dynamic][2]f32, context.temp_allocator)
			ym := (line[i] + line[i + 1]) / 2
			lo, hi := f32(0), f.length
			for c, e in f.corner do if c >= 0 {
				a := arms[c * n + i]
				arm := a.x if linalg.dot(corners[c].na, f.out) > 0.5 else a.y
				if e == 0 do lo = arm
				else do hi = f.length - arm
			}
			// the stretches free of holes
			cuts := make([dynamic][2]f32, context.temp_allocator)
			for h in f.holes do if h.z < ym && h.w > ym do append(&cuts, h.xy)
			for t in tall do append(&cuts, t)
			for a in 1 ..< len(cuts) do for b := a; b > 0 && cuts[b].x < cuts[b - 1].x; b -= 1 do cuts[b], cuts[b - 1] = cuts[b - 1], cuts[b]
			append(&cuts, [2]f32{hi, hi})
			u := lo
			for c in cuts {
				a, b := u, min(c.x, hi)
				u = max(u, c.y)
				if b - a < 0.06 do continue
				append(&joints, a, b)
				lean: f32
				x := a
				for x < b - 1e-3 {
					w := m.stone.x * (1 + rnd_in(&k, -m.vary, m.vary) * 1.4)
					w = clamp(w, 0.14, 0.9)
					for h in f.holes do if abs(h.w - line[i]) < 0.03 && x + w > h.x - 0.1 && x < h.y { 	// over a hole: one stone from side to side
						if x < h.x - 0.12 do w = max(h.x - 0.12 - x, 0.05)
						else do w = h.y + 0.12 - x
					}
					for j in below do if abs(x + w - j) < 0.07 do w += 0.09 // (its joint off those below)
					if b - (x + w) < 0.16 do w = b - x
					e := x + w
					mean := x + w / 2
					ya, sa := bed(m, line, fixed, i, mean, wave)
					yb, sb := bed(m, line, fixed, i + 1, mean, wave)
					lean1 := rnd_in(&k, -0.1, 0.1) * m.uneven if e < b - 1e-3 else 0
					slant := [4]f32{-lean, lean1, -sa, -sb} * {1, 1, -1, 1}
					slant = {-lean, lean1, sa, -sb}
					over := false
					for h in f.holes do if h.x < e + 0.02 && h.y > x - 0.02 && h.z < line[i + 1] + 0.05 && h.w > line[i] do over = true
					r := rnd(&k)
					if r < 0.12 && i + 2 <= n && w < 0.5 && w > 0.2 && !fixed[i + 1] && !over { 	// two courses high
						yc, sc := bed(m, line, fixed, i + 2, mean, wave)
						free := x > lo + 0.01 && e < hi - 0.01
						for h in f.holes do if h.x < e && h.y > x && h.z < yc && h.w > ya do free = false
						for cc, en in f.corner do if cc >= 0 {
							a2 := arms[cc * n + i + 1]
							arm := a2.x if linalg.dot(corners[cc].na, f.out) > 0.5 else a2.y
							if en == 0 && x < arm || en == 1 && e > f.length - arm do free = false
						}
						if free {
							put(
								out,
								m,
								materials,
								f,
								turn,
								way,
								x,
								e,
								ya,
								yc,
								{slant[0], slant[1], slant[2], -sc},
								&k,
								allocator,
							)
							append(&next, [2]f32{x, e})
							append(&joints, e)
							x, lean = e, lean1
							continue
						}
					}
					if r > 0.86 && yb - ya > 0.2 && w > 0.2 { 	// two thin ones
						t := ya + (yb - ya) * rnd_in(&k, 0.4, 0.6)
						put(
							out,
							m,
							materials,
							f,
							turn,
							way,
							x,
							e,
							ya,
							t,
							{slant[0], slant[1], slant[2], 0},
							&k,
							allocator,
						)
						put(
							out,
							m,
							materials,
							f,
							turn,
							way,
							x,
							e,
							t,
							yb,
							{slant[0], slant[1], 0, slant[3]},
							&k,
							allocator,
						)
					} else do put(
						out,
						m,
						materials,
						f,
						turn,
						way,
						x,
						e,
						ya,
						yb,
						slant,
						&k,
						allocator,
					)
					append(&joints, e)
					x, lean = e, lean1
				}
			}
			below, tall = joints, next
		}
	}
}
