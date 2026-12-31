// CPU side of shingles.glsl: a material's "shingles" block (shingles.json's keys) and its packing
// into the shader's Shingles struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"

Shingles_Params :: struct {
	pattern:        string,
	row:            f32,
	width_min:      f32,
	width_max:      f32,
	gap:            f32,
	thickness:      f32,
	parallax_steps: f32,
	shadow_steps:   f32,
	tone_variation: f32,
	grain_contrast: f32,
	grain_width:    f32,
	butt_darkness:  f32,
	roughness:      f32,
	gap_darkness:   f32,
	lift:           f32,
}

SHINGLES_DEFAULT :: Shingles_Params {
	pattern        = "shingles",
	row            = 0.32,
	width_min      = 0.1,
	width_max      = 0.2,
	gap            = 0.008,
	thickness      = 0.022,
	parallax_steps = 12,
	shadow_steps   = 6,
	tone_variation = 0.18,
	grain_contrast = 0.4,
	grain_width    = 0.006,
	butt_darkness  = 0.45,
	roughness      = 0.9,
	gap_darkness   = 0.25,
	lift           = 0.01,
}

// The shader's struct (shingles.glsl's Shingles), vec4 by vec4
Shingles :: struct {
	rows, relief, tone, rough: [4]f32,
}

// A "shingles" block (JSON); keys left out keep SHINGLES_DEFAULT's values
shingles_parse :: proc(data: []byte) -> (p: Shingles_Params, ok: bool) {
	p = SHINGLES_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

shingles_pack :: proc(p: Shingles_Params) -> Shingles {
	return {
		rows = {p.row, p.width_min, p.width_max, p.gap},
		relief = {p.thickness, p.parallax_steps, p.shadow_steps, 0},
		tone = {p.tone_variation, p.grain_contrast, p.grain_width, p.butt_darkness},
		rough = {p.roughness, p.gap_darkness, p.lift, 0},
	}
}
