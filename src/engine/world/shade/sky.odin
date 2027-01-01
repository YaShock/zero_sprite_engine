package shade

// The sky and lights' values shared by ZSE and NME (moved here from ZSE's courtyard demo on
// 2026-12-11): Godot's procedural sky, its parameters for shade.glsl's godot_sky, and its light
// as the 9 coefficients pbr_sh reads.

import "core:math"
import "core:math/linalg"

Vec3 :: [3]f32

SH_VALUES :: 9 * 4 // the sky's light: 9 coefficients, rgb + 1 each

// Godot's ProceduralSkyMaterial at its defaults (Godot's settings report lists them): colours
// in sRGB; the shader gets 0.6 / curve for the sky and ground, 1.6 / curve^1.4 for the sun
SKY_TOP :: Vec3{0.385, 0.454, 0.55}
SKY_HORIZON :: Vec3{0.6463, 0.6558, 0.6708}
GROUND_BOTTOM :: Vec3{0.2, 0.169, 0.133}
GROUND_HORIZON :: Vec3{0.6463, 0.6558, 0.6708}
SKY_CURVE :: 0.15
GROUND_CURVE :: 0.02
SUN_ANGLE_MAX :: 30.0 // degrees: the halo's edge
SUN_CURVE :: 0.15
SUN_SIZE :: 0.0 // the DirectionalLight3D's angular distance (degrees): no disc
LIGHT_SPECULAR :: 1.0 // the DirectionalLight3D's light_specular
METALLIC_SPECULAR :: 0.5 // StandardMaterial3D's metallic_specular

Sky :: struct {
	top, horizon, ground_bottom, ground_horizon, sun, halo: [4]f32,
}

srgb_to_linear :: proc(c: f32) -> f32 {
	return c / 12.92 if c < 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
}

linear :: proc(c: Vec3) -> Vec3 {
	return {srgb_to_linear(c.x), srgb_to_linear(c.y), srgb_to_linear(c.z)}
}

// The parameters of courtyard.glsl's godot_sky for this sun (radiance: colour × energy)
godot_sky_params :: proc(to_sun, sun: Vec3) -> Sky {
	t, h, gb, gh :=
		linear(SKY_TOP), linear(SKY_HORIZON), linear(GROUND_BOTTOM), linear(GROUND_HORIZON)
	return Sky {
		top = {t.x, t.y, t.z, 0.6 / SKY_CURVE},
		horizon = {h.x, h.y, h.z, 1.6 / math.pow(f32(SUN_CURVE), 1.4)},
		ground_bottom = {gb.x, gb.y, gb.z, 0.6 / GROUND_CURVE},
		ground_horizon = {gh.x, gh.y, gh.z, 0},
		sun = {to_sun.x, to_sun.y, to_sun.z, math.cos(f32(SUN_SIZE) * math.RAD_PER_DEG)},
		halo = {sun.x, sun.y, sun.z, math.cos(f32(SUN_ANGLE_MAX) * math.RAD_PER_DEG)},
	}
}

// godot_sky on the CPU (as courtyard.glsl)
sky_radiance :: proc(k: Sky, d: Vec3) -> Vec3 {
	v := clamp(d.y, -1, 1)
	if v < 0 {
		f := clamp(math.pow(1 + v, k.ground_bottom.w), 0, 1)
		return k.ground_bottom.xyz + (k.ground_horizon.xyz - k.ground_bottom.xyz) * f
	}
	sky := k.top.xyz + (k.horizon.xyz - k.top.xyz) * clamp(math.pow(1 - v, k.top.w), 0, 1)
	s := linalg.dot(k.sun.xyz, d)
	if s > k.sun.w {
		sky = k.halo.xyz
	} else if s > k.halo.w {
		c2 := (k.sun.w - s) / (k.sun.w - k.halo.w)
		sky += (k.halo.xyz - sky) * clamp(math.pow(1 - c2, k.horizon.w), 0, 1)
	}
	return sky
}

// The sky's light as pbr_sh reads it: its radiance projected on 9 spherical harmonics, each
// band convolved with the cosine and divided by π (1, 2/3, 1/4)
sky_sh :: proc(k: Sky) -> [SH_VALUES]f32 {
	N_THETA :: 256
	N_PHI :: 512
	acc: [9]Vec3
	for i in 0 ..< N_THETA {
		theta := (f32(i) + 0.5) / N_THETA * math.PI
		st, ct := math.sin(theta), math.cos(theta)
		dw := st * (math.PI / N_THETA) * (2 * math.PI / N_PHI)
		for j in 0 ..< N_PHI {
			phi := (f32(j) + 0.5) / N_PHI * 2 * math.PI
			d := Vec3{st * math.cos(phi), ct, st * math.sin(phi)}
			l := sky_radiance(k, d) * dw
			x, y, z := d.x, d.y, d.z
			basis := [9]f32 {
				0.282095,
				0.488603 * y,
				0.488603 * z,
				0.488603 * x,
				1.092548 * x * y,
				1.092548 * y * z,
				0.315392 * (3 * z * z - 1),
				1.092548 * x * z,
				0.546274 * (x * x - y * y),
			}
			for b, n in basis {
				acc[n] += l * b
			}
		}
	}
	band := [9]f32{1, 2.0 / 3, 2.0 / 3, 2.0 / 3, 0.25, 0.25, 0.25, 0.25, 0.25}
	out: [SH_VALUES]f32
	for n in 0 ..< 9 {
		c := acc[n] * band[n]
		out[n * 4], out[n * 4 + 1], out[n * 4 + 2] = c.x, c.y, c.z
	}
	return out
}
