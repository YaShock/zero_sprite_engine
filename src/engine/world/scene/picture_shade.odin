// What sun a far object's own small detail keeps off (scene/pictures.odin): beams throw shadows on the plaster, bricks into the joints,
// tiles on tiles, a stone's relief on itself, all smaller than a picture's square, and its shadow is looked up one square off the surface.
// (2026-12-27: without it timber, brick and stone walls were 10 to 20% too light.) Measured for one sun a picture: k in
//   the share of the sun left = 1 / (1 + k tan(the angle between the facing and the sun))
// which holds for any other sun, moon or hour (lib/picture.slang's picture_open).
package scene

import "core:math"
import "core:math/linalg"

SHADE_MOST :: f32(2) // k, at most
@(private = "file")
CELL :: f32(0.25) // m
@(private = "file")
BLOCKS :: PICTURE_SIDE / 2 // measured for 2 x 2 squares together

Shade_Grid :: struct {
	// which shapes are where: short rays towards the sun meet a few of them
	proto: ^Prototype,
	lo:    [3]f32,
	n:     [3]int,
	first: []i32,
	list:  []i32,
	box:   [][2][3]f32, // the shapes' bounds
}

shade_grid_make :: proc(proto: ^Prototype, clear_: []bool, lo, hi: [3]f32) -> (g: Shade_Grid) {
	g.proto, g.lo = proto, lo - CELL
	for k in 0 ..< 3 do g.n[k] = int((hi[k] - lo[k]) / CELL) + 3
	g.first = make([]i32, g.n.x * g.n.y * g.n.z + 1)
	g.box = make([][2][3]f32, len(proto.shapes))
	for s, i in proto.shapes do g.box[i][0], g.box[i][1] = shape_bounds(s)
	for pass in 0 ..< 2 {
		for s, i in proto.shapes[:proto.traced] do if !clear_[i] {
			slo, shi := shape_bounds(s)
			a, b := shade_cell(&g, slo), shade_cell(&g, shi)
			if slo.x > hi.x + CELL || slo.y > hi.y + CELL || slo.z > hi.z + CELL || shi.x < g.lo.x || shi.y < g.lo.y || shi.z < g.lo.z do continue
			for z in a.z ..= b.z do for y in a.y ..= b.y do for x in a.x ..= b.x {
				c := (z * g.n.y + y) * g.n.x + x
				if pass == 1 do g.list[g.first[c]] = i32(i)
				g.first[c] += 1
			}
		}
		if pass == 0 {
			sum: i32
			for &f in g.first do f, sum = sum, sum + f
			g.list = make([]i32, sum)
		}
	}
	for c := len(g.first) - 1; c > 0; c -= 1 do g.first[c] = g.first[c - 1]
	g.first[0] = 0
	return
}

shade_grid_destroy :: proc(g: ^Shade_Grid) {
	delete(g.first)
	delete(g.list)
	delete(g.box)
}

@(private = "file")
shade_cell :: proc(g: ^Shade_Grid, p: [3]f32) -> (c: [3]int) {
	for k in 0 ..< 3 do c[k] = clamp(int((p[k] - g.lo[k]) / CELL), 0, g.n[k] - 1)
	return
}

@(private = "file")
shaded :: proc(g: ^Shade_Grid, ray: Tree_Ray, o, d: [3]f32, reach: f32) -> bool {
	lo, hi := linalg.min(o, o + d * reach), linalg.max(o, o + d * reach)
	a, b := shade_cell(g, lo), shade_cell(g, hi)
	for z in a.z ..= b.z do for y in a.y ..= b.y do for x in a.x ..= b.x {
		c := (z * g.n.y + y) * g.n.x + x
		for i in g.list[g.first[c]:g.first[c + 1]] {
			q := &g.box[i]
			if q[0].x > hi.x || q[1].x < lo.x || q[0].y > hi.y || q[1].y < lo.y || q[0].z > hi.z || q[1].z < lo.z do continue
			if _, _, ok := ray(g.proto.shapes[i], o, d, reach); ok do return true
		}
	}
	return false
}

// k of each 2 x 2 squares (-1: nothing there). step: a square's side, how far off the surface the frame's own shadow starts
shade_measure :: proc(
	g: ^Shade_Grid,
	ray: Tree_Ray,
	v: Picture_Rays,
	painted: []Painted,
	step: f32,
) -> []f32 {
	Block :: struct {
		sent, light, h, met: f32, // the light really sent on, and what the picture's colour stands for
		n:                   [3]f32,
	}
	blocks := make([]Block, BLOCKS * BLOCKS)
	defer delete(blocks)
	for p, i in v.rays do if p.shape >= 0 && (i % v.w + i / v.w) & 1 == 0 {
		b := &blocks[(i / v.w / (2 * FINE)) * BLOCKS + i % v.w / (2 * FINE)]
		q := painted[i]
		lum := linalg.dot(q.color, [3]f32{0.2126, 0.7152, 0.0722})
		b.light += lum
		b.n += q.n
		b.h += v.back - p.t
		b.met += 1
		face := linalg.dot(p.n, v.sun)
		if face <= 0 || linalg.dot(q.n, v.sun) <= 0 do continue
		at := v.u * (v.corner.x + (f32(i % v.w) + 0.5) * v.step) + v.v * (v.corner.y + (f32(i / v.w) + 0.5) * v.step) + v.d * (v.back - p.t)
		if !shaded(g, ray, at + p.n * 2e-3, v.sun, step / max(face, 0.2)) do b.sent += lum * q.open * linalg.dot(q.n, v.sun)
	}
	k := make([]f32, len(blocks))
	sum, got: f32
	for y in 0 ..< BLOCKS do for x in 0 ..< BLOCKS {
		b := blocks[y * BLOCKS + x]
		k[y * BLOCKS + x] = -1
		if b.met == 0 do continue
		all: Block
		for j in max(y - 1, 0) ..= min(y + 1, BLOCKS - 1) do for i in max(x - 1, 0) ..= min(x + 1, BLOCKS - 1) { 	// with its neighbours on the same face
			o := blocks[j * BLOCKS + i]
			if o.met == 0 || abs(o.h / o.met - b.h / b.met) > 0.5 + step || linalg.dot(o.n, b.n) < 0.8 * linalg.length(o.n) * linalg.length(b.n) do continue
			all.sent, all.light, all.met, all.n = all.sent + o.sent, all.light + o.light, all.met + o.met, all.n + o.n
		}
		to_sun := linalg.dot(linalg.normalize(all.n), v.sun)
		if all.met == 0 || to_sun < 0.2 || all.light <= 0 do continue // (it faces away: this sun can't tell)
		left := clamp(all.sent / (all.light * linalg.length(all.n) / all.met * to_sun), 0.1, 1)
		one := clamp((1 / left - 1) / max(math.sqrt(1 - to_sun * to_sun) / to_sun, 0.2), 0, SHADE_MOST)
		k[y * BLOCKS + x] = one
		sum, got = sum + one, got + 1
	}
	for &q, i in k do if q < 0 && blocks[i].met > 0 do q = sum / max(got, 1)
	return k
}

shade_at :: proc(k: []f32, x, y, level: int) -> f32 {
	n := max(1, (1 << uint(level)) / 2)
	a, b := x if level > 0 else x / 2, y if level > 0 else y / 2
	sum, got: f32
	for j in b * n ..< (b + 1) * n do for i in a * n ..< (a + 1) * n do if q := k[j * BLOCKS + i]; q >= 0 do sum, got = sum + q, got + 1
	return sum / max(got, 1)
}
