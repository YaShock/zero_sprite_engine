// Room by what is near (WORLD_IN_PIECES.md, stage 2). The lists of shapes to draw had room for every shape placed, twice: 0.37 MB a
// house wherever it stood. Now for as many as can stand near enough at once to be drawn from their shapes; all the others are
// drawn from their pictures (pictures.odin). Counted once for the lens; should more come, the nearest are drawn and there is more
// room the next frame.
package world

import "core:fmt"
import "core:math/linalg"
import "core:slice"
import eng "gpu"

ROOM_MORE :: 65536 // for what a program adds

// The most shapes any viewer can have near him: of all places that of an object whose own hand-over reaches those of the most others
@(private = "file")
most_near :: proc(w: ^World, lens: f32) -> int {
	Site :: struct {
		at: [3]f32,
		r:  f32,
		n:  int,
	}
	p := &w.pictures
	sites := make([dynamic]Site, context.temp_allocator)
	always := 0
	reach := make([]f32, len(w.s.protos), context.temp_allocator) // per kind: how far from its own place a viewer still sees its shapes
	if p.on do for &set, i in p.sets do for &k in p.kinds[set.first:][:set.cut.x * set.cut.y] {
		reach[i] = max(reach[i], (1 + PICTURE_FADE) * k.step * lens + linalg.length((k.lo + k.hi) / 2))
	}
	widest: f32
	for inst in w.s.instances {
		r := reach[inst.proto]
		if r == 0 || inst.count != len(w.s.protos[inst.proto].shapes) do always += inst.count
		else {
			append(&sites, Site{inst.at, r, inst.count})
			widest = max(widest, r)
		}
	}
	slice.sort_by(sites[:], proc(a, b: Site) -> bool {return a.at.x < b.at.x})
	most, first := 0, 0
	for a in sites {
		for sites[first].at.x < a.at.x - a.r - widest do first += 1
		n := 0
		for b in sites[first:] {
			if b.at.x > a.at.x + a.r + widest do break
			if linalg.length(b.at - a.at) < a.r + b.r do n += b.n
		}
		most = max(most, n)
	}
	return always + most
}

// Before anything of the frame is recorded that uses the lists
@(private)
placed_fit :: proc(w: ^World, lens: f32) {
	if lens <= w.placed_lens * 1.001 && w.pictures.on == w.placed_on && w.placed_want <= w.placed_room do return
	need := max(most_near(w, lens), w.placed_want) + ROOM_MORE
	w.placed_lens, w.placed_on, w.placed_want = lens, w.pictures.on, 0
	if need <= w.placed_room && need > w.placed_room / 2 do return
	eng.wait_idle(w.g)
	placed_close(w)
	placed_open(w, need)
	pictures_room(w)
	resolve_make_again(w)
	fmt.printfln("room: %d shapes to draw, %.1f MB", need, f32(need) * 60 / 1e6)
}

@(private)
placed_open :: proc(w: ^World, room: int) {
	w.placed_eye, w.placed_room, w.n_placed = 1e9, room, 0
	w.placed_list = eng.buffer_create(w.g, room * 8, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	w.outline_pass = eng.raster_create(
		w.g,
		"outline",
		[]eng.Binding {
			eng.Table{&w.bricks.top, &w.gs.instances},
			eng.Texels{&w.gs.shapes, .R32G32B32A32_UINT},
			eng.Texels{&w.gs.planes, .R32G32B32A32_SFLOAT},
			eng.Texels{&w.placed_list, .R32G32_UINT},
		},
		size_of(Push),
		.R32G32_UINT,
		.D32_SFLOAT,
	)
	unseen_open(w)
}

@(private)
placed_close :: proc(w: ^World) {
	eng.compute_destroy(w.g, &w.outline_pass)
	unseen_close(w)
	eng.buffer_destroy(w.g, &w.placed_list)
}
