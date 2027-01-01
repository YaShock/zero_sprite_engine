package gen

// A house's recipes and variants (2026-12-25, the user), worked out when it is loaded or varied, so its file stays small and
// they fit whatever size a variant has:
//   "masonry"   the stone walls and the stone foot round the house, laid from stones (masonry.odin)
//   "tiles"     the roofs' tiles (tiles.odin)
//   "brickwork" chimneys up the walls, laid from bricks (brickwork.odin)
//   "variants"  choices, each with its options; one option of each is used. An option can give other materials (so other
//               colours and surfaces: the file's "looks" has them by name), other tiles or masonry, leave pieces out and
//               bring its own.
// Which option: "picked" in the file (choice's name -> option's); else house_mutate's seed (at random, by the options'
// weights); else the first.
// The stones and tiles become pieces of their own (House_Piece.made), after the others.

import sh "../shape"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"

House_Masonry :: struct {
	using _: Masonry, // (named _: the JSON reader then takes its keys as this struct's own)
	walls:   []string, // the ground storeys' materials that are laid from stones
	volumes: []int, // in these volumes only (the others' beams stand on their walls)
	foot:    struct {
		height, out: f32,
	}, 	// the stone foot round every volume: how high, how far its bed stands out
}

House_Choice :: struct {
	name:    string,
	options: []House_Option,
}

House_Option :: struct {
	name:      string,
	weight:    f32, // how often a seed takes it, against the others (0: 1)
	materials: map[string]string, // a material's name -> the one taken for it
	tiles:     Tiles, // (kind "": the house's)
	masonry:   House_Masonry, // (stone 0: the house's)
	leave:     []string, // names of pieces left out
	pieces:    []House_Piece, // its own (their materials: numbers in the file's list)
}

// The house as its file says, with an option of every choice. random: by seed where the file picks none
house_choose :: proc(
	source: ^House_Params,
	seed: u32 = 0,
	random := false,
	allocator := context.allocator,
) -> (
	p: House_Params,
) {
	p = source^
	p.source = source
	if len(p.variants) == 0 do return
	p.materials = slice.clone(source.materials, allocator)
	pieces := slice.clone_to_dynamic(source.pieces, allocator)
	for c, i in p.variants {
		if len(c.options) == 0 do continue
		at := 0
		if name, ok := p.picked[c.name]; ok {
			for o, j in c.options do if o.name == name do at = j
		} else if random {
			total: f32
			for o in c.options do total += o.weight if o.weight > 0 else 1
			x := f32(sh.pcg(sh.pcg(seed + 0x5eed) + u32(i))) / 4294967296.0 * total
			for o, j in c.options {
				at = j
				x -= o.weight if o.weight > 0 else 1
				if x < 0 do break
			}
		}
		o := c.options[at]
		for &m, j in p.materials do if to, ok := o.materials[source.materials[j]]; ok do m = to
		if o.tiles.kind != "" do p.tiles = o.tiles
		if o.masonry.stone.x > 0 do p.masonry = o.masonry
		#reverse for q, j in pieces do if slice.contains(o.leave, q.name) do ordered_remove(&pieces, j)
		append(&pieces, ..o.pieces)
	}
	p.pieces = pieces[:]
	return
}

// The recipes worked out: their shapes added to the pieces
house_expand :: proc(p: ^House_Params, allocator := context.allocator) {
	if p.tiles.kind == "" && p.masonry.stone.x <= 0 && len(p.brickwork.stacks) == 0 && len(p.brickwork.walls) == 0 do return
	pieces := slice.clone_to_dynamic(p.pieces, allocator)
	materials := slice.clone_to_dynamic(p.materials, allocator)
	number :: proc(materials: ^[dynamic]string, name: string) -> int {
		for m, i in materials do if m == name do return i
		append(materials, name)
		return len(materials) - 1
	}
	numbers :: proc(materials: ^[dynamic]string, names: []string) -> []int {
		out := make([]int, len(names), context.temp_allocator)
		for n, i in names do out[i] = number(materials, n)
		return out
	}
	add :: proc(pieces: ^[dynamic]House_Piece, name: string, shapes: []sh.Shape) {
		for s in shapes do append(pieces, House_Piece{name = name, material = s.material, made = true, shape = s})
	}
	if p.tiles.kind != "" {
		out := make([dynamic]sh.Shape, context.temp_allocator)
		roofs := make([]Roof_Tiles, len(p.tiles.roofs), context.temp_allocator)
		for r, i in p.tiles.roofs do roofs[i] = {number(&materials, r.roof), numbers(&materials, r.materials)}
		house_tiles(&out, p^, numbers(&materials, p.tiles.materials), roofs, allocator)
		add(&pieces, "RoofTile", out[:])
	}
	if p.masonry.stone.x > 0 {
		stones, beds :=
			make([dynamic]sh.Shape, context.temp_allocator),
			make([dynamic]sh.Shape, context.temp_allocator)
		house_masonry(
			&stones,
			&beds,
			p,
			numbers(&materials, p.masonry.materials),
			number(&materials, p.masonry.mortar),
			allocator,
		)
		add(&pieces, "StoneBed", beds[:])
		add(&pieces, "Stone", stones[:])
	}
	for s, i in p.brickwork.stacks {
		bricks := make([dynamic]sh.Shape, context.temp_allocator)
		brick_stack_lay(
			&bricks,
			p^,
			p.brickwork,
			s,
			numbers(&materials, p.brickwork.materials),
			number(&materials, p.brickwork.mortar),
			number(&materials, s.cap.material) if s.cap.thick > 0 else 0,
			u32(i) * 311 + 5,
			allocator,
		)
		add(&pieces, "Brick", bricks[:])
	}
	for w, i in p.brickwork.walls {
		bricks := make([dynamic]sh.Shape, context.temp_allocator)
		if w.old > 0 do old_wall_lay(&bricks, p^, w, numbers(&materials, w.materials), numbers(&materials, w.rare), u32(i) * 173 + 9, allocator)
		else do brick_wall_lay(&bricks, p^, p.brickwork, w, numbers(&materials, w.materials if len(w.materials) > 0 else p.brickwork.materials), u32(i) * 173 + 9)
		add(&pieces, "Brick", bricks[:])
	}
	p.pieces, p.materials = pieces[:], materials[:]
}

@(private)
Roof_Tiles :: struct {
	roof:      int, // a roof's material
	materials: []int, // its tiles'
}

@(private)
house_tiles :: proc(
	out: ^[dynamic]sh.Shape,
	p: House_Params,
	usual: []int,
	roofs: []Roof_Tiles,
	allocator := context.allocator,
) {
	tiles_of :: proc(roofs: []Roof_Tiles, usual: []int, roof: int) -> ([]int, bool) {
		for r in roofs do if r.roof == roof do return r.materials, true
		return usual, false
	}
	seed: u32 = 11
	slab :: proc(
		out: ^[dynamic]sh.Shape,
		p: House_Params,
		materials: []int,
		s: sh.Shape,
		vi: int,
		big: bool,
		seed: ^u32,
		allocator := context.allocator,
	) {
		faces := shape_faces(s)
		for f in faces {
			n := linalg.normalize(linalg.cross(f[1] - f[0], f[2] - f[0]))
			if n.y < 0.15 || n.y > 0.98 do continue
			lo, hi := f[0], f[0]
			for q in f do lo, hi = linalg.min(lo, q), linalg.max(hi, q)
			if linalg.length(hi - lo) < 0.3 do continue
			seed^ += 1
			from := len(out)
			tiles_lay(
				out,
				p.tiles,
				materials,
				f,
				n,
				0.03 if big else 0,
				1 if big else 0.8,
				seed^,
				allocator,
			)
			for i := len(out) - 1; i >= from; i -= 1 do if within_other(p, out[i], vi) do ordered_remove(out, i)
		}
	}
	covered := -1
	for v, vi in p.volumes {
		if v.roof.thickness <= 0 do continue
		b := storey_boxes(v)
		slabs := make([dynamic]sh.Shape, context.temp_allocator)
		roof(&slabs, p, v, b[len(b) - 1], context.temp_allocator)
		covered = v.roof.material
		materials, _ := tiles_of(roofs, usual, covered)
		for s in slabs do slab(out, p, materials, s, vi, true, &seed, allocator)
	}
	for pc in p.pieces { 	// little roofs among the pieces (a bay's)
		if pc.kind != "" || pc.made || len(pc.planes) == 0 do continue
		materials, listed := tiles_of(roofs, usual, pc.material)
		if pc.material != covered && !listed do continue
		s := piece_shape(p, pc, context.temp_allocator)
		slab(
			out,
			p,
			materials,
			s,
			pc.volume,
			listed && linalg.length(s.size) > 2.5,
			&seed,
			allocator,
		) // (a whole roof given as a piece: tiles of the full size)
	}
}

// Whether a shape lies wholly inside another volume (within its walls, under its roof): never seen
@(private)
within_other :: proc(p: House_Params, s: sh.Shape, vi: int) -> bool {
	other: for v, vj in p.volumes {
		if vj == vi do continue
		boxes := storey_boxes(v)
		b := boxes[len(boxes) - 1]
		half := half_span(v, b.lo, b.hi)
		mid := (b.lo + b.hi) / 2
		k := math.tan(math.to_radians(v.roof.pitch))
		for i in 0 ..< 8 {
			c :=
				s.center +
				s.turn *
					(s.size *
							{
									1 if i & 1 != 0 else -1,
									1 if i & 2 != 0 else -1,
									1 if i & 4 != 0 else -1,
								})
			across := abs(c.z - mid.z) if v.ridge == "x" else abs(c.x - mid.x)
			if c.x < b.lo.x || c.x > b.hi.x || c.z < b.lo.z || c.z > b.hi.z || c.y > b.hi.y + v.roof.lift + (half - across) * k - 0.04 do continue other
		}
		return true
	}
	return false
}

@(private)
house_masonry :: proc(
	stones, beds: ^[dynamic]sh.Shape,
	p: ^House_Params,
	materials: []int,
	mortar: int,
	allocator := context.allocator,
) {
	m := p.masonry
	ground := make([]Storey_Box, len(p.volumes), context.temp_allocator)
	for v, i in p.volumes do ground[i] = storey_boxes(v)[0]
	inside_other :: proc(ground: []Storey_Box, vi: int, q: [3]f32, e: f32) -> bool {
		for b, j in ground do if j != vi && q.x >= b.lo.x - e && q.x <= b.hi.x + e && q.z >= b.lo.z - e && q.z <= b.hi.z + e do return true
		return false
	}
	volumes := make([]House_Volume, len(p.volumes), allocator)
	copy(volumes, p.volumes)
	p.volumes = volumes
	for &v, vi in p.volumes {
		b := ground[vi]
		walled :=
			slice.contains(m.walls, p.materials[v.storeys[0].material]) &&
			slice.contains(m.volumes, vi)
		if walled { 	// its wall is the stones' bed
			v.storeys = slice.clone(v.storeys, allocator)
			v.storeys[0].material = mortar
		}
		for zone in 0 ..< 2 { 	// the foot of a wooden wall, or a whole wall of stone, straight to the ground (the user, 2026-12-25)
			y0, y1, bed := f32(0), m.foot.height, m.foot.out
			if zone == 1 do y0, y1, bed = 0, b.hi.y - b.lo.y, 0
			if zone == 0 && m.foot.height <= 0 || walled != (zone == 1) do continue
			corners := make([dynamic]Masonry_Corner, context.temp_allocator)
			corner_no: [2][2]int // [x side][z side]
			for sx in 0 ..< 2 do for sz in 0 ..< 2 {
				corner_no[sx][sz] = -1
				na, nb := [3]f32{f32(2 * sx - 1), 0, 0}, [3]f32{0, 0, f32(2 * sz - 1)}
				at := [3]f32{b.hi.x if sx == 1 else b.lo.x, b.lo.y, b.hi.z if sz == 1 else b.lo.z}
				free := true
				for d in ([3][2]f32{{0.3, 0.3}, {0.3, -0.3}, {-0.3, 0.3}}) do if inside_other(ground, vi, at + na * d.x + nb * d.y, 0.12) do free = false
				if !free do continue
				corner_no[sx][sz] = len(corners)
				append(&corners, Masonry_Corner{at + (na + nb) * bed, na, nb})
			}
			faces := make([dynamic]Masonry_Face, context.temp_allocator)
			for side in SIDES {
				f := facade_frame(b, side)
				s := 1 if side[1] == '1' else 0
				ends :=
					[2]int{corner_no[s][0], corner_no[s][1]} if side[0] == 'x' else {corner_no[0][s], corner_no[1][s]}
				holes := make([dynamic][4]f32, context.temp_allocator)
				for o in p.openings do if o.volume == vi && o.storey == 0 && o.side == side {
					h := o.hole if o.hole != {} else [4]f32{o.u[0], o.u[1], o.v[0], o.v[1]}
					append(&holes, h * {f.length, f.length, f.height, f.height})
				}
				n_open := len(holes)
				for pc in p.pieces do if pc.volume == vi && pc.storey == 0 && pc.side == side && pc.anchor == 0 && pc.frame == "" && strings.contains(pc.name, "Frame") { 	// their frames
					lo, hi := piece_span(pc)
					h := [4]f32{lo.x * f.length, hi.x * f.length, lo.y * f.height, hi.y * f.height}
					for &o in holes[:n_open] do if h.x < o.y + 0.3 && h.y > o.x - 0.3 do o = {min(o.x, h.x), max(o.y, h.y), min(o.z, h.z), max(o.w, h.w)}
				}
				for s in p.brickwork.stacks do if s.volume == vi && s.side == side { 	// a chimney: the stones end at it
					w := s.levels[0].width / 2 - 0.02
					append(&holes, [4]f32{f.length * s.u - w, f.length * s.u + w, 0, f.height})
				}
				// the stretches with no other volume before them
				STEP :: 0.01
				count := int(f.length / STEP)
				from := -1
				for i in 0 ..= count + 1 {
					t := f32(i) * STEP
					free :=
						i <= count &&
						!inside_other(
								ground,
								vi,
								f.o + f.along * t + f.out * (bed + 0.05),
								bed + 0.02 if zone == 0 else 0.001,
							)
					if free && from < 0 do from = i
					if free || from < 0 do continue
					a, z := f32(from) * STEP, min(f32(i - 1) * STEP, f.length)
					c := [2]int{ends[0] if from == 0 else -1, ends[1] if i > count else -1}
					if i > count do z = f.length
					from = -1
					if z - a < 0.1 do continue
					if c[0] >= 0 do a -= bed
					if c[1] >= 0 do z += bed
					face := Masonry_Face {
						o      = f.o + f.along * a + f.out * bed,
						along  = f.along,
						out    = f.out,
						length = z - a,
						corner = c,
					}
					face.holes = make([dynamic][4]f32, context.temp_allocator)
					for h in holes do if h.w > y0 && h.z < y1 && h.y > a && h.x < z do append(&face.holes, [4]f32{h.x - a - 0.005, h.y - a + 0.005, h.z, h.w})
					append(&faces, face)
					if zone == 1 && m.fill > 0 { 	// the mortar between the stones: over the wall, round its windows
						slab :: proc(
							beds: ^[dynamic]sh.Shape,
							face: Masonry_Face,
							u0, u1, v0, v1, fill: f32,
							mortar: int,
						) {
							if u1 - u0 < 0.01 || v1 - v0 < 0.01 do return
							p0 := face.o + face.along * u0 - face.out * 0.02 + {0, v0, 0}
							p1 := face.o + face.along * u1 + face.out * fill + {0, v1, 0}
							s := box(linalg.min(p0, p1), linalg.max(p0, p1), mortar)
							s.relief = true
							append(beds, s)
						}
						hs := face.holes[:]
						slice.sort_by(hs, proc(a, b: [4]f32) -> bool {return a.x < b.x})
						u := f32(0)
						for h in hs {
							slab(beds, face, u, h.x, y0, y1, m.fill, mortar)
							slab(beds, face, max(h.x, u), h.y, y0, h.z, m.fill, mortar)
							slab(beds, face, max(h.x, u), h.y, h.w, y1, m.fill, mortar)
							u = max(u, h.y)
						}
						slab(beds, face, u, face.length, y0, y1, m.fill, mortar)
					}
					if zone == 0 { 	// its bed, between the doors
						u := f32(0)
						sort := face.holes
						for g in 1 ..< len(sort) do for q := g; q > 0 && sort[q].x < sort[q - 1].x; q -= 1 do sort[q], sort[q - 1] = sort[q - 1], sort[q]
						for q in 0 ..= len(sort) {
							e := sort[q].x if q < len(sort) else face.length
							if e - u > 0.05 {
								p0 := face.o + f.along * u - f.out * (bed + 0.05)
								p1 :=
									face.o +
									f.along * e +
									f.out * m.fill +
									{0, y1 - (0.08 if m.kind == "boulders" else 0.03), 0}
								s := box(linalg.min(p0, p1), linalg.max(p0, p1), mortar)
								s.relief = true
								append(beds, s)
							}
							if q < len(sort) do u = sort[q].y
						}
					}
				}
			}
			seed := u32(vi * 2 + zone) * 977
			// (boulders: the lowest reach into the ground)
			if m.kind == "boulders" do boulders_lay(stones, m, materials, faces[:], corners[:], y0 + b.lo.y - 0.08, y1 + b.lo.y, zone == 0, seed, allocator)
			else do masonry_lay(stones, m, materials, faces[:], corners[:], y0 + b.lo.y, y1 + b.lo.y, seed, allocator)
		}
	}
}
