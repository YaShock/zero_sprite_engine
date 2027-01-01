// A meadow for any angle and height (2026-12-30): its numbers, as the shaders take them (nme/shaders/lib/meadow.slang)
package gen

import "core:encoding/json"

Meadow_Params :: struct {
	clump:             struct {
		apart:       f32,
		half_across: [2]f32,
		share:       f32,
	}, 	// m; share of places that have one
	tall:              struct {
		clump:            [2]f32,
		between, differs: f32,
	}, 	// m; blades of one clump among themselves (share)
	blade:             struct {
		wide, in_a_cell, cell, curved_to: f32,
	}, 	// m
	lies:              struct {
		across, over, outwards, own: f32,
	}, 	// it lies over in swirls so large (m); clumps open outwards; each blade its own way
	drifts:            struct {
		across, height, kinds_across, colour: f32,
	}, 	// m; how much height differs from place to place; kinds of grass; one clump's colour against the next
	light:             struct {
		sky_lost, passed_on, gloss: f32,
	}, 	// sky lost a metre down (e to the -x); how much of the sun goes on from blade to blade
	soft:              struct {
		across, keeps: f32,
	}, 	// its shadows: blurred so far (m), how dark (0: sharp and full)
	leave:             [2]f32, // m: from here on its own blades leave, here all are gone and only the pictures of them are left
	stalks, dry, dead: f32, // shares: stalks with seed heads, how dry, dead grass on the ground
	kinds:             [3]struct {
		green, through: [3]f32,
		wide, tall:     f32,
	},
	colours:           struct {
		dry, earth: [3]f32,
	},
}

Meadow_Block :: struct {
	// meadow.slang's Meadow
	clump, tall, blade, lay, drift, light, dry, earth: [4]f32,
	kinds:                                             [3][2][4]f32,
	near, far:                                         [4]f32, // the pictures from the sun: whoever draws them sets these
	ends:                                              [4]f32,
}

meadow_parse :: proc(data: []byte) -> (b: Meadow_Block, ok: bool) {
	p: Meadow_Params
	if json.unmarshal(data, &p, allocator = context.temp_allocator) != nil do return
	four :: proc(v: [3]f32, w: f32) -> [4]f32 {return {v.x, v.y, v.z, w}}
	b.clump = {p.clump.apart, p.clump.half_across[0], p.clump.half_across[1], p.clump.share}
	b.tall = {p.tall.clump[0], p.tall.clump[1], p.tall.between, p.tall.differs}
	b.blade = {p.blade.wide, p.blade.in_a_cell, p.blade.cell, p.blade.curved_to}
	b.lay = {p.lies.across, p.lies.over, p.lies.outwards, p.lies.own}
	b.drift = {p.drifts.across, p.drifts.height, p.drifts.kinds_across, p.drifts.colour}
	b.light = {p.light.sky_lost, p.light.passed_on, p.light.gloss, p.stalks}
	b.dry, b.earth = four(p.colours.dry, p.dry), four(p.colours.earth, p.dead)
	b.ends = {p.leave[0], p.leave[1], p.soft.across, p.soft.keeps if p.soft.across > 0 else 1}
	for k, i in p.kinds do b.kinds[i] = {four(k.green, k.wide), four(k.through, k.tall)}
	return b,
		p.clump.apart > 0.05 &&
		p.clump.half_across[1] > 0.02 &&
		p.clump.half_across[1] <= 1.05 * p.clump.apart &&
		p.blade.cell > 0.05 &&
		p.blade.in_a_cell >= 1 &&
		p.blade.in_a_cell <= 48 &&
		p.lies.across > 0.1 &&
		p.drifts.across > 0.1 &&
		p.drifts.kinds_across > 0.1
}
