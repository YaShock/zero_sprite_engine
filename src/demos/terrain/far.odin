// The far circle (LARGE_TERRAIN.md, stage 1c): everything from FAR_FROM on, ground and things alike, kept as pictures all round the
// eye. SHELLS circles, each from a distance to twice that, of SLICES flat pictures; each square its light and how deep it is, so the
// pictures follow the eye's move (live_shade.slang). A slice is taken again when the eye has moved by FAR_MOVED of its distance:
// near ones often, the horizon hardly ever; or when the land in it changed.
package main

import eng "../../engine"
import "../../engine/world/gpu"
import "../../engine/world/land"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import vk "vendor:vulkan"

SHELLS, SLICES :: 3, 32
FAR_FROM :: f32(2000) // m (live_light.slang's FROM)
FAR_OVER :: f32(0.04) // a circle begins and ends that far past its distances: room for the eye's move
FAR_MOVED :: f32(0.004)
FAR_MOST, FAR_MUST :: 3, 6 // slices a frame; when some would soon leave a gap
FAR_SHARP :: f32(0.2)
SLICE_W :: 288
SLICE_ANGLE :: f32(math.TAU / SLICES / 2 + 0.0209) // half its width: 1.2 degrees over
SLICE_H := [SHELLS]int{512, 320, 256}

Slice_Far :: struct {
	at:         [3]f32, // where the eye was
	dense, mid: f32, // squares for one across at one away; its middle's slope
	taken:      bool,
	dirty:      f32, // 0: not; else rises until taken
	reach:      f32, // how far the air let see then
}

Far :: struct {
	on:                   bool,
	tint:                 bool,
	slices:               [SHELLS][SLICES]Slice_Far,
	color, deep:          eng.Image, // the store: r11g11b10f; depth and share in 16 bits: 6 bytes a square, 60 MB
	depth, raw, found, z: eng.Image, // of the slice being taken
	rows:                 eng.Buffer,
	take, sharp:          eng.GpuProgram,
	grid, things:         eng.GpuProgram, // the picture's own programs, under other names (timings)
	edits:                int, // seen
	stats:                struct {
		frames, taken, worst: int,
		behind:               f32,
		rows:                 f64,
	},
}

Row_Far :: struct {
	at, how: [4]f32,
}

far_make :: proc(a: ^Live) {
	g, f := &a.g, &a.far
	h := 0
	for x in SLICE_H do h += x
	image :: proc(
		g: ^gpu.Gpu,
		w, h: int,
		format: vk.Format,
		usage: vk.ImageUsageFlags,
	) -> (
		i: eng.Image,
	) {
		i = eng.image_create(u32(w), u32(h), format, usage)
		eng.image_general(&i)
		return
	}
	f.color = image(g, SLICES * SLICE_W, h, .B10G11R11_UFLOAT_PACK32, {.STORAGE, .SAMPLED})
	f.deep = image(g, SLICES * SLICE_W, h, .R16_UINT, {.STORAGE, .SAMPLED})
	f.depth = image(g, SLICE_W, SLICE_H[0], .R32_SFLOAT, {.STORAGE})
	f.raw = image(g, SLICE_W, SLICE_H[0], .R16G16B16A16_SFLOAT, {.STORAGE})
	f.found = image(g, 2 * SLICE_W, 2 * SLICE_H[0], .R32_SFLOAT, {.STORAGE, .COLOR_ATTACHMENT})
	f.z = eng.image_create(
		2 * SLICE_W,
		u32(2 * SLICE_H[0]),
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT},
	)
	f.rows = eng.buffer_create(
		SHELLS * SLICES * size_of(Row_Far),
		{.STORAGE_BUFFER, .TRANSFER_DST},
	)
}

shell_cut :: proc(k: int) -> [2]f32 {
	from := FAR_FROM * f32(int(1) << uint(k))
	return {from * (1 - FAR_OVER), 1e30 if k == SHELLS - 1 else 2 * from * (1 + FAR_OVER)}
}

slice_axes :: proc(i: int) -> (z, x: [3]f32) {
	a := (f32(i) + 0.5) / SLICES * math.TAU
	z = {math.cos(a), 0, math.sin(a)}
	return z, {-z.z, 0, z.x}
}

far_forget :: proc(f: ^Far) {for &s in f.slices do for &x in s do x = {}}

// What lies within reach of a place has changed
far_touch :: proc(f: ^Far, eye, at: [2]f32, reach: f32) {
	d := at - eye
	far_ := linalg.length(d)
	for k in 0 ..< SHELLS {
		c := shell_cut(k)
		if far_ + reach < c[0] || far_ - reach > c[1] do continue
		for i in 0 ..< SLICES {
			if far_ > reach {
				z, _ := slice_axes(i)
				away := math.acos(clamp((d.x * z.x + d.y * z.z) / far_, -1, 1))
				if away > SLICE_ANGLE + math.asin(reach / far_) do continue
			}
			f.slices[k][i].dirty = max(f.slices[k][i].dirty, 0.01)
		}
	}
}

// What a draw is made of
Draw :: struct {
	p:                            Live_Push,
	tile, tiles, bundle, bundles: int, // the first in the frame's lists, how many
	corner:                       [2]int,
	rows:                         int,
	from:                         f32,
	last:                         bool,
}

// The slices to take now, their lists made (inside writes_begin .. writes_end)
far_choose :: proc(
	a: ^Live,
	v: View,
	tiles: ^[dynamic][4]i32,
	bundles: ^[dynamic]u32,
	out: ^[dynamic]Draw,
) {
	f, l := &a.far, &a.land
	eye := v.eye
	for f.edits < len(l.edits) {
		e := l.edits[f.edits]
		if l.job.state != .None && !l.growing do break // (not in place yet)
		far_touch(f, {eye.x, eye.z}, e.at, edit_reach(e))
		f.edits += 1
	}
	if l.growing do for e in l.edits do if e.kind == .Volcano && !e.on[l.now] do far_touch(f, {eye.x, eye.z}, e.at, e.r)
	if l.quake.amp > 0 do far_touch(f, {eye.x, eye.z}, l.quake.at, 2500)
	reach := reach_of(a, eye.y)
	Want :: struct {
		score: f32,
		k, i:  int,
	}
	want: [dynamic; SHELLS * SLICES]Want
	for k in 0 ..< SHELLS do for i in 0 ..< SLICES {
		s := &f.slices[k][i]
		from := FAR_FROM * f32(int(1) << uint(k))
		moved := linalg.length(eye - s.at) / (from * FAR_MOVED) if s.taken else 1000
		if shell_cut(k)[0] > reach do continue // (nothing of it can be seen)
		if s.taken && reach > s.reach && shell_cut(k)[1] > s.reach do s.dirty = max(s.dirty, 0.01)
		if s.dirty > 0 do s.dirty += 0.15
		score := max(moved, 1 + s.dirty if s.dirty > 0 else 0)
		if s.taken do f.stats.behind = max(f.stats.behind, moved)
		if score <= 1 do continue
		z, _ := slice_axes(i)
		if linalg.dot(z, v.forward) < 0.3 do score *= 0.3 // behind the back: later
		append(&want, Want{score, k, i})
	}
	slice.sort_by(want[:], proc(x, y: Want) -> bool {return x.score > y.score})
	taken := 0
	for w in want {
		s := &f.slices[w.k][w.i]
		must :=
			!s.taken ||
			linalg.length(eye - s.at) > 0.8 * FAR_OVER * FAR_FROM * f32(int(1) << uint(w.k))
		if taken >= (FAR_MUST if must else FAR_MOST) && s.taken do continue // (not taken yet: all at once, at the start)
		z, x := slice_axes(w.i)
		across := math.tan(SLICE_ANGLE)
		cut := shell_cut(w.k)
		cut[1] = min(cut[1], min(1.05 * reach, land.END))
		d: Draw
		d.tile, d.bundle = len(tiles), len(bundles)
		slope := [2]f32{1e30, -1e30}
		planes := [2][3]f32{linalg.normalize(z * across + x), linalg.normalize(z * across - x)}
		land.tiles_into(&a.land, eye, planes[:], cut, tiles, &slope)
		if a.with_things do bundles_into(a, eye, planes[:], cut, bundles, &slope)
		d.tiles, d.bundles = len(tiles) - d.tile, len(bundles) - d.bundle
		h := SLICE_H[w.k]
		slope = {slope[0] - 0.01, slope[1] + 0.01} if slope[1] >= slope[0] else {-0.01, 0.01}
		f.stats.rows += f64(min((slope[1] - slope[0]) * SLICE_W / (2 * across) / f32(h), 1))
		s^ = {
			at    = eye,
			taken = true,
			reach = land.END if cut[1] == land.END else cut[1],
			mid   = (slope[0] + slope[1]) / 2,
			dense = min(SLICE_W / (2 * across), f32(h) / (slope[1] - slope[0])),
		}
		size := [2]f32{2 * SLICE_W, f32(2 * h)}
		p := live_push(a, {"", eye, z})
		p.size_time = {size.x, size.y, cut[0], cut[1]}
		p.forward.w = 2 * (2 * s.dense) / size.y
		p.up.w = -s.mid * 2 * s.dense
		d.p = p
		d.corner = {w.i * SLICE_W, 0}
		for r in 0 ..< w.k do d.corner.y += SLICE_H[r]
		d.rows, d.from, d.last = h, FAR_FROM * f32(int(1) << uint(w.k)), w.k == SHELLS - 1
		append(out, d)
		taken += 1
	}
	f.stats.frames += 1
	f.stats.taken += taken
	f.stats.worst = max(f.stats.worst, taken)
	rows: [SHELLS][SLICES]Row_Far
	p := live_push(a, v)
	y := 0
	for k in 0 ..< SHELLS {
		for i in 0 ..< SLICES {
			s := f.slices[k][i]
			rows[k][i] = {
				{
					s.at.x - f32(p.origin.x) * ORIGIN,
					s.at.y,
					s.at.z - f32(p.origin.y) * ORIGIN,
					s.dense,
				},
				{f32(i * SLICE_W), f32(y), s.mid, f32(SLICE_H[k])},
			}
		}
		y += SLICE_H[k]
	}
	eng.buffer_write(&f.rows, 0, slice.bytes_from_ptr(&rows, size_of(rows)))
}

far_draw :: proc(a: ^Live, draws: []Draw) {
	g, f := &a.g, &a.far
	for d in draws {
		p := d.p
		p.more.x, p.more.y = i32(d.tile), i32(d.bundle)
		eng.raster_draw(
			&f.grid,
			&f.found,
			&f.z,
			{0 = transmute(u32)f32(1e30)},
			32 * 32 * 6,
			u32(d.tiles),
			&p,
			size = {2 * SLICE_W, u32(2 * d.rows)},
			more = {{&a.things_pass, u32(d.bundles), 0}, {&a.house_pass, HOUSES, 0}},
		)
		p.more.x, p.more.y = i32(d.corner.x), i32(d.corner.y)
		eng.compute_run(&f.take, SLICE_W, u32(d.rows), &p)
		p.samples = FAR_SHARP
		p.wave_at = {0.9 * d.from, 70000 if d.last else 2.2 * d.from} // (live_light.slang's circle_between)
		eng.compute_run(&f.sharp, SLICE_W, u32(d.rows), &p)
	}
}

bundles_into :: proc(
	a: ^Live,
	eye: [3]f32,
	planes: [][3]f32,
	cut: [2]f32,
	out: ^[dynamic]u32,
	slope: ^[2]f32 = nil,
) {
	for g in a.things.groups {
		_ = land.box_seen(eye, planes, cut, g.box, nil) or_continue
		for i in g.first ..< g.first + g.n do if _, seen := land.box_seen(eye, planes, cut, a.things.boxes[i], slope); seen do append(out, u32(i))
	}
}

// ---------------------------------------------------------------- the test

@(private = "file")
Pass_Sum :: struct {
	direct, far, light, all: f64,
}

// The milliseconds a frame of the passes measured, by what they do
@(private = "file")
far_sums :: proc(measured: ^eng.PassSums) -> (sums: Pass_Sum) {
	for p in measured.passes {
		ms := p.ms / f64(measured.frames)
		switch p.name {
		case "terrain_live_grid", "terrain_live_hide", "terrain_live_seen", "terrain_live_listed":
			sums.direct += ms
		case "terrain_far_draw", "terrain_live_far", "terrain_live_far_sharp":
			sums.far += ms
		case "terrain_live_shade":
			sums.light += ms
		case "picture":
			continue
		}
		sums.all += ms
	}
	return
}

far_test :: proc(a: ^Live, stand, look: [3]f32) {
	g, l := &a.g, &a.land
	along := linalg.normalize([3]f32{look.x, 0, look.z})
	side := [3]f32{-along.z, 0, along.x}
	draw :: proc(a: ^Live, v: View, on: bool) -> bool {
		a.far.on = on
		if !gpu.frame_begin(&a.g, &a.frame) do return false
		live_draw(a, v, true, true)
		gpu.frame_end(&a.g, &a.frame)
		free_all(context.temp_allocator)
		return true
	}
	fill :: proc(a: ^Live, v: View) {far_forget(&a.far); draw(a, v, true)}
	short := gpu.env("NME_T_SHORT") != ""
	// 1. pictures, both ways
	views := []View {
		{"far_1_walk", stand + side * 6, linalg.normalize(along + {0, 0.03, 0})},
		{"far_2_flight", stand + {0, 260, 0}, linalg.normalize(-along + {0, -0.12, 0})},
		{"far_3_valley", stand + {0, 90, 0}, linalg.normalize(side + {0, -0.03, 0})},
	}
	a.samples = 4
	for v in views {
		fill(a, v)
		// (taken from elsewhere, as after a step: 0.9 of what makes it take them again, at the nearest circle)
		w := v
		w.eye += side * FAR_FROM * FAR_MOVED * 0.9
		draw(a, w, true)
		eng.image_save(&a.frame, fmt.tprintf("debug/terrain/%s_circle.png", v.name))
		a.far.tint = true
		draw(a, w, true)
		eng.image_save(&a.frame, fmt.tprintf("debug/terrain/%s_tint.png", v.name))
		a.far.tint = false
		draw(a, w, false)
		eng.image_save(&a.frame, fmt.tprintf("debug/terrain/%s_all.png", v.name))
		a.crude = true
		draw(a, w, false)
		eng.image_save(&a.frame, fmt.tprintf("debug/terrain/%s_crude.png", v.name))
		a.crude = false
	}
	a.samples = 1
	if short do return
	if gpu.env("NME_T_PART") == "calm" {
		far_calm(a, stand, along, side)
		return
	}
	// 2. cost: 60 pictures' worth of a second's move each, the card at its full pace
	Move :: struct {
		name:            string,
		speed, up, turn: f32,
	}
	only := strings.clone(gpu.env("NME_T_ONLY"))
	measured: eng.PassSums
	defer delete(measured.passes)
	names := [3]string{"all, crude", "all, hidden left out", "circle"}
	for m in ([]Move{{"standing", 0, 1.6, 0}, {"walk, 3 m/s", 3, 1.6, 0}, {"run, 6 m/s", 6, 1.6, 0}, {"turning, 180 deg/s", 0, 1.6, 180}, {"flight, 50 m/s", 50, 200, 0}, {"flight, 100 m/s", 100, 200, 0}}) do for way in 0 ..= 2 {
		on := way == 2
		if only != "" && !strings.contains(only, m.name[:3]) do continue
		a.crude = way == 0
		defer a.crude = false
		eye := stand
		eye.y = land_height(l, {eye.x, eye.z}) + m.up
		if on do fill(a, {"", eye, look})
		a.far.on = on
		cpu := 0.0
		eng.pass_sums_clear(&measured)
		FRAMES :: 300
		for n in 0 ..< FRAMES {
			if n == 60 do a.far.stats, cpu = {}, 0
			if !gpu.frame_begin(g, &a.frame) do return
			if n >= 60 do eng.pass_sums_add(&measured)
			eye += -along * m.speed / 60
			turn := math.to_radians(m.turn) * f32(n) / 60
			d := along * math.cos(turn) + side * math.sin(turn)
			t := time.tick_now()
			land_frame(g, l, {eye.x, eye.z}, 1.0 / 60)
			eye.y = max(land_height(l, {eye.x, eye.z}) + m.up, eye.y if m.up > 100 else -1e30)
			live_draw(a, {"", eye, linalg.normalize(d + {0, -0.03, 0})}, true, true)
			cpu += time.duration_milliseconds(time.tick_since(t))
			gpu.frame_end(g, &a.frame)
			free_all(context.temp_allocator)
		}
		sums := far_sums(&measured)
		st := a.far.stats
		fmt.printfln("%-20s %-20s GPU %.2f ms (drawn %.2f, slices %.2f, light %.2f), CPU %.2f; slices a frame %.1f, the most %d, moved at most %.1f x the measure; rows filled %.0f%%", m.name, names[way], sums.all, sums.direct, sums.far, sums.light, cpu / 240, f64(st.taken) / f64(max(st.frames, 1)), st.worst, st.behind, 100 * st.rows / f64(max(st.taken, 1)))
	}
	land_settle(a, stand)
}

// How far the far pixels are off a clean picture of the same moment (16 samples), and how much that changes from frame to frame
far_calm :: proc(a: ^Live, stand, along, side: [3]f32) {
	g, l := &a.g, &a.land
	S :: size_of(Live_Push)
	n := int(a.size.x * a.size.y)
	clean := eng.buffer_create(n * 16, {.STORAGE_BUFFER})
	before := eng.buffer_create(n * 8, {.STORAGE_BUFFER, .TRANSFER_DST})
	h := eng.Sampled{&l.image, eng.sampler_create()}
	b := []eng.Binding{h, &a.frame, &a.found, &clean, &before, &a.counts}
	Tests :: struct {
		add, mask, check: eng.GpuProgram,
	}
	t := Tests {
		gpu.compute_create("terrain_far_add", b, S),
		gpu.compute_create("terrain_far_mask", b, S),
		gpu.compute_create("terrain_far_check", b, S),
	}
	high := [3]f32{0, 260, 0}
	for m in ([]struct {
			name:          string,
			eye, look, by: [3]f32,
		}{{"on a mountain, run ahead", stand + high, linalg.normalize(-along + {0, -0.12, 0}), -along * 0.1}, {"on a mountain, run aside", stand + high, linalg.normalize(-along + {0, -0.12, 0}), side * 0.1}, {"flight, 50 m/s", stand + high, linalg.normalize(-along + {0, -0.12, 0}), -along * 50.0 / 60}}) {
		FRAMES :: 40
		sum: [2][7]f64
		far_forget(&a.far)
		for f in 0 ..= FRAMES {
			v := View{"", m.eye + m.by * f32(f), m.look}
			a.far.on = false
			for k in 0 ..< 16 {
				a.shift = {(f32(k % 4) + 0.5) / 4 - 0.5, (f32(k / 4) + 0.5) / 4 - 0.5}
				if !gpu.frame_begin(g, &a.frame) do return
				p := live_draw(a, v, true, true)
				p.more.x = i32(k)
				eng.compute_run(&t.add, a.size.x, a.size.y, &p)
				gpu.frame_end(g, &a.frame)
			}
			a.shift = {}
			for way in 0 ..= 1 {
				a.far.on = way == 1
				if !gpu.frame_begin(g, &a.frame) do return
				if way == 0 do eng.buffer_fill(&a.counts, 0, 64, 0)
				p := live_draw(a, v, true, true)
				p.more.x, p.wave_t = i32(way), FAR_FROM * 1.02
				if way == 0 do eng.compute_run(&t.mask, a.size.x, a.size.y, &p)
				eng.compute_run(&t.check, a.size.x, a.size.y, &p)
				gpu.frame_end(g, &a.frame)
			}
			c: [16]u32
			eng.buffer_read(&a.counts, slice.to_bytes(c[:]))
			if f > 0 do for way in 0 ..= 1 do for i in 0 ..< 7 do sum[way][i] += f64(c[way * 8 + i])
			free_all(context.temp_allocator)
		}
		for way in 0 ..= 1 {
			s := sum[way]
			fmt.printfln(
				"%-26s %-10s flicker over 50 levels %.2f%%, over 20 %.2f%%, change %.2f levels; off the clean picture %.2f levels, over 20 %.2f%%, over 50 %.3f%%",
				m.name,
				"circle" if way == 1 else "all drawn",
				100 * s[3] / s[0],
				100 * s[4] / s[0],
				s[5] / s[0] / 16,
				s[6] / s[0] / 16,
				100 * s[2] / s[0],
				100 * s[1] / s[0],
			)
		}
	}
	// the land's end: the same eye before and after the last ring has moved on by its 8 km (the mountain that popped up)
	a.far.on = false
	at: [3]f32 = {-4250, 700, stand.z} // the last ring's step lies at 4352 m
	walk_to :: proc(a: ^Live, from, to: f32, z: f32) {for k in 1 ..= 20 do land_settle(a, {from + (to - from) * f32(k) / 20, 0, z})}
	walk_to(a, stand.x, at.x, at.z)
	c0 := l.centre[land.RINGS - 1]
	for way in 0 ..= 1 {
		if way == 1 {
			walk_to(a, at.x, -4500, at.z)
			walk_to(a, -4500, at.x, at.z)
		}
		if !gpu.frame_begin(g, &a.frame) do return
		live_draw(a, {"", at, linalg.normalize([3]f32{-1, -0.05, 0})}, false, true)
		gpu.frame_end(g, &a.frame)
		eng.image_save(&a.frame, fmt.tprintf("debug/terrain/end_%d.png", way))
	}
	fmt.println("the last ring moved on:", c0, "->", l.centre[land.RINGS - 1])
}

// How far to draw: the same views with the land's end nearer and nearer: what it costs, what of it can be seen
reach_test :: proc(a: ^Live, shore, look: [3]f32) {
	g, l := &a.g, &a.land
	os.make_directory_all("debug/terrain")
	hill := [2]f32{SHORE_HILL.x, SHORE_HILL.y}
	measured: eng.PassSums
	defer delete(measured.passes)
	for v in ([]View{{"shore_2m", shore, look}, {"shore_50m", shore + {0, 48, 0}, look}, {"shore_300m", shore + {0, 298, 0}, linalg.normalize(look + {0, -0.03, 0})}, {"peak", {hill.x, land_height(l, hill) + 1.6, hill.y}, linalg.normalize(look + {0, -0.05, 0})}}) {
		// (0: as the air lets; the first is thrown away: the card waking up)
		for km, turn in ([]f32{0, 0, 45, 30, 20, 0}) {
			trees := turn == 5 // the ground whole, trees and houses to 10 km
			a.reach_most, a.things_most = km * 1000, 10000 if trees else 0
			a.samples = 4
			if !gpu.frame_begin(g, &a.frame) do return
			live_draw(a, v, true, true)
			gpu.frame_end(g, &a.frame)
			eng.image_save(
				&a.frame,
				fmt.tprintf(
					"debug/terrain/reach_%s_%s.png",
					v.name,
					"trees" if trees else fmt.tprint(int(km)),
				),
			)
			a.samples = 1
			cpu := 0.0
			eng.pass_sums_clear(&measured)
			for n in 0 ..< 240 {
				if n == 60 do cpu = 0
				if !gpu.frame_begin(g, &a.frame) do return
				if n >= 60 do eng.pass_sums_add(&measured)
				t := time.tick_now()
				live_draw(a, v, true, true)
				cpu += time.duration_milliseconds(time.tick_since(t))
				gpu.frame_end(g, &a.frame)
				free_all(context.temp_allocator)
			}
			sums := far_sums(&measured)
			if turn > 0 do fmt.printfln("%-11s end %4.1f km%s: ground and things %.3f ms, light %.3f, CPU %.2f, %d tiles", v.name, reach_of(a, v.eye.y) / 1000, ", trees to 10" if trees else "", sums.direct, sums.light, cpu / 180, a.n_tiles)
		}
	}
	a.reach_most, a.things_most = 0, 0
}
