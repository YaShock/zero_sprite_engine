// Fireballs (E8, 2026-12-24; ZSE's maze's): thrown from an eye along its view, they fly straight until they meet
// something solid or have burnt FIREBALL_LIFE seconds. Each is a fire of fire.odin's in one of the last FIREBALLS
// places of its lists, drawn by ZSE's shader (src/engine/world/effect/fireball.glsl, assets/effects/fireball.json; the user's choice over the
// campfire's flame laid along the flight). Its picture is shown at a set brightness (`bright`, in the display's
// white: ZSE's colours were made for the display); its light on the scene is real: 130 cd. That light casts no shadows: it reaches 3.6 m, less than the maze's
// walls are thick, for a second or so; a map of 64 x 64 rays a frame cost 0.5 ms, more than the ball itself.
package world

import "core:math"
import "core:math/linalg"
import "effect"

FIREBALLS :: 6 // at once (the scene's own fires come first in the 32); the oldest goes out when one more is thrown
FIREBALL_FILE :: "assets/effects/fireball.json"
FIREBALL_SPEED :: f32(15) // m/s
FIREBALL_LIFE :: f32(6) // s
FIREBALL_OUT :: f32(0.15) // s: how fast it goes out, its tail running up into it
FIREBALL_RISE :: f32(5) // degrees its tail rises above straight back

Fireball :: struct {
	on:         bool,
	at, dir:    [3]f32, // the ball's middle, its flight (unit)
	flown, age: f32, // m, s
	out:        f32, // s since it met something (0: flying)
}

// Throws one from just in front of the eye, a little low. false: no room among the scene's fires, or none in it
fireball_throw :: proc(w: ^World, eye, forward: [3]f32) -> bool {
	f := &w.fires
	if f.flying == 0 do return false
	k := 0
	for b, i in f.ball[:f.flying] {
		if !b.on {
			k = i
			break
		}
		if b.age > f.ball[k].age do k = i
	}
	dir := linalg.normalize(forward)
	right := linalg.cross(dir, [3]f32{0, 1, 0} if abs(dir.y) < 0.999 else [3]f32{1, 0, 0})
	f.ball[k] = {
		on  = true,
		dir = dir,
		at  = eye + dir * 0.6 - linalg.normalize(linalg.cross(right, dir)) * 0.15,
	}
	f.thrown += 1
	f.seed[MAX_FIRES - FIREBALLS + k] = f32(f.thrown % 97) * 0.917 + 0.31 // (no two alike)
	return true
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
fireballs_update :: proc(w: ^World, t: f32) {
	f := &w.fires
	dt := clamp(t - f.ball_t, 0, 0.1)
	f.ball_t = t
	p := f.ball_look
	for &b, k in f.ball[:f.flying] {
		i := MAX_FIRES - FIREBALLS + k
		l := &w.lights[f.light[i]]
		l.power = 0
		if !b.on do continue
		b.age += dt
		if b.out == 0 {
			left := FIREBALL_SPEED * dt
			for left > 1e-4 {
				d, _ := distance(w, b.at)
				room := d - 0.6 * p.radius
				if room < 0.01 {
					b.out = 1e-6
					break
				}
				go := min(left, room)
				b.at += b.dir * go
				b.flown += go
				left -= go
			}
			if b.age > FIREBALL_LIFE do b.out = 1e-6
		} else do b.out += dt
		x := 1 - b.out / FIREBALL_OUT
		if x <= 0 {
			b.on = false
			continue
		}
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
