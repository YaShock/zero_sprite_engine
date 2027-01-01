// The sparks' CPU side (sparks.glsl): sparks.json's block and its packing. Shared library (E4, 2026-12-22).
package effect

import "core:encoding/json"

Sparks_Params :: struct {
	pattern:      string,
	count:        int, // the calm ones' turns (with pop_count at most SPARKS_MOST)
	turn_s:       f32, // s: each one's turn (at least life_max)
	calm_share:   f32, // the share of them born
	pop_count:    int, // the most sparks of a pop
	pop_every_s:  f32,
	pop_length_s: f32, // how long it pours
	pop_speed:    f32, // m/s
	start_radius: f32, // m: the wood they leave
	start_height: f32,
	life_min:     f32, // s
	life_max:     f32,
	speed:        f32, // m/s, up
	carry_s:      f32, // s: how long that lasts (a pop's half as long)
	drift:        f32, // m/s: the hot air's own rise after
	eddy:         f32, // m: how far the eddies push them
	eddy_hz:      f32,
	spread:       f32, // m outwards a m up
	size:         f32, // m
	shutter_s:    f32, // s: a streak's length in time
	temp_start:   f32, // K
	temp_end:     f32,
}

SPARKS_MOST :: 384
SPARKS_TABLE :: 16 // sparks.glsl's SP_TABLE

// sparks.glsl's Sparks
Sparks :: struct {
	birth, pop, start, path, look, temp: [4]f32,
	glow:                                [SPARKS_TABLE][4]f32,
}

sparks_parse :: proc(data: []byte) -> (p: Sparks_Params, ok: bool) {
	if json.unmarshal(data, &p) != nil || p.pattern != "sparks" do return
	p.count = clamp(p.count, 1, SPARKS_MOST)
	p.pop_count = clamp(p.pop_count, 0, SPARKS_MOST - p.count)
	p.pop_every_s = max(p.pop_every_s, 0.1)
	p.life_max = max(p.life_max, 0.05)
	p.turn_s = max(p.turn_s, p.life_max)
	p.carry_s = max(p.carry_s, 0.05)
	return p, true
}

sparks_pack :: proc(p: Sparks_Params, lux_per_unit: f32) -> (f: Sparks) {
	f.birth = {f32(p.count), p.turn_s, p.calm_share, 0}
	f.pop = {f32(p.pop_count), p.pop_every_s, p.pop_length_s, p.pop_speed}
	f.start = {p.start_radius, p.start_height, p.life_min, p.life_max}
	f.path = {p.speed, p.carry_s, p.eddy, p.eddy_hz}
	f.look = {p.size, p.shutter_s, p.spread, p.drift}
	lo, hi := min(p.temp_start, p.temp_end) - 40, max(p.temp_start, p.temp_end) + 40
	step := (hi - lo) / (SPARKS_TABLE - 1)
	f.temp = {p.temp_start, p.temp_end, lo, 1 / step}
	for i in 0 ..< SPARKS_TABLE {
		c := fire_soot_glow(lo + step * f32(i), 0) * (0.9 / lux_per_unit) // (char: as strong at every wavelength, 0.9 of a black body)
		f.glow[i] = {c.x, c.y, c.z, 0}
	}
	return
}
