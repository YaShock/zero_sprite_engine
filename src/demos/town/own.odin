// What town adds to a world it opens, and keeps for each: what turns on an object (rotors.odin), the goblins
// (goblins.odin), the fireballs (fireballs.odin). The world calls these hooks (its hooks.odin) where its own frame is made.
package main

import nw "../../engine/world"

Own :: struct {
	rotors:    Rotors,
	fireballs: Fireballs,
}

own :: proc(w: ^nw.World) -> ^Own {return (^Own)(w.hooks.data)}

// For a world about to be opened
own_hooks :: proc() -> nw.Hooks {
	return {
		data = new(Own),
		open = proc(w: ^nw.World) {
			own(w)^ = {} // (a reload: as at first)
			rotors_open(w)
		},
		close = rotors_close,
		move = proc(w: ^nw.World, eye, forward: [3]f32, t: f32) {
			steer_ease(w, t)
			goblins_dance(w, eye, forward, t)
			rotors_turn(w, t)
		},
		over = rotors_draw,
	}
}
