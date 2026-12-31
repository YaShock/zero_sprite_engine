package gen

// Brickwork (2026-12-25, the user: "introduce a new sub-unit - brick"): chimney stacks laid from one unit, the brick, a plain
// box. Course by course: a ring of bricks round a core of mortar, the long runs taking the corners in turn, so joints lie off the
// last course's. "worn" makes them medieval (the user, after a photo of an old Flemish wall): long and half bricks in turn, no two the
// same size, faces askew, edges worn off so far that they dip under the mortar, which lies nearly flush: so no outline is straight.
// A stack is given by its size at some heights; between two it tapers, a small
// step a course. Bricks wholly inside the house are not laid. Same numbers, same stack.

import sh "../shape"
import "base:runtime"
import "core:math"
import "core:math/linalg"

Brickwork :: struct {
	brick:     [2]f32, // a brick's length and height, m (it is half as wide as long)
	joint:     f32, // m between bricks
	deep:      f32, // m: how far the mortar lies back
	uneven:    f32, // 0..1: how unevenly they lie
	worn:      f32, // 0: new bricks, boxes; to 1: medieval ones, solids of 10-13 planes
	materials: []string, // the bricks', one drawn for each
	mortar:    string,
	stacks:    []Brick_Stack,
	walls:     []Brick_Wall,
}

// A wall faced with bricks (2026-12-25, the square's block): plain boxes standing out of it, one brick deep, in running bond; the wall
// behind is their mortar. In metres along the ground storey's facade (from its lowest corner) and up from the ground
Brick_Wall :: struct {
	volume:    int,
	side:      string,
	rects:     [][4]f32, // what is faced: x0, x1, y0, y1 (a stepped gable: one a step)
	holes:     [][5]f32, // what is left free: x0, x1, y0, y1 and how much of its top is a round arch (0, or half its width)
	// its own unit, where it is not the house's brick (another colour, or squared blocks); left out: the brickwork's
	brick:     [2]f32,
	joint:     f32,
	deep:      f32,
	materials: []string,
	// an old wall of flat stones of all sizes instead of bricks (old_wall_lay)
	old:       f32, // how uneven its stones are, 0..1; 0: bricks
	rare:      []string, // a few odd stones' materials, besides `materials` (those in order, from the commonest tone to the darkest)
}

brick_wall_lay :: proc(
	out: ^[dynamic]sh.Shape,
	p: House_Params,
	b: Brickwork,
	w: Brick_Wall,
	materials: []int,
	seed: u32,
) {
	b := b
	if w.brick.x > 0 && w.brick.y > 0 do b.brick = w.brick
	if w.joint > 0 do b.joint = w.joint
	if w.deep > 0 do b.deep = w.deep
	f := facade_frame(storey_boxes(p.volumes[w.volume])[0], w.side)
	k := sh.pcg(seed + 1)
	long, high := b.brick.x + b.joint, b.brick.y + b.joint
	least := 0.2 * b.brick.x
	for r in w.rects {
		first, last := int(math.round(r[2] / high)), int(math.round(r[3] / high)) // (one grid for all, so the courses run on)
		for c in first ..< last {
			y0, y1 := f32(c) * high, f32(c + 1) * high - b.joint
			mid := (y0 + y1) / 2
			// the free stretches of this course
			free := make([dynamic][2]f32, context.temp_allocator)
			append(&free, [2]f32{r[0], r[1]})
			for h in w.holes {
				if mid < h[2] || mid > h[3] do continue
				a, z := h[0], h[1]
				if up := mid - (h[3] - h[4]); h[4] > 0 && up > 0 { 	// in its round top
					half := math.sqrt(max(h[4] * h[4] - up * up, 0)) * (z - a) / (2 * h[4])
					a, z = (a + z) / 2 - half, (a + z) / 2 + half
				}
				n := len(free)
				for i in 0 ..< n {
					s := free[i]
					if a >= s[1] || z <= s[0] do continue
					free[i] = {s[0], a}
					append(&free, [2]f32{z, s[1]})
				}
			}
			for s in free {
				if s[1] - s[0] < 0.03 do continue
				at := s[0]
				joint := (math.floor(s[0] / long) + 1) * long - (long / 2 if c % 2 != 0 else 0) // the next joint of the bond
				for joint < at + least do joint += long
				for at < s[1] - 0.01 {
					end := s[1] if joint > s[1] - least else joint
					x0, x1 := at, (end if end == s[1] else end - b.joint)
					depth := b.deep * (1 + 0.35 * b.uneven * rnd_in(&k, -1, 1))
					p0 := f.o + f.along * x0 - f.out * 0.02
					p1 := f.o + f.along * x1 + f.out * depth
					p0.y, p1.y = y0, y1
					q := box(
						linalg.min(p0, p1),
						linalg.max(p0, p1),
						materials[min(int(rnd(&k) * f32(len(materials))), len(materials) - 1)],
					)
					q.fine = true // (a centimetre proud: neither shadow nor bounced light would show it)
					append(out, q)
					at = end
					joint += long
				}
			}
		}
	}
}

// An old wall of flat squared stones (the user, 2026-12-26, after a photo of a shop's front): they fill the wall, big beside small, in courses that
// break off; their tones lie close together, the greys and the dark ones in groups; the mortar is a narrow uneven line of nearly the same tone. No
// outline is straight or round, none has a wedge. Between the openings a stretch of wall is halved until each part is a stone's size. One slab
// a stone; its soft clouds are its surface's (fieldstone, hardly any relief)
old_wall_lay :: proc(
	out: ^[dynamic]sh.Shape,
	p: House_Params,
	w: Brick_Wall,
	materials, rare: []int,
	seed: u32,
	allocator := context.allocator,
) {
	Wall :: struct {
		out:             ^[dynamic]sh.Shape,
		f:               Facade,
		w:               Brick_Wall,
		materials, rare: []int,
		seed, k:         u32,
		allocator:       runtime.Allocator,
	}
	// a flat many-sided slab in r, its face at top: r's sides askew by up to `askew`, its corners cut by up to `cut`
	slab :: proc(o: ^Wall, r: [4]f32, top, askew: f32, cut: [2]f32, material: int) {
		k := &o.k
		f := o.f
		h := [3]f32{(r[1] - r[0]) / 2, (r[3] - r[2]) / 2, 0.02}
		s := sh.Shape {
			kind     = .Convex,
			material = material,
			core     = material,
			size     = h,
			fine     = true,
		}
		s.turn = matrix[3, 3]f32{
			f.along.x, 0, f.out.x,
			f.along.y, 1, f.out.y,
			f.along.z, 0, f.out.z,
		}
		if linalg.determinant(s.turn) < 0 do s.turn[0] = -s.turn[0]
		planes := make([dynamic][4]f32, 0, 10, o.allocator)
		append(&planes, [4]f32{0, 0, -1, h.z}, [4]f32{0, 0, 1, h.z}) // (its back first: what fieldstone knows a stone in a wall by)
		s.round = 0.05 + 0.4 * rnd(k) // (its number)
		for a in 0 ..< 2 do for e in ([2]f32{-1, 1}) { 	// its sides, each turned a little inwards
			lean := rnd_in(k, -1, 1) * askew / h[1 - a]
			n: [2]f32
			n[a], n[1 - a] = e, lean
			l := linalg.length(n)
			append(&planes, [4]f32{n.x / l, n.y / l, 0, (h[a] - abs(lean) * h[1 - a]) / l})
		}
		for x in ([2]f32{-1, 1}) do for y in ([2]f32{-1, 1}) {
			c := [2]f32{cut.x * rnd_in(k, 0.35, 1), cut.y * rnd_in(k, 0.35, 1)}
			n := linalg.normalize([2]f32{x / c.x, y / c.y})
			append(&planes, [4]f32{n.x, n.y, 0, linalg.dot(n, [2]f32{x * (h.x - c.x), y * h.y})})
		}
		s.planes = planes[:]
		s.center = f.o + f.along * ((r[0] + r[1]) / 2) + f.out * (top - h.z)
		s.center.y = (r[2] + r[3]) / 2
		append(o.out, s)
	}
	patch :: proc(x, y: f32, seed: u32) -> f32 { 	// 0..1, soft patches about a metre wide
		v :: proc(i, j: int, seed: u32) -> f32 {return(
				f32(sh.pcg(u32(i + 512) ~ sh.pcg(u32(j + 512) ~ sh.pcg(seed)))) /
				4294967296.0 \
			)}
		i, j := math.floor(x), math.floor(y)
		a, b := math.smoothstep(f32(0), 1, x - i), math.smoothstep(f32(0), 1, y - j)
		return math.lerp(
			math.lerp(v(int(i), int(j), seed), v(int(i) + 1, int(j), seed), a),
			math.lerp(v(int(i), int(j) + 1, seed), v(int(i) + 1, int(j) + 1, seed), a),
			b,
		)
	}
	lay :: proc(o: ^Wall, r: [4]f32) {
		k := &o.k
		size, mid := [2]f32{r[1] - r[0], r[3] - r[2]}, [2]f32{(r[0] + r[1]) / 2, (r[2] + r[3]) / 2}
		grey := patch(mid.x * 0.8, mid.y * 0.8, o.seed) // here the small grey ones, there the big sandy ones
		most :=
			o.w.brick *
			math.lerp(f32(1), 0.72, math.smoothstep(f32(0.35), 0.65, grey)) *
			rnd_in(k, 0.8, 1.1)
		if size.x > most.x * 1.25 || size.y > most.y { 	// too big: cut in two, across its longer way
			at := rnd_in(k, 0.36, 0.64)
			if size.x / most.x > size.y / most.y {
				lay(o, {r[0], r[0] + size.x * at, r[2], r[3]})
				lay(o, {r[0] + size.x * at, r[1], r[2], r[3]})
			} else {
				lay(o, {r[0], r[1], r[2], r[2] + size.y * at})
				lay(o, {r[0], r[1], r[2] + size.y * at, r[3]})
			}
			return
		}
		j := o.w.joint / 2
		q := [4]f32 {
			r[0] + j * rnd_in(k, 0.4, 1.6),
			r[1] - j * rnd_in(k, 0.4, 1.6),
			r[2] + j * rnd_in(k, 0.4, 1.6),
			r[3] - j * rnd_in(k, 0.4, 1.6),
		}
		s := [2]f32{q[1] - q[0], q[3] - q[2]}
		if s.x < 0.03 || s.y < 0.03 do return
		n := len(o.materials)
		tone := clamp(int(f32(n) * (0.95 * grey - 0.3 + rnd_in(k, 0, 0.55))), 0, n - 1)
		odd := len(o.rare) > 0 && rnd(k) < 0.05
		slab(
			o,
			q,
			o.w.deep,
			0.06 * o.w.old * s.y,
			[2]f32{0.16, 0.22} * o.w.old * s.y,
			o.rare[min(int(rnd(k) * f32(len(o.rare))), len(o.rare) - 1)] if odd else o.materials[tone],
		)
		if !odd do _ = rnd(k) // (a draw no longer used: without it every stone would change, and the user picked these)
	}
	o := Wall {
		out,
		facade_frame(storey_boxes(p.volumes[w.volume])[0], w.side),
		w,
		materials,
		rare,
		seed,
		sh.pcg(seed + 1),
		allocator,
	}
	for r in w.rects {
		// from one opening's edge up to the next, each stretch between openings on its own
		at := r[2]
		for at < r[3] - 0.01 {
			next := r[3]
			for h in w.holes do for y in ([2]f32{h[2], h[3]}) do if y > at + 0.01 do next = min(next, y)
			free := make([dynamic][2]f32, context.temp_allocator)
			append(&free, [2]f32{r[0], r[1]})
			for h in w.holes {
				if (at + next) / 2 < h[2] || (at + next) / 2 > h[3] do continue
				for i in 0 ..< len(free) {
					s := free[i]
					if h[0] >= s[1] || h[1] <= s[0] do continue
					free[i] = {s[0], h[0]}
					append(&free, [2]f32{h[1], s[1]})
				}
			}
			for s in free do if s[1] - s[0] > 0.04 do lay(&o, {s[0], s[1], at, next})
			at = next
		}
	}
}

// A chimney up a wall: it keeps its place on it when the house varies
Brick_Stack :: struct {
	volume: int,
	side:   string,
	u:      f32, // its middle along the ground storey's wall, 0..1
	levels: []Brick_Level, // from the ground up
	cap:    struct {
		over, thick: f32,
		material:    string,
	}, 	// the slab on top
}

Brick_Level :: struct {
	y:     f32, // m over the ground, or over the ridge
	ridge: bool,
	width: f32, // m along the wall
	out:   f32, // m out from the ground storey's wall
	depth: f32, // m from there back towards the house
}

brick_stack_lay :: proc(
	out: ^[dynamic]sh.Shape,
	p: House_Params,
	b: Brickwork,
	s: Brick_Stack,
	materials: []int,
	mortar, cap: int,
	seed: u32,
	allocator := context.allocator,
) {
	v := p.volumes[s.volume]
	boxes := storey_boxes(v)
	f := facade_frame(boxes[0], s.side)
	ridge := boxes[len(boxes) - 1].gable
	if linalg.dot(linalg.cross(f.along, [3]f32{0, 1, 0}), f.out) < 0 do f.along = -f.along // (seen from outside, left to right)
	turn := matrix[3, 3]f32{
		f.along.x, 0, f.out.x,
		f.along.y, 1, f.out.y,
		f.along.z, 0, f.out.z,
	}
	foot := f.o + f.along * (f.length * s.u)
	foot.y = 0
	k := sh.pcg(seed + 1)
	height :: proc(l: Brick_Level, ridge: f32) -> f32 {return l.y + (ridge if l.ridge else 0)}
	block :: proc(foot: [3]f32, turn: matrix[3, 3]f32, lo, hi: [3]f32, material: int) -> sh.Shape {
		return {
			kind = .Box,
			material = material,
			core = material,
			center = foot + turn * ((lo + hi) / 2),
			size = (hi - lo) / 2,
			turn = turn,
		}
	}
	bottom, top := height(s.levels[0], ridge), height(s.levels[len(s.levels) - 1], ridge)
	courses := max(int(math.round((top - bottom) / (b.brick.y + b.joint))), 1)
	step := (top - bottom) / f32(courses)
	core_lo, core_hi: [3]f32
	next := bottom
	for c in 0 ..< courses {
		y := next
		next =
			top if c == courses - 1 else bottom + step * (f32(c + 1) + 0.09 * b.worn * rnd_in(&k, -1, 1)) // (no two courses as high)
		step := next - y
		// its size here
		l := s.levels[0]
		for i in 1 ..< len(s.levels) {
			a, z := s.levels[i - 1], s.levels[i]
			ya, yz := height(a, ridge), height(z, ridge)
			if y + step / 2 < ya do break
			t := clamp((y + step / 2 - ya) / max(yz - ya, 1e-4), 0, 1)
			l = {
				width = math.lerp(a.width, z.width, t),
				out   = math.lerp(a.out, z.out, t),
				depth = math.lerp(a.depth, z.depth, t),
			}
		}
		lo, hi := [3]f32{-l.width / 2, y, l.out - l.depth}, [3]f32{l.width / 2, y + step, l.out}
		// the mortar: one core as long as the size stays
		in_ := [3]f32{b.deep, 0, b.deep}
		if c > 0 && linalg.length((lo + in_ - core_lo).xz) < 1e-3 && linalg.length((hi - in_ - core_hi).xz) < 1e-3 do core_hi.y = hi.y
		else {
			if c > 0 do append(out, block(foot, turn, core_lo, core_hi, mortar))
			core_lo, core_hi = lo + in_, hi - in_
		}
		w := b.brick.x / 2 // a brick's width
		for run in 0 ..< 4 { 	// out, back, left, right
			along_x := run < 2
			whole := along_x == (c % 2 == 0) // this course: these runs take the corners
			a, z := (lo.x if along_x else lo.z), (hi.x if along_x else hi.z)
			if !whole do a, z = a + w + b.joint, z - w - b.joint
			if z - a < 0.03 do continue
			// where its bricks begin: all long, or long and half in turn, the next course the other way round
			starts := make([dynamic]f32, context.temp_allocator)
			at := f32(0)
			for i := 0; at < z - a - 0.3 * b.brick.x || i == 0; i += 1 {
				append(&starts, at)
				half := b.worn > 0 && (i + c / 2 + run) % 2 == 1
				at += (b.brick.x - b.joint) / 2 + b.joint if half else b.brick.x + b.joint
			}
			n := len(starts)
			fit := (z - a + b.joint) / at
			append(&starts, at)
			for &s, i in starts do s = a + s * fit + (0.05 * b.brick.x * b.worn * rnd_in(&k, -1, 1) if i > 0 && i < n else 0)
			for i in 0 ..< n {
				p0, p1 := starts[i], starts[i + 1] - b.joint
				q0, q1: [3]f32
				switch run {
				case 0:
					q0, q1 = {p0, y, hi.z - w}, {p1, y + step - b.joint, hi.z}
				case 1:
					q0, q1 = {p0, y, lo.z}, {p1, y + step - b.joint, lo.z + w}
				case 2:
					q0, q1 = {lo.x, y, p0}, {lo.x + w, y + step - b.joint, p1}
				case 3:
					q0, q1 = {hi.x - w, y, p0}, {hi.x, y + step - b.joint, p1}
				}
				r := block(
					foot,
					turn,
					q0,
					q1,
					materials[min(int(rnd(&k) * f32(len(materials))), len(materials) - 1)],
				)
				// laid by hand: a little in or out, a little askew
				loose := b.uneven * (1 - 0.6 * b.worn) // (worn ones lie nearly flush with their mortar: further in they would drown in it)
				r.center +=
					turn *
					([3]f32{rnd_in(&k, -1, 1), rnd_in(&k, -0.4, 0.4), rnd_in(&k, -1, 1)} *
							0.004 *
							loose)
				r.turn =
					turn *
					linalg.matrix3_rotate_f32(rnd_in(&k, -0.02, 0.02) * loose, {0, 1, 0}) *
					linalg.matrix3_rotate_f32(
						rnd_in(&k, -0.012, 0.012) * b.uneven,
						{0, 0, 1} if along_x else {1, 0, 0},
					)
				if b.worn > 0 {
					ways := [4]f32{0, math.PI, -math.PI / 2, math.PI / 2} // (its own z looks out)
					way := ways[run]
					r.turn = r.turn * linalg.matrix3_rotate_f32(way, {0, 1, 0})
					if !along_x do r.size.xz = r.size.zx
					r = brick_worn(r, b.worn, &k, allocator)
				}
				r.relief = true
				if b.worn <= 0 do r.round = 1e-5 * (1 + 9 * rnd(&k)) // (its number, by which fieldstone gives each its own skin: far too little to see as rounding)
				if within_other(p, r, -1) do continue
				append(out, r)
			}
		}
	}
	append(out, block(foot, turn, core_lo, core_hi, mortar))
	if s.cap.thick > 0 {
		l := s.levels[len(s.levels) - 1]
		append(
			out,
			block(
				foot,
				turn,
				{-l.width / 2 - s.cap.over, top, l.out - l.depth - s.cap.over},
				{l.width / 2 + s.cap.over, top + s.cap.thick, l.out + s.cap.over},
				cap,
			),
		)
	}
}

// A brick (a box, z its face) moulded by hand and weathered for centuries: its sides and face askew, the face's edges worn off,
// each differently, some corners gone
@(private)
brick_worn :: proc(s: sh.Shape, worn: f32, k: ^u32, allocator := context.allocator) -> sh.Shape {
	h := s.size
	planes := make([dynamic][4]f32, 0, 14, allocator)
	add :: proc(planes: ^[dynamic][4]f32, n, p: [3]f32) { 	// the plane through p
		d := linalg.normalize(n)
		append(planes, [4]f32{d.x, d.y, d.z, linalg.dot(d, p)})
	}
	append(&planes, [4]f32{0, 0, -1, h.z}) // (its back first: what fieldstone knows a stone in a wall by)
	tilt := [2]f32{rnd_in(k, -0.01, 0.01), rnd_in(k, -0.05, 0.05)} * worn
	add(&planes, {tilt.x, tilt.y, 1}, {0, 0, h.z - abs(tilt.x) * h.x - abs(tilt.y) * h.y})
	for a in 0 ..< 2 do for e in ([2]f32{-1, 1}) {
		o := 1 - a
		lean := rnd_in(k, -0.12, 0.12) * worn if a == 0 else rnd_in(k, -0.022, 0.022) * worn
		n, p: [3]f32
		n[a], n[o] = e, lean
		p[a] = e * (h[a] - abs(lean) * h[o])
		add(&planes, n, p)
		// its edge towards the face: `in_` off the face, `down` off the side
		in_, down := rnd_in(k, 0.003, 0.009) * worn, rnd_in(k, 0.007, 0.018) * worn
		n, p = {}, {}
		n[a], n[2], n[o] = e * down, in_, rnd_in(k, -0.0012, 0.0012) * worn
		p[a], p[2] = e * (h[a] - in_), h.z
		add(&planes, n, p)
	}
	for x in ([2]f32{-1, 1}) do for y in ([2]f32{-1, 1}) { 	// corners knocked off
		if rnd(k) > 0.3 * worn do continue
		c := [3]f32{rnd_in(k, 0.015, 0.04), rnd_in(k, 0.012, 0.025), rnd_in(k, 0.014, 0.03)}
		add(&planes, {x / c.x, y / c.y, 1 / c.z}, {x * (h.x - c.x), y * h.y, h.z})
	}
	out := s
	out.kind, out.planes, out.size = .Convex, planes[:], h + 1e-3
	out.round = 0.05 + 0.4 * rnd(k) // (its number)
	return out
}
