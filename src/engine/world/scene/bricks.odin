// S0c: distance bricks, built on the GPU at the start (shaders/brick_mark.slang, brick_fill.slang).
// Each prototype gets a grid of cells in its own frame, BRICK voxels a side; a cell a surface
// may cross gets a brick: the numbers of the shapes within a voxel of it, which the cell points at
// (rays meet them exactly), and, where something reads them (Distances), (BRICK + 1)³ corner
// samples of the distance in an R16F atlas. Instances share their prototype's bricks.
// 2026-12-27 (WORLD_IN_PIECES.md, stage 1): the rays never read the distances, the darkening in corners
// (gi_common's scene_ao, sky_open) alone does, in the GI's grids; and the lists had held whole copies of the shapes.
package scene

import eng "../gpu"
import "core:fmt"
import "core:math"
import "core:time"
import vk "vendor:vulkan"

BRICK :: 8 // voxels per cell side (shaders/lib/scene.slang)
SAMPLES :: BRICK + 1
ATLAS_X :: 64 // bricks along the atlas's x and y; its z grows with the count
ATLAS_Y :: 64

Gpu_Grid :: struct #packed {
	lo:          [3]f32,
	cell:        f32,
	dims:        [3]u32,
	first_cell:  u32,
	first_shape: u32,
	shape_count: u32,
	voxel:       f32,
	distances:   u32, // 1: its bricks have their samples
}
#assert(size_of(Gpu_Grid) == 48)

// The march's uniform buffer (shaders/lib/scene.slang, Top): what every lane of a warp reads alike.
MAX_GRIDS :: 256
LIT_GRIDS :: MAX_GRIDS / 2 // top.grids[LIT_GRIDS + proto]: the grid the GI's and AO's rays walk (shaders/lib/scene.slang)
Top_Block :: struct {
	instances: [TOP_INSTANCES]Gpu_Instance, // the first of the objects' table (lib/scene.slang's instance_at)
	grids:     [MAX_GRIDS]Gpu_Grid,
	counts:    [4]u32, // x: the objects' tree's nodes (objects.odin)
}
#assert(size_of(Top_Block) <= 65536)

Bricks :: struct {
	cells:                     eng.Buffer, // uint2 each (shaders/lib/scene.slang, Grid), then the bricks' lists: shape numbers in their prototypes
	top:                       eng.Buffer, // uniform: Top_Block (the first objects and the grids, for the march)
	atlas:                     eng.Image,
	sampler:                   vk.Sampler,
	n_cells, n_bricks, layers: int,
	overflowed:                int, // bricks whose near shapes overflowed the group's list
	n_sampled:                 int, // bricks with their distances
	listed:                    int, // the lists' entries
	cut:                       int, // cells whose list was cut at 255 shapes
	voxel, pad:                f32,
	ms:                        f64,
}

Distances :: enum {
	None,
	Lit, // the GI's and AO's grids
	All, // soft shadows, and the marches on the samples (NME_EXACT=off)
}

// pad (S2b, soft shadows): every point of an empty cell lies at least this far from any surface
// (more cells get bricks), and the grids reach this much further round the shapes. A penumbra
// needs the distance near a shadow ray wherever it may be under w·t (w the sun's angular
// radius, t along the ray); empty cells give only a bound.
// room: bytes the distances may take; more, and all is built again with voxels a quarter larger (coarser: so many times), up to 4
// times: the darkening in corners a little softer, the shapes and their shadows as exact as ever.
bricks_build :: proc(
	g: ^eng.Gpu,
	s: ^Scene,
	gs: ^Gpu_Scene,
	voxel: f32,
	distances: Distances,
	pad: f32 = 0,
	room := max(int),
	coarser: f32 = 1,
) -> (
	b: Bricks,
) {
	start := time.tick_now()
	b.voxel = voxel
	b.pad = pad
	cell := voxel * BRICK
	// each prototype's grid of the shapes shadow rays meet, then (only where they differ) of those
	// the GI's and AO's rays meet; lit[i] indexes grids
	grids := make([dynamic]Gpu_Grid, 0, 2 * len(s.protos), context.temp_allocator)
	lit := make([]int, len(s.protos), context.temp_allocator)
	for pass in 0 ..< 2 {
		for p, i in s.protos {
			first_shape := gs.first[i]
			voxel := p.voxel * coarser if p.voxel > 0 else voxel
			cell := voxel * BRICK
			if pass == 1 && p.lit == p.traced {
				lit[i] = i
				continue
			}
			if p.exact { 	// no cells: its instances' shapes are met exactly (INSTANCE_EXACT)
				append(
					&grids,
					Gpu_Grid {
						first_cell = u32(b.n_cells),
						first_shape = first_shape,
						shape_count = u32(len(p.shapes)),
						voxel = voxel,
					},
				)
				continue
			}
			lo := p.lo - voxel - pad // a voxel of room round the shapes (and the pad)
			dims: [3]u32
			for k in 0 ..< 3 do dims[k] = max(u32(math.ceil((p.hi[k] + voxel + pad - lo[k]) / cell)), 1)
			if pass == 1 do lit[i] = len(grids)
			append(
				&grids,
				Gpu_Grid {
					lo = lo,
					cell = cell,
					dims = dims,
					first_cell = u32(b.n_cells),
					first_shape = first_shape,
					shape_count = u32(p.traced if pass == 0 else p.lit),
					voxel = voxel,
					distances = 1 if distances == .All || distances == .Lit && (pass == 1 || p.lit == p.traced) else 0,
				},
			)
			b.n_cells += int(dims.x * dims.y * dims.z)
		}
	}
	table := eng.buffer_create(g, len(grids) * size_of(Gpu_Grid), {.STORAGE_BUFFER, .TRANSFER_DST})
	defer eng.buffer_destroy(g, &table)
	eng.buffer_upload(g, &table, ([^]byte)(raw_data(grids))[:len(grids) * size_of(Gpu_Grid)])
	marked := eng.buffer_create(g, max(b.n_cells, 1) * 8, {.STORAGE_BUFFER, .TRANSFER_SRC})
	defer eng.buffer_destroy(g, &marked)
	if len(gs.instances_cpu) > MAX_INSTANCES || len(s.protos) > LIT_GRIDS {
		fmt.panicf(
			"%d instances, %d prototypes: room for %d and %d",
			len(gs.instances_cpu),
			len(s.protos),
			MAX_INSTANCES,
			LIT_GRIDS,
		)
	}
	top := new(Top_Block, context.temp_allocator)
	copy(top.instances[:], gs.instances_cpu)
	top.counts.x = u32(len(gs.tree.nodes))
	for i in 0 ..< len(s.protos) {
		top.grids[i] = grids[i]
		top.grids[LIT_GRIDS + i] = grids[lit[i]]
	}
	b.top = eng.buffer_create(g, size_of(Top_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	eng.buffer_upload(g, &b.top, ([^]byte)(top)[:size_of(Top_Block)])
	brick_cell := eng.buffer_create(g, max(b.n_cells, 1) * 4, {.STORAGE_BUFFER}) // the sampled bricks' from its start, the others' from its end
	defer eng.buffer_destroy(g, &brick_cell)
	tally := eng.buffer_create(g, 32, {.STORAGE_BUFFER}, host = true)
	defer eng.buffer_destroy(g, &tally)
	counter := ([^]u32)(tally.mapped)
	for i in 0 ..< 8 do counter[i] = 0

	// 1: which cells get a brick
	if b.n_cells > 0 {
		mark := eng.compute_create(
			g,
			"brick_mark",
			[]eng.Binding{&gs.shapes, &gs.planes, &table, &marked, &brick_cell, &tally},
			16,
		)
		defer eng.compute_destroy(g, &mark)
		groups := u32((b.n_cells + 63) / 64)
		row := min(groups, 32768)
		push := [4]u32{u32(b.n_cells), u32(len(grids)), row * 64, transmute(u32)pad}
		eng.compute_once(g, &mark, {row, (groups + row - 1) / row, 1}, &push)
	}
	b.n_sampled = int(counter[0])
	b.n_bricks = b.n_sampled + int(counter[5])

	// 2: how many entries the lists take; then the cells with room for them behind, the lists and the samples
	b.layers = max((b.n_sampled + ATLAS_X * ATLAS_Y - 1) / (ATLAS_X * ATLAS_Y), 1)
	small := b.n_sampled == 0
	if bytes := b.layers * ATLAS_X * ATLAS_Y * SAMPLES * SAMPLES * SAMPLES * 2;
	   !small && bytes > room && coarser < 4 {
		fmt.printfln(
			"bricks: %.0f MB of distances for %.0f of room: voxels of %.1f cm instead of %.1f",
			f64(bytes) / 1e6,
			f64(room) / 1e6,
			voxel * 125,
			voxel * 100,
		)
		return bricks_build(g, s, gs, voxel * 1.25, distances, pad, room, coarser * 1.25)
	}
	ax, ay, az :=
		u32(1 if small else ATLAS_X * SAMPLES),
		u32(1 if small else ATLAS_Y * SAMPLES),
		u32(1 if small else b.layers * SAMPLES)
	b.atlas = eng.image_create(g, ax, ay, .R16_SFLOAT, {.STORAGE, .SAMPLED}, depth = az)
	eng.image_general(g, &b.atlas)
	b.sampler = eng.sampler_create(g)
	Fill :: struct {
		counts: [4]u32, // bricks, grids, groups a row, the pad
		more:   [4]u32, // the sampled bricks, the cells, 1: count the lists' entries alone
	}
	run :: proc(
		g: ^eng.Gpu,
		b: ^Bricks,
		gs: ^Gpu_Scene,
		table, brick_cell, cells, tally: ^eng.Buffer,
		grids: int,
		count: bool,
	) {
		if b.n_bricks == 0 do return
		fill := eng.compute_create(
			g,
			"brick_fill",
			[]eng.Binding {
				&gs.shapes,
				&gs.planes,
				table,
				brick_cell,
				&b.atlas,
				cells,
				cells,
				tally,
			},
			size_of(Fill),
		)
		defer eng.compute_destroy(g, &fill)
		n := u32(b.n_bricks)
		row := min(n, 32768)
		push := Fill {
			{n, u32(grids), row, transmute(u32)b.pad},
			{u32(b.n_sampled), u32(b.n_cells), 1 if count else 0, 0},
		}
		eng.compute_once(g, &fill, {row, (n + row - 1) / row, 1}, &push)
	}
	run(g, &b, gs, &table, &brick_cell, &marked, &tally, len(grids), true)
	b.listed = int(counter[2])
	first := 2 * b.n_cells // (counted in uints from the cells' start)
	if first + b.listed >= 1 << 24 do fmt.panicf("bricks: %d cells and %d list entries: more than a cell's 24 bits can point at", b.n_cells, b.listed)
	b.cells = eng.buffer_create(
		g,
		max(first + b.listed + 1, 2) * 4,
		{.STORAGE_BUFFER, .UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	if b.n_cells > 0 do eng.buffer_copy_once(g, &marked, &b.cells, b.n_cells * 8)
	for i in 1 ..< 5 do counter[i] = 0
	counter[2], counter[3] = u32(first), u32(first + b.listed)
	run(g, &b, gs, &table, &brick_cell, &b.cells, &tally, len(grids), false)
	b.overflowed = int(counter[1])
	b.cut = int(counter[4])
	b.ms = time.duration_milliseconds(time.tick_since(start))
	return
}

bricks_report :: proc(b: ^Bricks) {
	fmt.printfln(
		"bricks: voxel %.1f cm%s, %d cells, %d bricks (%.1f%%), %d with distances: %.1f MB; cells and lists (%.1f shapes a brick) %.1f MB; built in %.0f ms%s%s",
		b.voxel * 100,
		fmt.tprintf(", pad %.0f cm", b.pad * 100) if b.pad > 0 else "",
		b.n_cells,
		b.n_bricks,
		100 * f64(b.n_bricks) / f64(max(b.n_cells, 1)),
		b.n_sampled,
		f64(b.atlas.extent.width) *
		f64(b.atlas.extent.height) *
		f64(b.layers * SAMPLES if b.n_sampled > 0 else 1) *
		2 /
		1e6,
		f64(b.listed) / f64(max(b.n_bricks, 1)),
		f64(b.cells.size) / 1e6,
		b.ms,
		fmt.tprintf(" (%d lists cut at 255)", b.cut) if b.cut > 0 else "",
		fmt.tprintf(" (%d bricks listed all shapes)", b.overflowed) if b.overflowed > 0 else "",
	)
}

bricks_destroy :: proc(g: ^eng.Gpu, b: ^Bricks) {
	eng.buffer_destroy(g, &b.cells)
	eng.image_destroy(g, &b.atlas)
	eng.buffer_destroy(g, &b.top)
	vk.DestroySampler(g.device, b.sampler, nil)
}
