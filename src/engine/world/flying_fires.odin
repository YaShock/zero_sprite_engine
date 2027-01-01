// Fires that fly (fireballs): the last FIREBALLS places of fire.odin's lists. A program throws and moves them and says
// each frame where they are (fire_fly); here they are drawn, by ZSE's shader (src/engine/world/effect/fireball.glsl,
// assets/effects/fireball.json; the user's choice over the campfire's flame laid along the flight), and light the scene.
// Their picture is shown at a set brightness (`bright`, in the display's white: ZSE's colours were made for the
// display); their light on the scene is real: 130 cd. That light casts no shadows: it reaches 3.6 m, less than the
// maze's walls are thick, for a second or so; a map of 64 x 64 rays a frame cost 0.5 ms, more than the ball itself.
package world

import "core:math"
import "core:math/linalg"
import "effect"

FIREBALLS :: 6 // at once (the scene's own fires come first in the 32)
FIREBALL_FILE :: "assets/effects/fireball.json"
FIREBALL_RISE :: f32(5) // degrees its tail rises above straight back

Flying_Fire :: struct {
	on:      bool,
	at, dir: [3]f32, // its middle, its flight (unit)
	flown:   f32, // m: its tail is no longer than that
	left:    f32, // 1 burning .. 0 gone out
	seed:    f32, // its own pattern
}

// How many can fly in this world (0: its scene has no fire, or no room among them)
fires_flying :: proc(w: ^World) -> int {return w.fires.flying}
// What a flying fire is made of (its file's)
fire_flying_look :: proc(w: ^World) -> effect.Fireball_Params {return w.fires.ball_look}

// Flying fire k (under fires_flying) as it is now, before draw; it stays so until the next time
fire_fly :: proc(w: ^World, k: int, b: Flying_Fire) {
	w.fires.ball[k] = b
	w.fires.seed[MAX_FIRES - FIREBALLS + k] = b.seed
}

// The light (radiance) the display shows as white where the light is a fire's (eye_apply), before the flames' gain
@(private = "file")
fire_white :: proc(w: ^World) -> f32 {
	e := &w.eye_push
	if e.eye.w != 1 do return 1 / max(e.adapt.y, 1e-6)
	scene := math.pow(10, e.adapt.x) / (e.eye.x if e.eye.x > 0 else 1)
	return(
		max(scene, fire_shown_la(w)) /
		(0.18 * RADIANCE_CD * fire_flame_gain(w) * fire_look_weight(w)) \
	)
}

// Each frame, before the lights are packed: t the clock
@(private)
flying_fires_pack :: proc(w: ^World, t: f32) {
	f := &w.fires
	p := f.ball_look
	for b, k in f.ball[:f.flying] {
		i := MAX_FIRES - FIREBALLS + k
		l := &w.lights[f.light[i]]
		l.power = 0
		if !b.on do continue
		x := b.left
		size, heat := effect.fireball_flicker(t, f.seed[i], p)
		radius := p.radius * math.sqrt(x) // (going out, all of it shrinks)
		axis := linalg.normalize([3]f32{0, math.tan(FIREBALL_RISE * math.RAD_PER_DEG), 0} - b.dir)
		f.foot[i] = b.at
		f.block.place[i] = {b.at.x, b.at.y, b.at.z, f.seed[i]}
		f.block.ball[k] = {
			tail = {axis.x, axis.y, axis.z, min(p.tail, b.flown / p.radius) * x}, // (no longer than it has flown)
			look = {t + f.seed[i], size, heat, p.bright * fire_white(w)},
			body = {radius, 2, 0, 0}, // (y: fires_seen)
			heat = {p.cooler, p.contrast, p.lift * p.lift * p.lift, 0},
		}
		l.at = b.at
		l.fire_cd = p.intensity_cd * x
		l.power = f.power[i][0] * x * heat // (its light as its flames)
	}
}
