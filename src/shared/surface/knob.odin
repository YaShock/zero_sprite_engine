// CPU side of knob.glsl: a material's "knob" block (knob.json's keys) and its packing into the
// shader's Knob struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"
import "core:math"

Knob_Params :: struct {
	pattern:         string,
	x, y:            f32,
	knob_radius:     f32,
	plate_half:      f32,
	knob_albedo:     [3]f32, // sRGB
	knob_roughness:  f32,
	plate_albedo:    [3]f32, // sRGB
	plate_roughness: f32,
	dome:            f32,
	ring:            f32,
	rim_darkness:    f32,
}

KNOB_DEFAULT :: Knob_Params {
	pattern         = "knob",
	x               = 0.55,
	y               = -0.05,
	knob_radius     = 0.0326,
	plate_half      = 0,
	knob_albedo     = {0.32, 0.2, 0.13},
	knob_roughness  = 0.55,
	plate_albedo    = {0.15, 0.11, 0.085},
	plate_roughness = 0.7,
	dome            = 0.008,
	ring            = 0.0066,
	rim_darkness    = 0.6,
}

// The shader's struct (knob.glsl's Knob), vec4 by vec4
Knob :: struct {
	place, knob, plate, shape: [4]f32,
}

// A "knob" block (JSON); keys left out keep KNOB_DEFAULT's values
knob_parse :: proc(data: []byte) -> (p: Knob_Params, ok: bool) {
	p = KNOB_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

@(private = "file")
linear :: proc(c: [3]f32) -> [3]f32 {
	c := c
	for &v in c do v = v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4)
	return c
}

knob_pack :: proc(p: Knob_Params) -> Knob {
	k, pl := linear(p.knob_albedo), linear(p.plate_albedo)
	return {
		place = {p.x, p.y, p.knob_radius, p.plate_half},
		knob = {k.x, k.y, k.z, p.knob_roughness},
		plate = {pl.x, pl.y, pl.z, p.plate_roughness},
		shape = {p.dome, p.ring, p.rim_darkness, 0},
	}
}
