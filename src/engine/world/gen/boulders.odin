package gen

// Rubble masonry (2026-12-25, the user, after a photo: uneven split stones, mostly large, small ones or cement in the gaps):
// masonry.odin's other way to lay its faces and corners. No courses:
//   1. the corner stones, one solid each, of uneven height, their long arm on the one and the other face in turn
//   2. each face shared out among points jittered in a staggered grid, bigger and smaller ones (a power diagram): uneven,
//      many-sided outlines that fit each other, cut along the holes and corner stones, then broken (outline_break)
//   3. a small stone in each gap that has room for one (chink), mortar in the rest
// Each outline becomes one deep solid (rubble_stone; the user's photo of a wall's corner: "look how 3D the stones are and how they fit to
// each other"): a few large facets at clear angles, a broken rim, sides that go down into a dark crack. Its surface: src/engine/surface/fieldstone.glsl.

import sh "../shape"
import "core:math"
import "core:math/linalg"

@(private)
Outline :: [dynamic][2]f32

@(private)
outline_middle :: proc(p: Outline) -> (c: [2]f32, area: f32) {
	for a, i in p {
		b := p[(i + 1) % len(p)]
		w := a.x * b.y - b.x * a.y
		c += (a + b) * w
		area += w
	}
	if abs(area) < 1e-9 do return {}, 0
	return c / (3 * area), abs(area) / 2
}

// Its edges as lines, a point q inside where dot(n, q) <= d
@(private)
outline_edges :: proc(p: Outline) -> [][3]f32 {
	out := make([dynamic][3]f32, 0, len(p), context.temp_allocator)
	c, _ := outline_middle(p)
	for a, i in p {
		b := p[(i + 1) % len(p)]
		if linalg.length(b - a) < 1e-4 do continue
		n := linalg.normalize([2]f32{b.y - a.y, a.x - b.x})
		if linalg.dot(n, c - a) > 0 do n = -n
		append(&out, [3]f32{n.x, n.y, linalg.dot(n, a)})
	}
	return out[:]
}

@(private)
outline_shrink :: proc(p: Outline, by: f32) -> Outline {
	q := p
	for e in outline_edges(p) do q = clip_poly(q, e.xy, e.z - by)
	return q
}

// p less the convex o: cut along that one of o's edges that leaves most of it
@(private)
outline_less :: proc(p: Outline, o: [][3]f32) -> Outline {
	best: Outline
	most := f32(-1)
	for e in o {
		q := clip_poly(p, -e.xy, -e.z)
		if len(q) == len(p) && outline_same(p, q) do return p
		_, area := outline_middle(q)
		if len(q) < 3 do area = 0
		if area > most do best, most = q, area
	}
	return best
}
@(private)
outline_same :: proc(p, q: Outline) -> bool {
	for a, i in p do if a != q[i] do return false
	return true
}

// A block's outline as a broken stone's: no long straight edge, no sharp corner. A long edge bends at a point on it, falling back
// to both sides; each corner is cut, a sharp one twice.
@(private)
outline_break :: proc(p: Outline, uneven: f32, k: ^u32) -> Outline {
	turned :: proc(n: [2]f32, by: f32) -> [2]f32 {
		c, s := math.cos(by), math.sin(by)
		return {n.x * c - n.y * s, n.x * s + n.y * c}
	}
	_, area := outline_middle(p)
	mean := math.sqrt(area)
	q := p
	for a, i in p {
		b := p[(i + 1) % len(p)]
		l := linalg.length(b - a)
		if l < 0.42 * mean || l < 0.08 do continue
		n := linalg.normalize([2]f32{b.y - a.y, a.x - b.x})
		c, _ := outline_middle(p)
		if linalg.dot(n, c - a) > 0 do n = -n
		on := a + (b - a) * rnd_in(k, 0.3, 0.7)
		for s in ([2]f32{-1, 1}) {
			m := turned(n, s * rnd_in(k, 0.03, 0.1) * uneven)
			q = clip_poly(q, m, linalg.dot(m, on))
		}
	}
	for pass in 0 ..< 2 {
		cut := make(Outline, context.temp_allocator)
		for b, i in q {
			a, c := q[(i + len(q) - 1) % len(q)], q[(i + 1) % len(q)]
			la, lc := linalg.length(a - b), linalg.length(c - b)
			if la < 1e-4 || lc < 1e-4 do continue
			bend := -linalg.dot(a - b, c - b) / (la * lc) // 1: straight on
			if bend > (0.80 if pass == 0 else 0.72) {
				append(&cut, b)
				continue
			}
			l := min(la, lc, 0.6 * mean)
			most := f32(0.27 if pass == 0 else 0.38)
			append(
				&cut,
				b + (a - b) * (l / la * rnd_in(k, 0.12, most)),
				b + (c - b) * (l / lc * rnd_in(k, 0.12, most)),
			)
		}
		q = cut
	}
	return q
}

// A split face over the outline p (its middle c): one big plane, tilted, and `cuts` more that fall away from it towards the outline,
// each from a line across the stone: a few large facets at clear angles, their ridges off the middle. As planes z = at.z - ..: {slope x,
// slope y, height at c}. The face is `high` at most, and nowhere at the outline under a quarter of that.
@(private)
split_face :: proc(
	p: Outline,
	c: [2]f32,
	high: f32,
	cuts: int,
	calm: bool,
	uneven: f32,
	k: ^u32,
) -> [][3]f32 {
	out := make([dynamic][3]f32, 0, cuts + 1, context.temp_allocator)
	reach: f32
	for q in p do reach = max(reach, linalg.length(q - c))
	a := rnd(k) * 2 * math.PI
	tilt :=
		[2]f32{math.cos(a), math.sin(a)} *
		min(0.38 * high / reach, 0.35) *
		(rnd_in(k, 0.15, 0.6) if calm else rnd_in(k, 0.3, 1)) *
		uneven
	append(&out, [3]f32{tilt.x, tilt.y, high - linalg.length(tilt) * reach * 0.6})
	turned := a + rnd_in(k, 0.6, 1.5) * (1 if rnd(k) < 0.5 else -1) // (none along the tilt: it would only sharpen it)
	for i in 0 ..< cuts {
		b := turned + (f32(i) + rnd_in(k, -0.28, 0.28)) * 2 * math.PI / f32(cuts)
		d := [2]f32{math.cos(b), math.sin(b)}
		far: f32
		low := high
		for q in p do if r := linalg.dot(d, q - c); r > far do far, low = r, out[0].z - linalg.dot(tilt, q - c)
		from := far * (rnd_in(k, 0.3, 0.72) if calm else rnd_in(k, -0.1, 0.62))
		lean :=
			min((low - high * rnd_in(k, 0.25, 0.6)) / (far - from), 0.7 if calm else 1.3) *
			(0.4 + 0.6 * uneven)
		if lean < 0.08 do continue
		append(&out, [3]f32{tilt.x + d.x * lean, tilt.y + d.y * lean, out[0].z + lean * from})
	}
	return out[:]
}

@(private)
face_height :: proc(face: [][3]f32, q: [2]f32) -> f32 { 	// over the outline's middle + q
	z := f32(1e9)
	for f in face do z = min(z, f.z - linalg.dot(f.xy, q))
	return z
}

// One stone: the outline p (x along turn's first column, y up) as a solid, `high` out of the bed and `back` into it: a split
// face (split_face), and at each edge a side that leans in a little and a broken rim, both down into the crack: neighbours meet below and part
// above. (No ledges on it: the user, 2026-12-25: "ugly even".)
rubble_stone :: proc(
	out: ^[dynamic]sh.Shape,
	p: Outline,
	o: [3]f32,
	turn: matrix[3, 3]f32,
	high, back: f32,
	uneven: f32,
	material: int,
	k: ^u32,
	allocator := context.allocator,
) -> bool {
	c, area := outline_middle(p)
	if len(p) < 3 || area < 1e-4 do return false
	mean := math.sqrt(area)
	number := stone_number(k^)
	cuts := 1 + int(rnd(k) * 2.6)
	lo, hi := p[0], p[0]
	for q in p do lo, hi = linalg.min(lo, q), linalg.max(hi, q)
	top := high + 0.01
	mid := [3]f32{(lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (top - back) / 2}
	s := sh.Shape {
		kind     = .Convex,
		material = material,
		core     = material,
		center   = o + turn * mid,
		turn     = turn,
		relief   = true,
		round    = number,
	}
	s.size = [3]f32{(hi.x - lo.x) / 2, (hi.y - lo.y) / 2, (top + back) / 2} + 1e-3
	planes := make([dynamic][4]f32, 0, 28, allocator)
	add_plane(&planes, {0, 0, -1}, {0, 0, -back}, mid)
	face := split_face(p, c, high, cuts, true, uneven, k)
	for f in face do add_plane(&planes, {f.x, f.y, 1}, {c.x, c.y, f.z}, mid)
	for e in outline_edges(p) {
		a, b: [2]f32
		long: f32
		for v, j in p {
			w := p[(j + 1) % len(p)]
			if abs(linalg.dot(e.xy, v) - e.z) < 1e-4 && abs(linalg.dot(e.xy, w) - e.z) < 1e-4 && linalg.length(w - v) > long do a, b, long = v, w, linalg.length(w - v)
		}
		on := (a + b) / 2
		side := rnd_in(k, 0.05, 0.2) // how it leans in, as a tangent
		add_plane(&planes, {e.x, e.y, side}, {on.x, on.y, 0}, mid)
		if long < 0.25 * mean do continue
		z := face_height(face, on - c) * rnd_in(k, 0.5, 0.85) // the rim: from here up
		twist := rnd_in(k, -0.2, 0.2) * uneven
		add_plane(
			&planes,
			{e.x - e.y * twist, e.y + e.x * twist, rnd_in(k, 0.55, 1.5)},
			{on.x - e.x * side * z, on.y - e.y * side * z, z},
			mid,
		)
	}
	s.planes = planes[:]
	append(out, snug(s, allocator))
	return true
}

// A stone's number, for its look: under 0.5 (from there on nme/shaders/lib/hit.slang takes a convex shape's round for
// how many of its planes are outer ones)
@(private)
stone_number :: proc(k: u32) -> f32 {return 0.01 + 0.4 * f32(sh.pcg(k) & 0x7fffff) / 8388608}

// The same solid in the tightest box along its axes, without the planes that never bound it. Every pixel of its box is
// tested against every plane, so a loose box costs as much as another stone (2026-12-25).
@(private)
snug :: proc(s: sh.Shape, allocator := context.allocator) -> sh.Shape {
	n := len(s.planes)
	all := make([][4]f32, n + 6, context.temp_allocator)
	copy(all, s.planes)
	for a in 0 ..< 3 {
		all[n + 2 * a][a], all[n + 2 * a].w = 1, s.size[a]
		all[n + 2 * a + 1][a], all[n + 2 * a + 1].w = -1, s.size[a]
	}
	met := make([]int, n + 6, context.temp_allocator)
	lo, hi := [3]f32{1e9, 1e9, 1e9}, [3]f32{-1e9, -1e9, -1e9}
	for i in 0 ..< len(all) do for j in i + 1 ..< len(all) {
		ij := linalg.cross(all[i].xyz, all[j].xyz)
		if linalg.dot(ij, ij) < 1e-6 do continue
		next: for l in j + 1 ..< len(all) {
			det := linalg.dot(ij, all[l].xyz)
			if abs(det) < 1e-4 do continue
			q := (linalg.cross(all[j].xyz, all[l].xyz) * all[i].w + linalg.cross(all[l].xyz, all[i].xyz) * all[j].w + ij * all[l].w) / det
			for e in all do if linalg.dot(e.xyz, q) > e.w + 1e-5 do continue next
			lo, hi = linalg.min(lo, q), linalg.max(hi, q)
			met[i] += 1
			met[j] += 1
			met[l] += 1
		}
	}
	if lo.x > hi.x do return s
	r := s
	mid := (lo + hi) / 2
	r.center = s.center + s.turn * mid
	r.size = (hi - lo) / 2 + 5e-4
	kept := make([dynamic][4]f32, 0, n, allocator)
	for q, i in s.planes do if i == 0 || met[i] > 2 do append(&kept, [4]f32{q.x, q.y, q.z, q.w - linalg.dot(q.xyz, mid)})
	r.planes = kept[:]
	return r
}

@(private)
add_plane :: proc(planes: ^[dynamic][4]f32, n, on, mid: [3]f32) {
	l := linalg.normalize(n)
	append(planes, [4]f32{l.x, l.y, l.z, linalg.dot(l, on - mid)})
}

// A corner stone: a block of two faces, seen from both sides. Its beds are planes shared with the block under and over it (`beds`: {height at
// the edge, slope along the one face, along the other}), so they fit; each arm ends in a leaning break; each face is split like
// rubble_stone's; the building's edge is one uneven ridge. `arm`: how far it goes along face 0 (outward na) and 1 (nb); `high`: how far it stands out of each.
// outlines: its outline on each face, x the distance from the corner.
@(private)
corner_stone :: proc(
	out: ^[dynamic]sh.Shape,
	c: Masonry_Corner,
	beds: [2][3]f32,
	arm, high: [2]f32,
	gap, uneven: f32,
	material: int,
	k: ^u32,
	allocator := context.allocator,
) -> (
	outlines: [2]Outline,
) {
	up := [3]f32{0, 1, 0}
	// its space: a out of face 0, y up, b out of face 1; face 0 runs along -b, face 1 along -a
	left := linalg.dot(linalg.cross(c.na, up), c.nb) < 0 // (then its axes are b, y, a: right-handed)
	ax, az := c.nb if left else c.na, c.na if left else c.nb
	turn := matrix[3, 3]f32{
		ax.x, 0, az.x,
		ax.y, 1, az.y,
		ax.z, 0, az.z,
	}
	y0, y1 := beds[0].x, beds[1].x
	mid := [3]f32{(high[0] - arm[1]) / 2, (y0 + y1) / 2, (high[1] - arm[0]) / 2}
	planes := make([dynamic][4]f32, 0, 30, allocator)
	add :: proc(planes: ^[dynamic][4]f32, n, on, mid: [3]f32, left: bool) {
		add_plane(planes, n.zyx if left else n, on.zyx if left else on, mid.zyx if left else mid)
	}
	add(&planes, {beds[0].z, -1, beds[0].y}, {0, y0 + gap, 0}, mid, left) // (the first plane no back: so the surface knows a corner stone)
	add(&planes, {-beds[1].z, 1, -beds[1].y}, {0, y1 - gap, 0}, mid, left)
	for f in 0 ..< 2 {
		// the face's own plane: x from the corner along it, y up, z out
		to := proc(f: int, x, y, z: f32) -> [3]f32 {return {z, y, -x} if f == 0 else {-x, y, z}}
		p := make(Outline, context.temp_allocator)
		append(
			&p,
			[2]f32{-1, y0 - 1},
			[2]f32{arm[f] + 1, y0 - 1},
			[2]f32{arm[f] + 1, y1 + 1},
			[2]f32{-1, y1 + 1},
		)
		slope := [2]f32{beds[0][1 + f], beds[1][1 + f]} // (y = height + slope * x)
		p = clip_poly(
			p,
			linalg.normalize([2]f32{slope[0], -1}),
			-y0 / math.sqrt(1 + slope[0] * slope[0]),
		)
		p = clip_poly(
			p,
			linalg.normalize([2]f32{-slope[1], 1}),
			y1 / math.sqrt(1 + slope[1] * slope[1]),
		)
		end := linalg.normalize([2]f32{1, rnd_in(k, -0.18, 0.18) * uneven})
		at := [2]f32{arm[f], (y0 + y1) / 2}
		p = clip_poly(p, end, linalg.dot(end, at))
		outlines[f] = p
		lean := rnd_in(k, 0.05, 0.2)
		add(&planes, to(f, end.x, end.y, lean), to(f, at.x - gap, at.y, 0), mid, left)
		seen := clip_poly(p, {-1, 0}, high[1 - f])
		pc, pa := outline_middle(seen)
		face := split_face(seen, pc, high[f] * 1.15, 3, false, uneven, k)
		for g in face do add(&planes, to(f, g.x, g.y, 1), to(f, pc.x, pc.y, g.z), mid, left)
		// rims at its beds and its end
		rim :: proc(
			planes: ^[dynamic][4]f32,
			f: int,
			e, on: [2]f32,
			lean: f32,
			face: [][3]f32,
			pc: [2]f32,
			mid: [3]f32,
			left: bool,
			k: ^u32,
		) {
			to := proc(f: int, x, y, z: f32) -> [3]f32 {return(
					{z, y, -x} if f == 0 else {-x, y, z} \
				)}
			z := face_height(face, on - pc) * rnd_in(k, 0.45, 0.85)
			t := rnd_in(k, -0.2, 0.2)
			add(
				planes,
				to(f, e.x - e.y * t, e.y + e.x * t, rnd_in(k, 0.5, 1.4)),
				to(f, on.x - e.x * lean * z, on.y - e.y * lean * z, z),
				mid,
				left,
			)
		}
		x := (arm[f] - high[1 - f]) / 2
		rim(&planes, f, {0, -1}, {x, y0 + gap + slope[0] * x}, 0, face, pc, mid, left, k)
		rim(&planes, f, {0, 1}, {x, y1 - gap + slope[1] * x}, 0, face, pc, mid, left, k)
		rim(&planes, f, end, at, lean, face, pc, mid, left, k)
		for y in ([2]f32{-1, 1}) { 	// its outline's far corners cut
			q := [2]f32{arm[f], y1 + slope[1] * arm[f] if y > 0 else y0 + slope[0] * arm[f]}
			r := (y1 - y0) * rnd_in(k, 0.06, 0.2)
			n := linalg.normalize([2]f32{rnd_in(k, 0.6, 1.4), y})
			add(&planes, to(f, n.x, n.y, 0.12), to(f, q.x - n.x * r, q.y - n.y * r, 0), mid, left)
		}
	}
	add(&planes, {-1 / arm[1], 0, -1 / arm[0]}, {-arm[1], 0, 0}, mid, left) // its back
	bow := rnd_in(k, 0.35, 0.65) // the building's edge, and its two ends
	edge := [3]f32{high[0], (y0 + y1) / 2, high[1]}
	n := linalg.normalize([3]f32{1 - bow, rnd_in(k, -0.2, 0.2) * uneven, bow})
	add(&planes, n, edge - n * rnd_in(k, 0.012, 0.05), mid, left)
	for y in ([2]f32{-1, 1}) {
		m := linalg.normalize(
			[3]f32{rnd_in(k, 0.4, 1), y * rnd_in(k, 0.7, 1.3), rnd_in(k, 0.4, 1)},
		)
		add(
			&planes,
			m,
			[3]f32{edge.x, y1 if y > 0 else y0, edge.z} - m * rnd_in(k, 0.03, 0.12),
			mid,
			left,
		)
	}
	s := sh.Shape {
		kind     = .Convex,
		material = material,
		core     = material,
		turn     = turn,
		relief   = true,
		round    = stone_number(k^),
		planes   = planes[:],
	}
	s.center = c.at + c.na * mid.x + up * mid.y + c.nb * mid.z
	half :=
		[3]f32{(high[0] + arm[1]) / 2, (y1 - y0) / 2, (high[1] + arm[0]) / 2} + {0.06, 0.12, 0.06} // (room for its slopes; snug takes it in)
	s.size = half.zyx if left else half
	append(out, snug(s, allocator))
	return
}

// masonry_lay's twin. ragged: the faces' top edge is free: uneven.
boulders_lay :: proc(
	out: ^[dynamic]sh.Shape,
	m: Masonry,
	materials: []int,
	faces: []Masonry_Face,
	corners: []Masonry_Corner,
	y0, y1: f32,
	ragged: bool,
	seed: u32,
	allocator := context.allocator,
) {
	k := sh.pcg(seed + 1)
	up := [3]f32{0, 1, 0}
	gap := m.joint / 2
	lift := m.fill / 2 // (so their rims stay out of the mortar)
	pick :: proc(materials: []int, k: ^u32) -> int {return(
			materials[int(rnd(k) * f32(len(materials))) % len(materials)] \
		)}
	blocks := make([][dynamic][2]Outline, len(corners), context.temp_allocator) // the corner stones' outlines on their two faces
	for c, ci in corners {
		blocks[ci] = make([dynamic][2]Outline, context.temp_allocator)
		on_a := rnd(&k) < 0.5
		bed := [3]f32{y0, 0, 0}
		for y := y0; y < y1 - 0.02; {
			h := m.stone.y * (1 + rnd_in(&k, -m.vary, m.vary))
			last := y1 - (y + h) < 0.6 * m.stone.y
			if last do h = y1 - y
			long := rnd_in(&k, m.corner.x, m.corner.y)
			short := 1 / (1 / (m.thick + lift) - 1 / long) // (its back a slant from end to end, just clear of the room's corner)
			arm := [2]f32{long, short} if on_a else {short, long}
			steep := min(0.16, 0.25 * h / long) * m.uneven
			next :=
				[3]f32{y + h, 0, 0} if last && !ragged else {y + h, rnd_in(&k, -steep, steep), rnd_in(&k, -steep, steep)}
			if last && ragged do next.x += rnd_in(&k, -0.05, 0.02)
			high :=
				[2]f32{rnd_in(&k, m.out.x, m.out.y), rnd_in(&k, m.out.x, m.out.y)} *
				clamp(math.sqrt(h * long) / 0.3, 0.6, 1.25)
			append(
				&blocks[ci],
				corner_stone(
					out,
					{c.at + (c.na + c.nb) * lift, c.na, c.nb},
					{bed, next},
					arm,
					high,
					gap,
					m.uneven,
					pick(materials, &k),
					&k,
					allocator,
				),
			)
			y += h
			bed = next
			on_a = !on_a
		}
	}
	for f in faces {
		right := linalg.cross(up, f.out)
		way := linalg.dot(right, f.along) // +1 or -1: the outlines' x runs along right
		turn := matrix[3, 3]f32{
			right.x, 0, f.out.x,
			right.y, 1, f.out.y,
			right.z, 0, f.out.z,
		}
		x0, x1 := min(0, f.length * way), max(0, f.length * way)
		rect :: proc(a, b, c, d: f32) -> Outline {
			p := make(Outline, context.temp_allocator)
			append(&p, [2]f32{a, c}, [2]f32{b, c}, [2]f32{b, d}, [2]f32{a, d})
			return p
		}
		taken := make([dynamic][][3]f32, context.temp_allocator) // the holes and corner stones, then the boulders
		for h in f.holes do append(&taken, outline_edges(rect(min(h.x * way, h.y * way), max(h.x * way, h.y * way), h.z - 5 if h.z < y0 + 0.14 else h.z, h.w)))
		for c, e in f.corner do if c >= 0 do for b in blocks[c] {
			q := make(Outline, context.temp_allocator)
			for v in b[0 if linalg.dot(corners[c].na, f.out) > 0.5 else 1] do append(&q, [2]f32{(v.x - lift if e == 0 else f.length - v.x + lift) * way, v.y})
			append(&taken, outline_edges(q))
		}
		TRIES :: 8
		// the points, in a space where a mean stone is 1 x 1
		S := m.stone
		rows, cols :=
			max(1, int(math.round((y1 - y0) / S.y))), max(1, int(math.round((x1 - x0) / S.x)))
		Point :: struct {
			at: [2]f32,
			w:  f32,
		}
		put :: proc(
			out: ^[dynamic]sh.Shape,
			m: Masonry,
			f: Masonry_Face,
			turn: matrix[3, 3]f32,
			p: Outline,
			taken: ^[dynamic][][3]f32,
			small: bool,
			material: int,
			k: ^u32,
			allocator := context.allocator,
		) -> bool {
			p := outline_shrink(p, m.joint / 2)
			_, area := outline_middle(p)
			if len(p) < 3 || area < (0.0015 if small else 0.012) do return false
			e := outline_edges(p)
			lo, hi := p[0], p[0]
			for q in p do lo, hi = linalg.min(lo, q), linalg.max(hi, q)
			thin := min(hi.x - lo.x, hi.y - lo.y)
			if thin < (0.085 if small else 0.09) do return false
			q := outline_break(p, m.uneven, k)
			if len(q) < 3 do return false
			high := rnd_in(k, m.out.x, m.out.y) * clamp(math.sqrt(area) / 0.3, 0.65, 1.25)
			if !rubble_stone(out, q, f.o + f.out * m.fill / 2, turn, high, 0.03, m.uneven, material, k, allocator) do return false
			append(taken, outline_edges(q))
			return true
		}
		walls := len(taken)
		cell :: proc(
			p: Outline,
			points: []Point,
			i: int,
			S: [2]f32,
			walls: [][][3]f32,
		) -> Outline {
			p, a := p, points[i]
			for b, j in points do if j != i {
				d := b.at - a.at
				l := (linalg.dot(b.at, b.at) - linalg.dot(a.at, a.at) + a.w - b.w) / 2
				n := d / S // (back in metres)
				cuts := false // (most of them are too far off to)
				for q in p do if linalg.dot(n, q) > l do cuts = true
				if !cuts do continue
				p = clip_poly(p, n / linalg.length(n), l / linalg.length(n))
				if len(p) < 3 do break
			}
			for t in walls do if len(p) >= 3 do p = outline_less(p, t)
			return p
		}
		// They settle: each point moves to the middle of what its stone gets between the window, the corner stones and its neighbours, over and over, so
		// the stones share the room there too, instead of being chopped off (the user, 2026-12-25: wedges and scraps by the window and corners were the
		// ugly part). And few small or narrow ones: the worst goes, its neighbours grow into its place, till all are m.least across.
		settle :: proc(points: []Point, whole: Outline, S: [2]f32, walls: [][][3]f32, times: int) {
			to := make([][2]f32, len(points), context.temp_allocator)
			for _ in 0 ..< times {
				for a, i in points {
					c, area := outline_middle(cell(whole, points, i, S, walls))
					to[i] = c / S if area > 1e-4 else a.at
				}
				for &a, i in points do a.at = to[i]
			}
		}
		whole := rect(x0, x1, y0, y1)
		// laid a few times over: the one that leaves the least bare wall stays
		best: [dynamic]Point
		most := f32(-1)
		for _ in 0 ..< TRIES {
			points := make([dynamic]Point, context.temp_allocator)
			for j in 0 ..< rows do for i in 0 ..= cols {
				q := [2]f32{f32(i) + (0.5 if j % 2 == 0 else 0), f32(j) + 0.5} + [2]f32{rnd_in(&k, -0.3, 0.3), rnd_in(&k, -0.3, 0.3)} * m.uneven
				append(&points, Point{{x0 / S.x + q.x * (x1 - x0) / S.x / f32(cols), y0 / S.y + q.y * (y1 - y0) / S.y / f32(rows)}, rnd_in(&k, -0.5, 0.5) * m.vary})
			}
			#reverse for _, i in points do if len(cell(whole, points[:], i, S, taken[:walls])) < 3 do ordered_remove(&points, i)
			settle(points[:], whole, S, taken[:walls], 4)
			for len(points) > 1 {
				at, least := -1, m.least
				for _, i in points {
					p := cell(whole, points[:], i, S, taken[:walls])
					c, area := outline_middle(p)
					s := f32(0)
					if len(p) > 2 { 	// as wide as it is across, unless it is narrow
						narrow := f32(1e9)
						for e in outline_edges(p) {
							far := f32(0)
							for q in p do far = max(far, e.z - linalg.dot(e.xy, q))
							narrow = min(narrow, far)
						}
						s = min(math.sqrt(area), 1.35 * narrow)
					}
					if s < least do at, least = i, s
				}
				if at < 0 do break
				ordered_remove(&points, at)
				settle(points[:], whole, S, taken[:walls], 2)
			}
			settle(points[:], whole, S, taken[:walls], 4)
			covered: f32
			for _, i in points {
				_, area := outline_middle(cell(whole, points[:], i, S, taken[:walls]))
				covered += area
			}
			if covered > most do best, most = points, covered
		}
		points := best
		for _, i in points {
			p := rect(x0, x1, y0, y1)
			if ragged do p = clip_poly(p, linalg.normalize([2]f32{rnd_in(&k, -0.15, 0.15), 1}), y1 + rnd_in(&k, -0.06, 0.02))
			p = cell(p, points[:], i, S, taken[:walls])
			if len(p) < 3 do continue
			put(out, m, f, turn, p, &taken, false, pick(materials, &k), &k, allocator)
		}
		// the gaps: a small stone where one fits
		if m.chink <= 0 do continue
		STEP :: 0.03
		nx, ny := int((x1 - x0) / STEP), int((y1 - y0) / STEP)
		room := make([]f32, nx * ny, context.temp_allocator)
		off :: proc(e: [][3]f32, q: [2]f32) -> f32 {
			d := f32(-1e9)
			for l in e do d = max(d, linalg.dot(l.xy, q) - l.z)
			return d
		}
		for &r, i in room {
			q := [2]f32{x0 + (f32(i % nx) + 0.5) * STEP, y0 + (f32(i / nx) + 0.5) * STEP}
			r = min(q.x - x0, x1 - q.x, q.y - y0, y1 - q.y - (0.06 if ragged else 0))
			for t in taken do if r = min(r, off(t, q)); r <= 0 do break
		}
		for {
			at, most := -1, m.chink
			for r, i in room do if r > most do at, most = i, r
			if at < 0 do break
			q := [2]f32{x0 + (f32(at % nx) + 0.5) * STEP, y0 + (f32(at / nx) + 0.5) * STEP}
			p := rect(
				max(q.x - 3 * most, x0),
				min(q.x + 3 * most, x1),
				max(q.y - 2.2 * most, y0),
				min(q.y + 2.2 * most, y1),
			)
			for t in taken { 	// kept off each neighbour by its edge that is furthest from here
				best, d := 0, f32(-1e9)
				for l, i in t do if g := linalg.dot(l.xy, q) - l.z; g > d do best, d = i, g
				if len(p) >= 3 do p = clip_poly(p, -t[best].xy, -t[best].z)
			}
			n := len(taken)
			if len(p) < 3 ||
			   !put(out, m, f, turn, p, &taken, true, pick(materials, &k), &k, allocator) {
				room[at] = 0
				continue
			}
			for &r, i in room do if r > 0 do r = min(r, off(taken[n], {x0 + (f32(i % nx) + 0.5) * STEP, y0 + (f32(i / nx) + 0.5) * STEP}))
			room[at] = 0
		}
	}
}
