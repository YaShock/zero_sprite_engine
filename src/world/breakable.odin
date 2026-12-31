package world

// E2 (2026-12-12): breakable boxes (rung 6a/6b: courtyard.json's east wall). A box of the world is
// cut into Voronoi cells by the shared formula (shared/gen/fracture.odin, as fracture.py and ZSE
// cut it) and hits remove cells. Nothing new is drawn: while whole the wall stays its one box;
// once broken it is rebuilt from the renderer's own shapes, all met exactly:
// - round each hole, a region: the box of its removed cells (merged where they meet), through the
//   whole thickness;
// - the wall outside the regions: a few plain boxes (the regions' edges cut it into rectangles,
//   merged into runs);
// - inside: every cell left whose piece reaches into a region, a convex shape of its own (its
//   faces between cells inner, in the core material). Such a cell may stick out of the region
//   into a box: both are solid there, so nothing shows.
// A hit's pieces (cell_piece) are the program's to throw (debris.odin).

import gen "../shared/gen"
import sh "../shared/shape"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:time"
import "scene"

Breakable :: struct {
	whole:          Id, // the box while whole (NO_ID while broken)
	lo, hi:         [3]f32,
	material, core: int, // scene numbers
	f:              gen.Fracture,
	near:           f32, // convex_cut's first reach
	cells:          []gen.Piece_Shape, // per cell its piece, once cut (cut[c])
	cut:            []bool,
	parts:          [dynamic]Id, // the boxes and cells standing for it while broken
	thin:           int, // its thinnest axis
}

// Makes object id (an unturned box of the world's: the file's boxes, world.box) breakable: cells
// about `cell` metres, `layers` through its thinnest axis, seeds moved by up to `jitter` of a cell
// (at most 0.25), from `seed`; broken faces in material core (by name). Returns its number.
breakable :: proc(
	w: ^World,
	id: Id,
	cell: f32,
	layers: int,
	jitter: f32,
	seed: u32,
	core: string,
) -> int {
	i := index(w, id)
	if i < 0 do return -1
	inst := w.s.instances[i]
	shape := w.s.protos[inst.proto].shapes[inst.first]
	if inst.proto != 0 ||
	   inst.count != 1 ||
	   shape.kind != .Box ||
	   inst.turn != linalg.MATRIX3F32_IDENTITY ||
	   (shape.turn != {} && shape.turn != linalg.MATRIX3F32_IDENTITY) {
		fmt.eprintln("world.breakable: needs an unturned box of the world's")
		return -1
	}
	b := Breakable {
		whole    = id,
		material = shape.material,
		core     = scene.material(&w.s, core),
	}
	b.lo, b.hi = inst.at + shape.center - shape.size, inst.at + shape.center + shape.size
	b.f = gen.fracture_make(b.lo, b.hi, cell, layers, jitter, seed)
	b.near = min(cell, 0.5)
	n := len(b.f.seeds)
	b.cells = make([]gen.Piece_Shape, n)
	b.cut = make([]bool, n)
	size := b.hi - b.lo
	for k in 1 ..< 3 do if size[k] < size[b.thin] do b.thin = k
	// every cell cut now (the courtyard's 1144: ~55 ms at load), so a hit costs little mid-game
	start := time.tick_now()
	for c in 0 ..< n do breakable_cut(&b, c)
	fmt.printfln(
		"breakable: %v cells cut in %.1f ms",
		b.f.cells,
		time.duration_milliseconds(time.tick_since(start)),
	)
	append(&w.breakables, b)
	return len(w.breakables) - 1
}

// A hit at center: removes the cells left whose seed lies within radius × (0.8 + 0.4 r) of it
// (their numbers appended to out, if given) and rebuilds the wall. Returns how many.
hit :: proc(w: ^World, b: int, center: [3]f32, radius: f32, out: ^[dynamic]int = nil) -> int {
	br := &w.breakables[b]
	n := gen.fracture_break(&br.f, center, radius, out)
	if n > 0 do breakable_rebuild(w, br)
	return n
}

// Makes it whole again
mend :: proc(w: ^World, b: int) {
	br := &w.breakables[b]
	gen.fracture_mend(&br.f)
	for id in br.parts do remove(w, id)
	clear(&br.parts)
	if br.whole == NO_ID do br.whole = add_shape(w, sh.Shape{kind = .Box, size = (br.hi - br.lo) / 2, material = br.material}, (br.lo + br.hi) / 2, linalg.MATRIX3F32_IDENTITY)
}

// Cell c's piece (world frame: com its centre of mass; planes and corners about it; the box's own
// faces first), the hash the hit's test used (a program's own random numbers: pcg it on) and its
// seed. Owned by the breakable: copy what you keep.
cell_piece :: proc(
	w: ^World,
	b: int,
	c: int,
) -> (
	p: ^gen.Piece_Shape,
	hash: u32,
	seed: [3]f32,
	ok: bool,
) {
	br := &w.breakables[b]
	if !breakable_cut(br, c) do return nil, 0, {}, false
	return &br.cells[c], br.f.hash[c], br.f.seeds[c], true
}

breakables_destroy :: proc(w: ^World) {
	for &b in w.breakables {
		for &p in b.cells do gen.piece_destroy(&p)
		delete(b.cells)
		delete(b.cut)
		delete(b.parts)
		gen.fracture_destroy(&b.f)
	}
	delete(w.breakables)
}

@(private)
breakable_cut :: proc(br: ^Breakable, c: int) -> bool {
	if !br.cut[c] {
		br.cut[c] = true
		planes := gen.fracture_planes(&br.f, c, context.temp_allocator)
		p, ok := gen.convex_cut(planes[:], br.f.seeds[c], br.near)
		if !ok do return false
		br.cells[c] = p
	}
	return br.cells[c].volume > 0
}

@(private)
breakable_rebuild :: proc(w: ^World, br: ^Breakable) {
	if br.whole != NO_ID {
		remove(w, br.whole)
		br.whole = NO_ID
	}
	for id in br.parts do remove(w, id)
	clear(&br.parts)
	f := &br.f
	thin := br.thin
	// the regions: the removed cells' boxes, merged where they meet, through the thickness
	regions := make([dynamic][2][3]f32, context.temp_allocator)
	for gone, c in f.removed {
		if !gone || !breakable_cut(br, c) do continue
		p := &br.cells[c]
		r := [2][3]f32{linalg.max(p.com + p.lo, br.lo), linalg.min(p.com + p.hi, br.hi)}
		r[0][thin], r[1][thin] = br.lo[thin], br.hi[thin]
		append(&regions, r)
	}
	for merged := true; merged; {
		merged = false
		outer: for i in 0 ..< len(regions) do for j in i + 1 ..< len(regions) {
			a, b := regions[i], regions[j]
			if a[0].x <= b[1].x && b[0].x <= a[1].x && a[0].y <= b[1].y && b[0].y <= a[1].y && a[0].z <= b[1].z && b[0].z <= a[1].z {
				regions[i] = {linalg.min(a[0], b[0]), linalg.max(a[1], b[1])}
				unordered_remove(&regions, j)
				merged = true
				break outer
			}
		}
	}
	// the boxes: the wall's two long axes cut at the regions' edges into rectangles; those outside
	// every region merged into runs along u, then runs alike along v
	u, v := (thin + 1) % 3, (thin + 2) % 3
	cu := make([dynamic]f32, context.temp_allocator)
	cv := make([dynamic]f32, context.temp_allocator)
	append(&cu, br.lo[u], br.hi[u])
	append(&cv, br.lo[v], br.hi[v])
	for r in regions do append(&cu, r[0][u], r[1][u])
	for r in regions do append(&cv, r[0][v], r[1][v])
	slice.sort(cu[:])
	slice.sort(cv[:])
	cu_ := slice.unique(cu[:])
	cv_ := slice.unique(cv[:])
	nu, nv := len(cu_) - 1, len(cv_) - 1
	free := make([]bool, nu * nv, context.temp_allocator)
	for j in 0 ..< nv do for i in 0 ..< nu {
		mu, mv := (cu_[i] + cu_[i + 1]) / 2, (cv_[j] + cv_[j + 1]) / 2
		inside := false
		for r in regions do if mu > r[0][u] && mu < r[1][u] && mv > r[0][v] && mv < r[1][v] do inside = true
		free[j * nu + i] = !inside
	}
	Run :: struct {
		i0, i1, j0, j1: int,
	}
	runs := make([dynamic]Run, context.temp_allocator)
	for j in 0 ..< nv {
		for i := 0; i < nu; {
			if !free[j * nu + i] {
				i += 1
				continue
			}
			i0 := i
			for i < nu && free[j * nu + i] do i += 1
			// the same run in the row below: grow it
			grown := false
			for &r in runs do if r.j1 == j && r.i0 == i0 && r.i1 == i {
				r.j1 = j + 1
				grown = true
			}
			if !grown do append(&runs, Run{i0, i, j, j + 1})
		}
	}
	for r in runs {
		lo, hi := br.lo, br.hi
		lo[u], hi[u] = cu_[r.i0], cu_[r.i1]
		lo[v], hi[v] = cv_[r.j0], cv_[r.j1]
		id := add_shape(
			w,
			sh.Shape{kind = .Box, size = (hi - lo) / 2, material = br.material},
			(lo + hi) / 2,
			linalg.MATRIX3F32_IDENTITY,
		)
		if id != NO_ID do append(&br.parts, id)
	}
	// the cells left that reach into a region (a cell lies within a spacing and a half of its seed)
	n := f.cells
	reach := 1.5 * f.spacing
	added := make([]bool, len(f.seeds), context.temp_allocator)
	boxes, cells, lost := len(br.parts), 0, 0
	for r in regions {
		lo_g, hi_g: [3]int
		for a in 0 ..< 3 {
			lo_g[a] = clamp(
				int(math.floor((r[0][a] - reach[a] - f.lo[a]) / f.spacing[a])),
				0,
				n[a] - 1,
			)
			hi_g[a] = clamp(
				int(math.floor((r[1][a] + reach[a] - f.lo[a]) / f.spacing[a])),
				0,
				n[a] - 1,
			)
		}
		for z in lo_g.z ..= hi_g.z do for y in lo_g.y ..= hi_g.y do for x in lo_g.x ..= hi_g.x {
			c := (z * n.y + y) * n.x + x
			if f.removed[c] || added[c] || !breakable_cut(br, c) do continue
			p := &br.cells[c]
			a, b := p.com + p.lo, p.com + p.hi
			if a.x >= r[1].x || b.x <= r[0].x || a.y >= r[1].y || b.y <= r[0].y || a.z >= r[1].z || b.z <= r[0].z do continue
			added[c] = true
			id := convex(w, p.com, linalg.MATRIX3F32_IDENTITY, p.planes[:], p.outer, p.lo, p.hi, br.material, br.core)
			if id == NO_ID {
				lost += 1
				continue
			}
			append(&br.parts, id)
			cells += 1
		}
	}
	fmt.printfln(
		"breakable: %d holes' regions, %d boxes, %d cells as shapes%s; %d objects in the world",
		len(regions),
		boxes,
		cells,
		fmt.tprintf(" (%d LOST: no room)", lost) if lost > 0 else "",
		count(w),
	)
}
