// Fireballs (E8, 2026-12-24; ZSE's maze's): thrown from an eye along its view, they fly straight until they meet
// something solid or have burnt FIREBALL_LIFE seconds. The world draws them (its flying_fires.odin).
package main

import nw "../../engine/world"
import "core:math/linalg"

FIREBALL_SPEED :: f32(15) // m/s
FIREBALL_LIFE :: f32(6) // s
FIREBALL_OUT :: f32(0.15) // s: how fast it goes out, its tail running up into it

Fireball :: struct {
	using shown: nw.Flying_Fire,
	age:         f32, // s
	out:         f32, // s since it met something (0: flying)
}

// One world's
Fireballs :: struct {
	balls:  [nw.FIREBALLS]Fireball, // the oldest goes out when one more is thrown
	clock:  f32, // at the last frame
	thrown: int,
}

// Throws one from just in front of the eye, a little low. false: no room among the scene's fires, or none in it
fireball_throw :: proc(w: ^nw.World, eye, forward: [3]f32) -> bool {
	f, n := &own(w).fireballs, nw.fires_flying(w)
	if n == 0 do return false
	k := 0
	for b, i in f.balls[:n] {
		if !b.on {
			k = i
			break
		}
		if b.age > f.balls[k].age do k = i
	}
	dir := linalg.normalize(forward)
	right := linalg.cross(dir, [3]f32{0, 1, 0} if abs(dir.y) < 0.999 else [3]f32{1, 0, 0})
	f.thrown += 1
	f.balls[k] = {
		shown = {
			on   = true,
			dir  = dir,
			at   = eye + dir * 0.6 - linalg.normalize(linalg.cross(right, dir)) * 0.15,
			left = 1,
			seed = f32(f.thrown % 97) * 0.917 + 0.31, // (no two alike)
		},
	}
	return true
}

// Each frame, before draw: t the clock
fireballs_frame :: proc(w: ^nw.World, t: f32) {
	f := &own(w).fireballs
	dt := clamp(t - f.clock, 0, 0.1)
	f.clock = t
	radius := nw.fire_flying_look(w).radius
	for &b, k in f.balls[:nw.fires_flying(w)] {
		if !b.on do continue
		b.age += dt
		if b.out == 0 {
			left := FIREBALL_SPEED * dt
			for left > 1e-4 {
				d, _ := nw.distance(w, b.at)
				room := d - 0.6 * radius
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
		b.left = 1 - b.out / FIREBALL_OUT
		b.on = b.left > 0
		nw.fire_fly(w, k, b.shown)
	}
}
