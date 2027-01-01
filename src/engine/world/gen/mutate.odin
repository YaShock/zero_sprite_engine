package gen

// Mutation (M4, docs/PROCEDURAL_OBJECTS.md): a house varied within the ranges its parameters
// declare (House_Params.mutation), from a seed, and the checks a variant must pass.
//
// The footprint scales about its middle, so volumes that touch keep touching; every piece is
// kept in a frame of the walls, gable, roof or an anchor (house.odin), so it follows them.

import sh "../shape"
import "core:fmt"
import "core:math"

// The values a mutation chose, for reports
House_Variant :: struct {
	width, depth, storey, jetty, pitch, eaves: f32,
}

// p varied by seed; amount scales every range towards no change (0: p itself, 1: the declared
// ranges). Volumes and materials are new (allocator); openings, anchors and pieces are p's.
house_mutate :: proc(
	p: House_Params,
	seed: u32,
	amount: f32,
	allocator := context.allocator,
) -> (
	out: House_Params,
	chose: House_Variant,
) {
	p := p
	if p.source != nil do p = house_choose(p.source, seed, amount > 0, allocator) // (and its variant, 2026-12-25: house_recipes.odin)
	k: u32
	rnd :: proc(seed: u32, k: ^u32) -> f32 {
		k^ += 1
		return f32(sh.pcg(sh.pcg(seed) ~ (k^ * 0x9e3779b9))) / 4294967296.0
	}
	scale :: proc(r: [2]f32, x, amount: f32) -> f32 {
		if r == {} do return 1
		return 1 + (r[0] + x * (r[1] - r[0]) - 1) * amount
	}
	m := p.mutation
	chose.width = scale(m.width, rnd(seed, &k), amount)
	chose.depth = scale(m.depth, rnd(seed, &k), amount)
	chose.storey = scale(m.storey, rnd(seed, &k), amount)
	chose.jetty = scale(m.jetty, rnd(seed, &k), amount)
	chose.pitch = (m.pitch[0] + rnd(seed, &k) * (m.pitch[1] - m.pitch[0])) * amount
	chose.eaves = scale(m.eaves, rnd(seed, &k), amount)

	out = p
	materials := make([dynamic]string, allocator)
	append(&materials, ..p.materials)
	material_of :: proc(materials: ^[dynamic]string, name: string) -> int {
		for n, i in materials do if n == name do return i
		append(materials, name)
		return len(materials) - 1
	}
	lo := [2]f32{math.F32_MAX, math.F32_MAX}
	hi := -lo
	for v in p.volumes {
		lo = {min(lo.x, v.x[0]), min(lo.y, v.z[0])}
		hi = {max(hi.x, v.x[1]), max(hi.y, v.z[1])}
	}
	mid := (lo + hi) / 2
	upper := -1
	if len(m.upper) > 0 && amount > 0 {
		upper = material_of(
			&materials,
			m.upper[int(rnd(seed, &k) * f32(len(m.upper))) % len(m.upper)],
		)
	}
	out.volumes = make([]House_Volume, len(p.volumes), allocator)
	for v, i in p.volumes {
		w := v
		w.x = mid.x + (v.x - mid.x) * chose.width
		w.z = mid.y + (v.z - mid.y) * chose.depth
		w.pitch += chose.pitch
		w.roof.pitch += chose.pitch
		w.roof.eaves *= chose.eaves
		w.roof.ends *= chose.eaves
		w.storeys = make([]House_Storey, len(v.storeys), allocator)
		ground := -1
		if len(m.ground) > 0 && amount > 0 {
			ground = material_of(
				&materials,
				m.ground[int(rnd(seed, &k) * f32(len(m.ground))) % len(m.ground)],
			)
		}
		for s, j in v.storeys {
			t := s
			t.height *= chose.storey
			t.out *= chose.jetty
			if j == 0 && ground >= 0 do t.material = ground
			if j > 0 && upper >= 0 do t.material = upper
			w.storeys[j] = t
		}
		out.volumes[i] = w
	}
	out.materials = materials[:]
	house_expand(&out, allocator)
	return
}

// What is wrong with a house: sizes, heights and pitches a house can't have, and objects on
// anchors reaching into rooms (more of their corners inside a storey's rooms than base's had:
// pass base = p for the house itself)
house_check :: proc(
	p, base: House_Params,
	allocator := context.temp_allocator,
) -> [dynamic]string {
	bad := make([dynamic]string, allocator)
	for v, i in p.volumes {
		if v.x[1] - v.x[0] < 2 || v.z[1] - v.z[0] < 2 {
			append(&bad, fmt.aprintf("volume %d: footprint under 2 m", i, allocator = allocator))
		}
		if v.pitch < 15 || v.pitch > 65 || v.roof.pitch < 15 || v.roof.pitch > 65 {
			append(
				&bad,
				fmt.aprintf(
					"volume %d: pitch %.1f / roof %.1f out of 15..65",
					i,
					v.pitch,
					v.roof.pitch,
					allocator = allocator,
				),
			)
		}
		if v.roof.eaves < 0 || v.roof.ends[0] < 0 || v.roof.ends[1] < 0 {
			append(
				&bad,
				fmt.aprintf("volume %d: roof shorter than its walls", i, allocator = allocator),
			)
		}
		for s, j in v.storeys {
			if s.height < 1.9 || s.height > 5 {
				append(
					&bad,
					fmt.aprintf(
						"volume %d storey %d: height %.2f out of 1.9..5",
						i,
						j,
						s.height,
						allocator = allocator,
					),
				)
			}
		}
	}
	a, b := anchor_corners_inside(p), anchor_corners_inside(base)
	for n, i in a {
		if n > b[i] + 2 {
			append(
				&bad,
				fmt.aprintf(
					"anchor %s: %d corners inside rooms (the house's own: %d)",
					p.anchors[i].name,
					n,
					b[i],
					allocator = allocator,
				),
			)
		}
	}
	return bad
}

// Per anchor, how many corners of its pieces lie inside a storey's rooms (its box less the walls)
anchor_corners_inside :: proc(p: House_Params) -> []int {
	out := make([]int, len(p.anchors), context.temp_allocator)
	for pc in p.pieces {
		if pc.anchor == 0 do continue
		fr := house_piece_frame(p, pc)
		for c in pc.corners {
			q := fr.o + fr.axes[0] * c.x + fr.axes[1] * c.y + fr.axes[2] * c.z
			inside: for v in p.volumes {
				for b in storey_boxes(v) {
					m := p.wall + 0.05
					if q.x > b.lo.x + m &&
					   q.x < b.hi.x - m &&
					   q.z > b.lo.z + m &&
					   q.z < b.hi.z - m &&
					   q.y > b.lo.y + 0.05 &&
					   q.y < b.hi.y - 0.05 {
						out[pc.anchor - 1] += 1
						break inside
					}
				}
			}
		}
	}
	return out
}
