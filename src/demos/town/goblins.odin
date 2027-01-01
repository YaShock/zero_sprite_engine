// 2026-12-24: the goblins round the camp fires (src/engine/world/gen/goblin.odin), dancing. As what sways (sway.odin): their
// parts' own records alone are written, for those in view and near enough to be seen; the upscaler follows each
// part. Each part's shadow is one plain capsule, in the lights' maps' lists of moving things, while it is near.
package main

import nw "../../engine/world"
import "../../engine/world/gen"
import "core:math/linalg"

GOBLINS_FAR :: 45 // m: they stand still beyond
GOBLINS_SHADE :: 25 // m: and cast no shadow beyond this
GOBLIN_EYES :: 0.25 // m: the eye this close to the head of one that sits on something is its own

goblins_dance :: proc(w: ^nw.World, eye, forward: [3]f32, t: f32) {
	shaded := false
	for g in w.s.goblins {
		g := g
		if seat, rides := &g.rides.?; rides do seat.steer = own(w).rotors.steered if rotors_mine(w, nw.Id(g.on)) else 0
		v := g.at + {0, 0.6, 0} - eye
		on := nw.index(w, nw.Id(g.on)) if g.on >= 0 else -1 // (what it sits on: it goes with it, near or far)
		if on >= 0 do v = w.s.instances[on].at + {0, 1, 0} - eye
		d := linalg.length(v)
		seen := on >= 0 || d < GOBLINS_FAR && linalg.dot(v, forward) > 0.3 * d - 4
		pose: [gen.Goblin_Part]gen.Goblin_Place
		gone: [gen.Goblin_Part]bool // put away: casts nothing either (so far off it had stretched the shadows' moving list over kilometres)
		if seen do pose = gen.goblin_pose(g, t)
		inside := false // one looks out of its own head: not seen, but its shadow is
		if on >= 0 {
			b := w.s.instances[on]
			for &q in pose do q = {b.at + b.turn * q.at, b.turn * q.turn}
			if g.away do for &q in pose do q.at.y -= 1e4
			else do inside = linalg.length(pose[.Head].at - eye) < GOBLIN_EYES
			for &q in gone do q = g.away
		}
		for q, part in pose {
			i := nw.index(w, nw.Id(g.first + int(part)))
			if i < 0 do continue
			inst := &w.s.instances[i]
			inst.casts = seen && d < GOBLINS_SHADE && !gone[part]
			shaded ||= inst.casts
			if !seen do continue
			inst.shade = {0, 1e4, 0} if inside && part == .Head else 0
			nw.limb_place(w, i, q.at - inst.shade, q.turn)
		}
	}
	if shaded do nw.limbs_cast(w)
}
