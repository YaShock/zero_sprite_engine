// 2026-12-30 (the user): aboard the goblins' gyrocopter (src/engine/world/gyro.odin) with the keys and the mouse.
//   E near it: aboard. The rotors run up, 5 s, seen from outside with its goblin (the mouse: round it); then from the goblin's eyes
//   F: off, slowly to 10 m; from there or lower: down again, the rotors stop; E on the ground: off it
//   in the air W faster, S slower, A D: to the left, to the right, Space higher, C lower; the mouse looks round alone
//   E in the air: seen from outside, three quarters from the front, and back (the mouse: round it)
//   a controller (2026-12-31): the left stick turns, climbs and sinks, the right one looks round; right trigger faster, left slower; A as F, X as E
//   (2026-12-31, the user; until then D higher, A lower, and it turned to where the mouse looked)
package main

import nw "../../engine/world"
import eng "../../engine/world/gpu"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "vendor:glfw"

Ride :: struct {
	y:          nw.Gyro,
	outside:    bool, // seen from outside: until its rotors are up to speed
	beside:     bool, // and in the air (E)
	yaw, pitch: f32, // degrees: where one looks
	said:       string, // for a while
	said_for:   f32, // s
}

RIDE_AWAY :: f32(3.6) // m: from outside, under the blades
RIDE_BESIDE :: f32(4.2) // m: in the air
RIDE_SIDE :: f32(38) // degrees off its nose
SAID_COLS :: 60 // its line on the screen
SAID_SCALE :: 3
TOO_HIGH :: "Too high to land: go down to 10 m first" // (nw.GYRO_LIFT; it stays for a while: no temporary text)
RIDE_NECK :: f32(110) // degrees: no further to a side than that

// E: aboard, or off it; in the air: seen from outside, or from its seat again
ride_switch :: proc(r: ^Ride, f: ^On_Foot, g: ^eng.Gpu, w: ^nw.World, menu: bool) {
	if menu || !eng.key_pressed(g, glfw.KEY_E) && !eng.pad_pressed(g, glfw.GAMEPAD_BUTTON_X) do return
	if r.y.on {
		if nw.gyro_leave(w, &r.y, &f.k) {
			f.on = true
			w.over = {}
			r^ = {}
		} else {
			r.beside = !r.beside
			r.yaw, r.pitch = r.y.yaw, -4
			if r.beside do r.yaw, r.pitch = r.y.yaw + 180 - RIDE_SIDE, -8
		}
	} else if f.on {
		k := nw.gyro_near(w, f.k.feet)
		if k < 0 do return
		nw.gyro_board(w, &r.y, k)
		nw.gyro_start(&r.y)
		f.on = false
		r.outside, r.yaw, r.pitch = true, r.y.yaw + 180 - RIDE_SIDE, -5
	}
}

ride_frame :: proc(
	r: ^Ride,
	g: ^eng.Gpu,
	w: ^nw.World,
	dt: f32,
	playing: bool,
) -> (
	eye, forward: [3]f32,
) {
	y := &r.y
	r.said_for -= dt
	wants: nw.Gyro_Wants
	if playing {
		eng.mouse_capture(g, true)
		m, p := look_moved(g, dt), eng.pad(g)
		r.yaw += m.x
		r.pitch = clamp(r.pitch + m.y, -80, 80)
		wants = {
			turn   = p.left.x,
			higher = p.left.y,
			faster = p.fast - p.slow,
		}
		if eng.key_down(g, glfw.KEY_W) do wants.faster += 1
		if eng.key_down(g, glfw.KEY_S) do wants.faster -= 1
		if eng.key_down(g, glfw.KEY_D) do wants.turn += 1
		if eng.key_down(g, glfw.KEY_A) do wants.turn -= 1
		if eng.key_down(g, glfw.KEY_SPACE) do wants.higher += 1
		if eng.key_down(g, glfw.KEY_C) do wants.higher -= 1
		if (eng.key_pressed(g, glfw.KEY_F) || eng.pad_pressed(g, glfw.GAMEPAD_BUTTON_A)) &&
		   !r.outside {
			if y.state == .Rising || y.state == .Flying {
				if !nw.gyro_land(y) do r.said, r.said_for = TOO_HIGH, 3
			} else do nw.gyro_lift(w, y)
		}
	}
	if r.outside {
		nw.gyro_move(w, y, wants, dt)
		if y.state == .Starting { 	// round it, clear of walls and ground
			return ride_round(r, w, RIDE_AWAY)
		}
		r.outside, r.yaw, r.pitch = false, y.yaw, -4 // now from its seat
	}
	if !r.beside do r.yaw = y.yaw + clamp(math.mod(r.yaw - y.yaw + 540, 360) - 180, -RIDE_NECK, RIDE_NECK)
	was := y.yaw
	nw.gyro_move(w, y, wants, dt)
	r.yaw += y.yaw - was // (one turns with it)
	if y.refused do r.said, r.said_for = "Too steep or uneven to land here", 3
	if r.beside do return ride_round(r, w, RIDE_BESIDE)
	tips := nw.gyro_tips(y) // (one leans with it)
	w.over = tips * [3]f32{0, 1, 0}
	return nw.gyro_eye(w, y), linalg.normalize(tips * ride_way(r))
}

// From outside, level, clear of walls and ground
@(private = "file")
ride_round :: proc(r: ^Ride, w: ^nw.World, away: f32) -> (eye, forward: [3]f32) {
	r.pitch = clamp(r.pitch, -60, 8 if nw.on_ground(&r.y) else 40)
	to := r.y.at + {0, 1.15, 0}
	f := ride_way(r)
	away := away
	if h := nw.ray(w, to, -f, away + 0.3); h.ok do away = max(h.t - 0.3, 0.5)
	w.over = {}
	return to - f * away, f
}

@(private = "file")
ride_way :: proc(r: ^Ride) -> [3]f32 {
	a, p := math.to_radians(r.yaw), math.to_radians(r.pitch)
	return {math.sin(a) * math.cos(p), math.sin(p), -math.cos(a) * math.cos(p)}
}

ride_help :: proc(r: ^Ride, pad: bool) -> string {
	if pad {
		if r.outside do return "right stick: look round it   X: get off   menu button: record"
		if nw.on_ground(&r.y) do return "A: take off   right stick: look   X: get off   menu button: record"
		return(
			"left stick: turn, climb and sink   right stick: look   right trigger: faster   left trigger: slower   X: from outside   A: land (10 m or lower)   menu button: record" \
		)
	}
	if r.outside do return "mouse: look round it   E: get off   F1: settings menu   F2: hide this   F12: debug shot   Esc: quit"
	if nw.on_ground(&r.y) do return "F: take off   mouse: look   E: get off   N: day or night   F1: settings menu   F2: hide this   F12: debug shot   Esc: quit"
	return(
		"W: faster   S: slower   A D: turn   Space: higher   C: lower   mouse: look   E: from outside   F: land (10 m or lower)   R: record   N: day or night   F1: settings menu   F2: hide this   F12: debug shot   Esc: quit" \
	)
}

// What it says on the screen, whatever else is shown there
ride_line :: proc(r: ^Ride, f: ^On_Foot, w: ^nw.World, pad: bool) -> string {
	E, F := "X" if pad else "E", "A" if pad else "F"
	if !r.y.on do return fmt.tprintf("%s: board the gyrocopter", E) if f.on && nw.gyro_near(w, f.k.feet) >= 0 else ""
	if r.said_for > 0 do return r.said
	#partial switch r.y.state {
	case .Starting:
		return "The rotors are speeding up..."
	case .Ready:
		return fmt.tprintf("%s: take off   %s: get off", F, E)
	case .Standing:
		return fmt.tprintf("%s: start again   %s: get off", F, E)
	case .Stopping:
		return fmt.tprintf("The rotors are stopping   %s: get off", E)
	case .Landing:
		return "Landing..."
	}
	return fmt.tprintf(
		"%.0f km/h   %.1f m high%s",
		r.y.speed * 3.6,
		r.y.high,
		fmt.tprintf("   %s: land", F) if r.y.high <= nw.GYRO_LOW && r.y.state == .Flying else "",
	)
}
