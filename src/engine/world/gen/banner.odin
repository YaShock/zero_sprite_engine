// Goblin banners on the basalt (2026-12-24; ZSE's design, rooms/banners.odin): big dirty rags hung by
// their top edge round the goblins' camps. In plan a rag rests on the columns standing out furthest and
// hangs straight across between them. It is a few upright strips of thin cloth, each a convex shape of its
// own: torn apart from the hem up, their lower ends cut off ragged, so its outline and its shadows are
// those of any shape. What is painted on it: src/engine/surface/banner.glsl.
package gen

import surface "../../surface"
import sh "../shape"
import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:math/rand"

BANNER_TALL :: surface.BANNER_TALL
BANNER_HALF :: surface.BANNER_HALF
BANNER_TOP :: [2]f32{6.7, 7.3} // m: its top edge at most this high, by chance
BANNER_HEM := [3]f32{1, 1, 0.3} // m: its hem no lower, try by try
BANNER_RECESS := [3]f32{0.7, 1.4, 1.4} // m: no recess behind it deeper
BANNER_SPAN :: f32(1.3) // m: it bends back no more than this across its width
BANNER_APART :: f32(10) // m between two
BANNER_REACH :: f32(14) // m from its camp's fire at most
FLAP := [2]f32{0.5, 1.1} // m: how long its loose ends are, least and most (as deep as the tears beside them)
BANNER_OFF :: f32(0.04) // m off the rock
@(private = "file")
SAMPLES :: 25 // of the rock behind it, across its width
@(private = "file")
STEP :: 2 * BANNER_HALF / f32(SAMPLES - 1)

Banner :: struct {
	at:    [3]f32, // the middle of its top edge, where it stands out furthest
	out:   [2]f32, // the way it faces (x, z)
	sign:  int, // its camp's
	seed:  u64,
	edges: [SAMPLES][3]f32, // where its strips meet: across (m from the middle), out (m, 0 or less), the top edge's sag (m)
	n:     int,
}

@(private = "file")
Rock :: struct {
	// a column in plan
	at:    [2]f32,
	r:     f32,
	top:   f32,
	sides: [][3]f32, // inside where dot(xy, p) <= z
}

// Up to two for each camp, all with the camp's one sign, seen from its fire, where the cliff is flattest
// and nearest; clear of these places (torches, portals)
basalt_banners :: proc(
	p: Basalt_Params,
	columns: []sh.Shape,
	camps: [][2]f32,
	clear_of: [][2]f32,
	allocator := context.temp_allocator,
) -> []Banner {
	out := make([dynamic]Banner, allocator)
	state := rand.create(p.seed + 7)
	g := rand.default_random_generator(&state)
	signs := [surface.BANNER_SIGNS]int{0, 1, 2, 3, 4}
	rand.shuffle(signs[:], g)
	for _ in 0 ..< 2 { 	// one for each camp first, the hardest to place before the others
		has := make([]bool, len(camps), context.temp_allocator)
		top := rand.float32_range(BANNER_TOP[0], BANNER_TOP[1], g)
		for _ in camps {
			next: Banner
			camp, cost := -1, f32(-1)
			for c, i in camps do if !has[i] do if b, d, ok := camp_banner(columns, c, clear_of, out[:], top); ok && d > cost do next, camp, cost = b, i, d
			if camp < 0 do break
			has[camp] = true
			next.sign, next.seed = signs[camp % len(signs)], rand.uint64(g)
			append(&out, next)
		}
	}
	return out[:]
}

@(private = "file")
camp_banner :: proc(
	columns: []sh.Shape,
	fire: [2]f32,
	clear_of: [][2]f32,
	others: []Banner,
	want_top: f32,
) -> (
	best: Banner,
	cost: f32,
	ok: bool,
) {
	rocks := make([dynamic]Rock, context.temp_allocator)
	for s in columns {
		half: [3]f32
		for k in 0 ..< 3 do half += linalg.abs(s.turn[k] * s.size[k])
		r := Rock {
			at  = s.center.xz,
			r   = linalg.length(half.xz),
			top = s.center.y + half.y,
		}
		if r.top < 1.2 || linalg.length(r.at - fire) > BANNER_REACH + 6 do continue
		sides := make([dynamic][3]f32, context.temp_allocator)
		for pl in s.planes do if n := s.turn * pl.xyz; abs(n.y) < 0.5 do append(&sides, [3]f32{n.x, n.z, pl.w + linalg.dot(n, s.center)})
		r.sides = sides[:]
		append(&rocks, r)
	}
	from := make([dynamic][2]f32, context.temp_allocator)
	append(&from, fire, fire + {4, 0}, fire - {4, 0}, fire + {0, 4}, fire - {0, 4})
	WIDE :: 141 // samples of the cliff each way it is looked at: 9 m to either side
	for try in 0 ..< 3 {
		cost = 1e9
		for o in from do for out in ([4][2]f32{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			along := [2]f32{out.y, -out.x}
			far, tall: [WIDE]f32
			for i in 0 ..< WIDE do far[i], tall[i] = rock_met(rocks[:], o + along * (f32(i - WIDE / 2) * STEP), -out, 12)
			spots: for first := 0; first + SAMPLES <= WIDE; first += 2 {
				face: [SAMPLES]f32
				top := want_top
				for i in 0 ..< SAMPLES {
					if far[first + i] < 0 do continue spots
					face[i] = -far[first + i]
					top = min(top, tall[first + i] - 0.3) // (none of it in front of the sky)
				}
				if top < BANNER_HEM[try] + BANNER_TALL do continue
				b := Banner {
					out = out,
				}
				recess, front, gap := banner_edges(&b, face)
				if recess > BANNER_RECESS[try] || b.n == 0 do continue
				middle := o + along * (f32(first + SAMPLES / 2 - WIDE / 2) * STEP) + out * front
				d := linalg.length(middle - fire)
				if d > BANNER_REACH || d + 10 * gap >= cost do continue
				for q in clear_of do if abs(linalg.dot(q - middle, along)) < BANNER_HALF + 0.6 && abs(linalg.dot(q - middle, out)) < 1.5 do continue spots
				for q in others do if linalg.length(q.at.xz - middle) < BANNER_APART do continue spots
				for side in ([3]f32{-0.6, 0, 0.6}) { 	// seen from the fire (over what is broken off low)
					way := middle + along * (side * BANNER_HALF) + out * 0.1 - fire
					l := linalg.length(way)
					if linalg.dot(way / l, out) > -0.25 do continue spots
					if met, _ := rock_met(rocks[:], fire, way / l, l, 3); met >= 0 do continue spots
				}
				b.at = {middle.x, top, middle.y}
				best, cost, ok = b, d + 10 * gap, true
			}
		}
		if !ok do continue
		// no column's edge through it, between the samples either
		out, along := best.out, [2]f32{best.out.y, -best.out.x}
		through, k := f32(-1), 1
		for x := -BANNER_HALF; x < BANNER_HALF; x += 0.01 {
			for k < best.n - 1 && best.edges[k].x < x do k += 1
			t, _ := rock_met(rocks[:], best.at.xz + along * x + out * 0.8, -out, 3)
			a, c := best.edges[k - 1], best.edges[k]
			if t >= 0 do through = max(through, 0.8 - t + 0.015 - math.lerp(a.y, c.y, (x - a.x) / max(c.x - a.x, 1e-4)))
		}
		best.at += [3]f32{out.x, 0, out.y} * max(through, 0)
		return
	}
	return
}

// The first rock from `o` along d within `reach` (m; -1: none, or o is in it), and the highest within
// 1.2 m behind its face; none lower than `low`
@(private = "file")
rock_met :: proc(rocks: []Rock, o, d: [2]f32, reach: f32, low: f32 = 0) -> (t, top: f32) {
	Met :: struct {
		from, to, top: f32,
	}
	met: [128]Met
	n := 0
	t = reach
	for r in rocks {
		if r.top < low do continue
		v := r.at - o
		a := linalg.dot(v, d)
		if abs(v.x * d.y - v.y * d.x) > r.r || a + r.r < 0 || a - r.r > t + 1.2 do continue
		t0, t1 := f32(-1e9), f32(1e9)
		for s in r.sides {
			f, w := s.z - linalg.dot(s.xy, o), linalg.dot(s.xy, d)
			if abs(w) < 1e-6 {
				if f < 0 do t1 = -1e9
			} else if w < 0 do t0 = max(t0, f / w)
			else do t1 = min(t1, f / w)
		}
		if t0 >= t1 || t1 < 0 do continue
		if t0 < 0 do return -1, 0
		if n < len(met) {
			met[n] = {t0, t1, r.top}
			n += 1
		}
		t = min(t, t0)
	}
	if t >= reach do return -1, 0
	for m in met[:n] do if m.from < t + 1.2 do top = max(top, m.top)
	return
}

// The cloth over the rock's faces (m outwards, at the samples): the hull of them seen from outside. None
// (b.n 0) where it would bend back too far, or not rest on two or three columns. Returns the deepest
// recess behind it, its furthest out, the mean gap
@(private = "file")
banner_edges :: proc(b: ^Banner, face: [SAMPLES]f32) -> (recess, front, gap: f32) {
	hull: [SAMPLES]int
	n := 0
	for i in 0 ..< SAMPLES {
		for n >= 2 {
			o, a := hull[n - 2], hull[n - 1]
			if f32(a - o) * (face[i] - face[o]) - (face[a] - face[o]) * f32(i - o) < -0.01 * f32(i - o) do break // (1 cm: no corner)
			n -= 1
		}
		hull[n] = i
		n += 1
	}
	front = -1e9
	back := f32(1e9)
	rests := 1
	for h in 1 ..< n {
		a, c := hull[h - 1], hull[h]
		if c - a > 3 do rests += 1
		for i in a ..= c {
			z := math.lerp(face[a], face[c], f32(i - a) / f32(c - a))
			front, back, recess = max(front, z), min(back, z), max(recess, z - face[i])
			gap += (z - face[i]) / SAMPLES
		}
	}
	front += BANNER_OFF
	if front - BANNER_OFF - back > BANNER_SPAN || rests < 2 || rests > 4 do return
	add :: proc(b: ^Banner, x, z, sag: f32) {
		b.edges[b.n] = {x, z, sag}
		b.n += 1
	}
	for h in 1 ..< n { 	// strips no wider than 0.4 m
		a, c := hull[h - 1], hull[h]
		wide := f32(c - a) * STEP
		k := max(int(math.ceil(wide / 0.4)), 1)
		for i in 0 ..< k {
			f := f32(i) / f32(k)
			add(
				b,
				f32(a) * STEP + wide * f - BANNER_HALF,
				math.lerp(face[a], face[c], f) + BANNER_OFF - front,
				0.07 * wide * math.sin(math.PI * f),
			)
		}
	}
	add(b, BANNER_HALF, face[SAMPLES - 1] + BANNER_OFF - front, 0)
	return
}

// Its strips; its frame: x across, y up, z the way it faces, 0 at `at`
// 2026-12-24 (the user: "fluttering strips"): its torn lower ends come apart from it, each its own piece hinged on the
// cloth above (flaps: the strips between two tears together), in the banner's frame all the same.
Banner_Flap :: struct {
	first, n: int, // in ends
	hinge:    [3]f32,
}

banner_shapes :: proc(
	b: Banner,
	allocator := context.allocator,
) -> (
	out, ends: []sh.Shape,
	flaps: []Banner_Flap,
) {
	state := rand.create(b.seed)
	g := rand.default_random_generator(&state)
	out, ends = make([]sh.Shape, b.n - 1, allocator), make([]sh.Shape, b.n - 1, allocator)
	hung := make([dynamic]Banner_Flap, allocator)
	lows: [SAMPLES]f32
	sides: [SAMPLES][dynamic][4]f32
	hem :: proc(b: Banner, x: f32) -> f32 { 	// (the grin's: pointed)
		return -BANNER_TALL * (0.72 + 0.26 * (1 - abs(x) / BANNER_HALF) if b.sign == 4 else 0.965)
	}
	Tear :: struct {
		up, left, right: f32,
	} // m above the hem it starts, and how far either side of it is gone at the hem
	tears: [SAMPLES]Tear
	for i in 1 ..< b.n - 1 {
		if rand.float32(g) < 0.65 do tears[i] = {rand.float32_range(0.15, 0.9, g), rand.float32_range(0.01, 0.05, g), rand.float32_range(0.01, 0.05, g)}
		if b.sign == 3 && abs(i - b.n / 2 - 1) <= 1 do tears[i] = {rand.float32_range(1.7, 2.5, g), 0.07, 0.07} // (ripped by claws)
	}
	tears[0] = {BANNER_TALL, 0, rand.float32_range(0.02, 0.09, g)}
	tears[b.n - 1] = {BANNER_TALL, rand.float32_range(0.02, 0.09, g), 0}
	for i in 0 ..< b.n - 1 {
		p, q := b.edges[i], b.edges[i + 1]
		planes := make([dynamic][4]f32, context.temp_allocator)
		add :: proc(planes: ^[dynamic][4]f32, n, at: [3]f32) {
			n := linalg.normalize(n)
			append(planes, [4]f32{n.x, n.y, n.z, linalg.dot(n, at)})
		}
		n := linalg.normalize([3]f32{p.y - q.y, 0, q.x - p.x})
		front := [3]f32{p.x, 0, p.y}
		add(&planes, n, front)
		add(&planes, -n, front - n * 0.012)
		add(&planes, {-1, 0, 0}, {p.x - 0.0005, 0, 0}) // (a hair over its neighbours: no light through the joint)
		add(&planes, {1, 0, 0}, {q.x + 0.0005, 0, 0})
		add(&planes, {q.z - p.z, q.x - p.x, 0}, {p.x, -p.z, 0})
		mid := (p.x + q.x) / 2
		low := hem(b, mid) + rand.float32_range(-0.06, 0.1, g)
		at := math.lerp(p.x, q.x, rand.float32_range(0.2, 0.8, g))
		lean := 2 * BANNER_TALL * 0.26 / BANNER_HALF * 0.5 * math.sign(mid) if b.sign == 4 else 0
		add(&planes, {-rand.float32_range(0.1, 0.8, g) + lean, -1, 0}, {at, low, 0})
		add(&planes, {rand.float32_range(0.1, 0.8, g) + lean, -1, 0}, {at, low, 0})
		if t := tears[i]; t.up > 0 do add(&planes, {-t.up, -t.right, 0}, {p.x + t.right, low, 0})
		if t := tears[i + 1]; t.up > 0 do add(&planes, {t.up, -t.left, 0}, {q.x - t.left, low, 0})
		lows[i], sides[i] = low, planes
	}
	part :: proc(
		p, q: [3]f32,
		planes: [][4]f32,
		cut: [4]f32,
		top, low: f32,
		allocator: runtime.Allocator,
	) -> sh.Shape {
		corners: [8][3]f32
		for &c, k in corners {
			e := p if k & 1 == 0 else q
			c = {e.x, min(-e.z, top) if k & 2 == 0 else low, e.y}
			if k & 4 != 0 do c -= planes[0].xyz * 0.012
		}
		own := make([][4]f32, len(planes) + 1, allocator)
		copy(own, planes)
		own[len(planes)] = cut
		return convex(own, corners[:], 0)
	}
	bends := make([][2]f32, b.n - 1, context.temp_allocator)
	for i in 0 ..< b.n - 1 {
		way :: proc(b: Banner, i: int) -> f32 {return math.atan2(
				b.edges[i].y - b.edges[i + 1].y,
				b.edges[i + 1].x - b.edges[i].x,
			)}
		p, q, own := b.edges[i], b.edges[i + 1], way(b, i)
		at_p := math.tan((way(b, i - 1) - own) / 2) if i > 0 else 0
		at_q := math.tan((way(b, i + 1) - own) / 2) if i < b.n - 2 else 0
		k := (at_q - at_p) / (q.x - p.x)
		bends[i] = {at_p - k * p.x, k}
	}
	for i := 0; i < b.n - 1; {
		j := i + 1
		for j < b.n - 1 && tears[j].up == 0 do j += 1
		up: f32
		for t in ([2]Tear{tears[i], tears[j]}) do if t.up < BANNER_TALL do up = max(up, t.up)
		f := Banner_Flap{i, j - i, {(b.edges[i].x + b.edges[j].x) / 2, 0, 0}}
		for k in i ..< j {
			f.hinge.y = min(f.hinge.y, lows[k])
			f.hinge.z += (b.edges[k].y + b.edges[k + 1].y) / f32(2 * f.n)
		}
		f.hinge.y += clamp(up, FLAP[0], FLAP[1])
		for k in i ..< j {
			p, q, y := b.edges[k], b.edges[k + 1], f.hinge.y
			out[k] = part(p, q, sides[k][:], {0, -1, 0, 0.02 - y}, 1e9, y - 0.02, allocator) // (2 cm over each other)
			ends[k] = part(p, q, sides[k][:], {0, 1, 0, y + 0.02}, y + 0.02, lows[k], allocator)
			out[k].bend, ends[k].bend = bends[k], bends[k]
		}
		append(&hung, f)
		i = j
	}
	return out, ends, hung[:]
}
