// E5 (2026-12-23, the user: the upscaler first, FSR 3.1 made to fit NME): the scene drawn smaller than the
// frame and built up over the frames into the whole picture (shaders/lib/upscale.slang: what it is and AMD's
// licence). The camera moves by a part of a pixel each frame (upscale_begin; Halton 2, 3), so each frame draws
// other points of the picture; the last frame's shapes, distances and lights are kept to tell what may stay.
package world

import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strconv"
import eng "gpu"
import "scene"

Upscaler :: enum {
	Off, // the scene drawn at the frame's own size (w.scale unused)
	Stretch, // drawn smaller, stretched
	Temporal, // built up over the frames (the smoothest edges; at scale 1 anti-aliasing alone)
}

// lib/upscale.slang's Upscale
Upscale_Block :: struct {
	eye0, forward0, right0, up0: [4]f32,
	eye, forward, right, up:     [4]f32,
	sizes, jitter:               [4]f32,
	flames:                      [4]f32,
	flags:                       [4]u32,
	fire_now, fire_before:       [MAX_FIRES][4]f32,
	fire_look:                   [4]f32,
	flying:                      [FIREBALLS][4]f32,
	left:                        [4]f32,
}

Upscale :: struct {
	mode:                    Upscaler,
	light:                   bool, // averages of the light, not of the values shown
	sharpness:               f32,
	block:                   Upscale_Block,
	frame:                   int, // since it was switched on (0: start again)
	relit:                   bool, // the scene's light, exposure or look changed (relight)
	moved:                   bool, // objects moved this frame (but for what only sways)
	still:                   int, // frames in which neither the camera nor an object moved
	size:                    [2]u32, // the last frame's drawn size
	fires_were:              [MAX_FIRES][4]f32, // the fires' lights the last frame: place, strength (0: none)
	forward:                 [4]f32, // this frame's true one (block.forward is moved)
	last:                    [dynamic]Placed, // per Id: where the object was the last frame
	ubo, motions:            eng.Buffer,
	lively:                  [dynamic]int, // the instances whose rows in motions say something
	info:                    eng.Image,
	notes:                   [2]eng.Image, // what each pixel shows (scene_shade writes them): this frame's and the last one's, turn about
	states, built:           [2]eng.Image, // alike
	prepare, blend, sharpen: [2]eng.Compute,
}
Placed :: struct {
	at:   [3]f32,
	turn: matrix[3, 3]f32,
	on:   bool,
}

// Before the passes that write them
@(private)
upscale_notes_open :: proc(w: ^World) {
	for &n, i in w.up.notes do n = screen_image(w, .Note_1 if i == 1 else .Note_0, w.frame.extent.width, w.frame.extent.height, .R32G32_UINT, {.STORAGE, .SAMPLED})
}

@(private)
upscale_open :: proc(w: ^World) {
	g, up := w.g, &w.up
	fw, fh := w.frame.extent.width, w.frame.extent.height
	up.ubo = eng.buffer_create(g, size_of(Upscale_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	up.motions = eng.buffer_create(
		g,
		scene.MAX_INSTANCES * 48,
		{.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	up.info = screen_image(w, .Info, fw, fh, .R16G16B16A16_SFLOAT, {.STORAGE, .SAMPLED})
	for i in 0 ..< 2 {
		up.states[i] = screen_image(
			w,
			.State_1 if i == 1 else .State_0,
			fw,
			fh,
			.R16_UINT,
			{.STORAGE, .SAMPLED},
		)
		up.built[i] = screen_image(
			w,
			.Built_1 if i == 1 else .Built_0,
			fw,
			fh,
			.R16G16B16A16_SFLOAT,
			{.STORAGE, .SAMPLED},
		)
	}
	for i in 0 ..< 2 {
		up.prepare[i] = eng.compute_create(
			g,
			"upscale_prepare",
			[]eng.Binding {
				&w.vis,
				&w.light_mask,
				&w.fires.image,
				&w.hdr,
				eng.Uniform{&up.ubo},
				eng.Texels{&up.motions, .R32G32B32A32_SFLOAT},
				eng.Sampled{&up.notes[i], w.bricks.sampler},
				eng.Sampled{&up.notes[1 - i], w.bricks.sampler},
				eng.Sampled{&up.states[1 - i], w.bricks.sampler},
				&up.states[i],
				&up.info,
				&w.faces,
			},
		)
		up.blend[i] = eng.compute_create(
			g,
			"upscale_blend",
			[]eng.Binding {
				eng.Sampled{&w.low, w.bricks.sampler},
				eng.Sampled{&up.info, w.bricks.sampler},
				eng.Sampled{&up.built[1 - i], w.bricks.sampler},
				&up.built[i],
				eng.Uniform{&up.ubo},
				eng.Sampled{&w.fires.image, w.bricks.sampler},
			},
		)
		up.sharpen[i] = eng.compute_create(
			g,
			"upscale_sharpen",
			[]eng.Binding{eng.Sampled{&up.built[i], w.bricks.sampler}, &w.frame},
			16,
		)
	}
	up.sharpness = 0.5
	if v, ok := strconv.parse_f32(eng.env("NME_SHARPNESS")); ok do up.sharpness = clamp(v, 0, 1)
	switch eng.env("NME_UPSCALE") {
	case "fsr":
		up.mode = .Temporal
	case "stretch":
		up.mode = .Stretch
	case:
		up.mode = .Off
	}
}

@(private)
upscale_close :: proc(w: ^World) {
	g, up := w.g, &w.up
	if up.ubo.buffer == 0 do return
	for i in 0 ..< 2 {
		for c in ([]^eng.Compute{&up.prepare[i], &up.blend[i], &up.sharpen[i]}) do eng.compute_destroy(g, c)
	}
	eng.buffer_destroy(g, &up.ubo)
	eng.buffer_destroy(g, &up.motions)
	delete(up.last)
	delete(up.lively)
}

// The size the scene is drawn at: the frame's times w.scale, or the frame's. The images and buffers are made for
// the whole frame and only their corner is used, so it can change live.
view_size :: proc(w: ^World) -> [2]u32 {
	full := [2]u32{w.frame.extent.width, w.frame.extent.height}
	if w.up.mode == .Off || w.scale <= 0 || w.scale >= 1 || w.flags & 16 != 0 do return full
	h := max(u32(f32(full.y) * w.scale + 0.5), 8)
	return {(full.x * h + full.y - 1) / full.y, h} // (rounded up: every pass has square pixels, so the frame is met inside it)
}

@(private)
halton :: proc(i, base: int) -> (r: f32) {
	f: f32 = 1
	for n := i; n > 0; n /= base {
		f /= f32(base)
		r += f * f32(n % base)
	}
	return
}

// Before the frame's changes are written (flush): how each moved object's points lay the last frame.
@(private)
upscale_motions :: proc(w: ^World) {
	up := &w.up
	up.moved = w.moved || w.regrouped // (what only sways is followed, but the picture still counts as still)
	moved := up.moved || w.swayed
	if up.frame == 0 do clear(&up.last)
	up.block.flags.x = 0
	if !moved && up.frame > 0 do return
	if up.frame > 0 && !w.regrouped { 	// those that moved, and back to rest those of the last time
		SAME :: [3][4]f32{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}}
		which := make([dynamic]int, context.temp_allocator)
		append(&which, ..up.lively[:])
		append(&which, ..w.sways[:])
		for id in w.changed do if i := index(w, id); i >= 0 do append(&which, i)
		if len(which) == 0 do return
		slice.sort(which[:])
		clear(&up.lively)
		rows := make([][3][4]f32, which[len(which) - 1] + 1, context.temp_allocator)
		last := -RUN_GAP
		for i in which {
			if i == last do continue
			if i - last < RUN_GAP do for &r in rows[last + 1:i] do r = SAME
			rows[i] = SAME
			last = i
			inst, was := &w.s.instances[i], &up.last[w.owners[i]]
			if was.at != inst.at || was.turn != inst.turn {
				rows[i] = motion(was^, inst)
				append(&up.lively, i)
			}
			was^ = {inst.at, inst.turn, true}
		}
		if len(up.lively) > 0 do up.block.flags.x = 1
		eng.writes_begin(w.g)
		runs_write(w.g, &up.motions, 0, rows, which[:])
		eng.writes_end(w.g)
		return
	}
	clear(&up.lively)
	rows := make([][3][4]f32, len(w.s.instances), context.temp_allocator)
	for &r in rows do r = {{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}}
	for id, i in w.owners {
		if i >= len(w.s.instances) do break
		inst := &w.s.instances[i]
		for len(up.last) <= int(id) do append(&up.last, Placed{})
		was := up.last[id]
		if was.on && (was.at != inst.at || was.turn != inst.turn) {
			rows[i] = motion(was, inst)
			append(&up.lively, i)
			up.block.flags.x = 1
		}
		up.last[id] = {inst.at, inst.turn, true}
	}
	eng.writes_begin(w.g)
	eng.buffer_write(w.g, &up.motions, 0, slice.to_bytes(rows))
	if w.forest.on { 	// all the forest's trees are the last object: they stand
		still := [3][4]f32{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}}
		eng.buffer_write(
			w.g,
			&up.motions,
			(scene.MAX_INSTANCES - 1) * size_of(still),
			slice.bytes_from_ptr(&still, size_of(still)),
		)
	}
	eng.writes_end(w.g)
}

// Where an instance's points were, from where they are
@(private = "file")
motion :: proc(was: Placed, inst: ^scene.Instance) -> (row: [3][4]f32) {
	m := was.turn * linalg.transpose(inst.turn)
	b := was.at - m * inst.at
	for k in 0 ..< 3 do row[k] = {m[k, 0], m[k, 1], m[k, 2], b[k]}
	return
}

// Moves the frame's camera by its part of a pixel (every pass draws from push; its own place and axes stay).
@(private)
upscale_begin :: proc(w: ^World, push: ^Push, view: [2]u32) {
	up := &w.up
	if view != up.size do up.frame = 0
	up.size = view
	b := &up.block
	full := [2]f32{f32(w.frame.extent.width), f32(w.frame.extent.height)}
	b.eye0, b.forward0, b.right0, b.up0 = b.eye, up.forward, b.right, b.up
	up.forward = push.forward
	b.jitter.zw = b.jitter.xy
	ratio := full.y / f32(view.y)
	n_all := max(int(8 * ratio * ratio + 0.5), 1) // (FSR's count: 8 a frame pixel)
	n := up.frame % n_all + 1
	j := [2]f32{halton(n, 2) - 0.5, halton(n, 3) - 0.5}
	b.jitter.xy = j
	h := f32(view.y)
	push.forward.xyz +=
		(push.right.xyz * (2 * j.x / h) - push.up.xyz * (2 * j.y / h)) / push.forward.w
	push.right.w, push.up.w = 2 * j.x / f32(view.x), 2 * j.y / h // (what draws or places points on the screen: outline, sparks)
	push.size_time.w = f32(view.y) / full.y // the surfaces' detail for the frame's pixels, not the drawn ones
	b.eye, b.forward, b.right, b.up = push.eye, push.forward, push.right, push.up
	b.eye0.w = w.exposure
	b.eye.w = push.size_time.z if w.s.file.sun.to_sun.y < 0 else -1
	up.still =
		up.still + 1 if b.eye0.xyz == b.eye.xyz && b.forward0 == up.forward && !(up.moved && b.flags.x & 1 != 0) else 0
	b.right0.w = clamp(1.5 * f32(n_all) / f32(max(up.still, 1)), 0.4, 1) // (from 1.5 rounds of the part pixels on)
	b.sizes = {f32(view.x), f32(view.y), full.x, full.y}
	b.flags.w = 1 if up.frame == 0 else 2 if up.relit else 0
	if up.relit do up.still = 0
	up.relit = false
}

// The fires' lights now and the last frame: the history follows their flicker (before the lights go to the GPU).
@(private)
upscale_fires :: proc(w: ^World, lb: ^Lights_Block) {
	up, e, n := &w.up, &w.eye_push, 0
	up.block.fire_look = {
		1,
		1 / f32(w.fires.image.extent.width),
		1 / f32(w.fires.image.extent.height),
		0,
	}
	for i in 0 ..< MAX_FIRES do up.block.fire_now[i].w = -1
	air: f32 // the strongest glow's
	for i in 0 ..< MAX_FIRES {
		was := up.fires_were[i]
		up.fires_were[i] = {}
		if !fire_burns(&w.fires, i) || w.fires.light[i] == NO_LIGHT do continue
		l := &w.lights[w.fires.light[i]]
		up.fires_were[i] = {l.at.x, l.at.y, l.at.z, l.power}
		if up.frame == 0 || was.w <= 0 || l.power <= 0 do continue
		for j in 0 ..< int(lb.count.x) {
			if lb.count.y & (1 << u32(j)) == 0 || lb.at[j].xyz != l.at do continue
			up.block.fire_now[n] = {l.at.x, l.at.y, l.at.z, f32(j)}
			up.block.fire_before[n] = {was.x, was.y, was.z, was.w / l.power}
			n += 1
			if x := lb.air[j].x * lb.power[j].x; x > air {
				air = x
				lb.glow_was = {was.x, was.y, was.z, was.w / l.power}
				lb.glow_light.x = u32(j)
			}
			break
		}
	}
	if la := fire_shown_la(w); la > 0 && e.eye.w == 1 do up.block.fire_look.x = min(1, math.pow(10, e.adapt.x) / (e.eye.x if e.eye.x > 0 else 1) / la)
}

// The part of the drawn picture where the instances that `let_go` moved this frame (block.left); false: none
@(private = "file")
left_where :: proc(w: ^World) -> bool {
	b := &w.up.block
	r := [4]f32{max(f32), max(f32), -max(f32), -max(f32)}
	ahead := linalg.cross(b.up.xyz, b.right.xyz)
	for i in w.up.lively {
		inst := &w.s.instances[i]
		if !inst.let_go || inst.hi.y < b.eye.y - 1e3 do continue // (put away: rotors_turn, goblins_dance)
		for k in 0 ..< 8 {
			q :=
				[3]f32 {
					inst.hi.x + 0.03 if k & 1 != 0 else inst.lo.x - 0.03,
					inst.hi.y + 0.03 if k & 2 != 0 else inst.lo.y - 0.03,
					inst.hi.z + 0.03 if k & 4 != 0 else inst.lo.z - 0.03,
				} -
				b.eye.xyz
			z := linalg.dot(q, ahead)
			if z < 0.02 {
				b.left = {0, 0, b.sizes.x, b.sizes.y}
				return true
			}
			at :=
				[2]f32{linalg.dot(q, b.right.xyz), -linalg.dot(q, b.up.xyz)} *
					(b.forward.w * b.sizes.y / 2 / z) +
				b.sizes.xy / 2
			r = {min(r.x, at.x), min(r.y, at.y), max(r.z, at.x), max(r.w, at.y)}
		}
	}
	b.left = r + {-3, -3, 3, 3}
	return r.x <= r.z
}

// After the eye's picture (w.low): builds the frame.
@(private)
upscale_end :: proc(w: ^World, view: [2]u32, lb: ^Lights_Block) {
	g, up := w.g, &w.up
	up.block.flags.y = 0
	up.block.flying = {}
	flying := 0
	for m, i in lb.maps[:lb.count.x] do if m.z == 1 {
		up.block.flags.y |= 1 << u32(i)
		if lb.count.w > 0 && flying < FIREBALLS { 	// (it lights the mist round it)
			up.block.flying[flying] = lb.at[i]
			flying += 1
		}
	}
	up.block.flames = lb.flames
	if w.forest.on && w.forest.b.wind.z != 0 do up.block.flags.x |= 2
	up.block.flags.z =
		(1 if w.fires.n > 0 else 0) |
		(2 if up.light else 0) |
		(4 if up.frame > 0 && up.block.flags.x & 1 != 0 && left_where(w) else 0)
	e := &w.eye_push // (the glow as eye_apply shows it)
	up.block.up0.w = 0
	if e.up.w > 0 do up.block.up0.w = (RADIANCE_CD * 0.18 / math.pow(10, e.adapt.x) * (e.eye.x if e.eye.x > 0 else 1) if e.eye.w == 1 else e.adapt.y) / 1024
	eng.buffer_update(g, &up.ubo, ([^]byte)(&up.block)[:size_of(Upscale_Block)])
	k := up.frame & 1
	fw, fh := w.frame.extent.width, w.frame.extent.height
	eng.compute_run(g, &up.prepare[k], view.x, view.y)
	eng.compute_run(g, &up.blend[k], fw, fh)
	push := [4]f32{f32(fw), f32(fh), up.sharpness, 0}
	eng.compute_run(g, &up.sharpen[k], fw, fh, &push)
	up.frame += 1
}
