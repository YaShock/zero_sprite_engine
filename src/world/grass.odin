// The meadow on a forest's open ground (GRASS.md): one map of a piece of it, 6.4 m across, that every pixel follows its own ray down into (shaders/lib/meadow_map.slang,
// in scene_shade), and real blades near the eye. The same grass as the preview's (run_wood.bat soft): the same shaders, the same recipe (../shared/object/meadow_soft.json)
package world

import "../shared/gen"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import eng "gpu"
import "scene"
import vk "vendor:vulkan"

GRASS_PLACES :: 1 << 14 // of 1.6 m (grass_pick.slang's MOST_PLACES)
GRASS_TILE, GRASS_HIGH :: f32(6.4), f32(0.85) // m: the piece; no blade is higher
GRASS_CELLS, GRASS_BLADES, GRASS_BUNCHES :: 1024, 48, 49152 // the piece's cells, places for blades in one; bunches of 4 drawn at most
GRASS_MAP, GRASS_LEVELS, GRASS_ROWS, GRASS_ROUND, GRASS_LOOKS :: 1024, 7, 7, 16, 8 // (lib/meadow_map.slang, meadow_tile.slang)

Meadow :: struct {
	on:                                          bool,
	grow, see, make_, mean, place, pick, field:  eng.Compute,
	draw:                                        [2]eng.Compute, // blades in three parts, in two
	map_:                                        eng.Pictures,
	round:                                       vk.Sampler,
	block, blades, means, args, places, bunches: eng.Buffer,
	what, deep:                                  eng.Image, // the map being made
	sums:                                        eng.Buffer,
	made:                                        int, // frames since it was made; 0: it is not yet
	light_due:                                   bool, // its mean light once more: the sun or the sky changed
}
@(private = "file")
Make :: struct {
	// the programs' that make it (shaders/wood/meadow_host.slang)
	size_time, eye, forward, right, up: [4]f32,
	more:                               [4]i32,
}

@(private)
grass_open :: proc(w: ^World) {
	f, g := &w.forest, w.g
	m := &f.meadow
	name := w.s.file.ground.grass
	if name != "" && eng.env("NME_GRASS") != "off" {
		data, err := os.read_entire_file(name, context.temp_allocator)
		if b, ok := gen.meadow_parse(data); err == nil && ok {
			f.b.grass = b
			m.on = true
		} else do fmt.eprintln("forest: can't read", name)
	}
	store :: proc(
		g: ^eng.Gpu,
		size: int,
		more: vk.BufferUsageFlags = {},
	) -> eng.Buffer {return eng.buffer_create(g, size, {.STORAGE_BUFFER, .TRANSFER_DST} + more)}
	m.means = store(g, 2 * GRASS_LEVELS * (GRASS_ROWS + 1) * GRASS_ROUND * 16)
	if !m.on do return // (without grass the shading names its mean still)
	m.map_ = eng.pictures_create(g, GRASS_MAP, 2)
	m.round = eng.sampler_slanted(g)
	m.block = eng.buffer_create(
		g,
		size_of(gen.Meadow_Block),
		{.UNIFORM_BUFFER, .STORAGE_BUFFER, .TRANSFER_DST},
	)
	eng.buffer_upload(g, &m.block, slice.bytes_from_ptr(&f.b.grass, size_of(gen.Meadow_Block)))
	m.blades = store(g, GRASS_CELLS * GRASS_BLADES * 16)
	m.args, m.places, m.bunches =
		store(g, 80, {.INDIRECT_BUFFER, .TRANSFER_SRC}),
		store(g, GRASS_PLACES * 32),
		store(g, GRASS_BUNCHES * 16)
	m.sums = store(g, GRASS_MAP * GRASS_MAP * 32)
	m.what = eng.image_create(g, GRASS_MAP, GRASS_MAP, .R32_UINT, {.STORAGE, .COLOR_ATTACHMENT})
	m.deep = eng.image_create(
		g,
		GRASS_MAP,
		GRASS_MAP,
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT, .SAMPLED},
	)
	eng.image_general(g, &m.what)
	own :: proc(m: ^Meadow, more: ..eng.Binding) -> []eng.Binding { 	// (1 to 5: the preview's own)
		return slice.concatenate(
			[][]eng.Binding {
				{eng.Uniform{&m.block}, &m.block, &m.block, &m.block, &m.block, &m.block},
				more,
			},
			context.temp_allocator,
		)
	}
	seen := eng.Sampled{&m.map_.seen, m.round}
	m.grow = eng.compute_create(g, "grass_grow", own(m, &m.blades), size_of(Make))
	m.see = eng.raster_create(
		g,
		"grass_see",
		own(m, &m.blades),
		size_of(Make),
		.R32_UINT,
		.D32_SFLOAT,
	)
	m.make_ = eng.compute_create(
		g,
		"grass_make",
		own(m, &m.what, eng.Sampled{&m.deep, w.bricks.sampler}, &m.sums, &m.map_.made),
		size_of(Make),
	)
	m.mean = eng.compute_create(
		g,
		"grass_mean",
		own(m, eng.Uniform{&w.light}, &w.sky_buf, &w.gs.materials, seen, &m.means),
		size_of(Make),
	)
	for &d, i in m.draw do d = eng.raster_create(g, fmt.tprintf("forest_grass%d", 3 - i), []eng.Binding{eng.Uniform{&f.block}, &m.blades, &m.bunches}, size_of(Push), .R32G32_UINT, .D32_SFLOAT)
	grass_bare(w)
}

@(private)
grass_close :: proc(w: ^World) {
	g, m := w.g, &w.forest.meadow
	eng.buffer_destroy(g, &m.means)
	if m.on {
		eng.pictures_destroy(g, &m.map_)
		vk.DestroySampler(g.device, m.round, nil)
		making_free(w)
		for c in ([]^eng.Compute{&m.mean, &m.place, &m.pick, &m.field, &m.draw[0], &m.draw[1]}) do if c.pipeline != 0 do eng.compute_destroy(g, c)
		for b in ([]^eng.Buffer{&m.block, &m.blades, &m.args, &m.places, &m.bunches}) do eng.buffer_destroy(g, b)
	}
	m^ = {}
}

@(private = "file")
making_free :: proc(w: ^World) { 	// what only its making needs: 40 MB
	g, m := w.g, &w.forest.meadow
	if m.sums.buffer == 0 do return
	eng.buffer_destroy(g, &m.sums)
	eng.image_destroy(g, &m.what); eng.image_destroy(g, &m.deep)
	eng.compute_destroy(
		g,
		&m.grow,
	); eng.compute_destroy(g, &m.see); eng.compute_destroy(g, &m.make_)
	m.sums = {}
}

@(private)
grass_seen_make :: proc(w: ^World) { 	// (with forest_seen's)
	f, g, m := &w.forest, w.g, &w.forest.meadow
	if !m.on do return
	for c, i in ([]^eng.Compute{&m.place, &m.pick}) {
		if c.pipeline != 0 do eng.compute_destroy(g, c)
		c^ = eng.compute_create(
			g,
			"grass_place" if i == 0 else "grass_pick",
			[]eng.Binding {
				eng.Uniform{&f.block},
				eng.Sampled{&w.land.image, w.bricks.sampler},
				eng.Uniform{&w.land.block},
				eng.Sampled{&f.canopy, w.bricks.sampler},
				eng.Uniform{&w.land.look},
				&w.unseen.tiles,
				&m.args,
				&m.bunches,
				&m.places,
				eng.Sampled{&m.map_.seen, m.round},
			},
			size_of(Push),
		)
	}
}

// The first frame: its map. And its mean light, again when the sun or the sky changed
@(private)
grass_frame :: proc(w: ^World) {
	g, m := w.g, &w.forest.meadow
	if !m.on do return
	if m.made > 0 {
		m.made += 1
		if m.made == 8 do making_free(w) // (no frame that uses it is on the card any more)
	} else {
		p: Make
		eng.compute_run(g, &m.grow, 32, 32, &p)
		eng.memory_barrier(
			g.cmd,
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
			{.VERTEX_SHADER},
			{.SHADER_STORAGE_READ},
		)
		p.size_time.w = GRASS_LOOKS
		p.eye = {0, 0, 0.25, GRASS_MAP}
		lo, hi := math.floor(f32(-0.6) / GRASS_TILE), math.ceil((GRASS_TILE + 0.6) / GRASS_TILE) // the copies that reach into the piece
		n := i32(hi - lo)
		p.more = {i32(lo), i32(lo), n, 0}
		for look in 0 ..< GRASS_LOOKS {
			p.right.w, p.up.w =
				math.mod(0.7548777 * f32(look + 1), 1) -
				0.5,
				math.mod(0.5698403 * f32(look + 1), 1) -
				0.5
			eng.raster_draw(
				g,
				&m.see,
				&m.what,
				&m.deep,
				{},
				GRASS_CELLS * GRASS_BLADES * 9,
				u32(n * n),
				&p,
				keep_depth = true,
			)
			eng.depth_to_read(g, &m.deep)
			q := p
			q.more = {0, 0, i32(look), 0}
			eng.compute_run(g, &m.make_, GRASS_MAP, GRASS_MAP, &q)
		}
		eng.pictures_shrink(g, &m.map_, 0)
		eng.pictures_shrink(g, &m.map_, 1)
		m.made, m.light_due = 1, true
	}
	if m.light_due {
		p: Make
		for then in 0 ..< i32(2) {
			p.more.w = then
			eng.compute_run(g, &m.mean, GRASS_ROUND, (GRASS_ROWS + 1) * GRASS_LEVELS, &p)
		}
		m.light_due = false
		eng.stamp(g, "(grass light)")
	}
}

// What stands on the ground, its form from above: no grass grows into it. Once, from the scene's objects
@(private)
grass_bare :: proc(w: ^World) {
	f := &w.forest
	paved := w.s.file.ground.paved
	for inst in w.s.instances {
		if inst.limb || inst.hangs > 0 || scene.machine(&w.s.protos[inst.proto]) do continue // (a machine flies away: grass grows there too)
		mid := (inst.lo + inst.hi) / 2
		if paved.half > 0 && linalg.length([2]f32{mid.x, mid.z} - paved.at) < 0.9 * paved.half do continue
		over := ground_height(w, {mid.x, mid.z})
		if inst.lo.y > over + 0.3 || inst.hi.y < over + 0.03 do continue
		x, z := inst.turn[0], inst.turn[2]
		if abs(inst.turn[1].y) < 0.95 { 	// lying: its box in the world
			append(
				&f.stand,
				[2][4]f32 {
					{mid.x, mid.z, (inst.hi.x - inst.lo.x) / 2, (inst.hi.z - inst.lo.z) / 2},
					{1, 0, 0, 0},
				},
			)
			continue
		}
		lo, hi := w.s.protos[inst.proto].lo, w.s.protos[inst.proto].hi
		if inst.count >= 0 && w.s.protos[inst.proto].exact { 	// a few shapes of the world's own
			lo, hi = inst.lo - inst.at, inst.hi - inst.at
			x, z = {1, 0, 0}, {0, 0, 1}
		}
		c := inst.at + inst.turn * ((lo + hi) / 2) if x != {1, 0, 0} else inst.at + (lo + hi) / 2
		half := [2]f32{hi.x - lo.x, hi.z - lo.z} / 2
		if min(half.x, half.y) > 2 do half -= 0.45 // (a house's eaves reach out over its walls)
		append(&f.stand, [2][4]f32{{c.x, c.z, half.x, half.y}, {x.x, x.z, 0, 0}})
	}
	fmt.printfln("grass: %d things stand on the ground", len(f.stand))
}

@(private)
grass_near :: proc(w: ^World, push: ^Push) { 	// of what stands there the nearest to the eye
	f := &w.forest
	paved := w.s.file.ground.paved
	eye, n := push.eye.xz, 0
	far: [FOREST_BARE]f32
	for s in f.stand {
		d := linalg.length(s[0].xy - eye) - linalg.length(s[0].zw)
		if d > f.b.grass.ends.y || (n == FOREST_BARE && d >= far[n - 1]) do continue
		k := min(n, FOREST_BARE - 1)
		for ; k > 0 && far[k - 1] > d; k -= 1 do far[k], f.b.bare[k] = far[k - 1], f.b.bare[k - 1]
		far[k], f.b.bare[k] = d, s
		n = min(n + 1, FOREST_BARE)
	}
	f.b.bare_n = {f32(n), paved.at.x, paved.at.y, paved.half}
}

// What light its pixels give back, after scene_resolve
@(private)
grass_light :: proc(w: ^World, push: ^Push, view: [2]u32) {
	g, m := w.g, &w.forest.meadow
	if !m.on do return
	if m.field.pipeline == 0 do m.field = eng.compute_create(g, "grass_field", []eng.Binding{eng.Uniform{&w.forest.block}, &w.vis, &w.faces, eng.Uniform{&w.light}, &w.sky_buf, &w.gs.materials, eng.Sampled{&m.map_.seen, m.round}, &m.means}, size_of(Push))
	eng.compute_run(g, &m.field, view.x, view.y, push)
}

// Its blades near the eye, onto the ground, the shapes and the trees
@(private)
grass_draw :: proc(w: ^World, push: ^Push, view: [2]u32) {
	f, g, m := &w.forest, w.g, &w.forest.meadow
	if !m.on do return
	reach := f.b.grass.ends.y
	high := 0.7 * max(push.eye.y - ground_height(w, push.eye.xz), 0) // (0.7: the ground may rise beside)
	if high > 12 do return // (looked down on they end at 10 m)
	reach = math.sqrt(max(reach * reach - high * high, 0))
	side := 8 * f.b.grass.blade.z
	lo, hi, _ := looked_at(push, reach, side)
	q := push^
	first, last := linalg.floor(lo / side), linalg.floor(hi / side) + 1
	q.counts = {u32(i32(first.x)), u32(i32(first.y)), u32(last.x - first.x), u32(last.y - first.y)}
	q.ground.w = 0
	start := [20]u32{0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0}
	eng.buffer_update(g, &m.args, slice.to_bytes(start[:]))
	eng.depth_to_read(g, &w.depth)
	eng.compute_run(g, &m.place, q.counts.z, q.counts.w, &q)
	eng.compute_run_indirect(g, &m.pick, &m.args, 64, &q)
	for &d, i in m.draw {
		eng.raster_draw(
			g,
			&d,
			&w.ids,
			&w.depth,
			{},
			0,
			0,
			&q,
			view,
			args = &m.args,
			args_at = 16 * i,
			keep_depth = true,
			onto = true,
		)
		if i == 0 do eng.depth_to_read(g, &w.depth)
	}
}
