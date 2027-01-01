// CPU side of stones.glsl: a material's "stones" block (stones.json's keys) and its packing into the
// shader's Stones struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"
import "core:math"

@(private = "file")
linear :: proc(c: [3]f32) -> [3]f32 {
	c := c
	for &v in c do v = v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4)
	return c
}

Stones_Params :: struct {
	pattern:              string,
	row_height:           f32,
	row_variation:        f32,
	stone_length:         f32,
	length_variation:     f32,
	mortar_width:         f32,
	mortar_depth:         f32,
	protrusion:           f32,
	crown:                f32,
	rounding:             f32,
	face_roughness:       f32,
	face_roughness_size:  f32,
	brightness_variation: f32,
	warm_cool:            f32,
	speckle:              f32,
	edge_darkness:        f32,
	mortar_albedo:        [3]f32, // sRGB
	jitter:               f32,
	shadow_steps:         f32,
	roughness:            f32,
	mortar_roughness:     f32,
	unwrap:               [4]f32, // x offsets of the faces facing +x, -x, +z, -z (m; the house fitter's)
}

STONES_DEFAULT :: Stones_Params {
	pattern              = "stones",
	row_height           = 0.3,
	row_variation        = 0.2,
	stone_length         = 0.5,
	length_variation     = 0.6,
	mortar_width         = 0.022,
	mortar_depth         = 0.015,
	protrusion           = 0.035,
	crown                = 0.035,
	rounding             = 0.07,
	face_roughness       = 0.006,
	face_roughness_size  = 0.05,
	brightness_variation = 0.18,
	warm_cool            = 0.06,
	speckle              = 0.12,
	edge_darkness        = 0.7,
	mortar_albedo        = {0.58, 0.55, 0.5},
	jitter               = 0.5,
	shadow_steps         = 6,
	roughness            = 0.85,
	mortar_roughness     = 0.95,
}

// The shader's struct (stones.glsl's Stones), vec4 by vec4
Stones :: struct {
	course, joint, relief, tone, mortar, rough, unwrap: [4]f32,
}

stones_parse :: proc(data: []byte) -> (p: Stones_Params, ok: bool) {
	p = STONES_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

stones_pack :: proc(p: Stones_Params) -> Stones {
	m := linear(p.mortar_albedo)
	return {
		course = {p.row_height, p.row_variation, p.stone_length, p.length_variation},
		joint = {p.mortar_width, p.mortar_depth, p.shadow_steps, p.protrusion},
		relief = {p.crown, p.rounding, p.face_roughness, p.face_roughness_size},
		tone = {p.brightness_variation, p.warm_cool, p.speckle, p.edge_darkness},
		mortar = {m.x, m.y, m.z, p.jitter},
		rough = {p.roughness, p.mortar_roughness, 0, 0},
		unwrap = p.unwrap,
	}
}

// Seen from afar: stone and mortar by area (stones.glsl's far fade)
stones_mean :: proc(p: Stones_Params, base: [3]f32) -> [3]f32 {
	share := clamp(p.mortar_width * (1 / p.row_height + 1 / p.stone_length), 0, 1)
	return base * (1 - share) + linear(p.mortar_albedo) * share
}
