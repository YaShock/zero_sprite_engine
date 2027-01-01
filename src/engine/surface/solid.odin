// CPU side of char.glsl and rock.glsl (2026-12-20): their files' keys and their packing into the
// shaders' Char and Rock structs. Shared by ZSE and NME.
package surface

import "core:encoding/json"
import "core:math"

Char_Params :: struct {
	pattern:                                                                           string,
	cell_size, stretch, crack_width, crack_depth, crown:                               f32,
	char_albedo, ash_albedo, ash_share:                                                f32, // sRGB greys
	wood_albedo:                                                                       [3]f32, // sRGB
	wood_height, patch_size, roughness, ash_roughness, crack_darkness:                 f32,
	glow_color:                                                                        [3]f32, // sRGB, × glow_strength: the hottest's glow (linear radiance)
	glow_strength, glow_share, glow_height, glow_inner, block_glow, stretch_variation: f32,
}

Rock_Params :: struct {
	pattern:                                                string,
	lump_size, lump_height, fine_size, fine_height:         f32,
	brightness_variation, warm_cool, speckle, speckle_size: f32,
	roughness, dirt_height, dirt_darkness:                  f32,
}

// A surface file's pattern ("setts", "char", "rock", ...)
pattern_of :: proc(data: []byte) -> string {
	P :: struct {
		pattern: string,
	}
	p: P
	json.unmarshal(data, &p)
	return p.pattern
}

@(private)
srgb :: proc(c: f32) -> f32 {
	return c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
}

char_parse :: proc(data: []byte) -> (p: Char_Params, ok: bool) {
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be read before it is filled)
	return
}

rock_parse :: proc(data: []byte) -> (p: Rock_Params, ok: bool) {
	ok = json.unmarshal(data, &p) == nil // (not in the return: p would be read before it is filled)
	return
}

// The shader's Char, vec4 by vec4
char_pack :: proc(p: Char_Params) -> [6][4]f32 {
	w := [3]f32{srgb(p.wood_albedo.x), srgb(p.wood_albedo.y), srgb(p.wood_albedo.z)}
	return {
		{p.cell_size, p.stretch, p.crack_width, p.crack_depth},
		{srgb(p.char_albedo), srgb(p.ash_albedo), p.ash_share, p.wood_height},
		{w.x, w.y, w.z, p.patch_size},
		{p.roughness, p.ash_roughness, p.crack_darkness, p.crown},
		{
			srgb(p.glow_color.x) * p.glow_strength,
			srgb(p.glow_color.y) * p.glow_strength,
			srgb(p.glow_color.z) * p.glow_strength,
			p.glow_share,
		},
		{p.glow_height, p.glow_inner, p.block_glow, p.stretch_variation},
	}
}

// Its mean albedo (linear) as seen flat (GI's rays)
char_mean :: proc(p: Char_Params) -> [3]f32 {
	w := [3]f32{srgb(p.wood_albedo.x), srgb(p.wood_albedo.y), srgb(p.wood_albedo.z)}
	c := srgb(p.char_albedo)
	WOOD :: 0.15 // (the foot's share of a log)
	return (c * (1 - p.ash_share) + srgb(p.ash_albedo) * p.ash_share) * (1 - WOOD) + w * WOOD
}

rock_pack :: proc(p: Rock_Params) -> [3][4]f32 {
	return {
		{p.lump_size, p.lump_height, p.fine_size, p.fine_height},
		{p.brightness_variation, p.warm_cool, p.speckle, p.speckle_size},
		{p.roughness, p.dirt_height, p.dirt_darkness, 0},
	}
}
