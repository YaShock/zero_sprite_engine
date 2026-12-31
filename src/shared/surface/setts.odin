// CPU side of setts.glsl: a material's "setts" block (setts.json's keys) and its packing into
// the shader's Setts struct. Shared by ZSE and NME.
package surface

import "core:encoding/json"
import "core:math"

Setts_Params :: struct {
	pattern:           string,
	sett_length:       f32,
	row_depth:         f32,
	length_jitter:     f32,
	angle:             f32, // degrees
	joint_width:       f32,
	joint_jitter:      f32,
	edge_width:        f32,
	edge_drop:         f32,
	crown:             f32,
	tilt:              f32,
	relief:            f32,
	grain_height:      f32,
	brightness:        f32,
	warmth:            f32,
	joint_darkness:    f32,
	mottle:            f32,
	roughness:         f32,
	joint_roughness:   f32,
	worn_roughness:    f32,
	wear:              f32,
	grain_size:        f32,
	mottle_size:       f32,
	corner:            f32,
	wobble:            f32,
	wobble_size:       f32,
	undulation:        f32,
	undulation_size:   f32,
	row_wander:        f32,
	row_wander_length: f32,
	turn:              f32, // degrees
	edge_steepness:    f32,
	pit_depth:         f32,
	pit_size:          f32,
	edge_darkness:     f32,
	gravel_size:       f32,
	gravel_height:     f32,
	gravel_speckle:    f32,
	dirt_fill:         f32,
	dirt_lump_size:    f32,
	dirt_lumps:        f32,
	dirt_variation:    f32,
	pebble_size:       f32,
	pebble_height:     f32,
	pebble_brightness: f32,
	dirt_colour:       [3]f32, // sRGB; all 0: the stone's colour × joint_darkness
	albedo:            [3]f32, // the stones' // sRGB; the material's own colour (all 0: the scene material's)
}

// setts.glsl's Setts
Setts :: struct {
	size,
	joint,
	shape,
	colour,
	rough,
	detail,
	wobble,
	rows,
	pits,
	gravel,
	dirt,
	pebble,
	dirt_colour,
	far: [4]f32,
}

SETTS_DEFAULT :: Setts_Params {
	pattern           = "setts",
	sett_length       = 0.14,
	row_depth         = 0.11,
	length_jitter     = 0.5,
	joint_width       = 0.012,
	joint_jitter      = 0.004,
	edge_width        = 0.02,
	edge_drop         = 0.004,
	crown             = 0.003,
	tilt              = 0.02,
	relief            = 1,
	grain_height      = 0.0006,
	brightness        = 0.18,
	warmth            = 0.05,
	joint_darkness    = 0.45,
	mottle            = 0.1,
	roughness         = 0.85,
	joint_roughness   = 0.95,
	worn_roughness    = 0.6,
	wear              = 0.5,
	grain_size        = 0.006,
	mottle_size       = 0.25,
	corner            = 0.35,
	wobble            = 0.003,
	wobble_size       = 0.03,
	undulation        = 0.0015,
	undulation_size   = 0.05,
	row_wander        = 0,
	row_wander_length = 1,
	turn              = 0,
	edge_steepness    = 2,
	pit_depth         = 0,
	pit_size          = 0.012,
	edge_darkness     = 1,
	gravel_size       = 0.005,
	gravel_height     = 0,
	gravel_speckle    = 0,
	dirt_fill         = 0,
	dirt_lump_size    = 0.03,
	dirt_lumps        = 0,
	dirt_variation    = 0,
	pebble_size       = 0.008,
	pebble_height     = 0,
	pebble_brightness = 0,
}

// A "setts" block (JSON); keys left out keep SETTS_DEFAULT's values
setts_parse :: proc(data: []byte) -> (p: Setts_Params, ok: bool) {
	p = SETTS_DEFAULT
	return p, json.unmarshal(data, &p) == nil
}

dirt_colour :: proc(p: Setts_Params) -> [4]f32 {
	if p.dirt_colour == {} do return {}
	c := p.dirt_colour
	for &v in c do v = v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) // sRGB to linear
	return {c.x, c.y, c.z, 1}
}

// How much of the surface is bare stone (the setts' nominal size less joints and dirt up their edges)
setts_area :: proc(p: Setts_Params) -> f32 {
	hx := max(p.sett_length - p.joint_width - 0.5 * p.joint_jitter, 0.01) / 2
	hy := max(p.row_depth - p.joint_width - 0.5 * p.joint_jitter, 0.01) / 2
	area := 4 * hx * hy / (p.sett_length * p.row_depth)
	band := min(1, (hx + hy) * p.edge_width / (hx * hy))
	return area * (1 - 0.5 * band * clamp(p.dirt_fill, 0, 1.5))
}

// The surface's mean albedo (linear) seen from afar, as setts.glsl fades to it: stone (base,
// linear) and dirt by area
setts_mean :: proc(p: Setts_Params, base: [3]f32) -> [3]f32 {
	d := dirt_colour(p)
	dirt := d.xyz if d.w > 0 else base * p.joint_darkness
	return dirt + (base - dirt) * setts_area(p)
}

// Its mean roughness, the same way
setts_mean_roughness :: proc(p: Setts_Params) -> f32 {
	stone := p.roughness + (p.worn_roughness - p.roughness) * 0.5 * p.wear
	return p.joint_roughness + (stone - p.joint_roughness) * setts_area(p)
}

// The shader's block for the stones' albedo base (linear)
setts_pack :: proc(p: Setts_Params, base: [3]f32) -> Setts {
	m := setts_mean(p, base)
	return {
		far = {m.x, m.y, m.z, setts_mean_roughness(p)},
		size = {
			p.sett_length,
			p.row_depth,
			clamp(p.length_jitter, 0, 0.9),
			p.angle * math.RAD_PER_DEG,
		},
		joint = {p.joint_width, p.joint_jitter, p.edge_width, p.edge_drop},
		shape = {p.crown, p.tilt, p.relief, p.grain_height},
		colour = {p.brightness, p.warmth, p.joint_darkness, p.mottle},
		rough = {p.roughness, p.joint_roughness, p.worn_roughness, p.wear},
		detail = {max(p.grain_size, 1e-4), max(p.mottle_size, 1e-3), clamp(p.corner, 0, 1), 0},
		wobble = {p.wobble, max(p.wobble_size, 1e-3), p.undulation, max(p.undulation_size, 1e-3)},
		rows = {
			p.row_wander,
			max(p.row_wander_length, 1e-2),
			p.turn * math.RAD_PER_DEG,
			clamp(p.edge_steepness, 1, 4),
		},
		pits = {p.pit_depth, max(p.pit_size, 1e-3), p.edge_darkness, 0},
		gravel = {max(p.gravel_size, 1e-3), p.gravel_height, p.gravel_speckle, 0},
		dirt = {
			clamp(p.dirt_fill, 0, 1.5),
			max(p.dirt_lump_size, 1e-3),
			p.dirt_lumps,
			max(p.pebble_size, 1e-3),
		},
		pebble = {p.pebble_height, p.pebble_brightness, p.dirt_variation, 0},
		dirt_colour = dirt_colour(p),
	}
}
