// A thrown fireball's settings and flicker (fireball.glsl; ZSE's, rooms/projectiles.odin).
package effect

import "core:encoding/json"
import "core:math"

Fireball_Params :: struct {
	pattern:      string,
	radius:       f32, // m
	tail:         f32, // its tail's length from the ball's middle, in ball radii
	bright:       f32, // its light, in the display's white
	cooler:       f32, // its temperature (0 .. 1) lowered
	contrast:     f32, // how strongly that varies over the ball
	lift:         f32, // the least temperature its colours are taken at
	intensity_cd: f32, // its light on the scene
	light_colour: [3]f32, // (linear, its greatest 1)
	light_size:   f32, // m
	light_skip:   f32,
	flicker_hz:   f32, // random values a second
	dip:          f32, // heat lost at the deepest dip
	flare:        f32, // heat gained at the highest flare
	swell:        f32, // size gained or lost then
}

// fireball.glsl's Fireball
Fireball :: struct {
	tail, look, body, heat: [4]f32,
}

fireball_parse :: proc(data: []byte) -> (p: Fireball_Params, ok: bool) {
	if json.unmarshal(data, &p) != nil || p.pattern != "fireball" || p.radius <= 0 do return
	return p, max(p.light_colour.x, p.light_colour.y, p.light_colour.z) > 0
}

// Its size and heat (1: usual) at t: one smooth noise, squared with its sign kept: it mostly wavers a little, now
// and then dips hard or flares
fireball_flicker :: proc(t, seed: f32, p: Fireball_Params) -> (size, heat: f32) {
	hash :: proc(i: f32) -> f32 {
		h := math.sin(i * 127.1) * 43758.5453
		return h - math.floor(h)
	}
	x := (t + seed) * p.flicker_hz
	i := math.floor(x)
	u := x - i
	u = u * u * (3 - 2 * u)
	n := 2 * math.lerp(hash(i), hash(i + 1), u) - 1
	d := n * abs(n)
	return 1 + p.swell * d, 1 + (p.flare if d > 0 else p.dip) * d
}
