// FOREST.md, stage 1: where may a forest of single trees turn into a raised layer of the land? Plain cone trees at a real forest's
// density, by one rule asked on the card (src/engine/world/shaders/terrain/forest.slang); nothing of them is kept but the layer's points.
//   NME_T=forest odin run src/demos/terrain: the mouse looks, W A S D, Shift fast, F walk or fly, G a flight by itself (50 m/s), V the next view
//   1 .. 5 the change begins at 200, 300, 500, 800, 1,200 m   B how wide it is   L trees and layer, trees alone, layer alone
//   C the layer sharp (each pixel finds its crown by the rule) or soft (by its points)
//   E trees at a forest's edges stay longer   X the layer in colours   H air   F12 a picture into debug/terrain   Esc
//   NME_T=forest_test: the same views each way: pictures for the brightness, then what each costs
package main

import eng "../../engine/world/gpu"
import "../../engine/world/land"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:time"
import "vendor:glfw"

F_STEP :: f32(5) // m, forest.slang's STEP
F_TOP :: f32(16) // the layer's highest
F_BEGINS := [5]f32{200, 300, 500, 800, 1200}
F_WIDE := [3]f32{0.15, 0.4, 1} // of where it begins
F_WIDE_NAMES := [3]string{"narrow", "medium", "wide"}
F_PLACES :: 1024 // places kept each way about the eye (forest.slang's PLACES)
F_ALL :: f32(3000) // trees alone: so far

Forest :: struct {
	canopy, mean, places:                 eng.Image,
	list:                                 eng.Buffer,
	make_, seen, trees, mean_pass, place: eng.Compute,
	made:                                 [land.RINGS][2]int, // the rings' middles the layer was made for
	places_at:                            [2]int, // the middle of the places kept
	ready:                                bool,
	begins, wide, way:                    int, // way: 0 both, 1 trees alone, 2 the layer alone
	edges, tint, soft:                    bool, // soft: the layer by its points alone, no crowns
}
forest: Forest
@(private = "file")
f_names: [dynamic]string
@(private = "file")
f_ms: [dynamic]f64
@(private = "file")
f_n: int // frames summed; below 0: none

forest_main :: proc(mode: string) {
	a, fo := &live, &forest
	walking := mode == "forest"
	a.size = {2560, 1440} if walking else FULL
	a.samples = 4 if walking else 1
	a.haze = 1
	eng.init(
		&a.g,
		{
			title = "NME forest test",
			width = 1280,
			height = 720,
			borderless = walking,
			vsync = walking,
		},
	)
	defer eng.shutdown(&a.g)
	g, l := &a.g, &a.land
	image :: proc(g: ^eng.Gpu, w, h: u32) -> (i: eng.Image) {
		i = eng.image_create(g, w, h, .R32_SFLOAT, {.STORAGE, .COLOR_ATTACHMENT})
		eng.image_general(g, &i)
		return
	}
	a.found = image(g, a.size.x, a.size.y)
	a.hides = image(g, (a.size.x + 7) / 8, (a.size.y + 7) / 8)
	a.depth = eng.image_create(g, a.size.x, a.size.y, .D32_SFLOAT, {.DEPTH_STENCIL_ATTACHMENT})
	a.frame = eng.image_create(g, a.size.x, a.size.y, .R8G8B8A8_UNORM, {.STORAGE, .TRANSFER_SRC})
	a.tiles = eng.buffer_create(g, 1 << 21, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	a.sums = eng.buffer_create(g, int(a.size.x * a.size.y) * 16, {.STORAGE_BUFFER})
	a.args = eng.buffer_create(
		g,
		32,
		{.STORAGE_BUFFER, .INDIRECT_BUFFER, .TRANSFER_DST, .TRANSFER_SRC},
	)
	a.text = eng.text_create(g, &a.frame, rows = 4)
	fo.canopy = eng.image_create(g, land.N, land.RINGS * land.N, .R32_UINT, {.STORAGE, .SAMPLED})
	eng.image_general(g, &fo.canopy)
	fo.mean = eng.image_create(g, 64, 8, .R32G32B32A32_SFLOAT, {.STORAGE})
	eng.image_general(g, &fo.mean)
	fo.places = eng.image_create(g, F_PLACES, F_PLACES, .R32_UINT, {.STORAGE})
	eng.image_general(g, &fo.places)
	fo.list = eng.buffer_create(g, 16 << 20, {.STORAGE_BUFFER})
	l.over = F_TOP
	spots := forest_views()
	land_make(g, l, {spots[0].eye.x, spots[0].eye.z})
	S :: size_of(Live_Push)
	h := eng.Sampled{&l.image, eng.sampler_create(g)}
	c := eng.Sampled{&fo.canopy, h.sampler}
	a.grid = eng.raster_create(
		g,
		"terrain_forest_grid",
		[]eng.Binding{h, c, eng.Texels{&a.tiles, .R32G32B32A32_SINT}},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	a.hide = eng.compute_create(g, "terrain_live_hide", []eng.Binding{h, &a.found, &a.hides}, S)
	a.shade = eng.compute_create(
		g,
		"terrain_forest_shade",
		[]eng.Binding{h, c, &a.found, &a.frame, &a.sums, &fo.mean, &fo.places},
		S,
	)
	fo.place = eng.compute_create(g, "terrain_forest_place", []eng.Binding{h, &fo.places}, S)
	fo.make_ = eng.compute_create(g, "terrain_forest_make", []eng.Binding{h, &fo.canopy}, S)
	fo.seen = eng.compute_create(
		g,
		"terrain_forest_seen",
		[]eng.Binding{h, &a.hides, &a.args, &fo.list},
		S,
	)
	fo.trees = eng.raster_create(
		g,
		"terrain_forest_trees",
		[]eng.Binding{h, &fo.list},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	fo.mean_pass = eng.compute_create(g, "terrain_forest_mean", []eng.Binding{h, &fo.mean}, S)
	fo.begins, fo.wide, fo.edges = 2, 1, true
	f_n = -1
	g.on_timings = proc(g: ^eng.Gpu, names: []string, ms: []f64) {
		if f_n < 0 do return
		for name, i in names {
			k, found := slice.linear_search(f_names[:], name)
			if !found {
				append(&f_names, name)
				append(&f_ms, 0)
				k = len(f_names) - 1
			}
			f_ms[k] += ms[i]
		}
		f_n += 1
	}
	for k in 0 ..< 40 { 	// how deep one sees into the forest
		if !eng.frame_begin(g, &a.frame) do return
		p := live_push(a, spots[0])
		p.more.x = i32(k)
		eng.compute_run(g, &fo.mean_pass, 64, 8, &p)
		eng.frame_end(g, &a.frame)
	}
	land_settle(a, spots[0].eye)
	if walking do forest_walk(a, spots[:])
	else do forest_test(a, spots[:])
	land.wait(l)
}

// ---------------------------------------------------------------- the rule's pattern, asked here for good places to stand (forest.slang)

@(private = "file")
part :: proc(x, y: i32) -> f32 {
	v := [2]u32{u32(x), u32(y)} * 1664525 + 1013904223
	v.x += v.y * 1664525; v.y += v.x * 1664525
	v ~= {v.x >> 16, v.y >> 16}
	v.x += v.y * 1664525
	return f32((v.x ~ (v.x >> 16)) >> 8) / 16777216
}
@(private = "file")
slow :: proc(p: [2]f32) -> f32 {
	c := [2]i32{i32(math.floor(p.x)), i32(math.floor(p.y))}
	f := p - {f32(c.x), f32(c.y)}
	u := f * f * (3 - 2 * f)
	return(
		math.lerp(
			math.lerp(part(c.x, c.y), part(c.x + 1, c.y), u.x),
			math.lerp(part(c.x, c.y + 1), part(c.x + 1, c.y + 1), u.x),
			u.y,
		) *
			2 -
		1 \
	)
}
forest_dense :: proc(p: [2]f32) -> f32 {
	if height(p, 16) > 430 do return 0
	return math.smoothstep(f32(-0.2), f32(0.04), slow(p / 700) + 0.35 * slow(p / 110 + 31.7))
}

forest_views :: proc() -> (out: [3]View) {
	turned :: proc(k: int) -> [2]f32 {a := f32(k) / 16 * math.TAU; return {
			math.cos(a),
			math.sin(a),
		}}
	// a meadow with wooded slopes before it; a hill with forest all about
	best := [2]f32{-1, -1}
	for z := f32(-7000); z <= 7000; z += 140 do for x := f32(-7000); x <= 7000; x += 140 {
		p := [2]f32{x, z}
		h := height(p, 16)
		open := forest_dense(p) == 0 && forest_dense(p + {40, 0}) == 0 && forest_dense(p - {40, 0}) == 0 && forest_dense(p + {0, 40}) == 0 && forest_dense(p - {0, 40}) == 0
		if !open do continue
		for k in 0 ..< 16 {
			d := turned(k)
			seen, up, view := f32(0), f32(-1), f32(0)
			clear_ := true
			for r := f32(80); r <= 3000; r *= 1.12 {
				q := p + d * r
				tall := height(q, 16)
				dense := forest_dense(q)
				if r < 150 && dense > 0 do clear_ = false
				if e := (tall - h) / r; e > up {
					if dense > 0.5 && r > 150 do seen += min(e - max(up, -0.3), 0.1)
					up = e
				}
				if (tall - h) / r < -0.04 do view += dense * (1 if up < 0.02 else 0.3)
			}
			if clear_ && h < 200 && seen > best[0] do best[0], out[0] = seen, View{"meadow", {x, h + 1.6, z}, linalg.normalize([3]f32{d.x, 0.06, d.y})}
			if h > 200 && view > best[1] do best[1], out[1] = view, View{"hilltop", {x, h + 1.6, z}, linalg.normalize([3]f32{d.x, -0.1, d.y})}
		}
	}
	out[2] = {
		"flight",
		out[0].eye + {0, 120, 0} - 300 * [3]f32{out[0].forward.x, 0, out[0].forward.z},
		linalg.normalize(out[0].forward + {0, -0.22, 0}),
	}
	return
}

// ---------------------------------------------------------------- a frame

@(private = "file")
range_of :: proc(fo: ^Forest) -> (from, to: f32, edges: bool) {
	switch fo.way {
	case 1:
		return F_ALL, F_ALL + 1, false
	case 2:
		return 0, 1, false
	}
	b := F_BEGINS[fo.begins]
	return b, b * (1 + F_WIDE[fo.wide]), fo.edges
}

@(private = "file")
push_of :: proc(a: ^Live, v: View) -> (p: Live_Push) {
	p = live_push(a, v)
	edges: bool
	p.wave_at.x, p.wave_at.y, edges = range_of(&forest)
	p.wave_amp, p.wave_t = 0, f32(int(edges) + 2 * int(forest.tint) + 4 * int(forest.soft))
	return
}

// The layer's points for where the rings have moved to
@(private = "file")
layer_make :: proc(a: ^Live, v: View) {
	g, l, fo := &a.g, &a.land, &forest
	N :: land.N
	strip :: proc(a: ^Live, v: View, r: int, lo, hi: [2]int) {
		p := push_of(a, v)
		p.size_time.x, p.size_time.y = f32(lo.x), f32(lo.y)
		p.more.x = i32(r | (hi.x - lo.x) << 8)
		eng.compute_run(&a.g, &forest.make_, u32(hi.x - lo.x), u32(hi.y - lo.y), &p)
	}
	some := false
	for r in 0 ..< land.RINGS {
		c, o := l.centre[r], fo.made[r]
		if fo.ready && c == o do continue
		some = true
		lo, hi := c - N / 2, c + N / 2
		if d := c - o; !fo.ready || abs(d.x) >= N || abs(d.y) >= N do strip(a, v, r, lo, hi)
		else {
			if d.x != 0 do strip(a, v, r, {o.x + N / 2 if d.x > 0 else lo.x, lo.y}, {hi.x if d.x > 0 else o.x - N / 2, hi.y})
			if d.y != 0 do strip(a, v, r, {lo.x, o.y + N / 2 if d.y > 0 else lo.y}, {hi.x, hi.y if d.y > 0 else o.y - N / 2})
		}
		fo.made[r] = c
	}
	{ 	// the places, in steps of 16
		middle := [2]int {
			int(math.floor(v.eye.x / F_STEP / 16)) * 16,
			int(math.floor(v.eye.z / F_STEP / 16)) * 16,
		}
		some_places :: proc(a: ^Live, v: View, lo, hi: [2]int) {
			p := push_of(a, v)
			p.more.x, p.more.y, p.samples = i32(lo.x), i32(lo.y), f32(hi.x - lo.x)
			eng.compute_run(&a.g, &forest.place, u32(hi.x - lo.x), u32(hi.y - lo.y), &p)
		}
		H :: F_PLACES / 2
		o := fo.places_at
		lo, hi := middle - H, middle + H
		d := middle - o
		if !fo.ready || abs(d.x) >= F_PLACES || abs(d.y) >= F_PLACES do some_places(a, v, lo, hi)
		else {
			if d.x != 0 do some_places(a, v, {o.x + H if d.x > 0 else lo.x, lo.y}, {hi.x if d.x > 0 else o.x - H, hi.y})
			if d.y != 0 do some_places(a, v, {lo.x, o.y + H if d.y > 0 else lo.y}, {hi.x, hi.y if d.y > 0 else o.y - H})
		}
		if !fo.ready || d != {} do some = true
		fo.places_at = middle
	}
	fo.ready = true
	if some do eng.memory_barrier(g.cmd, {.COMPUTE_SHADER}, {.SHADER_STORAGE_WRITE}, {.VERTEX_SHADER, .COMPUTE_SHADER}, {.SHADER_SAMPLED_READ})
}

forest_draw :: proc(a: ^Live, v: View) {
	g, fo := &a.g, &forest
	p := push_of(a, v)
	tiles := make([dynamic][4]i32, 0, 8192, context.temp_allocator)
	aspect := f32(a.size.x) / f32(a.size.y)
	planes := [4][3]f32 {
		linalg.normalize(v.forward * aspect + p.right.xyz * p.forward.w),
		linalg.normalize(v.forward * aspect - p.right.xyz * p.forward.w),
		linalg.normalize(v.forward + p.up.xyz * p.forward.w),
		linalg.normalize(v.forward - p.up.xyz * p.forward.w),
	}
	land.tiles_into(&a.land, v.eye, planes[:], {0, p.size_time.w}, &tiles)
	a.n_tiles = len(tiles)
	eng.writes_begin(g)
	assert(
		eng.buffer_write(g, &a.tiles, 0, slice.to_bytes(tiles[:])),
		"too many tiles for a frame",
	)
	START := [8]u32{30, 0, 0, 0, 42, 0, 0, 0}
	eng.buffer_write(g, &a.args, 0, slice.bytes_from_ptr(&START, size_of(START)))
	eng.writes_end(g)
	eng.stamp(g, "(tiles)")
	layer_make(a, v)
	// the places that may be in the picture: a box round the part of the circle looked at
	most := p.wave_at.y * (2 if int(p.wave_t) & 1 != 0 else 1) + 2 * F_STEP
	lo, hi := v.eye.xz, v.eye.xz
	if abs(v.forward.y) < 0.4 {
		ahead := math.atan2(v.forward.z, v.forward.x)
		for k in 0 ..= 4 {
			t := ahead + f32(k - 2) * math.to_radians(f32(31)) // (124 degrees: the picture's 103 and what tilting adds)
			q :=
				v.eye.xz +
				most / math.cos(math.to_radians(f32(15.5))) * [2]f32{math.cos(t), math.sin(t)}
			lo, hi = linalg.min(lo, q), linalg.max(hi, q)
		}
		lo -= 20; hi += 20
	} else do lo, hi = lo - most, hi + most
	first := [2]i32{i32(math.floor(lo.x / F_STEP)), i32(math.floor(lo.y / F_STEP))}
	n := [2]u32 {
		u32(math.ceil((hi.x - lo.x) / F_STEP)) + 1,
		u32(math.ceil((hi.y - lo.y) / F_STEP)) + 1,
	}
	for k in 0 ..< a.samples {
		if a.samples > 1 {
			AT := [4][2]f32{{-0.125, -0.375}, {0.375, -0.125}, {0.125, 0.375}, {-0.375, 0.125}}
			p.right.w, p.up.w = AT[k].x, AT[k].y
		}
		p.more.x, p.more.y = 0, i32(k)
		eng.raster_draw(
			g,
			&a.grid,
			&a.found,
			&a.depth,
			{0 = transmute(u32)f32(1e30)},
			32 * 32 * 6,
			u32(a.n_tiles),
			&p,
			keep_depth = true,
		)
		if most > 2 * F_STEP + 1 {
			if k == 0 {
				eng.compute_run(g, &a.hide, a.size.x, a.size.y, &p)
				q := p
				q.more.x, q.more.y, q.samples = first.x, first.y, f32(n.x)
				eng.compute_run(g, &fo.seen, n.x, n.y, &q)
			}
			for which in 0 ..= 1 {
				p.more.x = i32(which)
				eng.depth_to_read(g, &a.depth)
				eng.raster_draw(
					g,
					&fo.trees,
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
			}
		}
		p.more.x = 0
		eng.compute_run(g, &a.shade, a.size.x, a.size.y, &p)
	}
}

// ---------------------------------------------------------------- the walk

forest_walk :: proc(a: ^Live, spots: []View) {
	g, l, fo := &a.g, &a.land, &forest
	eye: [3]f32
	yaw, pitch: f32
	fly, by_itself := false, false
	spot, shot := 0, 0
	stand :: proc(v: View, eye: ^[3]f32, yaw, pitch: ^f32) {
		eye^ = v.eye
		yaw^, pitch^ =
			math.to_degrees(math.atan2(v.forward.x, -v.forward.z)),
			math.to_degrees(math.asin(v.forward.y))
	}
	stand(spots[0], &eye, &yaw, &pitch)
	last := time.tick_now()
	auto, n := eng.env("NME_T_AUTO") != "", 0
	eng.mouse_capture(g, true)
	for eng.frame_begin(g, &a.frame) {
		dt := min(f32(time.duration_seconds(time.tick_since(last))), 0.05)
		last = time.tick_now()
		n += 1
		m := eng.mouse_moved(g)
		if !auto {
			yaw += m.x * 0.06
			pitch = clamp(pitch - m.y * 0.06, -89, 89)
		}
		for key, i in ([5]i32{glfw.KEY_1, glfw.KEY_2, glfw.KEY_3, glfw.KEY_4, glfw.KEY_5}) do if eng.key_pressed(g, key) do fo.begins, fo.way = i, 0
		if eng.key_pressed(g, glfw.KEY_B) do fo.wide = (fo.wide + 1) % 3
		if eng.key_pressed(g, glfw.KEY_L) do fo.way = (fo.way + 1) % 3
		if eng.key_pressed(g, glfw.KEY_E) do fo.edges = !fo.edges
		if eng.key_pressed(g, glfw.KEY_X) do fo.tint = !fo.tint
		if eng.key_pressed(g, glfw.KEY_C) do fo.soft = !fo.soft
		if eng.key_pressed(g, glfw.KEY_H) do a.haze = 3 if a.haze == 1 else 0.3 if a.haze == 3 else 1
		if eng.key_pressed(g, glfw.KEY_F) do fly, by_itself = !fly, false
		if eng.key_pressed(g, glfw.KEY_G) || auto && n == 60 do by_itself = !by_itself
		if by_itself do fly = true
		if eng.key_pressed(g, glfw.KEY_V) {
			spot = (spot + 1) % len(spots)
			stand(spots[spot], &eye, &yaw, &pitch)
			fly, by_itself = spot == 2, false
		}
		y, q := math.to_radians(yaw), math.to_radians(pitch)
		f := [3]f32{math.sin(y) * math.cos(q), math.sin(q), -math.cos(y) * math.cos(q)}
		right := [3]f32{math.cos(y), 0, math.sin(y)}
		level := [3]f32{math.sin(y), 0, -math.cos(y)}
		ahead := f if fly else level
		move: [3]f32
		if eng.key_down(g, glfw.KEY_W) do move += ahead
		if eng.key_down(g, glfw.KEY_S) do move -= ahead
		if eng.key_down(g, glfw.KEY_D) do move += right
		if eng.key_down(g, glfw.KEY_A) do move -= right
		fast := eng.key_down(g, glfw.KEY_LEFT_SHIFT)
		if move != {} do eye += linalg.normalize(move) * ((f32(100) if fast else 25) if fly else (f32(6) if fast else 3)) * dt
		if by_itself do eye += level * 50 * dt
		eye.x, eye.z = clamp(eye.x, -12000, 12000), clamp(eye.z, -12000, 12000)
		land_frame(g, l, {eye.x, eye.z}, dt)
		ground := land_height(l, {eye.x, eye.z}) + 1.6
		if by_itself {
			most := ground
			for k in 1 ..= 6 do most = max(most, height({eye.x, eye.z} + {level.x, level.z} * 50 * f32(k), 16))
			eye.y += (most + 90 - eye.y) * (1 - math.exp(-dt * 0.7))
		}
		eye.y = max(eye.y, ground) if fly else ground
		forest_draw(a, {"", eye, f})
		from, to, _ := range_of(fo)
		px := 10 * live_push(a, {"", eye, f}).forward.w * f32(a.size.y) / 2
		way :=
			fmt.tprintf("trees turn into the layer from %.0f m (a 10 m crown: %.0f pixels) to %.0f m (%.0f)", from, px / from, to, px / to) if fo.way == 0 else "trees alone, to 3 km" if fo.way == 1 else "the layer alone"
		eng.text_line(&a.text, 0, fmt.tprintf("%s   (1 2 3 4 5, L)", way))
		eng.text_line(
			&a.text,
			1,
			fmt.tprintf(
				"the layer is %s (C)   the change is %s (B)   trees at edges stay longer: %s (E)   layer in colours: %s (X)   air %s (H)",
				"soft" if fo.soft else "sharp",
				F_WIDE_NAMES[fo.wide],
				"yes" if fo.edges else "no",
				"yes" if fo.tint else "no",
				"hazy" if a.haze > 1 else "very clear" if a.haze < 1 else "clear",
			),
		)
		eng.text_line(
			&a.text,
			2,
			"W A S D, Shift fast, F walk/fly, G flight by itself, V next view, F12 picture, Esc",
		)
		eng.text_line(
			&a.text,
			3,
			fmt.tprintf("GPU %.1f ms (4 samples a pixel; no upscaler here)", g.gpu_ms),
		)
		eng.text_draw(g, &a.text)
		eng.frame_end(g, &a.frame)
		if eng.key_pressed(g, glfw.KEY_F12) || auto && n % 240 == 0 {
			os.make_directory_all("debug/terrain")
			shot += 1
			eng.image_save_png(
				g,
				&a.frame,
				fmt.tprintf(
					"%s/forest-%d-%d.png",
					"debug/terrain" if auto else "debug/terrain",
					time.time_to_unix(time.now()),
					shot,
				),
			)
			last = time.tick_now()
		}
		if auto && n > 720 do break
		free_all(context.temp_allocator)
	}
}

// ---------------------------------------------------------------- the test

forest_test :: proc(a: ^Live, spots: []View) {
	g, fo := &a.g, &forest
	os.make_directory_all("debug/terrain")
	Try :: struct {
		name:              string,
		way, begins, wide: int,
		soft:              bool,
	}
	tries := []Try {
		{"trees", 1, 0, 0, false},
		{"200", 0, 0, 1, false},
		{"300", 0, 1, 1, false},
		{"500", 0, 2, 1, false},
		{"800", 0, 3, 1, false},
		{"layer", 2, 0, 0, false},
		{"soft300", 0, 1, 1, true},
	}
	for v in spots {
		land_settle(a, v.eye)
		v := v
		if v.name != "flight" do v.eye.y = land_height(&a.land, {v.eye.x, v.eye.z}) + 1.6
		fmt.printfln("%s: eye %.0f %.0f %.0f", v.name, v.eye.x, v.eye.y, v.eye.z)
		for t in tries {
			fo.way, fo.begins, fo.wide, fo.soft = t.way, t.begins, t.wide, t.soft
			a.samples = 4
			if !eng.frame_begin(g, &a.frame) do return
			forest_draw(a, v)
			eng.frame_end(g, &a.frame)
			eng.image_save_png(
				g,
				&a.frame,
				fmt.tprintf("debug/terrain/forest_%s_%s.png", v.name, t.name),
			)
			if eng.env("NME_T_SHORT") != "" do continue
			a.samples = 1
			clear(&f_names); clear(&f_ms)
			for n in 0 ..< 200 {
				if n == 60 do f_n = 0
				if !eng.frame_begin(g, &a.frame) do return
				forest_draw(a, v)
				eng.frame_end(g, &a.frame)
				free_all(context.temp_allocator)
			}
			n := f64(f_n)
			f_n = -1
			fmt.printf("  %-6s", t.name)
			for name, i in f_names do if len(name) > 8 && name[:8] == "terrain_" do fmt.printf(" %s %.3f", name[8:], f_ms[i] / n)
			c: [8]u32
			eng.buffer_read(g, &a.args, slice.to_bytes(c[:]))
			fmt.printfln("  trees drawn %d", c[1] + c[5])
		}
	}
}
