// E8 (2026-12-24): portals. A scene's file places them (`portals`: the object that is drawn, where, and
// the scene file it leads to); the way out there is the portal that leads back here. Both worlds stay
// open, so stepping through is one frame's work: the program moves its walker (portal_met, portal_step)
// and draws the other world from then on (park the one, resume the other). Either face lets through.
package world

import shade "../shared/shade"
import "core:math"
import "core:math/linalg"
import "core:path/filepath"
import "scene"

PORTAL_REACH :: WALK_RADIUS + 0.07 // m: this near its middle one is through (its light stops the body just before)

// The portal the walker, before at `was`, has just stepped into (-1: none)
portal_met :: proc(w: ^World, was: [3]f32, k: ^Walker) -> int {
	for r, i in w.s.file.portals {
		a, b := portal_frame(r, was), portal_frame(r, k.feet)
		if abs(b.x) < r.wide / 2 && abs(b.z) <= PORTAL_REACH && abs(a.z) > PORTAL_REACH && b.y > -0.5 && b.y < 2 do return i
	}
	return -1
}

// The scene file portal i leads to
portal_to :: proc(w: ^World, i: int, allocator := context.temp_allocator) -> string {
	out, _ := filepath.join({filepath.dir(w.s.path), w.s.file.portals[i].to}, allocator)
	return out
}

// The walker out of `to`'s portal that leads back, as it went into portal i: its way, its pace
portal_step :: proc(from: ^World, i: int, to: ^World, k: ^Walker) -> bool {
	home := filepath.base(from.s.path)
	for r in to.s.file.portals do if filepath.base(r.to) == home {
		in_ := from.s.file.portals[i]
		l := portal_frame(in_, k.feet)
		// a half turn: who walks in against the face walks out along it
		out := [3]f32{-l.x, l.y, math.sign(l.z) * (PORTAL_REACH + 0.02)}
		k.feet = r.at + scene.yaw_turn(r.yaw) * out
		turn := r.yaw - in_.yaw + 180
		k.yaw -= turn // (the walker's yaw runs the other way round)
		g := scene.yaw_turn(turn) * [3]f32{k.going.x, 0, k.going.y}
		k.going = g.xz
		if !walk_free(to, k.feet, WALK_LOW if k.low else WALK_TALL) {
			low := k.crouch
			walker_place(to, k, k.feet + {0, WALK_EYE, 0}, walker_forward(k))
			k.crouch = low
		}
		return true
	}
	return false
}

@(private = "file")
portal_frame :: proc(r: scene.Portal_Ref, p: [3]f32) -> [3]f32 {
	return linalg.transpose(scene.yaw_turn(r.yaw)) * (p - r.at)
}

// What sky_build leaves for the whole program (one world's): kept while another world is drawn
Sky_Kept :: struct {
	moon:      bool,
	moon_even: f32,
	tint:      [3]f32,
	real:      shade.Sky_Map,
	real_ok:   bool,
	la_anchor: f32,
}

park :: proc(w: ^World) {
	if w.sky_kept == nil do w.sky_kept = new(Sky_Kept)
	w.sky_kept^ = {
		sky_moon,
		night_moon_even,
		night_light_tint,
		night_real,
		night_real_ok,
		night_la_anchor,
	}
}

resume :: proc(w: ^World) {
	k := w.sky_kept
	if k == nil do return
	sky_moon, night_moon_even, night_light_tint, night_real, night_real_ok, night_la_anchor =
		k.moon, k.moon_even, k.tint, k.real, k.real_ok, k.la_anchor
	w.up.frame = 0 // (the upscaler's picture of when one was last here)
}
