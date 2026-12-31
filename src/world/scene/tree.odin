// Cost follows size, stage 2 (COST_FOLLOWS_SIZE.md, 2026-12-26): one tree over an object's own shapes, each part with
// what would be lost to the eye if one box wearing small pictures stood in for it. Nothing draws it yet: src/demos/count counts with it.
//
// tree_look sees the object from 14 sides, each pixel's ray meeting the shapes exactly: which shapes are seen at all, how
// much of each, which way it faces. tree_build then joins neighbours two by two, those that lose the least first.
package scene

import shade "../../shared/shade"
import sh "../../shared/shape"
import "core:math"
import "core:math/linalg"
import "core:slice"

TREE_VIEWS :: 14 // the 6 faces, then the 8 corners (the 4 upper ones first)
TREE_POINTS :: 48 // a part's surface points kept
TREE_SQUARES :: 16 // a stand-in's side wears a small picture of what it stands for (colour, facing, holes), this many squares each way

Tree_Ray :: #type proc(s: sh.Shape, o, dir: [3]f32, t_max: f32) -> (t: f32, n: [3]f32, ok: bool)

Tree_Point :: struct {
	p, n:  [3]f32,
	area:  f32, // (a part's points stand for as much each)
	color: [3]f32,
}

Tree_Loss :: enum {
	Form, // the box lies off the surface
	Squares, // finer than its picture
}

Tree_Node :: struct {
	kids:      [2]int, // -1: a shape of the object
	shape:     int, // its number (-1: a part)
	loss:      f32, // m: what is lost when its stand-in is drawn (a shape: 0, it is drawn as itself)
	parent:    int,
	views:     u32, // the sides it is seen from
	why:       Tree_Loss, // what its loss is (for the count)
	pinned:    bool, // glass and glowing things: never joined yet
	area:      f32,
	face:      int, // the axis most of its surface faces
	turn:      matrix[3, 3]f32, // the stand-in's axes, middle and half sizes
	mid, half: [3]f32,
	lo, hi:    [3]f32,
	points:    []Tree_Point,
}

Tree :: struct {
	nodes:   [dynamic]Tree_Node,
	roots:   [dynamic]int,
	seen:    int, // shapes seen from anywhere
	step:    f32, // m: the look's pixels
	covered: [TREE_VIEWS]f32, // m2: the object's outline from each side
	looks:   [TREE_VIEWS]Tree_Look,
}

Tree_Look :: struct {
	// what one side sees: the nearest shape in each pixel
	shape:  []i32,
	t:      []f32,
	w, h:   int,
	corner: [2]f32,
	back:   f32,
}

// Is this spot of a shape's surface seen from any side?
tree_seen :: proc(t: ^Tree, shape: int, p, n: [3]f32) -> bool {
	for l, k in t.looks {
		d := tree_dir(k)
		if linalg.dot(n, d) < 0.05 do continue
		u, v := tree_axes(d)
		x, y :=
			int((linalg.dot(p, u) - l.corner.x) / t.step),
			int((linalg.dot(p, v) - l.corner.y) / t.step)
		at := l.back - linalg.dot(p, d)
		if x < 0 || y < 0 || x >= l.w || y >= l.h do continue
		if q := y * l.w + x; int(l.shape[q]) == shape && abs(l.t[q] - at) < 6 * t.step do return true
	}
	return false
}

tree_dir :: proc(k: int) -> [3]f32 { 	// towards the eye
	if k < 6 {
		one: f32 = 1 if k % 2 == 0 else -1
		return {one, 0, 0} if k < 2 else {0, 0, one} if k < 4 else {0, one, 0} // (the four sides, then above and below)
	}
	c := k - 6
	return linalg.normalize(
		[3]f32{1 if c & 1 == 0 else -1, 1 if c < 4 else -1, 1 if c & 2 == 0 else -1},
	)
}

Tree_Pixel :: struct {
	t:     f32,
	shape: i32,
	n:     [3]f32,
}

tree_axes :: proc(d: [3]f32) -> (u, v: [3]f32) {
	u = linalg.normalize(linalg.cross([3]f32{0, 1, 0} if abs(d.y) < 0.9 else [3]f32{1, 0, 0}, d))
	return u, linalg.cross(d, u)
}

// shapes seen along -d, step m a pixel, over lo..hi: each pixel's nearest
// (flats: ray is world.shape_ray, and boxes and convex shapes are met by their planes, stepped from pixel to pixel;
// inside: only what lies in the box lo, hi: a piece of something larger)
tree_view :: proc(
	shapes: []sh.Shape,
	ray: Tree_Ray,
	d, lo, hi: [3]f32,
	step: f32,
	allocator := context.temp_allocator,
	inside := false,
	flats := false,
) -> (
	img: []Tree_Pixel,
	w, h: int,
	corner: [2]f32,
	back: f32,
) {
	u, v := tree_axes(d)
	rect :: proc(lo, hi, u, v, d: [3]f32) -> (a, b: [2]f32, far: f32) {
		a, b, far = 1e30, -1e30, -1e30
		for c in 0 ..< 8 {
			p := [3]f32 {
				hi.x if c & 1 != 0 else lo.x,
				hi.y if c & 2 != 0 else lo.y,
				hi.z if c & 4 != 0 else lo.z,
			}
			q := [2]f32{linalg.dot(p, u), linalg.dot(p, v)}
			a, b, far = linalg.min(a, q), linalg.max(b, q), max(far, linalg.dot(p, d))
		}
		return
	}
	a, b, far := rect(lo, hi, u, v, d)
	corner, back = a, far + 1
	w, h = int((b.x - a.x) / step) + 1, int((b.y - a.y) / step) + 1
	img = make([]Tree_Pixel, w * h, allocator)
	for &p in img do p = {1e30, -1, {}}
	// the nearest first, so what lies behind something met already is never asked
	Near :: struct {
		t: f32,
		i: i32,
	}
	order := make([]Near, len(shapes), allocator)
	defer delete(order, allocator)
	for s, i in shapes {
		slo, shi := shape_bounds(s)
		_, _, top := rect(slo, shi, u, v, d)
		order[i] = {back - top, i32(i)}
	}
	slice.sort_by(order, proc(a, b: Near) -> bool {return a.t < b.t || a.t == b.t && a.i < b.i})
	for near in order {
		i, s := near.i, shapes[near.i]
		slo, shi := shape_bounds(s)
		if inside {
			slo, shi = linalg.max(slo, lo), linalg.min(shi, hi)
			if slo.x > shi.x || slo.y > shi.y || slo.z > shi.z do continue
		}
		p, q, _ := rect(slo, shi, u, v, d)
		x0, x1 := max(int((p.x - a.x) / step), 0), min(int((q.x - a.x) / step), w - 1)
		y0, y1 := max(int((p.y - a.y) / step), 0), min(int((q.y - a.y) / step), h - 1)
		Side :: struct {
			n:       [3]f32,
			t, x, y: f32,
		} 	// where the pixels' rays cross a plane: t + x px + y py
		into, out: [64]Side // the planes they go in by, and out
		n_into, n_out := 0, 0
		by_sides := flats && (s.kind == .Box || s.kind == .Convex) && len(s.planes) <= 58
		if by_sides {
			turn := s.turn if s.turn != {} else 1
			back_ := linalg.transpose(turn)
			q := back_ * (u * (a.x + 0.5 * step) + v * (a.y + 0.5 * step) + d * back - s.center)
			qd, qu, qv := back_ * -d, back_ * u * step, back_ * v * step
			for k in 0 ..< 6 + (len(s.planes) if s.kind == .Convex else 0) {
				pl: [4]f32
				if k < 6 do pl[k / 2], pl.w = -1 if k & 1 != 0 else 1, s.size[k / 2]
				else do pl = s.planes[k - 6]
				to := linalg.dot(pl.xyz, qd)
				if abs(to) < 1e-7 do to = 1e-7 // (along the plane: it is crossed far away, on the right side)
				side := Side {
					turn * pl.xyz,
					(pl.w - linalg.dot(pl.xyz, q)) / to,
					-linalg.dot(pl.xyz, qu) / to,
					-linalg.dot(pl.xyz, qv) / to,
				}
				if to < 0 do into[n_into], n_into = side, n_into + 1
				else do out[n_out], n_out = side, n_out + 1
			}
		}
		for y in y0 ..= y1 do for x in x0 ..= x1 {
			px := &img[y * w + x]
			if px.t < near.t do continue
			if by_sides {
				fx, fy := f32(x), f32(y)
				tn, tf := f32(-1e30), px.t
				met := 0
				for &e, k in into[:n_into] do if t := e.t + e.x * fx + e.y * fy; t > tn do tn, met = t, k
				if tn >= tf do continue
				for &e in out[:n_out] do tf = min(tf, e.t + e.x * fx + e.y * fy)
				if tn > tf || tn <= 0 do continue
				if inside {
					p := u * (a.x + (fx + 0.5) * step) + v * (a.y + (fy + 0.5) * step) + d * (back - tn)
					if p.x < lo.x || p.y < lo.y || p.z < lo.z || p.x > hi.x || p.y > hi.y || p.z > hi.z do continue
				}
				px^ = {tn, i32(i), into[met].n}
				continue
			}
			o := u * (a.x + (f32(x) + 0.5) * step) + v * (a.y + (f32(y) + 0.5) * step) + d * back
			from, to: f32 = 0, px.t
			if inside do for k in 0 ..< 3 {
				if abs(d[k]) < 1e-6 do continue
				e, f := (o[k] - lo[k]) / d[k], (o[k] - hi[k]) / d[k]
				from, to = max(from, min(e, f)), min(to, max(e, f))
			}
			if from >= to do continue
			if t, n, ok := ray(s, o - d * from, -d, to - from); ok do px^ = {max(t, 0) + from, i32(i), n}
		}
	}
	return
}

@(private = "file")
side_of :: proc(q: [3]f32) -> int { 	// the box's side a normal (its axes) belongs to
	a := linalg.abs(q)
	k := 0 if a.x >= a.y && a.x >= a.z else 1 if a.y >= a.z else 2
	return 2 * k + (0 if q[k] >= 0 else 1)
}

// The stand-in's box in the axes turn, and how far the seen surface lies from it
@(private = "file")
box_of :: proc(points: []Tree_Point, turn: matrix[3, 3]f32) -> (lo, hi: [3]f32, off: f32) {
	rt := linalg.transpose(turn)
	lo, hi = 1e30, -1e30
	qs: [2 * TREE_POINTS]Tree_Point
	for p, i in points {
		q := Tree_Point{rt * p.p, rt * p.n, p.area, p.color}
		lo, hi = linalg.min(lo, q.p), linalg.max(hi, q.p)
		qs[i] = q
	}
	if len(points) == 0 do return {}, {}, 0
	offs: [2 * TREE_POINTS]f32
	for i in 0 ..< len(points) { 	// from the side it faces
		q := qs[i]
		s := side_of(q.n)
		offs[i] = hi[s / 2] - q.p[s / 2] if s % 2 == 0 else q.p[s / 2] - lo[s / 2]
	}
	o := offs[:len(points)]
	slice.sort(o)
	off = o[len(o) * 9 / 10]
	return
}

@(private = "file")
sorted3 :: proc(e: [3]f32) -> (long, wide: f32) {
	long = max(e.x, e.y, e.z)
	return long, e.x + e.y + e.z - long - min(e.x, e.y, e.z)
}

@(private = "file")
joined :: proc(a, b: ^Tree_Node, step: f32, store: []Tree_Point) -> (n: Tree_Node) {
	n.shape = -1
	n.area = a.area + b.area
	// as many points of each as its share of the surface (they lie in no order: the first ones do)
	na, nb := f32(len(a.points)), f32(len(b.points))
	most := min(na * n.area / max(a.area, 1e-9), nb * n.area / max(b.area, 1e-9), 2 * TREE_POINTS)
	ka, kb :=
		clamp(int(most * a.area / n.area + 0.5), 1, len(a.points)),
		clamp(int(most * b.area / n.area + 0.5), 1, len(b.points))
	copy(store, a.points[:ka])
	copy(store[ka:], b.points[:kb])
	n.points = store[:ka + kb]
	for &p in n.points do p.area = n.area / f32(ka + kb)
	n.views = a.views | b.views
	n.lo, n.hi = linalg.min(a.lo, b.lo), linalg.max(a.hi, b.hi)
	best := f32(1e30)
	off: f32
	for turn, i in ([3]matrix[3, 3]f32{a.turn, b.turn, 1}) {
		if i == 1 && b.turn == a.turn do continue
		lo, hi, o := box_of(n.points, turn)
		e := hi - lo
		if cost := o + 0.02 * (e.x + e.y + e.z); cost < best {
			best, off = cost, o
			n.turn, n.mid, n.half =
				turn, turn * ((lo + hi) / 2), linalg.max((hi - lo) / 2, step / 2)
		}
	}
	lose :: proc(n: ^Tree_Node, loss: f32, why: Tree_Loss) {if loss > n.loss do n.loss, n.why = loss, why}
	for c in ([2]^Tree_Node{a, b}) do lose(&n, c.loss, c.why)
	// the sides most of the surface faces lie at its mean, not at its outermost: what is under it stays under it
	r := linalg.transpose(n.turn)
	at, w: [6]f32
	for p in n.points {
		s := side_of(r * p.n)
		at[s] += (r * p.p)[s / 2] * p.area
		w[s] += p.area
	}
	thin := 0
	for k in 1 ..< 3 do if w[2 * k] + w[2 * k + 1] > w[2 * thin] + w[2 * thin + 1] do thin = k
	n.face = thin
	m := r * n.mid
	lo, hi := m[thin] - n.half[thin], m[thin] + n.half[thin]
	if w[2 * thin + 1] > 0 do lo = at[2 * thin + 1] / w[2 * thin + 1]
	if w[2 * thin] > 0 do hi = at[2 * thin] / w[2 * thin]
	if hi > lo {
		m[thin], n.half[thin] = (lo + hi) / 2, max((hi - lo) / 2, step / 2)
		n.mid = n.turn * m
	}
	// how far the seen surface lies from the side it faces: all of it but the odd point
	offs: [2 * TREE_POINTS]f32
	for p, i in n.points {
		s := side_of(r * p.n)
		q := (r * p.p - m)[s / 2]
		offs[i] = abs(n.half[s / 2] - (q if s % 2 == 0 else -q))
	}
	o := offs[:len(n.points)]
	slice.sort(o)
	off = o[len(o) - 1 - len(o) / 48]
	lose(&n, off, .Form)
	long, _ := sorted3(2 * n.half)
	lose(&n, long / TREE_SQUARES, .Squares)
	return
}

@(private = "file")
mix_points :: proc(p: []Tree_Point, seed: u32) { 	// into no order
	for k in 0 ..< len(p) {
		j := k + int(sh.pcg(sh.pcg(seed) + u32(k)) % u32(len(p) - k))
		p[k], p[j] = p[j], p[k]
	}
}

// The outermost points along the box's axes to the front: kept at every joining, or the boxes shrink with each
@(private = "file")
outer_first :: proc(p: []Tree_Point, turn: matrix[3, 3]f32) {
	rt := linalg.transpose(turn)
	for s in 0 ..< min(6, len(p)) {
		sign: f32 = 1 if s % 2 == 0 else -1
		m := s
		for k in s + 1 ..< len(p) do if sign * (rt * p[k].p)[s / 2] > sign * (rt * p[m].p)[s / 2] do m = k
		p[s], p[m] = p[m], p[s]
	}
}

// The object's tree. colors: each shape's, linear; pinned: those never joined
tree_build :: proc(
	shapes: []sh.Shape,
	colors: [][3]f32,
	pinned: []bool,
	ray: Tree_Ray,
) -> (
	t: Tree,
) {
	lo, hi := [3]f32{1e30, 1e30, 1e30}, [3]f32{-1e30, -1e30, -1e30}
	for s in shapes {
		a, b := shape_bounds(s)
		lo, hi = linalg.min(lo, a), linalg.max(hi, b)
	}
	e := hi - lo
	t.step = clamp(math.sqrt((e.x * e.y + e.y * e.z + e.z * e.x) / 3 / 400000), 0.005, 0.06)

	Seen :: struct {
		area:   f32,
		n:      int, // points met
		views:  u32,
		points: [TREE_POINTS]Tree_Point,
	}
	seen := make([]Seen, len(shapes))
	defer delete(seen)
	for k in 0 ..< TREE_VIEWS {
		d := tree_dir(k)
		img, w, h, corner, back := tree_view(shapes, ray, d, lo, hi, t.step, context.allocator)
		defer delete(img)
		u, v := tree_axes(d)
		look := Tree_Look{make([]i32, w * h), make([]f32, w * h), w, h, corner, back}
		for px, i in img do look.shape[i], look.t[i] = px.shape, px.t
		t.looks[k] = look
		for px, i in img do if px.shape >= 0 {
			t.covered[k] += t.step * t.step
			s := &seen[px.shape]
			s.views |= 1 << u32(k)
			facing: f32
			for j in 0 ..< TREE_VIEWS {
				c := max(linalg.dot(px.n, tree_dir(j)), 0)
				facing += c * c
			}
			at := u * (corner.x + (f32(i % w) + 0.5) * t.step) + v * (corner.y + (f32(i / w) + 0.5) * t.step) + d * (back - px.t)
			pt := Tree_Point{at, px.n, t.step * t.step * max(linalg.dot(px.n, d), 0) / max(facing, 0.1), colors[px.shape]}
			s.area += pt.area
			s.n += 1
			if s.n <= TREE_POINTS do s.points[s.n - 1] = pt
			else if j := int(sh.pcg(u32(s.n) * 7919 + u32(px.shape)) % u32(s.n)); j < TREE_POINTS do s.points[j] = pt // (any of them alike)
		}
	}

	live := make([dynamic]int)
	defer delete(live)
	for s, i in shapes {
		if seen[i].n == 0 do continue
		t.seen += 1
		n := Tree_Node {
			kids   = {-1, -1},
			shape  = i,
			parent = -1,
			views  = seen[i].views,
			pinned = pinned[i],
			area   = seen[i].area,
		}
		n.points = slice.clone(seen[i].points[:min(seen[i].n, TREE_POINTS)])
		mix_points(n.points, u32(i))
		for &p in n.points do p.area = seen[i].area / f32(len(n.points))
		n.lo, n.hi = 1e30, -1e30
		for p in n.points do n.lo, n.hi = linalg.min(n.lo, p.p), linalg.max(n.hi, p.p)
		n.turn = s.turn if s.turn != {} else 1
		outer_first(n.points, n.turn)
		a, b, _ := box_of(n.points, n.turn)
		n.mid, n.half = n.turn * ((a + b) / 2), linalg.max((b - a) / 2, t.step / 2)
		append(&t.nodes, n)
		if n.pinned do append(&t.roots, len(t.nodes) - 1)
		else do append(&live, len(t.nodes) - 1)
	}

	// joined two by two: each with the best of its nearest, where both agree
	NEAREST :: 8
	Best :: struct {
		with: int,
		cost: f32,
	}
	best := make([dynamic]Best, len(t.nodes))
	defer delete(best)
	for &b in best do b.with = -1
	gone := make([dynamic]bool, len(t.nodes))
	defer delete(gone)
	store: [2 * TREE_POINTS]Tree_Point
	for len(live) > 1 {
		for i in live {
			if b := best[i]; b.with >= 0 && !gone[b.with] do continue
			near: [NEAREST]Best
			for &x in near do x = {-1, 1e30}
			a := &t.nodes[i]
			for j in live do if j != i {
				b := &t.nodes[j]
				gap := linalg.max(linalg.max(a.lo - b.hi, b.lo - a.hi), [3]f32{})
				dm := (a.lo + a.hi - b.lo - b.hi) / 2
				d := linalg.dot(gap, gap) + 0.05 * linalg.dot(dm, dm)
				if d >= near[NEAREST - 1].cost do continue
				k := NEAREST - 1
				for ; k > 0 && near[k - 1].cost > d; k -= 1 do near[k] = near[k - 1]
				near[k] = {j, d}
			}
			best[i] = {-1, 1e30}
			for x in near do if x.with >= 0 {
				n := joined(a, &t.nodes[x.with], t.step, store[:])
				long, _ := sorted3(2 * n.half)
				if cost := n.loss + 0.05 * long; cost < best[i].cost do best[i] = {x.with, cost}
			}
		}
		pairs := make([dynamic][2]int, context.temp_allocator)
		for i in live do if b := best[i].with; b > i && best[b].with == i do append(&pairs, [2]int{i, b})
		if len(pairs) == 0 {
			least := live[0]
			for i in live do if best[i].cost < best[least].cost do least = i
			append(&pairs, [2]int{least, best[least].with})
		}
		for p in pairs {
			n := joined(&t.nodes[p[0]], &t.nodes[p[1]], t.step, store[:])
			n.kids, n.parent = p, -1
			mix_points(n.points, u32(len(t.nodes)))
			outer_first(n.points, n.turn)
			n.points = slice.clone(n.points[:min(len(n.points), TREE_POINTS)])
			for &q in n.points do q.area = n.area / f32(len(n.points))
			for k in p {
				gone[k] = true
				t.nodes[k].parent = len(t.nodes)
				delete(t.nodes[k].points)
				t.nodes[k].points = nil
			}
			append(&t.nodes, n)
			append(&best, Best{-1, 1e30})
			append(&gone, false)
			append(&live, len(t.nodes) - 1)
		}
		n := 0
		for i in live do if !gone[i] {
			live[n] = i
			n += 1
		}
		resize(&live, n)
	}
	for i in live do append(&t.roots, i)
	return
}

// The parts drawn when a loss of `allowed` m can't be seen
tree_cut :: proc(t: ^Tree, allowed: f32, allocator := context.temp_allocator) -> []int {
	out := make([dynamic]int, allocator)
	stack := make([dynamic]int, context.temp_allocator)
	append(&stack, ..t.roots[:])
	for len(stack) > 0 {
		i := pop(&stack)
		n := &t.nodes[i]
		if n.shape >= 0 || n.loss <= allowed do append(&out, i)
		else do append(&stack, n.kids[0], n.kids[1])
	}
	return out[:]
}

// The shapes under a part
tree_leaves :: proc(t: ^Tree, i: int, out: ^[dynamic]int) {
	n := &t.nodes[i]
	if n.shape >= 0 do append(out, n.shape)
	else do for k in n.kids do tree_leaves(t, k, out)
}

// A part's stand-in as a shape
tree_box :: proc(n: ^Tree_Node) -> sh.Shape {
	half := n.half
	if n.shape < 0 do for k in 0 ..< 3 do if k != n.face do half[k] += n.loss / 2 // over its neighbours' edges: no seams
	return {kind = .Box, center = n.mid, size = half, turn = n.turn}
}

tree_destroy :: proc(t: ^Tree) {
	for n in t.nodes do delete(n.points)
	for l in t.looks {
		delete(l.shape)
		delete(l.t)
	}
	delete(t.nodes)
	delete(t.roots)
}

// The shapes' colours as the tree takes them (linear), and which are glass or glow
tree_colors :: proc(s: ^Scene, shapes: []sh.Shape) -> (colors: [][3]f32, pinned: []bool) {
	colors, pinned = make([][3]f32, len(shapes)), make([]bool, len(shapes))
	for x, i in shapes {
		colors[i] = 0.5
		if x.material >= len(s.material_names) do continue
		name := s.material_names[x.material]
		m := s.file.materials[name]
		colors[i] = shade.linear(m.albedo)
		if sd, ok := s.surfaces[name]; ok {
			colors[i] = sd.mean
			if sd.blocks[0].x == 22 do colors[i] *= 1 + sd.blocks[3].x * (2 * f32(sh.pcg(u32(i)) & 0xffff) / 65535 - 1) // field stone: each its own tone (fieldstone.glsl)
		}
		pinned[i] = glass_material(s, name) || m.emission_strength > 0
	}
	return
}
