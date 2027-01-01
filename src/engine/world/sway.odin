// 2026-12-24 (the user: "a slight sway", very cheap): what hangs by its top edge (an instance's `hangs`: the
// goblins' banners) moves a little in the air: turned about that edge, out from the rock and back, and a hair to
// either side. A thing moved this little is not one of E1's moving things (their lists and the lights' maps made
// again each frame): its own record alone is written, its shadow stays the one it casts at rest. Only in
// view and near enough to be seen. Its loose ends (`loose`) flutter: turned about their hinges on it as well, faster. (Its folds' light ripples too: scene_faces.)
package world

import "core:math"
import "core:math/linalg"
import "core:slice"
import eng "gpu"
import "scene"

SWAY_FAR :: 45 // m
SWAY_OUT :: [2]f32{1.6, 4.4} // degrees out from the rock, least and most (a 5.4 m banner's hem: 15 to 41 cm)
SWAY_SIDE :: f32(1.4) // degrees to either side: under the least out, so no column comes through it
FLUTTER :: [2]f32{4, 8} // degrees, a loose end against its banner: its mean, outwards, and how far either way at most (inwards 4: clear of the rock)

@(private)
sway :: proc(w: ^World, eye, forward: [3]f32, t: f32) {
	w.swayed, w.shape_map.viewer = false, eye
	for &inst, i in w.s.instances {
		if inst.hangs == 0 do continue
		v := inst.rest - {0, inst.hangs / 2, 0} - eye
		d := linalg.length(v)
		if d > SWAY_FAR || linalg.dot(v, forward) < 0.3 * d - 4 do continue
		seed := inst.rest.x + 2 * inst.rest.z
		wind := 0.5 + 0.35 * math.sin(0.9 * t + seed) + 0.15 * math.sin(2.3 * t + 2 * seed)
		a := -math.to_radians(math.lerp(SWAY_OUT[0], SWAY_OUT[1], wind))
		b := math.to_radians(
			SWAY_SIDE * (0.7 * math.sin(0.7 * t + 3 * seed) + 0.3 * math.sin(1.7 * t + seed)),
		)
		turn :=
			scene.yaw_turn(inst.yaw) *
			linalg.matrix3_rotate(a, [3]f32{1, 0, 0}) *
			linalg.matrix3_rotate(b, [3]f32{0, 0, 1})
		at := inst.rest
		if inst.loose {
			own := seed + 7 * inst.hinge.x // (its neighbour a little later)
			c :=
				FLUTTER[0] +
				FLUTTER[1] *
					(0.4 + 0.6 * wind) *
					(0.65 * math.sin(3.1 * t + own) + 0.35 * math.sin(5.3 * t + 2.3 * own))
			on := turn * linalg.matrix3_rotate(-math.to_radians(c), [3]f32{1, 0, 0})
			at += turn * inst.hinge - on * inst.hinge
			turn = on
			inst.bend = math.tan(math.to_radians(c))
		}
		now := scene.instance_make(&w.s, inst.proto, at, turn, inst.first, inst.count)
		inst.at, inst.turn, inst.lo, inst.hi = now.at, now.turn, now.lo, now.hi
		w.swayed = true
		append(&w.sways, i)
	}
}

// Their records alone (after flush, which writes all when something else moved, and after fires_update: the flames' lights' places)
@(private)
sway_write :: proc(w: ^World) {
	defer clear(&w.sways)
	if m := &w.shape_map; m.left && linalg.length(m.viewer - m.left_at) > scene.MOVE_AGAIN do w.shades = true // (nearer now?)
	if !w.swayed && !w.shades do return
	eng.writes_begin(w.g)
	slice.sort(w.sways[:])
	records_write(w, w.sways[:])
	if w.shades { 	// what dances, among the lights' moving things
		scene.shape_map_moves(w.g, &w.shape_map, &w.s)
		now: [scene.LAMP_MAPS][3]f32
		for l in w.lights do if l.lamp > 0 do now[l.lamp - 1] = l.at
		scene.lamp_maps_moves(w.g, &w.lamp_maps, &w.s, now[:] if w.shaded else nil) // (still dancing: made again the next frame)
	}
	eng.writes_end(w.g)
}
