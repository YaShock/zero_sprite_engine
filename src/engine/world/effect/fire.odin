// CPU side of fire.glsl: an effect's "fire" block (fire.json's keys), the numbers the published
// models give it (fire_physics), its packing into the shader's Fire with the soot's glow by temperature
// (Planck through the CIE observer). Shared library (E4, 2026-12-19; rebuilt from sources the same day).
package effect

import "core:encoding/json"
import "core:math"

Fire_Params :: struct {
	pattern:         string,
	flame_height:    f32, // m: L, the flames' mean height (50% of the time)
	diameter:        f32, // m: D, the hearth's
	spread:          f32, // σ: how far round L the flame comes and goes (in z/L; ours)
	puff:            f32, // the puffing's swell (in z/L; ours)
	puff_spacing:    f32, // its rings' spacing, × D (ours)
	eddy:            f32, // the largest eddy, × D (ours)
	stretch:         f32, // the eddies drawn out upwards (ours)
	edge:            f32, // the flame's edge (in z/L: antialiasing)
	steps:           int,
	intensity_cd:    f32, // the fire's light every way (cd, measured): the soot κ is fitted to it
	air_temperature: f32, // K
	base_height:     f32, // m: the flames' foot above the fire's place (the logs)
	light_skip:      f32, // m: shadow rays to its light stop this short (the logs round it)
	light_size:      f32, // m: its light's radius
}

FIRE_TABLE :: 24 // fire.glsl's: the glow table's temperatures, FIRE_T0 to FIRE_T1
FIRE_T0 :: 500
FIRE_T1 :: 1700

// fire.glsl's Fire
Fire :: struct {
	size, flow, eddy, heat: [4]f32,
	glow:                   [FIRE_TABLE][4]f32,
	scale:                  [4]f32,
}

fire_parse :: proc(data: []byte) -> (p: Fire_Params, ok: bool) {
	if json.unmarshal(data, &p) != nil || p.pattern != "fire" do return
	p.steps = max(p.steps, 4)
	p.diameter = max(p.diameter, 0.01)
	p.flame_height = max(p.flame_height, 0.01)
	p.spread = max(p.spread, 0.02)
	p.puff_spacing = max(p.puff_spacing, 0.1)
	p.eddy = max(p.eddy, 0.01)
	p.stretch = max(p.stretch, 0.1)
	if p.air_temperature <= 0 do p.air_temperature = 293
	return p, true
}

// What the published models give the fire (fire.glsl's sources)
Fire_Physics :: struct {
	q_kw, q04: f32, // heat release (kW, Heskestad solved for it), Q^0.4
	rise:      f32, // m/s (McCaffrey)
	puff_hz:   f32, // (Cetegen & Ahmed)
}

fire_physics :: proc(p: Fire_Params) -> (ph: Fire_Physics) {
	ph.q04 = (p.flame_height + 1.02 * p.diameter) / 0.235
	ph.q_kw = math.pow(ph.q04, 2.5)
	ph.rise = 1.93 * math.pow(ph.q_kw, 0.2)
	ph.puff_hz = 1.5 / math.sqrt(p.diameter)
	return
}

// Soot's glow at temperature t (K): linear sRGB, cd/m² (its luminance the y), per its emissivity at
// 550 nm. Planck's B_λ times κ_λ/κ = (550/λ)^1.39, 380-780 nm, through the CIE 1931 observer
// (Wyman, Sloan & Shirley 2013's multi-lobe fit), 683 lm/W; to sRGB by IEC 61966-2-1's matrix
// (slope: that power; 0 a grey body: sparks.odin's char)
fire_soot_glow :: proc(t: f32, slope: f64 = 1.39) -> [3]f32 {
	g :: proc(x, mu, s1, s2: f64) -> f64 {
		s := s1 if x < mu else s2
		d := (x - mu) / s
		return math.exp(-0.5 * d * d)
	}
	C1 :: 1.191042972e-16 // 2hc² (W m²/sr)
	C2 :: 1.438776877e-2 // hc/k (m K)
	xyz: [3]f64
	for l := 380.0; l <= 780.0; l += 5 {
		lm := l * 1e-9
		b := C1 / (lm * lm * lm * lm * lm) / (math.exp(C2 / (lm * f64(t))) - 1) * 5e-9 // W/m²/sr in the 5 nm
		b *= math.pow(550 / l, slope)
		xyz.x +=
			b *
			(1.056 * g(l, 599.8, 37.9, 31.0) +
					0.362 * g(l, 442.0, 16.0, 26.7) -
					0.065 * g(l, 501.1, 20.4, 26.2))
		xyz.y += b * (0.821 * g(l, 568.8, 46.9, 40.5) + 0.286 * g(l, 530.9, 16.3, 31.1))
		xyz.z += b * (1.217 * g(l, 437.0, 11.8, 36.0) + 0.681 * g(l, 459.0, 26.0, 13.8))
	}
	xyz *= 683
	return {
		f32(max(3.2406 * xyz.x - 1.5372 * xyz.y - 0.4986 * xyz.z, 0)),
		f32(max(-0.9689 * xyz.x + 1.8758 * xyz.y + 0.0415 * xyz.z, 0)),
		f32(max(0.0557 * xyz.x - 0.2040 * xyz.y + 1.0570 * xyz.z, 0)),
	}
}

// The shader's block: kappa the soot's (1/m), scale the glow's (1: the physics); lux_per_unit: cd/m²
// a unit of the engine's radiance
fire_pack :: proc(p: Fire_Params, kappa: f32, lux_per_unit: f32, scale: f32 = 1) -> (f: Fire) {
	ph := fire_physics(p)
	f.size = {p.flame_height, 0.5 * p.diameter, p.spread, f32(p.steps)}
	f.flow = {ph.rise, ph.puff_hz, p.puff, p.puff_spacing * p.diameter}
	f.eddy = {1 / (p.eddy * p.diameter), p.stretch, max(p.edge, 1e-3), kappa}
	step := f32(FIRE_T1 - FIRE_T0) / (FIRE_TABLE - 1)
	f.heat = {ph.q04, p.air_temperature, FIRE_T0, 1 / step}
	for i in 0 ..< FIRE_TABLE {
		c := fire_soot_glow(FIRE_T0 + step * f32(i)) / lux_per_unit
		f.glow[i] = {c.x, c.y, c.z, 0}
	}
	f.scale = {scale, 0, 0, 0}
	return
}
