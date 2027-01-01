// Sun lists: which instances a ray towards the sun can meet, by where it starts. The sun's
// rays are parallel, so seen along the sun every instance's world box is a 2D shape on a plane
// across the sun; a grid on that plane lists in each cell the instances whose projected box
// covers it (the rectangle round its 8 projected corners: conservative). A shadow ray looks up
// its origin's cell and tests only those (scene_shadow); a ray starting outside the grid can
// meet nothing. Built on the CPU, at the start and (E1) again in a frame where instances moved.
//
// Measured before (walk at 1440p): of the shadow pass's 1.37 ms, the loop over all 19
// instances' boxes was 0.53.
package scene

import eng "../gpu"
import "core:math"
import "core:math/linalg"

SUN_GRID_MAX :: 256 // cells along each side at most

// The grid's frame, a uniform block (shaders/scene_shadow.slang's Sun_Grid)
Sun_Grid :: struct {
	u:     [4]f32, // xyz: the plane's first axis; w: the grid's corner along it
	v:     [4]f32, // the second axis, its corner
	dims:  [4]u32, // cells along u, v
	scale: [4]f32, // x: 1 / cell size (metres)
}

Sun_Lists :: struct {
	grid:  eng.Buffer, // uniform: Sun_Grid
	cells: eng.Buffer, // texel R32G32_UINT per cell: first id, count
	ids:   eng.Buffer, // texel R32_UINT: instance numbers, each cell's in a run
	n_ids: int,
	dims:  [2]u32,
	cell:  f32,
}

SUN_IDS_ROOM :: 1 << 20 // entries the lists may hold (E1: rebuilt while running, into buffers made once)

// pad: the instances' boxes grown by this much (soft shadows: the march reaches past the shapes)
sun_lists_build :: proc(g: ^eng.Gpu, s: ^Scene, to_sun: [3]f32, pad: f32 = 0) -> (out: Sun_Lists) {
	out.grid = eng.buffer_create(g, size_of(Sun_Grid), {.UNIFORM_BUFFER, .TRANSFER_DST})
	out.cells = eng.buffer_create(
		g,
		SUN_GRID_MAX * SUN_GRID_MAX * 8,
		{.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	out.ids = eng.buffer_create(g, SUN_IDS_ROOM * 4, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	grid, cells, ids := sun_lists_compute(&out, s, to_sun, pad)
	eng.buffer_upload(g, &out.grid, ([^]byte)(&grid)[:size_of(Sun_Grid)])
	eng.buffer_upload(g, &out.cells, slice_bytes(cells))
	eng.buffer_upload(g, &out.ids, slice_bytes(ids))
	return
}

// E1: the lists again for instances that moved, came or went, written inside the frame (between
// eng.writes_begin and writes_end). Built on the CPU (town_same's 30 instances: well under a ms).
sun_lists_update :: proc(g: ^eng.Gpu, l: ^Sun_Lists, s: ^Scene, to_sun: [3]f32, pad: f32 = 0) {
	grid, cells, ids := sun_lists_compute(l, s, to_sun, pad)
	eng.buffer_write(g, &l.grid, 0, ([^]byte)(&grid)[:size_of(Sun_Grid)])
	eng.buffer_write(g, &l.cells, 0, slice_bytes(cells))
	eng.buffer_write(g, &l.ids, 0, slice_bytes(ids))
}

// The grid and its lists (temp allocator); the counts into l
@(private)
sun_lists_compute :: proc(
	l: ^Sun_Lists,
	s: ^Scene,
	to_sun: [3]f32,
	pad: f32,
) -> (
	grid: Sun_Grid,
	cells: [][2]u32,
	ids: []u32,
) {
	d := linalg.normalize(to_sun)
	helper := [3]f32{0, 1, 0} if abs(d.y) < 0.9 else [3]f32{1, 0, 0}
	u := linalg.normalize(linalg.cross(helper, d))
	v := linalg.cross(d, u)

	// each instance's rectangle on the plane, and all of them
	rects := make([][4]f32, len(s.instances), context.temp_allocator) // min u, min v, max u, max v
	all := [4]f32{math.F32_MAX, math.F32_MAX, -math.F32_MAX, -math.F32_MAX}
	for inst, i in s.instances {
		r := [4]f32{math.F32_MAX, math.F32_MAX, -math.F32_MAX, -math.F32_MAX}
		if inst.limb {
			rects[i] = {0, 0, -1, -1}
			continue
		}
		for c in 0 ..< 8 {
			lo, hi := inst.lo - pad, inst.hi + pad
			p := [3]f32 {
				hi.x if c & 1 != 0 else lo.x,
				hi.y if c & 2 != 0 else lo.y,
				hi.z if c & 4 != 0 else lo.z,
			}
			pu, pv := linalg.dot(p, u), linalg.dot(p, v)
			r = {min(r[0], pu), min(r[1], pv), max(r[2], pu), max(r[3], pv)}
		}
		rects[i] = r
		all = {min(all[0], r[0]), min(all[1], r[1]), max(all[2], r[2]), max(all[3], r[3])}
	}
	if len(s.instances) == 0 do all = {0, 0, 1, 1}
	all += {-0.01, -0.01, 0.01, 0.01} // a margin, so edges fall inside
	cell := max(all[2] - all[0], all[3] - all[1]) / SUN_GRID_MAX
	cell = max(cell, 0.25)
	nu := min(u32(math.ceil((all[2] - all[0]) / cell)), SUN_GRID_MAX)
	nv := min(u32(math.ceil((all[3] - all[1]) / cell)), SUN_GRID_MAX)

	// count, then fill (counting sort by cell)
	counts := make([]u32, nu * nv, context.temp_allocator)
	cell_range :: proc(r, all: [4]f32, cell: f32, nu, nv: u32) -> (u0, v0, u1, v1: u32) {
		u0 = u32(clamp(math.floor((r[0] - all[0]) / cell), 0, f32(nu - 1)))
		v0 = u32(clamp(math.floor((r[1] - all[1]) / cell), 0, f32(nv - 1)))
		u1 = u32(clamp(math.floor((r[2] - all[0]) / cell), 0, f32(nu - 1)))
		v1 = u32(clamp(math.floor((r[3] - all[1]) / cell), 0, f32(nv - 1)))
		return
	}
	for r in rects {
		u0, v0, u1, v1 := cell_range(r, all, cell, nu, nv)
		for y in v0 ..= v1 do for x in u0 ..= u1 do counts[y * nu + x] += 1
	}
	cells = make([][2]u32, nu * nv, context.temp_allocator)
	total: u32
	for c, i in counts {
		cells[i] = {total, 0}
		total += c
	}
	if total > SUN_IDS_ROOM do panic("sun lists: more entries than SUN_IDS_ROOM")
	ids = make([]u32, max(total, 1), context.temp_allocator)
	for r, i in rects {
		u0, v0, u1, v1 := cell_range(r, all, cell, nu, nv)
		for y in v0 ..= v1 do for x in u0 ..= u1 {
			c := &cells[y * nu + x]
			ids[c.x + c.y] = u32(i)
			c.y += 1
		}
	}

	grid = Sun_Grid {
		u     = {u.x, u.y, u.z, all[0]},
		v     = {v.x, v.y, v.z, all[1]},
		dims  = {nu, nv, 0, 0},
		scale = {1 / cell, 0, 0, 0},
	}
	l.n_ids, l.dims, l.cell = int(total), {nu, nv}, cell
	return
}

sun_lists_destroy :: proc(g: ^eng.Gpu, l: ^Sun_Lists) {
	eng.buffer_destroy(g, &l.grid)
	eng.buffer_destroy(g, &l.cells)
	eng.buffer_destroy(g, &l.ids)
}
