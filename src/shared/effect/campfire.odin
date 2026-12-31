// The campfire's CPU side (campfire.glsl): its "campfire" block (campfire.json's keys), its packing
// into the shader's Campfire (its soot glow table), its breathing (the light follows). v2 2026-12-20.
// Shared library (E4, 2026-12-20).
package effect

import "core:encoding/json"
import "core:math"

// The flames as shown by night, where they are exposed for themselves (2026-12-23, the user: "restore the same
// look at night as before"): these in place of the day's; all 0: the same by night
Campfire_Night :: struct {
	dense, cool, temp_lo, temp_hi, outer_heat: f32,
}

Campfire_Params :: struct {
	night:        Campfire_Night,
	pattern:      string,
	height:       f32, // m: the flames' (the envelope's top, before its breathing)
	radius:       f32, // m: the envelope's widest
	foot:         f32, // its radius at the foot, a share of the widest
	widest_at:    f32, // where it is widest, a share of the height
	taper:        f32, // its narrowing above that
	noise_scale:  f32, // 1/m
	noise_tall:   f32, // the noise squashed upwards (its shapes taller)
	sway:         f32, // m: the upper flames pushed about
	rise:         f32, // m/s
	churn:        f32, // noise cells a second: the shapes' own change as they rise (a shape lives ~1/churn s)
	amp:          f32, // the noise's say at the foot
	amp_top:      f32, // and at the top
	cut:          f32,
	dense:        f32, // 1/m
	edge:         f32,
	opacity:      f32,
	streak_scale: f32, // 1/m
	streak_tall:  f32,
	streak_rise:  f32, // × rise
	streak_sharp: f32, // the ridges' sharpness (a power)
	heat:         f32, // the body's heat (0..1) on its axis
	cool:         f32, // lost by the top
	heat_noise:   f32,
	streak_heat:  f32, // a streak's extra heat
	temp_lo:      f32, // K at heat 0
	temp_hi:      f32, // K at heat 1
	core_at:      f32, // the hot zone's top, a share of the height
	core_spread:  f32, // its soft upper edge, a share
	core_sharp:   f32, // how much deeper inside it gets hot (a power)
	spot_scale:   f32, // its hot spots: 1/m
	spot_tall:    f32,
	spot_cut:     f32, // the noise's level they start at (higher: fewer, smaller)
	spot_churn:   f32, // noise cells a second: how fast they come and go
	outer_heat:   f32, // the outer flames' heat
	flicker:      f32, // the height's breathing: amp (a share), Hz
	flicker_hz:   f32,
	flutter:      f32, // and a second, slower or faster one
	flutter_hz:   f32,
	steps:        int,
	depth:        f32, // the noise's frequency along the view, a share of across (the march's steps see it change slowly)
	intensity_cd: f32, // the fire's light every way (cd); 0: what its own soot gives by its size, density and temperature
	base_height:  f32, // m: the flames' foot above the fire's place (the logs)
	light_height: f32, // the light's place: a share of the height
	light_skip:   f32, // m: shadow rays to it stop this short (the logs round it)
	light_size:   f32, // m: its radius
	light_follow: f32, // how much its strength follows the breathing
	light_range:  f32, // m: its light's reach (0: the engine's rule, lights.odin's light_radius: 6 for the campfire, as the user's photos: the ground
	//                  clearly lit 2.5-3 m out, upright faces ~5 m)
}

CAMPFIRE_TABLE :: 16 // campfire.glsl's CF_TABLE

// campfire.glsl's Campfire
Campfire :: struct {
	shape, noise, carve, body, streak, heat, flicker, temp, core, spot: [4]f32,
	scale:                                                              [4]f32,
	glow:                                                               [CAMPFIRE_TABLE][4]f32,
}

campfire_parse :: proc(data: []byte) -> (p: Campfire_Params, ok: bool) {
	if json.unmarshal(data, &p) != nil || p.pattern != "campfire" do return
	p.steps = max(p.steps, 4)
	p.widest_at = clamp(p.widest_at, 0.05, 0.95)
	if p.temp_hi <= p.temp_lo do p.temp_hi = p.temp_lo + 1
	return p, true
}

// p's flames a share n (0..1) of the way to their night's
campfire_night :: proc(p: Campfire_Params, n: f32) -> Campfire_Params {
	q := p
	if p.night.temp_hi <= p.night.temp_lo || n <= 0 do return q
	q.dense = math.pow(p.dense, 1 - n) * math.pow(max(p.night.dense, 1e-3), n)
	q.cool = math.lerp(p.cool, p.night.cool, n)
	q.temp_lo = math.lerp(p.temp_lo, p.night.temp_lo, n)
	q.temp_hi = math.lerp(p.temp_hi, p.night.temp_hi, n)
	q.outer_heat = math.lerp(p.outer_heat, p.night.outer_heat, n)
	return q
}

campfire_pack :: proc(p: Campfire_Params, scale: f32 = 1) -> (f: Campfire) {
	f.shape = {p.height, p.radius, p.foot, p.taper}
	f.noise = {p.noise_scale, p.noise_tall, p.sway, p.rise}
	f.carve = {p.amp, p.amp_top, p.cut, p.churn}
	f.body = {p.widest_at, p.dense, max(p.edge, 1e-3), p.opacity}
	f.streak = {p.streak_scale, p.streak_tall, p.streak_rise, p.streak_sharp}
	f.heat = {p.heat, p.cool, p.heat_noise, p.streak_heat}
	f.flicker = {p.flicker, p.flicker_hz, p.flutter, p.flutter_hz}
	step := (p.temp_hi - p.temp_lo) / (CAMPFIRE_TABLE - 1)
	f.temp = {p.temp_lo, p.temp_hi, p.temp_lo, 1 / step}
	f.core = {p.core_at, max(p.core_spread, 0.01), p.core_sharp, p.outer_heat}
	f.spot = {p.spot_scale, p.spot_tall, p.spot_cut, p.spot_churn}
	top := fire_soot_glow(p.temp_hi)
	for i in 0 ..< CAMPFIRE_TABLE {
		c := fire_soot_glow(p.temp_lo + step * f32(i)) / max(top.x, 1e-30)
		f.glow[i] = {c.x, c.y, c.z, 0}
	}
	f.scale = {scale, f32(p.steps), p.depth, 0}
	return
}

// campfire.glsl's cf_flicker
campfire_flicker :: proc(t, seed: f32, p: Campfire_Params) -> f32 {
	TAU :: 6.2831853
	a :=
		0.6 * math.sin(TAU * p.flicker_hz * t + seed) +
		0.4 * math.sin(TAU * p.flicker_hz * 1.618 * t + 2 * seed + 1.3)
	b :=
		0.6 * math.sin(TAU * p.flutter_hz * t + 3.1 * seed) +
		0.4 * math.sin(TAU * p.flutter_hz * 1.37 * t + seed + 0.7)
	return p.flicker * a + p.flutter * b
}
