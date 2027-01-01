// LARGE_TERRAIN.md, stage 1: three ways of finding the ground, on one 16 km test ground, timed and checked beside the engine.
//   A  a coarse lid drawn over the ground, then each pixel's ray from there on
//   B  rays alone, a coarse picture of distances first
//   C  the ground as triangles: C1 every stored point in the nearest ring, every second one further out (the one taken); C2 every
//      second everywhere; C4 every fourth
//
//   odin run src/demos/terrain      build and time all (NME_T=time)
//   NME_T=holes                     50 random views about each place, against the exact search
//   NME_T=check                     against the slow exact search, at half size
//   NME_T=shots                     a picture of each view and way in debug/terrain
//   NME_T=calm                      how much the picture flickers at a run, against a clean one of the same moment
//   NME_T_VIEW=<name>  NME_T_WAY=<A, B, C1, C2, C4>  only these
package main

import eng "../../engine/world/gpu"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import vk "vendor:vulkan"

Push :: struct {
	size_time, eye, forward, right, up: [4]f32,
	more:                               [4]u32,
}

View :: struct {
	name:         string,
	eye, forward: [3]f32,
}

Way :: struct {
	name: string,
	step: int, // C: points a triangle's side
	near: int, // C: the same in the nearest ring
}

WAYS :: [?]Way{{"A", 0, 0}, {"B", 0, 0}, {"C1", 2, 1}, {"C2", 2, 2}, {"C4", 4, 4}}
FULL :: [2]u32{2176, 1224} // 1440p at 85%
FOCAL_UP :: f32(35.25) // half the view, up and down

App :: struct {
	g:                                                                                eng.Gpu,
	ground:                                                                           Ground,
	size:                                                                             [2]u32,
	heights, tops:                                                                    eng.Image,
	sampler:                                                                          vk.Sampler,
	lid, tiles:                                                                       eng.Buffer,
	starts, blocks, found, exact, depth, frame:                                       eng.Image,
	counts, sums:                                                                     eng.Buffer,
	march_a, march_b, count_a, count_b, beam, exact_pass, check, shade, add, flicker: eng.Compute,
	lid_pass, grid_pass:                                                              eng.Compute,
	n_tiles:                                                                          int,
	boxes:                                                                            [RINGS][dynamic][2][3]f32, // the tiles' boxes, for the way last drawn
	boxed:                                                                            [3]int, // that way's steps and tile
	shift:                                                                            [2]f32, // the pixel's place moved (the clean picture)
	rings:                                                                            int,
}

app: App // (the timings' callback adds to it)
times: struct {
	on:      bool,
	names:   [dynamic]string,
	sum:     [dynamic]f64,
	n:       int,
	listing: f64, // the CPU's list of tiles
}

main :: proc() {
	a := &app
	mode := strings.clone(eng.env("NME_T") if eng.env("NME_T") != "" else "time") // (the temporary store is emptied after each view)
	if mode == "walk" ||
	   mode == "change" ||
	   mode == "moving" ||
	   mode == "far" ||
	   mode == "sea" ||
	   mode == "reach" { 	// (live.odin)
		live_main(mode)
		return
	}
	if mode == "forest" || mode == "forest_test" { 	// (forest.odin)
		forest_main(mode)
		return
	}
	a.size = {1088, 612} if mode == "check" else {544, 306} if mode == "holes" else FULL
	eng.init(
		&a.g,
		{
			title = "NME terrain test",
			width = 1280,
			height = 720,
			borderless = mode == "time",
			vsync = false,
		},
	)
	defer eng.shutdown(&a.g)
	resources(a)
	a.rings = RINGS
	a.g.on_timings = proc(g: ^eng.Gpu, names: []string, ms: []f64) {
		if !times.on do return
		for name, i in names {
			k, found := slice.linear_search(times.names[:], name)
			if !found {
				append(&times.names, name)
				append(&times.sum, 0)
				k = len(times.names) - 1
			}
			times.sum[k] += ms[i]
		}
		times.n += 1
	}
	os.make_directory_all("debug/terrain")
	for v in views() {
		if only := eng.env("NME_T_VIEW"); only != "" && only != v.name do continue
		ground_load(a, {v.eye.x, v.eye.z})
		view := v
		view.eye = view.eye - {a.ground.centre.x, 0, a.ground.centre.y}
		switch mode {
		case "check":
			check(a, view)
		case "shots":
			for w in WAYS do if wanted(w) {
				frame(a, view, w, true)
				eng.image_save_png(&a.g, &a.frame, fmt.tprintf("debug/terrain/%s_%s.png", v.name, w.name))
			}
		case "calm":
			calm(a, view)
		case "holes":
			holes(a, view)
		case:
			timing(a, view)
		}
		free_all(context.temp_allocator)
	}
}

TILE :: 32 // way C's squares a tile's side (grid.slang); the lid's: 8

wanted :: proc(w: Way) -> bool {
	only := eng.env("NME_T_WAY")
	return only == "" || only == w.name
}

// ---------------------------------------------------------------- the views, found on the ground itself

views :: proc() -> (out: [6]View) {
	SPAN, STEP :: 9000, 60
	top, flat, crest: [2]f32
	most, least, sharp := f32(-1e30), f32(1e30), f32(-1e30)
	for z := f32(-SPAN); z <= SPAN; z += STEP do for x := f32(-SPAN); x <= SPAN; x += STEP {
		p := [2]f32{x, z}
		h := height(p, 16)
		if h > most do most, top = h, p
		around := [4]f32{height(p + {200, 0}, 16), height(p - {200, 0}, 16), height(p + {0, 200}, 16), height(p - {0, 200}, 16)}
		rough := abs(h - around[0]) + abs(h - around[1]) + abs(h - around[2]) + abs(h - around[3])
		if rough < least do least, flat = rough, p
		if s := min(h - around[0], h - around[1]) - 0.5 * (abs(h - around[2]) + abs(h - around[3])); s > sharp do sharp, crest = s, p // falls away in x, runs on in z
	}
	stand :: proc(p: [2]f32, up: f32) -> [3]f32 {return {p.x, height(p, FINEST) + up, p.y}}
	look :: proc(to: [2]f32, down: f32) -> [3]f32 {
		d := linalg.normalize(to)
		return linalg.normalize([3]f32{d.x, -math.tan(math.to_radians(down)), d.y})
	}
	low := top + linalg.normalize(flat - top) * 900 // at the foot of the summit
	out = {
		{"plain", stand(flat, 1.6), look(top - flat, 2)},
		{"ridge", stand(crest, 1.6), look({0.05, 1}, 6)},
		{"summit", stand(top, 1.6), look(flat - top, 12)},
		{"foot", stand(low, 1.6), look(top - low, -8)},
		{"flight", stand(low, 250), look(top - low, 15)},
		{"above", stand(top, 300), look({1, 0.2}, 60)},
	}
	return
}

// ---------------------------------------------------------------- resources

resources :: proc(a: ^App) {
	g := &a.g
	a.sampler = eng.sampler_create(g)
	image :: proc(g: ^eng.Gpu, w, h: u32, usage: vk.ImageUsageFlags) -> (i: eng.Image) {
		i = eng.image_create(g, w, h, .R32_SFLOAT, usage)
		eng.image_general(g, &i)
		return
	}
	a.heights = image(g, N, N * RINGS, {.SAMPLED, .TRANSFER_DST})
	a.tops = image(g, N, N / 2 * RINGS, {.SAMPLED, .TRANSFER_DST})
	a.lid = eng.buffer_create(g, RINGS * LID_N * LID_N * 4, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	a.tiles = eng.buffer_create(g, 1 << 20, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	a.starts = image(g, a.size.x, a.size.y, {.STORAGE, .COLOR_ATTACHMENT})
	a.blocks = image(g, (a.size.x + 7) / 8, (a.size.y + 7) / 8, {.STORAGE})
	a.found = image(g, a.size.x, a.size.y, {.STORAGE, .COLOR_ATTACHMENT, .TRANSFER_DST})
	a.exact = image(g, a.size.x, a.size.y, {.STORAGE})
	a.depth = eng.image_create(g, a.size.x, a.size.y, .D32_SFLOAT, {.DEPTH_STENCIL_ATTACHMENT})
	a.frame = eng.image_create(g, a.size.x, a.size.y, .R8G8B8A8_UNORM, {.STORAGE, .TRANSFER_SRC})
	a.counts = eng.buffer_create(g, 64, {.STORAGE_BUFFER, .TRANSFER_SRC, .TRANSFER_DST})
	a.sums = eng.buffer_create(g, int(a.size.x * a.size.y) * 16, {.STORAGE_BUFFER, .TRANSFER_DST})
	hs, ts := eng.Sampled{&a.heights, a.sampler}, eng.Sampled{&a.tops, a.sampler}
	tiles := eng.Texels{&a.tiles, .R32G32B32A32_UINT}
	S :: size_of(Push)
	a.march_a = eng.compute_create(
		g,
		"terrain_march_a",
		[]eng.Binding{hs, ts, &a.starts, &a.found},
		S,
	)
	a.march_b = eng.compute_create(
		g,
		"terrain_march_b",
		[]eng.Binding{hs, ts, &a.blocks, &a.found},
		S,
	)
	a.count_a = eng.compute_create(
		g,
		"terrain_count_a",
		[]eng.Binding{hs, ts, &a.starts, &a.found, &a.counts},
		S,
	)
	a.count_b = eng.compute_create(
		g,
		"terrain_count_b",
		[]eng.Binding{hs, ts, &a.blocks, &a.found, &a.counts},
		S,
	)
	a.beam = eng.compute_create(g, "terrain_beam", []eng.Binding{hs, ts, &a.blocks}, S)
	a.exact_pass = eng.compute_create(g, "terrain_exact", []eng.Binding{hs, ts, &a.exact}, S)
	a.check = eng.compute_create(
		g,
		"terrain_check",
		[]eng.Binding{hs, ts, &a.exact, &a.found, &a.counts},
		S,
	)
	a.shade = eng.compute_create(g, "terrain_shade", []eng.Binding{hs, ts, &a.found, &a.frame}, S)
	a.add = eng.compute_create(g, "terrain_add", []eng.Binding{hs, ts, &a.frame, &a.sums}, S)
	a.flicker = eng.compute_create(
		g,
		"terrain_flicker",
		[]eng.Binding{hs, ts, &a.frame, &a.sums, &a.found, &a.counts},
		S,
	)
	a.lid_pass = eng.raster_create(
		g,
		"terrain_lid",
		[]eng.Binding{hs, ts, eng.Texels{&a.lid, .R32_SFLOAT}, tiles},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
	a.grid_pass = eng.raster_create(
		g,
		"terrain_grid",
		[]eng.Binding{hs, ts, tiles},
		S,
		.R32_SFLOAT,
		.D32_SFLOAT,
	)
}

ground_load :: proc(a: ^App, centre: [2]f32) {
	t := time.tick_now()
	ground_make(&a.ground, centre)
	made := time.duration_milliseconds(time.tick_since(t))
	all := make([]f32, N * N * RINGS)
	defer delete(all)
	for r in 0 ..< RINGS do copy(all[r * N * N:], a.ground.h[r])
	image_upload(&a.g, &a.heights, all)
	tops := all[:N * N / 2 * RINGS]
	for r in 0 ..< RINGS do for k in 1 ..= uint(TOP_K) {
		n := N >> k
		for j in 0 ..< n do copy(tops[(r * N / 2 + j) * N + N - (N >> (k - 1)):], a.ground.tops[r][k][j * n:][:n])
	}
	image_upload(&a.g, &a.tops, tops)
	lid := all[:LID_N * LID_N * RINGS]
	for r in 0 ..< RINGS do copy(lid[r * LID_N * LID_N:], a.ground.lid[r])
	eng.buffer_upload(&a.g, &a.lid, slice.to_bytes(lid))
	a.boxed = {}
	fmt.printfln(
		"ground: made in %.0f ms (%d threads), highest %.0f m",
		made,
		THREADS,
		a.ground.most,
	)
}

// ---------------------------------------------------------------- a frame

push_of :: proc(a: ^App, v: View) -> (p: Push) {
	right := linalg.normalize(linalg.cross(v.forward, [3]f32{0, 1, 0}))
	up := linalg.cross(right, v.forward)
	focal := 1 / math.tan(math.to_radians(FOCAL_UP))
	p.size_time = {f32(a.size.x), f32(a.size.y), 2 / (focal * f32(a.size.y)), f32(a.rings)}
	p.eye = {v.eye.x, v.eye.y, v.eye.z, a.ground.most}
	p.forward = {v.forward.x, v.forward.y, v.forward.z, focal}
	p.right = {right.x, right.y, right.z, a.shift.x}
	p.up = {up.x, up.y, up.z, a.shift.y}
	return
}

// The tiles in view, nearest first: of 8 x 8 squares of `step` points, each ring's outside the ring before it
tiles_seen :: proc(a: ^App, v: View, p: Push, step, near: int, walls: bool) -> (under: bool) {
	Tile :: struct {
		at:   [4]u32,
		far_: f32,
	}
	list := make([dynamic]Tile, 0, 4096, context.temp_allocator)
	aspect := f32(a.size.x) / f32(a.size.y)
	focal := p.forward.w
	planes := [4][3]f32 { 	// the view's sides, facing in
		linalg.normalize(v.forward * aspect + p.right.xyz * focal),
		linalg.normalize(v.forward * aspect - p.right.xyz * focal),
		linalg.normalize(v.forward + p.up.xyz * focal),
		linalg.normalize(v.forward - p.up.xyz * focal),
	}
	tile := 8 if step == LID else TILE
	fresh := a.boxed != {step, near, tile}
	a.boxed = {step, near, tile}
	for r in 0 ..< (RINGS if fresh else a.rings) {
		if fresh do clear(&a.boxes[r])
		side := tile * (near if r == 0 else step) // points a tile
		n := N / side
		s := spacing(r)
		for j in 0 ..< n do for i in 0 ..< n {
			lo, hi := [3]f32{f32(i * side - N / 2) * s, 1e30, f32(j * side - N / 2) * s}, [3]f32{f32((i + 1) * side - N / 2) * s, -1e30, f32((j + 1) * side - N / 2) * s}
			SQ :: N / LID
			if !fresh do lo, hi = a.boxes[r][j * n + i][0], a.boxes[r][j * n + i][1]
			else do for b in j * side / LID ..< max((j + 1) * side / LID, j * side / LID + 1) do for c in i * side / LID ..< max((i + 1) * side / LID, i * side / LID + 1) {
				lo.y = min(lo.y, a.ground.lows[r][b * SQ + c])
				for q in 0 ..= 1 do for w in 0 ..= 1 do hi.y = max(hi.y, a.ground.lid[r][(b + q) * LID_N + c + w])
			}
			if fresh do append(&a.boxes[r], [2][3]f32{lo, hi})
			if r > 0 && i >= n / 4 && i < n * 3 / 4 && j >= n / 4 && j < n * 3 / 4 || r >= a.rings do continue
			far_ := linalg.length(linalg.max(linalg.max(lo - v.eye, v.eye - hi), 0))
			if r == 0 && far_ < 3 do if step == LID do for b in j * 8 ..< j * 8 + 8 do for c in i * 8 ..< i * 8 + 8 { 	// the eye under the lid?
				x, z := v.eye.x / (s * LID) + SQ / 2 - f32(c), v.eye.z / (s * LID) + SQ / 2 - f32(b)
				if step == LID && x >= -1 && x < 2 && z >= -1 && z < 2 { 	// (its own square and those about it)
					l := a.ground.lid[0][b * LID_N:]
					if v.eye.y - 0.06 < max(l[c], l[c + 1], l[LID_N + c], l[LID_N + c + 1]) do under = true
				}
			}
			mid, half := (lo + hi) / 2 - v.eye, (hi - lo) / 2
			seen := true
			for q in planes do if linalg.dot(q, mid) + linalg.dot(linalg.abs(q), half) < 0 do seen = false
			if !seen do continue
			append(&list, Tile{{u32(r), u32(i), u32(j), 0}, far_})
			if walls && r > 0 { 	// where the ring begins
				if i == n * 3 / 4 && j >= n / 4 && j < n * 3 / 4 do append(&list, Tile{{u32(r), u32(i), u32(j), 1}, far_})
				if i == n / 4 - 1 && j >= n / 4 && j < n * 3 / 4 do append(&list, Tile{{u32(r), u32(i), u32(j), 2}, far_})
				if j == n * 3 / 4 && i >= n / 4 && i < n * 3 / 4 do append(&list, Tile{{u32(r), u32(i), u32(j), 3}, far_})
				if j == n / 4 - 1 && i >= n / 4 && i < n * 3 / 4 do append(&list, Tile{{u32(r), u32(i), u32(j), 4}, far_})
			}
		}
	}
	slice.sort_by(list[:], proc(x, y: Tile) -> bool {return x.far_ < y.far_})
	a.n_tiles = len(list)
	flat := make([][4]u32, len(list), context.temp_allocator)
	for t, i in list do flat[i] = t.at
	if len(flat) > 0 do eng.buffer_write(&a.g, &a.tiles, 0, slice.to_bytes(flat))
	return
}

frame :: proc(
	a: ^App,
	v: View,
	w: Way,
	shade: bool,
	count := false,
	then: proc(a: ^App, p: ^Push) = nil,
	after: ^eng.Compute = nil,
) -> bool {
	g := &a.g
	if !eng.frame_begin(g, &a.frame) do return false
	p := push_of(a, v)
	if w.name != "B" {
		eng.writes_begin(g)
		t := time.tick_now()
		if tiles_seen(a, v, p, w.step if w.step > 0 else LID, w.near if w.step > 0 else LID, true) do p.more.y = 1
		if times.on do times.listing += time.duration_milliseconds(time.tick_since(t))
		eng.writes_end(g)
		eng.stamp(g, "(tiles)")
	}
	p.more.x, p.more.w = u32(w.step), u32(w.near)
	if count do eng.buffer_fill(g, &a.counts, 0, 64, 0)
	switch w.name {
	case "A":
		eng.raster_draw(g, &a.lid_pass, &a.starts, &a.depth, {}, 384, u32(a.n_tiles), &p)
		eng.compute_run(g, &a.count_a if count else &a.march_a, a.size.x, a.size.y, &p)
	case "B":
		eng.compute_run(g, &a.beam, (a.size.x + 7) / 8, (a.size.y + 7) / 8, &p)
		eng.compute_run(g, &a.count_b if count else &a.march_b, a.size.x, a.size.y, &p)
	case:
		eng.raster_draw(
			g,
			&a.grid_pass,
			&a.found,
			&a.depth,
			{0 = transmute(u32)f32(1e30)},
			TILE * TILE * 6,
			u32(a.n_tiles),
			&p,
		)
	}
	if then != nil do then(a, &p)
	if shade do eng.compute_run(g, &a.shade, a.size.x, a.size.y, &p)
	if after != nil do eng.compute_run(g, after, a.size.x, a.size.y, &p)
	eng.frame_end(g, &a.frame)
	return true
}

counted :: proc(a: ^App) -> (n: [16]u32) {
	eng.buffer_read(&a.g, &a.counts, slice.to_bytes(n[:]))
	return
}

// ---------------------------------------------------------------- the tests

timing :: proc(a: ^App, v: View) {
	for w in WAYS do if wanted(w) {
		for rings in ([]int{7, 5, 3} if eng.env("NME_T_RINGS") == "on" else []int{7}) {
			a.rings = rings
			steps := ""
			if w.step == 0 {
				frame(a, v, w, true, true)
				c := counted(a)
				steps = fmt.tprintf("steps a pixel %.1f, the most %d", f64(c[0]) / f64(max(c[1], 1)), c[2])
			} else do steps = fmt.tprintf("%d triangles", 0)
			for _ in 0 ..< 60 do if !frame(a, v, w, true) do return
			times.on, times.n, times.listing = true, 0, 0
			clear(&times.names)
			clear(&times.sum)
			for _ in 0 ..< 240 do if !frame(a, v, w, true) do return
			times.on = false
			b := strings.builder_make(context.temp_allocator)
			find := 0.0
			for name, i in times.names {
				ms := times.sum[i] / f64(times.n)
				if name != "terrain_shade" && name != "present blit" && name != "(tiles)" {
					find += ms
					fmt.sbprintf(&b, " %s %.3f", name[8:], ms)
				}
			}
			if w.step > 0 do steps = fmt.tprintf("%d triangles, their list %.2f ms of CPU", a.n_tiles * TILE * TILE * 2, times.listing / 240)
			fmt.printfln("%-7s %-2s %d rings: %.3f ms (%s ), %s", v.name, w.name, rings, find, strings.to_string(b), steps)
		}
	}
	a.rings = RINGS
}

exact :: proc(a: ^App, v: View) {
	STRIP :: 32
	for row := u32(0); row < a.size.y; row += STRIP {
		eng.frame_begin(&a.g, &a.frame)
		p := push_of(a, v)
		p.more.z = row
		eng.compute_run(&a.g, &a.exact_pass, a.size.x, STRIP, &p)
		eng.frame_end(&a.g, &a.frame)
	}
}

check :: proc(a: ^App, v: View) {
	for w in WAYS do if wanted(w) {
		@(static) first: string
		if first != v.name { 	// the exact picture, once a view, in strips (a long run of the card is stopped by the system)
			exact(a, v)
			first = v.name
		}
		frame(a, v, w, false, false, proc(a: ^App, p: ^Push) {
			eng.buffer_fill(&a.g, &a.counts, 0, 64, 0)
			eng.compute_run(&a.g, &a.check, a.size.x, a.size.y, p)
		})
		c := counted(a)
		n := f64(c[0]) / 100
		fmt.printfln("%-7s %-2s wrong %.4f%% (holes %d, ground in the sky %d) of %d; further off than 1 in 1000: %.3f%%", v.name, w.name, f64(c[2]) / n, c[3], c[4], c[0], f64(c[5]) / n)
	}
}

// The camera moved along its way, FRAMES at 60 a second; each against 16 pictures of the same moment, each a part of a pixel off (the same way)
calm :: proc(a: ^App, v: View) {
	FRAMES :: 24
	along := linalg.normalize([3]f32{v.forward.x, 0, v.forward.z})
	aside := [3]f32{-along.z, 0, along.x}
	Move :: struct {
		name: string,
		by:   [3]f32,
	}
	moves := []Move {
		{"run ahead, 6 m/s", along * 0.1},
		{"run aside, 6 m/s", aside * 0.1},
		{"flight, 50 m/s", along * 0.4},
	}
	for move in moves do for w in WAYS do if wanted(w) {
		sum: [5]f64
		worst := 0.0
		for f in 0 ..= FRAMES {
			u := v
			u.eye += move.by * (f32(f) - FRAMES / 2)
			if v.name != "flight" && v.name != "above" do u.eye.y = 1.6 + ring_height(&a.ground, u.eye) // on foot
			for k in 0 ..< 16 {
				a.shift = {(f32(k % 4) + 0.5) / 4 - 0.5, (f32(k / 4) + 0.5) / 4 - 0.5}
				if !frame(a, u, w, true, after = &a.add) do return
			}
			a.shift = {}
			frame(a, u, w, true, then = proc(a: ^App, p: ^Push) {eng.buffer_fill(&a.g, &a.counts, 0, 64, 0)}, after = &a.flicker)
			c := counted(a)
			free_all(context.temp_allocator)
			if f == 0 do continue
			for &x, i in sum do x += f64(c[i])
			worst = max(worst, f64(c[2]) / f64(max(c[0], 1)))
		}
		fmt.printfln("%-7s %-17s %-2s flicker over 50 levels %.3f%%, over 20 %.3f%% (worst frame %.3f%%), change %.3f, off the clean picture %.3f levels", v.name, move.name, w.name, 100 * sum[1] / sum[0], 100 * sum[2] / sum[0], 100 * worst, sum[3] / sum[0] / 16, sum[4] / sum[0] / 16)
	}
}

// Random views about the rings' middle, each way against the exact search: holes
holes :: proc(a: ^App, v: View) {
	VIEWS :: 50
	wrong, gaps, extra: [len(WAYS)]u64
	seed := u32(len(v.name)) * 7919 + u32(v.name[0])
	next :: proc(s: ^u32) -> f32 {
		s^ = s^ * 1664525 + 1013904223
		return f32(s^ >> 8) / f32(1 << 24)
	}
	for _ in 0 ..< VIEWS {
		u := v
		u.eye.x += 20 * next(&seed) - 10
		u.eye.z += 20 * next(&seed) - 10
		up := next(&seed)
		u.eye.y = ring_height(&a.ground, u.eye) + 1.6 + 400 * up * up * up
		turn, down := next(&seed) * math.TAU, next(&seed) * 1.6 - 0.3
		u.forward = {
			math.cos(turn) * math.cos(down),
			-math.sin(down),
			math.sin(turn) * math.cos(down),
		}
		exact(a, u)
		for w, i in WAYS do if wanted(w) {
			frame(a, u, w, false, then = proc(a: ^App, p: ^Push) {
					eng.buffer_fill(&a.g, &a.counts, 0, 64, 0)
					eng.compute_run(&a.g, &a.check, a.size.x, a.size.y, p)
				})
			c := counted(a)
			if c[3] + c[4] > 3 do fmt.printfln("  %s: %d holes, %d in the sky; eye %.2f %.2f %.2f (%.2f m up), forward %.3f %.3f %.3f", w.name, c[3], c[4], u.eye.x, u.eye.y, u.eye.z, u.eye.y - ring_height(&a.ground, u.eye), u.forward.x, u.forward.y, u.forward.z)
			wrong[i] += u64(c[2]); gaps[i] += u64(c[3]); extra[i] += u64(c[4])
		}
		free_all(context.temp_allocator)
	}
	for w, i in WAYS do if wanted(w) do fmt.printfln("%-7s %-2s %d random views: holes %d pixels, ground in the sky %d, wrong %.4f%%", v.name, w.name, VIEWS, gaps[i], extra[i], 100 * f64(wrong[i]) / f64(VIEWS * a.size.x * a.size.y))
}

// The nearest ring's height under a place
ring_height :: proc(g: ^Ground, p: [3]f32) -> f32 {
	x, z := p.x / FINEST + N / 2, p.z / FINEST + N / 2
	i, j := int(x), int(z)
	u, v := x - f32(i), z - f32(j)
	return math.lerp(
		math.lerp(at(g, 0, i, j), at(g, 0, i + 1, j), u),
		math.lerp(at(g, 0, i, j + 1), at(g, 0, i + 1, j + 1), u),
		v,
	)
}
