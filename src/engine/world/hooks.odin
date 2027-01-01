// What a program's own things do in a world, where the world's own code runs: a game's figures that move by
// themselves, and see-through things over the picture. Set `hooks` before open; they stay through a reload
// (which closes and opens the world). Any of them may be nil.
package world

import eng ".."
import "scene"

Hooks :: struct {
	data:  rawptr, // the program's, for its hooks to find
	open:  proc(w: ^World), // the world is open but for its last passes: its instances, lights and fires are there
	close: proc(w: ^World), // the GPU is done with it
	move:  proc(w: ^World, eye, forward: [3]f32, t: f32), // each frame, before what moved is written: limb_place, limbs_cast
	over:  proc(w: ^World, push: Push, view: [2]u32), // each frame, over the shaded picture, before the sparks and the eye: over_picture
}

// An instance that moves by itself all the time (a scene's `limb`, a part that turns on an object), put at its
// place this frame, from hooks.move: none of E1's moving things (move): its own record alone is written
limb_place :: proc(w: ^World, i: int, at: [3]f32, turn: matrix[3, 3]f32) {
	inst := &w.s.instances[i]
	now := scene.instance_make(&w.s, inst.proto, at, turn, inst.first, inst.count)
	inst.at, inst.turn, inst.lo, inst.hi = now.at, now.turn, now.lo, now.hi
	w.swayed = true
	append(&w.sways, i)
}

// From hooks.move: the lights' lists of moving things are made again this frame, from the instances whose `casts`
// is set; still_moving: and the next frame too, so that what has gone by then leaves no shadow behind
limbs_cast :: proc(w: ^World, still_moving := true) {
	w.shades = true
	w.shaded ||= still_moving
}

// A see-through thing drawn over the shaded picture, its marks for the upscaler written with it (the smoke, the rotors)
over_picture :: proc(w: ^World, pass: ^eng.GpuProgram, push: Push, view: [2]u32, corners, n: u32) {
	push := push
	push.sun = {}
	if w.land.on do push.sun = {w.s.file.atmosphere.haze if w.s.file.atmosphere.haze > 0 else 1, w.land.reach, 0, 0}
	eng.memory_barrier(
		eng.frame_commands(),
		{.COMPUTE_SHADER},
		{.SHADER_WRITE},
		{.COLOR_ATTACHMENT_OUTPUT, .FRAGMENT_SHADER},
		{.COLOR_ATTACHMENT_READ, .COLOR_ATTACHMENT_WRITE, .SHADER_READ, .SHADER_WRITE},
	)
	eng.raster_draw(pass, &w.hdr, nil, {}, corners, n, &push, size = view, onto = true)
	eng.memory_barrier(
		eng.frame_commands(),
		{.FRAGMENT_SHADER},
		{.SHADER_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_READ, .SHADER_WRITE},
	)
}
