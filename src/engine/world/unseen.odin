// Shapes nobody sees are not drawn (COST_FOLLOWS_SIZE.md, stage 5; shaders/unseen.slang)
package world

import "core:slice"
import eng "gpu"
import "scene"

SEEN_FLAG :: 16384 // scene_resolve's p.counts.z: it notes the shapes it meets (counts.w: the frame's number)

// Asking costs about 0.13 ms whatever the scene, and saves about 0.0035 ms per 1,000 shapes placed (GTX 1070, 1440p at 85%):
// the maze's 9,300 lose 0.1 ms, the town's 66,000 win 0.1
UNSEEN_FROM :: 40_000

Unseen_Mode :: enum {
	Off, // every placed shape is drawn
	Auto, // those outside the view and behind others are left out, where there are enough to pay for asking
	Always, // (to test)
}

Unseen :: struct {
	mode:          Unseen_Mode,
	opened:        bool, // (made again with more room it keeps its mode)
	lists:         [2]eng.Buffer, // each round's shapes
	rest:          eng.Buffer, // those the second round asks
	found, counts: eng.Buffer, // the first round's before unseen_order puts them together
	args:          eng.Buffer, // its draw
	seen, bases:   eng.Buffer,
	slots:         [dynamic]i32, // per instance where its shapes begin in `seen` (-1: it has no place there)
	slot_next:     int,
	tiles, tiles4: eng.Image,
	pick, measure: eng.Compute,
	order:         eng.Compute,
	draw:          [2]eng.Compute,
	frame:         u32,
}

@(private)
unseen_open :: proc(w: ^World) {
	u, g := &w.unseen, w.g
	if !u.opened do switch eng.env("NME_UNSEEN") {
	case "off":
		u.mode = .Off
	case "always":
		u.mode = .Always
	case:
		u.mode = .Auto
	}
	u.opened = true
	clear(&u.slots)
	for &b in u.lists do b = eng.buffer_create(g, w.placed_room * 8, {.UNIFORM_TEXEL_BUFFER, .STORAGE_BUFFER})
	u.rest = eng.buffer_create(g, w.placed_room * 8, {.STORAGE_BUFFER})
	u.found = eng.buffer_create(g, (w.placed_room + 63) / 64 * 64 * 8, {.STORAGE_BUFFER})
	u.counts = eng.buffer_create(g, (w.placed_room + 63) / 64 * 4, {.STORAGE_BUFFER})
	u.args = eng.buffer_create(g, 48, {.STORAGE_BUFFER, .TRANSFER_DST, .INDIRECT_BUFFER})
	u.seen = eng.buffer_create(g, 2 * w.placed_room * 4, {.STORAGE_BUFFER, .TRANSFER_DST})
	u.bases = eng.buffer_create(g, scene.MAX_INSTANCES * 4, {.STORAGE_BUFFER, .TRANSFER_DST})
	eng.buffer_upload(
		g,
		&u.seen,
		slice.to_bytes(make([]u32, 2 * w.placed_room, context.temp_allocator)),
	)
	eng.buffer_upload(
		g,
		&u.bases,
		slice.to_bytes(make([]u32, scene.MAX_INSTANCES, context.temp_allocator)),
	)
	full := w.frame.extent
	u.tiles4 = eng.image_create(
		g,
		(full.width + 31) / 32,
		(full.height + 31) / 32,
		.R32_SFLOAT,
		{.STORAGE, .SAMPLED},
	)
	u.tiles = eng.image_create(
		g,
		u.tiles4.extent.width * 4,
		u.tiles4.extent.height * 4,
		.R32_SFLOAT,
		{.STORAGE, .SAMPLED},
	)
	eng.image_general(g, &u.tiles)
	eng.image_general(g, &u.tiles4)
	top, shapes, planes :=
		eng.Table{&w.bricks.top, &w.gs.instances},
		eng.Texels{&w.gs.shapes, .R32G32B32A32_UINT},
		eng.Texels{&w.gs.planes, .R32G32B32A32_SFLOAT}
	u.pick = eng.compute_create(
		g,
		"unseen",
		[]eng.Binding {
			top,
			shapes,
			planes,
			eng.Texels{&w.placed_list, .R32G32_UINT},
			&u.found,
			&u.lists[1],
			&u.args,
			&u.seen,
			&u.bases,
			eng.Sampled{&u.tiles, w.bricks.sampler},
			eng.Sampled{&u.tiles4, w.bricks.sampler},
			eng.Sampled{&w.depth, w.bricks.sampler},
			&u.rest,
			&u.counts,
		},
		size_of(Push),
	)
	u.order = eng.compute_create(
		g,
		"unseen_order",
		[]eng.Binding{&u.counts, &u.found, &u.lists[0], &u.args},
		8,
	)
	u.measure = eng.compute_create(
		g,
		"unseen_tiles",
		[]eng.Binding{eng.Sampled{&w.depth, w.bricks.sampler}, &u.tiles, &u.tiles4},
		16,
	)
	for &d, i in u.draw do d = eng.raster_create(g, "outline", []eng.Binding{top, shapes, planes, eng.Texels{&u.lists[i], .R32G32_UINT}}, size_of(Push), .R32G32_UINT, .D32_SFLOAT)
	u.draw[1].name = "outline_rest"
	forest_seen_make(w)
	u.frame = 16
}

@(private)
unseen_close :: proc(w: ^World) {
	u, g := &w.unseen, w.g
	for c in ([]^eng.Compute{&u.pick, &u.measure, &u.order, &u.draw[0], &u.draw[1]}) do eng.compute_destroy(g, c)
	for b in ([]^eng.Buffer{&u.lists[0], &u.lists[1], &u.rest, &u.found, &u.counts, &u.args, &u.seen, &u.bases}) do eng.buffer_destroy(g, b)
	eng.image_destroy(g, &u.tiles)
	eng.image_destroy(g, &u.tiles4)
}

unseen_runs :: proc(w: ^World) -> bool {
	return w.unseen.mode == .Always || w.unseen.mode == .Auto && w.n_placed >= UNSEEN_FROM
}

// Where each object's shapes begin in `seen`: a place for each that is drawn from its shapes, kept while it is (inside writes_begin
// and _end)
@(private)
unseen_bases :: proc(w: ^World) {
	u := &w.unseen
	if len(u.slots) != len(w.s.instances) {
		resize(&u.slots, len(w.s.instances))
		for &s in u.slots do s = -1
		u.slot_next = 0
	}
	for again in 0 ..< 2 {
		full := false
		for inst, i in w.s.instances {
			if i < len(w.pictures.far) && w.pictures.far[i] == .Far do u.slots[i] = -1
			else if u.slots[i] < 0 {
				if u.slot_next + inst.count > 2 * w.placed_room {
					full = true
					break
				}
				u.slots[i] = i32(u.slot_next)
				u.slot_next += inst.count
			}
		}
		if !full || again == 1 do break
		for &s in u.slots do s = -1 // (the places given back)
		u.slot_next = 0
	}
	bases := make([]u32, len(u.slots), context.temp_allocator)
	for s, i in u.slots do bases[i] = u32(max(s, 0))
	eng.buffer_write(w.g, &u.bases, 0, slice.to_bytes(bases))
}

// The placed shapes, the bodies and the far pictures drawn into w.ids
@(private)
shapes_draw :: proc(w: ^World, push: ^Push, view: [2]u32) {
	u, g := &w.unseen, w.g
	clear := [4]u32{0xffffffff, 0xffffffff, 0, 0}
	more := []eng.Raster_More {
		{program = &w.figure_pass, instances = w.n_figures},
		{program = &w.pictures.fade, instances = w.pictures.n_fading},
		{program = &w.pictures.draw, instances = w.pictures.n},
	}
	ground := eng.Raster_More{&w.land.draw, w.land.n_tiles, 32 * 32 * 6} // (first: what it hides is met no more)
	if !unseen_runs(w) {
		eng.raster_draw(
			g,
			&w.outline_pass,
			&w.ids,
			&w.depth,
			clear,
			36,
			w.n_placed,
			push,
			view,
			more,
			keep_depth = w.forest.on,
			first = ground,
		)
		return
	}
	u.frame += 1
	args := [12]u32{36, 0, 0, 0, 36, 0, 0, 0, 0, 1, 1, 0}
	eng.buffer_update(g, &u.args, slice.to_bytes(args[:]))
	own := push^
	own.counts = {w.n_placed, 0, 0, u.frame}
	eng.compute_run(g, &u.pick, (w.n_placed + 63) / 64 * 8, 8, &own)
	groups := (w.n_placed + 63) / 64
	eng.compute_run(g, &u.order, 8, 8, &[2]u32{groups, 0})
	eng.compute_run(g, &u.order, groups * 8, 8, &[2]u32{groups, 1})
	eng.raster_draw(
		g,
		&u.draw[0],
		&w.ids,
		&w.depth,
		clear,
		36,
		0,
		push,
		view,
		more,
		args = &u.args,
		keep_depth = true,
		first = ground,
	)
	eng.depth_to_read(g, &w.depth)
	size := [4]f32 {
		f32(view.x),
		f32(view.y),
		1 / f32(w.depth.extent.width),
		1 / f32(w.depth.extent.height),
	}
	eng.compute_run(g, &u.measure, (view.x + 31) / 32 * 8, (view.y + 31) / 32 * 8, &size)
	own.counts.y = 1
	eng.compute_run_indirect(g, &u.pick, &u.args, 32, &own)
	eng.raster_draw(
		g,
		&u.draw[1],
		&w.ids,
		&w.depth,
		clear,
		36,
		0,
		push,
		view,
		args = &u.args,
		args_at = 16,
		keep_depth = w.forest.on,
		onto = true,
	)
}
