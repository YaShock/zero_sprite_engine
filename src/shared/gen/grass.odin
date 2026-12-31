// Meadow grass (2026-12-29): its numbers, as the shaders take them (nme/shaders/lib/grass.slang). The blades themselves are worked out on the
// card each frame, by rule: nothing of them is kept
package gen

import "core:encoding/json"

Grass_Params :: struct {
	blade:   struct {
		tall: [2]f32,
		wide: f32,
		lean: [2]f32,
	}, 	// m; lean: how far its tip goes aside, in its own lengths
	place:   struct {
		step:           f32,
		blades:         f32,
		full_to, thins: f32,
	}, 	// m a cell, blades in it, all of them up to so far (m), then fewer by distance to this power
	clump:   struct {
		size, height, together, colour: f32,
	}, 	// m; how much they differ in height, lean one way, differ in colour
	ends:    struct {
		high, spread, least, curved_to: f32,
	}, 	// pixels high where a cell ends, some so much earlier (share); a blade's least width (pixels); m
	tufts:   struct {
		size, contrast, sides, ruffles: f32,
	}, 	// the meadow's top further off: the finest (m), light against dark, the sunny sides', the ruffles' share of it
	light:   struct {
		sun_lost, hides, sky_lost, low: f32,
	}, 	// over the grass's height straight down: of the sun, of what is seen, of the sky (e to the -x); how high its thick low part stands (share), which the ground shows
	stalks:  f32, // share of them: taller, thin, dry
	dry:     f32, // how dry the driest patches are
	colours: struct {
		green, through, dry, earth: [3]f32,
	},
}

Grass_Block :: struct {
	// grass.slang's Grass
	green, through, dry, earth, blade, place, clump, ends, tufts, light: [4]f32,
}

grass_parse :: proc(data: []byte) -> (b: Grass_Block, ok: bool) {
	p: Grass_Params
	if json.unmarshal(data, &p, allocator = context.temp_allocator) != nil do return
	four :: proc(v: [3]f32, w: f32) -> [4]f32 {return {v.x, v.y, v.z, w}}
	c := p.colours
	b.green, b.through, b.dry, b.earth =
		four(
			c.green,
			0.42 *
			p.place.blades /
			(p.place.step * p.place.step) *
			p.blade.wide *
			0.5 *
			(p.blade.tall[0] + p.blade.tall[1]),
		),
		four(c.through, p.stalks),
		four(c.dry, p.dry),
		four(c.earth, p.light.low)
	b.blade = {p.blade.tall[0], p.blade.tall[1], p.blade.wide, p.blade.lean[0]}
	b.place = {p.place.step, p.place.blades, p.place.full_to, p.place.thins}
	b.clump = {p.clump.size, p.clump.height, p.clump.together, p.clump.colour}
	b.ends = {p.ends.high, p.ends.spread, p.ends.least, p.ends.curved_to}
	b.tufts = {p.tufts.size, p.tufts.contrast, p.tufts.sides, p.tufts.ruffles}
	b.light = {p.light.sun_lost, p.light.hides, p.light.sky_lost, p.blade.lean[1]}
	return b,
		p.place.step > 0.02 &&
		p.place.blades >= 1 &&
		p.place.blades <= 32 &&
		p.blade.tall[1] > 0.01 &&
		p.clump.size > 0.05 &&
		p.ends.high > 1 &&
		p.tufts.size > 0.02
}

// The tufts' field as a picture (grass.slang's grass_form, the same numbers): GRASS_TILE points a side, its last row and column the first again. A byte each:
// the height, how it rises a cell to the right, down (over 3, from the middle)
GRASS_TILE :: 257

grass_tile :: proc(out: []u32) {
	lot :: proc(x, y: int) -> f32 {
		h := (u32(x & 63) * 0x9E3779B1) ~ (u32(y & 63) * 0x85EBCA77)
		h ~= h >> 15; h *= 0x2C1B3C6D; h ~= h >> 12
		return f32(h >> 8) / 16777216
	}
	for j in 0 ..< GRASS_TILE do for i in 0 ..< GRASS_TILE {
		x, y := i / 4, j / 4
		f := [2]f32{f32(i & 3), f32(j & 3)} / 4
		u, du := f * f * (3 - 2 * f), 6 * f * (1 - f)
		p := lot(x, y); q := lot(x + 1, y) - p; r := lot(x, y + 1) - p; s := lot(x + 1, y + 1) - p - q - r
		v := [3]f32{p + q * u.x + r * u.y + s * u.x * u.y, du.x * (q + s * u.y) / 3 + 0.5, du.y * (r + s * u.x) / 3 + 0.5}
		out[j * GRASS_TILE + i] = u32(v.x * 255 + 0.5) | u32(v.y * 255 + 0.5) << 8 | u32(v.z * 255 + 0.5) << 16
	}
}
