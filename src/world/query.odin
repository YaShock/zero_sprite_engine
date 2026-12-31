package world

// E2 (2026-12-12): the CPU's questions about the world, for game logic and the debris
// (debris.odin): distance (how far from p to the nearest solid shape, for collisions), ray (the
// first solid shape along a ray, exactly) and overlap (the objects whose shapes' boxes meet a
// box). Every object is solid but those a program marks otherwise (solid: debris in flight); the
// ground is a plane at y = 0 over the file's ground, or the land (land.odin).
//
// The shapes are the renderer's own (any kind, any prototype: a house's ~1,000 shapes too). 2026-12-27 (WORLD_IN_PIECES.md, stage 2):
// a tree of the solid objects' boxes finds those near by, and each kind of object has one grid of QUERY_CELL cells in its own frame,
// shared by all that stand of it: a cell lists the shapes whose box comes within the margin (a cell) of it. So the cells stay small
// and what is kept follows the kinds, not the size of the world or how many stand in it (one grid over the whole world, before:
// 25 m cells over 6 km of villages, a pair for every house's every shape). distance reads one cell's list an object, so it never
// answers more than the margin (as ZSE's field_distance); ray walks the cells along it. The tree is built again at the first
// question after a solid object came or went; a kind's grid once, at the first question near one. An object that moves is taken out
// of the tree at its first move and looked at by itself from then on (movers, 2026-12-24).

import sh "../shared/shape"
import "core:math"
import "core:math/linalg"
import "scene"

QUERY_CELL :: f32(1) // metres
QUERY_FEW :: 8 // shapes: so few are asked without a grid

Query :: struct {
	dirty:  bool,
	cell:   f32, // the margin
	tree:   scene.Object_Tree, // the solid objects that haven't moved
	kinds:  [dynamic]Query_Kind, // per prototype
	movers: [dynamic]Id, // solid objects that have moved: not in the tree
	built:  int, // times built (stats)
}

// A kind's shapes in its own frame
Query_Kind :: struct {
	made:  bool,
	lo:    [3]f32,
	dims:  [3]int,
	first: []i32, // per cell its first entry in list; first[cells] = len(list)
	list:  [dynamic]i32, // shape numbers in the prototype
	boxes: [][2][3]f32, // per shape (for skipping)
}

// What a ray met
Ray_Hit :: struct {
	t:      f32,
	normal: [3]f32, // world
	id:     Id, // NO_ID: the ground
	ok:     bool,
}

// The distance from p to the nearest solid shape or the ground, never more than the true one nor
// than the margin (QUERY_CELL; farther than that, the margin), and the object nearest (NO_ID: the
// ground or none within the margin).
distance :: proc(w: ^World, p: [3]f32) -> (d: f32, id: Id) {
	q := &w.query
	if q.dirty do query_build(w)
	id = NO_ID
	d = q.cell
	half := w.s.file.ground.size / 2
	if w.land.on do d = min(d, land_distance(w, p))
	else if abs(p.x) <= half.x && abs(p.z) <= half.y && p.y < d do d = p.y
	for m in q.movers {
		inst := &w.s.instances[w.slots[m]]
		if linalg.length(linalg.max(linalg.max(inst.lo - p, p - inst.hi), 0)) >= d do continue
		local := linalg.transpose(inst.turn) * (p - inst.at)
		for s in w.s.protos[inst.proto].shapes[inst.first:][:inst.count] {
			if e := shape_distance(s, local); e < d do d, id = e, m
		}
	}
	for at := 0; at < len(q.tree.nodes); {
		n := &q.tree.nodes[at]
		if linalg.length(linalg.max(linalg.max(n.lo - p, p - n.hi), 0)) >= d {
			at = int(n.next)
			continue
		}
		at += 1
		if n.instance == scene.NO_INSTANCE do continue
		inst := &w.s.instances[n.instance]
		local := linalg.transpose(inst.turn) * (p - inst.at)
		shapes := w.s.protos[inst.proto].shapes[:]
		if inst.count <= QUERY_FEW || inst.proto == 0 && w.s.protos[0].exact { 	// (the loose ones come and go: no grid)
			for s in shapes[inst.first:][:inst.count] do if e := shape_distance(s, local); e < d do d, id = e, w.owners[n.instance]
			continue
		}
		k := query_kind(w, inst.proto)
		g, inside := query_coords(q, k, local)
		if !inside do continue
		c := (g.z * k.dims.y + g.y) * k.dims.x + g.x
		for m in k.list[k.first[c]:k.first[c + 1]] {
			if int(m) < inst.first || int(m) >= inst.first + inst.count do continue
			b := &k.boxes[m]
			if linalg.length(linalg.max(linalg.max(b[0] - local, local - b[1]), 0)) >= d do continue
			if e := shape_distance(shapes[m], local); e < d do d, id = e, w.owners[n.instance]
		}
	}
	return
}

// The way out of the solid shapes at p (distance's gradient; up where there is none)
distance_normal :: proc(w: ^World, p: [3]f32) -> [3]f32 {
	E :: 0.01
	g := [3]f32 {
		distance1(w, p + {E, 0, 0}) - distance1(w, p - {E, 0, 0}),
		distance1(w, p + {0, E, 0}) - distance1(w, p - {0, E, 0}),
		distance1(w, p + {0, 0, E}) - distance1(w, p - {0, 0, E}),
	}
	l := linalg.length(g)
	return g / l if l > 1e-8 else {0, 1, 0}
}

@(private)
distance1 :: proc(w: ^World, p: [3]f32) -> f32 {
	d, _ := distance(w, p)
	return d
}

// The first solid shape (or the ground) along the ray from o along dir (unit), within t_max.
ray :: proc(w: ^World, o, dir: [3]f32, t_max: f32 = 1e4) -> (h: Ray_Hit) {
	q := &w.query
	if q.dirty do query_build(w)
	h.t, h.id = t_max, NO_ID
	half := w.s.file.ground.size / 2
	if w.land.on {
		if t, n, met := land_ray(w, o, dir, h.t); met do h = {t, n, NO_ID, true}
	} else if dir.y < 0 && o.y >= 0 {
		t := -o.y / dir.y
		x := o + dir * t
		if t < h.t && abs(x.x) <= half.x && abs(x.z) <= half.y do h = {t, {0, 1, 0}, NO_ID, true}
	}
	for m in q.movers {
		inst := &w.s.instances[w.slots[m]]
		rt := linalg.transpose(inst.turn)
		for s in w.s.protos[inst.proto].shapes[inst.first:][:inst.count] {
			t, n, met := shape_ray(s, rt * (o - inst.at), rt * dir, h.t)
			if met do h = {t, linalg.normalize(inst.turn * n), m, true}
		}
	}
	inv := [3]f32{1 / guard(dir.x), 1 / guard(dir.y), 1 / guard(dir.z)}
	for at := 0; at < len(q.tree.nodes); {
		n := &q.tree.nodes[at]
		if t0, t1 := box_way(o, inv, n.lo, n.hi); t0 > t1 || t0 >= h.t {
			at = int(n.next)
			continue
		}
		at += 1
		if n.instance != scene.NO_INSTANCE do ray_object(w, int(n.instance), o, dir, &h)
	}
	return
}

// Where a ray enters and leaves a box (enters later than it leaves: misses it)
@(private = "file")
box_way :: proc(o, inv, lo, hi: [3]f32) -> (t0, t1: f32) {
	a, b := (lo - o) * inv, (hi - o) * inv
	t0 = max(max(min(a.x, b.x), min(a.y, b.y)), max(min(a.z, b.z), 0))
	t1 = min(min(max(a.x, b.x), max(a.y, b.y)), max(a.z, b.z))
	return
}

// One object against the ray, h the nearest so far
@(private = "file")
ray_object :: proc(w: ^World, i: int, o, dir: [3]f32, h: ^Ray_Hit) {
	q := &w.query
	inst := &w.s.instances[i]
	rt := linalg.transpose(inst.turn)
	lo_, ld := rt * (o - inst.at), rt * dir
	shapes := w.s.protos[inst.proto].shapes[:]
	if inst.count <= QUERY_FEW || inst.proto == 0 && w.s.protos[0].exact { 	// (the loose ones come and go: no grid)
		for s in shapes[inst.first:][:inst.count] do if t, n, met := shape_ray(s, lo_, ld, h.t); met do h^ = {t, linalg.normalize(inst.turn * n), w.owners[i], true}
		return
	}
	// the kind's grid along the ray, its cells in order (Amanatides & Woo)
	k := query_kind(w, inst.proto)
	inv := [3]f32{1 / guard(ld.x), 1 / guard(ld.y), 1 / guard(ld.z)}
	t0, t1 := box_way(
		lo_,
		inv,
		k.lo,
		k.lo + [3]f32{f32(k.dims.x), f32(k.dims.y), f32(k.dims.z)} * q.cell,
	)
	if t0 > t1 || t0 >= h.t do return
	start := lo_ + ld * t0
	g: [3]int
	step: [3]int
	next, delta: [3]f32
	for a in 0 ..< 3 {
		g[a] = clamp(int(math.floor((start[a] - k.lo[a]) / q.cell)), 0, k.dims[a] - 1)
		step[a] = 1 if ld[a] > 0 else -1
		edge := k.lo[a] + f32(g[a] + (1 if ld[a] > 0 else 0)) * q.cell
		next[a] = (edge - lo_[a]) * inv[a] if ld[a] != 0 else math.F32_MAX
		delta[a] = abs(q.cell * inv[a]) if ld[a] != 0 else math.F32_MAX
	}
	for {
		c := (g.z * k.dims.y + g.y) * k.dims.x + g.x
		exit := min(next.x, next.y, next.z)
		for m in k.list[k.first[c]:k.first[c + 1]] {
			if int(m) < inst.first || int(m) >= inst.first + inst.count do continue
			b := &k.boxes[m]
			if a, z := box_way(lo_, inv, b[0] - 1e-3, b[1] + 1e-3); a > z || a >= h.t do continue
			if t, n, met := shape_ray(shapes[m], lo_, ld, h.t); met do h^ = {t, linalg.normalize(inst.turn * n), w.owners[i], true}
		}
		if h.t <= exit do return
		a := 0 if next.x <= next.y && next.x <= next.z else 1 if next.y <= next.z else 2
		g[a] += step[a]
		if g[a] < 0 || g[a] >= k.dims[a] || next[a] > t1 do return
		next[a] += delta[a]
	}
}

// The solid objects whose shapes' boxes meet the box lo..hi (world), appended to out once each.
overlap :: proc(w: ^World, lo, hi: [3]f32, out: ^[dynamic]Id) {
	q := &w.query
	if q.dirty do query_build(w)
	for m in q.movers {
		inst := &w.s.instances[w.slots[m]]
		if inst.lo.x > hi.x || inst.hi.x < lo.x || inst.lo.y > hi.y || inst.hi.y < lo.y || inst.lo.z > hi.z || inst.hi.z < lo.z do continue
		append(out, m)
	}
	for at := 0; at < len(q.tree.nodes); {
		n := &q.tree.nodes[at]
		if n.lo.x > hi.x ||
		   n.hi.x < lo.x ||
		   n.lo.y > hi.y ||
		   n.hi.y < lo.y ||
		   n.lo.z > hi.z ||
		   n.hi.z < lo.z {
			at = int(n.next)
			continue
		}
		at += 1
		if n.instance == scene.NO_INSTANCE do continue
		inst := &w.s.instances[n.instance]
		for s in w.s.protos[inst.proto].shapes[inst.first:][:inst.count] {
			slo, shi := scene.shape_bounds(s)
			mid, half := inst.at + inst.turn * ((slo + shi) / 2), (shi - slo) / 2
			wide := [3]f32 {
				linalg.dot(
					linalg.abs([3]f32{inst.turn[0, 0], inst.turn[0, 1], inst.turn[0, 2]}),
					half,
				),
				linalg.dot(
					linalg.abs([3]f32{inst.turn[1, 0], inst.turn[1, 1], inst.turn[1, 2]}),
					half,
				),
				linalg.dot(
					linalg.abs([3]f32{inst.turn[2, 0], inst.turn[2, 1], inst.turn[2, 2]}),
					half,
				),
			}
			if a, b := mid - wide, mid + wide; a.x > hi.x || b.x < lo.x || a.y > hi.y || b.y < lo.y || a.z > hi.z || b.z < lo.z do continue
			append(out, w.owners[n.instance])
			break
		}
	}
}

query_destroy :: proc(q: ^Query) {
	for &k in q.kinds do query_kind_drop(&k)
	delete(q.kinds)
	scene.object_tree_destroy(&q.tree)
	delete(q.movers)
	q^ = {}
}

@(private = "file")
query_kind_drop :: proc(k: ^Query_Kind) {
	delete(k.first)
	delete(k.list)
	delete(k.boxes)
	k^ = {}
}

// A solid object moved (world.move): out of the grid, once
@(private)
query_moved :: proc(w: ^World, id: Id) {
	if w.unsolid[id] do return
	for m in w.query.movers do if m == id do return
	append(&w.query.movers, id)
	w.query.dirty = true
}

// One gone or no longer solid
@(private)
query_gone :: proc(w: ^World, id: Id) {
	for m, i in w.query.movers do if m == id {
		unordered_remove(&w.query.movers, i)
		break
	}
	w.query.dirty = true
}

@(private)
query_build :: proc(w: ^World) {
	q := &w.query
	q.dirty = false
	q.built += 1
	q.cell = QUERY_CELL
	keep := make([]bool, len(w.s.instances), context.temp_allocator)
	for &k, i in keep do k = !w.unsolid[w.owners[i]]
	for m in q.movers do keep[w.slots[m]] = false
	scene.object_tree_build(&q.tree, &w.s, keep)
}

// A kind's grid, made when first asked for
@(private = "file")
query_kind :: proc(w: ^World, proto: int) -> ^Query_Kind {
	q := &w.query
	if len(q.kinds) < len(w.s.protos) do resize(&q.kinds, len(w.s.protos))
	k := &q.kinds[proto]
	if k.made do return k
	k.made = true
	shapes := w.s.protos[proto].shapes[:]
	k.boxes = make([][2][3]f32, len(shapes))
	lo := [3]f32{math.F32_MAX, math.F32_MAX, math.F32_MAX}
	hi := -lo
	for s, i in shapes {
		k.boxes[i][0], k.boxes[i][1] = scene.shape_bounds(s)
		lo, hi = linalg.min(lo, k.boxes[i][0]), linalg.max(hi, k.boxes[i][1])
	}
	k.lo = lo - q.cell
	for a in 0 ..< 3 do k.dims[a] = max(int(math.ceil((hi[a] + q.cell - k.lo[a]) / q.cell)), 1)
	n := k.dims.x * k.dims.y * k.dims.z
	k.first = make([]i32, n + 1)
	// counted, then placed
	for pass in 0 ..< 2 {
		if pass == 1 {
			total: i32 = 0
			for &f in k.first {
				c := f
				f = total
				total += c
			}
			resize(&k.list, int(total))
		}
		for box, i in k.boxes {
			a, _ := query_coords(q, k, box[0] - q.cell)
			b, _ := query_coords(q, k, box[1] + q.cell)
			for z in a.z ..= b.z do for y in a.y ..= b.y do for x in a.x ..= b.x {
				c := (z * k.dims.y + y) * k.dims.x + x
				if pass == 1 do k.list[k.first[c]] = i32(i)
				k.first[c] += 1
			}
		}
	}
	// first[c] now points past cell c's entries: shift back
	for c := n; c > 0; c -= 1 do k.first[c] = k.first[c - 1]
	k.first[0] = 0
	return k
}

@(private)
query_coords :: proc(q: ^Query, k: ^Query_Kind, p: [3]f32) -> (g: [3]int, inside: bool) {
	inside = true
	for a in 0 ..< 3 {
		v := int(math.floor((p[a] - k.lo[a]) / q.cell))
		if v < 0 || v >= k.dims[a] do inside = false
		g[a] = clamp(v, 0, k.dims[a] - 1)
	}
	return
}

@(private)
guard :: proc(x: f32) -> f32 {
	return x if abs(x) > 1e-12 else 1e-12
}

// A shape's distance at p (the prototype's frame): exact for spheres, capsules and boxes; for a
// convex shape the furthest of its planes and its box (never more than the true one)
shape_distance :: proc(s: sh.Shape, p: [3]f32) -> f32 {
	switch s.kind {
	case .Sphere:
		return linalg.length(p - s.center) - s.size.x
	case .Capsule:
		pa, ba := p - s.center, s.size - s.center
		h := clamp(linalg.dot(pa, ba) / max(linalg.dot(ba, ba), 1e-12), 0, 1)
		return linalg.length(pa - ba * h) - s.round
	case .Box, .Convex:
		q := p - s.center
		if s.turn != {} do q = linalg.transpose(s.turn) * q
		r := s.round if s.kind == .Box else 0
		e := linalg.abs(q) - (s.size - r)
		d := linalg.length(linalg.max(e, 0)) + min(max(e.x, e.y, e.z), 0) - r
		if s.kind == .Convex do for pl in s.planes do d = max(d, linalg.dot(pl.xyz, q) - pl.w)
		return d
	}
	return math.F32_MAX
}

// A ray against one shape (the prototype's frame; dir need not be unit), entering within (0, t_max):
// t and the normal (the prototype's frame). As lib/hit.slang's shape_hit.
shape_ray :: proc(s: sh.Shape, o, dir: [3]f32, t_max: f32) -> (t: f32, n: [3]f32, ok: bool) {
	switch s.kind {
	case .Sphere:
		oc := o - s.center
		a := linalg.dot(dir, dir)
		b, c := linalg.dot(oc, dir), linalg.dot(oc, oc) - s.size.x * s.size.x
		k := b * b - a * c
		if k < 0 do return
		t = (-b - math.sqrt(k)) / a
		if !(t > 0 && t < t_max) do return
		return t, linalg.normalize(oc + dir * t), true
	case .Capsule:
		// marched: few shapes are capsules and few rays meet them (the props)
		pa, pb := s.center, s.size
		lo := linalg.min(pa, pb) - s.round
		hi := linalg.max(pa, pb) + s.round
		inv := [3]f32{1 / guard(dir.x), 1 / guard(dir.y), 1 / guard(dir.z)}
		a, b := (lo - o) * inv, (hi - o) * inv
		t0 := max(max(min(a.x, b.x), min(a.y, b.y)), max(min(a.z, b.z), 0))
		t1 := min(min(max(a.x, b.x), max(a.y, b.y)), max(a.z, b.z), t_max)
		l := linalg.length(dir)
		for t = t0; t < t1; {
			d := shape_distance(s, o + dir * t)
			if d < 1e-4 {
				x := o + dir * t
				ba := pb - pa
				h := clamp(linalg.dot(x - pa, ba) / max(linalg.dot(ba, ba), 1e-12), 0, 1)
				return t, linalg.normalize(x - pa - ba * h), true
			}
			t += d / l
		}
		return
	case .Box, .Convex:
		q := o - s.center
		qd := dir
		if s.turn != {} {
			rt := linalg.transpose(s.turn)
			q, qd = rt * q, rt * qd
		}
		inv := [3]f32{1 / guard(qd.x), 1 / guard(qd.y), 1 / guard(qd.z)}
		a, b := (-s.size - q) * inv, (s.size - q) * inv
		mn, mx := linalg.min(a, b), linalg.max(a, b)
		tn := max(mn.x, mn.y, mn.z)
		tf := min(mx.x, mx.y, mx.z)
		nl :=
			[3]f32{-math.sign(qd.x), 0, 0} if tn == mn.x else [3]f32{0, -math.sign(qd.y), 0} if tn == mn.y else [3]f32{0, 0, -math.sign(qd.z)}
		if tn > tf || tf <= 0 || tn >= t_max do return
		if s.kind == .Convex {
			for pl in s.planes {
				denom, num := linalg.dot(pl.xyz, qd), pl.w - linalg.dot(pl.xyz, q)
				if abs(denom) < 1e-12 {
					if num < 0 do return
					continue
				}
				tp := num / denom
				if denom < 0 {
					if tp > tn {
						tn = tp
						nl = pl.xyz
					}
				} else {
					tf = min(tf, tp)
				}
			}
		}
		if !(tn <= tf && tn > 0 && tn < t_max) do return
		if s.turn != {} do nl = s.turn * nl
		return tn, nl, true
	}
	return
}
