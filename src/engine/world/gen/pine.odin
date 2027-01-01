// A pine from its numbers (2026-12-28; nme/FOREST.md, stage 2; assets/objects/pine.json): a trunk, branches in whorls, one a year, each
// with side shoots, and at every shoot's end a twig: a flat piece about 0.75 m long that carries all its needles. Leaves of no kind
// are placed one by one: a twig is the smallest piece. A tree with leaves (`leaf`; assets/objects/birch.json) grows the same way. Also grown here: what needles a twig has (pine_shoots), and how much of the
// sky each twig sees, alone and among others of its kind.
package gen

import "core:encoding/json"
import "core:math"
import "core:math/linalg"
import "core:math/rand"

PINE_TWIG_KINDS :: 4
PINE_SHOOTS :: 8 // a twig's at most
PINE_TWIG_SHOWN :: 512
PINE_HEIGHTS :: 32 // of the light's table, over the tree's height

Pine_Params :: struct {
	seed:      u64,
	differing: int,
	tall:      [2]f32,
	trunk:     struct {
		foot, top, bend, vary: f32,
	}, // vary: so much thicker or thinner than another (0..1)
	crown:     struct {
		begins, whorls_apart:        f32,
		branches:                    [2]int,
		long, widest:                f32,
		rise:                        [2]f32,
		upturn, uneven, slim, point: f32,
	}, // slim: so much thinner branches (0..1); point: its top 0: round, 1: a cone
	forms:     []Pine_Form, // the crowns it may have, by turns (none: all as `crown` says)
	dead:      struct {
		count: int,
		from:  f32,
		long:  [2]f32,
	},
	twig:      struct {
		size, apart, aside, roll, hang:          f32,
		shoots:                                  int,
		needle_long, needle_wide, needles_per_m: f32,
	},
	leaf:      struct {
		long, wide, apart, tilt: f32,
	}, // instead of needles, if long > 0: how far from one to the next on a shoot; how far they tip out of the twig's plane, at most
	fallen:    struct {
		sticks:            int,
		long:              [2]f32,
		thick, wide, high: f32,
	}, // dead wood on the ground instead of a tree (undergrowth.odin), if sticks > 0: the first a trunk, the others heaps of branches
	stems:     struct {
		count:                           [2]int,
		lean:                            [2]f32,
		droop, thick, apart, bare, dark: f32,
	}, // a bush or a fern instead of a tree (undergrowth.odin), if count > 0: how the inner and the outer lean, bend over; dark: the sky seen at its foot
	frond:     struct {
		long, wide, pairs, stalk: f32,
	}, // each stem a fern's leaf: its size, how far apart its leaflets are, its bare stalk (share of it)
	colours:   struct {
		needles, through, bark_low, bark_high, litter, moss: [3]f32,
	},
}

Pine_Form :: struct {
	tall, begins, long, widest, point, whorls_apart: f32,
	rise:                                            [2]f32,
	upturn:                                          f32,
} // tall, long: against the mean tree's, crown.long; the others instead of crown's

Pine_Limb :: struct {
	// a tapered round piece
	a:  [3]f32,
	ra: f32,
	b:  [3]f32,
	rb: f32,
}
Pine_Twig :: struct {
	at, along, face: [3]f32, // its foot; the way it grows; what its flat side faces
	kind:            int,
	shade:           f32, // -1 .. 1: its colour against the others'
	alone, among:    f32, // how much of the sky it sees, the tree by itself, and in a wood
}
Pine :: struct {
	tall:         f32,
	trunk, limbs: [dynamic]Pine_Limb,
	twigs:        [dynamic]Pine_Twig,
	alone, among: [PINE_HEIGHTS]f32, // the sky seen beside its trunk, by height
}
Pine_Spot :: struct {
	way:         [3]f32,
	cover, deep: f32,
} // of a twig's picture being drawn
Pine_Shoot :: struct {
	a, b: [2]f32,
} // m in the twig's plane: along it, across

pine_parse :: proc(data: []byte) -> (p: Pine_Params, ok: bool) {
	if json.unmarshal(data, &p, allocator = context.temp_allocator) != nil do return
	if p.fallen.sticks > 0 do return p, p.fallen.long[0] > 0.1 && p.fallen.thick > 0.005
	if p.stems.count[1] > 0 do return p, p.stems.count[0] > 0 && p.stems.count[1] >= p.stems.count[0] && p.tall[0] > 0.05 && p.twig.size > 0.05
	return p,
		p.tall[0] > 1 && p.twig.size > 0.05 && p.crown.whorls_apart > 0.05 && p.twig.apart > 0.03
}

@(private = "file")
between :: proc(r: [2]f32) -> f32 {return math.lerp(r[0], r[1], rand.float32())}
@(private = "file")
give :: proc(x: f32) -> f32 {return 2 * x * (rand.float32() - 0.5)} 	// -x .. x

// Its shoots: one along the middle, the rest to its sides by turns, each bare at its foot
pine_shoots :: proc(p: Pine_Params, kind: int) -> (out: [PINE_SHOOTS]Pine_Shoot, n: int) {
	state := rand.create(p.seed * 31 + u64(kind) + 1)
	context.random_generator = rand.default_random_generator(&state)
	n = clamp(p.twig.shoots, 1, PINE_SHOOTS)
	most := p.twig.size - p.twig.needle_long - 0.01
	out[0] = {{most * 0.62, give(0.015)}, {most, give(0.03)}}
	for k in 1 ..< n {
		u := (f32(k) - 0.5 + give(0.25)) / f32(n - 1)
		from := most * math.lerp(f32(0.12), 0.68, u)
		side := f32(1 if k % 2 == 1 else -1)
		a := math.to_radians(math.lerp(f32(52), 28, u) + give(8))
		long := math.lerp(f32(0.27), 0.17, u) * p.twig.size / 0.75 * (1 + give(0.15))
		d := [2]f32{math.cos(a), side * math.sin(a)}
		foot := [2]f32{from, 0}
		out[k] = {foot + d * long * 0.25, foot + d * long}
	}
	return
}

pine_grow :: proc(p: Pine_Params, which: int, allocator := context.allocator) -> (t: Pine) {
	context.allocator = allocator
	if p.fallen.sticks > 0 do return fallen_lie(p, which)
	if p.stems.count[1] > 0 do return bush_grow(p, which)
	p := p
	state := rand.create(p.seed * 1000 + u64(which))
	context.random_generator = rand.default_random_generator(&state)
	t.tall = math.lerp(
		p.tall[0],
		p.tall[1],
		(f32(which) + rand.float32()) / f32(max(p.differing, 1)),
	)
	if n := len(p.forms); n > 0 {
		f := p.forms[which %% n]
		t.tall = 0.5 * (p.tall[0] + p.tall[1]) * f.tall
		p.crown.begins, p.crown.widest, p.crown.point, p.crown.whorls_apart =
			f.begins, f.widest, f.point, f.whorls_apart
		p.crown.long *= f.long
		p.crown.rise, p.crown.upturn = f.rise, f.upturn
	}
	size := t.tall / (0.5 * (p.tall[0] + p.tall[1]))
	bend, bent := between({0, math.TAU}), p.trunk.bend * (0.4 + 0.6 * rand.float32())
	wave := between({0, math.TAU})
	Trunk :: struct {
		dir:                         [2]f32,
		bent, wave, tall, foot, top: f32,
	}
	tr := Trunk {
		{math.cos(bend), math.sin(bend)},
		bent,
		wave,
		t.tall,
		p.trunk.foot *
		size *
		(1 + p.trunk.vary * (2 * math.mod(f32(which) * 0.618 + 0.35, 1) - 1)),
		p.trunk.top,
	}
	at :: proc(t: Trunk, h: f32) -> [3]f32 {
		u := h / t.tall
		o :=
			t.bent *
			(math.sin(u * 3.2 + t.wave) - math.sin(t.wave)) *
			math.smoothstep(f32(0), f32(0.3), u)
		return {t.dir.x * o, h, t.dir.y * o}
	}
	thick :: proc(t: Trunk, h: f32) -> f32 {
		u := h / t.tall
		return(
			math.lerp(t.top, t.foot, math.pow(max(1 - u, 0), 0.85)) +
			0.35 * t.foot * math.exp(-h / 0.22) \
		) // (wider at the ground)
	}
	STEPS := [?]f32 {
		-0.1,
		0.12,
		0.35,
		0.8,
		2,
		3.5,
		5,
		6.5,
		8,
		9.5,
		11,
		12.5,
		14,
		15.5,
		17,
		18.5,
		20,
		22,
		24,
		26,
		28,
		30,
	}
	for h, i in STEPS[:len(STEPS) - 1] {
		top := min(STEPS[i + 1], t.tall)
		append(&t.trunk, Pine_Limb{at(tr, h), thick(tr, max(h, 0)), at(tr, top), thick(tr, top)})
		if top >= t.tall do break
	}

	twig :: proc(t: ^Pine, p: Pine_Params, foot, along: [3]f32) {
		a := linalg.normalize(along + {give(0.18), give(0.18), give(0.18)} - {0, p.twig.hang, 0})
		side := linalg.normalize(linalg.cross(a, [3]f32{0, 1, 0} + {give(0.05), 0, give(0.05)}))
		face := linalg.cross(side, a)
		r := math.to_radians(give(p.twig.roll))
		append(
			&t.twigs,
			Pine_Twig {
				at = foot,
				along = a,
				face = face * math.cos(r) + side * math.sin(r),
				kind = rand.int_max(PINE_TWIG_KINDS),
				shade = give(1),
			},
		)
	}
	turned :: proc(d: [3]f32, up: f32) -> [3]f32 { 	// raised by up radians
		flat := linalg.length([2]f32{d.x, d.z})
		e := clamp(math.atan2(d.y, flat) + up, -1.2, 1.45)
		return {d.x / flat * math.cos(e), math.sin(e), d.z / flat * math.cos(e)}
	}

	// dead stubs under the crown
	begins := p.crown.begins * t.tall
	for _ in 0 ..< p.dead.count {
		h := math.lerp(p.dead.from * t.tall, begins * 1.05, math.sqrt(rand.float32()))
		a := between({0, math.TAU})
		d := [3]f32{math.cos(a), give(0.35), math.sin(a)}
		long := between(p.dead.long)
		foot := at(tr, h)
		mid := foot + d * long * 0.5
		append(
			&t.limbs,
			Pine_Limb{foot, 0.011, mid, 0.008},
			Pine_Limb {
				mid,
				0.008,
				mid + (d + {give(0.3), give(0.3), give(0.3)}) * long * 0.5,
				0.003,
			},
		)
	}

	// the living crown, whorl by whorl; one side of it fuller than the other
	full := between({0, math.TAU})
	closer: f32 = 1 // (with forms: each year's growth shorter than the last one's, so the branches crowd towards the top)
	for h := begins;
	    h < t.tall - 0.35;
	    h += p.crown.whorls_apart * size * closer * (0.8 + 0.4 * rand.float32()) {
		u := (h - begins) / (t.tall - begins)
		if len(p.forms) > 0 do closer = math.lerp(f32(1.35), 0.4, u)
		w := p.crown.widest
		reach :=
			math.lerp(f32(0.55), 1, u / w) if u < w else math.lerp(math.sqrt(max(1 - math.pow((u - w) / (1.08 - w), 2), 0)), (1.08 - u) / (1.08 - w), p.crown.point)
		n := p.crown.branches[0] + rand.int_max(p.crown.branches[1] - p.crown.branches[0] + 1)
		first := between({0, math.TAU})
		for k in 0 ..< n {
			a := first + math.TAU * f32(k) / f32(n) + give(0.35)
			long :=
				p.crown.long *
				size *
				max(reach - (0.12 * p.crown.point * u if len(p.forms) > 0 else 0), 0.06) *
				(1 + give(p.crown.uneven)) *
				(1 + 0.5 * p.crown.uneven * math.cos(a - full))
			if long < 0.12 do continue
			rise := math.to_radians(math.lerp(p.crown.rise[0], p.crown.rise[1], u) + give(9))
			d := turned({math.cos(a), 0.0001, math.sin(a)}, rise)
			x := at(tr, h + give(0.06))
			r := (0.007 + 0.013 * long) * (1 - p.crown.slim)
			PARTS :: 4
			for s in 0 ..< PARTS {
				y := x + d * long / PARTS
				append(
					&t.limbs,
					Pine_Limb {
						x,
						r * (1 - 0.8 * f32(s) / PARTS),
						y,
						r * (1 - 0.8 * f32(s + 1) / PARTS),
					},
				)
				x = y
				d = turned(d, math.to_radians(p.crown.upturn) / PARTS)
				d = linalg.normalize(d + {give(0.09), give(0.06), give(0.09)})
			}
			twig(&t, p, x - d * 0.1, d)
			// side shoots along its outer part, by turns left and right
			side := f32(1 if rand.float32() < 0.5 else -1)
			limbs := t.limbs[len(t.limbs) - PARTS:]
			feet: [PARTS][2][3]f32
			for l, i in limbs do feet[i] = {l.a, l.b}
			for s := long * 0.3;
			    s < long * 0.95;
			    s += p.twig.apart * (0.8 + 0.4 * rand.float32()) {
				i := min(int(s / long * PARTS), PARTS - 1)
				f := math.lerp(feet[i][0], feet[i][1], s / long * PARTS - f32(i))
				ahead := linalg.normalize(feet[i][1] - feet[i][0])
				out := linalg.normalize(linalg.cross(ahead, [3]f32{0, 1, 0})) * side
				b := math.to_radians(p.twig.aside + give(12))
				sd := linalg.normalize(
					ahead * math.cos(b) + out * math.sin(b) + {0, 0.15 + give(0.2), 0},
				)
				sl := (long - s) * 0.45 + give(0.05)
				if sl > 0.15 {
					append(&t.limbs, Pine_Limb{f, 0.006, f + sd * sl, 0.004})
					if sl > 0.45 do twig(&t, p, f + sd * sl * 0.35, linalg.normalize(sd + ahead * 0.7))
					f += sd * (sl - 0.05)
				}
				twig(&t, p, f, sd)
				side = -side
			}
		}
	}
	top := at(tr, t.tall)
	twig(&t, p, top - {0, 0.35, 0}, {0, 1, 0})
	twig(&t, p, top - {0, 0.4, 0}, {0.5, 1, 0.3})
	twig(&t, p, top - {0, 0.4, 0}, {-0.4, 1, -0.4})

	pine_light(&t, p)
	return
}

// What a twig's needles or leaves cover, each seen flat (m2)
pine_twig_area :: proc(p: Pine_Params) -> (area: f32) {
	each := p.twig.needles_per_m * p.twig.needle_long * p.twig.needle_wide
	if p.leaf.long > 0 do each = 0.62 * p.leaf.long * p.leaf.wide / p.leaf.apart
	for k in 0 ..< PINE_TWIG_KINDS {
		shoots, n := pine_shoots(p, k)
		for s in shoots[:n] do area += linalg.length(s.b - s.a) * each / PINE_TWIG_KINDS
	}
	return
}

// How much of the sky its parts see: how thick the needles stand in half metres of air, looked through towards the sky from every
// twig; among: the same tree again every 4 m (forest.slang's places)
@(private = "file")
pine_light :: proc(t: ^Pine, p: Pine_Params) {
	CELL :: f32(0.5)
	W, H :: 24, 48
	APART :: 8 // cells: 4 m
	alone := make([]f32, W * W * H, context.temp_allocator)
	among := make([]f32, APART * APART * H, context.temp_allocator)
	// a twig's needles seen from a side, over a cell's room: what a metre of it takes away
	area := pine_twig_area(p)
	thick := area * 0.6 / (CELL * CELL * CELL)
	place :: proc(x: [3]f32) -> [3]int {return {
			int(math.floor(x.x / CELL)),
			int(math.floor(x.y / CELL)),
			int(math.floor(x.z / CELL)),
		}}
	for w in t.twigs {
		c := place(w.at + w.along * p.twig.size * 0.6)
		if c.y < 0 || c.y >= H do continue
		if x, z := c.x + W / 2, c.z + W / 2; x >= 0 && x < W && z >= 0 && z < W do alone[(c.y * W + z) * W + x] += thick
		among[(c.y * APART + (c.z %% APART)) * APART + (c.x %% APART)] += thick
	}
	sky :: proc(alone, among: []f32, from: [3]f32) -> (a, b: f32) {
		all: f32
		for e in ([3]f32{16, 42, 70}) do for k in 0 ..< 6 {
			up, r := math.to_radians(e), (f32(k) + e / 60) / 6 * math.TAU
			d := [3]f32{math.cos(r) * math.cos(up), math.sin(up), math.sin(r) * math.cos(up)}
			da, db: f32
			for s := CELL;; s += CELL {
				c := place(from + d * s)
				if c.y >= H || s > 60 do break
				if c.y < 0 do continue
				if x, z := c.x + W / 2, c.z + W / 2; x >= 0 && x < W && z >= 0 && z < W do da += alone[(c.y * W + z) * W + x] * CELL
				db += among[(c.y * APART + (c.z %% APART)) * APART + (c.x %% APART)] * CELL
			}
			w := math.cos(up) * (0.35 + math.sin(up)) // (as much sky as lies there; what is overhead counts for more)
			a += w * math.exp(-da); b += w * math.exp(-db); all += w
		}
		return a / all, b / all
	}
	for &w in t.twigs do w.alone, w.among = sky(alone, among, w.at + w.along * p.twig.size * 0.6)
	for h in 0 ..< PINE_HEIGHTS {
		y := (f32(h) + 0.5) / PINE_HEIGHTS * t.tall
		for k in 0 ..< 4 {
			r := f32(k) * math.TAU / 4
			a, b := sky(alone, among, {1.2 * math.cos(r), y, 1.2 * math.sin(r)})
			t.alone[h] += a / 4; t.among[h] += b / 4
		}
	}
}

// The four kinds of twig side by side with every needle drawn, PINE_TWIG_SHOWN texels a side, each half as large again below (7 sizes): which way the
// needles go (along, across, out of the plane: 0..1), how much of the texel they cover, 8 bits each; four of them across, two down. Leaves: what they face, not where they go
pine_twig_picture :: proc(
	p: Pine_Params,
	allocator := context.temp_allocator,
	shown := PINE_TWIG_SHOWN,
) -> []u32 {
	SHOWN := shown
	W, H := 4 * SHOWN, 2 * SHOWN
	Spot :: Pine_Spot
	out := make([]u32, W * H, allocator)
	spots := make([]Spot, SHOWN * SHOWN, context.temp_allocator)
	texel := p.twig.size / f32(SHOWN)
	seed := u32(p.seed) * 7919 + 1
	next :: proc(s: ^u32) -> f32 {s^ = s^ * 1664525 + 1013904223; v := s^ ~ (s^ >> 15); return(
			f32((v * 2654435761) >> 8) /
			16777216 \
		)}
	for kind in 0 ..< PINE_TWIG_KINDS {
		for &s in spots do s = {
			deep = -1,
		}
		shoots, n := pine_shoots(p, kind)
		if p.frond.long > 0 {
			frond_picture(p, kind, spots, SHOWN, &seed)
			n = 0
		}
		for s in shoots[:n] {
			l := linalg.length(s.b - s.a)
			u := (s.b - s.a) / l
			for at := next(&seed) * p.leaf.apart if p.leaf.long > 0 else l;
			    at < l;
			    at += p.leaf.apart * (0.7 + 0.6 * next(&seed)) {
				side := f32(1 if int(at / p.leaf.apart) % 2 == 0 else -1)
				aim :=
					math.to_radians(
						math.lerp(f32(58), 12, math.pow(at / l, 4)) + 40 * (next(&seed) - 0.5),
					) *
					side
				long, wide :=
					p.leaf.long *
					(0.7 + 0.4 * next(&seed)),
					p.leaf.wide *
					(0.7 + 0.4 * next(&seed))
				tip, over :=
					math.to_radians(p.leaf.tilt) *
					(next(&seed) - 0.5),
					math.to_radians(p.leaf.tilt) *
					2 *
					(next(&seed) - 0.5)
				way := [2]f32 {
					u.x * math.cos(aim) - u.y * math.sin(aim),
					u.y * math.cos(aim) + u.x * math.sin(aim),
				}
				a := [3]f32{way.x * math.cos(tip), way.y * math.cos(tip), math.sin(tip)} // along the leaf, across it, what it faces
				b := linalg.normalize(
					[3]f32{-way.y * math.cos(over), way.x * math.cos(over), math.sin(over)} -
					a * math.sin(over) * math.sin(tip),
				)
				f := linalg.cross(a, b)
				foot := s.a + u * at + a.xy * 0.012 // (its stalk)
				det := a.x * b.y - a.y * b.x
				if abs(det) < 0.05 do continue
				mid, r := foot + a.xy * long * 0.5, long * 0.75
				for y in max(int(((mid.y - r) / p.twig.size + 0.5) * f32(SHOWN)), 0) ..= min(int(((mid.y + r) / p.twig.size + 0.5) * f32(SHOWN)), SHOWN - 1) {
					for x in max(int((mid.x - r) / texel), 0) ..= min(int((mid.x + r) / texel), SHOWN - 1) {
						q :=
							[2]f32 {
								(f32(x) + 0.5) * texel,
								((f32(y) + 0.5) / f32(SHOWN) - 0.5) * p.twig.size,
							} -
							foot
						i, j :=
							(q.x * b.y - q.y * b.x) / det / long, (a.x * q.y - a.y * q.x) / det // how far along it (0..1), across (m)
						if i <= 0 || i >= 1 do continue
						half :=
							0.5 *
							wide *
							(math.pow(math.sin(min(i / 0.32, 1) * math.PI / 2), 0.7) if i < 0.32 else 1 - math.pow((i - 0.32) / 0.68, 1.25))
						if abs(j) >= half do continue
						spot := &spots[y * SHOWN + x]
						deep := a.z * i * long + b.z * j
						if spot.cover > 0 && deep <= spot.deep do continue
						spot^ = {linalg.normalize(f - b * (0.28 if j > 0 else -0.28)), 1, deep} // (a little folded along its middle)
					}
				}
			}
			for _ in 0 ..< int(l * p.twig.needles_per_m) {
				at, round_, lean :=
					next(&seed) * l, next(&seed) * math.TAU, math.to_radians(28 + 34 * next(&seed))
				if at > l - 0.01 do lean *= next(&seed) // (the tip's own go on ahead)
				long := p.twig.needle_long * (0.75 + 0.35 * next(&seed))
				side, out_ := math.sin(lean) * math.cos(round_), math.sin(lean) * math.sin(round_)
				way := [3]f32 {
					u.x * math.cos(lean) - u.y * side,
					u.y * math.cos(lean) + u.x * side,
					out_,
				}
				foot := s.a + u * at
				from, to := foot, foot + way.xy * long
				half := max(p.twig.needle_wide * 0.5, texel * 0.5)
				lo :=
					linalg.min(from, to) - half - texel; hi := linalg.max(from, to) + half + texel
				for y in max(int((lo.y / p.twig.size + 0.5) * f32(SHOWN)), 0) ..= min(int((hi.y / p.twig.size + 0.5) * f32(SHOWN)), SHOWN - 1) {
					for x in max(int(lo.x / texel), 0) ..= min(int(hi.x / texel), SHOWN - 1) {
						q := [2]f32 {
							(f32(x) + 0.5) * texel,
							((f32(y) + 0.5) / f32(SHOWN) - 0.5) * p.twig.size,
						}
						e := to - from
						t := clamp(linalg.dot(q - from, e) / max(linalg.dot(e, e), 1e-9), 0, 1)
						c :=
							clamp(
								(half * (1 - 0.6 * t * t) - linalg.length(q - from - e * t)) /
									texel +
								0.5,
								0,
								1,
							) *
							min(p.twig.needle_wide / texel, 1)
						if c <= 0 do continue
						s := &spots[y * SHOWN + x]
						deep := way.z * long * t
						share := c if deep > s.deep else c * (1 - s.cover)
						s.way = linalg.lerp(
							s.way,
							way,
							share / max(share + s.cover * (1 - share), 1e-5),
						)
						s.cover += c * (1 - s.cover)
						s.deep = max(s.deep, deep)
					}
				}
			}
		}
		level := spots
		wide, top := SHOWN, 0
		for l in 0 ..< 7 {
			for y in 0 ..< wide do for x in 0 ..< wide {
				s := level[y * wide + x]
				b :: proc(v: f32) -> u32 {return u32(clamp(v, 0, 1) * 255 + 0.5)}
				out[(top + y) * W + kind * wide + x] = b(s.way.x * 0.5 + 0.5) | b(s.way.y * 0.5 + 0.5) << 8 | b(s.way.z * 0.5 + 0.5) << 16 | b(s.cover) << 24
			}
			half := wide / 2
			less := make([]Spot, half * half, context.temp_allocator)
			for y in 0 ..< half do for x in 0 ..< half {
				o := &less[y * half + x]
				for k in 0 ..< 4 {
					s := level[(2 * y + k / 2) * wide + 2 * x + k % 2]
					o.way += s.way * s.cover; o.cover += s.cover / 4
				}
				if o.cover > 0 do o.way /= 4 * o.cover
			}
			top += wide
			level, wide = less, half
		}
	}
	return out
}
