// The test ground (LARGE_TERRAIN.md, stage 1): one height function made into rings round a centre, on the CPU's threads.
// Ring L: 1024 x 1024 points, FINEST x 2^L apart, all rings round the same centre (stage 1 stands still; following a walker: stage 6).
// All that is made of a ring also covers the next, coarser one, as the two are blended near the ring's rim (ground.slang's ground):
//   tops  the highest ground of each square of 2^k x 2^k cells, k = 1 .. TOP_K
//   lid   a coarse surface nowhere below the ground: a vertex every LID cells
package main

import eng "../../engine/world/gpu"
import "../../engine/world/land"
import "core:math"
import "core:thread"

RINGS :: 7
TOP_K :: 7
LID :: 8
LID_N :: N / LID + 1
ROUGH :: #config(ROUGH, false) // a ground of broken rock down to the finest: the worst case
rough_world := ROUGH // (the live walk switches it: live.odin)
sea_world := false // the plains under water: the sea lies at 0, plain and flat
SEA_UP :: f32(20) // m, over the hills' own 0

Ground :: struct {
	centre: [2]f32,
	h:      [RINGS][]f32, // N x N
	tops:   [RINGS][TOP_K + 1][]f32, // [k]: N >> k squared; [0] empty
	lows:   [RINGS][]f32, // the lowest of each LID x LID cells
	lid:    [RINGS][]f32, // LID_N squared
	most:   f32, // the highest of all
}

// The height function and what else the engine has (src/engine/world/land), by the names used here
N, FINEST, THREADS :: land.N, land.FINEST, land.THREADS
spacing, noise, hash2, image_upload :: land.spacing, land.noise, land.hash2, land.image_upload
Land, Edit, Quake :: land.Land, land.Edit, land.Quake
slot, tile_side, tile_slot, edit_apply, edit_reach ::
	land.slot, land.tile_side, land.tile_slot, land.edit_apply, land.edit_reach
land_frame, land_height, land_share, air_reach ::
	land.update, land.height_at, land.share, land.reach

recipe :: proc "contextless" () -> (r: land.Recipe) {
	r = land.HILLS
	r.slow = true
	if rough_world do r.hills.keeps, r.hills.plains = 0.53, 1
	if sea_world do r.flood = SEA_UP
	return
}
height :: proc "contextless" (p: [2]f32, space: f32) -> f32 {
	r := recipe()
	return land.recipe_height(&r, p, space)
}
land_make :: proc(g: ^eng.Gpu, l: ^Land, eye: [2]f32) {
	l.recipe = recipe()
	land.build(g, l, eye)
}

// ... as it lies for an eye: curved away with the earth
seen_height :: proc(l: ^Land, eye, q: [3]f32) -> f32 {
	d := q - eye
	return land_height(l, {q.x, q.z}) - (d.x * d.x + d.z * d.z) / land.EARTH
}

// Where a look meets the ground
land_hit :: proc(l: ^Land, eye, d: [3]f32) -> (p: [3]f32, met: bool) {
	t, t0 := f32(0.5), f32(0)
	for t < 4000 {
		q := eye + d * t
		if q.y < seen_height(l, eye, q) {
			for _ in 0 ..< 16 {
				m := (t0 + t) / 2
				q = eye + d * m
				if q.y < seen_height(l, eye, q) do t = m
				else do t0 = m
			}
			return eye + d * t, true
		}
		t0 = t
		t += max(0.2, 0.004 * t)
	}
	return
}

// ---------------------------------------------------------------- the rings

@(private = "file")
Job :: struct {
	g:    ^Ground,
	part: int,
	what: proc(g: ^Ground, part: int),
}

@(private = "file")
on_threads :: proc(g: ^Ground, n: int, what: proc(g: ^Ground, part: int)) {
	jobs := make([]Job, n, context.temp_allocator)
	threads := make([]^thread.Thread, n, context.temp_allocator)
	for i in 0 ..< n {
		jobs[i] = {g, i, what}
		threads[i] = thread.create_and_start_with_poly_data(
			&jobs[i],
			proc(j: ^Job) {j.what(j.g, j.part)},
		)
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
}

ground_make :: proc(g: ^Ground, centre: [2]f32) {
	COARSE :: FINEST * f32(1 << (RINGS - 1))
	g.centre = {math.round(centre.x / COARSE), math.round(centre.y / COARSE)} * COARSE
	if g.h[0] == nil {
		for r in 0 ..< RINGS {
			g.h[r] = make([]f32, N * N)
			for k in 1 ..= uint(TOP_K) do g.tops[r][k] = make([]f32, (N >> k) * (N >> k))
			g.lows[r] = make([]f32, (N / LID) * (N / LID))
			g.lid[r] = make([]f32, LID_N * LID_N)
		}
	}
	on_threads(g, THREADS, proc(g: ^Ground, part: int) {
		for r in 0 ..< RINGS {
			s := spacing(r)
			for j := part; j < N; j += THREADS do for i in 0 ..< N {
				g.h[r][j * N + i] = height(g.centre + s * [2]f32{f32(i - N / 2), f32(j - N / 2)}, s)
			}
		}
	})
	on_threads(g, RINGS, ring_bounds)
	g.most = -1e30
	for r in 0 ..< RINGS do for v in g.tops[r][TOP_K] do g.most = max(g.most, v)
}

// Point (i, j) of ring r, its rim repeated
at :: #force_inline proc(g: ^Ground, r, i, j: int) -> f32 {return(
		g.h[r][min(j, N - 1) * N + min(i, N - 1)] \
	)}

@(private = "file")
ring_bounds :: proc(g: ^Ground, r: int) {
	last := r == RINGS - 1
	half := N / 2
	for j in 0 ..< half do for i in 0 ..< half {
		top := f32(-1e30)
		for b in 0 ..= 2 do for a in 0 ..= 2 do top = max(top, at(g, r, 2 * i + a, 2 * j + b))
		if !last { 	// the same place in the next ring: one of its cells
			c, d := N / 4 + i, N / 4 + j
			for b in 0 ..= 1 do for a in 0 ..= 1 do top = max(top, at(g, r + 1, c + a, d + b))
		}
		g.tops[r][1][j * half + i] = top
	}
	for k in 2 ..= uint(TOP_K) {
		n, m := N >> k, N >> (k - 1)
		f := g.tops[r][k - 1]
		for j in 0 ..< n do for i in 0 ..< n {
			g.tops[r][k][j * n + i] = max(f[2 * j * m + 2 * i], f[2 * j * m + 2 * i + 1], f[(2 * j + 1) * m + 2 * i], f[(2 * j + 1) * m + 2 * i + 1])
		}
	}
	// the lid: how far the ground stands over each square's two triangles; a vertex goes up by the most of its four squares
	SQ :: N / LID
	over := make([]f32, SQ * SQ)
	defer delete(over)
	for j in 0 ..< SQ do for i in 0 ..< SQ {
		x, z := i * LID, j * LID
		h00, h10, h01, h11 := at(g, r, x, z), at(g, r, x + LID, z), at(g, r, x, z + LID), at(g, r, x + LID, z + LID)
		plane :: proc(h00, h10, h01, h11, u, v: f32) -> f32 {
			return h00 + u * (h10 - h00) + v * (h11 - h10) if u >= v else h00 + v * (h01 - h00) + u * (h11 - h01)
		}
		most, low := f32(0), f32(1e30)
		for b in 0 ..= LID do for a in 0 ..= LID {
			h := at(g, r, x + a, z + b)
			most = max(most, h - plane(h00, h10, h01, h11, f32(a) / LID, f32(b) / LID))
			low = min(low, h)
			if a < LID && b < LID { 	// a cell's middle: a saddle can stand over the triangles there
				m := (h + at(g, r, x + a + 1, z + b) + at(g, r, x + a, z + b + 1) + at(g, r, x + a + 1, z + b + 1)) / 4
				most = max(most, m - plane(h00, h10, h01, h11, (f32(a) + 0.5) / LID, (f32(b) + 0.5) / LID))
			}
		}
		if !last do for b in 0 ..= LID / 2 do for a in 0 ..= LID / 2 {
			h := at(g, r + 1, N / 4 + x / 2 + a, N / 4 + z / 2 + b)
			most = max(most, h - plane(h00, h10, h01, h11, f32(2 * a) / LID, f32(2 * b) / LID))
			low = min(low, h)
		}
		over[j * SQ + i] = most
		g.lows[r][j * SQ + i] = low
	}
	for j in 0 ..< LID_N do for i in 0 ..< LID_N {
		up := f32(0)
		for b in max(j - 1, 0) ..= min(j, SQ - 1) do for a in max(i - 1, 0) ..= min(i, SQ - 1) do up = max(up, over[b * SQ + a])
		g.lid[r][j * LID_N + i] = at(g, r, i * LID, j * LID) + up + 0.02 * spacing(r)
	}
}
