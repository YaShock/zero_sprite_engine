// CPU side of glass.glsl: a material's "glass" block (glass.json's keys) and its packing into the
// shader's Glass struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"
import "core:math"

@(private = "file")
linear :: proc(c: [3]f32) -> [3]f32 {
	c := c
	for &v in c do v = v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4)
	return c
}

Glass_Params :: struct {
	pattern:             string,
	transmittance:       [3]f32, // linear, at the glass's thickness
	thickness_variation: f32,
	quarry_width:        f32,
	quarry_height:       f32,
	came_width:          f32,
	lozenge:             f32,
	tilt:                f32,
	ripple_height:       f32,
	ripple_size:         f32,
	bubbles:             f32,
	roughness:           f32,
	haze:                f32, // share of the light through it that is scattered (ASTM D1003's sense): the engine's to apply
	veil:                f32, // share of the light scattered back towards the viewer
	came_roughness:      f32,
	bubble_size:         f32,
	came_albedo:         [3]f32, // sRGB
	came_relief:         f32,
}

GLASS_DEFAULT :: Glass_Params {
	pattern             = "glass",
	transmittance       = {0.318, 0.357, 0.248},
	thickness_variation = 0.25,
	quarry_width        = 0.10,
	quarry_height       = 0.145,
	came_width          = 0.0065,
	lozenge             = 1,
	tilt                = 0.06,
	ripple_height       = 0.0006,
	ripple_size         = 0.03,
	bubbles             = 3,
	roughness           = 0.08,
	haze                = 0.15,
	veil                = 0.085,
	came_roughness      = 0.6,
	bubble_size         = 0.0025,
	came_albedo         = {0.2, 0.2, 0.21},
	came_relief         = 0.002,
}

// The shader's struct (glass.glsl's Glass), vec4 by vec4
Glass :: struct {
	tint, quarry, relief, look, lead: [4]f32,
}

glass_parse :: proc(data: []byte) -> (p: Glass_Params, ok: bool) {
	p = GLASS_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

glass_pack :: proc(p: Glass_Params) -> Glass {
	t, l := p.transmittance, linear(p.came_albedo)
	return {
		tint = {t.x, t.y, t.z, p.thickness_variation},
		quarry = {p.quarry_width, p.quarry_height, p.came_width, p.lozenge},
		relief = {p.tilt, p.ripple_height, p.ripple_size, p.bubbles},
		look = {p.roughness, p.veil, p.came_roughness, p.bubble_size},
		lead = {l.x, l.y, l.z, p.came_relief},
	}
}

// What a pane lets through on average, the lead's share taken out (for GI and flat materials)
glass_mean_transmittance :: proc(p: Glass_Params) -> [3]f32 {
	sp :=
		p.lozenge > 0.5 ? 1 / math.sqrt(1 / (p.quarry_width * p.quarry_width) + 1 / (p.quarry_height * p.quarry_height)) : min(p.quarry_width, p.quarry_height)
	return p.transmittance * (1 - min(1, 2 * p.came_width / sp))
}
