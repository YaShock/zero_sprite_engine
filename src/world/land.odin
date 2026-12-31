// The large ground in a world (LARGE_TERRAIN.md, stage 2): a scene file with ground.land has hills by a recipe instead of the plane at 0
// (../land). Its points follow the eye; it is drawn before the shapes, so what it hides is left out as what a wall hides is, and
// what walks, flies and is asked (query.odin, walker.odin) meets the same triangles.
// Programs of their own (scene_resolve_land, scene_shade_land): a scene without a land runs exactly what it ran before.
// Its own shadow (stage 3; ../land/shade.odin): in scene_resolve with the shapes', and in the air (scene_land_air).
// Its surface (stage 4): ../../shared/surface/land.glsl by land.json, read again when it is saved.
// The sky its hills hide, their light on it, and the mist in its valleys (stage 5): ../land/sky.odin, scene_shade, scene_land_mist (the scene file's
// fog: mist_visibility, mist_height, mist_valley, mist_away; its haze is the land's own air).
package world

import "../shared/surface"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:time"
import eng "gpu"
import "land"
import "scene"
import vk "vendor:vulkan"

LAND_FLAG :: 32768 // p.counts.z: a land scene (scene_glass)
LAND_TILES :: 65536 // in a frame

// lib/land_block.slang's
Land_Block :: struct {
	wave:      [4]f32, // the earthquake: its place, its height (0: none), its seconds
	share:     f32, // of the second layer of heights
	reach:     f32, // m: the air lets see no further
	haze:      f32, // of a clear day's
	sea:       u32, // the lowest ground, 0, is water
	last:      [2]i32, // the last ring's last point + 1
	shaded:    u32, // the rings with any of the land's own shadow
	most:      f32,
	dusk:      f32, // the shaded air's part (0: not run)
	flat:      f32, // the albedo of the sky's own ground
	mist_eye:  f32, // m the eye is over the mist's level
	mist_away: f32,
	mist:      [4]f32, // its extinction, 1 / height, what a unit of its depth takes of the sun's light, of the sky's
}

World_Land :: struct {
	on:              bool,
	using l:         land.Land,
	block:           eng.Buffer,
	tiles:           eng.Buffer, // the squares of the ground in view
	n_tiles:         u32,
	draw:            eng.Compute,
	dusk, dusk_even: eng.Image, // scene_land_air's, scene_land_air_even's
	air, air_even:   eng.Compute,
	mist:            eng.Image, // scene_land_mist's
	mist_pass:       eng.Compute,
	round:           vk.Sampler, // for the sky's image: it goes round from side to side
	mist_is:         [4]f32, // Land_Block.mist (fog_update)
	look:            eng.Buffer, // surface.Land_Surface
	look_at:         time.Time, // its file's
	look_checked:    time.Tick,
	reach:           f32,
	was:             f32, // the clock at the last frame
}

@(private)
land_open :: proc(w: ^World) {
	a, g := &w.land, w.g
	from := time.tick_now()
	a.recipe = w.s.file.ground.land
	append(&a.edits, ..w.s.land_edits)
	a.shades = eng.env("NME_SHADOW") != "off" && eng.env("NME_LAND_SHADOW") != "off"
	a.skies = true
	land_sun(w)
	land_valleys(w)
	eye: [3]f32
	if v := w.s.file.views; len(v) > 0 do eye = v[0].eye
	land.build(g, &a.l, eye.xz)
	if !a.shades { 	// (its programs name it all the same)
		a.shade_image = eng.image_create(g, 1, 1, .R16G16_SFLOAT, {.SAMPLED})
		eng.image_general(g, &a.shade_image)
	}
	a.block = eng.buffer_create(g, size_of(Land_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	a.tiles = eng.buffer_create(g, LAND_TILES * 16, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	a.look = eng.buffer_create(g, size_of(surface.Land_Surface), {.UNIFORM_BUFFER, .TRANSFER_DST})
	if l, ok := land_look_read(a); ok do eng.buffer_upload(g, &a.look, slice.bytes_from_ptr(&l, size_of(l)))
	a.draw = eng.raster_create(
		g,
		"land",
		[]eng.Binding {
			eng.Sampled{&a.image, w.bricks.sampler},
			eng.Texels{&a.tiles, .R32G32B32A32_SINT},
			eng.Uniform{&a.block},
		},
		size_of(Push),
		.R32G32_UINT,
		.D32_SFLOAT,
	)
	for i in ([]^eng.Image{&a.dusk, &a.dusk_even}) {
		i^ = eng.image_create(g, DUSK.x, DUSK.y, .R16G16_SFLOAT, {.SAMPLED, .STORAGE})
		eng.image_general(g, i)
	}
	a.air = eng.compute_create(
		g,
		"scene_land_air",
		[]eng.Binding {
			&a.dusk,
			eng.Sampled{&a.image, w.bricks.sampler},
			eng.Uniform{&a.block},
			eng.Sampled{&a.shade_image, w.bricks.sampler},
			&w.vis,
		},
		size_of(Push),
	)
	a.air_even = eng.compute_create(
		g,
		"scene_land_air_even",
		[]eng.Binding{&a.dusk_even, eng.Sampled{&a.dusk, w.bricks.sampler}},
		size_of(Push),
	)
	a.mist = eng.image_create(
		g,
		MIST.x,
		MIST.y,
		.R16G16B16A16_SFLOAT,
		{.SAMPLED, .STORAGE},
		MIST.z,
	)
	eng.image_general(g, &a.mist)
	a.round = eng.sampler_create(g, true)
	a.mist_pass = eng.compute_create(
		g,
		"scene_land_mist",
		[]eng.Binding {
			&a.mist,
			eng.Sampled{&a.image, w.bricks.sampler},
			eng.Uniform{&a.block},
			eng.Sampled{&a.shade_image, w.bricks.sampler},
			eng.Sampled{&a.sky_image, a.round},
		},
		size_of(Push),
	)
	a.on = true
	fmt.printfln(
		"land: %s, %d levelled places, highest %.0f m, %.0f MB, made in %.0f ms",
		a.recipe.kind,
		len(a.edits),
		a.most,
		f32(a.layers * land.RINGS * land.N * land.N * (8 if a.shades else 4)) / 1e6,
		time.duration_milliseconds(time.tick_since(from)),
	)
}

@(private)
land_close :: proc(w: ^World) {
	if !w.land.on do return
	eng.compute_destroy(w.g, &w.land.draw)
	eng.compute_destroy(w.g, &w.land.air)
	eng.compute_destroy(w.g, &w.land.air_even)
	eng.compute_destroy(w.g, &w.land.mist_pass)
	eng.image_destroy(w.g, &w.land.mist)
	vk.DestroySampler(w.g.device, w.land.round, nil)
	eng.image_destroy(w.g, &w.land.dusk)
	eng.image_destroy(w.g, &w.land.dusk_even)
	eng.buffer_destroy(w.g, &w.land.block)
	eng.buffer_destroy(w.g, &w.land.look)
	eng.buffer_destroy(w.g, &w.land.tiles)
	land.destroy(w.g, &w.land.l)
}

LAND_LOOK :: "src/shared/surface/land.json"

// The surface's numbers, if they were saved since the last time (looked at four times a second)
@(private = "file")
land_look_read :: proc(a: ^World_Land) -> (l: surface.Land_Surface, ok: bool) {
	if a.look_at != {} && time.tick_since(a.look_checked) < 250 * time.Millisecond do return
	a.look_checked = time.tick_now()
	at, err := os.modification_time_by_path(LAND_LOOK)
	if err != nil || at == a.look_at do return
	a.look_at = at
	data, derr := os.read_entire_file(LAND_LOOK, context.temp_allocator)
	if derr != nil do return
	p, good := surface.land_parse(data)
	if !good {
		fmt.eprintln("land: cannot read", LAND_LOOK)
		return
	}
	if s := a.recipe.snow; s > 0 do p.snow_height, p.snow_over, p.snow_patches, p.snow_shed, p.snow_slopes, p.snow_high, p.snow = 0.9 * s, 0.12 * s, 0.2 * s, 0.75, 0.5 * s, 0.5, 0.67 * p.snow // (old snow; summits all white; high mountains' snow holds to steeper slopes)
	return surface.land_pack(p), true
}

MIST :: [3]u32{192, 108, 65} // (lib/land_mist.slang)
DUSK :: [2]u32{480, 272} // the shaded air's texels at most, a block of 8 x 8 pixels each (more pixels: larger blocks, lib/land_air.slang)

// How much of it there is to see: by how high the land's shadows tower, and how high that looks from where their ring begins (under a high
// sun they lie flat on the slopes, a few metres of air, or belong to mountains at the horizon)
@(private = "file")
dusk_part :: proc(a: ^World_Land) -> (part: f32) {
	for r in a.dark do part = max(part, math.smoothstep(f32(20), f32(60), a.tall[r]) * math.smoothstep(f32(0.1), f32(0.16), a.tall[r] / (0.4 * land.spacing(r) * land.N / 2)))
	return
}

// The light its shadow is from: the sun or the moon as they stand
@(private)
land_sun :: proc(w: ^World) {
	land.sun_set(
		&w.land.l,
		w.land.shades && w.flags & 1 != 0,
		w.s.to_key,
		w.s.file.sun.angular_size,
	)
}

// The air in its shadow, before it is seen through
@(private)
land_air :: proc(w: ^World, push: ^Push) {
	if !w.land.on do return
	n := [2]u32{u32(push.size_time.x), u32(push.size_time.y)}
	b := max(8, (n.x + DUSK.x - 1) / DUSK.x, (n.y + DUSK.y - 1) / DUSK.y)
	if w.land.mist_is.x > 0 {
		eng.compute_run(w.g, &w.land.mist_pass, MIST.x, MIST.y, push)
	}
	if dusk_part(&w.land) > 0 {
		eng.compute_run(w.g, &w.land.air, (n.x + b - 1) / b, (n.y + b - 1) / b, push)
		eng.compute_run(w.g, &w.land.air_even, (n.x + b - 1) / b, (n.y + b - 1) / b, push)
	}
}

// Which valleys hold mist (the fog's mist_valley)
@(private = "file")
land_valleys :: proc(w: ^World) {
	f := w.s.file.fog
	land.pool_set(
		&w.land.l,
		f.mist_valley,
		8 * (f.mist_height if f.mist_height > 0 else FOG_MIST_HEIGHT),
	)
}

// A frame's: its points after the eye, its squares in view
@(private)
land_frame :: proc(w: ^World, eye, forward: [3]f32, push: ^Push, t: f32) {
	a, g := &w.land, w.g
	land_sun(w)
	fog := w.s.file.fog
	land_valleys(w)
	land.update(g, &a.l, eye.xz, clamp(t - a.was, 0, 0.1))
	a.was = t
	haze := w.s.file.atmosphere.haze if w.s.file.atmosphere.haze > 0 else 1
	a.reach = land.reach(eye.y, a.most, haze)
	aspect, up := push.size_time.x / push.size_time.y * 1.004, f32(1.004) // (a hair wide: the upscaler moves the picture by a part of a pixel)
	focal := push.forward.w
	planes := [4][3]f32 {
		forward * aspect + push.right.xyz * focal,
		forward * aspect - push.right.xyz * focal,
		forward * up + push.up.xyz * focal,
		forward * up - push.up.xyz * focal,
	}
	tiles := make([dynamic][4]i32, 0, 8192, context.temp_allocator)
	land.tiles_into(&a.l, eye, planes[:], {0, a.reach}, &tiles, haze = haze)
	a.n_tiles = u32(min(len(tiles), LAND_TILES))
	last := a.centre[land.RINGS - 1] + land.N / 2
	b := Land_Block {
		{a.quake.at.x, a.quake.at.y, a.quake.amp, a.quake.t},
		land.share(&a.l),
		a.reach,
		haze,
		1 if a.recipe.flood > 0 else 0,
		{i32(last.x), i32(last.y)},
		transmute(u32)a.dark,
		a.most,
		dusk_part(a),
		w.s.file.atmosphere.ground_albedo if w.s.file.atmosphere.ground_albedo > 0 else 0.2,
		eye.y -
		land.pool_at(&a.l, eye.xz) +
		(8 / a.mist_is.y if fog.mist_away > 0 && a.mist_is.y > 0 else 0),
		fog.mist_away,
		a.mist_is,
	}
	eng.writes_begin(g)
	eng.buffer_write(g, &a.block, 0, slice.bytes_from_ptr(&b, size_of(b)))
	eng.buffer_write(g, &a.tiles, 0, slice.to_bytes(tiles[:a.n_tiles]))
	if l, ok := land_look_read(a); ok do eng.buffer_write(g, &a.look, 0, slice.bytes_from_ptr(&l, size_of(l)))
	eng.writes_end(g)
}

// The land changed while playing: a crater, a levelled place, a volcano (needs ground.land.slow to grow slowly); it is there a few frames later
land_change :: proc(w: ^World, e: land.Edit) {
	if w.land.on do append(&w.land.asked, e)
}

// ---------------------------------------------------------------- asked

// The ground's height under a place, as drawn (0 on a plane)
ground_height :: proc(w: ^World, p: [2]f32) -> f32 {return(
		land.height_at(&w.land.l, p) if w.land.on else 0 \
	)}

// Which way the ground faces there
land_facing :: proc(w: ^World, p: [2]f32) -> [3]f32 {
	if !w.land.on do return {0, 1, 0}
	E :: land.FINEST / 2
	x := ground_height(w, p - {E, 0}) - ground_height(w, p + {E, 0})
	z := ground_height(w, p - {0, E}) - ground_height(w, p + {0, E})
	return linalg.normalize([3]f32{x, 2 * E, z})
}

@(private)
land_distance :: proc(w: ^World, p: [3]f32) -> f32 {
	h := p.y - ground_height(w, p.xz)
	return h * land_facing(w, p.xz).y if h < 4 * w.query.cell else h / 2
}

@(private)
land_ray :: proc(w: ^World, o, dir: [3]f32, t_max: f32) -> (t: f32, n: [3]f32, met: bool) {
	t = land.hit(&w.land.l, o, dir, t_max) or_return
	return t, land_facing(w, (o + dir * t).xz), true
}

// ---------------------------------------------------------------- its programs

// The passes that differ on a land, their bindings the usual ones and then its own
@(private)
land_binds :: proc(w: ^World, binds: []eng.Binding, heights: bool) -> []eng.Binding {
	if !scene.has_land(&w.s) do return binds
	a := &w.land
	if heights do return append_to(binds, []eng.Binding{eng.Sampled{&a.image, w.bricks.sampler}, eng.Uniform{&a.block}, eng.Sampled{&a.shade_image, w.bricks.sampler}})
	return append_to(
		binds,
		[]eng.Binding {
			eng.Uniform{&a.block},
			eng.Sampled{&a.dusk_even, w.bricks.sampler},
			eng.Sampled{&a.image, w.bricks.sampler},
			eng.Uniform{&a.look},
			eng.Sampled{&a.sky_image, a.round},
			eng.Sampled{&a.shade_image, w.bricks.sampler},
			eng.Sampled{&a.mist, w.bricks.sampler},
		},
	)
}
