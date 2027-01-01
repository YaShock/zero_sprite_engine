// The smoke's CPU side (smoke.glsl): smoke.json's block and its packing. Shared library (2026-12-29).
package effect

import "core:encoding/json"
import "core:math"

Smoke_Params :: struct {
	pattern:      string,
	start_height: f32, // m over the fire's foot
	start_radius: f32, // m
	spread:       f32, // m wider a m up
	height:       f32, // m: gone there
	rise:         f32, // m/s
	lean:         f32, // m aside a m up, at its top (the slow air above the trees)
	lean_deg:     f32, // which way (0: along x)
	wander:       f32, // m aside a m up
	depth:        f32, // optical depth through its middle at the start
	thins:        f32, // that by its radius: to this power (1: nothing lost, all in one plane)
	amp, cut:     f32, // the noise's say and what it leaves out (campfire.json's)
	churn:        f32,
	albedo:       [3]f32,
}

// smoke.glsl's Smoke
Smoke :: struct {
	form, path, look, albedo: [4]f32,
}

smoke_parse :: proc(data: []byte) -> (p: Smoke_Params, ok: bool) {
	if json.unmarshal(data, &p) != nil || p.pattern != "smoke" do return
	p.start_radius = max(p.start_radius, 0.01)
	p.height = max(p.height, 1)
	return p, true
}

smoke_pack :: proc(p: Smoke_Params) -> Smoke {
	a := p.lean_deg * math.RAD_PER_DEG
	return {
		{p.start_height, p.start_radius, p.spread, p.height},
		{p.lean * math.cos(a), p.lean * math.sin(a), p.wander, p.rise},
		{p.depth, p.thins, p.amp, p.cut},
		{p.albedo.x, p.albedo.y, p.albedo.z, p.churn},
	}
}
