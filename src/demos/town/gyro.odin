// 2026-12-30 (the user): flying the goblins' gyrocopter (assets/houses/gyrocopter): an object with a pilot, a seat and rotors, `vacant` in
// the scene's file. As walker.odin: no input or window here, a program says what is wanted (gyro_move) and draws from gyro_eye.
//
//   on the ground   boarded (gyro_board): its pilot is there; gyro_lift: the rotors run up, and at full speed it rises, slowly, to GYRO_LIFT
//   in the air      it turns by the keys, leaning into the turn as far as speed and turn ask for; it keeps its speed and its height
//   gyro_land       from GYRO_LOW down: brakes, sinks, and stops its rotors on ground no steeper than GYRO_SLOPE (else it flies on)
//
// It meets the shapes that are drawn, as the walker: balls round its body and along its blades' tips are pushed out of them.
package main

import nw "../../engine/world"
import "../../engine/world/gen"
import "../../engine/world/scene"
import "core:math"
import "core:math/linalg"

GYRO_SPEED :: f32(100.0 / 3.6) // m/s (the user, 2026-12-31; no faster with Shift any more)
GYRO_LIFT :: f32(10) // m: how high it rises by itself (the user)
GYRO_LOW :: f32(10.4) // m: from this height down it lands (where it rose to, and what it may drift)
GYRO_LEAST :: f32(1) // m: lower only to land
GYRO_MOST :: f32(150) // m over the ground
GYRO_RISE :: f32(2.6) // m/s: taking off, landing (this, GYRO_GAIN and GYRO_BRAKE twice what they were: the user, 2026-12-31)
GYRO_CLIMB :: f32(5) // m/s, by the keys (this and the next twice what they were: the user)
GYRO_STEEP :: f32(0.4) // and at speed this share of it (2026-12-31: at 100 km/h 2.5 m/s could not be seen)
GYRO_GAIN :: f32(2.8) // m/s²: faster; GYRO_BRAKE: slower
GYRO_BRAKE :: f32(5)
GYRO_TURN :: f32(50) // degrees/s, at most
GYRO_LEAN :: f32(28) // degrees: turns are no tighter than this lean holds
GYRO_LEANS :: f32(0.45) // how much of it one sees (the user, 2026-12-31: "tilt less"; its turns as tight as before)
GYRO_SLOPE :: f32(27) // degrees: it lands on ground no steeper (2026-12-31, the user: "more tolerance"; 14 before)
GYRO_EVEN :: f32(14) // degrees: no more between that slope and the ground under a wheel (else it is a step, a wall's top)
GYRO_NEAR :: f32(1.9) // m from it: one can board it
@(private = "file")
MIDDLE :: [3]f32{0.3, 1.2, 0} // it leans about this
@(private = "file")
WHEELS :: [3][3]f32{{-1.34, 0, 0}, {0.44, 0, 0.69}, {0.44, 0, -0.69}}
@(private = "file")
Ball :: struct {
	at: [3]f32,
	r:  f32,
}
@(private = "file")
BODY := [?]Ball {
	{{-1.3, 0.45, 0}, 0.3},
	{{0, 0.95, 0}, 0.55},
	{{0.75, 1, 0}, 0.45},
	{{1.75, 0.7, 0.72}, 0.3},
	{{1.75, 0.7, -0.72}, 0.3},
}
@(private = "file")
TIPS :: 12
@(private = "file")
TIP :: Ball{{0.55, 2.13, 0}, 0.2} // round the rotor's middle
@(private = "file")
TIP_OUT :: f32(2.55)

Gyro_State :: enum {
	Standing,
	Starting,
	Ready,
	Rising,
	Flying,
	Landing,
	Stopping,
}

Gyro :: struct {
	on:      bool, // someone is aboard
	pilot:   int, // the scene's goblin
	body:    nw.Id,
	seat:    gen.House_Seat,
	state:   Gyro_State,
	at:      [3]f32,
	turn:    matrix[3, 3]f32,
	lies:    matrix[3, 3]f32, // of it: how it lies to the slope under it
	yaw:     f32, // degrees, as the walker's
	turning: f32, // degrees/s, to the right
	lean:    f32, // radians, to the right
	speed:   f32, // m/s
	climb:   f32,
	high:    f32, // m over what is under it
	lifts:   bool, // it takes off once its rotors are up to speed
	refused: bool, // this frame: no place to land here
}

Gyro_Wants :: struct {
	turn:   f32, // -1 .. 1: to the left, to the right
	faster: f32, // -1 .. 1
	higher: f32,
}

// The vacant one within reach of someone standing there (-1: none), by its pilot
gyro_near :: proc(w: ^nw.World, feet: [3]f32) -> int {
	for g, i in w.s.goblins {
		if !g.away || g.on < 0 do continue
		k := nw.index(w, nw.Id(g.on))
		if k < 0 do continue
		inst := &w.s.instances[k]
		p := linalg.transpose(inst.turn) * (feet - inst.at)
		p.x -= clamp(p.x, -1.3, 1.5)
		if abs(p.y) < 1 && linalg.length(p.xz) < GYRO_NEAR do return i
	}
	return -1
}

gyro_board :: proc(w: ^nw.World, y: ^Gyro, pilot: int) {
	g := &w.s.goblins[pilot]
	inst := &w.s.instances[nw.index(w, nw.Id(g.on))]
	g.away = false
	y^ = {
		on    = true,
		pilot = pilot,
		body  = nw.Id(g.on),
		seat  = w.s.protos[inst.proto].seat,
		at    = inst.at,
		turn  = inst.turn,
		lies  = 1,
	}
	nose := inst.turn * [3]f32{-1, 0, 0}
	y.yaw = math.to_degrees(math.atan2(nose.x, -nose.z))
	rotors_only(w, y.body)
	nw.solid(w, y.body, false) // (else it would meet itself)
}

on_ground :: proc(y: ^Gyro) -> bool {return(
		y.state in
		bit_set[Gyro_State]{.Standing, .Starting, .Ready, .Stopping} \
	)}

// Off it, on the ground: beside it, on its left, looking its way
gyro_leave :: proc(w: ^nw.World, y: ^Gyro, k: ^Walker) -> bool {
	if !y.on || !on_ground(y) do return false
	y.on = false
	w.s.goblins[y.pilot].away = true
	rotors_run(w, 0)
	steer(w, 0)
	nw.solid(w, y.body, true)
	walker_place(
		w,
		k,
		y.at + y.turn * [3]f32{-0.1, 0, 1.25} + {0, WALK_EYE, 0},
		y.turn * [3]f32{-1, 0, 0},
	)
	return true
}

gyro_lift :: proc(w: ^nw.World, y: ^Gyro) {
	switch y.state {
	case .Standing, .Stopping:
		y.state, y.lifts = .Starting, true
	case .Ready:
		y.state = .Rising
	case .Landing:
		y.state = .Rising
	case .Starting, .Rising, .Flying:
	}
}

// Rotors up to speed, no more
gyro_start :: proc(y: ^Gyro) {if y.state == .Standing do y.state = .Starting}

// false: too high for it
gyro_land :: proc(y: ^Gyro) -> bool {
	if y.high > GYRO_LOW do return false
	y.state = .Landing
	return true
}

// Its turn but for the way it faces: what tips it, and whoever sits on it
gyro_tips :: proc(y: ^Gyro) -> matrix[3, 3]f32 {return(
		y.turn *
		linalg.transpose(scene.yaw_turn(-y.yaw - 90)) \
	)}
gyro_eye :: proc(w: ^nw.World, y: ^Gyro) -> [3]f32 {return(
		nw.position(w, y.body) +
		y.turn * y.seat.eye \
	)}

gyro_move :: proc(w: ^nw.World, y: ^Gyro, wants: Gyro_Wants, dt: f32) {
	dt := min(dt, 0.1)
	y.refused = false
	if !y.on || dt <= 0 do return
	share := rotors_share(w)
	#partial switch y.state {
	case .Starting:
		rotors_run(w, 1)
		if share >= 1 do y.state = .Rising if y.lifts else .Ready
	case .Stopping:
		if rotors_stand(w) do y.state = .Standing
	}
	if on_ground(y) {
		y.speed, y.climb, y.turning, y.high = 0, 0, 0, 0
		if y.state != .Starting do y.lifts = false
		steer(w, 0)
		return
	}
	asked, wants := wants, wants
	flies := y.state == .Flying
	if !flies do wants = {}

	// round, no tighter than its lean holds
	pace := max(y.speed, 2)
	most := min(GYRO_TURN, math.to_degrees(9.81 * math.tan(math.to_radians(GYRO_LEAN)) / pace))
	want := clamp(wants.turn, -1, 1) * most
	steer(w, wants.turn)
	y.turning += (want - y.turning) * (1 - math.exp(-dt / 0.45))
	y.yaw += y.turning * dt
	lean := GYRO_LEANS * math.atan(pace * math.to_radians(y.turning) / 9.81) * clamp(y.high, 0, 1)
	y.lean += (lean - y.lean) * (1 - math.exp(-dt / 0.25))

	// faster and slower: it keeps what it has
	if !flies || wants.faster < 0 do y.speed = max(y.speed - GYRO_BRAKE * (min(-wants.faster, 1) if flies else 1) * dt, 0)
	else if wants.faster > 0 do y.speed = min(y.speed + GYRO_GAIN * min(wants.faster, 1) * dt, GYRO_SPEED)

	// higher and lower
	floor, facing, level := gyro_floor(w, y)
	y.high = y.at.y - floor
	a := math.to_radians(y.yaw)
	ahead := [3]f32{math.sin(a), 0, -math.cos(a)}
	up: f32
	rate := max(GYRO_CLIMB, GYRO_STEEP * y.speed)
	if y.state == .Rising && asked.higher < 0 && y.high > GYRO_LEAST do y.state = .Flying // (high enough, says who flies it)
	#partial switch y.state {
	case .Rising:
		up = clamp(1.4 * (GYRO_LIFT - y.high), 0, GYRO_RISE)
		if y.high > GYRO_LIFT - 0.2 do y.state = .Flying
	case .Flying:
		low := y.high
		falls: f32 // m/s: how fast the land drops away under its way
		if w.land.on {
			next := nw.ground_height(w, (y.at + ahead * (1.5 * y.speed + 1)).xz)
			low = min(low, y.at.y - next) // (a slope before it)
			falls = clamp((nw.ground_height(w, y.at.xz) - next) / 1.5, 0, 0.6 * y.speed)
		}
		up = clamp(asked.higher, -1, 1) * rate
		if up < 0 do up -= falls // (down is nearer to the ground: over a hillside its height had grown with C held)
		up = max(
			up,
			clamp(1.5 * (GYRO_LEAST - low), -rate - falls, max(2 * GYRO_CLIMB, 0.5 * y.speed)),
		)
		up = min(up, clamp(0.5 * (GYRO_MOST - y.high), -GYRO_CLIMB, rate))
	case .Landing:
		if y.speed < 0.1 {
			if !level {
				y.state, y.refused = .Flying, true
				break
			}
			up = -clamp(1.4 * y.high, 0.35, GYRO_RISE)
		} else do up = clamp(1.5 * (GYRO_LEAST - y.high), 0, max(2 * GYRO_CLIMB, 0.5 * y.speed)) // (braking uphill: not into the hill)
	}
	y.climb += clamp(
		(up - y.climb) * (1 - math.exp(-dt / (0.5 if y.state == .Flying else 0.25))),
		-12 * dt,
		12 * dt,
	)

	// on, in steps too short to pass through anything, and out of what it meets
	way := ahead * y.speed + {0, y.climb, 0}
	n := max(int(math.ceil(linalg.length(way) * dt / 0.15)), 1)
	from, met := y.at, false
	for _ in 0 ..< n {
		y.at += way * (dt / f32(n))
		met |= gyro_push(w, y)
	}
	half := w.s.file.ground.size / 2 - 3
	y.at.xz = {clamp(y.at.x, -half.x, half.x), clamp(y.at.z, -half.y, half.y)}
	if went := (y.at - from) / dt; met { 	// what they left of its speed
		y.speed = clamp(linalg.dot(went, ahead), 0, y.speed)
		if abs(went.y) < abs(y.climb) do y.climb = went.y
	}

	if y.state == .Landing && level && y.speed < 0.1 && y.at.y <= floor + 0.01 { 	// (2026-12-31: whatever its speed and the slope before)
		y.at.y, y.climb, y.lean, y.high = floor, 0, 0, 0
		y.state = .Stopping
		rotors_run(w, 0)
	}
	y.at.y = max(y.at.y, floor)

	turn := scene.yaw_turn(-y.yaw - 90) * linalg.matrix3_rotate(y.lean, [3]f32{-1, 0, 0})
	y.lies = 1
	if level && facing.y < 0.9999 && y.high < 1 { 	// near sloping ground: as it lies
		n := linalg.normalize(linalg.lerp(facing, [3]f32{0, 1, 0}, smooth(0, 1, y.high)))
		if axis := linalg.cross([3]f32{0, 1, 0}, n); linalg.length(axis) > 1e-5 do y.lies = linalg.matrix3_rotate(math.acos(clamp(n.y, -1, 1)), linalg.normalize(axis))
		turn = y.lies * turn
	}
	y.turn = turn
	held := MIDDLE - {0, MIDDLE.y * (1 - clamp(y.high, 0, 1)), 0} // (on the ground: about its wheels)
	base := scene.yaw_turn(-y.yaw - 90)
	at := y.at + base * held - turn * held
	inst := &w.s.instances[nw.index(w, y.body)]
	still := linalg.length(inst.at - at) < 2e-4
	for k in 0 ..< 3 do still &&= linalg.length(inst.turn[k] - turn[k]) < 1e-4
	if !still do nw.move_turned(w, y.body, at, turn) // (hovering, nothing moves: what follows moving things rests)
}

// What is under it, for its middle to stand on; the way that faces; level: it can stand there
@(private = "file")
gyro_floor :: proc(w: ^nw.World, y: ^Gyro) -> (floor: f32, facing: [3]f32, level: bool) {
	turn := scene.yaw_turn(-y.yaw - 90)
	q, under: [3][3]f32
	level = true
	hi := f32(-1e9)
	for wheel, k in WHEELS {
		from := y.at + turn * wheel + {0, 1, 0} // (0.3 before: its nose uphill on 13 degrees, that began inside the hill and found no ground)
		h := nw.ray(w, from, {0, -1, 0})
		q[k] = {from.x, from.y - h.t if h.ok else nw.ground_height(w, from.xz), from.z}
		under[k] = h.normal
		if !h.ok do level = false
		hi = max(hi, q[k].y)
	}
	facing = linalg.normalize(linalg.cross(q[1] - q[0], q[2] - q[0]))
	if facing.y < 0 do facing = -facing
	if facing.y < math.cos(math.to_radians(GYRO_SLOPE)) do level = false
	for n in under do if linalg.dot(n, facing) < math.cos(math.to_radians(GYRO_EVEN)) do level = false
	if !level do return hi, {0, 1, 0}, false
	return q[0].y - ((y.at.x - q[0].x) * facing.x + (y.at.z - q[0].z) * facing.z) / facing.y,
		facing,
		true
}

// Out of what its body and its blades meet
@(private = "file")
gyro_push :: proc(w: ^nw.World, y: ^Gyro) -> (met: bool) {
	turn := y.lies * scene.yaw_turn(-y.yaw - 90) // (level, its tail and its blades had met a slope before its wheels did: it hung there, landing for ever)
	out :: proc(w: ^nw.World, y: ^Gyro, at: [3]f32, r: f32) -> bool {
		d := nw.distance1(w, y.at + at)
		if d >= r do return false
		y.at += nw.distance_normal(w, y.at + at) * (r - d)
		return true
	}
	for b in BODY do met |= out(w, y, turn * b.at, b.r)
	for k in 0 ..< TIPS {
		s, c := math.sincos(math.TAU * f32(k) / TIPS)
		met |= out(w, y, turn * (TIP.at + TIP_OUT * [3]f32{c, 0, s}), TIP.r)
	}
	return
}
