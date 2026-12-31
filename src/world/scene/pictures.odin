// Far objects (COST_FOLLOWS_SIZE.md, 3.3): a kind of object as the engine's own pictures of it, from 64 directions of the upper half
// (8 x 8 on an octahedron, the rim level with the ground): each square its colour, roughness, facing, depth and how much of it is
// covered. Made from the object's shapes at loading; drawn by lib/picture.slang, a far object one box.
package scene

import sh "../../shared/shape"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:sync"
import "core:thread"

PICTURE_GRID :: 8
PICTURE_VIEWS :: PICTURE_GRID * PICTURE_GRID
PICTURE_SIDE :: 128 // squares; and coarser copies of half that each
PICTURE_LEVELS :: 4
PICTURE_SHARP :: f32(0.5) // against what reading between the squares softens
PICTURE_SQUARES :: PICTURE_VIEWS * (128 * 128 + 64 * 64 + 32 * 32 + 16 * 16) // a kind's

Picture :: struct {
	views:   [PICTURE_VIEWS][4][4]f32, // per picture: towards the eye, a square's side (m); its right, and its corner that way; its up, likewise; the lowest and highest depth
	depths:  []u16, // what a ray follows: 0 nothing (or less than half covered), else the height towards the eye from the lowest to the highest
	squares: [][2]u32, // x: the colour's square roots (8 bits each), roughness, cover (4 bits each); y: the height (10 bits), how much sun its own small detail keeps off (6 bits: Shade_Grid), the facing (8 bits each, lib/scene.slang's octahedron)
	step:    f32, // the largest square's side
}

@(private)
FINE :: 3 // rays across a square
PICTURE_FINE_SIDE :: PICTURE_SIDE * FINE
PICTURE_THREADS :: 24 // at most

Picture_Rays :: struct {
	// a picture's, as tree_view has them
	rays:       []Tree_Pixel,
	w, h:       int,
	d, u, v:    [3]f32,
	corner:     [2]f32,
	step, back: f32,
	sun:        [3]f32,
}
Painted :: struct {
	// what a ray meets: its colour (linear), its facing with the relief, its roughness
	color, n: [3]f32,
	rough:    f32,
	open:     f32, // the sun its relief lets through (at Picture_Rays.sun)
}
// Gives what the rays meet the colours of their surfaces (world/picture_paint.odin); worker: which thread calls
Picture_Paint :: struct {
	run:  proc(user: rawptr, worker: int, proto: ^Prototype, v: Picture_Rays, out: []Painted),
	user: rawptr,
}

@(private = "file")
Square :: struct {
	color, n:      [3]f32,
	h, rough, met: f32,
}

// A level's first square, its pictures one after another
picture_level :: proc(level: int) -> (first: int) {
	for l in 0 ..< level do first += PICTURE_VIEWS * (PICTURE_SIDE >> uint(l)) * (PICTURE_SIDE >> uint(l))
	return
}

picture_dir :: proc(k: int) -> [3]f32 {
	a, b :=
		f32(k % PICTURE_GRID) / (PICTURE_GRID - 1) * 2 -
		1,
		f32(k / PICTURE_GRID) / (PICTURE_GRID - 1) * 2 -
		1
	x, z := (a + b) / 2, (a - b) / 2
	return linalg.normalize([3]f32{x, 1 - abs(x) - abs(z), z})
}

// The three pictures round the direction to the eye, the nearest first, and how much of each
picture_near :: proc(to_eye: [3]f32) -> (k: [3]int, w: [3]f32) {
	d := to_eye
	d.y = max(d.y, 0)
	d /= max(abs(d.x) + d.y + abs(d.z), 1e-6)
	x, y := (d.x + d.z + 1) / 2 * (PICTURE_GRID - 1), (d.x - d.z + 1) / 2 * (PICTURE_GRID - 1)
	i, j := clamp(int(x), 0, PICTURE_GRID - 2), clamp(int(y), 0, PICTURE_GRID - 2)
	fx, fy := x - f32(i), y - f32(j)
	k = {j * PICTURE_GRID + i, 0, (j + 1) * PICTURE_GRID + i + 1}
	if fx > fy do k[1], w = j * PICTURE_GRID + i + 1, {1 - fx, fx - fy, fy}
	else do k[1], w = (j + 1) * PICTURE_GRID + i, {1 - fy, fy - fx, fx}
	for a in 0 ..< 2 do for b in a + 1 ..< 3 do if w[b] > w[a] {
		w[a], w[b] = w[b], w[a]
		k[a], k[b] = k[b], k[a]
	}
	return
}

picture_destroy :: proc(p: ^Picture) {
	delete(p.depths)
	delete(p.squares)
}

// What of the object lies in the box lo, hi: all of it, or a piece (inside)
picture_make :: proc(
	s: ^Scene,
	proto: ^Prototype,
	lo, hi: [3]f32,
	inside: bool,
	ray: Tree_Ray,
	paint: Picture_Paint,
	p: ^Picture,
) {
	Job :: struct {
		proto:   ^Prototype,
		paint:   Picture_Paint,
		workers: int,
		grid:    Shade_Grid,
		colors:  [][3]f32,
		rough:   []f32,
		lo, hi:  [3]f32,
		inside:  bool,
		ray:     Tree_Ray,
		p:       ^Picture,
		next:    int,
	}
	job := Job {
		proto  = proto,
		paint  = paint,
		lo     = lo,
		hi     = hi,
		inside = inside,
		ray    = ray,
		p      = p,
	}
	pinned: []bool
	job.colors, pinned = tree_colors(s, proto.shapes[:])
	job.rough = make([]f32, len(proto.shapes))
	defer {delete(job.colors); delete(job.rough); delete(pinned)}
	for x, i in proto.shapes {
		job.rough[i] = 0.8
		if x.material >= len(s.material_names) do continue
		name := s.material_names[x.material]
		job.rough[i] = s.file.materials[name].roughness
		if glass_material(s, name) { 	// a pane as glass.glsl has it from afar: dark behind it, its veil and its lead (the sky off it: its roughness)
			b := s.surfaces[name].blocks
			g := b[4:] if b[0].x == 14 else b[2:]
			lead := min(
				1,
				2 * g[1].z / (1 / math.sqrt(1 / (g[1].x * g[1].x) + 1 / (g[1].y * g[1].y))),
			)
			for c in 0 ..< 3 do job.colors[i][c] = math.lerp(math.sqrt(g[0][c]) * g[3].y, g[4][c], lead)
			job.rough[i] = math.lerp(g[3].x, g[3].z, lead)
		}
	}
	job.grid = shade_grid_make(proto, pinned, lo, hi)
	defer shade_grid_destroy(&job.grid)
	p.depths, p.squares = make([]u16, PICTURE_SQUARES), make([][2]u32, PICTURE_SQUARES)
	threads: [PICTURE_THREADS]^thread.Thread
	n := clamp(os.get_processor_core_count() - 2, 1, len(threads))
	for i in 0 ..< n do threads[i] = thread.create_and_start_with_poly_data(&job, proc(j: ^Job) {
		me := sync.atomic_add(&j.workers, 1)
		for {
			k := sync.atomic_add(&j.next, 1)
			if k >= PICTURE_VIEWS do return
			view_make(j.proto, j.paint, me, &j.grid, j.colors, j.rough, j.lo, j.hi, j.inside, j.ray, k, j.p)
		}
	})
	for i in 0 ..< n {
		thread.join(threads[i])
		thread.destroy(threads[i])
	}
	for v in p.views do p.step = max(p.step, v[0].w)
}

@(private = "file")
view_make :: proc(
	proto: ^Prototype,
	paint: Picture_Paint,
	worker: int,
	grid: ^Shade_Grid,
	colors: [][3]f32,
	rough: []f32,
	lo, hi: [3]f32,
	inside: bool,
	ray: Tree_Ray,
	k: int,
	out: ^Picture,
) {
	d := picture_dir(k)
	u, v := tree_axes(d)
	a, b := [2]f32{1e30, 1e30}, [2]f32{-1e30, -1e30}
	for c in 0 ..< 8 {
		p := [3]f32 {
			hi.x if c & 1 != 0 else lo.x,
			hi.y if c & 2 != 0 else lo.y,
			hi.z if c & 4 != 0 else lo.z,
		}
		q := [2]f32{linalg.dot(p, u), linalg.dot(p, v)}
		a, b = linalg.min(a, q), linalg.max(b, q)
	}
	step := max(b.x - a.x, b.y - a.y) / (PICTURE_SIDE - 0.5)
	img, w, h, corner, back := tree_view(
		proto.shapes[:],
		ray,
		d,
		lo,
		hi,
		step / FINE,
		context.allocator,
		inside,
		flats = true,
	)
	defer delete(img)
	painted := make([]Painted, len(img))
	defer delete(painted)
	for p, i in img do if p.shape >= 0 do painted[i] = {colors[p.shape], p.n, rough[p.shape], 1}
	sun := linalg.normalize(d + v * 0.7 + u * 0.4)
	if paint.run != nil do paint.run(paint.user, worker, proto, {img, w, h, d, u, v, corner, step / FINE, back, sun}, painted)
	at: [PICTURE_LEVELS][]Square
	for l in 0 ..< PICTURE_LEVELS do at[l] = make([]Square, (PICTURE_SIDE >> uint(l)) * (PICTURE_SIDE >> uint(l)))
	defer for x in at do delete(x)
	for p, i in img do if p.shape >= 0 {
		q := &at[0][(i / w / FINE) * PICTURE_SIDE + i % w / FINE]
		q.color += painted[i].color
		q.rough += painted[i].rough
		q.n += painted[i].n
		q.h += back - p.t
		q.met += 1
	}
	kept_off := shade_measure(
		grid,
		ray,
		{img, w, h, d, u, v, corner, step / FINE, back, sun},
		painted,
		step,
	)
	defer delete(kept_off)
	low, high := f32(1e30), f32(-1e30)
	for &q in at[0] do if q.met > 0 {
		q.color, q.n, q.h, q.rough = q.color / q.met, q.n / q.met, q.h / q.met, q.rough / q.met
		q.met /= FINE * FINE
		low, high = min(low, q.h), max(high, q.h)
	}
	for l in 1 ..< PICTURE_LEVELS {
		n := PICTURE_SIDE >> uint(l)
		for y in 0 ..< n do for x in 0 ..< n {
			q := &at[l][y * n + x]
			for c in 0 ..< 4 {
				p := at[l - 1][(2 * y + c / 2) * 2 * n + 2 * x + c % 2]
				q.color += p.color * p.met
				q.n += p.n * p.met
				q.h += p.h * p.met
				q.rough += p.rough * p.met
				q.met += p.met
			}
			if q.met > 0 do q.color, q.n, q.h, q.rough = q.color / q.met, q.n / q.met, q.h / q.met, q.rough / q.met
			q.met /= 4
		}
	}
	span := max(high - low, 1e-3)
	for l in 0 ..< PICTURE_LEVELS {
		n := PICTURE_SIDE >> uint(l)
		first := picture_level(l) + k * n * n
		for y in 0 ..< n do for x in 0 ..< n {
			q := &at[l][y * n + x]
			if q.met <= 0 do continue
			sum, got := q.color, f32(1) // sharpened once: only within one surface
			for o in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
				i, j := x + o.x, y + o.y
				if i < 0 || j < 0 || i >= n || j >= n do continue
				if p := &at[l][j * n + i]; p.met > 0.5 && abs(p.h - q.h) < 0.5 + step * f32(int(1) << uint(l)) do sum, got = sum + p.color, got + 1
			}
			c := linalg.max(q.color + (q.color - sum / got) * PICTURE_SHARP, q.color * 0.3)
			byte_of :: proc(v: f32, top: f32 = 255) -> u32 {return u32(clamp(v, 0, 1) * top + 0.5)}
			c *= linalg.length(q.n) // where a square's surfaces face different ways each is lit less than the mean facing would be
			h := (q.h - low) / span
			m := q.n if linalg.length(q.n) > 1e-3 else d
			m /= abs(m.x) + abs(m.y) + abs(m.z)
			e := m.xy
			if m.z < 0 do e = {(1 - abs(m.y)) * (1 if m.x >= 0 else -1), (1 - abs(m.x)) * (1 if m.y >= 0 else -1)}
			i := first + y * n + x
			if q.met >= 0.5 do out.depths[i] = 1 + u16(clamp(h, 0, 1) * 65534 + 0.5)
			out.squares[i] = {byte_of(math.sqrt(c.x)) | byte_of(math.sqrt(c.y)) << 8 | byte_of(math.sqrt(c.z)) << 16 | byte_of(q.rough, 15) << 24 | max(byte_of(q.met, 15), 1) << 28, byte_of(h, 1023) | byte_of(shade_at(kept_off, x, y, l) / SHADE_MOST, 63) << 10 | byte_of(e.x * 0.5 + 0.5) << 16 | byte_of(e.y * 0.5 + 0.5) << 24}
		}
	}
	out.views[k] = {
		{d.x, d.y, d.z, step},
		{u.x, u.y, u.z, corner.x},
		{v.x, v.y, v.z, corner.y},
		{low, low + span, 0, 0},
	}
}
