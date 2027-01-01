// Haze and mist (2026-12-22; src/engine/world/effect/fog.glsl): the scene file's "fog" block to the shader's
// values. Drawn at the end of scene_shade's pixel, and over the flames in fire_march.
package world

import eng ".."
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "core:strings"
import "scene"
import shade "shade"

Fog_Block :: struct {
	haze, mist, haze_air, mist_key, mist_sky, mist_open, grid: [4]f32, // (fog.glsl's Fog)
}

FOG_FLAG :: 128 // scene_shade's p.counts.z
FOG_HAZE_HEIGHT :: 60.0 // m
FOG_MIST_HEIGHT :: 1.5 // m
FOG_HAZE_G :: 0.7 // how forward it scatters (aerosol ~0.6-0.75)
FOG_HAZE_ON :: 0.9 // the share scattered on, not absorbed (town aerosol ~0.85-0.95)
FOG_MIST_G :: 0.85 // a droplet's
// how forward the mist is seen to scatter (a droplet's peak spread by scattering more than once), all of
// what it scatters: the sun's rays in it (2026-12-22, the user: "clear godrays"; for a day only the part off
// the light's way was shown, as for the surfaces' sunlight: 1/4 of it 30 deg from the sun)
FOG_MIST_G_SEEN :: 0.75
FOG_MIST_ON :: 0.98
// (2026-12-22, the user: "for fog no manual compensation is required": the day's boosted rays and darkened
// shade, FOG_RAYS and FOG_SHADE, removed the day they were made: every light by the same model)
FOG_DISC_WHITE :: 5.0 // where a light starts to be shown as white (of mid grey 0.18)
// The near grid (fog_grid.slang; fog.glsl has its cells): the sun's rays, the houses' shadows and the
// fires' and lamps' glow in the air. ZSE_WORLD_FOG_GRID=off: the closed form alone
FOG_NX :: 128
FOG_NY :: 72
FOG_NZ :: 32
FOG_GRID_REACH :: 100 // m
FOG_LIGHT_N :: 64 // each way: a light's map (shaders/lib/light_map.slang), for its glow's shadows

// ZSE_WORLD_FOG=<haze visibility>,<haze height>,<mist visibility>,<mist height> (metres; 0: none, or the
// default height) in place of the file's
@(private)
fog_open :: proc(w: ^World) {
	f := &w.s.file.fog
	if e := eng.env("ZSE_WORLD_FOG"); e != "" && !w.linked {
		v: [4]f32
		for part, i in strings.split(e, ",", context.temp_allocator) do if i < 4 do v[i], _ = strconv.parse_f32(part)
		f.haze_visibility, f.haze_height, f.mist_visibility, f.mist_height = v[0], v[1], v[2], v[3]
	}
	w.fog = eng.buffer_create(size_of(Fog_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
}

// Which light each layer of w.light_map holds, and where it was when its map was traced
@(private)
Glow_Map :: struct {
	light:  int, // 1 + its number (0: none)
	at:     [4]f32, // its place and range then
	stale:  bool, // to be traced again
	movers: bool, // something moving stood near it then
}

// The lights' maps for their glow in the mist: each keeps its layer (lb.maps' w) and is traced again only when it, or
// something near it, has moved (2026-12-24: 26 maps traced a frame in the maze had cost 2.6 ms, for torches that hang
// still). A flying light has none: it casts no shadows. Returns how many to make again: `near` from their shape maps
// (fog_lights_near: their numbers in the first map_at's w), `far` by rays (fog_lights: in the last ones', from the end)
@(private)
glow_maps :: proc(w: ^World, lb: ^Lights_Block) -> (near, far: int) {
	GLOW_MOVED :: 0.05 // m
	if lb.count.w == 0 && lb.count.z == 0 do return
	used: [MAX_LIGHTS]bool
	layer: [MAX_LIGHTS]int
	needs :: proc(w: ^World, lb: ^Lights_Block, i: int) -> bool {return(
			lb.maps[i].z == 0 &&
			(lb.count.w > 0 || lb.count.z & (1 << u32(i)) != 0) \
		)}
	for i in 0 ..< int(lb.count.x) {
		layer[i] = -1
		if needs(w, lb, i) do for m, k in w.glow_maps do if m.light == w.lights_seen[i] + 1 do layer[i], used[k] = k, true
	}
	for i in 0 ..< int(lb.count.x) do if needs(w, lb, i) {
		k := layer[i]
		if k < 0 {
			for u, j in used do if !u && (k < 0 || w.glow_maps[j].light == 0 && w.glow_maps[k].light != 0) do k = j // (an empty one first)
			used[k] = true
			w.glow_maps[k] = {
				light = w.lights_seen[i] + 1,
				stale = true,
			}
		}
		m, at, movers := &w.glow_maps[k], lb.at[i], lb.maps[i].x == 0 || lb.maps[i].y != 0
		lb.maps[i].w = u32(k)
		if !m.stale && linalg.length(at.xyz - m.at.xyz) < GLOW_MOVED && at.w <= m.at.w + 1e-3 && !movers && !m.movers do continue
		m^ = {
			light  = m.light,
			at     = at,
			movers = movers,
		}
		if lb.maps[i].x != 0 {
			lb.map_at[near].w = f32(i)
			near += 1
		} else {
			lb.map_at[MAX_LIGHTS - 1 - far].w = f32(i)
			far += 1
		}
	}
	return
}

// The block for the file's fog under the light lb, and lb itself as the haze leaves it for the surfaces
// (before lb goes to the GPU). The air adds no light: see fog.glsl. A particle's forward scattering
// counts as light that went on (delta scaling, Joseph et al. 1976: g² of what it scatters); the air shows
// only the rest, spread with g / (1 + g): counted in both, it had still added light
@(private)
fog_update :: proc(w: ^World, lb: ^Light_Block) {
	f := w.s.file.fog
	on_land := scene.has_land(&w.s) // its haze is its own air; its mist lies in its valleys, worked out a place at a time (land.odin)
	if on_land do f.haze_visibility = 0
	b: struct {
		haze, mist, key, sky, low: [4]f32,
	} // (haze, mist: extinction, height, g, the share scattered on)
	b.haze = {
		0,
		f.haze_height if f.haze_height > 0 else FOG_HAZE_HEIGHT,
		FOG_HAZE_G / (1 + FOG_HAZE_G),
		FOG_HAZE_ON,
	}
	b.mist = {
		0,
		f.mist_height if f.mist_height > 0 else FOG_MIST_HEIGHT,
		FOG_MIST_G_SEEN,
		FOG_MIST_ON,
	}
	// visibility: where a dark object's contrast has fallen to 2% (Koschmieder: 3.912 / extinction)
	if f.haze_visibility > 0 do b.haze.x = 3.912 / f.haze_visibility
	if f.mist_visibility > 0 do b.mist.x = 3.912 / f.mist_visibility
	up := max(lb.sun.y, 0.02)
	w.fog_sky = 1
	if b.haze.x > 0 {
		depth := b.haze.x * b.haze.y
		// the sun's or moon's light through it; half of what is scattered out of it still comes down, from all over the sky
		through := math.exp(-depth * (1 - FOG_HAZE_ON * FOG_HAZE_G * FOG_HAZE_G) / up)
		back := 0.5 * FOG_HAZE_ON * (1 - through) * max(lb.sun.y, 0) / math.PI
		// the sky's light: what is thrown back up or absorbed on its slanted ways down
		sky := 1 / (1 + 0.75 * (1 - FOG_HAZE_ON * FOG_HAZE_G) * depth * 2)
		before := fog_up(lb)
		for &v in lb.sh do v *= sky
		for k in 0 ..< 3 { 	// (radiance back × (1 + n.y) / 2)
			lb.sh[k] += 0.5 * back * lb.sun_light[k] / 0.282095
			lb.sh[4 + k] += 0.5 * back * lb.sun_light[k] / 0.488603
			lb.sun_light[k] *= through
		}
		w.fog_sky = fog_up(lb) / max(before, 1e-30)
	}
	lit, open: f32 = 1, 1
	if b.mist.x > 0 {
		// the sky's light through the mist, as through the haze: what is thrown back up or absorbed
		sky := 1 / (1 + 0.75 * (1 - FOG_MIST_ON * FOG_MIST_G) * b.mist.x * b.mist.y * 2)
		if !on_land {
			for &v in lb.sh do v *= sky
			w.fog_sky *= sky
			lit, open = fog_town(w, {lb.sun.x, lb.sun.y, lb.sun.z}, b.mist.y)
		}
		if lb.sun.y > 0 {
			b.sky.w = (1 - FOG_MIST_ON * FOG_MIST_G * FOG_MIST_G) * b.mist.x * b.mist.y / up
			lit *= (1 - math.exp(-b.sky.w)) / b.sky.w if b.sky.w > 1e-4 else 1 // the mean over the layer
		}
	}
	side :: 1 - FOG_HAZE_G * FOG_HAZE_G // the share scattered off its way
	b.key = {lb.sun_light.x * side, lb.sun_light.y * side, lb.sun_light.z * side, lit / side}
	for k in 0 ..< 3 { 	// the light's mean over all directions; in the mist the sky's half only where it is open
		mean, slope := lb.sh[k] * 0.282095, lb.sh[4 + k] * 0.488603
		b.sky[k] = mean
		b.low[k] = 0.5 * (max(mean + slope, 0) * open + max(mean - slope, 0))
	}
	// what is the same for every pixel (fog_phase: Henyey-Greenstein's constant in the light)
	hg, mg := b.haze.z, b.mist.z
	hc, mc := (1 - hg * hg) / (4 * math.PI), (1 - mg * mg) / (4 * math.PI)
	block := Fog_Block {
		haze     = {
			b.haze.x,
			1 / b.haze.y,
			b.haze.w,
			(1 - FOG_MIST_ON * FOG_MIST_G * FOG_MIST_G) * b.mist.x,
		},
		mist     = {b.mist.x, 1 / b.mist.y, b.sky.w, 0},
		haze_air = {
			b.haze.w * shade.luminance([3]f32{b.sky.x, b.sky.y, b.sky.z}),
			b.haze.w * hc * shade.luminance([3]f32{b.key.x, b.key.y, b.key.z}),
			1 + hg * hg,
			2 * hg,
		},
		mist_key = {0, 0, 0, 1 + mg * mg},
		mist_sky = {0, 0, 0, 2 * mg},
	}
	if w.fog_grid.pipeline != 0 {
		block.grid = {FOG_GRID_REACH, w.exposure, 1e3, b.mist.w * mc}
		if shade.luminance([3]f32{lb.sun_light.x, lb.sun_light.y, lb.sun_light.z}) *
				   shade.LUX_PER_UNIT <
			   10 &&
		   lb.sun_light.y > 0 { 	// the moon: its light over its drawn disc, against FOG_DISC_WHITE
			la, _ := eye_adaptation(w.sky, 0)
			disc :=
				shade.luminance([3]f32{lb.sun_light.x, lb.sun_light.y, lb.sun_light.z}) /
				(2 * math.PI * (1 - lb.moon_disc.w)) *
				shade.LUX_PER_UNIT *
				0.18 /
				la
			block.grid.z = FOG_DISC_WHITE / max(disc, 1e-6)
		}
		for k in 0 ..< 3 do block.mist_open[k] = block.grid.w * lb.sun_light[k]
	}
	for k in 0 ..< 3 {
		block.mist_key[k] = b.mist.w * mc * b.key[k] * b.key.w
		block.mist_sky[k] = b.mist.w * b.low[k]
	}
	eng.buffer_upload(&w.fog, ([^]byte)(&block)[:size_of(Fog_Block)])
	w.eye_push.eye.z = 1 if b.haze.x > 0 || b.mist.x > 0 else 0
	if w.eye_push.eye.z > 0 do w.flags |= FOG_FLAG
	else do w.flags &~= FOG_FLAG
	if on_land {
		w.flags &~= FOG_FLAG
		w.land.mist_is = {
			b.mist.x,
			1 / b.mist.y,
			(1 - FOG_MIST_ON * FOG_MIST_G * FOG_MIST_G) / up,
			1.5 * (1 - FOG_MIST_ON * FOG_MIST_G),
		}
	}
	if w.gi_built && eng.env("ZSE_WORLD_SKY") != "off" do w.gi.block.gains.y = w.fog_sky // (the GI's rays that meet the sky)
}

// The sky's light on level ground (pbr_sh straight up, luminance)
@(private = "file")
fog_up :: proc(lb: ^Light_Block) -> f32 {
	c: [3]f32
	for &v, k in c do v = lb.sh[k] * 0.282095 + lb.sh[4 + k] * 0.488603 - 0.315392 * lb.sh[24 + k] - 0.546274 * lb.sh[32 + k]
	return max(shade.luminance(c), 0)
}

// Over the whole ground, half the mist's height up (CPU rays, once a change of the sun or the height):
// the share of the mist the sun or moon reaches between the houses, and the share of the sky open to it
@(private = "file")
fog_town :: proc(w: ^World, to: [3]f32, height: f32) -> (lit, open: f32) {
	N :: 32
	WAYS :: 8
	if w.fog_lit_for == {to.x, to.y, to.z, height} do return w.fog_lit, w.fog_open
	size := w.s.file.ground.size
	n_lit, n_open, air: int
	for j in 0 ..< N do for i in 0 ..< N {
		p := [3]f32{((f32(i) + 0.5) / N - 0.5) * size.x, 0.5 * height, ((f32(j) + 0.5) / N - 0.5) * size.y}
		if d, _ := distance(w, p); d <= 0 do continue // inside a house
		air += 1
		if h := ray(w, p, to, 500); !h.ok do n_lit += 1
		for k in 0 ..< WAYS { 	// even over the upper half
			y := (f32(k) + 0.5) / WAYS
			a := 2.399963 * f32(k) + f32(i * 7 + j * 13)
			r := math.sqrt(1 - y * y)
			if h := ray(w, p, {r * math.cos(a), y, r * math.sin(a)}, 500); !h.ok do n_open += 1
		}
	}
	w.fog_lit = f32(n_lit) / f32(max(air, 1))
	w.fog_open = f32(n_open) / f32(max(air * WAYS, 1))
	w.fog_lit_for = {to.x, to.y, to.z, height}
	fmt.printfln(
		"mist: %.0f%% of it in the sun or moon, %.0f%% of the sky open to it",
		100 * w.fog_lit,
		100 * w.fog_open,
	)
	return w.fog_lit, w.fog_open
}

// The town demo re-reads the scene file's fog while running
set_fog :: proc(w: ^World, f: scene.Fog) {
	if w.s.file.fog == f do return
	w.s.file.fog = f
	settings_changed(w, false)
	fmt.println("fog: read again")
}
