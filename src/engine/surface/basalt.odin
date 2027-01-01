// CPU side of basalt.glsl (2026-12-24): its file's keys (basalt.json) and their packing into the
// shader's Basalt struct.
package surface

Basalt_Params :: struct {
	pattern:                                                 string,
	stone_variation, patch_variation, patch_size, warm_cool: f32,
	grain, grain_size, roughness, edge_wear:                 f32,
	bump_flat, streaks, streak_width:                        f32,
	bump_size, bump_height, grain_height, edge_radius:       f32,
	crack_spacing, crack_share, crack_width, crack_darkness: f32,
	foot_darkness, foot_height:                              f32,
}

BASALT_KIND :: 20

BASALT_DEFAULT :: Basalt_Params {
	pattern         = "basalt",
	stone_variation = 0.18,
	patch_variation = 0.3,
	patch_size      = 1.1,
	warm_cool       = 0.1,
	grain           = 0.2,
	grain_size      = 0.03,
	roughness       = 0.9,
	edge_wear       = 0.2,
	bump_flat       = 1,
	streaks         = 0,
	streak_width    = 0.1,
	bump_size       = 0.22,
	bump_height     = 0.02,
	grain_height    = 0.002,
	edge_radius     = 0.045,
	crack_spacing   = 0.6,
	crack_share     = 0.45,
	crack_width     = 0.006,
	crack_darkness  = 0.75,
	foot_darkness   = 0,
	foot_height     = 4,
}

Basalt :: struct {
	tone, grain, bump, crack, foot, marks: [4]f32,
}

basalt_pack :: proc(p: Basalt_Params) -> Basalt {
	return {
		tone = {p.stone_variation, p.patch_variation, p.patch_size, p.warm_cool},
		grain = {p.grain, p.grain_size, p.roughness, p.edge_wear},
		bump = {p.bump_size, p.bump_height, p.grain_height, p.edge_radius},
		crack = {p.crack_spacing, p.crack_share, p.crack_width, p.crack_darkness},
		foot = {p.foot_darkness, p.foot_height, 0, 0},
		marks = {p.bump_flat, p.streaks, p.streak_width, 0},
	}
}
