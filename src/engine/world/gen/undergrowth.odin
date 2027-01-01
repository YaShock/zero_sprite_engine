// What grows under the trees (2026-12-28; nme/FOREST.md, stage 5): bushes and ferns, from the same numbers as a pine (pine.odin) and given back
// as one, so whoever draws trees draws them too. A recipe with `stems` grows here: stems from one foot, each with twigs along it; with `frond`
// too, each stem is a fern's leaf: four flat pieces one after another, each leaning further over. (Young trees are pines with a recipe of their own.)
package gen

import "core:math"
import "core:math/linalg"
import "core:math/rand"

@(private)
bush_grow :: proc(p: Pine_Params, which: int) -> (t: Pine) {
	state := rand.create(p.seed * 1000 + u64(which))
	context.random_generator = rand.default_random_generator(&state)
	between :: proc(a, b: f32) -> f32 {return math.lerp(a, b, rand.float32())}
	give :: proc(x: f32) -> f32 {return 2 * x * (rand.float32() - 0.5)}
	over :: proc(d: [3]f32, by: f32) -> [3]f32 { 	// bent towards the ground
		flat := max(linalg.length([2]f32{d.x, d.z}), 1e-4)
		e := max(math.atan2(d.y, flat) - by, -1.1)
		return {d.x / flat * math.cos(e), math.sin(e), d.z / flat * math.cos(e)}
	}
	twig :: proc(t: ^Pine, at, along: [3]f32, roll: f32, kind: int, shade: f32) {
		a := linalg.normalize(along)
		side := linalg.normalize(linalg.cross(a, [3]f32{0, 1, 0} + {0.013, 0, 0.021}))
		face := linalg.cross(side, a)
		append(
			&t.twigs,
			Pine_Twig {
				at = at,
				along = a,
				face = face * math.cos(roll) + side * math.sin(roll),
				kind = kind,
				shade = shade,
			},
		)
	}
	t.tall = math.lerp(
		p.tall[0],
		p.tall[1],
		(f32(which) + rand.float32()) / f32(max(p.differing, 1)),
	)
	n := p.stems.count[0] + rand.int_max(p.stems.count[1] - p.stems.count[0] + 1)
	first := between(0, math.TAU)
	for k in 0 ..< n {
		a := first + math.TAU * f32(k) * 0.381966 + give(0.3) // (a turn by the golden angle: no two over each other)
		inner := (f32(k) + 0.5) / f32(n) // the first stand up, the last lean out
		lean := math.to_radians(math.lerp(p.stems.lean[0], p.stems.lean[1], inner) + give(6))
		d := [3]f32{math.sin(lean) * math.cos(a), math.cos(lean), math.sin(lean) * math.sin(a)}
		x := [3]f32{math.cos(a), 0, math.sin(a)} * p.stems.apart * math.sqrt(inner) - {0, 0.02, 0}
		own := give(1)
		if p.frond.long > 0 {
			long := p.frond.long * (t.tall / p.tall[1])
			stalk := long * p.frond.stalk * between(0.7, 1.2)
			append(&t.limbs, Pine_Limb{x, p.stems.thick, x + d * stalk, p.stems.thick * 0.7})
			x += d * stalk
			roll := math.to_radians(give(p.twig.roll))
			for j in 0 ..< PINE_TWIG_KINDS {
				d = over(
					d,
					math.to_radians(p.stems.droop) /
					PINE_TWIG_KINDS *
					(0.5 + 0.4 * f32(j)) *
					between(0.8, 1.2),
				)
				twig(&t, x, d, roll, j, own)
				x += d * p.frond.long / PINE_TWIG_KINDS
			}
			continue
		}
		PARTS := 4 if p.stems.thick > 0.005 else 1 // (a thin stem's bend is not seen)
		long := t.tall * between(0.8, 1.05)
		if p.twig.size < t.tall do long -= p.twig.size * 0.5
		else do long = max(t.tall - p.twig.size * 0.9, 0.03) // (low: a twig is nearly all of its height)
		turn := between(0, math.TAU)
		next := long * p.stems.bare
		for s in 0 ..< PARTS {
			part := long / f32(PARTS)
			from := f32(s) * part
			y := x + d * part
			append(
				&t.limbs,
				Pine_Limb {
					x,
					p.stems.thick * (1 - 0.75 * from / long),
					y,
					p.stems.thick * (1 - 0.75 * (from + part) / long),
				},
			)
			for ; next < from + part && p.twig.apart > 0;
			    next += p.twig.apart * between(0.8, 1.2) {
				turn += 2.4 + give(0.4)
				u := linalg.normalize(linalg.cross(d, [3]f32{0.3, 0.1, 1}))
				w := linalg.cross(d, u)
				b := math.to_radians(p.twig.aside + give(12))
				sd :=
					d * math.cos(b) +
					(u * math.cos(turn) + w * math.sin(turn)) * math.sin(b) -
					{0, p.twig.hang, 0}
				twig(
					&t,
					x + d * (next - from),
					sd,
					math.to_radians(give(p.twig.roll)),
					rand.int_max(PINE_TWIG_KINDS),
					give(1),
				)
			}
			x = y
			d = linalg.normalize(
				over(d, math.to_radians(p.stems.droop) / f32(PARTS)) +
				{give(0.08), give(0.05), give(0.08)},
			)
		}
		twig(&t, x, d, math.to_radians(give(p.twig.roll)), rand.int_max(PINE_TWIG_KINDS), own)
	}
	// the sky each part sees: by how deep in the plant it is; among others: the user multiplies by what the wood lets down
	for &w in t.twigs {
		y := clamp((w.at.y + w.along.y * p.twig.size * 0.5) / t.tall, 0, 1)
		w.alone = math.lerp(p.stems.dark, 1, y)
		w.among = w.alone
	}
	for h in 0 ..< PINE_HEIGHTS {
		t.alone[h] = math.lerp(p.stems.dark, 1, (f32(h) + 0.5) / PINE_HEIGHTS)
		t.among[h] = t.alone[h]
	}
	return
}

// Dead wood: a fallen trunk with what is left of its branches (the first), or a heap of dry branches. Pieces of wood alone, no twig: cheap
@(private)
fallen_lie :: proc(p: Pine_Params, which: int) -> (t: Pine) {
	state := rand.create(p.seed * 1000 + u64(which))
	context.random_generator = rand.default_random_generator(&state)
	between :: proc(a, b: f32) -> f32 {return math.lerp(a, b, rand.float32())}
	give :: proc(x: f32) -> f32 {return 2 * x * (rand.float32() - 0.5)}
	stick :: proc(t: ^Pine, from, way: [3]f32, long, thick: f32, parts: int) { 	// crooked, thinner towards its end, never under the ground
		x, d := from, linalg.normalize(way)
		for s in 0 ..< parts {
			y := x + d * long / f32(parts)
			y.y = max(y.y, 0.02)
			append(
				&t.limbs,
				Pine_Limb {
					x,
					thick * (1 - 0.8 * f32(s) / f32(parts)),
					y,
					thick * (1 - 0.8 * f32(s + 1) / f32(parts)),
				},
			)
			x = y
			d = linalg.normalize(d + {give(0.35), give(0.25), give(0.35)})
		}
	}
	t.tall = p.fallen.high
	if which == 0 {
		long := p.fallen.long[1] * 3
		a, b :=
			[3]f32{-long / 2, p.fallen.thick * 5, 0}, [3]f32{long / 2, p.fallen.high * 0.75, 0.3} // (its top still hangs in the branches it fell on)
		PARTS :: 6
		at :: proc(a, b: [3]f32, u: f32) -> [3]f32 {return(
				linalg.lerp(a, b, u) -
				{0, 0.12 * math.sin(u * math.PI), 0.15 * math.sin(u * 4)} \
			)}
		for s in 0 ..< PARTS do append(&t.limbs, Pine_Limb{at(a, b, f32(s) / PARTS), p.fallen.thick * 6 * (1 - 0.6 * f32(s) / PARTS), at(a, b, f32(s + 1) / PARTS), p.fallen.thick * 6 * (1 - 0.6 * f32(s + 1) / PARTS)})
		for _ in 0 ..< p.fallen.sticks {
			u, r := between(0.3, 1), between(0, math.TAU)
			stick(
				&t,
				at(a, b, u),
				{0.7 + give(0.3), math.sin(r), math.cos(r)},
				between(p.fallen.long[0], p.fallen.long[1]) * 0.7,
				p.fallen.thick,
				3,
			)
		}
	} else do for _ in 0 ..< p.fallen.sticks {
		r, o := between(0, math.TAU), between(0, math.TAU)
		f := p.fallen.wide * math.sqrt(rand.float32())
		high := p.fallen.high * 0.7 * rand.float32() * (1 - 0.6 * f / p.fallen.wide)
		stick(
			&t,
			{f * math.cos(o), 0.02 + high, f * math.sin(o)},
			{math.cos(r), 0.12 + give(0.4), math.sin(r)},
			between(p.fallen.long[0], p.fallen.long[1]),
			p.fallen.thick * between(0.5, 1.2),
			3,
		)
	}
	for h in 0 ..< PINE_HEIGHTS {
		t.alone[h] = math.lerp(p.stems.dark, 1, (f32(h) + 0.5) / PINE_HEIGHTS)
		t.among[h] = t.alone[h]
	}
	return
}

// One of a fern leaf's four pieces, from its foot to its tip: leaflets by pairs on a midrib, each toothed, narrower towards both ends
@(private)
frond_picture :: proc(p: Pine_Params, kind: int, spots: []Pine_Spot, shown: int, seed: ^u32) {
	next :: proc(s: ^u32) -> f32 {s^ = s^ * 1664525 + 1013904223; v := s^ ~ (s^ >> 15); return(
			f32((v * 2654435761) >> 8) /
			16777216 \
		)}
	texel, piece := p.twig.size / f32(shown), p.frond.long / PINE_TWIG_KINDS
	stroke :: proc(
		spots: []Pine_Spot,
		shown: int,
		texel, size: f32,
		foot, way: [2]f32,
		long, wide: f32,
		face: [3]f32,
		teeth, deep: f32,
		rib: bool,
	) {
		mid := foot + way * long / 2
		r := long / 2 + wide
		for y in max(int(((mid.y - r) / size + 0.5) * f32(shown)), 0) ..= min(int(((mid.y + r) / size + 0.5) * f32(shown)), shown - 1) {
			for x in max(int((mid.x - r) / texel), 0) ..= min(int((mid.x + r) / texel), shown - 1) {
				q :=
					[2]f32{(f32(x) + 0.5) * texel, ((f32(y) + 0.5) / f32(shown) - 0.5) * size} -
					foot
				i, j := linalg.dot(q, way) / long, way.x * q.y - way.y * q.x
				if i < 0 || i > 1 do continue
				half := wide / 2
				lobe := i * teeth
				if !rib do half *= (1 - math.pow(i, 1.6)) * (0.45 + 0.55 * math.sqrt(abs(math.sin(math.PI * (lobe + (0.5 if j > 0 else 0))))))
				if abs(j) > half do continue
				s := &spots[y * shown + x]
				if s.cover > 0 && s.deep >= deep do continue
				across := [3]f32{-way.y, way.x, 0}
				s^ = {linalg.normalize(face + across * (0.35 * j / max(wide / 2, 1e-4))), 1, deep}
			}
		}
	}
	for at := p.frond.pairs * (0.5 + f32(kind) * 0.3); at < piece; at += p.frond.pairs {
		s := (f32(kind) * piece + at) / p.frond.long // where along the whole leaf
		long :=
			p.frond.wide /
			2 *
			math.pow(min((s + 0.06) / 0.3, 1), 0.6) *
			math.pow(max(1 - s, 0), 0.75)
		if long < 0.006 do continue
		for side in ([2]f32{-1, 1}) {
			a := math.to_radians(math.lerp(f32(80), 52, s) + 9 * (next(seed) - 0.5)) * side
			tip := 0.5 * (next(seed) - 0.5)
			face := linalg.normalize([3]f32{tip * 0.6, -0.25 * side + 0.4 * (next(seed) - 0.5), 1})
			stroke(
				spots,
				shown,
				texel,
				p.twig.size,
				{at, 0},
				{math.cos(a), math.sin(a)},
				long * (0.9 + 0.2 * next(seed)),
				p.frond.pairs * 1.25 * math.pow(max(1 - s, 0.05), 0.3),
				face,
				max(long / 0.011, 3),
				next(seed),
				false,
			)
		}
	}
	stroke(
		spots,
		shown,
		texel,
		p.twig.size,
		{0, 0},
		{1, 0},
		piece * (0.9 if kind == PINE_TWIG_KINDS - 1 else 1),
		max(0.004 * (1 - 0.22 * f32(kind)), 1.5 * texel),
		{0, 0, 1},
		0,
		2,
		true,
	)
}
