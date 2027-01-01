package main

// E2: the scene file's destruction (courtyard.json, rungs 6a and 6b; ../courtyard/fracture/
// fracture.py has the definition): the wall made breakable; with `live` each hit lands at its
// time in the walk's loop and its cells fly off as debris (the file's debris note gives their start
// velocity and spin, the same numbers ZSE and Godot use), and the loop starting over mends the wall
// and clears the pieces. Without `live` (or NME_DESTRUCTION=static) all hits land at the start and
// nothing flies (rung 6a). NME_DEBRIS=off: the holes without pieces. NME_DESTRUCTION=off: none.

import nw "../../engine/world"
import eng "../../engine/world/gpu"
import sh "../../engine/world/shape"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:time"

Destruction :: struct {
	on:                  bool,
	live:                bool,
	debris:              bool,
	b:                   int, // the breakable
	loop:                int, // the walk's loop the hits so far belong to
	next:                int, // the next hit
	core:                int, // material
	hit_ms:              f64, // the last hit's CPU time (rebuilding the wall, cutting the pieces)
	frames:              int, // this loop's, and their CPU times summed: the solver's, the world's writes
	solver_ms, flush_ms: f64,
}

destruction_start :: proc(d: ^Destruction, w: ^nw.World) {
	f := w.s.file.destruction
	if f.wall == "" || eng.env("NME_DESTRUCTION") == "off" do return
	id := nw.find(w, f.wall)
	if id == nw.NO_ID {
		fmt.eprintfln("destruction: no box %q", f.wall)
		return
	}
	d.b = nw.breakable(w, id, f.cell, f.layers, f.jitter, f.seed, f.core)
	if d.b < 0 do return
	d.on = true
	d.live = f.live && eng.env("NME_DESTRUCTION") != "static"
	d.debris = d.live && eng.env("NME_DEBRIS") != "off"
	d.core = w.breakables[d.b].core
	if !d.live {
		removed := make([dynamic]int, context.temp_allocator)
		for h in f.hits do nw.hit(w, d.b, h.center, h.radius, &removed)
		sum := 0
		for c in removed do sum += c
		fmt.printfln(
			"destruction: %s, %v cells, %d removed, checksum %d",
			f.wall,
			w.breakables[d.b].f.cells,
			len(removed),
			sum,
		)
	}
}

// The hits due by time t (s; the walk's loop of walk.seconds), then the debris's step of dt
destruction_frame :: proc(d: ^Destruction, w: ^nw.World, t, dt: f32) {
	if !d.on || !d.live do return
	f := w.s.file.destruction
	seconds := max(w.s.file.walk.seconds, 1e-3)
	loop := int(math.floor(t / seconds))
	if loop != d.loop {
		// how the last loop ended: pieces at rest, and those left in the wall's slab (jammed in a hole)
		br := &w.breakables[d.b]
		frozen, jammed := 0, 0
		for p in w.debris.pieces {
			if p.frozen do frozen += 1
			if p.x[br.thin] > br.lo[br.thin] && p.x[br.thin] < br.hi[br.thin] do jammed += 1
		}
		if len(w.debris.pieces) > 0 do fmt.printfln("destruction: loop %d ended: %d pieces, %d at rest, %d still in the wall; CPU a frame: solver %.3f ms, world writes %.3f ms", d.loop, len(w.debris.pieces), frozen, jammed, d.solver_ms / f64(max(d.frames, 1)), d.flush_ms / f64(max(d.frames, 1)))
		d.frames, d.solver_ms, d.flush_ms = 0, 0, 0
		nw.mend(w, d.b)
		nw.debris_clear(w)
		d.loop, d.next = loop, 0
	}
	lt := t - f32(loop) * seconds
	for d.next < len(f.hits) && f.hits[d.next].time <= lt {
		start := time.tick_now()
		h := f.hits[d.next]
		removed := make([dynamic]int, context.temp_allocator)
		nw.hit(w, d.b, h.center, h.radius, &removed)
		if d.debris do for c in removed do throw(w, d, c, h.center, h.radius)
		d.hit_ms = time.duration_milliseconds(time.tick_since(start))
		fmt.printfln(
			"destruction: hit %d at %.2f s: %d cells, %.1f ms; %d objects",
			d.next,
			lt,
			len(removed),
			d.hit_ms,
			nw.count(w),
		)
		d.next += 1
	}
	nw.debris_step(w, min(dt, 1.0 / 30))
	d.frames += 1
	d.solver_ms += w.debris.solver_ms
	d.flush_ms += w.flush_ms // the frame before's (draw comes after)
}

// Cell c flies off: the file's debris note (r5 .. r10 after the hit's r4)
@(private = "file")
throw :: proc(w: ^nw.World, d: ^Destruction, c: int, center: [3]f32, radius: f32) {
	p, hash, seed, ok := nw.cell_piece(w, d.b, c)
	if !ok do return
	note := w.s.file.destruction.debris
	r: [7]u32
	r[0] = hash
	for i in 1 ..< 7 do r[i] = sh.pcg(r[i - 1])
	u: [7]f32
	for i in 0 ..< 7 do u[i] = f32(r[i] >> 8) / 16777216.0
	v :=
		note.direction * note.speed * (0.6 + 0.8 * u[1]) +
		(seed - center) / radius * note.spread * u[2]
	v.y += note.lift * u[3]
	axis := [3]f32{u[4], u[5], u[6]} - 0.5
	spin := linalg.normalize(axis) * note.spin * u[4]
	nw.debris_add(w, p, v, spin, w.breakables[d.b].material, d.core)
}
