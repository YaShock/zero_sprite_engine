// CPU side of limewash.glsl: a material's "limewash" block (limewash.json's keys) and its packing into
// the shader's Limewash struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"

Limewash_Params :: struct {
	pattern:         string,
	mottle:          f32,
	mottle_size:     f32,
	mottle_detail:   f32,
	warm_cool:       f32,
	stroke_contrast: f32,
	stroke_width:    f32,
	stroke_length:   f32,
	stroke_spread:   f32,
	thin_share:      f32,
	thin_darkness:   f32,
	thin_size:       f32,
	hollow_darkness: f32,
	bump:            f32,
	bump_size:       f32,
	stroke_ridge:    f32,
	roughness:       f32,
}

LIMEWASH_DEFAULT :: Limewash_Params {
	pattern         = "limewash",
	mottle          = 0,
	mottle_size     = 0.35,
	mottle_detail   = 0.6,
	warm_cool       = 0,
	stroke_contrast = 0,
	stroke_width    = 0.05,
	stroke_length   = 0.4,
	stroke_spread   = 0.9,
	thin_share      = 0,
	thin_darkness   = 1,
	thin_size       = 0.5,
	hollow_darkness = 0.12,
	bump            = 0.009,
	bump_size       = 0.08,
	stroke_ridge    = 0,
	roughness       = 0.95,
}

// The shader's struct (limewash.glsl's Limewash), vec4 by vec4
Limewash :: struct {
	mottle, brush, thin, relief: [4]f32,
}

limewash_parse :: proc(data: []byte) -> (p: Limewash_Params, ok: bool) {
	p = LIMEWASH_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

limewash_pack :: proc(p: Limewash_Params) -> Limewash {
	return {
		mottle = {p.mottle, p.mottle_size, p.mottle_detail, p.warm_cool},
		brush = {p.stroke_contrast, p.stroke_width, p.stroke_length, p.stroke_spread},
		thin = {p.thin_share, p.thin_darkness, p.thin_size, p.hollow_darkness},
		relief = {p.bump, p.bump_size, p.stroke_ridge, p.roughness},
	}
}
