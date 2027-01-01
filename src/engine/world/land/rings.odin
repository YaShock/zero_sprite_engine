// The ground's points round the eye (LARGE_TERRAIN.md, stages 1b and 2): rings of 1024 x 1024, each twice as wide as the last and
// round its own centre, on the CPU and in one image on the card, drawn as triangles (shaders/lib/land.slang).
// - Points have world numbers (number x spacing = metres) and lie in the store at number mod N: when a ring moves by SNAP points
//   only the new strip is made, the rest stays where it is.
// - A change (crater, levelled place, volcano) is an entry in a list, laid over the recipe wherever points are made: what
//   is left behind and come back to is the same to the last bit.
// - With two layers of heights (Recipe.slow) a slow change is made whole in the layer not seen, then the picture goes over from one to the other by
//   one number (grow). The next slow change goes back the other way.
// - The earthquake is not stored: one formula, in the drawing (lib/land.slang) and here.
// Points are made on other threads; a frame only sends what is ready.
package land

import eng "../gpu"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:sync"
import "core:thread"
import "core:time"
import vk "vendor:vulkan"

N :: 1024 // points a ring's side
FINEST :: f32(0.25) // m between the nearest ring's
THREADS :: 16
spacing :: proc "contextless" (ring: int) -> f32 {return FINEST * f32(int(1) << uint(ring))}
RINGS :: 10 // to 65 km from the middle. The land's end is where the air lets nothing more through (reach)
END :: f32(61000) // m: so far there is always ground, the last ring's moves counted in
EARTH :: f32(14.88e6) // m, lib/land.slang's CURVE: the ground lies d x d / EARTH lower d off
SNAP :: N / 8 // points a ring moves by: the next ring's tile; the last: its own
snap :: proc "contextless" (r: int) -> int {return SNAP if r < RINGS - 1 else SIDE}
SIDE0, SIDE :: 32, 64 // points a tile's side: the nearest ring's (a vertex a point), the others' (one every second)

Edit :: struct {
	kind:  enum {
		Crater,
		Pad,
		Volcano,
	},
	at:    [2]f32,
	r:     f32, // crater: the rim's radius; else how far it reaches
	level: f32, // pad: its height
	on:    [2]bool, // in which layer
}

Quake :: struct {
	at:  [2]f32,
	t:   f32, // seconds since it began
	amp: f32, // m; 0: none
}
WAVE_LONG :: f32(60) // m
WAVE_FAST :: f32(80) // m a second
QUAKE_LASTS :: f32(45)

Block :: struct {
	ring:       int,
	lo, hi:     [2]int, // points (world numbers), hi not in it
	layers:     [2]bool,
	shade_only: bool, // its heights are there
}
Row :: struct {
	block, j: int,
}
Box :: struct {
	ring, i: int,
	y:       [2]f32,
}

Land :: struct {
	recipe:      Recipe,
	layers:      int, // 1; 2: Recipe.slow
	h:           [2][RINGS][]f32,
	centre:      [RINGS][2]int, // points; the ring holds centre - N/2 .. centre + N/2
	boxes:       [RINGS][][2]f32, // each tile's lowest and highest, the layers' and the next ring's ground in them
	most:        f32,
	over:        f32, // m: what is drawn as part of the ground reaches that far above it (tiles_into)
	edits:       [dynamic]Edit,
	asked:       [dynamic]Edit, // not begun
	now:         int, // the layer seen
	growing:     bool,
	grown:       f32, // seconds into it
	lasts:       f32, // seconds it takes
	quake:       Quake,
	image:       eng.Image, // the layers side by side, ring under ring. (As a plain buffer its rows lie 4 KB apart, and at some places the
	// light took four times as long: rows after one another fell on the same places of the card's cache)
	// shade.odin's (shades set before build: with it)
	shades:      bool,
	sun:         Sun,
	sun_new:     bool, // not swept yet
	swept:       bool, // the image holds the points' as they are (not after a time without a sun)
	shade:       [2][RINGS][][2]f32,
	dark:        bit_set[0 ..< RINGS;u32], // rings with any shadow in them
	tall:        [RINGS]f32, // the highest a shadow stands above its ground there
	shade_image: eng.Image, // laid out as image
	// sky.odin's (skies set before build: with it)
	skies:       bool,
	sky:         [RINGS][][2]f32, // the sky hidden, how sunny what hides it is
	pool:        [RINGS][]f32, // as shown: low, sunk away where the valley isn't deep enough
	low, rim:    [RINGS][]f32, // (from POOL_FIRST on) the lowest ground about, the hills round it
	valley:      [2]f32, // how deep a valley has to be for mist (m; 0: any), how far the level sinks elsewhere (pool_set)
	pool_new:    bool,
	sky_image:   eng.Image, // ring under ring from SKY_FIRST, SKY_N points a side
	job:         struct {
		sun:       Sun,
		shade_all: [2]bool, // these layers' whole
		dark:      bit_set[0 ..< RINGS;u32],
		tall:      [RINGS]f32,
		sky_all:   bool,
		sky_rings: bit_set[0 ..< RINGS;u32], // to be sent
		sky_rows:  [dynamic]Sky_Row,
		layer:     int, // the one they are for
		most:      f32,
		state:     enum {
			None,
			Making,
			Sending,
		},
		thread:    ^thread.Thread,
		centre:    [RINGS][2]int,
		blocks:    [dynamic]Block,
		rows:      [dynamic]Row,
		tiles:     [dynamic][3]int,
		boxes:     [dynamic]Box,
		sent:      int, // rows
		slow:      bool, // a growing change: sent a part a frame, not seen until whole
		grows:     bool,
		begun:     time.Tick,
		ms:        f64,
	},
	stats:       struct {
		made_ms, make_worst: f64,
		jobs, late:          int,
		points:              int,
	},
}

// ---------------------------------------------------------------- changes

edit_reach :: proc "contextless" (e: Edit) -> f32 {return 2 * e.r if e.kind == .Crater else e.r}

edit_apply :: proc "contextless" (e: Edit, h: f32, p: [2]f32, space: f32) -> f32 {
	d := p - e.at
	x := math.sqrt(d.x * d.x + d.y * d.y) / e.r
	if x >= edit_reach(e) / e.r do return h
	fade := clamp((e.r / space - 1) / 2, 0, 1) // too small for this ring's points: left out softly
	switch e.kind {
	case .Crater:
		deep, rim := 0.4 * e.r, 0.09 * e.r
		return(
			h +
			fade * (-deep + (deep + rim) * x * x if x < 1 else rim * (2 - x) * (2 - x) * (2 - x)) \
		)
	case .Pad:
		w := 1 - math.smoothstep(f32(0.6), f32(1), x)
		return h + fade * w * (e.level - h)
	case .Volcano:
		TALL :: f32(0.55)
		MOUTH :: f32(0.1)
		tall := TALL * e.r
		up := tall * math.pow(1 - x, 1.7)
		if x < MOUTH do up = tall * math.pow(1 - MOUTH, f32(1.7)) - 0.12 * tall * (1 - (x / MOUTH) * (x / MOUTH))
		wave, amp := f32(90), f32(0.09) * e.r
		for wave > 2 * space && wave > 5 {
			n, _ := noise(p / wave + 7.7)
			up += n * amp * 4 * x * (1 - x) * (1 - x) * min((wave / space - 2) / 2, 1)
			wave *= 0.5
			amp *= 0.5
		}
		return h + up
	}
	return h
}

// The earthquake's lift at a place, for a surface with a vertex every `step` m (lib/land.slang's wave)
quake_lift :: proc "contextless" (q: Quake, p: [2]f32, step: f32) -> f32 {
	if q.amp == 0 do return 0
	d := p - q.at
	far_ := math.sqrt(d.x * d.x + d.y * d.y)
	x := (WAVE_FAST * q.t - far_) / WAVE_LONG
	if x <= 0 do return 0
	return(
		q.amp *
		math.exp(-far_ / 1200) *
		math.smoothstep(f32(0), f32(1), x) *
		math.exp(-x / 3) *
		math.sin(math.TAU * x) *
		clamp((WAVE_LONG / step - 2) / 2, 0, 1) \
	)
}

// ---------------------------------------------------------------- making points

@(private)
on_all :: proc(l: ^Land, n: int, what: proc(l: ^Land, i: int)) {
	Work :: struct {
		l:    ^Land,
		n:    int,
		next: int,
		what: proc(l: ^Land, i: int),
	}
	w := Work{l, n, 0, what}
	run :: proc(w: ^Work) {
		for {
			i := sync.atomic_add(&w.next, 1)
			if i >= w.n do return
			w.what(w.l, i)
		}
	}
	threads: [THREADS - 1]^thread.Thread
	few := min(len(threads), n / 16) // (a small change isn't worth waking them all)
	for &t in threads[:few] do t = thread.create_and_start_with_poly_data(&w, run)
	run(&w)
	for t in threads[:few] {
		thread.join(t)
		thread.destroy(t)
	}
}

slot :: #force_inline proc "contextless" (i, j: int) -> int {return(
		(j & (N - 1)) * N +
		(i & (N - 1)) \
	)}

@(private = "file")
row_make :: proc(l: ^Land, n: int) {
	r := l.job.rows[n]
	b := l.job.blocks[r.block]
	s := spacing(b.ring)
	near: [64]Edit // the changes this row meets
	k := 0
	lo, hi := f32(b.lo.x) * s, f32(b.hi.x) * s
	y := f32(r.j) * s
	for e in l.edits {
		m := edit_reach(e)
		if k < len(near) && abs(y - e.at.y) < m && e.at.x + m > lo && e.at.x - m < hi {
			near[k] = e
			k += 1
		}
	}
	for i in b.lo.x ..< b.hi.x {
		p := [2]f32{f32(i) * s, y}
		base := recipe_height(&l.recipe, p, s)
		for on, layer in b.layers do if on {
			h := base
			for e in near[:k] do if e.on[layer] do h = edit_apply(e, h, p, s)
			l.h[layer][b.ring][slot(i, r.j)] = h
		}
	}
}

tile_side :: proc "contextless" (r: int) -> int {return SIDE0 if r == 0 else SIDE}
tile_slot :: proc "contextless" (r, i, j: int) -> int {
	n := N / tile_side(r)
	return (j & (n - 1)) * n + (i & (n - 1))
}

@(private = "file")
box_make :: proc(l: ^Land, n: int) {
	t := l.job.tiles[n]
	r, side := t[0], tile_side(t[0])
	y := [2]f32{1e30, -1e30}
	over :: proc(l: ^Land, r: int, lo, hi: [2]int, y: ^[2]f32) {
		c := l.job.centre[r]
		for j in max(lo.y, c.y - N / 2) ..= min(hi.y, c.y + N / 2 - 1) do for i in max(lo.x, c.x - N / 2) ..= min(hi.x, c.x + N / 2 - 1) {
			for layer in 0 ..< l.layers {
				h := l.h[layer][r][slot(i, j)]
				y[0], y[1] = min(y[0], h), max(y[1], h)
			}
		}
	}
	lo := [2]int{t[1], t[2]} * side
	over(l, r, lo, lo + side, &y)
	if r < RINGS - 1 {
		a := [2]int{(lo.x >> 1) &~ 1, (lo.y >> 1) &~ 1}
		over(l, r + 1, a, a + side / 2 + 2, &y)
	}
	l.job.boxes[n] = {r, tile_slot(r, t[1], t[2]), y}
}

@(private = "file")
making :: proc(l: ^Land) {
	j := &l.job
	on_all(l, len(j.rows), row_make)
	resize(&j.boxes, len(j.tiles))
	on_all(l, len(j.tiles), box_make)
	shade_making(l)
	sky_making(l)
	j.ms = time.duration_milliseconds(time.tick_since(j.begun))
}

@(private = "file")
block_add :: proc(l: ^Land, b: Block) {
	b := b
	if l.layers == 1 do b.layers = {true, false}
	c := l.job.centre[b.ring]
	b.lo = {max(b.lo.x, c.x - N / 2), max(b.lo.y, c.y - N / 2)}
	b.hi = {min(b.hi.x, c.x + N / 2), min(b.hi.y, c.y + N / 2)}
	if b.lo.x >= b.hi.x || b.lo.y >= b.hi.y do return
	for j in b.lo.y ..< b.hi.y do append(&l.job.rows, Row{len(l.job.blocks), j})
	append(&l.job.blocks, b)
	side := tile_side(b.ring) // the tiles it touches, and those a changed far vertex reaches into
	for y in (b.lo.y - 4) / side - 1 ..= (b.hi.y + 4) / side + 1 do for x in (b.lo.x - 4) / side - 1 ..= (b.hi.x + 4) / side + 1 {
		if x * side < c.x - N / 2 || y * side < c.y - N / 2 || x * side >= c.x + N / 2 || y * side >= c.y + N / 2 do continue
		if (x + 1) * side < b.lo.x - 4 || (y + 1) * side < b.lo.y - 4 || x * side > b.hi.x + 4 || y * side > b.hi.y + 4 do continue
		append(&l.job.tiles, [3]int{b.ring, x, y})
	}
}

@(private = "file")
area_add :: proc(l: ^Land, e: Edit, layers: [2]bool) {
	m := edit_reach(e)
	for r in 0 ..< RINGS {
		s := spacing(r)
		block_add(
			l,
			{
				r,
				{int(math.floor((e.at.x - m) / s)), int(math.floor((e.at.y - m) / s))},
				{int(math.ceil((e.at.x + m) / s)) + 1, int(math.ceil((e.at.y + m) / s)) + 1},
				layers,
				false,
			},
		)
	}
}

centre_for :: proc(eye: [2]f32, r: int) -> [2]int {
	q := eye / (spacing(r) * f32(snap(r)))
	return {int(math.round(q.x)), int(math.round(q.y))} * snap(r)
}

@(private = "file")
job_clear :: proc(l: ^Land) {
	j := &l.job
	clear(&j.blocks); clear(&j.rows); clear(&j.tiles); clear(&j.boxes)
	j.sent, j.slow, j.grows = 0, false, false
	j.centre = l.centre
	j.sun, j.shade_all, j.dark, j.tall = l.sun, {}, l.dark, l.tall
	j.sky_all, j.layer = false, 1 - l.now if l.growing else l.now
	j.begun = time.tick_now()
}

// Its shadows whole: another sun, another ground
@(private = "file")
j_all :: proc(l: ^Land) {
	if l.sun_new || l.pool_new do l.job.sky_all = true
	l.pool_new = false
	if !l.shades {
		l.sun_new = false
		return
	}
	l.job.shade_all, l.job.dark, l.job.tall, l.sun_new = {true, l.layers == 2}, {}, {}, false
}

// All of it, at once: the start, or the eye put somewhere else (the recipe and the changes it begins with: l.recipe, l.edits)
build :: proc(g: ^eng.Gpu, l: ^Land, eye: [2]f32) {
	if l.h[0][0] == nil {
		l.layers = 2 if l.recipe.slow else 1
		for r in 0 ..< RINGS {
			for layer in 0 ..< l.layers do l.h[layer][r] = make([]f32, N * N)
			if l.shades do for layer in 0 ..< l.layers do l.shade[layer][r] = make([][2]f32, N * N)
			if l.skies && r >= SKY_FIRST do l.sky[r], l.pool[r] = make([][2]f32, SKY_N * SKY_N), make([]f32, SKY_N * SKY_N)
			if l.skies && r >= POOL_FIRST do l.low[r], l.rim[r] = make([]f32, SKY_N * SKY_N), make([]f32, SKY_N * SKY_N)
			l.boxes[r] = make([][2]f32, (N / tile_side(r)) * (N / tile_side(r)))
		}
		l.image = eng.image_create(
			g,
			u32(l.layers * N),
			RINGS * N,
			.R32_SFLOAT,
			{.SAMPLED, .TRANSFER_DST, .TRANSFER_SRC},
		)
		eng.image_general(g, &l.image)
		if l.shades {
			l.shade_image = eng.image_create(
				g,
				u32(l.layers * N),
				RINGS * N,
				.R16G16_SFLOAT,
				{.SAMPLED, .TRANSFER_DST, .TRANSFER_SRC},
			)
			eng.image_general(g, &l.shade_image)
		}
		if l.skies {
			l.sky_image = eng.image_create(
				g,
				SKY_N,
				SKY_ROWS * (RINGS - SKY_FIRST),
				.R16G16B16A16_SFLOAT,
				{.SAMPLED, .TRANSFER_DST},
			)
			eng.image_general(g, &l.sky_image)
		}
	}
	wait(l)
	grows := l.job.grows && l.job.state != .None // (a slow change under way: whole now)
	job_clear(l)
	for &c, r in l.job.centre do c = centre_for(eye, r)
	for c, r in l.job.centre do block_add(l, {r, c - N / 2, c + N / 2, {true, true}, false})
	j_all(l)
	l.job.sky_all = true
	if grows do l.job.layer = 1 - l.now
	making(l)
	take_over(l)
	all := make([]f32, l.layers * RINGS * N * N)
	defer delete(all)
	for layer in 0 ..< l.layers do for r in 0 ..< RINGS do for j in 0 ..< N do copy(all[((r * N + j) * l.layers + layer) * N:], l.h[layer][r][j * N:][:N])
	eng.wait_idle(g)
	image_upload(g, &l.image, all)
	if l.shades && l.sun.on {
		for layer in 0 ..< l.layers do for r in 0 ..< RINGS do for j in 0 ..< N do shade_pack(l, r, layer, j * N, all[((r * N + j) * l.layers + layer) * N:][:N])
		image_upload(g, &l.shade_image, all)
	}
	if l.skies {
		for r in SKY_FIRST ..< RINGS do sky_pack(l, r, all[(r - SKY_FIRST) * SKY_N * SKY_ROWS * 2:])
		image_upload(g, &l.sky_image, all[:(RINGS - SKY_FIRST) * SKY_N * SKY_ROWS * 2])
	}
	l.job.state = .None
	if grows do l.growing, l.grown = true, 0
}

destroy :: proc(g: ^eng.Gpu, l: ^Land) {
	wait(l)
	for hs in l.h do for h in hs do delete(h)
	for b in l.boxes do delete(b)
	for ss in l.shade do for s in ss do delete(s)
	if l.shade_image.image != 0 do eng.image_destroy(g, &l.shade_image)
	for s in l.sky do delete(s)
	for s in l.pool do delete(s)
	for s in l.low do delete(s)
	for s in l.rim do delete(s)
	if l.sky_image.image != 0 do eng.image_destroy(g, &l.sky_image)
	delete(l.job.sky_rows)
	if l.image.image != 0 do eng.image_destroy(g, &l.image)
	delete(l.edits); delete(l.asked)
	delete(l.job.blocks); delete(l.job.rows); delete(l.job.tiles); delete(l.job.boxes)
	l^ = {}
}

image_upload :: proc(g: ^eng.Gpu, img: ^eng.Image, data: []f32) {
	host := eng.buffer_create(g, len(data) * 4, {.TRANSFER_SRC}, host = true)
	defer eng.buffer_destroy(g, &host)
	mem.copy(host.mapped, raw_data(data), len(data) * 4)
	Copy :: struct {
		img: ^eng.Image,
		buf: ^eng.Buffer,
	}
	c := Copy{img, &host}
	eng.once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferImageCopy {
				imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
				imageExtent = {c.img.extent.width, c.img.extent.height, 1},
			}
			vk.CmdCopyBufferToImage(cmd, c.buf.buffer, c.img.image, .GENERAL, 1, &region)
			eng.memory_barrier(
				cmd,
				{.COPY},
				{.TRANSFER_WRITE},
				{.ALL_COMMANDS},
				{.SHADER_SAMPLED_READ},
			)
		}, &c)
}

wait :: proc(l: ^Land) {
	if l.job.thread != nil {
		thread.join(l.job.thread)
		thread.destroy(l.job.thread)
		l.job.thread = nil
	}
}

@(private = "file")
take_over :: proc(l: ^Land) { 	// what the job made is what is drawn from now on
	l.centre, l.tall, l.dark, l.swept =
		l.job.centre, l.job.tall, l.job.dark if l.job.sun.on else {}, l.job.sun.on
	for b in l.job.boxes do l.boxes[b.ring][b.i] = b.y
	l.most = -1e30
	for r in 0 ..< RINGS do for b in l.boxes[r] do l.most = max(l.most, b[1])
}

// A part of a row into the image, inside a frame (between writes_begin and writes_end)
@(private = "file")
row_send :: proc(g: ^eng.Gpu, img: ^eng.Image, x, y: int, data: []f32) {part_send(
		g,
		img,
		x,
		y,
		len(data),
		1,
		data,
	)}
@(private = "file")
part_send :: proc(g: ^eng.Gpu, img: ^eng.Image, x, y, w, h: int, data: []f32) {
	at := (g.staged + 15) &~ 15
	assert(at + len(data) * 4 <= eng.STAGING_SIZE)
	st := &g.staging[g.slot]
	mem.copy(rawptr(uintptr(st.mapped) + uintptr(at)), raw_data(data), len(data) * 4)
	region := vk.BufferImageCopy {
		bufferOffset = vk.DeviceSize(at),
		imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		imageOffset = {i32(x), i32(y), 0},
		imageExtent = {u32(w), u32(h), 1},
	}
	vk.CmdCopyBufferToImage(g.cmd, st.buffer, img.image, .GENERAL, 1, &region)
	g.staged = at + len(data) * 4
}

// Once a frame, inside it: sends what is made, begins what is needed next. dt: seconds
update :: proc(g: ^eng.Gpu, l: ^Land, eye: [2]f32, dt: f32) {
	if l.quake.amp > 0 {
		l.quake.t += dt
		if l.quake.t > QUAKE_LASTS do l.quake.amp = 0
	}
	if l.growing {
		l.grown += dt
		if l.grown >= l.lasts do l.growing, l.now = false, 1 - l.now
	}
	if l.h[0][0] == nil ||
	   max(
		   abs(eye.x - spacing(0) * f32(l.centre[0].x)),
		   abs(eye.y - spacing(0) * f32(l.centre[0].y)),
	   ) >
		   f32(N / 4) * FINEST { 	// put somewhere else
		build(g, l, eye)
		return
	}
	j := &l.job
	if j.state == .Making && thread.is_done(l.job.thread) {
		wait(l)
		j.state = .Sending
		l.stats.jobs += 1
		l.stats.make_worst = max(l.stats.make_worst, j.ms)
	}
	if j.state == .Sending {
		room := (3 if j.slow else 14) << 20
		eng.writes_begin(g)
		for j.sent < len(j.rows) && room > 0 {
			r := j.rows[j.sent]
			b := j.blocks[r.block]
			a, w := b.lo.x & (N - 1), b.hi.x - b.lo.x
			for on, layer in b.layers do if on {
				line := l.h[layer][b.ring][(r.j & (N - 1)) * N:][:N]
				x, y := layer * N, b.ring * N + (r.j & (N - 1))
				first := min(w, N - a)
				if !b.shade_only {
					row_send(g, &l.image, x + a, y, line[a:a + first])
					if first < w do row_send(g, &l.image, x, y, line[:w - first])
					room -= w * 4 + 32
				}
				if l.shades && j.sun.on {
					packed: [N]f32
					shade_pack(l, b.ring, layer, (r.j & (N - 1)) * N + a, packed[:first])
					row_send(g, &l.shade_image, x + a, y, packed[:first])
					if first < w {
						shade_pack(l, b.ring, layer, (r.j & (N - 1)) * N, packed[:w - first])
						row_send(g, &l.shade_image, x, y, packed[:w - first])
					}
					room -= w * 4 + 32
				}
			}
			j.sent += 1
		}
		for r in SKY_FIRST ..< RINGS do if j.sent == len(j.rows) && r in j.sky_rings && room >= SKY_N * SKY_ROWS * 8 {
			packed := make([]f32, SKY_N * SKY_ROWS * 2, context.temp_allocator)
			sky_pack(l, r, packed)
			part_send(g, &l.sky_image, 0, (r - SKY_FIRST) * SKY_ROWS, SKY_N, SKY_ROWS, packed)
			room -= len(packed) * 4
			j.sky_rings -= {r}
		}
		eng.writes_end(g)
		eng.stamp(g, "(sent)")
		if j.sent == len(j.rows) && j.sky_rings == {} {
			take_over(l)
			if j.grows do l.growing, l.grown = true, 0
			j.state = .None
		}
	}
	for r in 0 ..< RINGS - 1 { 	// further than the picture allows for? (RIM in lib/land.slang)
		d := eye / spacing(r) - [2]f32{f32(l.centre[r].x), f32(l.centre[r].y)}
		if max(abs(d.x), abs(d.y)) > N / 2 * (1 - 0.8) do l.stats.late += 1
	}
	if j.state != .None do return
	job_clear(l)
	for r in 0 ..< RINGS { 	// a ring more than half a step off its middle
		d := eye / spacing(r) - [2]f32{f32(l.centre[r].x), f32(l.centre[r].y)}
		if max(abs(d.x), abs(d.y)) <= f32(snap(r) / 2 + 2) do continue
		c, o := centre_for(eye, r), l.centre[r]
		j.centre[r] = c
		H :: N / 2
		if c.x != o.x do block_add(l, {r, {o.x + H, c.y - H} if c.x > o.x else {c.x - H, c.y - H}, {c.x + H, c.y + H} if c.x > o.x else {o.x - H, c.y + H}, {true, true}, false})
		if c.y != o.y do block_add(l, {r, {c.x - H, o.y + H} if c.y > o.y else {c.x - H, c.y - H}, {c.x + H, c.y + H} if c.y > o.y else {c.x + H, o.y - H}, {true, true}, false})
	}
	if l.sun_new || l.pool_new do j_all(l)
	if len(j.blocks) == 0 && len(l.asked) > 0 {
		slow :: proc(l: ^Land, e: Edit) -> bool {return e.kind == .Volcano && l.layers == 2}
		if e := l.asked[0]; !slow(l, e) {
			for len(l.asked) > 0 && !slow(l, l.asked[0]) { 	// at once, in all layers
				e := l.asked[0]
				e.on = {true, true}
				append(&l.edits, e)
				ordered_remove(&l.asked, 0)
				area_add(l, e, {true, true})
			}
			j_all(l)
		} else if !l.growing { 	// slowly: whole in the layer not seen, with what that one missed
			ordered_remove(&l.asked, 0)
			other := 1 - l.now
			layers := [2]bool{other == 0, other == 1}
			for &o in l.edits do if !o.on[other] {
				o.on[other] = true
				area_add(l, o, layers)
			}
			e.on = layers
			append(&l.edits, e)
			area_add(l, e, layers)
			j.slow, j.grows = true, true
			j.layer = other
			j.shade_all[0], j.shade_all[1] =
				j.shade_all[0] || layers[0], j.shade_all[1] || layers[1]
		}
	}
	if len(j.blocks) == 0 && !j.shade_all[0] && !j.shade_all[1] && !j.sky_all do return
	l.stats.points = 0
	for b in j.blocks do l.stats.points += (b.hi.x - b.lo.x) * (b.hi.y - b.lo.y)
	j.state = .Making
	j.thread = thread.create_and_start_with_poly_data(l, making)
}

// ---------------------------------------------------------------- questions: the walker, the houses, a throw

share :: proc(l: ^Land) -> f32 { 	// of layer 1
	k := f32(0)
	if l.growing do k = math.smoothstep(f32(0), f32(1), l.grown / l.lasts)
	return k if l.now == 0 else 1 - k
}

// The ground as it is drawn: the triangles of the nearest ring here, with the earthquake in them. rest: without it
height_at :: proc(l: ^Land, p: [2]f32, rest := false) -> f32 {
	k1 := share(l)
	r := 0
	for r < RINGS - 1 {
		s := spacing(r)
		c := l.centre[r]
		if abs(p.x / s - f32(c.x)) < N / 2 - 4 && abs(p.y / s - f32(c.y)) < N / 2 - 4 do break
		r += 1
	}
	s := spacing(r)
	k := 1 if r == 0 else 2
	q := p / (s * f32(k))
	i, j := int(math.floor(q.x)), int(math.floor(q.y))
	u, v := q.x - f32(i), q.y - f32(j)
	vertex :: proc(l: ^Land, r, i, j: int, share: f32, rest: bool, step: f32) -> f32 {
		at := slot(i, j)
		h := l.h[0][r][at] if l.layers == 1 else math.lerp(l.h[0][r][at], l.h[1][r][at], share)
		return h if rest else h + quake_lift(l.quake, [2]f32{f32(i), f32(j)} * spacing(r), step)
	}
	st := s * f32(k)
	a, d :=
		vertex(l, r, i * k, j * k, k1, rest, st),
		vertex(l, r, (i + 1) * k, (j + 1) * k, k1, rest, st)
	if u >= v {
		b := vertex(l, r, (i + 1) * k, j * k, k1, rest, st)
		return a + u * (b - a) + v * (d - b)
	}
	c := vertex(l, r, i * k, (j + 1) * k, k1, rest, st)
	return a + v * (c - a) + u * (d - c)
}

// How far an eye at that height sees the highest there is until the air leaves 2% of it (lib/land.slang's land_air; green), m
reach :: proc(eye, most, haze: f32) -> f32 {
	mean :: proc(a, b, h: f32) -> f32 {
		x := (b - a) / h
		return math.exp(-a / h) * (1 - x / 2 if abs(x) < 1e-3 else (1 - math.exp(-x)) / x)
	}
	return min(
		3.912 / (13.6e-6 * mean(eye, most, 8000) + haze * 8.33e-5 * mean(eye, most, 1200)),
		END,
	)
}

// How far along a look from o the ground is, within most
hit :: proc(l: ^Land, o, d: [3]f32, most: f32) -> (t: f32, met: bool) {
	over := o.y - height_at(l, o.xz)
	if over < 0 do return 0, false // (from under it: none)
	if d.x == 0 && d.z == 0 do return over, d.y < 0 && over < most
	t0: f32
	for t < most {
		if d.y >= 0 && o.y + d.y * t > l.most + l.quake.amp do return
		t0 = t
		t = min(t + max(0.3 * over, 0.05 + 0.002 * t), most)
		q := o + d * t
		over = q.y - height_at(l, q.xz)
		if over >= 0 do continue
		for _ in 0 ..< 20 {
			m := (t0 + t) / 2
			q = o + d * m
			if q.y < height_at(l, q.xz) do t = m
			else do t0 = m
		}
		return t, true
	}
	return
}

// ---------------------------------------------------------------- what is in view

// Everything that touches the planes' inside and lies so far off in plan, nearest first; slope: the least and greatest height for
// its distance among them
tiles_into :: proc(
	l: ^Land,
	eye: [3]f32,
	planes: [][3]f32,
	cut: [2]f32,
	out: ^[dynamic][4]i32,
	slope: ^[2]f32 = nil,
	haze: f32 = 0,
) {
	Tile :: struct {
		at:   [4]i32,
		far_: f32,
	}
	list := make([dynamic]Tile, 0, 4096, context.temp_allocator)
	for r in 0 ..< RINGS {
		if f32(N / 2) * spacing(r) * 1.7 < cut[0] do continue // the whole ring nearer
		side := tile_side(r)
		s := spacing(r) * f32(side)
		lo := (l.centre[r] - N / 2) / side // (centres are whole tiles)
		hi := lo + N / side
		in_lo, in_hi: [2]int // what the ring before covers, in this one's tiles
		if r > 0 {
			in_lo = (l.centre[r - 1] - N / 2) / (2 * SIDE)
			in_hi = in_lo + N / (2 * SIDE)
		}
		for j in lo.y ..< hi.y do for i in lo.x ..< hi.x {
			if r > 0 && i >= in_lo.x && i < in_hi.x && j >= in_lo.y && j < in_hi.y do continue
			y := l.boxes[r][tile_slot(r, i, j)]
			low := y[0] - l.quake.amp
			b := [2][3]f32{{f32(i) * s, low, f32(j) * s}, {f32(i + 1) * s, y[1] + l.over + l.quake.amp, f32(j + 1) * s}}
			far_, seen := box_seen(eye, planes, cut, b, slope)
			if !seen do continue
			if haze > 0 && far_ > 20000 && far_ > 1.2 * reach(eye.y, max(b[1].y, eye.y), haze) do continue // (mountains are seen further than the low ground about them: 1% of it left)
			append(&list, Tile{{i32(r), i32(i), i32(j), 0}, far_})
			if r > 0 {
				if i == in_hi.x && j >= in_lo.y && j < in_hi.y do append(&list, Tile{{i32(r), i32(i), i32(j), 1}, far_})
				if i == in_lo.x - 1 && j >= in_lo.y && j < in_hi.y do append(&list, Tile{{i32(r), i32(i), i32(j), 2}, far_})
				if j == in_hi.y && i >= in_lo.x && i < in_hi.x do append(&list, Tile{{i32(r), i32(i), i32(j), 3}, far_})
				if j == in_lo.y - 1 && i >= in_lo.x && i < in_hi.x do append(&list, Tile{{i32(r), i32(i), i32(j), 4}, far_})
			}
		}
	}
	slice.sort_by(list[:], proc(x, y: Tile) -> bool {return x.far_ < y.far_})
	for t in list do append(out, t.at)
}

box_seen :: proc(
	eye: [3]f32,
	planes: [][3]f32,
	cut: [2]f32,
	b: [2][3]f32,
	slope: ^[2]f32,
) -> (
	far_: f32,
	seen: bool,
) {
	near := linalg.max(linalg.max(b[0] - eye, eye - b[1]), 0)
	most := linalg.max(linalg.abs(b[0] - eye), linalg.abs(b[1] - eye))
	from, to :=
		math.sqrt(near.x * near.x + near.z * near.z), math.sqrt(most.x * most.x + most.z * most.z)
	if to < cut[0] || from > cut[1] do return
	b := b // as it lies on the curved earth
	b[0].y -= to * to / EARTH
	b[1].y -= from * from / EARTH
	mid, half := (b[0] + b[1]) / 2 - eye, (b[1] - b[0]) / 2
	for q in planes do if linalg.dot(q, mid) + linalg.dot(linalg.abs(q), half) < 0 do return
	if slope != nil {
		from, to = max(from, cut[0]) * 0.99, min(to, cut[1])
		lo, hi := b[0].y - eye.y, b[1].y - eye.y
		slope[0] = min(slope[0], lo / (from if lo < 0 else to))
		slope[1] = max(slope[1], hi / (from if hi > 0 else to))
	}
	return linalg.length(near), true
}
