// Cost follows size, stage 2: how many shapes each of a scene's objects would draw at each distance (scene/tree.odin).
// No graphics card, no picture of the engine's.
//   odin run src/tools/world_count -- [scene.json] [object's name, part of it] [folder: pictures of the stand-ins against the full model]
package main

import "../../engine/world"
import "../../engine/world/scene"
import sh "../../engine/world/shape"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:time"

FOCAL :: 865.5 // drawn pixels: 1440p at 85%, 70.53 degrees
VIEWS :: [8]int{0, 1, 2, 3, 6, 7, 8, 9} // the four sides, the four upper corners

main :: proc() {
	path := os.args[1] if len(os.args) > 1 else "assets/scenes/town_cycle_fullmoon.json"
	only := os.args[2] if len(os.args) > 2 else ""
	folder := os.args[3] if len(os.args) > 3 else ""
	s, ok := scene.load(path)
	if !ok do os.exit(1)
	done: map[string]bool
	for &p in s.protos {
		if p.exact || !strings.contains(p.name, only) || p.name in done do continue
		done[p.name] = true
		count(&s, &p, folder)
	}
}

count :: proc(s: ^scene.Scene, p: ^scene.Prototype, folder: string) {
	start := time.tick_now()
	shapes := p.shapes[:]
	colors, pinned := scene.tree_colors(s, shapes)
	t := scene.tree_build(shapes, colors, pinned, world.shape_ray)
	defer scene.tree_destroy(&t)
	n_pinned := 0
	for n in t.nodes do if n.pinned do n_pinned += 1
	e := p.hi - p.lo
	fmt.printfln(
		"\n%s: %.1f x %.1f x %.1f m, %d shapes, %d seen from anywhere (%d glass or glowing: never joined), %d parts; looked at by %.1f cm, %.1f s",
		p.name,
		e.x,
		e.y,
		e.z,
		len(shapes),
		t.seen,
		n_pinned,
		len(t.nodes) - t.seen,
		t.step * 100,
		time.duration_seconds(time.tick_since(start)),
	)
	fmt.printfln(
		"%8s %9s %12s | %-26s | %-26s",
		"distance",
		"a pixel",
		"pixels",
		"1 pixel lost at most",
		"2 pixels",
	)
	fmt.printfln(
		"%8s %9s %12s | %8s %8s %8s | %8s %8s %8s",
		"",
		"",
		"covered",
		"drawn",
		"in view",
		"px each",
		"drawn",
		"in view",
		"px each",
	)
	for d in ([]f32{25, 50, 100, 150, 200, 300, 400, 600, 800, 1600}) {
		px := d / FOCAL
		covered: f32
		for v in VIEWS do covered += t.covered[v] / 8
		covered /= px * px
		fmt.printf("%6.0f m %6.1f cm %12.0f", d, px * 100, covered)
		for lost in ([]f32{1, 2}) {
			cut := scene.tree_cut(&t, lost * px)
			facing := 0
			for v in VIEWS do for i in cut do if t.nodes[i].views & (1 << u32(v)) != 0 do facing += 1
			in_view := f32(facing) / 8
			fmt.printf(" | %8d %8.0f %8.1f", len(cut), in_view, covered / max(in_view, 1))
		}
		{ 	// what keeps the drawn ones from being joined further
			why: [scene.Tree_Loss]int
			for i in scene.tree_cut(&t, px) do if q := t.nodes[i].parent; q >= 0 do why[t.nodes[q].why] += 1
			fmt.print(" |", why)
		}
		fmt.println()
		if folder != "" && (d == 150 || d == 300 || d == 600) do compare(&t, shapes, colors, p.lo, p.hi, px, fmt.tprintf("%s/%s_%.0f", folder, strings.trim_right(p.name, "#0"), d), int(d))
		free_all(context.temp_allocator)
	}
}

Square :: struct {
	color, n: [3]f32,
	met:      f32, // how much of it is covered
}
pictures: []Picture

square :: proc(b: sh.Shape, hit: [3]f32, side: int) -> Square {
	l := (linalg.transpose(b.turn) * (hit - b.center)) / b.size
	N :: scene.TREE_SQUARES
	x, y := l[(side / 2 + 1) % 3], l[(side / 2 + 2) % 3]
	fx, fy := clamp((x + 1) / 2 * N - 0.5, 0, N - 1), clamp((y + 1) / 2 * N - 0.5, 0, N - 1)
	x0, y0 := int(fx), int(fy)
	s: Square // between its four nearest squares, each as much as it is covered
	for k in 0 ..< 4 {
		i, j := k & 1, k >> 1
		q := pictures[b.material].at[side][min(y0 + j, N - 1)][min(x0 + i, N - 1)]
		w :=
			(fx - f32(x0) if i == 1 else 1 - fx + f32(x0)) *
			(fy - f32(y0) if j == 1 else 1 - fy + f32(y0)) *
			q.met
		s.color += q.color * w
		s.n += q.n * w
		s.met += w
	}
	if s.met > 0 do s.color, s.n = s.color / s.met, s.n / s.met
	return s
}

// A stand-in's ray: through its picture's holes
stand_ray :: proc(b: sh.Shape, o, dir: [3]f32, t_max: f32) -> (t: f32, n: [3]f32, ok: bool) {
	t, n, ok = world.shape_ray(b, o, dir, t_max)
	if !ok || !pictures[b.material].on do return
	q := linalg.transpose(b.turn) * n
	e := linalg.abs(q)
	ax := 0 if e.x >= e.y && e.x >= e.z else 1 if e.y >= e.z else 2
	if square(b, o + dir * t, 2 * ax + (0 if q[ax] >= 0 else 1)).met < 0.5 do ok = false
	return
}

Picture :: struct {
	on: bool,
	at: [6][scene.TREE_SQUARES][scene.TREE_SQUARES]Square,
}

// What a stand-in's sides wear: the real shapes under it, met straight on, four rays a square
paint :: proc(t: ^scene.Tree, i: int, shapes: []sh.Shape, colors: [][3]f32) -> (pic: Picture) {
	pic.on = true
	n := &t.nodes[i]
	under := make([dynamic]int, context.temp_allocator)
	scene.tree_leaves(t, i, &under)
	N :: scene.TREE_SQUARES
	box := scene.tree_box(n)
	// its neighbours, where their surface lies as near to its sides as its own may: the pictures agree where they overlap
	own := make(map[int]bool, context.temp_allocator)
	for k in under do own[k] = true
	beside := make([dynamic]int, context.temp_allocator)
	blo, bhi := scene.shape_bounds(box)
	for s, k in shapes do if !own[k] {
		slo, shi := scene.shape_bounds(s)
		if g := linalg.max(slo - bhi, blo - shi); max(g.x, g.y, g.z) < n.loss do append(&beside, k)
	}
	out := n.loss + 0.5 // the surface may lie this far outside the box, or behind it
	for side in 0 ..< 6 {
		ax := side / 2
		a1, a2 := (ax + 1) % 3, (ax + 2) % 3
		dir: [3]f32
		dir[ax] = -1 if side % 2 == 0 else 1
		for y in 0 ..< N do for x in 0 ..< N {
			sum: Square
			met: f32
			for r in 0 ..< 4 {
				o: [3]f32
				o[a1] = box.size[a1] * ((f32(x) + 0.25 + 0.5 * f32(r & 1)) * 2 / N - 1)
				o[a2] = box.size[a2] * ((f32(y) + 0.25 + 0.5 * f32(r >> 1)) * 2 / N - 1)
				o[ax] = -dir[ax] * (box.size[ax] + out)
				best: f32 = out + 2 * box.size[ax] + n.loss + 0.05
				who := -1
				bn: [3]f32
				from, to := n.mid + n.turn * o, n.turn * dir
				for k in under do if d, nn, ok := world.shape_ray(shapes[k], from, to, best); ok do best, who, bn = d, k, nn
				for k in beside do if d, nn, ok := world.shape_ray(shapes[k], from, to, best); ok && abs(d - out) < n.loss + t.step do best, who, bn = d, k, nn
				if who < 0 do continue
				if !scene.tree_seen(t, who, from + to * best, bn) do continue // hidden: a wall's top under the roof
				sum.color += colors[who]
				sum.n += bn
				met += 1
			}
			if met > 0 do pic.at[side][y][x] = {sum.color / met, sum.n / met, met / 4}
		}
	}
	return
}

// The cut against the full model, seen from an upper corner: both shaded alike, averaged over the pixels of that distance
compare :: proc(
	t: ^scene.Tree,
	shapes: []sh.Shape,
	colors: [][3]f32,
	lo, hi: [3]f32,
	px: f32,
	name: string,
	dist: int,
) {
	cut := scene.tree_cut(t, px)
	boxes := make([]sh.Shape, len(cut), context.temp_allocator)
	for i, k in cut do boxes[k] = shapes[t.nodes[i].shape] if t.nodes[i].shape >= 0 else scene.tree_box(&t.nodes[i])
	d := scene.tree_dir(6)
	fine := px / max(math.ceil(px / t.step), 4)
	a, w, h, _, _ := scene.tree_view(shapes, world.shape_ray, d, lo - 0.2, hi + 0.2, fine)
	pictures = make([]Picture, len(cut), context.temp_allocator)
	for i, j in cut {
		if t.nodes[i].shape < 0 do pictures[j] = paint(t, i, shapes, colors)
		boxes[j].material = j
	}
	b, _, _, corner, back := scene.tree_view(boxes, stand_ray, d, lo - 0.2, hi + 0.2, fine)
	full, holes, extra: int // of the finely seen pixels
	for p, i in a {
		if p.shape >= 0 do full += 1
		if p.shape >= 0 && b[i].shape < 0 do holes += 1
		if p.shape < 0 && b[i].shape >= 0 do extra += 1
	}
	k := int(px / fine + 0.5)
	W, H := w / k, h / k
	sun := linalg.normalize([3]f32{0.8, 0.6, 0.1})
	light :: proc(c, n, sun: [3]f32) -> [3]f32 {return(
			c *
			(0.25 + 0.1 * n.y + 1.2 * max(linalg.dot(n, sun), 0)) \
		)}
	SKY :: [3]f32{0.25, 0.4, 0.7}
	BIG := max(720 / H, 1)
	out := make([]u8, W * BIG * 2 * H * BIG * 3, context.temp_allocator)
	sum, sum_b: [3]f32
	off := make([dynamic]f32, context.temp_allocator)
	for y in 0 ..< H do for x in 0 ..< W {
		c: [2][3]f32
		hits: [2]int
		for j in 0 ..< k do for i in 0 ..< k {
			at := ((H - 1 - y) * k + j) * w + x * k + i
			for m in 0 ..< 2 {
				p := (a if m == 0 else b)[at]
				if p.shape < 0 {
					c[m] += SKY
					continue
				}
				hits[m] += 1
				if m == 0 do c[m] += light(colors[p.shape], p.n, sun)
				else {
					n := &t.nodes[cut[p.shape]]
					if n.shape >= 0 do c[m] += light(colors[n.shape], p.n, sun)
					else {
						q := linalg.transpose(n.turn) * p.n
						e := linalg.abs(q)
						ax := 0 if e.x >= e.y && e.x >= e.z else 1 if e.y >= e.z else 2
						side := 2 * ax + (0 if q[ax] >= 0 else 1)
						u, v := scene.tree_axes(d)
						fx, fy := f32(x * k + i) + 0.5, f32((H - 1 - y) * k + j) + 0.5
						hit := u * (corner.x + fx * fine) + v * (corner.y + fy * fine) + d * (back - p.t)
						sq := square(boxes[p.shape], hit, side)
						c[m] += light(sq.color, sq.n if sq.n != {} else p.n, sun)
					}
				}
			}
		}
		v: [2][3]f32
		for m in 0 ..< 2 do for q in 0 ..< 3 do v[m][q] = 255 * math.pow(min(c[m][q] / f32(k * k), 1), 1 / 2.2)
		if hits[0] + hits[1] > 0 {
			sum += v[0]
			sum_b += v[1]
			e := linalg.abs(v[0] - v[1])
			append(&off, max(e.x, e.y, e.z))
		}
		for m in 0 ..< 2 do for j in 0 ..< BIG do for i in 0 ..< BIG {
			o := ((y * BIG + j) * W * BIG * 2 + m * W * BIG + x * BIG + i) * 3
			for q in 0 ..< 3 do out[o + q] = u8(v[m][q] + 0.5)
		}
	}
	mean := (sum_b - sum) / f32(max(len(off), 1))
	over8, over20: int
	for x in off {
		if x > 8 do over8 += 1
		if x > 20 do over20 += 1
	}
	fmt.printf(
		"   <- %d pixels: tone %+.1f %+.1f %+.1f levels, over 8: %.1f%%, over 20: %.1f%%, holes %.2f%%, too much %.2f%%",
		len(off),
		mean.x,
		mean.y,
		mean.z,
		100 * f32(over8) / f32(len(off)),
		100 * f32(over20) / f32(len(off)),
		100 * f32(holes) / f32(full),
		100 * f32(extra) / f32(full),
	)
	f := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&f, "P6\n%d %d\n255\n", W * BIG * 2, H * BIG)
	data := make([dynamic]u8, context.temp_allocator)
	append(&data, ..transmute([]u8)strings.to_string(f))
	append(&data, ..out)
	_ = os.write_entire_file(fmt.tprintf("%s.ppm", name), data[:])
	fmt.println()
}
