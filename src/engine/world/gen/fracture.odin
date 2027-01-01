package gen

// Breakable boxes (E2, 2026-12-12): a box cut into Voronoi cells and hits that remove cells, and
// the convex piece each cell is. The reference definition is ../../courtyard/fracture/fracture.py
// (its docstring); ZSE's engine/field.odin (field_fracture, field_break, field_cell) and its
// courtyard's debris.odin (debris_piece, debris_corners) compute the same, which this is a port of,
// for NME and any program that needs the same cells.
//
// - The box is cut along its own axes into a grid: `layers` cells along its thinnest axis,
//   round(size / cell) along the others; each grid cell holds one seed, its middle moved by up to
//   `jitter` of a cell (from the shared hash, shape.pcg). Every point belongs to its nearest seed.
// - A hit removes every cell whose seed lies within radius × (0.8 + 0.4 r4) of its centre.
// - A cell's number is (k·ny + j)·nx + i.

import sh "../shape"
import "core:math"
import "core:math/linalg"

Fracture :: struct {
	cells:   [3]int, // along the box's axes
	lo, hi:  [3]f32, // the box (unturned)
	spacing: [3]f32, // a grid cell's size
	seeds:   [][3]f32, // per cell
	hash:    []u32, // per cell its r4 (the hit's test; a program's own random numbers: pcg it on)
	removed: []bool,
	seed:    u32,
}

// A plane of a cell: p is inside where dot(normal, p) <= offset; `outer` for the box's own faces
// (the rest lie between cells)
Plane :: struct {
	normal: [3]f32,
	offset: f32,
	outer:  bool,
}

// A convex piece cut from planes (convex_cut): its faces and corners about its centre of mass
Piece_Shape :: struct {
	planes: [dynamic][4]f32, // inside where dot(xyz, q) <= w; the box's own faces first
	outer:  int, // how many of planes are the box's own faces
	points: [dynamic][3]f32, // corners
	com:    [3]f32, // centre of mass (the planes' frame's origin), in the planes' first frame
	volume: f32,
	lo, hi: [3]f32, // the corners' box
}

fracture_unit :: proc(r: u32) -> f64 {
	return f64(r >> 8) / 16777216.0
}

// The box lo..hi cut into cells (fracture.py's Fracture)
fracture_make :: proc(
	lo, hi: [3]f32,
	cell: f32,
	layers: int,
	jitter: f32,
	seed: u32,
	allocator := context.allocator,
) -> (
	f: Fracture,
) {
	size := hi - lo
	thin := 0
	for k in 1 ..< 3 do if size[k] < size[thin] do thin = k
	for k in 0 ..< 3 do f.cells[k] = max(1, int(math.round(size[k] / cell)))
	f.cells[thin] = layers
	f.lo, f.hi, f.seed = lo, hi, seed
	f.spacing = size / [3]f32{f32(f.cells.x), f32(f.cells.y), f32(f.cells.z)}
	n := f.cells
	count := n.x * n.y * n.z
	f.seeds = make([][3]f32, count, allocator)
	f.hash = make([]u32, count, allocator)
	f.removed = make([]bool, count, allocator)
	start := sh.pcg(seed)
	for k in 0 ..< n.z do for j in 0 ..< n.y do for i in 0 ..< n.x {
		r1 := sh.pcg(u32(i) + sh.pcg(u32(j) + sh.pcg(u32(k) + start)))
		r2 := sh.pcg(r1)
		r3 := sh.pcg(r2)
		off := [3]f64{fracture_unit(r1), fracture_unit(r2), fracture_unit(r3)} - 0.5
		idx := [3]f64{f64(i), f64(j), f64(k)} + 0.5 + 2 * f64(jitter) * off
		c := (k * n.y + j) * n.x + i
		for a in 0 ..< 3 do f.seeds[c][a] = f32(f64(lo[a]) + idx[a] * f64(f.spacing[a]))
		f.hash[c] = sh.pcg(r3)
	}
	return
}

fracture_destroy :: proc(f: ^Fracture) {
	delete(f.seeds)
	delete(f.hash)
	delete(f.removed)
	f^ = {}
}

// Removes the cells left whose seed lies within radius × (0.8 + 0.4 r4) of center; their numbers
// appended to out (if given). Returns how many.
fracture_break :: proc(
	f: ^Fracture,
	center: [3]f32,
	radius: f32,
	out: ^[dynamic]int = nil,
) -> int {
	count := 0
	for q, c in f.seeds {
		if f.removed[c] do continue
		d := [3]f64{f64(q.x) - f64(center.x), f64(q.y) - f64(center.y), f64(q.z) - f64(center.z)} // in f64, as fracture.py
		if math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z) <
		   f64(radius) * (0.8 + 0.4 * fracture_unit(f.hash[c])) {
			f.removed[c] = true
			count += 1
			if out != nil do append(out, c)
		}
	}
	return count
}

fracture_mend :: proc(f: ^Fracture) {
	for &r in f.removed do r = false
}

fracture_grid :: proc(f: ^Fracture, cell: int) -> [3]int {
	n := f.cells
	return {cell % n.x, (cell / n.x) % n.y, cell / (n.x * n.y)}
}

// The planes that bound cell `cell`: the box's faces and the planes halfway to the seeds of the
// cells up to two away (more than needed; convex_cut keeps the faces)
fracture_planes :: proc(
	f: ^Fracture,
	cell: int,
	allocator := context.allocator,
) -> [dynamic]Plane {
	n := f.cells
	g := fracture_grid(f, cell)
	seed := f.seeds[cell]
	planes := make([dynamic]Plane, allocator)
	for a in 0 ..< 3 {
		m: [3]f32
		m[a] = 1
		append(&planes, Plane{m, f.hi[a], true})
		append(&planes, Plane{-m, -f.lo[a], true})
	}
	for z in max(0, g.z - 2) ..= min(n.z - 1, g.z + 2) do for y in max(0, g.y - 2) ..= min(n.y - 1, g.y + 2) do for x in max(0, g.x - 2) ..= min(n.x - 1, g.x + 2) {
		o := (z * n.y + y) * n.x + x
		if o == cell do continue
		m := linalg.normalize(f.seeds[o] - seed)
		append(&planes, Plane{m, linalg.dot(m, (f.seeds[o] + seed) / 2), false})
	}
	return planes
}

// The convex piece the planes bound around `inside` (a point in it): only planes near enough can
// touch it, so first those under `near` from it, then any closer than its farthest corner, until
// none is left (as ZSE's debris_piece). Its faces (planes with three corners on them), corners,
// centre of mass and volume.
convex_cut :: proc(
	all: []Plane,
	inside: [3]f32,
	near: f32,
	allocator := context.allocator,
) -> (
	p: Piece_Shape,
	ok: bool,
) {
	using_ := make([dynamic]Plane, context.temp_allocator)
	near := near
	for pl in all do if pl.outer || pl.offset - linalg.dot(pl.normal, inside) < near do append(&using_, pl)
	points: [dynamic][3]f32
	for _ in 0 ..< 4 {
		delete(points)
		points = convex_corners(using_[:], context.temp_allocator)
		if len(points) < 4 do return {}, false
		reach: f32 = 0
		for c in points do reach = max(reach, linalg.length(c - inside))
		added := false
		for pl in all {
			if pl.outer do continue
			dist := pl.offset - linalg.dot(pl.normal, inside)
			if dist >= near && dist < reach {
				append(&using_, pl)
				added = true
			}
		}
		near = max(near, reach)
		if !added do break
	}
	centre: [3]f32
	for c in points do centre += c
	centre /= f32(len(points))
	volume: f32 = 0
	mass_at: [3]f32
	faces := make([dynamic]int, context.temp_allocator)
	for pl, i in using_ {
		on := make([dynamic][3]f32, context.temp_allocator)
		for c in points do if abs(linalg.dot(pl.normal, c) - pl.offset) < 1e-4 do append(&on, c)
		if len(on) < 3 do continue
		append(&faces, i)
		// fanned from the face's middle into triangles, each a tetrahedron with the centre
		mid: [3]f32
		for c in on do mid += c
		mid /= f32(len(on))
		a := linalg.normalize(on[0] - mid)
		b := linalg.cross(pl.normal, a)
		angle :: proc(c, mid, a, b: [3]f32) -> f32 {return math.atan2(
				linalg.dot(c - mid, b),
				linalg.dot(c - mid, a),
			)}
		for i in 1 ..< len(on) do for j := i; j > 0 && angle(on[j], mid, a, b) < angle(on[j - 1], mid, a, b); j -= 1 do on[j], on[j - 1] = on[j - 1], on[j]
		for k in 1 ..< len(on) - 1 {
			t0, t1, t2 := on[0], on[k], on[k + 1]
			v := abs(linalg.dot(t0 - centre, linalg.cross(t1 - centre, t2 - centre))) / 6
			volume += v
			mass_at += v * (centre + t0 + t1 + t2) / 4
		}
	}
	if volume <= 1e-6 do return {}, false
	com := mass_at / volume
	p.com, p.volume = com, volume
	p.planes = make([dynamic][4]f32, allocator)
	for pass in 0 ..< 2 do for i in faces { 	// the box's own faces first
		pl := using_[i]
		if pl.outer != (pass == 0) do continue
		append(&p.planes, [4]f32{pl.normal.x, pl.normal.y, pl.normal.z, pl.offset - linalg.dot(pl.normal, com)})
		if pl.outer do p.outer += 1
	}
	p.points = make([dynamic][3]f32, allocator)
	p.lo, p.hi =
		{math.F32_MAX, math.F32_MAX, math.F32_MAX}, {-math.F32_MAX, -math.F32_MAX, -math.F32_MAX}
	for c in points {
		l := c - com
		append(&p.points, l)
		p.lo, p.hi = linalg.min(p.lo, l), linalg.max(p.hi, l)
	}
	return p, true
}

piece_destroy :: proc(p: ^Piece_Shape) {
	delete(p.planes)
	delete(p.points)
	p^ = {}
}

// Where three planes meet inside all of them: the corners
convex_corners :: proc(planes: []Plane, allocator := context.allocator) -> [dynamic][3]f32 {
	out := make([dynamic][3]f32, allocator)
	n := len(planes)
	for i in 0 ..< n do for j in i + 1 ..< n do for k in j + 1 ..< n {
		a, b, c := planes[i], planes[j], planes[k]
		bc := linalg.cross(b.normal, c.normal)
		det := linalg.dot(a.normal, bc)
		if abs(det) < 1e-6 do continue
		x := (bc * a.offset + linalg.cross(c.normal, a.normal) * b.offset + linalg.cross(a.normal, b.normal) * c.offset) / det
		inside := true
		for o in planes do if linalg.dot(o.normal, x) > o.offset + 1e-4 {
			inside = false
			break
		}
		if !inside do continue
		seen := false
		for y in out do if linalg.length(y - x) < 1e-4 {
			seen = true
			break
		}
		if !seen do append(&out, x)
	}
	return out
}
