package main

import "../../engine/world"
import "../../engine/world/scene"
import sh "../../engine/world/shape"
import "core:math"
import "core:math/linalg"

// One picture of the whole object from each of 64 directions of the upper half (8 x 8 on an octahedron, the rim level with the ground):
// colour, facing, depth, cover. A ray is followed through the depths of the picture nearest to its own direction; the next one is blended
// in where they change over, and asked where the first can't see.
GRID :: 8
SIDE :: 128 // squares
LEVELS :: 4 // 128, 64, 32, 16: a square is half a pixel to a pixel

Whole_Square :: struct {
	color, n: [3]f32,
	h, met:   f32, // how far towards the eye, how much is covered
}
Whole :: struct {
	d, u, v: [3]f32,
	corner:  [2]f32,
	step:    f32,
	at:      [LEVELS][SIDE * SIDE]Whole_Square,
	lo, hi:  f32, // of h
}
BAND :: f32(0.15) // how near two directions must be to be blended
BIAS :: f32(0.5) // squares to a pixel
SHARP :: f32(0.5)
wholes: [GRID * GRID]^Whole

whole_dir :: proc(k: int) -> [3]f32 {
	a, b := f32(k % GRID) / (GRID - 1) * 2 - 1, f32(k / GRID) / (GRID - 1) * 2 - 1 // (its rim: level with the ground)
	x, z := (a + b) / 2, (a - b) / 2
	return linalg.normalize([3]f32{x, 1 - abs(x) - abs(z), z})
}

// The three pictures round a direction, and how much of each
whole_near :: proc(to_eye: [3]f32) -> (k: [3]int, w: [3]f32) {
	d := to_eye
	d.y = max(d.y, 0)
	d /= abs(d.x) + d.y + abs(d.z)
	x, y := (d.x + d.z + 1) / 2 * (GRID - 1), (d.x - d.z + 1) / 2 * (GRID - 1)
	i, j := clamp(int(x), 0, GRID - 2), clamp(int(y), 0, GRID - 2)
	fx, fy := x - f32(i), y - f32(j)
	k = {j * GRID + i, 0, (j + 1) * GRID + i + 1}
	if fx > fy do k[1], w = j * GRID + i + 1, {1 - fx, fx - fy, fy}
	else do k[1], w = (j + 1) * GRID + i, {1 - fy, fy - fx, fx}
	return
}

whole_get :: proc(best: int, shapes: []sh.Shape, colors: [][3]f32, lo, hi: [3]f32) -> ^Whole {
	if wholes[best] != nil do return wholes[best]
	o := new(Whole)
	wholes[best] = o
	o.d = whole_dir(best)
	o.u, o.v = scene.tree_axes(o.d)
	a, b := [2]f32{1e30, 1e30}, [2]f32{-1e30, -1e30}
	for c in 0 ..< 8 {
		p := [3]f32 {
			hi.x if c & 1 != 0 else lo.x,
			hi.y if c & 2 != 0 else lo.y,
			hi.z if c & 4 != 0 else lo.z,
		}
		q := [2]f32{linalg.dot(p, o.u), linalg.dot(p, o.v)}
		a, b = linalg.min(a, q), linalg.max(b, q)
	}
	FINE :: 3
	o.step = max(b.x - a.x, b.y - a.y) / (SIDE - 0.5)
	img, w, h, corner, back := scene.tree_view(
		shapes,
		world.shape_ray,
		o.d,
		lo,
		hi,
		o.step / FINE,
		context.allocator,
	)
	defer delete(img)
	o.corner, o.lo, o.hi = corner, 1e30, -1e30
	for p, i in img do if p.shape >= 0 {
		q := &o.at[0][(i / w / FINE) * SIDE + i % w / FINE]
		q.color += colors[p.shape]
		q.n += p.n
		q.h += back - p.t
		q.met += 1
	}
	for &q in o.at[0] do if q.met > 0 {
		q.color, q.n, q.h = q.color / q.met, q.n / q.met, q.h / q.met
		q.met /= FINE * FINE
		o.lo, o.hi = min(o.lo, q.h), max(o.hi, q.h)
	}
	for l in 1 ..< LEVELS {
		n := SIDE >> uint(l)
		for y in 0 ..< n do for x in 0 ..< n {
			q := &o.at[l][y * n + x]
			for k in 0 ..< 4 {
				p := o.at[l - 1][(2 * y + k / 2) * 2 * n + 2 * x + k % 2]
				q.color += p.color * p.met
				q.n += p.n * p.met
				q.h += p.h * p.met
				q.met += p.met
			}
			if q.met > 0 do q.color, q.n, q.h = q.color / q.met, q.n / q.met, q.h / q.met
			q.met /= 4
		}
	}
	// sharpened once, against what reading between the squares softens: only within one surface
	for l in 0 ..< LEVELS {
		n := SIDE >> uint(l)
		soft := make([][3]f32, n * n)
		defer delete(soft)
		for y in 0 ..< n do for x in 0 ..< n {
			q := &o.at[l][y * n + x]
			sum, w := q.color, f32(1)
			for d in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
				i, j := x + d.x, y + d.y
				if i < 0 || j < 0 || i >= n || j >= n do continue
				if p := &o.at[l][j * n + i]; p.met > 0.5 && abs(p.h - q.h) < 0.5 + o.step * f32(int(1) << uint(l)) do sum, w = sum + p.color, w + 1
			}
			soft[y * n + x] = sum / w
		}
		for &q, k in o.at[l][:n * n] do if q.met > 0 do q.color = linalg.max(q.color + (q.color - soft[k]) * SHARP, q.color * 0.3)
	}
	return o
}

Met :: enum {
	Sky, // passed beside it
	Hidden, // went behind something this picture was taken over: it can't tell
	Hit,
}

// The three pictures together: those that can't tell have no say
whole_blend :: proc(
	o: [3]^Whole,
	w: [3]f32,
	level: int,
	fade: f32,
	eye, dir: [3]f32,
) -> (
	c, n: [3]f32,
	ok: bool,
) {
	got, sky: f32
	// the nearest almost alone; the next only where they change over; the others where these can't tell
	most := max(w.x, w.y, w.z)
	near: [3]f32
	for k in 0 ..< 3 do near[k] = max(w[k] - most + BAND, 0)
	for turn in 0 ..< 2 {
		if turn == 1 && got + sky > 0 do break
		for k in 0 ..< 3 {
			w := near if turn == 0 else w
			if w[k] <= 0 || (turn == 1 && near[k] > 0) do continue
			ck, nk, met := whole_ray(o[k], level, fade, eye, dir)
			switch met {
			case .Hit:
				c += ck * w[k]
				n += nk * w[k]
				got += w[k]
			case .Hidden:
			case .Sky:
				sky += w[k]
			}
		}
	}
	if got > 0 && got >= sky do return c / got, n / got, true
	return
}

whole_ray :: proc(o: ^Whole, level: int, fade: f32, eye, dir: [3]f32) -> (c, n: [3]f32, met: Met) {
	STEPS :: 24
	SIDE := SIDE >> uint(level)
	step := o.step * f32(int(1) << uint(level))
	down := -linalg.dot(dir, o.d)
	from := linalg.dot(eye, o.d)
	// how far the ray is over the surface at the height h; 1e30: nothing there
	over_at :: proc(
		o: ^Whole,
		level, SIDE: int,
		step: f32,
		eye, dir: [3]f32,
		from, down, h: f32,
	) -> (
		over, x, y: f32,
	) {
		p := eye + dir * ((from - h) / down)
		x, y = (linalg.dot(p, o.u) - o.corner.x) / step, (linalg.dot(p, o.v) - o.corner.y) / step
		i, j := int(math.floor(x)), int(math.floor(y))
		if i < 0 || j < 0 || i >= SIDE || j >= SIDE do return 1e30, x, y
		q := &o.at[level][j * SIDE + i]
		return h - q.h if q.met >= 0.5 else 1e30, x, y
	}
	gap := (o.hi - o.lo + 2 * step) / STEPS
	h := o.hi + step
	was: f32 = 1e30
	for _ in 0 ..= STEPS {
		over, x, y := over_at(o, level, SIDE, step, eye, dir, from, down, h)
		if over <= 0 && (was > 0) {
			a, b := h + gap, h // over it at a, under it at b
			for _ in 0 ..< 5 {
				m := (a + b) / 2
				if ov, _, _ := over_at(o, level, SIDE, step, eye, dir, from, down, m); ov <= 0 do b = m
				else do a = m
			}
			over, x, y = over_at(o, level, SIDE, step, eye, dir, from, down, b)
			top := b - over
			c, n = 0, 0
			for lv in 0 ..< 2 { 	// the colour fades into the next coarser copy's: no jump where they change
				l := level + lv
				share := fade if lv == 1 else 1 - fade
				if share == 0 || l >= LEVELS do continue
				side := SIDE >> uint(lv)
				px, py := x / f32(1 + lv) - 0.5, y / f32(1 + lv) - 0.5
				x0, y0 := int(math.floor(px)), int(math.floor(py))
				w: f32
				cl, nl: [3]f32
				for k in 0 ..< 4 {
					i, j := x0 + k & 1, y0 + k >> 1
					if i < 0 || j < 0 || i >= side || j >= side do continue
					q := &o.at[l][j * side + i]
					if q.met == 0 || abs(q.h - top) > 0.5 + step * f32(1 + lv) do continue // (another surface, nearer or further)
					g :=
						(px - f32(x0) if k & 1 == 1 else 1 - px + f32(x0)) *
						(py - f32(y0) if k >> 1 == 1 else 1 - py + f32(y0)) *
						q.met
					cl += q.color * g
					nl += q.n * g
					w += g
				}
				if w <= 0 do cl, nl, w = o.at[level][clamp(int(y), 0, SIDE - 1) * SIDE + clamp(int(x), 0, SIDE - 1)].color, o.at[level][clamp(int(y), 0, SIDE - 1) * SIDE + clamp(int(x), 0, SIDE - 1)].n, 1
				c += cl / w * share
				n += nl / w * share
			}
			if over > -0.3 - step / 2 do return c, n, .Hit
			met = .Hidden // it came out from behind an edge: go on, there may be a surface it does meet
		}
		was = over
		h -= gap
	}
	return
}
