// CPU side of end_grain.glsl: a material's "end_grain" block (end_grain.json's keys) and its
// packing into the shader's EndGrain struct. Shared by ZSE and NME (2026-12-20).
package surface

import "core:encoding/json"

End_Grain_Params :: struct {
	pattern:            string,
	ring_spacing:       f32,
	ring_variation:     f32,
	latewood_width:     f32,
	latewood_darkness:  f32,
	pith_jitter:        f32,
	board_below:        f32,
	board_pith_min:     f32,
	board_pith_max:     f32,
	wobble:             f32,
	lobes:              f32,
	fine_wobble:        f32,
	fine_wobble_size:   f32,
	checks:             f32,
	check_length:       f32,
	check_width:        f32,
	check_darkness:     f32,
	rim_width:          f32,
	rim_darkness:       f32,
	heartwood_darkness: f32,
	heartwood_radius:   f32,
	roughness:          f32,
	latewood_roughness: f32,
	latewood_relief:    f32,
}

END_GRAIN_DEFAULT :: End_Grain_Params {
	pattern            = "end_grain",
	ring_spacing       = 0.0045,
	ring_variation     = 0.25,
	latewood_width     = 0.35,
	latewood_darkness  = 0.62,
	pith_jitter        = 0.25,
	board_below        = 0.55,
	board_pith_min     = 0.04,
	board_pith_max     = 0.2,
	wobble             = 0.05,
	lobes              = 3,
	fine_wobble        = 0.0012,
	fine_wobble_size   = 0.012,
	checks             = 2,
	check_length       = 0.75,
	check_width        = 0.0025,
	check_darkness     = 0.25,
	rim_width          = 0.006,
	rim_darkness       = 0.7,
	heartwood_darkness = 0.85,
	heartwood_radius   = 0.55,
	roughness          = 0.85,
	latewood_roughness = 0.7,
	latewood_relief    = 0.0003,
}

// The shader's struct (end_grain.glsl's EndGrain), vec4 by vec4
End_Grain :: struct {
	rings, pith, wobble, checks, edge, rough: [4]f32,
}

// An "end_grain" block (JSON); keys left out keep END_GRAIN_DEFAULT's values
end_grain_parse :: proc(data: []byte) -> (p: End_Grain_Params, ok: bool) {
	p = END_GRAIN_DEFAULT
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be handed back before it is filled; 2026-12-20, NME's port)
	return
}

end_grain_pack :: proc(p: End_Grain_Params) -> End_Grain {
	return {
		rings = {p.ring_spacing, p.ring_variation, p.latewood_width, p.latewood_darkness},
		pith = {p.pith_jitter, p.board_below, p.board_pith_min, p.board_pith_max},
		wobble = {p.wobble, p.lobes, p.fine_wobble, p.fine_wobble_size},
		checks = {p.checks, p.check_length, p.check_width, p.check_darkness},
		edge = {p.rim_width, p.rim_darkness, p.heartwood_darkness, p.heartwood_radius},
		rough = {p.roughness, p.latewood_roughness, p.latewood_relief, 0},
	}
}

// The face's mean albedo factor and roughness seen from afar (as end_grain.glsl fades to them):
// for flat materials and GI's ray hits; the albedo is the material's × this
end_grain_mean :: proc(p: End_Grain_Params) -> (albedo_factor, roughness: f32) {
	late := 0.8 * p.latewood_width
	return (1 + (p.latewood_darkness - 1) * late),
		p.roughness + (p.latewood_roughness - p.roughness) * late
}
