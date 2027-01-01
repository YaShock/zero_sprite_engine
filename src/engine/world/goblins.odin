// 2026-12-24: the goblins round the camp fires (src/engine/world/gen/goblin.odin), dancing. As what sways (sway.odin): their
// parts' own records alone are written, for those in view and near enough to be seen; the upscaler follows each
// part. Each part's shadow is one plain capsule, in the lights' maps' lists of moving things, while it is near.
package world

import "core:math/linalg"
import "gen"
import "scene"

GOBLINS_FAR :: 45 // m: they stand still beyond
GOBLINS_SHADE :: 25 // m: and cast no shadow beyond this
GOBLIN_EYES :: 0.25 // m: the eye this close to the head of one that sits on something is its own

@(private)
goblins_dance :: proc(w: ^World, eye, forward: [3]f32, t: f32) {
	shaded := false
	for g in w.s.goblins {
		g := g
		if seat, rides := &g.rides.?; rides do seat.steer = w.rotors.steered if rotors_mine(w, Id(g.on)) else 0
		v := g.at + {0, 0.6, 0} - eye
		on := index(w, Id(g.on)) if g.on >= 0 else -1 // (what it sits on: it goes with it, near or far)
		if on >= 0 do v = w.s.instances[on].at + {0, 1, 0} - eye
		d := linalg.length(v)
		seen := on >= 0 || d < GOBLINS_FAR && linalg.dot(v, forward) > 0.3 * d - 4
		pose: [gen.Goblin_Part]gen.Goblin_Place
		gone: [gen.Goblin_Part]bool // put away: casts nothing either (so far off it had stretched the shadows' moving list over kilometres)
		if seen do pose = gen.goblin_pose(g, t)
		own := false // one looks out of its own head: not seen, but its shadow is
		if on >= 0 {
			b := w.s.instances[on]
			for &q in pose do q = {b.at + b.turn * q.at, b.turn * q.turn}
			if g.away do for &q in pose do q.at.y -= 1e4
			else do own = linalg.length(pose[.Head].at - eye) < GOBLIN_EYES
			for &q in gone do q = g.away
		}
		for q, part in pose {
			i := index(w, Id(g.first + int(part)))
			if i < 0 do continue
			inst := &w.s.instances[i]
			inst.casts = seen && d < GOBLINS_SHADE && !gone[part]
			shaded ||= inst.casts
			if !seen do continue
			inst.shade = {0, 1e4, 0} if own && part == .Head else 0
			now := scene.instance_make(
				&w.s,
				inst.proto,
				q.at - inst.shade,
				q.turn,
				inst.first,
				inst.count,
			)
			inst.at, inst.turn, inst.lo, inst.hi = now.at, now.turn, now.lo, now.hi
			w.swayed = true
			append(&w.sways, i)
		}
	}
	w.shades = shaded || w.shaded // (and once more when the last has gone)
	w.shaded = shaded
}
