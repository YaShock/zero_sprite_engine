// CPU side of land.glsl: land.json's keys and their packing into the shader's Land_Surface (2026-12-27)
package surface

import "core:encoding/json"

Land_Params :: struct {
	grass_damp, grass_dry, earth, rock, snow:                     [3]f32,
	roughness:                                                    f32,
	grass_bump, earth_bump, rock_bump, snow_bump:                 f32,
	earth_slope, rock_slope, edge, patches_move:                  f32,
	snow_height, snow_over, snow_shed, snow_patches:              f32,
	damp_depth, damp_earth, snow_hollows, snow_slopes, snow_high: f32,
	patch_sizes, patch_brightness:                                [4]f32,
	near_size, near_brightness, near_bump:                        f32,
	bed_thickness, bed_brightness, bed_wander, crease_dark:       f32,
}

// The shader's struct, vec4 by vec4
Land_Surface :: struct {
	lush, dry, earth, rock, snow, near, steep, high, damp, size, vary, beds: [4]f32,
}

land_parse :: proc(data: []byte) -> (p: Land_Params, ok: bool) {
	ok = json.unmarshal(data, &p) == nil
	return
}

land_pack :: proc(p: Land_Params) -> Land_Surface {
	v :: proc(c: [3]f32, w: f32) -> [4]f32 {return {c.x, c.y, c.z, w}}
	return {
		lush = v(p.grass_damp, p.roughness),
		dry = v(p.grass_dry, p.grass_bump),
		earth = v(p.earth, p.earth_bump),
		rock = v(p.rock, p.rock_bump),
		snow = v(p.snow, p.snow_bump),
		near = {p.near_size, p.near_brightness, p.near_bump, p.snow_high},
		steep = {p.earth_slope, p.rock_slope, p.edge, p.patches_move},
		high = {p.snow_height, p.snow_over, p.snow_shed, p.snow_patches},
		damp = {p.damp_depth, p.damp_earth, p.snow_hollows, p.snow_slopes},
		size = p.patch_sizes,
		vary = p.patch_brightness,
		beds = {p.bed_thickness, p.bed_brightness, p.bed_wander, p.crease_dark},
	}
}
