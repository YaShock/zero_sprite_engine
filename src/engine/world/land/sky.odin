// How much of the sky the land itself hides from a place, and what comes from there instead (LARGE_TERRAIN.md, stage 5): valleys darker, a slope
// opposite a sunlit one lit by it. And the level cold air lies on, for the mist. Worked out with the heights, read by lib/land.slang's land_sky.
// For every second point of the rings from SKY_FIRST on (these forms are large: 4 m apart is enough close by):
// - hidden: the share of a surface's light from a whole sky that hills standing over its horizon take, for the ground as it faces there
//   (its own slope is not in it: what lies below the horizon is the sky's own ground, src/engine/world/shade/atmosphere.odin)
// - sunny: of that share, how squarely the sun or moon stands on what is seen there, its shadow in it
// - pool: the lowest ground about, rising by POOL_RISE away from it. Over it cold air stands level: valley floors lie on it, hills rise out of it
// In 8 directions, each step 1.6 times as far, from the ring whose points lie a third of the way apart.
package land

import "core:math"

SKY_FIRST :: 3
SKY_N :: N / 2 // points a side
SKY_WAYS :: 8
POOL_FIRST :: 5 // the rings before it take this one's pool: a level found from each ring's own detail jumped by up to 1.5 m as finer ground came near
POOL_RISE :: f32(0.04)
RIM_FALL :: f32(0.1) // a hill counts for a valley's depth by its height, less this much of its distance

Sky_Row :: struct {
	ring, j, lo, hi: int,
} // hi not in it

sky_slot :: #force_inline proc "contextless" (i, j: int) -> int {return(
		(j & (SKY_N - 1)) * SKY_N +
		(i & (SKY_N - 1)) \
	)}

// The ground by a ring at least as wide as r that has the place in it
@(private = "file")
sky_ground :: proc "contextless" (
	l: ^Land,
	layer, r: int,
	p: [2]f32,
) -> (
	h: f32,
	s, i, j: int,
	ok: bool,
) {
	for s = r; s < RINGS; s += 1 {
		q := p / spacing(s)
		i, j = int(math.floor(q.x)), int(math.floor(q.y))
		c := l.job.centre[s]
		if i < c.x - N / 2 || j < c.y - N / 2 || i + 1 >= c.x + N / 2 || j + 1 >= c.y + N / 2 do continue
		u, v := q.x - f32(i), q.y - f32(j)
		g := l.h[layer][s]
		a, b := g[slot(i, j)], g[slot(i + 1, j)]
		c0, d := g[slot(i, j + 1)], g[slot(i + 1, j + 1)]
		a += u * (b - a)
		c0 += u * (d - c0)
		return a + v * (c0 - a), s, i, j, true
	}
	return
}

// A place's: hidden, sunny. sun: towards it
@(private)
sky_at :: proc "contextless" (
	l: ^Land,
	layer, r: int,
	at: [2]f32,
	h0: f32,
	g: [2]f32,
	sun: [3]f32,
	most: f32,
	ways: int = SKY_WAYS,
	pace: f32 = 1.6,
) -> (
	out: [2]f32,
) {
	up := 1 / math.sqrt(1 + g.x * g.x + g.y * g.y)
	// a surface's light from one way, from the horizon up to where the tangent is t (a: how it faces that way)
	below :: #force_inline proc "contextless" (a, b, t: f32) -> f32 {
		w := 1 / (1 + t * t)
		return 0.5 * (a * (math.atan(t) + t * w) + b * t * t * w)
	}
	for k in 0 ..< ways {
		way := math.TAU * (f32(k) + 0.5) / f32(ways)
		d := [2]f32{math.cos(way), math.sin(way)}
		rise := g.x * d.x + g.y * d.y
		a := -rise * up
		top := max(rise, 0)
		was := below(a, up, top)
		far_ := 2 * spacing(r)
		for ; far_ < 20000; far_ *= pace {
			if (most - h0) <= top * far_ do break
			s := r
			for s < RINGS - 1 && 3 * spacing(s) < far_ do s += 1
			h, ring, i, j := sky_ground(l, layer, s, at + d * far_) or_break
			t := (h - far_ * far_ / EARTH - h0) / far_
			if t <= top do continue
			now := below(a, up, t)
			band := now - was
			top, was = t, now
			out[0] += band
			if sun.y <= 0 do continue
			c, sp, q := l.job.centre[ring], spacing(ring), slot(i, j)
			if l.shade[layer][ring] != nil do if e := l.shade[layer][ring][q]; e[0] + e[1] > 2 * l.h[layer][ring][q] do continue // in the land's shadow
			if i + 1 >= c.x + N / 2 || j + 1 >= c.y + N / 2 do continue
			f := l.h[layer][ring]
			sx, sz := (f[slot(i + 1, j)] - f[q]) / sp, (f[slot(i, j + 1)] - f[q]) / sp
			out[1] +=
				band * max(sun.y - sx * sun.x - sz * sun.z, 0) / math.sqrt(1 + sx * sx + sz * sz)
		}
	}
	return out * (2 / f32(ways))
}

@(private = "file")
sky_row :: proc(l: ^Land, n: int) {
	r := l.job.sky_rows[n]
	layer, c, s := l.job.layer, l.job.centre[r.ring], spacing(r.ring)
	h := l.h[layer][r.ring]
	lo, hi := c - N / 2, c + N / 2 - 1
	sun: [3]f32
	if o := l.job.sun; o.on {
		t := 0.5 * (o.tan[0] + o.tan[1])
		k := 1 / math.sqrt(1 + t * t)
		sun = {o.dir.x * k, t * k, o.dir.y * k}
	}
	for i2 in r.lo ..< r.hi {
		i, j := 2 * i2, 2 * r.j
		x0, x1, y0, y1 := max(i - 1, lo.x), min(i + 1, hi.x), max(j - 1, lo.y), min(j + 1, hi.y)
		g := [2]f32 {
			(h[slot(x1, j)] - h[slot(x0, j)]) / (f32(x1 - x0) * s),
			(h[slot(i, y1)] - h[slot(i, y0)]) / (f32(y1 - y0) * s),
		}
		l.sky[r.ring][sky_slot(i2, r.j)] = sky_at(
			l,
			layer,
			r.ring,
			{f32(i), f32(j)} * s,
			h[slot(i, j)],
			g,
			sun,
			l.job.most,
		)
	}
}

// Which valleys hold mist; the next job works it out
pool_set :: proc(l: ^Land, deep, sink: f32) {
	v := [2]f32{deep, sink if deep > 0 else 0}
	if v != l.valley do l.valley, l.pool_new = v, true
}

// The lowest over all (height + slope * distance) at every point of a ring: the distances' two passes, its edge the next ring's.
// sign -1: the highest (height - slope * distance)
@(private = "file")
envelope :: proc(l: ^Land, r: int, all: ^[RINGS][]f32, slope, sign: f32) {
	h, p := l.h[l.job.layer][r], all[r]
	c := l.job.centre[r] / 2
	lo, hi := c - SKY_N / 2, c + SKY_N / 2
	for j in lo.y ..< hi.y do for i in lo.x ..< hi.x do p[sky_slot(i, j)] = sign * h[slot(2 * i, 2 * j)]
	if r < RINGS - 1 {
		edge :: proc(l: ^Land, all: ^[RINGS][]f32, r, i, j: int, sign: f32) {
			a, b := i >> 1, j >> 1
			o := l.job.centre[r + 1] / 2
			if a < o.x - SKY_N / 2 || b < o.y - SKY_N / 2 || a >= o.x + SKY_N / 2 || b >= o.y + SKY_N / 2 do return
			v := &all[r][sky_slot(i, j)]
			v^ = min(v^, sign * all[r + 1][sky_slot(a, b)])
		}
		for i in lo.x ..< hi.x {
			edge(l, all, r, i, lo.y, sign)
			edge(l, all, r, i, hi.y - 1, sign)
		}
		for j in lo.y ..< hi.y {
			edge(l, all, r, lo.x, j, sign)
			edge(l, all, r, hi.x - 1, j, sign)
		}
	}
	d := 2 * spacing(r) * slope
	for pass in 0 ..< 2 {
		k := 1 if pass == 0 else -1
		for m in 0 ..< SKY_N {
			j := lo.y + m if pass == 0 else hi.y - 1 - m
			for n in 0 ..< SKY_N {
				i := lo.x + n if pass == 0 else hi.x - 1 - n
				v := p[sky_slot(i, j)]
				if n > 0 do v = min(v, p[sky_slot(i - k, j)] + d)
				if m > 0 {
					v = min(v, p[sky_slot(i, j - k)] + d)
					if n > 0 do v = min(v, p[sky_slot(i - k, j - k)] + d * math.SQRT_TWO)
					if n < SKY_N - 1 do v = min(v, p[sky_slot(i + k, j - k)] + d * math.SQRT_TWO)
				}
				p[sky_slot(i, j)] = v
			}
		}
	}
	if sign < 0 do for &v in p do v = -v
}

// A ring's pool, whole
@(private = "file")
pool_ring :: proc(l: ^Land, r: int) {
	if r < POOL_FIRST {
		c := l.job.centre[r] / 2
		lo, hi := c - SKY_N / 2, c + SKY_N / 2
		g, p, wide := l.pool[POOL_FIRST], l.pool[r], 1 << uint(POOL_FIRST - r)
		for j in lo.y ..< hi.y do for i in lo.x ..< hi.x {
			a, b := i >> uint(POOL_FIRST - r), j >> uint(POOL_FIRST - r)
			u, v := f32(i - a * wide) / f32(wide), f32(j - b * wide) / f32(wide)
			p[sky_slot(i, j)] = math.lerp(math.lerp(g[sky_slot(a, b)], g[sky_slot(a + 1, b)], u), math.lerp(g[sky_slot(a, b + 1)], g[sky_slot(a + 1, b + 1)], u), v)
		}
		return
	}
	envelope(l, r, &l.low, POOL_RISE, 1)
	copy(l.pool[r], l.low[r])
	if l.valley[0] <= 0 do return
	envelope(l, r, &l.rim, RIM_FALL, -1)
	for &v, i in l.pool[r] do v -= l.valley[1] * (1 - math.smoothstep(f32(0.7), f32(1.3), (l.rim[r][i] - l.low[r][i]) / l.valley[0]))
}

// A job's: after its heights and shadows
@(private)
sky_making :: proc(l: ^Land) {
	j := &l.job
	j.sky_rings = {}
	clear(&j.sky_rows)
	if !l.skies do return
	j.most = l.most
	for b in j.boxes do j.most = max(j.most, b.y[1])
	add :: proc(l: ^Land, r: int, lo, hi: [2]int) {
		c := l.job.centre[r] / 2
		lo, hi :=
			[2]int{max(lo.x, c.x - SKY_N / 2), max(lo.y, c.y - SKY_N / 2)},
			[2]int{min(hi.x, c.x + SKY_N / 2), min(hi.y, c.y + SKY_N / 2)}
		if lo.x >= hi.x do return
		for y in lo.y ..< hi.y do append(&l.job.sky_rows, Sky_Row{r, y, lo.x, hi.x})
	}
	for r in SKY_FIRST ..< RINGS do if j.sky_all {
		add(l, r, j.centre[r] / 2 - SKY_N / 2, j.centre[r] / 2 + SKY_N / 2)
		j.sky_rings += {r}
	}
	for b in j.blocks do if b.ring >= SKY_FIRST && !b.shade_only {
		j.sky_rings += {b.ring}
		if j.sky_all do continue
		wide := min(b.hi.x - b.lo.x, b.hi.y - b.lo.y, 128) / 2 // (a change is seen from round about it too)
		add(l, b.ring, {(b.lo.x - wide) >> 1, (b.lo.y - wide) >> 1}, {(b.hi.x + wide + 1) >> 1, (b.hi.y + wide + 1) >> 1})
	}
	if POOL_FIRST in j.sky_rings do for r in SKY_FIRST ..< POOL_FIRST do j.sky_rings += {r}
	on_all(l, len(j.sky_rows), sky_row)
	for r := RINGS - 1; r >= SKY_FIRST; r -= 1 do if r in j.sky_rings do pool_ring(l, r)
}

SKY_ROWS :: SKY_N + 1 // a ring's on the card: its first once more at the end, so that a smooth read goes over the seam

// A ring as the card keeps it: four half floats a point: hidden, sunny, the pool in 16 m and the rest of it
@(private)
sky_pack :: proc(l: ^Land, r: int, out: []f32) {
	for v, i in l.sky[r] {
		p := l.pool[r][i]
		tall := 16 * math.round(p / 16)
		out[2 * i] = transmute(f32)(half(v[0]) | half(v[1]) << 16)
		out[2 * i + 1] = transmute(f32)(half(tall) | half(p - tall) << 16)
	}
	copy(out[2 * SKY_N * SKY_N:], out[:2 * SKY_N])
}

// The pool under a place
pool_at :: proc(l: ^Land, p: [2]f32) -> f32 {
	if !l.skies do return 0
	for r in SKY_FIRST ..< RINGS {
		q := p / (2 * spacing(r))
		i, j := int(math.floor(q.x)), int(math.floor(q.y))
		c := l.centre[r] / 2
		if i < c.x - SKY_N / 2 || j < c.y - SKY_N / 2 || i + 1 >= c.x + SKY_N / 2 || j + 1 >= c.y + SKY_N / 2 do continue
		u, v, g := q.x - f32(i), q.y - f32(j), l.pool[r]
		a, b :=
			math.lerp(g[sky_slot(i, j)], g[sky_slot(i + 1, j)], u),
			math.lerp(g[sky_slot(i, j + 1)], g[sky_slot(i + 1, j + 1)], u)
		return math.lerp(a, b, v)
	}
	return 0
}
