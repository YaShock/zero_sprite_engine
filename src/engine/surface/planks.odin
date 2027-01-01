// CPU side of planks.glsl: a material's "planks" block (planks.json's keys) and its packing into the
// shader's Planks struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"

Planks_Params :: struct {
	pattern:        string,
	board_width:    f32,
	seam_width:     f32,
	seam_darkness:  f32,
	seam_depth:     f32,
	tone_variation: f32,
	grain_contrast: f32,
	grain_width:    f32,
	grain_length:   f32,
	roughness:      f32,
	seam_roughness: f32,
	chamfer_width:  f32,
	chamfer_depth:  f32,
	frame_member:   f32, // a frame's member width (m; 0: boards side by side)
}

PLANKS_DEFAULT :: Planks_Params {
	pattern        = "planks",
	board_width    = 0.17,
	seam_width     = 0.006,
	seam_darkness  = 0.35,
	seam_depth     = 0.003,
	tone_variation = 0.12,
	grain_contrast = 0.35,
	grain_width    = 0.012,
	grain_length   = 0.5,
	roughness      = 0.8,
	seam_roughness = 0.95,
}

// The shader's struct (planks.glsl's Planks), vec4 by vec4
Planks :: struct {
	board, tone, rough, frame: [4]f32,
}

// A "planks" block (JSON); keys left out keep PLANKS_DEFAULT's values
planks_parse :: proc(data: []byte) -> (p: Planks_Params, ok: bool) {
	p = PLANKS_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

planks_pack :: proc(p: Planks_Params) -> Planks {
	return {
		board = {p.board_width, p.seam_width, p.seam_darkness, p.seam_depth},
		tone = {p.tone_variation, p.grain_contrast, p.grain_width, p.grain_length},
		rough = {p.roughness, p.seam_roughness, p.chamfer_width, p.chamfer_depth},
		frame = {p.frame_member, 0, 0, 0},
	}
}
