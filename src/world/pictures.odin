// Far objects drawn from the engine's own pictures of them (COST_FOLLOWS_SIZE.md, stage 3; scene/pictures.odin makes them,
// lib/picture.slang draws them): an object of many shapes whose picture's squares are no larger than a drawn pixel is one box, its
// shapes left out. Its shadow, the light bouncing off it and the CPU's queries stay those of its shapes.
package world

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:time"
import eng "gpu"
import "scene"

PICTURE_SHAPES :: 500 // fewer: they cost less than they show
PICTURE_ACROSS :: 16 // m: anything longer or wider is cut into pieces no larger, each with its own pictures
PICTURE_OVER :: 0.3 // m: a piece's pictures go that far past the cut, so no square between two of them stays empty
PICTURE_ROWS :: 16384 // pieces in a frame (a row's number has 16 bits: pictures_fading)
PICTURE_FADE :: 0.08 // of the distance it takes over at: that far on, its shapes still drawn, each pixel takes the one or the other
PICTURE_BLEND :: [2]f32{0.6, 1} // of that distance: from the first to the second a house drawn from its shapes takes its light more and more from its picture (scene_faces_near)
PICTURE_LATER :: 100e6 // bytes left for what grows with the first viewer: the shadow map's tiles, the lists of shapes
PICTURE_FINE :: 0.5 // of the frame's pixels to a square at the finest, before the next coarser copy comes in

Picture_Kind :: struct {
	step:   f32, // a square's side (m)
	views:  [scene.PICTURE_VIEWS][4][4]f32,
	lo, hi: [3]f32, // what it shows, in the object's frame
}

Picture_Set :: struct {
	// an object's: cut.x x cut.y pieces along x and z, one after another in `kinds` (0: none)
	first: int,
	cut:   [2]int,
}

Pictures :: struct {
	on, made:                            bool,
	finest:                              int, // the finest of the levels kept: 0, or more where the card has little room (pictures_fit)
	kinds:                               [dynamic]Picture_Kind,
	sets:                                []Picture_Set, // per prototype
	views, depths, tiles, squares, list: eng.Buffer, // tiles: where each 8 x 8 squares are in the two (0: nothing there, stored once for all)
	far:                                 [dynamic]Far_State, // per instance
	n:                                   u32, // so many this frame
	draw, resolve:                       eng.Compute,
	fading:                              eng.Buffer, // the shapes of what is between the two, as World.placed_list; the high half of a shape's number: its row in `list`
	n_fading:                            u32,
	fade:                                eng.Compute, // draws them
	near:                                eng.Buffer, // Far_Rows: near_px in the first, then one an instance (w[3]: how much its shapes show of the picture; lo.w, hi.w: its pieces' first row, its cut), then the pieces of those cut
	n_near:                              int, // so many do
	near_was:                            [dynamic]int, // the instances with a row in it
	near_px:                             [4]u32, // the part of the drawn picture they are in: its corner, its size
	blend:                               eng.Compute, // blends them
	px:                                  [4]u32, // the part of the drawn picture the n are in (x0, y0, x1, y1, in blocks of 8 x 8): `resolve` runs there alone
}

Far_State :: enum u8 {
	Near, // its shapes
	Fading, // both
	Far, // its picture
}

Far_Row :: struct #packed {
	// lib/picture.slang's Far
	instance, kind_level_material, views: u32,
	fade:                                 f32,
	w:                                    [4]f32, // how much of each of the three; w: the picture's share of the pixels
	lo, hi:                               [4]f32,
}

// The far pictures on or off, live (NME_PICTURES=off at the start; the town menu). The first time they are made, or read from the store
pictures_set :: proc(w: ^World, on: bool) {
	p := &w.pictures
	p.on = on && w.raster && w.faces_pass.pipeline != 0
	w.placed_eye = 1e9
	if !p.on do clear(&p.far)
	if !p.on || p.made do return
	p.made = true
	start := time.tick_now()
	n_kept := 0 // objects' found in the store (picture_store.odin)
	p.sets = make([]Picture_Set, len(w.s.protos))
	depths := make([dynamic]u16, 64, context.allocator)
	squares := make([dynamic][2]u32, 64, context.allocator)
	tiles := make([dynamic]u32, context.allocator)
	views := make([dynamic][4]f32, context.allocator)
	defer {delete(depths); delete(squares); delete(tiles); delete(views)}
	painter := Picture_Painter {
		w = w,
	}
	defer painter_close(&painter)
	for &proto, i in w.s.protos {
		size := proto.hi - proto.lo
		cut := [2]int {
			int(math.ceil(size.x / PICTURE_ACROSS)),
			int(math.ceil(size.z / PICTURE_ACROSS)),
		}
		n := cut.x * cut.y
		if proto.exact || n < 1 || len(proto.shapes) < PICTURE_SHAPES * n || len(p.kinds) + n > 256 do continue
		painter.inst.count = 0
		for inst, j in w.s.instances do if inst.proto == i && inst.count == len(proto.shapes) {
			painter.inst, painter.number = inst, u32(j)
			break
		}
		if painter.inst.count == 0 do continue // (none stands anywhere)
		p.sets[i] = {len(p.kinds), cut}
		step: f32
		pack: Picture_Pack
		defer pack_delete(&pack)
		key := picture_key(w, &proto, painter.number)
		name := fmt.tprintf("picture-%s", proto.name)
		kept := pack_read(name, key, n, &pack)
		if kept do n_kept += 1
		else {
			resize(&pack.depths, 64) // (the first: empty)
			resize(&pack.squares, 64)
			for k in 0 ..< n {
				kind := Picture_Kind {
					lo = proto.lo,
					hi = proto.hi,
				}
				for axis, a in ([2]int{0, 2}) do if cut[a] > 1 {
					at := f32(k % cut.x if a == 0 else k / cut.x)
					each := size[axis] / f32(cut[a])
					kind.lo[axis] = max(proto.lo[axis], proto.lo[axis] + each * at - PICTURE_OVER)
					kind.hi[axis] = min(proto.hi[axis], proto.lo[axis] + each * (at + 1) + PICTURE_OVER)
				}
				pic: scene.Picture
				scene.picture_make(&w.s, &proto, kind.lo, kind.hi, n > 1, shape_ray, {picture_paint, &painter}, &pic)
				defer scene.picture_destroy(&pic)
				kind.step, kind.views = pic.step, pic.views
				append(&pack.kinds, kind)
				picture_store(&pic, &pack.tiles, &pack.depths, &pack.squares)
			}
			pack_write(name, key, &pack)
		}
		for &k in pack.kinds {
			step = max(step, k.step)
			append(&p.kinds, k)
			for v in k.views do append(&views, v[0], v[1], v[2], v[3])
		}
		before := u32(len(squares) / 64) - 1 // (its own empty first one left out)
		for t in pack.tiles do append(&tiles, t + before if t > 0 else 0)
		append(&depths, ..pack.depths[64:])
		append(&squares, ..pack.squares[64:])
		fmt.printfln(
			"picture of %s: %d piece%s, from %.0f m at 1440p%s",
			proto.name,
			n,
			"" if n == 1 else "s",
			step * 720 / math.tan(math.to_radians(f32(CAMERA_FOV_Y)) / 2),
			", from the store" if kept else "",
		)
	}
	if len(p.kinds) == 0 {
		p.on = false
		return
	}
	pictures_fit(w, &tiles, &depths, &squares)
	g := w.g
	device :: proc(g: ^eng.Gpu, data: []byte) -> eng.Buffer {
		b := eng.buffer_create(g, len(data), {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
		eng.buffer_upload(g, &b, data)
		return b
	}
	p.views, p.tiles, p.depths, p.squares =
		device(g, slice.to_bytes(views[:])),
		device(g, slice.to_bytes(tiles[:])),
		device(g, slice.to_bytes(depths[:])),
		device(g, slice.to_bytes(squares[:]))
	p.list = eng.buffer_create(
		g,
		PICTURE_ROWS * size_of(Far_Row),
		{.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	binds := picture_binds(w)
	p.draw = eng.raster_create(
		g,
		"picture",
		append_to([]eng.Binding{eng.Table{&w.bricks.top, &w.gs.instances}}, binds[:4]),
		size_of(Push),
		.R32G32_UINT,
		.D32_SFLOAT,
	)
	p.near = eng.buffer_create(
		g,
		(1 + scene.MAX_INSTANCES + PICTURE_ROWS) * size_of(Far_Row),
		{.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	eng.buffer_upload(g, &p.near, make([]byte, p.near.size, context.temp_allocator))
	pictures_room(w)
	picture_resolve_make(w)
	fmt.printfln(
		"pictures: %d kinds, %.1f MB, %d objects' from the store, in %.2f s",
		len(p.kinds),
		f32(p.views.size + p.tiles.size + p.depths.size + p.squares.size) / 1e6,
		n_kept,
		time.duration_seconds(time.tick_since(start)),
	)
}

// Before they go to the card: without their finest level, or their finest two, where it has too little room for them (a level is
// three quarters of all that is finer than the next). They take over at the same distance, only softer there.
@(private)
pictures_fit :: proc(
	w: ^World,
	tiles: ^[dynamic]u32,
	depths: ^[dynamic]u16,
	squares: ^[dynamic][2]u32,
) {
	p := &w.pictures
	EACH :: 64 * (size_of(u16) + size_of([2]u32)) // bytes of 8 x 8 squares
	first :: proc(level: int) -> int { 	// of a kind's tiles, that level's first
		return scene.picture_level(level) / 64
	}
	all := first(scene.PICTURE_LEVELS)
	room := max(eng.card_left(w.g) - PICTURE_LATER, 0)
	p.finest = 0
	for ; p.finest < scene.PICTURE_LEVELS - 2; p.finest += 1 {
		n := 0
		for t, i in tiles do if t > 0 && i % all >= first(p.finest) do n += 1
		if n * EACH + len(tiles) * 4 <= room do break
	}
	if p.finest == 0 do return
	n := 1
	for &t, i in tiles do if t > 0 { 	// (numbered in their order: each moves forward)
		if i % all < first(p.finest) {
			t = 0
			continue
		}
		copy(depths[n * 64:][:64], depths[int(t) * 64:][:64])
		copy(squares[n * 64:][:64], squares[int(t) * 64:][:64])
		t = u32(n)
		n += 1
	}
	fmt.printfln(
		"pictures: %.0f MB of room on the card: without the finest %d of %d levels, %.0f MB of %.0f",
		f64(room) / 1e6,
		p.finest,
		scene.PICTURE_LEVELS,
		f64(n * EACH) / 1e6,
		f64(len(depths) / 64 * EACH) / 1e6,
	)
	resize(depths, n * 64)
	resize(squares, n * 64)
}

// The fading shapes' list, with the draw lists' room (room.odin: made again when that changes)
@(private)
pictures_room :: proc(w: ^World) {
	p, g := &w.pictures, w.g
	if len(p.kinds) == 0 do return
	if p.fade.pipeline != 0 {
		eng.compute_destroy(g, &p.fade)
		eng.buffer_destroy(g, &p.fading)
	}
	p.fading = eng.buffer_create(g, w.placed_room * 8, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	p.fade = eng.raster_create(
		g,
		"fade",
		[]eng.Binding {
			eng.Table{&w.bricks.top, &w.gs.instances},
			eng.Texels{&w.gs.shapes, .R32G32B32A32_UINT},
			eng.Texels{&w.gs.planes, .R32G32B32A32_SFLOAT},
			eng.Texels{&p.fading, .R32G32_UINT},
			picture_binds(w)[0],
		},
		size_of(Push),
		.R32G32_UINT,
		.D32_SFLOAT,
	)
}

// Only what shows something: over 40% of a house's pictures is the air round it
@(private)
picture_store :: proc(
	pic: ^scene.Picture,
	tiles: ^[dynamic]u32,
	depths: ^[dynamic]u16,
	squares: ^[dynamic][2]u32,
) {
	for l in 0 ..< scene.PICTURE_LEVELS {
		side := scene.PICTURE_SIDE >> uint(l)
		for k in 0 ..< scene.PICTURE_VIEWS do for ty in 0 ..< side / 8 do for tx in 0 ..< side / 8 {
			first := scene.picture_level(l) + k * side * side + (ty * side + tx) * 8
			any_ := false
			for y in 0 ..< 8 do for q in pic.squares[first + y * side:][:8] do any_ |= q != {}
			append(tiles, u32(len(squares) / 64) if any_ else 0)
			if any_ do for y in 0 ..< 8 {
				append(depths, ..pic.depths[first + y * side:][:8])
				append(squares, ..pic.squares[first + y * side:][:8])
			}
		}
	}
}

@(private)
picture_binds :: proc(w: ^World) -> [5]eng.Binding {
	p := &w.pictures
	return {
		eng.Texels{&p.list, .R32G32B32A32_UINT},
		eng.Texels{&p.views, .R32G32B32A32_SFLOAT},
		eng.Texels{&p.depths, .R16_UNORM},
		eng.Texels{&p.tiles, .R32_UINT},
		eng.Texels{&p.squares, .R32G32_UINT},
	}
}

@(private)
append_to :: proc(a, b: []eng.Binding) -> []eng.Binding {
	out := make([]eng.Binding, len(a) + len(b), context.temp_allocator)
	copy(out, a)
	copy(out[len(a):], b)
	return out
}

// (its shape maps' buffers may have been made again: resolve_make calls it too)
@(private)
picture_resolve_make :: proc(w: ^World) {
	p := &w.pictures
	if !p.made || len(p.kinds) == 0 do return
	if p.resolve.pipeline != 0 do eng.compute_destroy(w.g, &p.resolve)
	more := picture_binds(w)
	p.resolve = eng.compute_create(
		w.g,
		"scene_resolve_forest_far" if w.forest.on else "scene_resolve_land_far" if w.land.on else "scene_resolve_far",
		forest_binds(
			w,
			land_binds(
				w,
				append_to(append_to(resolve_binds(w), more[:]), []eng.Binding{&w.faces}),
				true,
			),
			false,
		),
		size_of(Push),
	)
	if p.blend.pipeline != 0 do eng.compute_destroy(w.g, &p.blend)
	m := &w.shape_map
	p.blend = eng.compute_create(
		w.g,
		"scene_faces_near",
		[]eng.Binding {
			&w.vis,
			&w.gs.materials,
			eng.Table{&w.bricks.top, &w.gs.instances},
			&w.faces,
			eng.Texels{&p.near, .R32G32B32A32_UINT},
			more[1],
			more[2],
			more[3],
			more[4],
			eng.Uniform{&m.ubo},
			eng.Texels{&m.pool, .R32G32_UINT},
			eng.Texels{&m.pool, .R32_UINT},
			eng.Texels{&m.pool, .R32G32B32A32_SFLOAT},
			eng.Texels{&w.gs.planes, .R32G32B32A32_SFLOAT},
		},
		size_of(Push),
	)
}

@(private)
pictures_close :: proc(w: ^World) {
	p := &w.pictures
	if p.draw.pipeline != 0 {
		eng.compute_destroy(w.g, &p.draw)
		eng.compute_destroy(w.g, &p.resolve)
		eng.compute_destroy(w.g, &p.fade)
		eng.compute_destroy(w.g, &p.blend)
		for b in ([]^eng.Buffer{&p.near, &p.fading, &p.views, &p.depths, &p.tiles, &p.squares, &p.list}) do eng.buffer_destroy(w.g, b)
	}
	delete(p.kinds)
	delete(p.sets)
	delete(p.far)
	delete(p.near_was)
}

@(private)
pictured :: proc(w: ^World, i: int) -> bool {return(
		i < len(w.pictures.far) &&
		w.pictures.far[i] != .Near \
	)}

// The shapes of what is between the two, when any of them changed (their rows are the first in p.list, in the instances' order)
@(private)
pictures_fading :: proc(w: ^World) {
	p := &w.pictures
	p.n_fading = 0
	if !p.on do return
	pairs := make([dynamic][2]u32, context.temp_allocator)
	row: u32
	for inst, i in w.s.instances do if p.far[i] == .Fading {
		for k in 0 ..< inst.count do append(&pairs, [2]u32{u32(i), u32(k) | row << 16})
		row += u32(p.sets[inst.proto].cut.x * p.sets[inst.proto].cut.y)
	}
	p.n_fading = u32(min(len(pairs), w.placed_room))
	eng.buffer_write(w.g, &p.fading, 0, slice.to_bytes(pairs[:p.n_fading]))
}

// Runs scene_resolve's program c over parts of the picture (x0, y0, x1, y1, in blocks of 8 x 8 pixels). (Vulkan's own way to start a dispatch elsewhere, vkCmdDispatchBase, did nothing on the 1070: the push says where)
@(private)
resolve_parts :: proc(w: ^World, c: ^eng.Compute, parts: [][4]u32, push: Push) {
	own := push
	for b in parts do if b.z > b.x && b.w > b.y {
		own.right.w, own.up.w = f32(b.x), f32(b.y)
		eng.compute_record(w.g.cmd, c, {b.z - b.x, b.w - b.y, 1}, &own)
	}
	eng.stamp(w.g, c.name)
}

// Which objects are drawn from their pictures this frame, and how (inside the frame, before the shapes' list is put in order)
@(private)
pictures_update :: proc(w: ^World, push: ^Push) {
	p := &w.pictures
	p.n, p.n_near = 0, 0
	if !p.on do return
	if len(p.far) != len(w.s.instances) {
		resize(&p.far, len(w.s.instances))
		w.placed_eye = 1e9
	}
	eye := push.eye.xyz
	lens := push.forward.w * push.size_time.y / 2 // drawn pixels to a unit at distance 1
	rows := make([dynamic]Far_Row, context.temp_allocator) // of what is between the two
	far := make([dynamic]Far_Row, context.temp_allocator) // and of what is far and in view
	own := make([dynamic]Far_Row, context.temp_allocator) // p.near's: one for each in near_now
	near_now := make([dynamic]int, context.temp_allocator)
	pieces := make([dynamic]Far_Row, context.temp_allocator)
	pieces_at := 1 + len(w.s.instances)
	// the view's four sides, inwards: what lies wholly outside one has no row
	wide := push.size_time.x / push.size_time.y
	ahead, right, up := push.forward.xyz, push.right.xyz, push.up.xyz
	sides := [4][3]f32 {
		linalg.normalize(ahead * wide + right * push.forward.w),
		linalg.normalize(ahead * wide - right * push.forward.w),
		linalg.normalize(ahead + up * push.forward.w),
		linalg.normalize(ahead - up * push.forward.w),
	}
	px0, px1 := [2]f32{1e9, 1e9}, [2]f32{-1e9, -1e9}
	all0, all1 := px0, px1 // (p.px)
	for inst, i in w.s.instances {
		set := p.sets[inst.proto]
		n := set.cut.x * set.cut.y
		proto := &w.s.protos[inst.proto]
		now := Far_State.Near
		if n > 0 &&
		   inst.count == len(proto.shapes) &&
		   len(rows) + len(far) + n <= PICTURE_ROWS &&
		   pieces_at + len(pieces) + n <= 1 + scene.MAX_INSTANCES + PICTURE_ROWS {
			local := linalg.transpose(inst.turn) * (eye - inst.at)
			ratio := f32(1e30) // how far, of the distance it takes over at: all its pieces at once, by the nearest
			for &k in p.kinds[set.first:][:n] do ratio = min(ratio, linalg.length(local - (k.lo + k.hi) / 2) / (k.step * lens))
			past := (ratio - 1) / PICTURE_FADE
			ends := PICTURE_BLEND
			share_ := math.smoothstep(
				f32(0),
				1,
				math.log2(ratio / ends[0]) / math.log2(ends[1] / ends[0]),
			)
			if share_ > 0 {
				if past > 0 do now = .Far if past >= 1 else .Fading
				if past < 1 {
					at := 1 + i if n == 1 else pieces_at + len(pieces)
					append(&near_now, i)
					append(
						&own,
						Far_Row {
							w = {0, 0, 0, share_},
							lo = {proto.lo.x, proto.lo.y, proto.lo.z, transmute(f32)u32(at)},
							hi = {
								proto.hi.x,
								proto.hi.y,
								proto.hi.z,
								transmute(f32)u32(set.cut.x | set.cut.y << 8),
							},
						},
					)
				}
				for &k, piece in p.kinds[set.first:][:n] {
					kind := set.first + piece
					to := local - (k.lo + k.hi) / 2
					if past >= 1 {
						mid, half :=
							inst.turn *
							-to,
							linalg.length(k.hi - k.lo) / 2 +
							0.01 * linalg.length(to) // (a pixel or two more: the picture's own edge, the camera's jitter)
						out := false
						for side in sides do out ||= linalg.dot(side, mid) < -half
						if out do continue
					}
					d := linalg.length(to)
					v, share := scene.picture_near(to / d)
					fine := clamp(
						math.log2(PICTURE_FINE * push.size_time.w * d / lens / k.step),
						f32(p.finest),
						scene.PICTURE_LEVELS - 1,
					)
					level := math.floor(fine)
					row := Far_Row {
						instance            = u32(i),
						kind_level_material = u32(
							kind,
						) | u32(level) << 8 | u32(max(len(w.s.material_names), 1)) << 16, // (materials_pack's last)
						views               = u32(v[0]) | u32(v[1]) << 8 | u32(v[2]) << 16,
						fade                = fine - level,
						w                   = {share[0], share[1], share[2], min(past, 1)},
						lo                  = {k.lo.x, k.lo.y, k.lo.z, 0},
						hi                  = {k.hi.x, k.hi.y, k.hi.z, 0},
					}
					if past > 0 {
						append(&far if past >= 1 else &rows, row)
						more := 0.01 * d
						for c in 0 ..< 8 {
							q := [3]f32 {
								k.hi.x + more if c & 1 != 0 else k.lo.x - more,
								k.hi.y + more if c & 2 != 0 else k.lo.y - more,
								k.hi.z + more if c & 4 != 0 else k.lo.z - more,
							}
							v := inst.at + inst.turn * q - eye
							z := linalg.dot(v, push.forward.xyz)
							if z < 0.1 {
								all0, all1 = {0, 0}, push.size_time.xy
								break
							}
							at :=
								push.size_time.xy / 2 +
								[2]f32 {
										linalg.dot(v, push.right.xyz),
										-linalg.dot(v, push.up.xyz),
									} *
									(lens / z)
							all0, all1 = linalg.min(all0, at), linalg.max(all1, at)
						}
					}
					if past < 1 {
						row.w[3] = share_
						if n > 1 do append(&pieces, row)
						else {
							o := &own[len(own) - 1]
							o^ = {row.instance, row.kind_level_material, row.views, row.fade, row.w, o.lo, o.hi}
						}
					}
				}
				if past < 1 {
					p.n_near += 1
					for c in 0 ..< 8 { 	// its box's corners in the drawn picture
						q := [3]f32 {
							proto.hi.x if c & 1 != 0 else proto.lo.x,
							proto.hi.y if c & 2 != 0 else proto.lo.y,
							proto.hi.z if c & 4 != 0 else proto.lo.z,
						}
						v := inst.at + inst.turn * q - eye
						z := linalg.dot(v, push.forward.xyz)
						if z < 0.1 { 	// (beside or behind the eye: anywhere)
							if linalg.dot(inst.at - eye, push.forward.xyz) > 0 do px0, px1 = {0, 0}, push.size_time.xy
							continue
						}
						at :=
							push.size_time.xy / 2 +
							[2]f32{linalg.dot(v, push.right.xyz), -linalg.dot(v, push.up.xyz)} *
								(lens / z)
						px0, px1 = linalg.min(px0, at), linalg.max(px1, at)
					}
				}
			}
		}
		if now != p.far[i] do w.placed_eye = 1e9 // (the shapes' list again)
		p.far[i] = now
	}
	append(&rows, ..far[:])
	p.n = u32(len(rows))
	if p.n == 0 do p.n_fading = 0
	else {
		most := [2]u32{(u32(push.size_time.x) + 7) / 8, (u32(push.size_time.y) + 7) / 8}
		a, b := linalg.clamp(all0 - 4, [2]f32{0, 0}, push.size_time.xy), linalg.clamp(all1 + 4, [2]f32{0, 0}, push.size_time.xy)
		p.px = {u32(a.x) / 8, u32(a.y) / 8, min(u32(b.x) / 8 + 1, most.x), min(u32(b.y) / 8 + 1, most.y)}
	}
	if p.n_near > 0 {
		a, b :=
			linalg.clamp(px0 - 2, [2]f32{0, 0}, push.size_time.xy),
			linalg.clamp(px1 + 3, [2]f32{0, 0}, push.size_time.xy)
		if a.x >= b.x || a.y >= b.y do p.n_near = 0
		p.near_px = {u32(a.x), u32(a.y), u32(b.x) - u32(a.x), u32(b.y) - u32(a.y)}
	}
	if p.n == 0 && p.n_near == 0 do return
	eng.writes_begin(w.g)
	if p.n > 0 do eng.buffer_write(w.g, &p.list, 0, slice.to_bytes(rows[:]))
	if p.n_near > 0 { 	// the first row, those of now, the last time's others blank
		head := [1]Far_Row {
			{lo = {3 = transmute(f32)p.near_px.x}, hi = {3 = transmute(f32)p.near_px.y}},
		}
		eng.buffer_write(w.g, &p.near, 0, slice.to_bytes(head[:]))
		blank: [1]Far_Row
		k := 0
		for i in p.near_was {
			for k < len(near_now) && near_now[k] < i do k += 1
			if k == len(near_now) || near_now[k] != i do eng.buffer_write(w.g, &p.near, (1 + i) * size_of(Far_Row), slice.to_bytes(blank[:]))
		}
		for i, j in near_now do eng.buffer_write(w.g, &p.near, (1 + i) * size_of(Far_Row), slice.to_bytes(own[j:][:1]))
		eng.buffer_write(w.g, &p.near, pieces_at * size_of(Far_Row), slice.to_bytes(pieces[:]))
		clear(&p.near_was)
		append(&p.near_was, ..near_now[:])
	}
	eng.writes_end(w.g)
}
