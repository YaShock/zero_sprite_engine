package engine

import "base:intrinsics"
import "core:math"
import "core:slice"

// The 3D scene: objects that every look can see through vfx.scene_shape, e.g. to trace
// shadows and occlusion cast by every object on every other. Each object is a bounding
// sphere and a record of the game's values (what the look's object shape reads with
// vfx.scene_object: its kind, place, turn, size). The engine bins the objects into a grid
// over the scene, and the grid and the records go to the GPU once per frame, in a storage
// buffer that every look draw binds (binding 5; glsl/scene.glsl reads it).

// Values before the grid's cells (see glsl/scene.glsl)
@(private)
SCENE_HEADER :: 12

// Cells along each axis of the grid at most
@(private)
SCENE_MAX_CELLS :: 64

// Rings of empty cells around an empty cell counted at most (free_rings): a scene shape's
// distance grows by a cell per ring, and shadows step at most a quarter of the way anyway
@(private)
SCENE_MAX_RINGS :: 4

@(private)
Scene3D :: struct {
	values: [dynamic]f32, // as glsl/scene.glsl reads them
	cells:  [dynamic]i32, // scratch: entries per cell, then where each cell's entries go
	rings:  [dynamic]i32, // scratch: per cell, the rings of cells around it that list nothing
	rows:   [dynamic]u64, // scratch: sets of cells, a row along x per bit mask, for free_rings
}

@(private)
scene_3d: Scene3D

// Sets the 3D scene, replacing the last one: `records` holds `stride` values per object
// (len(spheres) objects), each object within its sphere (the GPU gets each record from a
// multiple of 4 values, padded, so vfx.scene_object4 reads from multiples of 4 cheaply). The grid's cells are `cell` wide
// (wider if the scene would need more than SCENE_MAX_CELLS along an axis), and an object is
// listed in every cell its sphere grown by `margin` touches: vfx.scene_shape sees no farther
// than the margin from a point (its distance is at most that), so the margin should cover
// what its users need, e.g. a light's size for the penumbra of a shadow. Objects that move
// are set again every frame.
set_scene_3d :: proc(
	records: []f32,
	stride: int,
	spheres: []Sphere,
	margin: f32,
	cell: f32 = 1,
) #no_bounds_check {
	count := len(spheres)
	assert(
		len(records) == count * stride,
		"set_scene_3d: one record of `stride` values per sphere",
	)
	s := &scene_3d
	clear(&s.values)
	if count == 0 {
		clear_scene_3d()
		return
	}
	// The grid over every sphere grown by the margin
	lo, hi :=
		Vec3{math.F32_MAX, math.F32_MAX, math.F32_MAX},
		-Vec3{math.F32_MAX, math.F32_MAX, math.F32_MAX}
	for sp in spheres {
		r := sp.radius + margin
		lo = {min(lo.x, sp.center.x - r), min(lo.y, sp.center.y - r), min(lo.z, sp.center.z - r)}
		hi = {max(hi.x, sp.center.x + r), max(hi.y, sp.center.y + r), max(hi.z, sp.center.z + r)}
	}
	size := hi - lo
	// (a little wider than the scene over SCENE_MAX_CELLS, so that rounding adds no cell)
	cell := max(cell, max(size.x, size.y, size.z) / (SCENE_MAX_CELLS - 0.01), 1e-3)
	dims := [3]int {
		clamp(int(math.ceil(size.x / cell)), 1, SCENE_MAX_CELLS),
		clamp(int(math.ceil(size.y / cell)), 1, SCENE_MAX_CELLS),
		clamp(int(math.ceil(size.z / cell)), 1, SCENE_MAX_CELLS),
	}
	cell_count := dims.x * dims.y * dims.z
	block := 4 + (stride + 3) / 4 * 4 // an object's sphere and record, each from a multiple of 4
	// The cells each object's grown sphere touches (its box, which may take a few more)
	span :: proc(c, r, lo, cell: f32, n: int) -> (first, last: int) {
		first = clamp(int(math.floor((c - r - lo) / cell)), 0, n - 1)
		last = clamp(int(math.floor((c + r - lo) / cell)), 0, n - 1)
		return
	}
	resize(&s.cells, cell_count + 1)
	slice.zero(s.cells[:])
	entries := 0
	for pass in 0 ..< 2 {
		for sp, k in spheres {
			r := sp.radius + margin
			x0, x1 := span(sp.center.x, r, lo.x, cell, dims.x)
			y0, y1 := span(sp.center.y, r, lo.y, cell, dims.y)
			z0, z1 := span(sp.center.z, r, lo.z, cell, dims.z)
			for z in z0 ..= z1 {
				for y in y0 ..= y1 {
					for x in x0 ..= x1 {
						i := x + dims.x * (y + dims.y * z)
						if pass == 0 {
							s.cells[i] += 1
							entries += 1
						} else {
							// s.cells[i] is where the cell's next entry goes, from its end down
							s.cells[i] -= 1
							s.values[s.cells[i]] = f32(k)
						}
					}
				}
			}
		}
		if pass == 0 {
			// The cells' entries one after the other: each cell's counts down from its end
			resize(&s.values, objects_at(cell_count, entries) + count * block)
			end := SCENE_HEADER + 2 * cell_count
			for i in 0 ..< cell_count {
				n := s.cells[i]
				s.values[SCENE_HEADER + 2 * i + 1] = f32(n)
				end += int(n)
				s.cells[i] = i32(end)
			}
		}
	}
	for i in 0 ..< cell_count {
		s.values[SCENE_HEADER + 2 * i] = f32(s.cells[i]) // the first entry, after counting down
	}
	// An empty cell's first entry is instead how far its empty space reaches: the rings of
	// cells around it, 1 + those listing nothing (from the counts, still in the values)
	free_rings(s, dims)
	for i in 0 ..< cell_count {
		if s.values[SCENE_HEADER + 2 * i + 1] == 0 {
			s.values[SCENE_HEADER + 2 * i] = f32(s.rings[i])
		}
	}
	header := [SCENE_HEADER]f32 {
		lo.x,
		lo.y,
		lo.z,
		cell,
		f32(dims.x),
		f32(dims.y),
		f32(dims.z),
		margin,
		f32(count),
		f32(stride),
		f32(objects_at(cell_count, entries)),
		f32(block),
	}
	copy(s.values[:], header[:])
	at := objects_at(cell_count, entries)
	for sp, k in spheres {
		o := s.values[at + k * block:]
		o[0], o[1], o[2], o[3] = sp.center.x, sp.center.y, sp.center.z, sp.radius
		copy(o[4:][:stride], records[k * stride:][:stride])
	}
}

// Per cell of the grid (dims, the counts of its entries in the scene's values), its distance
// in cells to the nearest cell that lists something, the greatest of the distances along the
// axes (0 for a cell that does; cells outside the grid list nothing), at most
// SCENE_MAX_RINGS + 1: the listing cells grown by one ring of cells at a time, each cell's
// distance the ring that first reaches it. A row of cells along x (at most SCENE_MAX_CELLS =
// 64) is one mask of bits, grown along x by shifting it and along y and z by its neighbors.
@(private)
free_rings :: proc(s: ^Scene3D, dims: [3]int) #no_bounds_check {
	#assert(SCENE_MAX_CELLS <= 64)
	rows := dims.y * dims.z
	resize(&s.rings, dims.x * rows)
	resize(&s.rows, 3 * rows)
	set, grown, next := s.rows[:rows], s.rows[rows:][:rows], s.rows[2 * rows:]
	full := ~u64(0) if dims.x == 64 else u64(1) << uint(dims.x) - 1
	for r in 0 ..< rows {
		mask: u64
		for x in 0 ..< dims.x {
			i := x + dims.x * r
			if s.values[SCENE_HEADER + 2 * i + 1] > 0 {
				mask |= u64(1) << uint(x)
				s.rings[i] = 0
			} else {
				s.rings[i] = SCENE_MAX_RINGS + 1
			}
		}
		set[r] = mask
	}
	for ring in 1 ..= SCENE_MAX_RINGS {
		for r in 0 ..< rows {
			grown[r] = (set[r] | set[r] << 1 | set[r] >> 1) & full
		}
		for z in 0 ..< dims.z {
			for y in 0 ..< dims.y {
				r := y + dims.y * z
				v := grown[r]
				if y > 0 {
					v |= grown[r - 1]
				}
				if y < dims.y - 1 {
					v |= grown[r + 1]
				}
				next[r] = v
			}
		}
		for r in 0 ..< rows {
			v := next[r]
			if r >= dims.y {
				v |= next[r - dims.y]
			}
			if r + dims.y < rows {
				v |= next[r + dims.y]
			}
			for reached := v &~ set[r]; reached != 0; reached &= reached - 1 {
				s.rings[int(intrinsics.count_trailing_zeros(reached)) + dims.x * r] = i32(ring)
			}
			grown[r] = v
		}
		set, grown = grown, set
	}
}

// Where the objects start in the scene's values, after the header, the cells and the index,
// at a multiple of 4 (glsl/scene.glsl reads their spheres and records four values at a time)
@(private)
objects_at :: proc(cell_count, entries: int) -> int {
	return (SCENE_HEADER + 2 * cell_count + entries + 3) / 4 * 4
}

// Empties the 3D scene: vfx.scene_shape then sees nothing
clear_scene_3d :: proc() {
	s := &scene_3d
	resize(&s.values, SCENE_HEADER)
	for &v in s.values {
		v = 0
	}
	s.values[3] = 1 // the cell size; no cells, so every point is outside the grid
	s.values[7] = 1e9 // and nothing is nearer than this
}

// The scene's values for the GPU (an empty scene until set_scene_3d)
@(private)
scene_3d_values :: proc() -> []f32 {
	if len(scene_3d.values) == 0 {
		clear_scene_3d()
	}
	return scene_3d.values[:]
}
