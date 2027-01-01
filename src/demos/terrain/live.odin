// LARGE_TERRAIN.md, stage 1b: the ground that follows a walker and changes, live (NME_T=walk) and checked (NME_T=change).
//   the mouse looks, W A S D walk, Shift runs, F flies and back, the left button throws a meteor where you look, V a volcano grows
//   there, Q an earthquake from there, R hills or broken rock, F12 a picture into debug/terrain, Esc ends
package main

import eng "../../engine/world/gpu"
import "../../engine/world/land"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:thread"
import "core:time"
import "vendor:glfw"
import vk "vendor:vulkan"

Live_Push :: struct {
	size_time, eye, forward, right, up: [4]f32,
	more:                               [4]i32,
	origin:                             [2]i32,
	share, wave_t:                      f32,
	wave_at:                            [2]f32,
	wave_amp, samples:                  f32,
}

House :: struct {
	at:   [2]f32,
	turn: f32,
}
HOUSES :: 24
SHORE, SHORE_HILL :: [2]f32{8400, -4320}, [2]f32{-3360, 5520} // the coast's beginning: 25 km of open water before it; the highest place
SHORE_LOOK :: f32(3.927)
ORIGIN :: 1024 // m: a step of the origin

Live :: struct {
	g:                                          eng.Gpu,
	size:                                       [2]u32,
	land:                                       Land,
	houses:                                     [HOUSES]House,
	tiles, house_buffer, sums, counts:          eng.Buffer,
	found, exact, depth, frame:                 eng.Image,
	grid, house_pass, shade, exact_pass, check: eng.Compute,
	text:                                       eng.Text,
	n_tiles:                                    int,
	samples:                                    int,
	far:                                        Far,
	things:                                     Things,
	things_pass:                                eng.Compute,
	with_things:                                bool,
	haze:                                       f32, // of a clear day's
	hides:                                      eng.Image, // the least far drawn enough to see what is behind, 8 x 8 pixels (live_hide.slang)
	list, args:                                 eng.Buffer, // things seen, the draws' four numbers
	hide, seen_pass, listed:                    eng.Compute,
	reach_most:                                 f32, // m: the land's end no further than that; 0: as the air lets
	things_most:                                f32, // the same for trees and houses
	crude:                                      bool, // every thing of the bundles in view drawn
	shift:                                      [2]f32, // the pixel's place moved (the clean picture)
}

live: Live
slow_names: [dynamic]string // the last frame's passes (NME_T_AUTO)
slow_ms: [dynamic]f64
live_times: struct {
	on:          bool,
	n:           int,
	grid, shade: f64,
}

live_main :: proc(mode: string) {
	a := &live
	walking := mode == "walk" || mode == "sea"
	a.size = {544, 306} if mode == "change" else {2560, 1440} if walking else FULL
	a.samples = 4 if walking else 1
	eng.init(
		&a.g,
		{
			title = "NME terrain walk",
			width = 1280,
			height = 720,
			borderless = walking || mode == "moving",
			vsync = walking,
		},
	)
	defer eng.shutdown(&a.g)
	g := &a.g
	image :: proc(g: ^eng.Gpu, w, h: u32) -> (i: eng.Image) {
		i = eng.image_create(g, w, h, .R32_SFLOAT, {.STORAGE, .COLOR_ATTACHMENT})
		eng.image_general(g, &i)
		return
	}
	a.found, a.exact = image(g, a.size.x, a.size.y), image(g, a.size.x, a.size.y)
	a.depth = eng.image_create(g, a.size.x, a.size.y, .D32_SFLOAT, {.DEPTH_STENCIL_ATTACHMENT})
	a.frame = eng.image_create(g, a.size.x, a.size.y, .R8G8B8A8_UNORM, {.STORAGE, .TRANSFER_SRC})
	a.tiles = eng.buffer_create(g, 1 << 21, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	a.house_buffer = eng.buffer_create(g, HOUSES * 32, {.STORAGE_BUFFER, .TRANSFER_DST})
	a.sums = eng.buffer_create(g, int(a.size.x * a.size.y) * 16, {.STORAGE_BUFFER})
	a.counts = eng.buffer_create(g, 64, {.STORAGE_BUFFER, .TRANSFER_SRC, .TRANSFER_DST})
	a.text = eng.text_create(g, &a.frame, rows = 4)
	stand := views()[3].eye // the foot of the mountain
	look := views()[3].forward
	if mode == "sea" || mode == "reach" {
		sea_world = true
		stand, look = {SHORE.x, 1.6, SHORE.y}, {math.cos(SHORE_LOOK), 0, math.sin(SHORE_LOOK)}
	}
	a.with_things = mode != "change" && mode != "moving" && eng.env("NME_T_THINGS") != "off"
	a.far.on = mode == "walk"
	a.haze = 0.3 if eng.env("NME_T_HAZE") == "0.3" else 3 if eng.env("NME_T_HAZE") == "3" else 1
	a.hides = image(g, (a.size.x + 7) / 8, (a.size.y + 7) / 8)
	a.list = eng.buffer_create(g, 2 * 4 << 21, {.STORAGE_BUFFER})
	a.args = eng.buffer_create(g, 32, {.STORAGE_BUFFER, .INDIRECT_BUFFER, .TRANSFER_DST})
	far_make(a)
	things_make(g, &a.things, {stand.x, stand.z})
	land_make(g, &a.land, {stand.x, stand.z})
	S :: size_of(Live_Push)
	h := eng.Sampled{&a.land.image, eng.sampler_create(g)}
	a.grid = eng.raster_create(
		g,
		"terrain_live_grid",
		[]eng.Binding{h, eng.Texels{&a.tiles, .R32G32B32A32_SINT}},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	a.house_pass = eng.raster_create(
		g,
		"terrain_live_house",
		[]eng.Binding{h, &a.house_buffer},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	seen_ := eng.Texels{&a.things.seen, .R32_UINT}
	a.hide = eng.compute_create(g, "terrain_live_hide", []eng.Binding{h, &a.found, &a.hides}, S)
	a.seen_pass = eng.compute_create(
		g,
		"terrain_live_seen",
		[]eng.Binding{h, &a.things.buffer, seen_, &a.hides, &a.args, &a.list},
		S,
	)
	a.listed = eng.raster_create(
		g,
		"terrain_live_listed",
		[]eng.Binding{h, &a.things.buffer, seen_, &a.list},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	a.things_pass = eng.raster_create(
		g,
		"terrain_live_things",
		[]eng.Binding{h, &a.things.buffer, eng.Texels{&a.things.seen, .R32_UINT}},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	far_ := &a.far
	a.shade = eng.compute_create(
		g,
		"terrain_live_shade",
		[]eng.Binding {
			h,
			&a.house_buffer,
			&a.found,
			&a.frame,
			&a.sums,
			eng.Sampled{&far_.color, h.sampler},
			eng.Sampled{&far_.deep, h.sampler},
			&far_.rows,
		},
		S,
	)
	far_.take = eng.compute_create(
		g,
		"terrain_live_far",
		[]eng.Binding{h, &a.house_buffer, &far_.found, &far_.raw, &far_.depth},
		S,
	)
	far_.sharp = eng.compute_create(
		g,
		"terrain_live_far_sharp",
		[]eng.Binding{h, &a.house_buffer, &far_.depth, &far_.color, &far_.deep, &far_.raw},
		S,
	)
	far_.grid = a.grid
	far_.grid.name = "terrain_far_draw"
	if mode == "change" {
		a.exact_pass = eng.compute_create(g, "terrain_live_exact", []eng.Binding{h, &a.exact}, S)
		a.check = eng.compute_create(
			g,
			"terrain_live_check",
			[]eng.Binding{&a.exact, &a.found, &a.counts},
			S,
		)
	}
	g.on_timings = proc(g: ^eng.Gpu, names: []string, ms: []f64) {
		far_timed(names, ms)
		clear(&slow_names); clear(&slow_ms)
		append(&slow_names, ..names); append(&slow_ms, ..ms)
		if !live_times.on do return
		for name, i in names {
			if name == "terrain_live_grid" do live_times.grid += ms[i]
			if name == "terrain_live_shade" do live_times.shade += ms[i]
		}
		live_times.n += 1
	}
	os.make_directory_all("debug/terrain")
	village(a, {stand.x, stand.z})
	land_settle(a, stand)
	switch mode {
	case "change":
		change(a, stand, look)
	case "moving":
		moving(a, stand, look)
	case "far":
		far_test(a, stand, look)
	case "reach":
		reach_test(a, stand, look)
	case:
		walk(a, stand, look)
	}
	land.wait(&a.land)
}

// Houses about a place, each on a levelled spot of its own height
village :: proc(a: ^Live, middle: [2]f32) {
	seed := u32(4711)
	next :: proc(s: ^u32) -> f32 {
		s^ = s^ * 1664525 + 1013904223
		return f32(s^ >> 8) / f32(1 << 24)
	}
	n, tries := 0, 0
	for n < HOUSES {
		tries += 1
		turn, far_ := next(&seed) * math.TAU, 22 + (500 if sea_world else 110) * next(&seed)
		p := middle + [2]f32{math.cos(turn), math.sin(turn)} * far_
		free := !sea_world || height(p, 1) > 2 || tries > 4000 // (no land near: in the water)
		for h in a.houses[:n] do if linalg.length(h.at - p) < 18 do free = false
		if !free do continue
		a.houses[n] = {p, next(&seed) * math.TAU}
		append(&a.land.asked, Edit{kind = .Pad, at = p, r = 9, level = height(p, FINEST)})
		n += 1
	}
}

// Everything asked for made and in place
land_settle :: proc(a: ^Live, eye: [3]f32) {
	for _ in 0 ..< 4000 {
		if !eng.frame_begin(&a.g, &a.frame) do return
		land_frame(&a.g, &a.land, {eye.x, eye.z}, 0)
		eng.frame_end(&a.g, &a.frame)
		if a.land.job.state == .None && len(a.land.asked) == 0 || a.land.job.state == .None && a.land.growing do return
		time.sleep(time.Millisecond)
	}
}

reach_of :: proc(a: ^Live, eye: f32) -> f32 {
	air := air_reach(eye, a.land.most, a.haze)
	return min(air, a.reach_most) if a.reach_most > 0 else air
}

live_push :: proc(a: ^Live, v: View) -> (p: Live_Push) {
	l := &a.land
	right := linalg.normalize(linalg.cross(v.forward, [3]f32{0, 1, 0}))
	up := linalg.cross(right, v.forward)
	focal := 1 / math.tan(math.to_radians(FOCAL_UP))
	p.origin = {i32(math.round(v.eye.x / ORIGIN)), i32(math.round(v.eye.z / ORIGIN))}
	o := [2]f32{f32(p.origin.x), f32(p.origin.y)} * ORIGIN
	reach := reach_of(a, v.eye.y)
	p.size_time = {f32(a.size.x), f32(a.size.y), 0, reach}
	p.eye = {v.eye.x - o.x, v.eye.y, v.eye.z - o.y, l.most + l.quake.amp}
	p.forward = {v.forward.x, v.forward.y, v.forward.z, focal}
	p.right, p.up = {right.x, right.y, right.z, 0}, {up.x, up.y, up.z, 0}
	c := l.centre[land.RINGS - 1]
	p.more = {
		0,
		0,
		i32(c.x + N / 2) & 0xffff | i32(c.y + N / 2) << 16,
		transmute(i32)(u32(a.haze * 1000) | u32(sea_world) << 15 | u32(reach / 10) << 16),
	}
	p.share, p.wave_t, p.wave_at, p.wave_amp, p.samples =
		land_share(l), l.quake.t, l.quake.at - o, l.quake.amp, f32(a.samples)
	return
}

// The houses as the ground carries them now: on their four corners
live_houses :: proc(a: ^Live, p: Live_Push) {
	out: [HOUSES][2][4]f32
	o := [2]f32{f32(p.origin.x), f32(p.origin.y)} * ORIGIN
	for h, i in a.houses {
		x, z :=
			[2]f32{math.cos(h.turn), math.sin(h.turn)} *
			4,
			[2]f32{-math.sin(h.turn), math.cos(h.turn)} *
			3
		c: [4]f32
		for k, n in ([4][2]f32{x + z, z - x, -x - z, x - z}) do c[n] = land_height(&a.land, h.at + k)
		along := linalg.normalize([3]f32{x.x, (c[0] + c[3] - c[1] - c[2]) / 4, x.y})
		over := linalg.normalize([3]f32{z.x, (c[0] + c[1] - c[2] - c[3]) / 4, z.y})
		up := linalg.normalize(linalg.cross(over, along))
		out[i] = {
			{h.at.x - o.x, (c[0] + c[1] + c[2] + c[3]) / 4, h.at.y - o.y, h.turn},
			{up.x, up.y, up.z, 0},
		}
	}
	eng.buffer_write(&a.g, &a.house_buffer, 0, slice.bytes_from_ptr(&out, size_of(out)))
}

live_draw :: proc(a: ^Live, v: View, houses, shade: bool) -> (p: Live_Push) {
	g, f := &a.g, &a.far
	p = live_push(a, v)
	tiles := make([dynamic][4]i32, 0, 8192, context.temp_allocator)
	bundles := make([dynamic]u32, 0, 8192, context.temp_allocator)
	draws := make([dynamic]Draw, 0, 16, context.temp_allocator)
	if f.on do p.size_time.w = min(p.size_time.w, FAR_FROM)
	aspect := f32(a.size.x) / f32(a.size.y)
	planes := [4][3]f32 {
		linalg.normalize(v.forward * aspect + p.right.xyz * p.forward.w),
		linalg.normalize(v.forward * aspect - p.right.xyz * p.forward.w),
		linalg.normalize(v.forward + p.up.xyz * p.forward.w),
		linalg.normalize(v.forward - p.up.xyz * p.forward.w),
	}
	land.tiles_into(&a.land, v.eye, planes[:], {0, p.size_time.w}, &tiles)
	if a.with_things do bundles_into(a, v.eye, planes[:], {0, min(p.size_time.w, a.things_most) if a.things_most > 0 else p.size_time.w}, &bundles)
	a.n_tiles = len(tiles)
	n_bundles := len(bundles)
	eng.writes_begin(g)
	if f.on do far_choose(a, v, &tiles, &bundles, &draws)
	ok := eng.buffer_write(g, &a.tiles, 0, slice.to_bytes(tiles[:]))
	ok &= eng.buffer_write(g, &a.things.seen, 0, slice.to_bytes(bundles[:]))
	assert(ok, "too many tiles or bundles for a frame")
	live_houses(a, p)
	START := [8]u32{30, 0, 0, 0, 42, 0, 0, 0}
	eng.buffer_write(g, &a.args, 0, slice.bytes_from_ptr(&START, size_of(START)))
	eng.writes_end(g)
	eng.stamp(g, "(tiles)")
	far_draw(a, draws[:])
	for k in 0 ..< a.samples {
		if a.samples > 1 {
			AT := [4][2]f32{{-0.125, -0.375}, {0.375, -0.125}, {0.125, 0.375}, {-0.375, 0.125}}
			p.right.w, p.up.w = AT[k].x, AT[k].y
		} else do p.right.w, p.up.w = a.shift.x, a.shift.y
		p.more.x, p.more.y = 0, 0
		listed := !a.crude && n_bundles > 0
		eng.raster_draw(
			g,
			&a.grid,
			&a.found,
			&a.depth,
			{0 = transmute(u32)f32(1e30)},
			32 * 32 * 6,
			u32(a.n_tiles),
			&p,
			more = {
				{&a.things_pass, 0 if listed else u32(n_bundles), 0},
				{&a.house_pass, HOUSES if houses else 0, 0},
			},
			keep_depth = listed,
		)
		if listed {
			if k == 0 { 	// (for all of a pixel's samples)
				eng.compute_run(g, &a.hide, a.size.x, a.size.y, &p)
				p.more.x = i32(n_bundles)
				eng.compute_run(g, &a.seen_pass, BUNDLE, u32(n_bundles), &p)
			}
			for which in 0 ..= 1 {
				p.more.x = i32(which)
				if which == 0 do eng.depth_to_read(g, &a.depth)
				eng.raster_draw(
					g,
					&a.listed,
					&a.found,
					&a.depth,
					{},
					0,
					0,
					&p,
					args = &a.args,
					args_at = which * 16,
					keep_depth = true,
					onto = true,
				)
				if which == 0 do eng.depth_to_read(g, &a.depth)
			}
		}
		p.more.x, p.more.y = (2 if f.tint else 1) if f.on else 0, i32(k)
		if shade do eng.compute_run(g, &a.shade, a.size.x, a.size.y, &p)
	}
	return
}

quake_from :: proc(l: ^Land, at: [2]f32) {l.quake = {at, 0, 1.2}}
crater_at :: proc(l: ^Land, at: [2]f32, r: f32) {append(
		&l.asked,
		Edit{kind = .Crater, at = at, r = r},
	)}
volcano_at :: proc(l: ^Land, at: [2]f32) {
	append(&l.asked, Edit{kind = .Volcano, at = at, r = 600})
	l.lasts = 25
}

// ---------------------------------------------------------------- the walk

walk :: proc(a: ^Live, stand, look: [3]f32) {
	g := &a.g
	l := &a.land
	eye := stand
	yaw, pitch := math.to_degrees(math.atan2(look.x, -look.z)), f32(4)
	fly := false
	last := time.tick_now()
	shot := 0
	worst, shown: f64
	since := time.tick_now()
	auto, n := eng.env("NME_T_AUTO") != "", 0 // the keys pressed by itself, two pictures, the end
	eng.mouse_capture(g, true)
	for eng.frame_begin(g, &a.frame) {
		dt := f32(time.duration_seconds(time.tick_since(last)))
		last = time.tick_now()
		worst = max(worst, f64(dt) * 1000)
		dt = min(dt, 0.05)
		m := eng.mouse_moved(g)
		yaw += m.x * 0.06
		pitch = clamp(pitch - m.y * 0.06, -89, 89)
		y, q := math.to_radians(yaw), math.to_radians(pitch)
		f := [3]f32{math.sin(y) * math.cos(q), math.sin(q), -math.cos(y) * math.cos(q)}
		right := [3]f32{math.cos(y), 0, math.sin(y)}
		ahead := f if fly else [3]f32{math.sin(y), 0, -math.cos(y)}
		move: [3]f32
		if eng.key_down(g, glfw.KEY_W) do move += ahead
		if eng.key_down(g, glfw.KEY_S) do move -= ahead
		if eng.key_down(g, glfw.KEY_D) do move += right
		if eng.key_down(g, glfw.KEY_A) do move -= right
		fast := eng.key_down(g, glfw.KEY_LEFT_SHIFT)
		speed := (f32(100) if fast else 25) if fly else (f32(6) if fast else 3)
		if move != {} do eye += linalg.normalize(move) * speed * dt
		eye.x, eye.z = clamp(eye.x, -12000, 12000), clamp(eye.z, -12000, 12000)
		n += 1
		if auto {
			yaw, pitch = math.to_degrees(math.atan2(look.x, -look.z)), -8
			eye += linalg.normalize([3]f32{look.x, 0, look.z}) * 6 * dt
			if n > 760 do break
		}
		if eng.key_pressed(g, glfw.KEY_F) do fly = !fly
		if eng.mouse_pressed(g, glfw.MOUSE_BUTTON_LEFT) || auto && n % 100 == 50 do if p, met := land_hit(l, eye, f); met {
			r := clamp(linalg.length(p - eye) * 0.12, 4, 60)
			crater_at(l, {p.x, p.z}, r)
			eng.writes_begin(g)
			things_hit(g, &a.things, {p.x, p.z}, 1.3 * r)
			eng.writes_end(g)
		}
		if (eng.key_pressed(g, glfw.KEY_V) || auto && n % 400 == 120) && !l.growing do if p, met := land_hit(l, eye, f); met do volcano_at(l, {p.x, p.z})
		if eng.key_pressed(g, glfw.KEY_Q) || auto && n % 400 == 200 do if p, met := land_hit(l, eye, f); met do quake_from(l, {p.x, p.z})
		if eng.key_pressed(g, glfw.KEY_C) do a.far.on = !a.far.on
		if eng.key_pressed(g, glfw.KEY_X) do a.far.tint = !a.far.tint
		if eng.key_pressed(g, glfw.KEY_H) do a.haze = 3 if a.haze == 1 else 0.3 if a.haze == 3 else 1
		if eng.key_pressed(g, glfw.KEY_L) do a.reach_most = 45000 if a.reach_most == 0 else 30000 if a.reach_most == 45000 else 20000 if a.reach_most == 30000 else 0
		if eng.key_pressed(g, glfw.KEY_T) do a.with_things = !a.with_things
		if eng.key_pressed(g, glfw.KEY_C) || eng.key_pressed(g, glfw.KEY_T) do far_forget(&a.far)
		if eng.key_pressed(g, glfw.KEY_R) || auto && n == 380 {
			// hills, broken rock, the coast
			if sea_world do sea_world = false
			else if rough_world do rough_world, sea_world = false, true
			else do rough_world = true
			land.wait(l)
			clear(&l.edits); clear(&l.asked)
			l.growing, l.quake.amp = false, 0
			land_make(g, l, {eye.x, eye.z}) // (between frames: nothing of this one is recorded yet)
			village(a, {eye.x, eye.z})
			things_make(g, &a.things, {eye.x, eye.z})
			far_forget(&a.far)
			a.far.edits = 0
			last = time.tick_now()
		}
		land_frame(g, l, {eye.x, eye.z}, dt)
		ground := land_height(l, {eye.x, eye.z}) + 1.6
		eye.y = max(eye.y, ground) if fly else ground
		live_draw(a, {"", eye, f}, true, true)
		if time.duration_seconds(time.tick_since(since)) > 1 do shown, worst, since = worst, 0, time.tick_now()
		eng.text_line(
			&a.text,
			0,
			fmt.tprintf(
				"%s, %s   GPU %.1f ms (4 samples a pixel)   longest frame of the last second %.0f ms",
				"broken rock" if rough_world else "coast" if sea_world else "hills",
				"flying" if fly else "walking",
				g.gpu_ms,
				shown,
			),
		)
		eng.text_line(
			&a.text,
			1,
			fmt.tprintf(
				"far circle %s (C)   show it in colours (X)   forests, villages %s (T)   slices taken this frame: %d",
				"ON" if a.far.on else "off",
				"on" if a.with_things else "off",
				a.far.stats.taken,
			),
		)
		eng.text_line(
			&a.text,
			2,
			"W A S D, Shift fast, F fly/walk   left button: meteor   V: volcano   Q: earthquake   R: hills/rock/coast   Esc",
		)
		eng.text_line(
			&a.text,
			3,
			fmt.tprintf(
				"air: %s (H), drawn to %.0f km (L: nearer)%s",
				"hazy" if a.haze > 1 else "very clear" if a.haze < 1 else "clear day",
				reach_of(a, eye.y) / 1000,
				fmt.tprintf("   the volcano grows: %.0f%%", 100 * l.grown / l.lasts) if l.growing else "",
			),
		)
		eng.text_draw(g, &a.text)
		eng.frame_end(g, &a.frame)
		if path := eng.shot_due(n - 1); path != "" {eng.image_save_png(g, &a.frame, path); break}
		if eng.key_pressed(g, glfw.KEY_F12) || auto && (n == 360 || n == 740) {
			os.make_directory_all("debug/terrain")
			shot += 1
			eng.image_save_png(
				g,
				&a.frame,
				fmt.tprintf("debug/terrain/walk-%d-%d.png", time.time_to_unix(time.now()), shot),
			)
			last = time.tick_now()
		}
		if auto && (n % 100 == 0 || g.gpu_ms > 11) {
			fmt.printf(
				"frame %d: slices %d, GPU %.1f ms, a frame %.1f ms, growing %v, shaking %v, job %v;",
				n,
				a.far.stats.taken,
				g.gpu_ms,
				dt * 1000,
				l.growing,
				l.quake.amp > 0,
				l.job.state,
			)
			for name, i in slow_names do fmt.printf(" %s %.1f", name, slow_ms[i])
			fmt.println()
		}
		a.far.stats.taken = 0
		free_all(context.temp_allocator)
	}
}

// ---------------------------------------------------------------- the checks

// What is stored and drawn, against the same place made anew: points differing, in the other threads' store and on the card
same_anew :: proc(a: ^Live, eye: [3]f32) -> (wrong, wrong_card: int) {
	l := &a.land
	card := make([]f32, 2 * land.RINGS * N * N)
	defer delete(card)
	back := eng.buffer_create(&a.g, len(card) * 4, {.TRANSFER_SRC, .TRANSFER_DST})
	defer eng.buffer_destroy(&a.g, &back)
	Copy :: struct {
		img: ^eng.Image,
		buf: ^eng.Buffer,
	}
	both := Copy{&l.image, &back}
	eng.once(&a.g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferImageCopy {
				imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
				imageExtent = {2 * N, land.RINGS * N, 1},
			}
			eng.memory_barrier(cmd, {.ALL_COMMANDS}, {.MEMORY_WRITE}, {.COPY}, {.TRANSFER_READ})
			vk.CmdCopyImageToBuffer(cmd, c.img.image, .GENERAL, c.buf.buffer, 1, &region)
			eng.memory_barrier(cmd, {.COPY}, {.TRANSFER_WRITE}, {.ALL_COMMANDS}, {.MEMORY_READ})
		}, &both)
	eng.buffer_read(&a.g, &back, slice.to_bytes(card))
	Work :: struct {
		l:                 ^Land,
		card:              []f32,
		r:                 int,
		wrong, wrong_card: int,
	}
	w: [land.RINGS]Work
	t: [land.RINGS]^thread.Thread
	for r in 0 ..< land.RINGS {
		w[r] = {l, card, r, 0, 0}
		t[r] = thread.create_and_start_with_poly_data(&w[r], proc(w: ^Work) {
			l, r := w.l, w.r
			c := l.centre[r]
			for j in c.y - N / 2 ..< c.y + N / 2 do for i in c.x - N / 2 ..< c.x + N / 2 {
				p := [2]f32{f32(i), f32(j)} * spacing(r)
				h := height(p, spacing(r))
				for e in l.edits do if e.on[l.now] do h = edit_apply(e, h, p, spacing(r))
				at := slot(i, j)
				if l.h[l.now][r][at] != h do w.wrong += 1
				if w.card[((r * N + at / N) * 2 + l.now) * N + at % N] != h do w.wrong_card += 1
			}
		})
	}
	for r in 0 ..< land.RINGS {
		thread.join(t[r])
		thread.destroy(t[r])
		wrong += w[r].wrong
		wrong_card += w[r].wrong_card
	}
	return
}

change :: proc(a: ^Live, stand, look: [3]f32) {
	l := &a.land
	at := [2]f32{stand.x, stand.z}
	report :: proc(a: ^Live, what: string, eye: [3]f32) {
		l := &a.land
		VIEWS :: 24
		seed := u32(99)
		next :: proc(s: ^u32) -> f32 {
			s^ = s^ * 1664525 + 1013904223
			return f32(s^ >> 8) / f32(1 << 24)
		}
		wrong, holes, extra, ground: u64
		for n in 0 ..< VIEWS {
			v: View
			v.eye = eye + {30 * next(&seed) - 15, 0, 30 * next(&seed) - 15}
			land_settle(a, v.eye) // (the rings follow, as in the walk)
			up := next(&seed)
			v.eye.y = land_height(l, {v.eye.x, v.eye.z}) + 1.6 + 300 * up * up * up
			turn, down := next(&seed) * math.TAU, next(&seed) * 1.4 - 0.3
			v.forward = {
				math.cos(turn) * math.cos(down),
				-math.sin(down),
				math.sin(turn) * math.cos(down),
			}
			for row := u32(0); row < a.size.y; row += 32 {
				eng.frame_begin(&a.g, &a.frame)
				p := live_push(a, v)
				p.more.x = i32(row)
				eng.compute_run(&a.g, &a.exact_pass, a.size.x, 32, &p)
				eng.frame_end(&a.g, &a.frame)
			}
			eng.frame_begin(&a.g, &a.frame)
			p := live_draw(a, v, false, false)
			eng.buffer_fill(&a.g, &a.counts, 0, 64, 0)
			eng.compute_run(&a.g, &a.check, a.size.x, a.size.y, &p)
			eng.frame_end(&a.g, &a.frame)
			c: [16]u32
			eng.buffer_read(&a.g, &a.counts, slice.to_bytes(c[:]))
			wrong += u64(c[2]); holes += u64(c[3]); extra += u64(c[4]); ground += u64(c[1])
			if c[2] > 20 do fmt.printfln("    view %d: wrong %d, holes %d; eye %.2f %.2f %.2f (%.2f up), forward %.3f %.3f %.3f", n, c[2], c[3], v.eye.x, v.eye.y, v.eye.z, v.eye.y - land_height(l, {v.eye.x, v.eye.z}), v.forward.x, v.forward.y, v.forward.z)
			if c[2] > 20 {
				p := live_push(a, v)
				for k in ([2][2]f32{{f32(a.size.x - 1 - c[10]), f32(a.size.y - 1 - c[11])}, {f32(c[8]), f32(c[9])}}) {
					uv := (2 * (k + 0.5) - {f32(a.size.x), f32(a.size.y)}) / f32(a.size.y)
					q, _ := land_hit(
						l,
						v.eye,
						linalg.normalize(
							v.forward * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y,
						),
					)
					fmt.printfln(
						"      a corner of them: pixel %.0f %.0f: %.1f %.1f %.1f, %.0f m off; from the nearest ring's middle %.1f %.1f, from the eye %.1f %.1f",
						k.x,
						k.y,
						q.x,
						q.y,
						q.z,
						linalg.length(q - v.eye),
						q.x - f32(l.centre[0].x) / 4,
						q.z - f32(l.centre[0].y) / 4,
						q.x - v.eye.x,
						q.z - v.eye.z,
					)
				}
			}
			free_all(context.temp_allocator)
		}
		fmt.printfln(
			"%-34s %d random views: ground %d pixels; holes %d, ground in the sky %d, wrong %.4f%%",
			what,
			VIEWS,
			ground,
			holes,
			extra,
			100 * f64(wrong) / f64(VIEWS * a.size.x * a.size.y),
		)
	}
	report(a, "village on levelled places", stand)
	// away over a kilometre and back, craters left behind
	crater_at(l, at + {40, 25}, 15)
	crater_at(l, at + {-300, 80}, 60)
	land_settle(a, stand)
	report(a, "two craters", stand + {30, 0, 15})
	if eng.env("NME_T_SHORT") != "" do return
	for k in 1 ..= 60 {
		x := f32(k if k <= 30 else 60 - k) * 60
		land_settle(a, stand + {x, 0, -0.7 * x})
	}
	w, c := same_anew(a, stand)
	fmt.printfln(
		"%-34s points unlike the same place made anew: %d, on the card %d of %d",
		"1.5 km away and back",
		w,
		c,
		land.RINGS * N * N,
	)
	report(a, "back at the craters", stand)
	volcano_at(l, at + 750 * linalg.normalize([2]f32{look.x, look.z}))
	land_settle(a, stand)
	land_settle(a, stand)
	fmt.printfln(
		"%-34s made in %.0f ms, %.1f million points",
		"volcano (25 s to grow)",
		l.job.ms,
		f64(l.stats.points) / 1e6,
	)
	l.grown = 0.5 * l.lasts
	report(a, "volcano half grown", stand)
	crater_at(l, at + {-30, -40}, 12) // while it grows
	land_settle(a, stand)
	for l.job.state != .None || len(l.asked) > 0 do land_settle(a, stand)
	l.grown = l.lasts
	land_settle(a, stand)
	w, c = same_anew(a, stand)
	fmt.printfln(
		"%-34s points unlike the same place made anew: %d, on the card %d",
		"volcano grown, a crater meanwhile",
		w,
		c,
	)
	report(a, "volcano grown", stand)
	quake_from(l, at + {200, 0})
	l.quake.t = 4.2
	report(a, "earthquake passing", stand)
	l.quake.amp = 0
	volcano_at(l, at + {-900, 700}) // the second goes back to the first layer: that one must catch up
	land_settle(a, stand)
	for l.job.state != .None || len(l.asked) > 0 do land_settle(a, stand)
	l.grown = l.lasts
	land_settle(a, stand)
	w, c = same_anew(a, stand)
	fmt.printfln(
		"%-34s points unlike the same place made anew: %d, on the card %d",
		"a second volcano",
		w,
		c,
	)
}

// A flight and a run with everything going on, at 60 pictures a second: what a frame costs at the worst; then pictures
moving :: proc(a: ^Live, stand, look: [3]f32) {
	l := &a.land
	g := &a.g
	along := linalg.normalize([3]f32{look.x, 0, look.z})
	if eng.env("NME_T_SHORT") == "" do for part in ([]struct {
			name:      string,
			speed, up: f32,
			events:    bool,
		}{{"standing", 0, 1.6, false}, {"run, 6 m/s", 6, 1.6, false}, {"flight, 50 m/s", 50, 60, false}, {"run, everything changing", 6, 1.6, true}, {"flight, everything changing", 50, 60, true}}) {
		land_settle(a, stand)
		l.stats = {}
		live_times = {
			on = true,
		}
		sum, worst: f64
		FRAMES :: 480
		eye := stand
		for f in 0 ..< FRAMES {
			t0 := time.tick_now()
			if !eng.frame_begin(g, &a.frame) do return
			eye += along * part.speed / 60
			if part.events {
				if f == 5 do volcano_at(l, {eye.x, eye.z} + {along.x, along.z} * 800)
				if f == 60 do quake_from(l, {eye.x + 100, eye.z})
				if f % 40 == 20 do crater_at(l, {eye.x, eye.z} + {along.x, along.z} * 60 + {f32(f % 7) * 6 - 18, 0}, 15)
			}
			t := time.tick_now()
			land_frame(g, l, {eye.x, eye.z}, 1.0 / 60)
			eye.y = land_height(l, {eye.x, eye.z}) + part.up
			live_draw(a, {"", eye, look}, true, true)
			ms := time.duration_milliseconds(time.tick_since(t))
			sum += ms
			worst = max(worst, ms)
			eng.frame_end(g, &a.frame)
			free_all(context.temp_allocator)
			if left := time.Duration(16_600_000) - time.tick_since(t0); left > 0 do time.sleep(left)
		}
		live_times.on = false
		n := f64(live_times.n)
		fmt.printfln("%-28s GPU: ground %.3f ms, plain shading %.3f; CPU a frame %.2f ms, the worst %.2f; %d changes made on the side, the longest %.0f ms; late %d", part.name, live_times.grid / n, live_times.shade / n, sum / FRAMES, worst, l.stats.jobs, l.stats.make_worst, l.stats.late)
		for l.growing || l.job.state != .None || len(l.asked) > 0 {
			l.grown = l.lasts
			land_settle(a, stand)
		}
		l.quake.amp = 0
	}
	// the card at its full pace (paced, it slows its clock and the times mean nothing)
	paced :: proc(a: ^Live, what: string, v: View, houses := true) {
		for k in 0 ..< 300 {
			if k == 60 do live_times = {
				on = true,
			}
			if !eng.frame_begin(&a.g, &a.frame) do return
			live_draw(a, v, houses, true)
			eng.frame_end(&a.g, &a.frame)
			free_all(context.temp_allocator)
		}
		live_times.on = false
		fmt.printfln(
			"%-28s GPU at full pace: ground %.3f ms (%.2f million triangles), plain shading %.3f",
			what,
			live_times.grid / f64(live_times.n),
			f64(a.n_tiles) * 2048 / 1e6,
			live_times.shade / f64(live_times.n),
		)
	}
	w := View{"", stand, look}
	paced(a, "standing still", w)
	paced(a, "... without the houses", w, false)
	l.growing, l.lasts, l.grown = true, 25, 12
	paced(a, "a mountain growing", w)
	quake_from(l, {stand.x + 200, stand.z})
	l.quake.t = 4
	paced(a, "... and an earthquake", w)
	l.growing, l.quake.amp = false, 0
	if eng.env("NME_T_SHORT") != "" do return
	// pictures: anew
	clear(&l.edits)
	land_make(g, l, {stand.x, stand.z})
	village(a, {stand.x, stand.z})
	land_settle(a, stand)
	a.samples = 4
	shot :: proc(a: ^Live, name: string, v: View) {
		eng.frame_begin(&a.g, &a.frame)
		live_draw(a, v, true, true)
		eng.frame_end(&a.g, &a.frame)
		eng.image_save_png(&a.g, &a.frame, fmt.tprintf("debug/terrain/%s.png", name))
	}
	v := View{"", stand + {0, 22, 0} - along * 60, linalg.normalize(along + {0, -0.16, 0})}
	shot(a, "change_1_village", v)
	at := [2]f32{stand.x, stand.z}
	crater_at(l, at + {along.x, along.z} * 45, 15)
	crater_at(l, at + {along.x, along.z} * 260 + {90, 0}, 50)
	land_settle(a, stand)
	shot(a, "change_2_craters", v)
	volcano_at(l, at + {along.x, along.z} * 800)
	land_settle(a, stand)
	for l.job.state != .None || len(l.asked) > 0 do land_settle(a, stand)
	l.grown = 0.5 * l.lasts
	shot(a, "change_3_volcano_half", v)
	l.grown = l.lasts
	land_settle(a, stand)
	shot(a, "change_4_volcano", v)
	quake_from(l, at + {along.x, along.z} * -150)
	l.quake.t = 3.6
	shot(a, "change_5_quake", v)
}
