// E4 (2026-12-19): fires. The scene file's `fires` (each a place and a parameters file of the shared
// library): their flames drawn by fire_march (glowing volumes ray-marched over the flames' reach,
// before the shading, which puts them over the surfaces). Two kinds, by the file's pattern:
//   "campfire"   the default (../shared/effect/campfire.glsl, 2026-12-20): its glow scaled so the fire
//                seen from the side sends its `intensity_cd` (fire_measure); its light one point light
//                at its middle tongue, breathing with it
//   "fire"       the sourced fire (fire.glsl), kept for wider flames: its soot fitted to its
//                `intensity_cd`; its light at the flames' centre of light, its strength theirs over
//                one puff (8 moments)
// Saving a parameters file redraws every fire using it (checked 4 times a second).
package world

import "../shared/effect"
import shade "../shared/shade"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:time"
import eng "gpu"

MAX_FIRES :: 32 // (as many as a frame's lights)
// The fires' exposure is made for one of at least this strength (2026-12-24: a campfire's): a torch or a candle
// alone in a scene looks as it does beside the campfire ("one rule")
FIRE_ANCHOR_CD :: f32(700)

Fire_Kind :: enum u32 {
	Off      = 0,
	Sourced  = 1,
	Campfire = 2,
	Fireball = 3, // (fireball.odin)
}

// 2026-12-20 (the user: "an exposure slider ... for the campfire flame, independent from everything
// else, like for the moon"): the drawn flames times 2^FIRE_FLAME_EV (the town menu's Flame exposure);
// their light on the scene, the exposure and the rest unchanged
FIRE_FLAME_EV: f32 = 0
// 2026-12-20 (the user: "AgX at half or third strength, when applied to fire ... Nobody said AgX is
// fit for everything"): AgX's strength on the fires' part (eye_apply; 0 none: the light as it is,
// past white scaled under it; 1 AgX alone); the town menu's lever, NME_FIRE_AGX at the start
FIRE_AGX: f32 = 0.33 // (the user's pick 2026-12-20)
// (NME_FLAME_EV=<ev>: its start, for scripted shots; fires_open)

// 2026-12-20 (the user: the campfire "exempt" from the night's exposure, which was raised for the
// starlight and the moonlight): the fires' light (their flames and what they light, eye_apply by the
// share scene_shade writes) exposed for itself: an 18% grey card FIRE_METER_DIST m from the brightest
// fire, facing it, at mid grey (as an incident meter); never brighter than the scene's own exposure.
// NME_FIRE_EXPOSURE=night: the night's exposure, as before
FIRE_METER_DIST :: 2 // m: round a campfire, and Hobaiter & Dominy 2026's ~3 lux there
fire_meter_la :: proc(w: ^World) -> f32 {
	if eng.env("NME_FIRE_EXPOSURE") == "night" do return 0
	f := &w.fires
	if f.n == 0 do return 0
	cd := FIRE_ANCHOR_CD
	for i in 0 ..< f.n {
		if f.kind[i] == .Campfire do cd = max(cd, f.camp[i].intensity_cd)
		else if f.kind[i] == .Sourced do cd = max(cd, f.params[i].intensity_cd)
	}
	return 0.18 * (cd / (FIRE_METER_DIST * FIRE_METER_DIST)) / math.PI // cd/m²: the card's luminance
}

// 2026-12-23 (the user: the flames plainly visible by day, "as in the video", the night's look kept): the
// flames now have their soot's real brightness, some 200 times the light they throw on a card 2 m away: exposed
// for that card they are one white patch. So the drawn flames too are exposed for themselves, by the same rule
// (never brighter than the scene's own exposure: by day nothing changes): their mean brightness shown at
// FIRE_FLAME_KEY of mid grey
FIRE_FLAME_KEY: f32 = 13
// The fires' own exposure, at the source (2026-12-23): their light and flames times this
// before anything is worked out, so by night a fire of any strength is the picture the user approved at
// FIRE_LOOK_CD (its lit circle's soft edge, its share of the mist and of the bounced light); 1 by day: its real light
FIRE_LOOK_CD :: 12
fire_look_weight :: proc(w: ^World) -> f32 {
	la := fire_meter_la(w)
	if la <= 0 || w.eye_push.eye.w < 0.5 do return 1
	scene := math.pow(10, w.eye_push.adapt.x) / (w.eye_push.eye.x if w.eye_push.eye.x > 0 else 1)
	la0 := f32(0.18 * FIRE_LOOK_CD / (FIRE_METER_DIST * FIRE_METER_DIST) / math.PI)
	return min(min(1, scene / la) / min(1, scene / la0), 1)
}
// How far into the night the fires' look is (0 by day, 1 where they are fully exposed for themselves): their flames'
// night values (campfire.json's "night") by it
fire_night :: proc(w: ^World) -> f32 {
	la := fire_meter_la(w)
	la0 := f32(0.18 * FIRE_LOOK_CD / (FIRE_METER_DIST * FIRE_METER_DIST) / math.PI)
	if la <= la0 do return 0
	return clamp(math.ln(fire_look_weight(w)) / math.ln(la0 / la), 0, 1)
}
// The adapting luminance of the light so weighed: eye_apply's key.z
fire_shown_la :: proc(w: ^World) -> f32 {return fire_meter_la(w) * fire_look_weight(w)}
// (2026-12-23, the user: "use one rule": every fire at its real strength, all shown at the strongest one's
// exposure. A fainter one had kept its real light up to what the campfire is shown at: two scales)
fire_cd :: proc(f: ^Fires, i: int) -> f32 {
	return(
		f.camp[i].intensity_cd if f.kind[i] == .Campfire else f.ball_look.intensity_cd if f.kind[i] == .Fireball else f.params[i].intensity_cd if f.kind[i] == .Sourced else 0 \
	)
}
fire_flame_gain :: proc(w: ^World) -> f32 {
	la, top: f32
	f := &w.fires
	for i in 0 ..< f.n do if f.kind[i] == .Campfire && fire_cd(f, i) > top { 	// (the strongest's, as the light's exposure)
		c := f.camp[i]
		top = c.intensity_cd
		la = (c.intensity_cd / (0.83 * c.height * c.radius)) // (0.83: the share of height x radius they cover, seen from the side)
	}
	card := fire_meter_la(w)
	if la <= 0 || card <= 0 || w.eye_push.eye.w < 0.5 do return 1
	scene := math.pow(10, w.eye_push.adapt.x) / (w.eye_push.eye.x if w.eye_push.eye.x > 0 else 1)
	return math.pow(min(max(scene, card) / max(la / FIRE_FLAME_KEY, 1e-6), 1), 1 - fire_night(w)) // (the night's flames need none: few hot spots in cooler ones)
}

// lib/fire.slang's Fire_Block
Fire_Block :: struct {
	count: [4]u32, // x fires drawn, y the drawn flames' gain (f32 bits: 2^FIRE_FLAME_EV)
	kind:  [MAX_FIRES]u32, // Fire_Kind
	order: [MAX_FIRES]u32, // those in view, the nearest first (fires_seen)
	place: [MAX_FIRES][4]f32,
	fire:  [MAX_FIRES]effect.Fire,
	camp:  [MAX_FIRES]effect.Campfire,
	ball:  [FIREBALLS]effect.Fireball, // the last places' (fireball.odin)
}

// shaders/sparks.slang's (E4, 2026-12-22: the fires' sparks, the scene's fire's `sparks` file)
Spark_Block :: struct {
	count:  [4]u32, // x fires, y the most sparks of one, z the drawn flames' gain (f32 bits)
	place:  [MAX_FIRES][4]f32,
	sparks: [MAX_FIRES]effect.Sparks,
}

// shaders/raster/smoke.slang's (2026-12-29: the smoke over the fires, the scene's fire's `smoke` file)
Smoke_Block :: struct {
	place: [MAX_FIRES][4]f32, // w: its own number, -1: none
	smoke: [MAX_FIRES]effect.Smoke,
}
SMOKE_CORNERS :: 48 * 6 // (smoke.slang's PIECES)

// A campfire's day and night values (campfire.json's "night"): its glow's scale, its light's colour and power
Fire_Night :: struct {
	scale:  [2]f32,
	colour: [2][3]f32,
	power:  [2]f32,
}

Fires :: struct {
	night:             [MAX_FIRES]Fire_Night,
	night_at:          f32, // fire_night as last packed
	spark_block:       Spark_Block, // count.y 0: no sparks
	spark_ubo:         eng.Buffer,
	spark_pass:        eng.Compute,
	spark_paths:       [MAX_FIRES]string,
	spark_stamps:      [MAX_FIRES]time.Time,
	smoke_block:       Smoke_Block,
	smoke_ubo:         eng.Buffer,
	smoke_pass:        eng.Compute,
	smoke_paths:       [MAX_FIRES]string,
	smoke_stamps:      [MAX_FIRES]time.Time,
	glow_paths:        [MAX_FIRES]string,
	glow_stamps:       [MAX_FIRES]time.Time,
	glow:              [MAX_FIRES]effect.Glow_Params, // its light's glow in the air
	n:                 int, // the scene's own, the first ones
	flying:            int, // fireball.odin's places, from MAX_FIRES - FIREBALLS on
	ball:              [FIREBALLS]Fireball,
	ball_look:         effect.Fireball_Params,
	ball_t:            f32, // the clock at the last frame
	thrown:            int,
	block:             Fire_Block,
	ubo:               eng.Buffer,
	image:             eng.Image, // fire_march's: light × FIRE_STORE, what is let through (1 x 1 with no fires)
	march:             eng.Compute,
	marched:           [2]u32, // the size of the picture its image holds nothing for (none in view: not worked out again); 0: it holds some
	measure:           eng.Compute,
	measure_ubo, sums: eng.Buffer,
	paths:             [MAX_FIRES]string,
	ball_path:         string,
	stamps:            [MAX_FIRES]time.Time,
	kind:              [MAX_FIRES]Fire_Kind, // each fire's own
	params:            [MAX_FIRES]effect.Fire_Params,
	camp:              [MAX_FIRES]effect.Campfire_Params,
	seed:              [MAX_FIRES]f32,
	at:                [MAX_FIRES][3]f32, // the fire's place (the scene file's)
	foot:              [MAX_FIRES][3]f32, // the flames' foot (world)
	light:             [MAX_FIRES]Light_Id,
	power:             [MAX_FIRES][FIRE_MOMENTS]f32, // its power: the sourced fire's at fire_measure's moments of one puff; the campfire's steady in [0]
	puff_hz:           [MAX_FIRES]f32,
	last_check:        time.Time,
}

FIRE_GRID_X :: 256 // fire_measure's rays: 4 sides × 64 across, 8 moments × 64 up
FIRE_GRID_Y :: 512
FIRE_MOMENTS :: 8
FIRE_MEASURE_T0 :: 10 // lib/fire.slang's

@(private)
fires_open :: proc(w: ^World, size: [2]u32) {
	if v, ok := strconv.parse_f32(eng.env("NME_FLAME_EV")); ok do FIRE_FLAME_EV = v
	if v, ok := strconv.parse_f32(eng.env("NME_ROOM_EV")); ok do ROOM_EV = v
	if v, ok := strconv.parse_f32(eng.env("NME_FIRE_AGX")); ok do FIRE_AGX = v
	if v, ok := strconv.parse_f32(eng.env("NME_FLAME_KEY")); ok do FIRE_FLAME_KEY = v
	g := w.g
	f := &w.fires
	f.ubo = eng.buffer_create(g, size_of(Fire_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	f.n = min(len(w.s.file.fires), MAX_FIRES)
	if len(w.s.file.fires) > MAX_FIRES do fmt.eprintfln("fires: %d in the file, the first %d drawn", len(w.s.file.fires), MAX_FIRES)
	if f.n == 0 {
		f.image = eng.image_create(g, 1, 1, .R16G16B16A16_SFLOAT, {.STORAGE, .SAMPLED})
		eng.image_general(g, &f.image)
		return
	}
	f.image = screen_image(
		w,
		.Fires,
		(size.x + 1) / 2,
		(size.y + 1) / 2 * 2,
		.R16G16B16A16_SFLOAT,
		{.STORAGE, .SAMPLED},
	) // (half resolution; the glow in the air under the flames)
	f.measure_ubo = eng.buffer_create(g, size_of(Fire_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	f.sums = eng.buffer_create(g, FIRE_GRID_X * FIRE_GRID_Y * 16, {.STORAGE_BUFFER, .TRANSFER_SRC})
	f.march = eng.compute_create(
		g,
		"fire_march",
		[]eng.Binding {
			&f.image,
			&w.vis,
			eng.Uniform{&f.ubo},
			eng.Uniform{&w.fog},
			eng.Uniform{&w.lights_ubo},
			eng.Sampled{&w.light_map, w.bricks.sampler},
		},
		size_of(Push),
	)
	f.measure = eng.compute_create(
		g,
		"fire_measure",
		[]eng.Binding{&f.sums, eng.Uniform{&f.measure_ubo}},
	)
	for r, i in w.s.file.fires[:f.n] {
		f.paths[i], _ = filepath.join({filepath.dir(w.s.path), r.params}, context.allocator)
		f.seed[i] = f32(r.seed) * 0.917 + 0.31
		f.light[i] = NO_LIGHT
		f.at[i] = r.at
		if r.glow != "" {
			f.glow_paths[i], _ = filepath.join({filepath.dir(w.s.path), r.glow}, context.allocator)
			glow_load(w, i)
		}
		fire_load(w, i)
		if r.sparks != "" {
			f.spark_paths[i], _ = filepath.join(
				{filepath.dir(w.s.path), r.sparks},
				context.allocator,
			)
			sparks_load(w, i)
		}
		f.smoke_block.place[i].w = -1
		if r.smoke != "" {
			f.smoke_paths[i], _ = filepath.join(
				{filepath.dir(w.s.path), r.smoke},
				context.allocator,
			)
			smoke_load(w, i)
		}
	}
	if f.n <= MAX_FIRES - FIREBALLS && os.exists(FIREBALL_FILE) { 	// 2026-12-24: fireballs, in any scene with a fire
		f.ball_path, _ = filepath.join({FIREBALL_FILE}, context.allocator)
		for i in MAX_FIRES - FIREBALLS ..< MAX_FIRES {
			f.paths[i], f.light[i] = f.ball_path, NO_LIGHT
			if !fire_load(w, i) || f.kind[i] != .Fireball do break
			f.flying += 1
		}
	}
	f.spark_block.count.x = u32(f.n)
	if f.spark_block.count.y > 0 {
		f.spark_ubo = eng.buffer_create(g, size_of(Spark_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
		f.spark_pass = eng.compute_create(
			g,
			"sparks",
			[]eng.Binding {
				&w.hdr,
				&w.vis,
				eng.Uniform{&f.spark_ubo},
				eng.Uniform{&w.fog},
				&w.up.notes[0],
				&w.up.notes[1],
			},
			size_of(Push),
		)
	}
	for q in f.smoke_block.place[:f.n] do if g.fragment_writes && q.w >= 0 && f.smoke_pass.pipeline == 0 && w.hdr.image != 0 {
		f.smoke_ubo = eng.buffer_create(g, size_of(Smoke_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
		f.smoke_pass = eng.raster_create(g, "smoke", []eng.Binding{&w.vis, eng.Uniform{&f.smoke_ubo}, eng.Uniform{&w.fog}, eng.Uniform{&w.light}, &w.gs.materials, &w.sky_buf, &w.up.notes[0], &w.up.notes[1]}, size_of(Push), .R16G16B16A16_SFLOAT, .UNDEFINED, .Over)
		eng.buffer_upload(g, &f.smoke_ubo, ([^]byte)(&f.smoke_block)[:size_of(Smoke_Block)])
	}
	f.block.count.x = u32(f.n)
	eng.buffer_upload(g, &f.ubo, ([^]byte)(&f.block)[:size_of(Fire_Block)])
	f.last_check = time.now()
}

// The fires in view, nearest first (2026-12-24: 20 torches in a maze, two or three of them seen), and the part of the
// picture their flames may cover (pixels: x0, y0, x1, y1): scene_shade looks for them there alone
@(private)
fires_seen :: proc(w: ^World, push: Push) -> (part: [4]f32) {
	f := &w.fires
	eye, focal, size := push.eye.xyz, push.forward.w, push.size_time.xy
	part = {1e9, 1e9, -1e9, -1e9}
	order: [MAX_FIRES]u32
	dist: [MAX_FIRES]f32
	n := 0
	moved := false
	for i in 0 ..< MAX_FIRES {
		if !fire_burns(f, i) do continue
		wide, tall: f32 // the flames' reach (campfire.glsl's cf_reach, fire.glsl's fire_reach)
		foot, along := f.foot[i], [3]f32{0, 1, 0}
		if f.kind[i] == .Fireball { 	// a box round either end; its tail is drawn across the view, at the ball's distance
			b := &f.block.ball[i - (MAX_FIRES - FIREBALLS)]
			b.body.y = clamp(
				math.round(
					math.log2(
						max(focal * size.y * b.body.x / max(linalg.length(foot - eye), 0.1), 1) /
						20,
					),
				),
				2,
				4,
			) // (finer noise would be under a pixel)
			to := linalg.normalize(foot - eye)
			along = b.tail.xyz - to * linalg.dot(b.tail.xyz, to)
			wide, tall = 2 * b.body.x, b.tail.w * b.body.x
		} else if f.kind[i] == .Campfire {
			c := f.block.camp[i]
			wide =
				c.shape.y *
					max(1 + 0.5 * math.lerp(c.carve.x, c.carve.y, c.body.x) - c.carve.z, 1) +
				c.noise.z
			tall = c.shape.x * (1 + c.flicker.x + c.flicker.z) * 1.15 + c.noise.z
		} else do wide, tall = fire_reach(f.block.fire[i])
		own := [4]f32{1e9, 1e9, -1e9, -1e9}
		behind := 0
		corners := 8
		if f.kind[i] == .Fireball do corners, moved = 16, true
		for k in 0 ..< corners {
			q :=
				foot +
				along * (tall if k & 2 != 0 else -0.05 * tall) +
				{wide if k & 1 != 0 else -wide, 0, wide if k & 4 != 0 else -wide} -
				eye
			if corners == 16 do q.y += wide if k & 8 != 0 else -wide
			z := linalg.dot(q, push.forward.xyz)
			if z < 0.05 {
				behind += 1
				continue
			}
			x :=
				(size +
					[2]f32{linalg.dot(q, push.right.xyz), -linalg.dot(q, push.up.xyz)} *
						focal /
						z *
						size.y) /
				2
			own = {min(own.x, x.x), min(own.y, x.y), max(own.z, x.x), max(own.w, x.y)}
		}
		if behind == corners do continue
		if behind > 0 do own = {0, 0, size.x, size.y}
		own += {-4, -4, 4, 4} // (half resolution's blocks, the upscaler's part of a pixel)
		if own.x > size.x || own.y > size.y || own.z < 0 || own.w < 0 do continue
		part = {min(part.x, own.x), min(part.y, own.y), max(part.z, own.z), max(part.w, own.w)}
		l := linalg.length(f.foot[i] - eye)
		k := n
		for k > 0 && dist[k - 1] > l {
			order[k], dist[k] = order[k - 1], dist[k - 1]
			k -= 1
		}
		order[k], dist[k] = u32(i), l
		n += 1
	}
	if u32(n) == f.block.count.x && order == f.block.order && !moved do return
	f.block.count.x, f.block.order = u32(n), order
	eng.buffer_update(w.g, &f.ubo, ([^]byte)(&f.block)[:size_of(Fire_Block)])
	return
}

// Whether fire_march has anything to do: flames in view, or a light's glow in the air; the first time there is none it runs once more, to leave nothing behind
@(private)
fires_to_march :: proc(w: ^World, push: ^Push, lb: ^Lights_Block, view: [2]u32) -> bool {
	f := &w.fires
	seen := f.block.count.x > 0
	aspect := push.size_time.x / push.size_time.y
	for i in 0 ..< MAX_LIGHTS do if !seen && lb.count.z & (1 << u32(i)) != 0 {
		o, r, out := lb.at[i].xyz - push.eye.xyz, 1 / math.sqrt(lb.air[i].y), false
		for q in ([4][3]f32{push.forward.xyz * aspect + push.right.xyz * push.forward.w, push.forward.xyz * aspect - push.right.xyz * push.forward.w, push.forward.xyz + push.up.xyz * push.forward.w, push.forward.xyz - push.up.xyz * push.forward.w}) {
			if linalg.dot(q, o) < -1.02 * r * linalg.length(q) do out = true
		}
		seen = !out
	}
	if !seen && f.marched == view do return false
	f.marched = {} if seen else view
	return true
}

// Whether fire i is there to be seen: the scene's own, or a fireball in flight
@(private)
fire_burns :: proc(f: ^Fires, i: int) -> bool {
	return i < f.n || i >= MAX_FIRES - f.flying && f.ball[i - (MAX_FIRES - FIREBALLS)].on
}

// Fire i's glow in the air read (again)
@(private)
glow_load :: proc(w: ^World, i: int) {
	f := &w.fires
	f.glow_stamps[i], _ = os.modification_time_by_path(f.glow_paths[i])
	data, err := os.read_entire_file(f.glow_paths[i], context.temp_allocator)
	p, ok := effect.glow_parse(data)
	if err != nil || !ok {
		fmt.eprintfln("glow: %s isn't a valid glow block (kept the last values)", f.glow_paths[i])
		return
	}
	f.glow[i] = p
	if f.light[i] != NO_LIGHT do w.lights[f.light[i]].air = p
}

// Fire i's sparks read (again)
@(private)
sparks_load :: proc(w: ^World, i: int) {
	f := &w.fires
	f.spark_stamps[i], _ = os.modification_time_by_path(f.spark_paths[i])
	data, err := os.read_entire_file(f.spark_paths[i], context.temp_allocator)
	p, ok := effect.sparks_parse(data)
	if err != nil || !ok {
		fmt.eprintfln(
			"sparks: %s isn't a valid sparks block (kept the last values)",
			f.spark_paths[i],
		)
		return
	}
	f.spark_block.sparks[i] = effect.sparks_pack(p, shade.LUX_PER_UNIT)
	f.spark_block.count.y = effect.SPARKS_MOST
	f.spark_block.count.z = 0 // (fires_update sends the block)
}

// After the frame's shading (draw)
@(private)
sparks_draw :: proc(w: ^World, push: Push) {
	f := &w.fires
	if f.spark_pass.pipeline == 0 do return
	push := push
	push.size_time.w = w.exposure
	eng.compute_run(w.g, &f.spark_pass, 8 * u32(f.n) * f.spark_block.count.y, 1, &push)
}

// Fire i's smoke read (again)
@(private)
smoke_load :: proc(w: ^World, i: int) {
	f := &w.fires
	f.smoke_stamps[i], _ = os.modification_time_by_path(f.smoke_paths[i])
	data, err := os.read_entire_file(f.smoke_paths[i], context.temp_allocator)
	p, ok := effect.smoke_parse(data)
	if err != nil || !ok {
		fmt.eprintfln(
			"smoke: %s isn't a valid smoke block (kept the last values)",
			f.smoke_paths[i],
		)
		return
	}
	f.smoke_block.smoke[i] = effect.smoke_pack(p)
	f.smoke_block.place[i] = {f.at[i].x, f.at[i].y, f.at[i].z, f.seed[i]}
	if f.smoke_ubo.buffer != 0 do eng.buffer_update(w.g, &f.smoke_ubo, ([^]byte)(&f.smoke_block)[:size_of(Smoke_Block)])
}

// After the frame's shading, before the sparks (draw)
@(private)
smoke_draw :: proc(w: ^World, push: Push, view: [2]u32) {
	f := &w.fires
	if f.smoke_pass.pipeline == 0 do return
	over_picture(w, &f.smoke_pass, push, view, SMOKE_CORNERS, u32(f.n)) // (rotors.odin)
}

// Fire i's parameters read (again), its glow fitted to its intensity and its light made or changed
@(private)
fire_load :: proc(w: ^World, i: int) -> bool {
	f := &w.fires
	data, err := os.read_entire_file(f.paths[i], context.temp_allocator)
	if err != nil {
		fmt.eprintfln("fire: can't read %s", f.paths[i])
		return false
	}
	if p, ok := effect.fire_parse(data); ok {
		f.kind[i] = .Sourced
		f.params[i] = p
		f.foot[i] = f.at[i] + {0, p.base_height, 0}
	} else if c, ok2 := effect.campfire_parse(data); ok2 {
		f.kind[i] = .Campfire
		f.camp[i] = c
		f.foot[i] = f.at[i] + {0, c.base_height, 0}
	} else if b, ok3 := effect.fireball_parse(data); ok3 && i >= MAX_FIRES - FIREBALLS {
		f.kind[i] = .Fireball
		f.ball_look = b
	} else {
		fmt.eprintfln("fire: %s isn't a valid fire block (kept the last values)", f.paths[i])
		return false
	}
	f.stamps[i], _ = os.modification_time_by_path(f.paths[i])
	f.block.place[i] = {f.foot[i].x, f.foot[i].y, f.foot[i].z, f.seed[i]}
	f.block.kind[i] = u32(f.kind[i])
	switch f.kind[i] {
	case .Sourced:
		fire_load_sourced(w, i)
	case .Campfire:
		fire_load_campfire(w, i)
	case .Fireball:
		p := f.ball_look
		f.power[i][0] =
			4 * math.PI * p.intensity_cd / shade.LUX_PER_UNIT / shade.luminance(p.light_colour)
		fire_light_set(
			w,
			i,
			Light {
				kind = .Point,
				color = p.light_colour,
				power = f.power[i][0],
				soft = p.light_size * p.light_size,
				skip = p.light_skip,
			},
		)
	case .Off:
	}
	return true
}

@(private)
fire_light_set :: proc(w: ^World, i: int, l: Light) {
	f := &w.fires
	l := l
	l.alive = true
	l.fire = true
	l.fire_cd = fire_cd(f, i)
	l.air = f.glow[i]
	l.moving = i >= f.n
	if l.moving do l.power = 0 // (until it is thrown)
	if f.light[i] == NO_LIGHT do f.light[i] = light_add(w, l)
	else {
		l := l
		l.lamp = w.lights[f.light[i]].lamp
		w.lights[f.light[i]] = l
	}
}

@(private)
fire_load_sourced :: proc(w: ^World, i: int) {
	f := &w.fires
	p := f.params[i]
	ph := effect.fire_physics(p)
	f.puff_hz[i] = ph.puff_hz
	// the soot κ: the fire's mean intensity its measured one (it grows a little slower than κ, the
	// flames hiding their own back: a few secant steps)
	target := p.intensity_cd / shade.LUX_PER_UNIT // (the engine's units: radiance × m²)
	mb := fire_measure_block(f, i)
	r: Fire_Measured
	k0, k1: f32 = 0.5, 2
	mb.fire[0] = effect.fire_pack(p, k0, shade.LUX_PER_UNIT)
	i0 := fire_measure(w, &mb).mean
	for _ in 0 ..< 6 {
		mb.fire[0] = effect.fire_pack(p, k1, shade.LUX_PER_UNIT)
		r = fire_measure(w, &mb)
		if abs(r.mean - target) < 0.002 * target || r.mean == i0 do break
		k2 := k1 + (target - r.mean) * (k1 - k0) / (r.mean - i0)
		k0, i0 = k1, r.mean
		k1 = clamp(k2, 1e-3, 1e3)
	}
	f.block.fire[i] = effect.fire_pack(p, k1, shade.LUX_PER_UNIT)
	c := r.colour
	top := max(c.x, c.y, c.z)
	if top <= 0 do return
	for m in 0 ..< FIRE_MOMENTS do f.power[i][m] = 4 * math.PI * r.moment[m] * (top / r.mean_lum)
	fire_light_set(
		w,
		i,
		Light {
			kind = .Point,
			color = c / top,
			power = f.power[i][0],
			soft = p.light_size * p.light_size,
			skip = p.light_skip,
			at = f.foot[i] + {0, r.centre, 0},
		},
	)
	lo, hi := f.power[i][0], f.power[i][0]
	for v in f.power[i] do lo, hi = min(lo, v), max(hi, v)
	fmt.printfln(
		"fire %d (sourced): %s: Q %.1f kW (L %.2f m, D %.2f m), puffing %.2f Hz, rise %.2f m/s; soot %.3g /m for %.3g cd; light %.2f m up, colour %.3f %.3f %.3f, puff %.0f%%..%.0f%% of mean; flames %.0f cd/m² over %.3f m²",
		i,
		filepath.base(f.paths[i]),
		ph.q_kw,
		p.flame_height,
		p.diameter,
		ph.puff_hz,
		ph.rise,
		k1,
		r.mean * shade.LUX_PER_UNIT,
		r.centre,
		c.x / top,
		c.y / top,
		c.z / top,
		100 * lo / (4 * math.PI * top),
		100 * hi / (4 * math.PI * top),
		r.mean_lum * shade.LUX_PER_UNIT / max(r.area, 1e-6),
		r.area,
	)
}

@(private)
fire_load_campfire :: proc(w: ^World, i: int) {
	f := &w.fires
	p := f.camp[i]
	for k in 0 ..< i do if f.kind[k] == .Campfire && f.paths[k] == f.paths[i] && f.stamps[k] == f.stamps[i] { 	// the same flame, measured already
		f.camp[i], f.block.camp[i], f.power[i], f.night[i] = f.camp[k], f.block.camp[k], f.power[k], f.night[k]
		p = f.camp[i]
		fire_light_set(w, i, Light{kind = .Point, color = f.night[i].colour[0], power = f.power[i][0], soft = p.light_size * p.light_size, skip = p.light_skip, at = f.foot[i], range = p.light_range})
		return
	}
	mb := fire_measure_block(f, i)
	mb.camp[0] = effect.campfire_pack(p, 1)
	r := fire_measure(w, &mb)
	// what soot that hot and that dense gives by itself (cd): its light, unless intensity_cd says another
	own := r.mean_lum * effect.fire_soot_glow(p.temp_hi).x
	if p.intensity_cd <= 0 do p.intensity_cd = own
	f.camp[i].intensity_cd = p.intensity_cd
	target := p.intensity_cd / shade.LUX_PER_UNIT
	scale: f32 = target / r.mean_lum if r.mean_lum > 0 else 0
	f.block.camp[i] = effect.campfire_pack(p, scale)
	c := r.colour
	top := max(c.x, c.y, c.z)
	if top <= 0 do return
	f.power[i][0] = 4 * math.PI * top * scale
	fire_light_set(
		w,
		i,
		Light {
			kind = .Point,
			color = c / top,
			power = f.power[i][0],
			soft = p.light_size * p.light_size,
			skip = p.light_skip,
			at = f.foot[i],
			range = p.light_range,
		},
	)
	// the night's: as strong, of its own colour
	f.night[i] = {{scale, scale}, {c / top, c / top}, {f.power[i][0], f.power[i][0]}}
	mb.camp[0] = effect.campfire_pack(effect.campfire_night(p, 1), 1)
	if rn := fire_measure(w, &mb); rn.mean_lum > 0 {
		cn, sn := rn.colour, target / rn.mean_lum
		tn := max(cn.x, cn.y, cn.z)
		f.night[i].scale[1], f.night[i].colour[1], f.night[i].power[1] =
			sn, cn / tn, 4 * math.PI * tn * sn
	}
	f.night_at = -1 // (fires_update packs it)
	// (2026-12-23) the check: what soot that hot and that dense gives by itself (cd), against intensity_cd: near each other, or the flames block more light than they give (dark smoke by day)
	fmt.printfln(
		"fire %d (campfire): %s: %.3g cd (its soot by its temperature: %.3g cd), colour %.3f %.3f %.3f",
		i,
		filepath.base(f.paths[i]),
		p.intensity_cd,
		own,
		c.x / top,
		c.y / top,
		c.z / top,
	)
}

Fire_Measured :: struct {
	mean, mean_lum: f32, // the mean intensity's luminance (engine units × m²)
	colour:         [3]f32, // the mean intensity's rgb
	moment:         [FIRE_MOMENTS]f32, // the luminance's at each moment
	centre:         f32, // m: the light's centre above the foot
	area:           f32, // m²: what the flames cover seen from the side, the mean
}

@(private)
fire_measure_block :: proc(f: ^Fires, i: int) -> (mb: Fire_Block) {
	mb.count.x = 1
	mb.kind[0] = u32(f.kind[i])
	mb.place[0] = f.block.place[i]
	return
}

// The fire in mb's slot 0 alone: its intensity from 4 sides at 8 moments (fire_measure.slang)
@(private)
fire_measure :: proc(w: ^World, mb: ^Fire_Block) -> (r: Fire_Measured) {
	f := &w.fires
	eng.buffer_upload(w.g, &f.measure_ubo, ([^]byte)(mb)[:size_of(Fire_Block)])
	eng.compute_once(w.g, &f.measure, {FIRE_GRID_X / 8, FIRE_GRID_Y / 8, 1})
	sums := make([][4]f32, FIRE_GRID_X * FIRE_GRID_Y, context.temp_allocator)
	eng.buffer_read(w.g, &f.sums, ([^]byte)(raw_data(sums))[:FIRE_GRID_X * FIRE_GRID_Y * 16])
	total: [4]f64
	moments: [FIRE_MOMENTS]f64
	covered: int
	for s, k in sums {
		total += {f64(s.x), f64(s.y), f64(s.z), f64(s.w)}
		l := f64(s.x) * 0.2126 + f64(s.y) * 0.7152 + f64(s.z) * 0.0722
		moments[(k / FIRE_GRID_X) / 64] += l / 4 // (4 sides)
		if l > 0 do covered += 1
	}
	n := f64(4 * FIRE_MOMENTS)
	r.colour = {f32(total.x / n), f32(total.y / n), f32(total.z / n)}
	r.mean_lum = r.colour.x * 0.2126 + r.colour.y * 0.7152 + r.colour.z * 0.0722
	r.mean = r.mean_lum
	for m in 0 ..< FIRE_MOMENTS do r.moment[m] = f32(moments[m])
	r.centre = f32(total.w / max(n * f64(r.mean_lum), 1e-30))
	if Fire_Kind(mb.kind[0]) == .Sourced {
		rad, hgt := fire_reach(mb.fire[0])
		r.area = f32(f64(covered) / f64(FIRE_GRID_X * FIRE_GRID_Y)) * 2 * rad * hgt
	}
	return
}

// fire.glsl's fire_reach
@(private)
fire_reach :: proc(f: effect.Fire) -> (radius, height: f32) {
	m := 1 + 3.5 * f.size.z + f.flow.z
	return f.size.y * m, f.size.x * m
}

// Each frame: the parameters files saved again (reloaded), each light's strength at time t
@(private)
fires_update :: proc(w: ^World, t: f32) {
	f := &w.fires
	if f.n == 0 do return
	defer fireballs_update(w, t)
	if gain := transmute(u32)(math.pow(2, FIRE_FLAME_EV) *
		   fire_flame_gain(w) *
		   fire_look_weight(w)); gain != f.block.count.y { 	// the menu's Flame exposure, their own
		f.block.count.y = gain
		eng.buffer_update(w.g, &f.ubo, ([^]byte)(&f.block)[:size_of(Fire_Block)])
	}
	if n := fire_night(w); n != f.night_at { 	// dusk and dawn, a file changed
		f.night_at = n
		for i in 0 ..< MAX_FIRES do if f.kind[i] == .Campfire {
			v := f.night[i]
			f.block.camp[i] = effect.campfire_pack(effect.campfire_night(f.camp[i], n), math.pow(v.scale[0], 1 - n) * math.pow(v.scale[1], n))
			f.power[i][0] = math.lerp(v.power[0], v.power[1], n)
			if f.light[i] != NO_LIGHT do w.lights[f.light[i]].color = math.lerp(v.colour[0], v.colour[1], n)
		}
		eng.buffer_update(w.g, &f.ubo, ([^]byte)(&f.block)[:size_of(Fire_Block)])
	}
	if time.since(f.last_check) > 250 * time.Millisecond {
		f.last_check = time.now()
		changed := false
		for i in 0 ..< MAX_FIRES {
			if f.kind[i] == .Off do continue
			if st, err := os.modification_time_by_path(f.paths[i]);
			   err == nil && st != f.stamps[i] {
				if fire_load(w, i) {
					changed = true
					fmt.println("fire: reloaded", f.paths[i])
				} else do f.stamps[i] = st
			}
		}
		if changed do eng.buffer_update(w.g, &f.ubo, ([^]byte)(&f.block)[:size_of(Fire_Block)])
		for i in 0 ..< f.n do if f.spark_paths[i] != "" {
			if st, err := os.modification_time_by_path(f.spark_paths[i]); err == nil && st != f.spark_stamps[i] do sparks_load(w, i)
		}
		for i in 0 ..< f.n do if f.smoke_paths[i] != "" {
			if st, err := os.modification_time_by_path(f.smoke_paths[i]); err == nil && st != f.smoke_stamps[i] do smoke_load(w, i)
		}
		for i in 0 ..< f.n do if f.glow_paths[i] != "" {
			if st, err := os.modification_time_by_path(f.glow_paths[i]); err == nil && st != f.glow_stamps[i] do glow_load(w, i)
		}
	}
	if f.spark_pass.pipeline != 0 &&
	   f.spark_block.count.z != transmute(u32)math.pow(2, FIRE_FLAME_EV) { 	// the first frame, the gain or a file changed
		f.spark_block.count.z = transmute(u32)math.pow(2, FIRE_FLAME_EV)
		for i in 0 ..< f.n do f.spark_block.place[i] = {f.at[i].x, f.at[i].y, f.at[i].z, 1 if f.spark_paths[i] != "" else 0}
		eng.buffer_update(w.g, &f.spark_ubo, ([^]byte)(&f.spark_block)[:size_of(Spark_Block)])
	}
	for i in 0 ..< f.n {
		if f.light[i] == NO_LIGHT do continue
		l := &w.lights[f.light[i]]
		switch f.kind[i] {
		case .Sourced:
			// the measured puff's strength, its moments wrapped round
			x := (t - FIRE_MEASURE_T0) * f.puff_hz[i] * FIRE_MOMENTS
			x -= FIRE_MOMENTS * math.floor(x / FIRE_MOMENTS)
			a := int(x)
			b := (a + 1) % FIRE_MOMENTS
			l.power = math.lerp(f.power[i][a], f.power[i][b], x - f32(a))
		case .Campfire:
			// at the middle tongue, light_height up it, breathing with it
			p := f.camp[i]
			b := effect.campfire_flicker(t, f.seed[i], p)
			l.power = f.power[i][0] * max(1 + p.light_follow * b, 0)
			l.at = f.foot[i] + {0, p.light_height * p.height * (1 + b), 0}
		case .Fireball, .Off:
		}
	}
}

@(private)
fires_close :: proc(w: ^World) {
	g := w.g
	f := &w.fires
	eng.buffer_destroy(g, &f.ubo)
	if f.n == 0 do eng.image_destroy(g, &f.image) // (the full one is the screen's)
	if f.n > 0 {
		eng.compute_destroy(g, &f.march)
		eng.compute_destroy(g, &f.measure)
		eng.buffer_destroy(g, &f.measure_ubo)
		eng.buffer_destroy(g, &f.sums)
		for p in f.paths[:f.n] do delete(p)
		delete(f.ball_path)
		for p in f.spark_paths[:f.n] do delete(p)
		for p in f.glow_paths[:f.n] do delete(p)
		for p in f.smoke_paths[:f.n] do delete(p)
		if f.smoke_pass.pipeline != 0 {
			eng.compute_destroy(g, &f.smoke_pass)
			eng.buffer_destroy(g, &f.smoke_ubo)
		}
		if f.spark_pass.pipeline != 0 {
			eng.compute_destroy(g, &f.spark_pass)
			eng.buffer_destroy(g, &f.spark_ubo)
		}
	}
}
