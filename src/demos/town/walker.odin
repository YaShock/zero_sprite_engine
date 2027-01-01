// E8 (2026-12-24): someone on foot in a world: held to the ground by gravity, stopped by walls (sliding
// along them), climbing steps. It meets the very shapes that are drawn (query.odin's distance and
// ray), so there is no collision map to make or to keep in step. No input or window here: a program
// says where it wants to go (walker_move) and draws from walker_eye.
//
// The body: an upright round one, WALK_RADIUS wide each way and WALK_TALL high (crouching, WALK_LOW). Sideways it is felt by
// three balls from WALK_STEP up: what is lower is a step, not a wall. The ground is the highest thing
// under its foot, by rays straight down. A fire's flames are a wall to it (their wood alone is low
// enough to step on).
package main

import nw "../../engine/world"
import "core:math"
import "core:math/linalg"

WALK_RADIUS :: f32(0.25) // m, half the body's width
WALK_TALL :: f32(1.2) // m: a goblin, the gyrocopter's pilot (the user, 2026-12-31; a man's 1.7 before)
WALK_EYE :: f32(1.05) // m above the feet: the pilot's standing (gen.goblin: 0.97 of its size, 1.08)
WALK_LOW :: f32(0.85) // m: crouching (no less: its balls start at WALK_STEP)
WALK_LOW_EYE :: f32(0.5)
WALK_CREEP :: f32(1.5) // m/s: crouching, running or not
WALK_STEP :: f32(0.35) // m: the highest step it climbs (and goes down without falling)
WALK_SPEED :: f32(3) // m/s (the user, 2026-12-24; 4 and 8 before)
WALK_RUN :: f32(6) // m/s
WALK_GRAVITY :: f32(9.81) // m/s²
WALK_SLIDE :: f32(3) // m/s: down a slope steeper than that
WALK_SLOPE :: f32(0.6) // a face leaning more than this (its normal's height; 53 degrees) is no ground
WALK_EASE :: f32(12) // 1/s: how fast it gets to its speed, and its eye follows a step

Walker :: struct {
	feet:       [3]f32,
	yaw, pitch: f32, // degrees; yaw 0 looks along -z
	going:      [2]f32, // m/s along x and z
	falling:    f32, // m/s down
	grounded:   bool,
	eye_late:   f32, // m: the eye still to rise (or sink) after a step
	crouch:     bool, // it should crouch (the program's to set)
	low:        bool, // it does; it stands up again only where it has the room
}

walker_eye :: proc(k: ^Walker) -> [3]f32 {return k.feet + {0, walk_eye(k.low) + k.eye_late, 0}}

walker_forward :: proc(k: ^Walker) -> [3]f32 {
	y, p := math.to_radians(k.yaw), math.to_radians(k.pitch)
	return {math.sin(y) * math.cos(p), math.sin(p), -math.cos(y) * math.cos(p)}
}

// Puts it at an eye looking along forward: from there it falls to the ground. In a wall: the
// nearest free place round it.
walker_place :: proc(w: ^nw.World, k: ^Walker, eye, forward: [3]f32) {
	k^ = {}
	k.yaw = math.to_degrees(math.atan2(forward.x, -forward.z))
	k.pitch = math.to_degrees(math.asin(clamp(forward.y, -1, 1)))
	want := eye - {0, WALK_EYE, 0}
	want.y = max(want.y, nw.ground_height(w, want.xz))
	k.feet = want
	for ring in 0 ..< 40 {
		for i in 0 ..< max(8 * min(ring, 4), 1) {
			a := math.TAU * f32(i) / f32(8 * max(min(ring, 4), 1))
			at := walk_inside_ground(
				w,
				want + [3]f32{math.cos(a), 0, math.sin(a)} * (0.15 * f32(ring)),
			)
			if walk_free(w, at, WALK_TALL) {
				k.feet = at
				return
			}
		}
	}
}

// One frame of dt seconds: ahead and right -1 .. 1 of the way it looks
walker_move :: proc(w: ^nw.World, k: ^Walker, ahead, right: f32, run: bool, dt: f32) {
	dt := min(dt, 0.1)
	if dt <= 0 do return
	y := math.to_radians(k.yaw)
	want := [2]f32{math.sin(y), -math.cos(y)} * ahead + [2]f32{math.cos(y), math.sin(y)} * right
	if l := linalg.length(want); l > 1 do want /= l
	if k.crouch != k.low && (k.crouch || walk_free(w, k.feet, WALK_TALL)) {
		k.eye_late += walk_eye(k.low) - walk_eye(k.crouch)
		k.low = k.crouch
	}
	want *= WALK_CREEP if k.low else WALK_RUN if run else WALK_SPEED
	ease := 1 - math.exp(-WALK_EASE * dt)
	k.going += (want - k.going) * ease
	if want == {} && linalg.length(k.going) < 0.02 do k.going = {}
	k.eye_late -= k.eye_late * ease

	// in steps no longer than a fifth of its width, so it passes through nothing
	way := linalg.length(k.going) * dt
	n := max(int(math.ceil(max(way, k.falling * dt) / (0.4 * WALK_RADIUS))), 1)
	h := dt / f32(n)
	from := k.feet
	for _ in 0 ..< n {
		to := walk_inside_ground(w, k.feet + {k.going.x * h, 0, k.going.y * h})
		if out, ok := walk_push(w, to, walk_tall(k)); ok do walk_to(w, k, out)
		walk_down(w, k, h)
	}
	// its speed is what the walls left of it
	if went := (k.feet.xz - from.xz) / dt; linalg.length(went) < linalg.length(k.going) do k.going = went
}

// ---------------------------------------------------------------- its body

@(private = "file")
walk_eye :: proc(low: bool) -> f32 {return WALK_LOW_EYE if low else WALK_EYE}
@(private = "file")
walk_tall :: proc(k: ^Walker) -> f32 {return WALK_LOW if k.low else WALK_TALL}
// The three balls' middles above the feet
@(private = "file")
walk_balls :: proc(tall: f32) -> [3]f32 {return {
		WALK_STEP + WALK_RADIUS,
		(WALK_STEP + tall) / 2,
		tall - WALK_RADIUS,
	}}

walk_free :: proc(w: ^nw.World, feet: [3]f32, tall: f32) -> bool {
	for y in walk_balls(tall) do if nw.distance1(w, feet + {0, y, 0}) < WALK_RADIUS - 0.005 do return false
	return walk_fire(w, feet) == {}
}

// How far out of a fire's flames it must go (sideways)
@(private = "file")
walk_fire :: proc(w: ^nw.World, feet: [3]f32) -> [2]f32 {
	f := &w.fires
	for i in 0 ..< f.n do if f.kind[i] == .Campfire && f.foot[i].y < feet.y + WALK_TALL && f.foot[i].y + f.camp[i].height > feet.y {
		off := feet.xz - f.foot[i].xz
		l, keep := linalg.length(off), f.camp[i].radius + WALK_RADIUS
		if l < keep - 0.005 do return (off / l if l > 1e-4 else [2]f32{1, 0}) * (keep - l)
	}
	return {}
}

// The feet pushed out of what the body meets there, sideways only; not ok where it doesn't fit
@(private = "file")
walk_push :: proc(w: ^nw.World, feet: [3]f32, tall: f32) -> (out: [3]f32, ok: bool) {
	out = feet
	for _ in 0 ..< 8 {
		clear := true
		if off := walk_fire(w, out); off != {} do out, clear = out + {off.x, 0, off.y}, false
		for y in walk_balls(tall) {
			c := out + {0, y, 0}
			d := nw.distance1(w, c)
			if d >= WALK_RADIUS - 0.001 do continue
			clear = false
			m := nw.distance_normal(w, c)
			side := [2]f32{m.x, m.z}
			l := linalg.length(side)
			if l < 0.3 do return feet, false // something over or under it, no wall
			side *= (WALK_RADIUS - d) / l
			out += {side.x, 0, side.y}
		}
		if clear do return out, true
	}
	return out, walk_free(w, out, tall)
}

// The highest ground under the foot, from WALK_STEP above it down
@(private = "file")
walk_ground :: proc(w: ^nw.World, feet: [3]f32) -> (y: f32, ok: bool) {
	y = -math.F32_MAX
	r := 0.6 * WALK_RADIUS
	for o in ([5][2]f32{{0, 0}, {r, 0}, {-r, 0}, {0, r}, {0, -r}}) {
		from := feet + {o.x, WALK_STEP + 0.01, o.y}
		hit := nw.ray(w, from, {0, -1, 0}, 100)
		if w.land.on && hit.id == nw.NO_ID && o != {} do continue // (a slope: where its middle stands)
		if hit.ok && hit.normal.y > WALK_SLOPE do y = max(y, from.y - hit.t)
	}
	return y, y > -1e6
}

// On to `feet`, up a step if there is one: only where the body fits on top of it
@(private = "file")
walk_to :: proc(w: ^nw.World, k: ^Walker, feet: [3]f32) {
	at := feet
	if w.land.on && nw.ground_height(w, at.xz) > k.feet.y do if n := nw.land_facing(w, at.xz); n.y < WALK_SLOPE { 	// ground too steep to climb: along it
		down := linalg.normalize(n.xz)
		move := at.xz - k.feet.xz
		move -= down * min(linalg.dot(move, down), 0)
		at.x, at.z = k.feet.x + move.x, k.feet.z + move.y
	}
	if k.grounded do if y, ok := walk_ground(w, at); ok && y > at.y {
		at.y = y
		if !walk_free(w, at, walk_tall(k)) do return
		k.eye_late += k.feet.y - y
	}
	k.feet = at
}

// Held to the ground, or falling to it
@(private = "file")
walk_down :: proc(w: ^nw.World, k: ^Walker, h: f32) {
	y, ok := walk_ground(w, k.feet)
	if !ok do y = nw.ground_height(w, k.feet.xz)
	if !ok && w.land.on && k.feet.y - y <= WALK_STEP { 	// too steep to stand on: down it
		down := linalg.normalize0(nw.land_facing(w, k.feet.xz).xz) * (WALK_SLIDE * h)
		k.feet += {down.x, 0, down.y}
		k.feet.y, k.falling, k.grounded = nw.ground_height(w, k.feet.xz), 0, true
		return
	}
	if k.grounded && k.feet.y - y <= WALK_STEP && k.falling == 0 {
		k.eye_late += k.feet.y - y
		k.feet.y = y
		return
	}
	k.grounded = false
	k.falling += WALK_GRAVITY * h
	k.feet.y -= k.falling * h
	if k.feet.y <= y {
		k.feet.y, k.falling, k.grounded = y, 0, true
	}
}

// Not off the edge of the file's ground
@(private = "file")
walk_inside_ground :: proc(w: ^nw.World, p: [3]f32) -> [3]f32 {
	half := w.s.file.ground.size / 2 - WALK_RADIUS
	return {clamp(p.x, -half.x, half.x), p.y, clamp(p.z, -half.y, half.y)}
}
