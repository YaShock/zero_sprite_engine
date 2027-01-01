// The large ground (LARGE_TERRAIN.md): where its heights come from. A recipe (the scene file's ground.land) gives a height for any
// place, for points any distance apart; changes (levelled places, craters, a volcano) are laid over it wherever points are made.
// rings.odin keeps the points round the eye.
package land

import "core:math"

Recipe :: struct {
	kind:   string, // "hills"; "": no land, the ground is a plane at 0
	hills:  Hills,
	ranges: []Range, // mountains far off, over the hills
	peaks:  []Peak,
	snow:   f32, // m: from where on snow lies (0: the surface's own, land.json)
	flood:  f32, // m: the hills sunk so far, what comes under 0 a flat floor at 0 (the sea's place; 0: none)
	places: []Place,
	slow:   bool, // it may change slowly while playing (a volcano growing): a second layer of heights, twice the memory
}

// A mountain range along a line, falling off to nothing `wide` m from it: `tall` its crest on the whole, over the hills
Range :: struct {
	line:       [][2]f32,
	wide, tall: f32,
	ribs:       f32, // m: more than 0: a long sharp chain, its largest gullies this far apart (chain_height); else broad and round
	turn:       f32, // degrees: a chain turned as a whole about its line's last point, its shapes kept
}

// A mountain standing out of it: a broad cone, `tall` m more in its middle
Peak :: struct {
	at:      [2]f32,
	r, tall: f32,
	smooth:  f32, // 0..1: how much of the ridges within r is smoothed away
}

// Levelled for a building: flat to 0.6 of r at the ground's own height in the middle, then over into the ground round it
Place :: struct {
	at: [2]f32,
	r:  f32,
}

Hills :: struct {
	wave, tall: f32, // m: the largest forms' length and height
	keeps:      f32, // each finer form's share of the last one's height (0.47 smooth, 0.53 broken rock)
	smooths:    f32, // how much less of the finer steep ground keeps
	warp:       f32, // m: how far forms are bent aside
	region:     f32, // m: plains and mountains take turns over it
	plains:     f32, // the plains' share of the forms (1: mountains everywhere)
	lift:       f32, // m: the mountains' foot over the plains
	seed:       f32, // another country (any number; whole ones)
}

HILLS :: Recipe {
	hills = {
		wave = 2400,
		tall = 900,
		keeps = 0.47,
		smooths = 1.2,
		warp = 420,
		region = 5200,
		plains = 0.035,
		lift = 260,
	},
}

hash2 :: #force_inline proc "contextless" (x, y: i32) -> [2]f32 {
	h := u32(x) * 0x9E3779B1 ~ u32(y) * 0x85EBCA77
	h = (h ~ (h >> 15)) * 0x2C1B3C6D
	h = (h ~ (h >> 12)) * 0x297A2D39
	h ~= h >> 15
	return {f32(h & 0xffff) / 32767.5 - 1, f32(h >> 16) / 32767.5 - 1}
}

// Gradient noise, about -0.7 .. 0.7, and its slope
noise :: proc "contextless" (p: [2]f32) -> (n: f32, d: [2]f32) {
	fl := [2]f32{math.floor(p.x), math.floor(p.y)}
	i := [2]i32{i32(fl.x), i32(fl.y)}
	f := p - fl
	u := f * f * f * (f * (f * 6 - 15) + 10)
	du := 30 * f * f * (f * (f - 2) + 1)
	ga, gb, gc, gd :=
		hash2(i.x, i.y), hash2(i.x + 1, i.y), hash2(i.x, i.y + 1), hash2(i.x + 1, i.y + 1)
	va := ga.x * f.x + ga.y * f.y
	vb := gb.x * (f.x - 1) + gb.y * f.y
	vc := gc.x * f.x + gc.y * (f.y - 1)
	vd := gd.x * (f.x - 1) + gd.y * (f.y - 1)
	k := va - vb - vc + vd
	n = va + u.x * (vb - va) + u.y * (vc - va) + u.x * u.y * k
	d =
		ga +
		u.x * (gb - ga) +
		u.y * (gc - ga) +
		u.x * u.y * (ga - gb - gc + gd) +
		du * ([2]f32{u.y, u.x} * k + [2]f32{vb, vc} - va)
	return
}

// The height at p, for points `space` apart: what is finer than two of them is left out softly (it averages to
// nothing, so a coarser ring holds the finer one's mean)
recipe_height :: proc "contextless" (r: ^Recipe, p: [2]f32, space: f32) -> f32 {
	h := &r.hills
	at := p
	p := p + 7000 * h.seed
	w0, _ := noise(p / 2600 + 5.3)
	w1, _ := noise(p / 2600 + 41.7)
	q := p + h.warp * [2]f32{w0, w1}
	m0, _ := noise(p / h.region + 17.1)
	m := math.smoothstep(f32(-0.12), f32(0.3), m0)
	rough := h.plains + (1 - h.plains) * m
	sum: f32
	slope: [2]f32
	wave, amp := h.wave, h.tall
	for wave > 2 * space {
		fade := min((wave / space - 2) / 2, 1)
		n, d := noise(q / wave + wave * 0.0137)
		slope += d * (amp / wave * fade)
		sum += fade * amp * n / (1 + h.smooths * (slope.x * slope.x + slope.y * slope.y)) // (steep ground keeps less of the finer: smooth slopes, rough ridges)
		q = {0.8 * q.x - 0.6 * q.y, 0.6 * q.x + 0.8 * q.y}
		slope = {0.8 * slope.x - 0.6 * slope.y, 0.6 * slope.x + 0.8 * slope.y}
		wave *= 0.5
		amp *= h.keeps
	}
	y := h.lift * m + rough * sum
	if len(r.ranges) + len(r.peaks) > 0 do y += range_height(r, at, space)
	return max(y - r.flood, 0) if r.flood > 0 else y
}

RANGE_BENT :: f32(2600) // m: how far their lines wander

// What the ranges and peaks add at p: nothing, at no cost to speak of, away from them
range_height :: proc "contextless" (r: ^Recipe, p: [2]f32, space: f32) -> (y: f32) {
	near: bool
	for g in r.ranges do for i in 0 ..< len(g.line) - 1 {
		p := range_turned(g, p)
		a, b, m := g.line[i], g.line[i + 1], g.wide + RANGE_BENT
		if p.x > min(a.x, b.x) - m && p.x < max(a.x, b.x) + m && p.y > min(a.y, b.y) - m && p.y < max(a.y, b.y) + m do near = true
	}
	for k in r.peaks do if abs(p.x - k.at.x) < k.r + RANGE_BENT && abs(p.y - k.at.y) < k.r + RANGE_BENT do near = true
	if !near do return
	b0, _ := noise(p / 9000 + 3.7)
	b1, _ := noise(p / 9000 + 71.3)
	c0, _ := noise(p / 2700 + 13.9)
	c1, _ := noise(p / 2700 + 29.1)
	bent := RANGE_BENT * (0.9 * [2]f32{b0, b1} + 0.3 * [2]f32{c0, c1})
	// ridges and the valleys between them, sharp above, each size's own turn; what is finer than two points: its mean
	ridge, whole, share: f32 = 0, 0, 1
	q := p + 0.5 * bent
	wave: f32 = 5200
	for wave > 60 {
		v: f32 = 0.55
		if fade := clamp(wave / space / 2 - 1, 0, 1); fade > 0 {
			n, _ := noise(q / wave + wave * 0.0191)
			v = math.lerp(v, (1 - min(1.7 * abs(n), 1)) * (1 - min(1.7 * abs(n), 1)) * 1.25, fade)
		}
		ridge += share * v
		whole += share
		q = {0.8 * q.x - 0.6 * q.y, 0.6 * q.x + 0.8 * q.y}
		wave *= 0.5
		share *= 0.47
	}
	ridge /= whole
	for k in r.peaks do if k.smooth > 0 {
		o := p - k.at
		x := max(1 - (o.x * o.x + o.y * o.y) / (k.r * k.r), 0)
		s := k.smooth * math.smoothstep(f32(0), f32(0.6), x)
		ridge = math.lerp(ridge, 0.5, s)
		bent *= 1 - s
	}
	for g in r.ranges {
		if g.ribs > 0 {
			y += chain_height(g, range_turned(g, p), space)
			continue
		}
		far_, along, long: f32 = 1e30, 0, 0
		for i in 0 ..< len(g.line) - 1 {
			a, d := g.line[i], g.line[i + 1] - g.line[i]
			l := math.sqrt(d.x * d.x + d.y * d.y)
			o := p + bent - a
			t := clamp((o.x * d.x + o.y * d.y) / (l * l), 0, 1)
			o -= t * d
			if e := math.sqrt(o.x * o.x + o.y * o.y); e < far_ do far_, along = e, long + t * l
			long += l
		}
		x := 1 - (math.sqrt(far_ * far_ + 1500 * 1500) - 1500) / g.wide // (its crest rounded: snow lies on it)
		if x <= 0 do continue
		ends := math.smoothstep(f32(0), f32(0.22), min(along, long - along) / long)
		y += g.tall * (0.35 + 0.65 * ends) * x * math.sqrt(x) * (0.55 + 0.9 * ridge)
	}
	for k in r.peaks {
		o := p + 0.25 * bent - k.at
		x := 1 - (o.x * o.x + o.y * o.y) / (k.r * k.r)
		if x > 0 do y += k.tall * x * x * (0.8 + 0.4 * ridge)
	}
	return
}

// Place p as it lies to range g before its turn
range_turned :: proc "contextless" (g: Range, p: [2]f32) -> [2]f32 {
	if g.turn == 0 do return p
	c, s := math.cos(g.turn * math.RAD_PER_DEG), math.sin(g.turn * math.RAD_PER_DEG)
	o := p - g.line[len(g.line) - 1]
	return g.line[len(g.line) - 1] + {c * o.x + s * o.y, c * o.y - s * o.x}
}

// A long sharp chain along a line's first piece (the user's photo of the Altai): a crest of many summits about as high, cut by gullies that
// run straight down its sides and branch: stripes laid along the fall of the ground, each finer size along the fall the larger ones left
// (the way of Clay John's and Rune Johansen's erosion noise)
chain_height :: proc "contextless" (g: Range, p: [2]f32, space: f32) -> f32 {
	body :: proc "contextless" (g: Range, p: [2]f32) -> f32 { 	// before the gullies
		d := g.line[1] - g.line[0]
		long := math.sqrt(d.x * d.x + d.y * d.y)
		d /= long
		o := p - g.line[0]
		a, f := o.x * d.x + o.y * d.y, o.y * d.x - o.x * d.y
		b0, _ := noise(p / 11000 + 41.7)
		b1, _ := noise(p / 4300 + 17.3)
		f += 0.3 * g.wide * b0 + 0.16 * g.wide * b1 // (its crest winds)
		x := 1 - (math.sqrt(f * f + 250 * 250) - 250) / g.wide
		if x <= 0 do return 0
		n0, _ := noise(p / 7300 + 5.1)
		n1, _ := noise(p / 3100 + 63.9)
		ends := math.smoothstep(f32(-0.6) * g.wide, 1.6 * g.wide, min(a, long - a))
		return g.tall * ends * (0.4 * x + 0.6 * x * x) * (1 + 0.45 * n0 + 0.32 * n1)
	}
	STEP :: f32(120)
	y := body(g, p)
	if y <= 0 do return 0
	fall :=
		[2]f32 {
			body(g, p + {STEP, 0}) - body(g, p - {STEP, 0}),
			body(g, p + {0, STEP}) - body(g, p - {0, STEP}),
		} /
		(2 * STEP)
	high := min(y / (0.3 * g.tall), 1) // none at its foot
	wave := g.ribs
	for turn in f32(0) ..< 4 {
		fade := clamp(wave / space / 2 - 1, 0, 1)
		if fade == 0 do break
		l := math.sqrt(fall.x * fall.x + fall.y * fall.y)
		on := l / (l + 0.12)
		across := [2]f32{-fall.y, fall.x} / max(l, 1e-3)
		q := p / wave + 19.7 * turn
		c0 := [2]f32{math.floor(q.x), math.floor(q.y)}
		c, sn, whole: f32
		for v in f32(-1) ..= 2 do for u in f32(-1) ..= 2 {
			at := c0 + {u, v}
			r0, _ := noise(at * 0.637 + 0.31)
			r1, _ := noise(at * 0.637 + 57.13)
			o := q - at - 0.7 * [2]f32{r0, r1}
			w := math.exp(-2 * (o.x * o.x + o.y * o.y))
			phase := math.TAU * (o.x * across.x + o.y * across.y)
			c += w * math.cos(phase)
			sn += w * math.sin(phase)
			whole += w
		}
		size := max(math.sqrt(c * c + sn * sn), 0.25 * whole) // (where neighbours disagree the stripes would fade away)
		c, sn = c / size, sn / size
		deep := math.sqrt(max((1 - c) / 2, 0)) // 0 on a rib's sharp back, 1 in the gully's round bed
		tall := 0.31 * wave * on * high * fade
		y -= tall * (deep - 0.35)
		fall -= across * (tall * math.TAU / wave * sn / (4 * max(deep, 0.25)))
		wave *= 0.5
	}
	return max(y, 0)
}

// The recipe's levelled places as changes
recipe_edits :: proc(r: ^Recipe, allocator := context.allocator) -> []Edit {
	out := make([]Edit, len(r.places), allocator)
	for p, i in r.places do out[i] = {
		kind  = .Pad,
		at    = p.at,
		r     = p.r,
		level = recipe_height(r, p.at, FINEST),
		on    = {true, true},
	}
	return out
}

// The ground at a place as drawn close by, from the recipe alone: before there are any points
rest_height :: proc(r: ^Recipe, edits: []Edit, p: [2]f32) -> f32 {
	q := p / FINEST
	c := [2]f32{math.floor(q.x), math.floor(q.y)}
	point :: proc(r: ^Recipe, edits: []Edit, p: [2]f32) -> f32 {
		h := recipe_height(r, p, FINEST)
		for e in edits do h = edit_apply(e, h, p, FINEST)
		return h
	}
	u, v := q.x - c.x, q.y - c.y
	a, d := point(r, edits, c * FINEST), point(r, edits, (c + 1) * FINEST)
	if u >= v {
		b := point(r, edits, (c + {1, 0}) * FINEST)
		return a + u * (b - a) + v * (d - b)
	}
	b := point(r, edits, (c + {0, 1}) * FINEST)
	return a + v * (b - a) + u * (d - b)
}
