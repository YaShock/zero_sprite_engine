// The terrain's own shadow (LARGE_TERRAIN.md, stage 3): for every point the height up to which it stands in the land's shadow, for the
// upper and the lower rim of the sun (or moon). Whatever is lower is dark: ground, house, air, with one read (lib/land.slang's land_sun).
// - Swept from the sun's side: a point takes what stands or shades one line nearer the sun, lowered by the sun's slope over that step.
//   So a point costs the same under a low sun as under a high one.
// - Rings from the widest to the nearest: what comes in over a ring's edge is the next ring's.
// - New strips are swept as their heights are made; after a change of the ground or the sun everything is, and what came out different is sent.
// Kept: metres above the sea here, above the point's own ground on the card (half floats; a quake lifts both, and the ground is never in its own way).
package land

import "core:math"

Sun :: struct {
	on:  bool,
	dir: [2]f32, // towards it, in plan, length 1
	tan: [2]f32, // the slope of its upper and its lower rim
}

// to: towards the light (length 1); wide: degrees across. Something else than now: swept anew
sun_set :: proc(l: ^Land, on: bool, to: [3]f32, wide: f32) {
	s: Sun
	if flat := math.sqrt(to.x * to.x + to.z * to.z); on && to.y > 0 && flat > 1e-4 {
		up, half := math.atan2(to.y, flat), wide / 2 * math.RAD_PER_DEG
		s = {
			true,
			{to.x, to.z} / flat,
			{math.tan(min(up + half, 1.55)), math.tan(max(up - half, 0.002))},
		}
	}
	if s == l.sun do return
	l.sun, l.sun_new = s, true
}

@(private)
Sweep :: struct {
	along, sign: int, // the lines follow one another along x (0) or z (1), the one nearer the sun is line + sign
	i:           int, // a point's place in that line: i, with share t of the next
	t:           f32,
	drop:        [2]f32, // over one step, the nearest ring's
}

@(private)
sweep_of :: proc(s: Sun) -> (w: Sweep) {
	w.along = 0 if abs(s.dir.x) > abs(s.dir.y) else 1
	a, b := s.dir[w.along], s.dir[1 - w.along]
	w.sign = 1 if a > 0 else -1
	f := b / abs(a)
	w.i = int(math.floor(f))
	w.t = f - f32(w.i)
	w.drop = s.tan * (FINEST * math.sqrt(1 + f * f))
	return
}

// Sweeps blocks of a ring, line by line from the sun's side through all of them together: a ring that moved along both axes has two new
// strips that read each other round their corner, and one made before the other took what the store had held there from far away
// (a shadow of nothing, 2026-12-27). spans: what came out different, a row each (points, hi not in it)
@(private)
shade_blocks :: proc(
	l: ^Land,
	w: Sweep,
	r: int,
	blocks: [][2][2]int,
	layer: int,
	spans: [][2]int = nil,
) {
	if len(blocks) == 0 do return
	h, s := l.h[layer][r], l.shade[layer][r]
	c := l.job.centre[r]
	a, b := w.along, 1 - w.along
	r_lo, r_hi := c - N / 2, c + N / 2
	drop := w.drop * f32(int(1) << uint(r))
	eps := 0.01 * f32(int(1) << uint(r))
	ka, kb := 1 if a == 0 else N, 1 if b == 0 else N // a step's, in the store
	tall: f32
	first, last := max(int), min(int)
	for q in blocks do first, last = min(first, q[0][a]), max(last, q[1][a])
	for step in 0 ..< last - first {
		m := last - 1 - step if w.sign > 0 else first + step
		m1 := m + w.sign
		inside := m1 >= r_lo[a] && m1 < r_hi[a]
		at0, from0 := (m & (N - 1)) * ka, (m1 & (N - 1)) * ka
		for q in blocks do if m >= q[0][a] && m < q[1][a] do for i in q[0][b] ..< q[1][b] {
			j := i + w.i
			v: [2]f32
			if inside && j >= r_lo[b] && j + 1 < r_hi[b] {
				p, q := from0 + (j & (N - 1)) * kb, from0 + ((j + 1) & (N - 1)) * kb
				x, y := s[p], s[q]
				x = {max(x[0], h[p]), max(x[1], h[p])}
				y = {max(y[0], h[q]), max(y[1], h[q])}
				v = x + (y - x) * w.t
			} else do v = shade_over(l, w, r + 1, layer, m1, f32(j) + w.t)
			v -= drop
			at := at0 + (i & (N - 1)) * kb
			if spans != nil && max(abs(v[0] - s[at][0]), abs(v[1] - s[at][1])) > eps {
				row, col := m, i
				if a == 0 do row, col = i, m
				sp := &spans[row & (N - 1)]
				sp[0], sp[1] = min(sp[0], col), max(sp[1], col + 1)
			}
			s[at] = v
			tall = max(tall, v[1] - h[at])
		}
	}
	if tall > 0 do l.job.dark += {r}
	l.job.tall[r] = max(l.job.tall[r], tall)
}

// What stands or shades at a place of the ring before (its line m, its place i), from ring r
@(private = "file")
shade_over :: proc(l: ^Land, w: Sweep, r, layer: int, m: int, i: f32) -> (v: [2]f32) {
	if r >= RINGS do return -1e5
	a, b := w.along, 1 - w.along
	c := l.job.centre[r]
	x, y := f32(m) / 2, i / 2
	x0, y0 := int(math.floor(x)), int(math.floor(y))
	for k in 0 ..< 4 {
		p: [2]int
		p[a], p[b] = x0 + (k & 1), y0 + (k >> 1)
		if p.x < c.x - N / 2 || p.y < c.y - N / 2 || p.x >= c.x + N / 2 || p.y >= c.y + N / 2 do return -1e5
		q := slot(p.x, p.y)
		share :=
			(x - f32(x0) if k & 1 == 1 else 1 - x + f32(x0)) *
			(y - f32(y0) if k >> 1 == 1 else 1 - y + f32(y0))
		e := l.shade[layer][r][q]
		v += share * [2]f32{max(e[0], l.h[layer][r][q]), max(e[1], l.h[layer][r][q])}
	}
	return
}

// A job's: after its heights
@(private)
shade_making :: proc(l: ^Land) {
	j := &l.job
	if l.shade[0][0] == nil || !j.sun.on do return
	w := sweep_of(j.sun)
	made := len(j.blocks)
	spans: [N][2]int
	strips: [dynamic][2][2]int
	defer delete(strips)
	for r := RINGS - 1; r >= 0; r -= 1 {
		for layer in 0 ..< l.layers {
			if j.shade_all[layer] {
				lo, hi := j.centre[r] - N / 2, j.centre[r] + N / 2
				for &s in spans do s = {max(int), min(int)} if l.swept else {lo.x, hi.x}
				shade_blocks(l, w, r, {{lo, hi}}, layer, spans[:])
				for y in lo.y ..< hi.y {
					s := spans[y & (N - 1)]
					if s[0] >= s[1] do continue
					append(&j.rows, Row{len(j.blocks), y})
					append(
						&j.blocks,
						Block {
							ring = r,
							lo = {s[0], y},
							hi = {s[1], y + 1},
							layers = {layer == 0, layer == 1},
							shade_only = true,
						},
					)
				}
			} else {
				clear(&strips)
				for b in j.blocks[:made] do if b.ring == r && b.layers[layer] do append(&strips, [2][2]int{b.lo, b.hi})
				shade_blocks(l, w, r, strips[:], layer)
			}
		}
	}
}

@(private)
half :: #force_inline proc "contextless" (x: f32) -> u32 { 	// as the card's half floats, rounded towards 0
	b := transmute(u32)(clamp(x, -65000, 65000) * 1.9259299443872359e-34)
	return (b >> 16) & 0x8000 | (b & 0x7fffffff) >> 13
}

// A row's part as the card keeps it
@(private)
shade_pack :: proc(l: ^Land, r, layer, at: int, out: []f32) {
	h, s := l.h[layer][r][at:], l.shade[layer][r][at:]
	for &o, i in out do o = transmute(f32)(half(s[i][0] - h[i]) | half(s[i][1] - h[i]) << 16)
}
