// Forests and villages out to the horizon, by rule: a place every STEP metres (moved by chance), trees where a slow noise says so,
// houses in clearings. Kept in bundles of neighbours (180 m), each drawn when its box is in view. Test things: they stand where the
// ground was when they were made; a crater takes those in it away, a volcano buries them.
package main

import eng "../../engine/world/gpu"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:sync"
import "core:thread"
import "core:time"

DENSE :: #config(DENSE, 1) // 2: four times as many
STEP :: f32(15) / f32(DENSE)
ACROSS :: 12 // places a bundle's side
BUNDLE :: 146 // room in a bundle (6144 vertices, a ground tile's; 42 a thing)
SPAN :: 88 * DENSE // bundles from the middle to each side: 16 km
TALLEST :: f32(16)

Thing :: struct {
	at:   [2]f32,
	y:    f32,
	what: u32,
}

Group :: struct {
	box:      [2][3]f32,
	first, n: int,
}

Things :: struct {
	list:         []Thing,
	boxes:        [dynamic][2][3]f32,
	groups:       [dynamic]Group, // of neighbouring bundles, asked first
	n, houses:    int,
	buffer, seen: eng.Buffer,
}

things_make :: proc(g: ^eng.Gpu, t: ^Things, middle: [2]f32) {
	begun := time.tick_now()
	SIDE_ :: 2 * SPAN
	Work :: struct {
		all:          []Thing,
		count:        []int,
		middle:       [2]f32,
		next, houses: int,
	}
	w := Work{make([]Thing, SIDE_ * SIDE_ * BUNDLE), make([]int, SIDE_ * SIDE_), middle, 0, 0}
	defer delete(w.all)
	defer delete(w.count)
	run :: proc(w: ^Work) {
		for {
			b := sync.atomic_add(&w.next, 1)
			if b >= len(w.count) do return
			corner :=
				w.middle + [2]f32{f32(b % SIDE_ - SPAN), f32(b / SIDE_ - SPAN)} * STEP * ACROSS
			for k in 0 ..< ACROSS * ACROSS {
				p := corner + STEP * [2]f32{f32(k % ACROSS), f32(k / ACROSS)}
				r := hash2(i32(math.floor(p.x / STEP)), i32(math.floor(p.y / STEP)))
				p += STEP * (0.5 + 0.4 * r)
				if linalg.length(p - w.middle) < 170 do continue // (the village walked in)
				wood, _ := noise(p / 1100 + 3.1)
				edge, _ := noise(p / 90 + 8.9)
				is_tree := wood + 0.25 * edge > 0.1
				is_house :=
					!is_tree && wood + 0.25 * edge < -0.2 && k % 2 == 0 && (k / ACROSS) % 2 == 0
				if !is_tree && !is_house do continue
				h := height(p, 1)
				if h > 470 + 60 * edge do continue // the tree line
				if sea_world && h < 2 do continue
				slope :=
					linalg.length(
						[2]f32 {
							height(p + {4, 0}, 4) - height(p - {4, 0}, 4),
							height(p + {0, 4}, 4) - height(p - {0, 4}, 4),
						},
					) /
					8
				if slope > (0.75 if is_tree else 0.2) do continue
				tall := 10 + 4 * r.y if is_tree else 7 + 0.8 * r.y
				w.all[b * BUNDLE + w.count[b]] = {
					p,
					h - (0.3 if is_tree else 0),
					u32(tall * 8) | (u32(is_house) << 12) | (u32((r.x + 1) * 7.99) << 16),
				}
				w.count[b] += 1
				if is_house do sync.atomic_add(&w.houses, 1)
			}
		}
	}
	threads: [THREADS]^thread.Thread
	for &th in threads do th = thread.create_and_start_with_poly_data(&w, run)
	for th in threads {
		thread.join(th)
		thread.destroy(th)
	}
	clear(&t.boxes); clear(&t.groups)
	if t.list == nil {
		t.list = make([]Thing, len(w.all))
		t.buffer = eng.buffer_create(
			g,
			len(w.all) * size_of(Thing),
			{.STORAGE_BUFFER, .TRANSFER_DST},
		)
		t.seen = eng.buffer_create(g, 1 << 19, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	}
	t.n, t.houses = 0, w.houses
	// neighbours together until a bundle is full, along a curve that keeps near what is near; a group: 8 x 8 places
	kept := 0
	add_bundle :: proc(t: ^Things, n: int) {
		at := len(t.boxes) * BUNDLE
		for &th in t.list[at + n:][:BUNDLE - n] do th = {}
		lo, hi := [3]f32{1e30, 1e30, 1e30}, [3]f32{-1e30, -1e30, -1e30}
		for th in t.list[at:][:n] {
			lo = linalg.min(lo, [3]f32{th.at.x - 5, th.y - 3, th.at.y - 5})
			hi = linalg.max(hi, [3]f32{th.at.x + 5, th.y + TALLEST, th.at.y + 5})
		}
		append(&t.boxes, [2][3]f32{lo, hi})
		g := &t.groups[len(t.groups) - 1]
		if g.n == 0 do g.box = {lo, hi}
		g.box = {linalg.min(g.box[0], lo), linalg.max(g.box[1], hi)}
		g.n += 1
	}
	even :: proc(m: int) -> (x: int) {
		for k in 0 ..< uint(10) do x |= (m >> (2 * k) & 1) << k
		return
	}
	ALL :: 1 << 20
	for m in 0 ..= ALL {
		if m % 64 == 0 || m == ALL {
			if kept > 0 do add_bundle(t, kept)
			kept = 0
			if len(t.groups) > 0 && t.groups[len(t.groups) - 1].n == 0 do pop(&t.groups)
			if m == ALL do break
			append(&t.groups, Group{first = len(t.boxes)})
		}
		x, y := even(m), even(m >> 1)
		if x >= SIDE_ || y >= SIDE_ do continue
		b := y * SIDE_ + x
		c := w.count[b]
		if kept + c > BUNDLE {
			add_bundle(t, kept)
			kept = 0
		}
		copy(t.list[len(t.boxes) * BUNDLE + kept:], w.all[b * BUNDLE:][:c])
		kept += c
		t.n += c
	}
	eng.buffer_upload(g, &t.buffer, slice.to_bytes(t.list[:len(t.boxes) * BUNDLE]))
	fmt.printfln(
		"things: %d trees, %d houses in %d bundles, made in %.0f ms",
		t.n - t.houses,
		t.houses,
		len(t.boxes),
		time.duration_milliseconds(time.tick_since(begun)),
	)
}

// Those in a crater are gone (inside a frame, between writes_begin and writes_end)
things_hit :: proc(g: ^eng.Gpu, t: ^Things, at: [2]f32, r: f32) {
	for b, i in t.boxes {
		if at.x + r < b[0].x || at.x - r > b[1].x || at.y + r < b[0].z || at.y - r > b[1].z do continue
		some := false
		for &th in t.list[i * BUNDLE:][:BUNDLE] do if th.what != 0 && linalg.length(th.at - at) < r do th.what, some = 0, true
		if some do eng.buffer_write(g, &t.buffer, i * BUNDLE * size_of(Thing), slice.to_bytes(t.list[i * BUNDLE:][:BUNDLE]))
	}
}
