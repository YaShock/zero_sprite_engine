// Sounds from formulas (2026-12-31; the user: "a sound shader"): no recordings. A sound is a few numbers in a JSON file and a
// procedure that fills stereo frames from what the game says just then. No device and no files here (nme/src/engine/sound.odin plays).
// Found by ear in SuperCollider first (nme/tools/sound), then written anew here from the usual formulas.
// This file: the building blocks.
package sound

import "core:math"

RATE :: 48000
Frame :: [2]f32 // left, right

Rand :: distinct u32
// -1 .. 1
noise :: proc(r: ^Rand) -> f32 {
	x := u32(r^)
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	r^ = Rand(x)
	return f32(i32(x)) / 2147483648
}
between :: proc(r: ^Rand, a, b: f32) -> f32 {return a + (b - a) * (noise(r) * 0.5 + 0.5)}

// Pink noise (as loud in every octave): white through a few slopes (Paul Kellet's numbers)
Pink :: struct {
	b: [7]f32,
}
pink :: proc(p: ^Pink, r: ^Rand) -> f32 {
	w := noise(r)
	p.b[0] = 0.99886 * p.b[0] + w * 0.0555179
	p.b[1] = 0.99332 * p.b[1] + w * 0.0750759
	p.b[2] = 0.96900 * p.b[2] + w * 0.1538520
	p.b[3] = 0.86650 * p.b[3] + w * 0.3104856
	p.b[4] = 0.55000 * p.b[4] + w * 0.5329522
	p.b[5] = -0.7616 * p.b[5] - w * 0.0168980
	sum := p.b[0] + p.b[1] + p.b[2] + p.b[3] + p.b[4] + p.b[5] + p.b[6] + w * 0.5362
	p.b[6] = w * 0.115926
	return sum * 0.11
}

// Lets through what is under (low) or over (high) `hz`, 12 dB an octave (Butterworth)
Slope :: struct {
	b0, b1, b2, a1, a2: f32,
}
low_pass :: proc(hz: f32) -> Slope {return slope(hz, false)}
high_pass :: proc(hz: f32) -> Slope {return slope(hz, true)}
@(private)
slope :: proc(hz: f32, high: bool) -> Slope {
	w := math.TAU * clamp(hz, 5, RATE * 0.45) / RATE
	c, q := math.cos(w), math.sin(w) * math.SQRT_TWO / 2
	k := (1 + c if high else 1 - c) / (1 + q)
	return {k / 2, -k if high else k, k / 2, -2 * c / (1 + q), (1 - q) / (1 + q)}
}
Memory :: [2]f32
pass :: proc(s: Slope, m: ^Memory, x: f32) -> f32 {
	y := s.b0 * x + m[0]
	m[0] = s.b1 * x - s.a1 * y + m[1]
	m[1] = s.b2 * x - s.a2 * y
	return y
}

// Goes after `to`, most of the way in `seconds`: for steps of `n` frames
follow :: proc(now: ^f32, to, seconds: f32, n: int) {now^ +=
		(to - now^) * (1 - math.exp(-f32(n) / (RATE * max(seconds, 1e-4))))}

// Wanders between -1 and 1, a new aim `rate` times a second
Wander :: struct {
	from, to, at: f32,
}
wander :: proc(s: ^Wander, r: ^Rand, rate: f32, n: int) -> f32 {
	s.at += rate * f32(n) / RATE
	if s.at >= 1 do s.from, s.to, s.at = s.to, noise(r), math.mod(s.at, 1)
	return s.from + (s.to - s.from) * s.at * s.at * (3 - 2 * s.at)
}
