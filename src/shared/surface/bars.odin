// CPU side of bars.glsl: a material's "bars" block (bars.json's keys) and its packing into the
// shader's Bars struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"

Bars_Params :: struct {
	pattern:       string,
	upright:       f32,
	level:         f32,
	width:         f32,
	roughness:     f32,
	edge_darkness: f32,
	relief:        f32,
	offset:        f32,
}

BARS_DEFAULT :: Bars_Params {
	pattern       = "bars",
	upright       = 0,
	level         = 1,
	width         = 0.08,
	offset        = -0.037,
	roughness     = 0.75,
	edge_darkness = 0.6,
	relief        = 0.02,
}

// The shader's struct (bars.glsl's Bars), vec4 by vec4
Bars :: struct {
	grid, look: [4]f32,
}

// A "bars" block (JSON); keys left out keep BARS_DEFAULT's values
bars_parse :: proc(data: []byte) -> (p: Bars_Params, ok: bool) {
	p = BARS_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

bars_pack :: proc(p: Bars_Params) -> Bars {
	return {
		grid = {p.upright, p.level, p.width, p.offset},
		look = {p.roughness, p.edge_darkness, p.relief, 0},
	}
}
