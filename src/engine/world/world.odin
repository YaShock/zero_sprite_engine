// The world (E1, 2026-12-12): NME as a library a program drives. open() reads a scene file (the
// benchmark scenes, ../courtyard/*.json) and builds the renderer for it (S0-E0: the drawn shapes'
// outlines, bricks for generated objects, sun shadow, probe GI, AO, the ground's surface); then a
// program adds, moves and removes objects between frames (box, place, find, move, remove) and
// draws (draw). Changes are written at the next draw, inside its frame: the instance table, the
// list of drawn shapes, the sun lists, new shapes and materials.
//
// Objects are instances: a box the program adds is a shape of the world's own (prototype 0, met
// exactly, no bricks; up to scene.WORLD_ROOM of them, the file's boxes and props included), an
// object of the file's (a house) another placement of its prototype, sharing its bricks.
//
// Settings from the environment, ZSE_WORLD_*, each read where its comment names it. Here:
// ZSE_WORLD_RENDER=exact, _VOXEL, _SHADOW=off, _SOFT_SHADOW=on, _GI=off, _GI_BOUNCE, _AO,
// _GROUND_SURFACE=off, _TONEMAP, _SUN=off, _SKY=off, _EXACT_SHAPES=off, _LIGHTS=off,
// _STATS=camera|shadow|clock, _PRIMARY=march, _EYE=agx|camera (AgX's base look, or a camera's
// exposure, in place of the eye), _NIGHT_STEP=off (Wanat & Mantiuk's) and more; in scene.load:
// ZSE_WORLD_OBJECTS=bricks, _TRACED_PIECES=all and _TRACED_PIECES_GI. The town demo's header
// (src/demos/town/main.odin) says what most of them do.
package world

import eng ".."
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "scene"
import shade "shade"
import "shaders"
import sh "shape"

Push :: struct {
	size_time: [4]f32,
	eye:       [4]f32,
	forward:   [4]f32,
	right:     [4]f32,
	up:        [4]f32,
	sun:       [4]f32,
	counts:    [4]u32,
	ground:    [4]f32,
}
#assert(size_of(Push) == 128)

// lib/light.slang's Light: the sun's way, the sky's light, the sun's and the display's values
Light_Block :: struct {
	sun:                                      [4]f32, // towards the sun; w: its azimuth (the sky map's)
	sh:                                       [shade.SH_VALUES]f32,
	sun_light:                                [4]f32,
	display:                                  [4]f32,
	sun_disc, sun_seen, moon_disc, moon_seen: [4]f32, // E3h: what the sky shows of them
	night_sky:                                [4]f32, // 2026-12-16: the drawn night sky (lib/light.slang's sky_seen): rgb its zenith's radiance, w its share
	glass:                                    [4]f32, // E6 step 4: what a window pane lets through (rgb), w its luminance (0: no glass)
	room:                                     [3][4]f32, // the room with an open door (scene.Room's rows; all 0: none)
	night_look:                               [4]f32, // x: the stars' spread overhead (pixels; NIGHT_STAR_SIGMA); y: the stars' twinkle; z: the moon's sky kept on the drawn sky (night_moon_even)
}
#assert(size_of(Light_Block) == 22 * 16)

// An object's handle: stays valid until the object is removed
Id :: distinct u32
NO_ID :: Id(max(u32))

World :: struct {
	s:                                                                                                  scene.Scene,
	gs:                                                                                                 scene.Gpu_Scene,
	frame:                                                                                              eng.Image,
	distance:                                                                                           eng.Image, // the frame's distances for the engine's looks (depth.odin)
	distance_pass:                                                                                      eng.GpuProgram,
	depth_shared:                                                                                       bool, // share_depth
	hdr:                                                                                                eng.Image, // E3i: the shading's light times the exposure (the eye passes show it)
	eye_tmp:                                                                                            eng.Buffer, // the eye's map: each block's log10 mean luminance (scene_shade): eye_apply's colours
	eye_params:                                                                                         eng.Buffer, // eye_apply's Eye_Params
	mw_map:                                                                                             eng.Buffer, // the Milky Way baked on the sky once (milky_way_bake.slang; eye_apply)
	agx_buf:                                                                                            eng.Buffer, // Blender's AgX LUT (display.odin's agx_lut; eye_apply)
	mw_eye:                                                                                             bool, // E3i: the eye's stars on: eye_apply draws the Milky Way
	sky_kept:                                                                                           ^Sky_Kept, // park.odin's
	moon_off:                                                                                           bool, // E3i: no moon (ZSE_WORLD_MOON=off, set_moon)
	day:                                                                                                Maybe(
		bool,
	), // day or night (set_day; before open: how to open it; nil: the file's own hour)
	turned:                                                                                             bool, // it is the other than the file's
	sun_file:                                                                                           [3]f32, // the file's own sun's way
	mw_baked:                                                                                           bool,
	screen:                                                                                             ^Screen, // what is the screen's size, set before open to another world's to share it (screen.odin)
	linked:                                                                                             bool, // set before open: a portal's other side, its moon and fog as its file has them (ZSE_WORLD_MOON, ZSE_WORLD_FOG: the first world's)
	gi_night:                                                                                           bool, // E3j: no GI rays, the sky's light × a wide occlusion (gi.odin's night; ZSE_WORLD_NIGHT_AO only)
	eye_apply:                                                                                          eng.GpuProgram,
	flare:                                                                                              eng.GpuProgram, // the sun in the lens
	// E5: the scene drawn smaller than the frame (view_size), the eye's picture of it, stretched over the frame
	scale:                                                                                              f32,
	up:                                                                                                 Upscale, // upscale.odin
	low:                                                                                                eng.Image,
	eye_low,
	stretch:                                                                                   eng.GpuProgram,
	eye_curve:                                                                                          Display_Curve, // the eye's display curve (display.odin), as last made
	// the exposure (exposure_apply): fixed at the scene's own level, an 18% card on open ground (the
	// picture's meter, 2026-12-15..19, removed: shelved/meter_removed_2026-12-19)
	exposure_on:                                                                                        bool,
	eye_base:                                                                                           Eye_Params, // the eye's parameters but the curve (eye_params_make's)
	exposure_shown:                                                                                     f32, // the last level printed
	level_at:                                                                                           [2]f32, // log10 of the levels the two below were made for: the scene's and the room's (E6 step 5)
	level_curve:                                                                                        [2]Display_Curve,
	room_ev:                                                                                            f32, // ROOM_EV as last applied
	room_share:                                                                                         f32, // how far the eye is on the room's level
	exposure_set:                                                                                       bool, // exposure_apply has set the curves once (a fixed level never changes)
	scene_la:                                                                                           f32, // log10 of the scene's own adapting luminance (eye_adaptation: open ground)
	eye_push:                                                                                           Eye_Push,
	fires:                                                                                              Fires, // E4 (fire.odin)
	light,
	ground_surface:                                                                              eng.Buffer,
	sky:                                                                                                ^shade.Sky_Map, // E3f: the air's sky (sky_build)
	ev_comp:                                                                                            f32, // the exposure compensation (EV; EXPOSURE_COMP_EV, ZSE_WORLD_EV_COMP), the curve's stops added (ev_curve.odin)
	fog:                                                                                                eng.Buffer, // 2026-12-22: haze and mist (fog.odin)
	fog_lit:                                                                                            f32, // the share of the mist in the sun, for fog_lit_for (the sun's way, the mist's height)
	fog_grid:                                                                                           eng.GpuProgram, // the near grid (fog_grid.slang), what it writes
	fog_smooth:                                                                                         eng.GpuProgram, // its columns evened out
	fog_volume,
	fog_even:                                                                               eng.Image,
	fog_lights:                                                                                         eng.GpuProgram, // how far each light's light gets every way (its glow's shadows)
	fog_lights_near:                                                                                    eng.GpuProgram, // the same from the lights' shape maps
	light_map:                                                                                          eng.Image,
	glow_maps:                                                                                          [MAX_LIGHTS]Glow_Map, // its layers (fog.odin)
	lights_seen:                                                                                        [MAX_LIGHTS]int, // the lights of this frame's block (lights_pack)
	fog_open:                                                                                           f32, // the share of the sky open to it
	fog_lit_for:                                                                                        [4]f32,
	fog_sky:                                                                                            f32, // the sky's light left by the haze (the GI's rays)
	sky_buf:                                                                                            eng.Buffer, // its texels (lib/light.slang's sky_map)
	ground_has_surface:                                                                                 bool,
	gi_at_open:                                                                                         bool, // gi_on as the scene was opened with (reload.odin)
	exact,
	samples,
	soft,
	raster,
	gi_on:                                                                bool, // gi_on: used this frame (the town menu's GI switch; gi_set)
	gi_night_off:                                                                                       bool, // 2026-12-19: the scene's GI left off for the night (E3j's rule)
	gi_built:                                                                                           bool, // 2026-12-18: GI made (the file's), so the menu can switch it on
	shade_gi_pass:                                                                                      eng.GpuProgram, // (with gi_built: the shade pass that reads GI's gather)
	flags:                                                                                              u32,
	voxel,
	soft_w,
	pad:                                                                                 f32,
	glass_lum:                                                                                          f32, // light.glass.w
	gi:                                                                                                 Gi,
	debug_pass,
	tiles_pass,
	march_pass,
	shadow_pass,
	disc_pass,
	shade_pass,
	outline_pass,
	resolve_pass: eng.GpuProgram,
	tile_lists,
	placed_list,
	edges,
	vis,
	clk:                                                           eng.Buffer,
	glass_list:                                                                                         eng.Buffer, // E6: the glass's pixels (scene_faces lists them, scene_glass traces them)
	glass_pass:                                                                                         eng.GpuProgram,
	faces:                                                                                              eng.Buffer, // 2026-12-20: scene_faces' (the houses' face surfaces), per pixel 16 bytes (16 in all: none)
	faces_pass:                                                                                         eng.GpuProgram, // the houses' surfaces
	look_pass:                                                                                          eng.GpuProgram, // the materials whose surface is a look (scene_faces_look)
	looks_folder:                                                                                       string, // the generated folder of its looks.slang (scene.looks_source)
	shapes_folder:                                                                                      string, // the generated folder of its shapes.slang (scene.shapes_source; "": none)
	rock_pass:                                                                                          eng.GpuProgram, // basalt and banners (2026-12-25: a program each, only where a scene has them)
	stone_pass:                                                                                         eng.GpuProgram, // split field stone (2026-12-25)
	signs:                                                                                              eng.Image, // the banners' signs, painted once (banner_paint.slang; 1 texel without any)
	ids,
	depth:                                                                                         eng.Image,
	n_placed:                                                                                           u32,
	placed_eye:                                                                                         [3]f32, // where the eye was when placed_list was last put in order (placed_sort)
	placed_room:                                                                                        int, // shapes the draw lists hold: what can stand near enough at once (room.odin)
	placed_want:                                                                                        int, // the last time's
	placed_lens:                                                                                        f32, // what the room was counted for
	placed_on:                                                                                          bool,
	pictures:                                                                                           Pictures, // far objects drawn from pictures (pictures.odin)
	land:                                                                                               World_Land, // hills instead of the plane (land.odin)
	forest:                                                                                             World_Forest, // on it (forest.odin)
	hooks:                                                                                              Hooks, // the program's own things in it, set before open (hooks.odin)
	over:                                                                                               [3]f32, // the way over the head of who looks, for the next draw (a leaning aircraft's; {}: straight up)
	unseen:                                                                                             Unseen, // which shapes are left out (unseen.odin)
	bricks:                                                                                             scene.Bricks,
	sun_lists:                                                                                          scene.Sun_Lists,
	lamp_maps:                                                                                          scene.Lamp_Maps, // the lamps' (every light that shines all round and stays)
	shape_map:                                                                                          scene.Shape_Map, // the sun's or the moon's shadow without rays (still scenes; ZSE_WORLD_SHAPE_MAP=off: the rays)
	// E1: the program's handles and what it changed since the last draw
	slots:                                                                                              [dynamic]int, // Id -> instance number (-1: removed)
	owners:                                                                                             [dynamic]Id, // instance number -> Id
	free_shapes:                                                                                        [dynamic]int, // the world prototype's shapes given back by remove
	new_shapes:                                                                                         [dynamic]int, // the world prototype's shapes to write
	moved,
	regrouped:                                                                                   bool, // instances moved; instances came or went
	changed:                                                                                            [dynamic]Id, // those that moved
	sun_stale:                                                                                          bool, // the sun lists are older than the objects
	shades,
	shaded:                                                                                     bool, // things that dance cast shadows this frame, or did the last (hooks.odin)
	figures:                                                                                            eng.Buffer, // the bodies drawn, as placed_list (raster/figure.slang)
	n_figures:                                                                                          u32,
	figure_pass:                                                                                        eng.GpuProgram,
	swayed:                                                                                             bool, // some swayed this frame (sway.odin): these
	sways:                                                                                              [dynamic]int,
	n_materials:                                                                                        int, // materials written to the GPU
	// E2: the planes of the world's convex shapes added while running, per shape slot
	slot_planes:                                                                                        [][scene.WORLD_PLANES][4]f32,
	unsolid:                                                                                            [dynamic]bool, // per Id: left out of the CPU's queries (solid)
	query:                                                                                              Query, // the CPU's queries' grid (query.odin)
	breakables:                                                                                         [dynamic]Breakable, // breakable.odin
	debris:                                                                                             Debris, // debris.odin
	flush_ms:                                                                                           f64, // the last draw's CPU time writing the changes (instances, groups, sun lists)
	// E3: point and spot lights (lights.odin): the shaders' block, each pixel's lit bits, their shadow pass
	lights:                                                                                             [dynamic]Light,
	lights_used:                                                                                        int, // E3b: this frame's (lights_pack)
	exposure:                                                                                           f32, // E3c: the camera's (light_block)
	lights_ubo,
	light_mask,
	lights_half,
	light_edges:                                                   eng.Buffer,
	lights_pass,
	lights_half_pass,
	lights_edges_pass:                                                   eng.GpuProgram,
}

// 2026-12-16, night as a tuned blue hour (the user: "directly tune late stage blue hour into night";
// the anchor -7°, picked from debug/clean/anchor_candidates.png): below the anchor the sky is the
// anchor's (its light, colour and the ambient: the sun held at -7°, its azimuth kept), so the eye,
// metering the same picture, stays at the anchor's level and look; the night is then only darker,
// by night_ev (EV): the held sky's light dimmed by it and the eye kept at the anchor's level (the
// meter's reading raised by it), eased in from the anchor to NIGHT_FULL_DEG. The lights stay
// physical, against the anchor's eye: the fire as at the blue hour, standing out more. The sky far brighter than a real night's: intended (a
// designed picture). ZSE_WORLD_NIGHT=off: the physical night as before; ZSE_WORLD_NIGHT_EV=<ev>.
NIGHT_ANCHOR: f32 : -9 // the user, 2026-12-17 (-8 before: debug/night9; first -7: debug/night3/anchor_7_vs_8.png)
NIGHT_FULL_DEG :: -12
NIGHT_EV: f32 = -2 // (the user's menu pick 2026-12-19, debug/town-20261219-012352); -2.5 the user's menu pick 2026-12-18 (debug/town-20261218-003920); the town demo's menu sets it live; -2 before // the user's pick 2026-12-17 with the even light (debug/night7/even_ev_options.png); -3 before, with the held sky's pattern
// The drawn sky on its own curve (the user: "a smooth separation in brightness between the skybox and
// the map lighting"): from the anchor to NIGHT_SKY_DEG the held sky gives way to the night's: the
// real airglow (atmosphere.odin's NIGHT_GLOW at the zenith, brighter towards the horizon: van Rhijn,
// through the air), times NIGHT_SKY_GAIN, in the night light's colour (night_light_tint: the anchor
// sky's zenith; 2026-12-17, was Jensen et al. 2001's painting blue), the warm glow gone with the
// held sky. Its brightness: the zenith shown as the measured eye (W&M, the physical
// night of debug/clean/sun_m18) showed the moonless sky, sRGB ~25. The stars and the Milky Way take
// the same gain, eased in to NIGHT_STARS_DEG; the faintest seen follows the real twilight (Crumey's
// limit against the real sky): the brightest at late dusk, all at full dark.
NIGHT_SKY_DEG :: -10
NIGHT_STARS_DEG :: -18
NIGHT_SKY_GAIN: f32 = 2 // x the real airglow, absolute (the user's menu pick 2026-12-18, debug/town-20261218-003920, with the sky and stars out of the fade; 8.414538 from 2026-12-17; was 86.25 rescaled by the anchor's eye level over the -7° anchor's, 0.0891 cd/m²: the same 8.41 at -9°, the sky kept at one brightness on the screen whatever the anchor)
NIGHT_TWINKLE: f32 = 0.6 // the stars' twinkle (lib/light.slang's stars; ZSE_WORLD_TWINKLE=<k>, 0 off); the user: subtler than 1
// 2026-12-17, the moon at night (the user): its own light and colour, dimmed as the night's (moon_dim)
NIGHT_MOON_HAZE: f32 = 0.2 // the user's menu pick 2026-12-18 (clear air: a tighter, brighter glow); 1 from 2026-12-17: the scene's own air again, AOD 0.1, typical (0.2 for a while, with the drawn halo still on; 0.5 tried; the moon's sky and beam in clear air: aerosol optical depth 0.02 (Krisciunas & Schaefer's Mauna Kea; the scene's haze 1 = 0.1)
// 2026-12-18 (the user's menu levers): the moon's light (its sky glow and its light on the scene) times
// NIGHT_MOON_GAIN on top of the night's dimming; it and the disc each shifted towards the night light's
// blue (night_light_tint, as the skylight; luminance kept) by NIGHT_MOON_BLUE and MOON_DISC_BLUE (0 its
// own colour, 1 all the way)
NIGHT_MOON_GAIN: f32 = 0.3 // (the user's menu pick 2026-12-19, debug/town-20261219-012352)
NIGHT_MOON_BLUE: f32 = 0.5 // (the user's menu pick 2026-12-19, debug/town-20261219-012352)
MOON_DISC_BLUE: f32 = 0.3 // (the user's menu pick 2026-12-19, debug/town-20261219-012352)
night_blue :: proc(a: [3]f32, t: f32) -> [3]f32 {
	y := shade.luminance(a)
	if y <= 0 || t <= 0 do return a
	c := a * night_light_tint
	if yc := shade.luminance(c); yc > 0 do c *= y / yc
	return math.lerp(a, c, t)
}
// 2026-12-18 (the user's menu lever): the stars' spread overhead, pixels (sigma; growing towards the
// horizon as before)
NIGHT_STAR_SIGMA: f32 = 0.5 // (the user's menu pick 2026-12-19, debug/town-20261219-012352)
sky_moon: bool // 2026-12-17: the sky built with the moon (not off: ZSE_WORLD_MOON, F4), for light_block's star limit
night_moon_even: f32 // 2026-12-17: with a moon at night, the light map's airglow (even) part's scale (K x the darkening; sky_build), for the drawn sky to keep the moon's part; 0: no moon
night_light_tint: [3]f32 = {1, 1, 1} // 2026-12-17, the user's experiment: the night light's colour (the anchor sky's zenith, luminance 1; sky_build), taken by the drawn sky, the Milky Way and the stars too (was Jensen et al. 2001's painting blue for the drawn sky, then a per-pixel blue step: shelved/night_v1_2026-12-16)
// 2026-12-17: the real sky at night (the real sun, the moon if on, the scene's air; sky_build), for
// light_block's faintest star and, in the same air, the moon's own light
night_real: shade.Sky_Map
night_real_ok: bool
night_la_anchor: f32 // the eye's level at the anchor (the held sky undimmed, open ground; sky_build)

// The airglow's brightness towards elevation sin sy over the zenith's (lib/light.slang's sky_seen):
// van Rhijn's brightening of a shell 90 km up, through the air (0.2 a unit airmass)
night_glow_profile :: proc(sy: f32) -> f32 {
	s := max(sy, 0)
	r := f32(6371.0 / 6461.0)
	vr := 1 / math.sqrt(1 - r * r * (1 - s * s))
	am := 1 / (s + 0.025 * math.exp(-11 * s))
	return vr * math.exp(-0.2 * (am - 1))
}

night_t :: proc(to_sun: [3]f32, to_deg: f32) -> f32 { 	// 0 at the anchor, 1 at to_deg, smoothstep
	if !night_on() do return 0
	e := math.asin(clamp(linalg.normalize(to_sun).y, -1, 1)) * math.DEG_PER_RAD
	t := clamp((NIGHT_ANCHOR - e) / (NIGHT_ANCHOR - to_deg), 0, 1)
	return t * t * (3 - 2 * t)
}

night_on :: proc() -> bool {return eng.env("ZSE_WORLD_NIGHT") != "off"}

night_sun :: proc(to_sun: [3]f32) -> [3]f32 {
	d := linalg.normalize(to_sun)
	e := math.asin(clamp(d.y, -1, 1)) * math.DEG_PER_RAD
	h := math.sqrt(d.x * d.x + d.z * d.z)
	if !night_on() || e >= NIGHT_ANCHOR || h < 1e-6 do return d
	a := NIGHT_ANCHOR * math.RAD_PER_DEG
	return {d.x / h * math.cos(a), math.sin(a), d.z / h * math.cos(a)}
}

night_ev :: proc(to_sun: [3]f32) -> f32 {
	if !night_on() do return 0
	e := math.asin(clamp(linalg.normalize(to_sun).y, -1, 1)) * math.DEG_PER_RAD
	t := clamp((NIGHT_ANCHOR - e) / (NIGHT_ANCHOR - NIGHT_FULL_DEG), 0, 1)
	ev := NIGHT_EV
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_NIGHT_EV")); ok do ev = v
	return ev * t * t * (3 - 2 * t)
}

// E3f: the sky and the sun from the air (src/engine/world/shade/atmosphere.odin), for the file's sun's way and
// weather; built on the CPU here, again only when the sun or the weather changes
sky_build :: proc(s: ^scene.Scene, m: ^shade.Sky_Map, moon_off := false) {
	t := time.tick_now()
	moon := s.file.moon.to_moon
	if moon_off do moon = {} // ZSE_WORLD_MOON=off, set_moon
	atm := shade.Atmosphere {
		haze          = s.file.atmosphere.haze,
		ground_albedo = s.file.atmosphere.ground_albedo,
	}
	f := math.pow(2, night_ev(s.file.sun.to_sun))
	// 2026-12-17, the moon in the tuned night (the user): at night the held sky without it (its
	// darkening, evening and colour are the moonless night's), the moon's own light added after, real
	// and undimmed (its sky's pattern and its beam, by the real sun: its phase)
	split := f < 1 && moon != {}
	night_moon_even = 0
	night_real_ok = false
	sky_moon = moon != {}
	held_moon := moon if !split else {}
	shade.sky_build(
		m,
		{
			night_sun(s.file.sun.to_sun),
			linalg.normalize(held_moon) if held_moon != {} else {},
			held_moon != {},
		},
		atm,
	)
	s.to_key = m.to_key
	night_la_anchor = max(m.ground_up * shade.LUX_PER_UNIT * 0.18 / math.PI, 1e-6)
	if f < 1 { 	// the night's darkness: the held sky's light dimmed (the key light, the moon, kept)
		// and its warm glow gone from the light too, each texel to its luminance in the zenith's blue,
		// and (2026-12-16, the user: "shouldn't it be omnidirectional now?") its pattern to the
		// airglow's: even all round, van Rhijn's above the horizon (as the drawn sky, lib/light.slang),
		// the ground below it each row's mean; the light on open ground kept (the darkness unchanged).
		// Both as the drawn sky turns (NIGHT_SKY_DEG).
		tg := night_t(s.file.sun.to_sun, NIGHT_SKY_DEG)
		z := shade.sky_map_radiance(m, {0, 1, 0})
		zc := z / max(shade.luminance(z), 1e-12) // the anchor sky's zenith colour (2026-12-17: back, the user's experiment; the neutral light and the eye pass's blue step taken out)
		night_light_tint = zc
		k := m.key * max(m.to_key.y, 0)
		held_up := shade.luminance(m.ground_rgb - k)
		even := tg > 0
		K: f32
		if even {
			NE :: 256
			e_sum: f32
			for i in 0 ..< NE {
				el := (f32(i) + 0.5) / NE * math.PI / 2
				e_sum += night_glow_profile(math.sin(el)) * math.sin(el) * math.cos(el)
			}
			K = held_up / (e_sum * 2 * math.PI * (math.PI / 2 / NE))
		}
		for i in 0 ..< shade.SKY_EL {
			sv := 2 * ((f32(i) + 0.5) / shade.SKY_EL - 0.5)
			el := math.sign(sv) * sv * sv * math.PI / 2
			row := m.texels[i * shade.SKY_AZ:][:shade.SKY_AZ]
			mean: f32
			for t in row do mean += shade.luminance(t.xyz)
			mean /= shade.SKY_AZ
			for &t in row {
				c := math.lerp(t.xyz, shade.luminance(t.xyz) * zc, tg)
				if even do c = math.lerp(c, zc * (K * night_glow_profile(math.sin(el)) if el > 0 else mean), tg)
				t.xyz = c * f
			}
		}
		rs := linalg.normalize(s.file.sun.to_sun)
		shade.sky_build(
			&night_real,
			{rs, linalg.normalize(moon) if moon != {} else {}, moon != {}},
			atm,
		)
		night_real_ok = true
		if split { 	// the moon's light: the real sky with it less the real sky without it, by direction (the maps' azimuths differ)
			mm, m0 := &night_real, new(shade.Sky_Map)
			defer free(m0)
			// 2026-12-17 (the user, "a"): the moon dimmed by the night's darkening too (f, as the held
			// sky's light), the tuned night's rule for all its light; ZSE_WORLD_MOON_DIM=off: real
			moon_dim := f if eng.env("ZSE_WORLD_MOON_DIM") != "off" else 1
			am := atm // 2026-12-17: the moon's sky in clear air (the user: a tighter halo; haze 1 had made it 2-4x Krisciunas & Schaefer's within 20° of the moon)
			am.haze = NIGHT_MOON_HAZE
			if am.haze != (atm.haze if atm.haze > 0 else 1) { 	// (in the scene's own air: night_real)
				mm = new(shade.Sky_Map)
				shade.sky_build(mm, {rs, linalg.normalize(moon), true}, am)
			}
			defer if mm != &night_real do free(mm)
			shade.sky_build(m0, {rs, {}, false}, am)
			for i in 0 ..< shade.SKY_EL {
				for j in 0 ..< shade.SKY_AZ {
					d := shade.sky_map_dir(
						m.origin,
						(f32(i) + 0.5) / shade.SKY_EL,
						(f32(j) + 0.5) / shade.SKY_AZ,
					)
					a := shade.sky_map_radiance(mm, d) - shade.sky_map_radiance(m0, d)
					if shade.luminance(a) > 0 do m.texels[i * shade.SKY_AZ + j].xyz += night_blue(a, NIGHT_MOON_BLUE) * moon_dim * NIGHT_MOON_GAIN // (the two maps' difference: none where it falls under 0)
				}
			}
			m.moon, m.to_moon, m.moon_lit, m.to_sun = mm.moon, mm.to_moon, mm.moon_lit, mm.to_sun // its disc lit by the real sun
			if mm.key != {} do m.key, m.to_key = night_blue(mm.key, NIGHT_MOON_BLUE) * moon_dim * NIGHT_MOON_GAIN, mm.to_key // the key light the moon's (shadows), the same way
			s.to_key = m.to_key
			k = m.key * max(m.to_key.y, 0)
			if even do night_moon_even = K * f // lib/light.slang: the drawn sky keeps the light map's part over the airglow's (the moon's sky)
			fmt.printfln(
				"night: the moon's own light added, x%.3g: %.4g lux facing it (real), lit %.0f%%",
				moon_dim,
				shade.luminance(m.moon) * shade.LUX_PER_UNIT,
				100 * m.moon_lit,
			)
		}
		m.sh = shade.sky_sh_from(m)
		up: [3]f32
		N :: 64
		dw := f32(math.PI / 2 / N * (math.PI / N))
		for i in 0 ..< N {
			th := (f32(i) + 0.5) / N * math.PI / 2
			st, ct := math.sin(th), math.cos(th)
			for j in 0 ..< 2 * N {
				ph := (f32(j) + 0.5) / (2 * N) * 2 * math.PI
				up +=
					shade.sky_map_radiance(m, {st * math.cos(ph), ct, st * math.sin(ph)}) *
					(ct * st * dw)
			}
		}
		m.sky_up = shade.luminance(up)
		m.ground_up = m.sky_up + shade.luminance(k)
		m.ground_rgb = up + k
		if tg > 0 do fmt.printfln("night: the light's pattern %.0f%% the airglow's (even all round); on open ground %.4g lux (held %.4g, x%.3g)", 100 * tg if even else 0, m.sky_up * shade.LUX_PER_UNIT, held_up * shade.LUX_PER_UNIT, f)
	}
	lux := f32(shade.LUX_PER_UNIT)
	fmt.printfln(
		"sky: the air's, %.0f ms; the sun %.4g lux facing it (rgb %.3g %.3g %.3g W/m²), the moon %.4g lux (lit %.0f%%); open ground %.4g lux, the sky's %.4g",
		time.duration_milliseconds(time.tick_since(t)),
		lux * shade.luminance(m.sun),
		m.sun.x,
		m.sun.y,
		m.sun.z,
		lux * shade.luminance(m.moon),
		100 * m.moon_lit,
		lux * m.ground_up,
		lux * m.sky_up,
	)
	g := m.ground_rgb // 2026-12-15: the white-card check (tools/white_card.py): the light on level open ground in colour
	fmt.printfln("sky: open ground light rgb %g %g %g W/m² (linear sRGB)", g.x, g.y, g.z)
}

// E3h: the lamps' mean light on the scene's ground (W/m²): half their light over its area, for the
// exposure's meter (an eye adapts to a lamp-lit street at night; by day it is lost in the sun's)
// (seen: by luminance, for the meter; top: by the brightest channel, as lights are cut)
lamps_on_ground :: proc(w: ^World) -> (seen, top: f32) {
	for l in w.lights do if l.alive && !l.fire { 	// (the flames have their own exposure)
		seen += l.power * shade.luminance(l.color)
		top += l.power
	}
	size := w.s.file.ground.size
	area := 2 * max(size.x * size.y, 1)
	return seen / area, top / area
}

// E3i: the eye (lib/eye.slang, eye_apply): how an adapted eye sees the frame, beside the camera's one
// exposure (ZSE_WORLD_EYE=camera: the camera only, the comparisons with Cycles). 2026-12-14 (nme/README's
// to-do): its adapting luminance one a scene, from the scene's own light: mid grey on open ground
// (the sky, the key light, the lamps' mean), in cd/m², as a manual exposure (Frostbite's, Unreal's);
// no metering a frame (it would pop as the view turns), no adaptation over time (shelved).
MW_W :: 2048 // the baked Milky Way's columns and rows (lib/milky_way_map.slang)
MW_H :: 512

eye_adaptation :: proc(m: ^shade.Sky_Map, lamps: f32) -> (la, strength: f32) {
	la = max((m.ground_up + lamps) * shade.LUX_PER_UNIT * 0.18 / math.PI, 1e-6)
	strength = night_share(la)
	return
}

// E3i: the faintest star the eye sees against the sky it is adapted to (the zenith's luminance,
// within the eye's range of its whole-view adaptation, as eye_apply does): Crumey 2014's limit for a
// sky μ mag/arcsec², 0.426 μ - 2.365 - 2.5 log10 F (F 2: an average observer; fitted for μ 20-22;
// ~6.2 on a dark site), μ = -2.5 log10(L / 108,000 cd/m²)
// sky: the log10 luminance it was taken for
star_limit :: proc(m: ^shade.Sky_Map, la, strength: f32) -> (limit, sky: f32) {
	zenith := shade.luminance(shade.sky_map_radiance(m, {0, 1, 0})) * shade.LUX_PER_UNIT // cd/m²
	g := math.log10(la)
	sky = math.lerp(g, clamp(math.log10(max(zenith, 1e-9)), g - 1.7, g + 1.7), strength)
	mu := -2.5 * (sky - math.log10(f32(108000)))
	return 0.426 * mu - 2.365 - 2.5 * math.log10(f32(2)), sky
}

eye_on :: proc(s: ^scene.Scene) -> bool {
	return(
		!s.file.exposure.fixed &&
		eng.env("ZSE_WORLD_EXPOSURE") != "off" &&
		eng.env("ZSE_WORLD_EYE") != "camera" \
	)
}

// The exposure compensation (2026-12-15, the user: the white card in the noon sun near the top): the
// picture meter's 18% key times 2^EV, as every engine's exposure compensation (Unreal, Unity HDRP,
// Godot); the night step still reads the real luminance. ZSE_WORLD_EV_COMP=<ev> overrides it
EXPOSURE_COMP_EV: f32 = 0

// lib/eye.slang's push
Eye_Push :: struct {
	size:           [4]f32,
	adapt:          [4]f32, // x: log10 of the adapting luminance (cd/m²); y: the exposure; z: the night's share; w: the camera's tone
	eye:            [4]f32, // x: the exposure compensation (2^EV); z: 1 with haze or mist (fog_update); w: the mode (0 the camera, 1 the eye, 2 raw)
	moon:           [4]f32, // the moon on the screen (pixels: x, y, its radius; w 1 when up and in front)
	fwd, right, up: [4]f32, // the camera, for the Milky Way (right.w 1: drawn by eye_apply; up.w 1: a glow in the air)
}

// The sun in the lens (2026-12-28; raster/flare.slang): how strong, 0 none. A camera's, not the eye's: a matter of taste (the menu, ZSE_WORLD_FLARE)
LENS_FLARE: f32 = 1.5 // (the user's pick, 2026-12-29)
Flare_Push :: struct {
	sun, colour, drawn: [4]f32,
}
// For any light in the picture: its way, its colour (the brightest part taken as 1), half its width (radians), how strong. Nothing at all where it is not in the picture
@(private)
flare_draw :: proc(w: ^World, push: ^Push, view: [2]u32, to, colour: [3]f32, wide, strong: f32) {
	most := max(colour.x, colour.y, colour.z)
	f := linalg.dot(to, linalg.cross(push.up.xyz, push.right.xyz))
	if strong <= 0 || most <= 0 || f < 0.05 || w.flare.pipeline == 0 do return
	shape := f32(view.x) / f32(view.y)
	at := [2]f32 {
		push.forward.w * linalg.dot(to, push.right.xyz) / f,
		-push.forward.w * linalg.dot(to, push.up.xyz) / f,
	}
	if abs(at.x) >= shape || abs(at.y) >= 1 do return
	q := Flare_Push {
		{at.x, at.y, strong, max(math.tan(wide) * push.forward.w * f32(view.y) / 2, 4)},
		{colour.x / most, colour.y / most, colour.z / most, shape},
		{f32(view.x), f32(view.y), 1 / f32(w.hdr.extent.width), 1 / f32(w.hdr.extent.height)},
	}
	eng.memory_barrier(
		eng.frame_commands(),
		{.COMPUTE_SHADER},
		{.SHADER_WRITE},
		{.VERTEX_SHADER},
		{.SHADER_READ},
	)
	eng.raster_draw(&w.flare, &w.frame, nil, {}, 6, 9, &q, onto = true)
}

// eye_apply's parameters (its prm)
Eye_Params :: struct {
	key:   [4]f32, // prm[0] x: the moon's disc's mean share of white (MOON_DISC_MEAN); y: the night's share; z: the fires' own adapting luminance (fire.odin's fire_shown_la; 0 none); w: the stars' gain
	look:  [4]f32, // prm[1] x: AgX's strength on the fires' part (fire.odin's FIRE_AGX); the room by night (ROOM_EV): y how far the eye is in it, z the picture a cd/m², w the fires' real light over what the HDR holds of it
	moon:  [4]f32, // prm[2] xyz: the moon disc's colour (luminance 1; 2026-12-17); w unused
	curve: Display_Curve, // 2026-12-15: AgX + Wanat & Mantiuk (display.odin): prm[3] the curve's range, prm[4] its scale, prm[5-11] its nodes
}
#assert(offset_of(Eye_Params, curve) == 3 * 16) // (2026-12-17: the white balance's three rows, unused since 2026-12-15, removed)


// E3i, the night's look (tuned 2026-12-13 to the user's reference game shots, past the eye model):
// each fades in with night_share. E3k: its values are the scene file's "look" (scene.Look,
// LOOK_DEFAULT; the town demo re-reads it when the file changes: set_look)
GI_NIGHT_LA :: 0.1 // cd/m²: the eye's adaptation under which the probes are off (moonlight 0.01; the blue hour 3.7)
NIGHT_AO_RADIUS :: 8.0 // metres: the night's occlusion of the sky's light, when ZSE_WORLD_NIGHT_AO asks for it without a number

// How far the eye is into the night: the rods' share for the whole view adapted to la cd/m² (as
// eye_apply's, CIE 191: 0 at 5 cd/m², 1 at 0.005)
night_share :: proc(la: f32) -> f32 {
	return clamp((math.log10(f32(5)) - math.log10(max(la, 1e-9))) / 3, 0, 1)
}

// lib/light.slang's Light for the sky m (lamps: lamps_on_ground)
light_block :: proc(s: ^scene.Scene, m: ^shade.Sky_Map, lamps: f32 = 0) -> (l: Light_Block) {
	k := m.to_key
	l.sun = {k.x, k.y, k.z, m.origin}
	light := m.key
	if eng.env("ZSE_WORLD_SUN") == "off" do light = {}
	if eng.env("ZSE_WORLD_SKY") != "off" do l.sh = m.sh
	l.sun_light = {light.x, light.y, light.z, 1}
	tone := s.file.tonemap
	if t := eng.env("ZSE_WORLD_TONEMAP"); t != "" do tone = t
	// 2026-12-19 (the user: the sun's disc exactly the moon's size): drawn at the moon's drawn size (the
	// look's moon_drawn, the F1 menu's), its light the same, spread over it (was its true 0.53°; the
	// shadows' softness keeps the file's angular_size)
	disk := s.file.look.moon_drawn / 2 * math.RAD_PER_DEG
	l.display = {
		2 if tone == "filmic" else 0,
		exposure(s, m, lamps),
		0 if eng.env("ZSE_WORLD_STARS") == "off" else 1,
		0 if eng.env("ZSE_WORLD_AMBIENT_SPEC") == "off" else 1,
	}
	l.sun_disc = {m.to_sun.x, m.to_sun.y, m.to_sun.z, math.cos(disk)}
	l.sun_seen = {m.sun.x, m.sun.y, m.sun.z, 1}
	stars: f32 // E3i: the eye's faintest star (0: all, the camera's)
	l.sun_seen.w = 1 // the stars' gain
	if eye_on(s) {
		la, strength := eye_adaptation(m, lamps)
		stars, _ = star_limit(m, la, strength)
		l.display.z *= 2 // the eye's stars (lib/light.slang)
		l.sun_seen.w = math.lerp(f32(1), s.file.look.star_gain, strength) // the night's look
		if ts := night_t(s.file.sun.to_sun, NIGHT_SKY_DEG); ts > 0 { 	// 2026-12-16: the night's drawn sky and stars (NIGHT_SKY_DEG)
			phys := &night_real // the real sky, for the faintest star seen (sky_build's)
			if !night_real_ok { 	// (no darkening: ZSE_WORLD_NIGHT_EV=0)
				phys = new(shade.Sky_Map)
				moon := s.file.moon.to_moon if sky_moon else {} // the moon off (F4, ZSE_WORLD_MOON): not in the real sky either
				shade.sky_build(
					phys,
					{
						linalg.normalize(s.file.sun.to_sun),
						linalg.normalize(moon) if moon != {} else {},
						moon != {},
					},
					{
						haze = s.file.atmosphere.haze,
						ground_albedo = s.file.atmosphere.ground_albedo,
					},
				)
			}
			defer if phys != &night_real do free(phys)
			pla, pstrength := eye_adaptation(phys, lamps)
			stars, _ = star_limit(phys, pla, pstrength)
			gain := s.file.look.sky_gain if s.file.look.sky_gain > 0 else NIGHT_SKY_GAIN // (the scene's look, live in the town demo)
			if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_NIGHT_SKY_GAIN")); ok do gain = v
			l.sun_seen.w =
				math.lerp(f32(1), s.file.look.star_gain, pstrength) *
				math.lerp(f32(1), gain, night_t(s.file.sun.to_sun, NIGHT_STARS_DEG))
			l.night_look.x = NIGHT_STAR_SIGMA
			l.night_look.y = NIGHT_TWINKLE
			l.night_look.z = night_moon_even // the moon's sky kept on the drawn sky (0: no moon)
			if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_TWINKLE")); ok do l.night_look.y = v
			b := night_light_tint * (f32(shade.NIGHT_GLOW) * gain / f32(shade.LUX_PER_UNIT))
			l.night_sky = {b.x, b.y, b.z, ts}
			fmt.printfln(
				"night: the drawn sky %.0f%% the night's (x%g the airglow, the light's colour), the stars x%.3g, to magnitude %.1f (the real sky's)",
				100 * ts,
				gain,
				l.sun_seen.w,
				stars,
			)
		}
		fmt.printfln(
			"eye: adapted to %.3g cd/m² (mid grey on open ground), the night's share %.0f%%; stars to magnitude %.1f",
			la,
			100 * strength,
			stars,
		)
	}
	gl := scene.glass_through(s)
	l.glass = {gl.x, gl.y, gl.z, linalg.dot(gl, [3]f32{0.2126, 0.7152, 0.0722})}
	if len(s.rooms) > 0 do l.room = s.rooms[0].rows
	r := s.file.look.moon_drawn / 2 * math.RAD_PER_DEG
	true_area := 2 * math.PI * (1 - math.cos(f32(shade.MOON_SIZE / 2 * math.RAD_PER_DEG)))
	glow := m.moon / (true_area * max(m.moon_lit, 0.02)) // the lit disc's radiance
	l.moon_disc = {m.to_moon.x, m.to_moon.y, m.to_moon.z, math.cos(r)}
	l.moon_seen = {glow.x, glow.y, glow.z, stars}
	return
}

// E3b/E3c/E3f: the camera's exposure from the sky's and the key light's light on open ground and
// (E3h) the lamps' mean on the ground, once (src/engine/world/shade/exposure.odin). ZSE_WORLD_EXPOSURE=off: 1
// (radiance compared with Cycles).
MAPPED_FLAG :: 2048 // scene_resolve.slang
LAMPS_FLAG :: 4096
HDR_HEADROOM_CDM2 :: 20000 // cd/m²: the brightest the HDR target keeps exact (a flame: ~10,000-16,000 measured)

exposure :: proc(s: ^scene.Scene, m: ^shade.Sky_Map, lamps: f32 = 0) -> f32 {
	if s.file.exposure.fixed || eng.env("ZSE_WORLD_EXPOSURE") == "off" do return 1
	ev := shade.light_ev(m.ground_up + lamps)
	x, comp := shade.exposure(ev, s.file.exposure.stops, s.file.exposure.curve, eye_on(s)) // E3i: the eye's own
	if eye_on(s) {
		// 2026-12-16: the HDR target's scale (eye_apply divides it out): at night the ground's level
		// had put a 10,000 cd/m² flame ~26 stops over mid grey, past half floats' 65504 (clipped,
		// red and green alike: yellow, its brightness lost); capped so HDR_HEADROOM_CDM2 fits (only
		// at night: by day x is ~10^5 times smaller)
		top := f32(65504) / (HDR_HEADROOM_CDM2 / f32(shade.LUX_PER_UNIT))
		if x > top {
			fmt.printfln(
				"exposure: the HDR's scale capped x%.3g -> x%.3g (%g cd/m² kept under half floats' top)",
				x,
				top,
				f32(HDR_HEADROOM_CDM2),
			)
			x = top
		}
	}
	fmt.printfln(
		"exposure: scene EV100 %.2f (lamps %.3g lux on the ground), compensation %+.2f stops, scene %+.1f: x%.3f",
		ev,
		lamps * shade.LUX_PER_UNIT,
		comp,
		s.file.exposure.stops,
		x,
	)
	return x
}

// E3f: the sky for Cycles and Godot, beside the scene: sky/<scene>.hdr (shade.sky_write_hdr) and
// sky/<scene>.json (the sun's light, the exposure, where lights end), so all three share NME's
// (%g: the moon's light, ~1e-6 W/m², was written as 0 with %f: Cycles and Godot had no moon until 2026-12-14)
sky_export :: proc(w: ^World, path: string) {
	dir := fmt.tprintf("%s/sky", filepath.dir(path))
	os.make_directory(dir)
	stem := filepath.stem(path)
	hdr := fmt.tprintf("%s/%s.hdr", dir, stem)
	if !shade.sky_write_hdr(w.sky, hdr, 1024, 512) do fmt.eprintfln("sky: could not write %s", hdr)
	m := w.sky
	js := fmt.tprintf(
		`{{"about": "NME's sky (world.sky_export; src/engine/world/shade/atmosphere.odin). %s.hdr: equirectangular, row 0 up, column x along azimuth atan2(z, x) = (x + 0.5) / width * 2 pi - pi; radiance W/m2/sr (31831 lux a W/m2); to_sun and sun_irradiance: the key light's (the sun, or the moon by night)",
 "to_sun": [%f, %f, %f], "sun_irradiance": [%g, %g, %g], "sky_up": %g, "ground_up": %g, "exposure": %g, "light_radius": %g, "light_cap_lux": %g}}
`,
		stem,
		m.to_key.x,
		m.to_key.y,
		m.to_key.z,
		m.key.x,
		m.key.y,
		m.key.z,
		m.sky_up,
		m.ground_up,
		w.exposure,
		f32(LIGHT_RADIUS_MOST),
		LIGHT_EDGE_LUX,
	)
	jp := fmt.tprintf("%s/%s.json", dir, stem)
	if os.write_entire_file(jp, transmute([]u8)js) != nil do fmt.eprintfln("sky: could not write %s", jp)
}

// eye_apply's parameters for the scene adapted to la (cd/m²), zero when the eye is off
// 2026-12-17 (the user: brighter, towards the clipped one): the moon's disc's mean share of the display's white (eye_apply; 0.25 for a while, the look's night_lights, removed)
MOON_DISC_MEAN: f32 = 0.7 // (the user's menu pick 2026-12-19, debug/town-20261219-012352); 0.5 before

eye_params_make :: proc(w: ^World, lb: ^Light_Block, la, strength: f32) -> (e: Eye_Params) {
	if !eye_on(&w.s) do return
	look := &w.s.file.look
	e.key = {MOON_DISC_MEAN, strength, 0, lb.sun_seen.w}
	dw, db := display_white()
	e.curve = display_curve(la, dw, db)
	w.eye_curve = e.curve
	fmt.printfln(
		"eye: AgX's mid grey %.3f (%.3g cd/m² on a %.0f cd/m² display, black %.3g); W&M's night step from %.0f to %.3g cd/m²: mid grey shown at %.3g cd/m²",
		e.curve.scale.y,
		e.curve.scale.y * dw,
		dw,
		db,
		f32(LA_REF),
		la,
		e.curve.scale.y * dw * display_at(&e.curve, la),
	)
	e.look = {1, 1, 1, 0}
	// (2026-12-18, the user: the Milky Way in its own colour; the night light's tint on it removed)
	ms := [3]f32{lb.moon_seen.x, lb.moon_seen.y, lb.moon_seen.z}
	if shade.luminance(ms) > 0 do e.moon.xyz = night_blue(ms / shade.luminance(ms), MOON_DISC_BLUE) // 2026-12-17: the disc's colour, shown under white (eye_apply); 2026-12-18: MOON_DISC_BLUE of the way to the night light's blue
	e.key.z = fire_shown_la(w) // 2026-12-20: the fires' own exposure (fire.odin)
	e.look.x = FIRE_AGX
	w.eye_base = e
	if eng.env("ZSE_WORLD_EYE") == "agx" { 	// the Cycles check (LIGHT_CURVE.md): exposure and AgX only, no night step
		e.curve.t = {}
		e.curve.scale.x = 1
		fmt.println("eye: ZSE_WORLD_EYE=agx: exposure and AgX only")
	}
	return
}

// Day or night (2026-12-24, the user: N, "day should be mid-day"): a scene's own hour is one of the two, the other is
// this sun with no moon. Midday: 60 degrees up (June in the middle of Europe), from where town_cycle_40's stands
NOON_SUN :: [3]f32{0.41291, 0.86603, 0.28198}
NIGHT_SUN :: [3]f32{0.62019, -0.682, -0.38762} // (town_cycle_fullmoon's)

is_day :: proc(w: ^World) -> bool {return w.s.file.sun.to_sun.y > 0}

@(private = "file")
turn_sun :: proc(w: ^World, day: bool) {
	w.day, w.turned = day, day != (w.sun_file.y > 0)
	w.s.file.sun.to_sun = w.sun_file if !w.turned else NOON_SUN if day else NIGHT_SUN
}

set_day :: proc(w: ^World, day: bool) {
	if day == is_day(w) do return
	turn_sun(w, day)
	relight(w, true)
	if w.gi_built && !w.gi_night && eng.env("ZSE_WORLD_GI") != "on" { 	// (E3j's rule: none by night)
		w.gi_night_off = math.pow(10, w.scene_la) < GI_NIGHT_LA
		gi_set(w, !w.gi_night_off)
		w.gi_at_open = w.gi_on
	}
}

// E3i: the moon on or off while running (the town demo's F4; ZSE_WORLD_MOON=off at the start): the sky,
// its light, the exposure and the eye's level again, as open
set_moon :: proc(w: ^World, on: bool) {
	w.moon_off = !on
	relight(w, true)
}

// 2026-12-18: the town demo's settings menu changed a value (NIGHT_EV, NIGHT_MOON_HAZE: sky true;
// NIGHT_TWINKLE, MOON_DISC_MEAN, the look: sky false): what depends on it again
settings_changed :: proc(w: ^World, sky: bool) {relight(w, sky)}

// E3k: the file's look changed (the town demo re-reads it while running): what depends on it again
set_look :: proc(w: ^World, look: scene.Look) {
	w.s.file.look = look
	relight(w, false)
	fmt.println("look: read again")
}

// The light block, exposure, the eye's level and parameters; sky: the sky built again first
@(private = "file")
relight :: proc(w: ^World, sky: bool) {
	w.up.relit = true
	w.gi.block.wake.y = 1
	w.forest.meadow.light_due = true
	eng.wait_idle()
	if sky {
		sky_build(&w.s, w.sky, w.moon_off || w.turned)
		eng.buffer_upload(&w.sky_buf, ([^]byte)(&w.sky.texels)[:size_of(w.sky.texels)])
	}
	lamps, _ := lamps_on_ground(w)
	lb := light_block(&w.s, w.sky, lamps)
	w.mw_eye = lb.display.z > 1.5
	milky_way(w)
	w.exposure = lb.display.y
	fog_update(w, &lb) // (dims lb by the haze)
	eng.buffer_upload(&w.light, ([^]byte)(&lb)[:size_of(Light_Block)])
	la, strength := eye_adaptation(w.sky, lamps)
	ep := eye_params_make(w, &lb, la, strength)
	eng.buffer_upload(&w.eye_params, ([^]byte)(&ep)[:size_of(Eye_Params)])
	w.eye_push.adapt = {math.log10(la), lb.display.y, strength, lb.display.x}
	w.scene_la = math.log10(la)
	w.exposure_set = false // (exposure_apply starts afresh: eye_params, just written, are without its part. By day the level alone looked unchanged: a white picture)
	if eng.env("ZSE_WORLD_SHADOW") != "off" {
		if lb.sun_light.x + lb.sun_light.y + lb.sun_light.z <= 0 || w.s.to_key.y <= 0 do w.flags &~= 1
		else do w.flags |= 1
	}
	if sky && !w.exact && linalg.length(w.s.to_key - w.shape_map.head.h.xyz) > 1e-5 { 	// another light: its map again
		w.shape_map.on, w.shape_map.made = false, false
		if w.raster && w.flags & 1 != 0 {
			loose := make([]bool, len(w.s.instances), context.temp_allocator) // (moved since the lamps' maps were made: still a moving thing)
			for inst, i in w.s.instances do loose[i] = inst.still == 0
			scene.shape_map_destroy(&w.shape_map)
			w.shape_map = scene.shape_map_build(
				&w.s,
				w.s.to_key,
				map_from(w),
				!w.soft && !w.samples && eng.env("ZSE_WORLD_SHAPE_MAP") != "off",
			)
			for &inst, i in w.s.instances do if loose[i] do inst.still = 0
			if w.shape_map.on do scene.shape_map_moves(&w.shape_map, &w.s)
			resolve_make_again(w)
		}
	}
	if sky do w.sun_stale = true
}

// How far off a texel of the shape map's exact level is no less than a pixel of the picture (m)
@(private = "file")
map_from :: proc(w: ^World) -> f32 {
	fov := w.s.file.camera.fov_y if w.s.file.camera.fov_y > 0 else CAMERA_FOV_Y
	return scene.MAP_TEXEL * f32(w.frame.extent.height) / (2 * math.tan(math.to_radians(fov) / 2))
}

// The shape map's tiles round the viewer: before anything of the frame uses them
@(private = "file")
map_follow :: proc(w: ^World, eye: [3]f32) {
	if scene.shape_map_lost(&w.shape_map, eye) {
		eng.wait_idle()
		if scene.shape_map_again(&w.shape_map, eye) do resolve_make_again(w)
	}
	scene.shape_map_follow(&w.shape_map, eye)
}

@(private)
resolve_make_again :: proc(w: ^World) {
	eng.program_destroy(&w.resolve_pass)
	resolve_make(w)
}

// What each pixel shows and its shadows, bound to the shape maps as they stand
@(private = "file")
resolve_make :: proc(w: ^World) {
	w.resolve_pass = shaders.compute_create(
		"scene_resolve_forest" if w.forest.on else "scene_resolve_land" if w.land.on else "scene_resolve",
		forest_binds(w, land_binds(w, resolve_binds(w), true), true),
		size_of(Push),
	)
	picture_resolve_make(w)
}

@(private)
resolve_binds :: proc(w: ^World) -> []eng.Binding {
	gs, bricks, m, n := &w.gs, &w.bricks, &w.shape_map, &w.lamp_maps
	shapes, planes :=
		eng.Texels{&gs.shapes, .R32G32B32A32_UINT}, eng.Texels{&gs.planes, .R32G32B32A32_SFLOAT}
	return slice.clone(
		[]eng.Binding {
			&w.vis,
			eng.Table{&bricks.top, &w.gs.instances},
			shapes,
			planes,
			&w.ids,
			eng.Uniform{&m.ubo},
			eng.Texels{&m.pool, .R32G32_UINT},
			eng.Texels{&m.pool, .R32_UINT},
			eng.Texels{&m.pool, .R32G32B32A32_SFLOAT},
			eng.Uniform{&w.lights_ubo},
			&w.light_mask,
			eng.Texels{&n.texels, .R32G32_UINT},
			eng.Texels{&n.ids, .R32G32_UINT},
			eng.Texels{&n.planes, .R32G32B32A32_SFLOAT},
			&w.unseen.seen,
			&w.unseen.bases,
		},
		context.temp_allocator,
	)
}

// The Milky Way baked once, when first seen: it is fixed on the sky (eye_apply had made its noise a sky pixel, 0.3-0.67 ms a frame at 1440p)
@(private = "file")
milky_way :: proc(w: ^World) {
	if !w.mw_eye || w.mw_baked do return
	w.mw_baked = true
	bake := shaders.compute_create("milky_way_bake", []eng.Binding{&w.mw_map})
	eng.compute_once(&bake, {MW_W / 8, MW_H / 8, 1})
	eng.program_destroy(&bake)
}

// moon_off: whether the moon is out (nil: as ZSE_WORLD_MOON says, or the file)
open :: proc(w: ^World, path: string, moon_off: Maybe(bool) = nil) -> bool {
	s, ok := scene.load(path)
	if !ok do return false
	open_scene(w, path, s, moon_off)
	return true
}

// The world of a scene already loaded (open's; reload.odin's)
open_scene :: proc(w: ^World, path: string, s: scene.Scene, moon_off: Maybe(bool) = nil) {
	screen_open(w)
	w.s = s
	// its shapes that are looks, in every shader that meets shapes from now on (step 5 of
	// "Merging NME"): those it reads compiled again with them, all at once
	if len(w.s.shape_looks) > 0 {
		w.shapes_folder = shaders.generated_folder(
			"shapes.slang",
			scene.shapes_source(&w.s),
			context.allocator,
		)
		shaders.set_shapes_folder(w.shapes_folder)
		shaders.precompile()
	}
	w.sun_file = s.file.sun.to_sun
	if day, ok := w.day.?; ok do turn_sun(w, day)
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_FOV")); ok && v > 0 && v < 170 do w.s.file.camera.fov_y = v
	w.debris.params = w.s.file.destruction.debris
	if w.debris.params.gravity == 0 do w.debris.params.gravity = 9.81
	if w.debris.params.density == 0 do w.debris.params.density = 1500
	stored, placed := scene.counts(&w.s)
	fmt.printfln(
		"scene %s: %d prototypes, %d instances; %d shapes stored, %d placed (%.1fx shared)",
		filepath.base(path),
		len(w.s.protos),
		len(w.s.instances),
		stored,
		placed,
		f32(placed) / f32(max(stored, 1)),
	)
	for p in w.s.protos do fmt.printfln("  %s: %d shapes, %d meet shadow rays, %d GI and AO rays, %d cast far shadows", p.name, len(p.shapes), p.traced, p.lit, p.bold if p.bold > 0 else len(p.shapes))

	w.gs = scene.upload(&w.s)
	w.n_materials = len(w.s.material_names)
	fmt.printfln(
		"GPU: %d shapes (%.2f MB), %d planes (%.2f MB), %d instances",
		w.gs.n_shapes,
		f32(w.gs.shapes.size) / 1e6,
		w.gs.n_planes,
		f32(w.gs.planes.size) / 1e6,
		w.gs.n_instances,
	)
	for i in 0 ..< len(w.s.instances) {
		append(&w.slots, i)
		append(&w.owners, Id(i))
		append(&w.unsolid, false)
	}
	w.slot_planes = make([][scene.WORLD_PLANES][4]f32, scene.WORLD_ROOM)
	w.query.dirty = true

	// S3: the ground's procedural surface (all 0 when its material has none)
	gsurf := scene.ground_surface(&w.s)
	w.ground_surface = eng.buffer_create(
		size_of(scene.Ground_Surface),
		{.UNIFORM_BUFFER, .TRANSFER_DST},
	)
	eng.buffer_upload(&w.ground_surface, ([^]byte)(&gsurf)[:size_of(scene.Ground_Surface)])
	w.ground_has_surface = gsurf.base.w > 0
	if w.ground_has_surface do fmt.printfln("ground: surface %s", w.s.file.materials[w.s.file.ground.paved.material if scene.has_land(&w.s) else w.s.file.ground.material].surface)

	if eng.env("ZSE_WORLD_LIGHTS") != "off" { 	// ZSE_WORLD_LIGHTS=off: no point lights (the night's moon and sky alone)
		lights_from_file(w)
		lights_from_glow(w)
	}
	if len(w.lights) > 0 do fmt.printfln("lights: %d", len(w.lights))
	if v, vok := strconv.parse_f32(eng.env("ZSE_WORLD_LIGHT_RADIUS")); vok && v > 0 do light_radius_most = v
	w.sky = new(shade.Sky_Map)
	w.moon_off =
		moon_off.? or_else ((s.file.moon.off && eng.env("ZSE_WORLD_MOON") != "on" || eng.env("ZSE_WORLD_MOON") == "off") if !w.linked else s.file.moon.off)
	sky_build(&w.s, w.sky, w.moon_off || w.turned)
	lamps, _ := lamps_on_ground(w)
	lb := light_block(&w.s, w.sky, lamps)
	w.mw_eye = lb.display.z > 1.5
	w.exposure = lb.display.y
	sky_export(w, path)
	fog_open(w)
	fog_update(w, &lb) // (dims lb by the haze)
	w.glass_lum = lb.glass.w
	w.light = eng.buffer_create(size_of(Light_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	eng.buffer_upload(&w.light, ([^]byte)(&lb)[:size_of(Light_Block)])
	w.sky_buf = eng.buffer_create(size_of(w.sky.texels), {.STORAGE_BUFFER, .TRANSFER_DST})
	eng.buffer_upload(&w.sky_buf, ([^]byte)(&w.sky.texels)[:size_of(w.sky.texels)])

	w.frame = screen_image(
		w,
		.Frame,
		window.width,
		window.height,
		.R8G8B8A8_UNORM,
		{.STORAGE, .TRANSFER_SRC, .COLOR_ATTACHMENT},
		false,
	)
	frame := &w.frame
	{ 	// E3i: the eye (lib/eye.slang)
		ew, eh := window.width, window.height
		lw, lh := (ew + 7) / 8, (eh + 7) / 8
		w.hdr = screen_image(
			w,
			.Hdr,
			ew,
			eh,
			.R16G16B16A16_SFLOAT,
			{.STORAGE, .SAMPLED, .COLOR_ATTACHMENT},
			false,
		)
		w.eye_tmp = screen_buffer(w, .Eye_Tmp, int(lw * lh) * 4, {.STORAGE_BUFFER})
		la, strength := eye_adaptation(w.sky, lamps)
		ep := eye_params_make(w, &lb, la, strength)
		w.eye_params = eng.buffer_create(size_of(Eye_Params), {.STORAGE_BUFFER, .TRANSFER_DST})
		eng.buffer_upload(&w.eye_params, ([^]byte)(&ep)[:size_of(Eye_Params)])
		w.mw_map = eng.buffer_create(MW_W * MW_H * 8, {.STORAGE_BUFFER})
		milky_way(w)
		lut := agx_lut_load()
		lut4 := make([][4]f32, len(lut) / 3, context.temp_allocator) // 2026-12-19: a node a float4 (eye_apply: 4 reads a pixel, not 12)
		for &v, i in lut4 do v = {lut[3 * i], lut[3 * i + 1], lut[3 * i + 2], 0}
		w.agx_buf = eng.buffer_create(len(lut4) * 16, {.STORAGE_BUFFER, .TRANSFER_DST})
		eng.buffer_upload(&w.agx_buf, ([^]byte)(raw_data(lut4))[:len(lut4) * 16])
		w.exposure_on = eye_on(&w.s)
		w.exposure_shown = -99
		mode: f32 = 1 if eye_on(&w.s) else 0 // ZSE_WORLD_STATS=camera: 2 (below)
		comp := EXPOSURE_COMP_EV
		if v, vok := strconv.parse_f32(eng.env("ZSE_WORLD_EV_COMP")); vok do comp = v
		if comp != 0 do fmt.printfln("eye: exposure compensation %+.2f EV", comp)
		w.ev_comp = comp
		nev := night_ev(w.s.file.sun.to_sun)
		if nev != 0 do fmt.printfln("eye: night as the %g° blue hour, %+.2f EV darker (ZSE_WORLD_NIGHT_EV; ZSE_WORLD_NIGHT=off: the physical night)", NIGHT_ANCHOR, nev)
		w.eye_push = {
			{f32(ew), f32(eh), f32(lw), f32(lh)},
			{math.log10(la), lb.display.y, strength, lb.display.x},
			{math.pow(2, comp), math.pow(2, -nev), w.eye_push.eye.z, mode},
			{},
			{},
			{},
			{},
		}
		w.scene_la = math.log10(la)
	}
	w.exact = eng.env("ZSE_WORLD_RENDER") == "exact"
	w.voxel = 0.04
	if v, vok := strconv.parse_f32(eng.env("ZSE_WORLD_VOXEL")); vok && v > 0 do w.voxel = v
	w.flags = (w.flags & FOG_FLAG) | u32(0 if eng.env("ZSE_WORLD_SHADOW") == "off" else 1)
	if lb.sun_light.x + lb.sun_light.y + lb.sun_light.z <= 0 || w.s.to_key.y <= 0 {
		w.flags &~= 1 // E3d: a key light that sends no light (the blue hour's sun under the horizon, no moon) casts no shadow
	}
	w.samples = eng.env("ZSE_WORLD_EXACT_SHAPES") == "off" // the *_samples programs
	// S2b: a sun with a size casts soft shadows (scene_shadow_soft); its angular radius's tangent
	w.soft_w = math.tan(w.s.file.sun.angular_size / 2 * math.RAD_PER_DEG)
	w.soft =
		w.soft_w > 0 && w.flags & 1 != 0 && !w.samples && eng.env("ZSE_WORLD_SOFT_SHADOW") == "on"
	if !w.soft do w.soft_w = 0
	w.pad = 0.5 * w.voxel * scene.BRICK if w.soft else 0 // scene_shadow.slang's SOFT_PAD
	if w.ground_has_surface && eng.env("ZSE_WORLD_GROUND_SURFACE") != "off" && !scene.has_land(&w.s) do w.flags |= 32 // scene_shade: the ground's surface
	switch eng.env("ZSE_WORLD_STATS") { 	// per pixel: instances entered, cells visited, shapes tested (R, G, B)
	case "camera":
		w.flags |= 8; w.eye_push.eye.w = 2
	case "shadow":
		w.flags |= 16
	}

	// S2c: global illumination (gi.odin), on the default exact path when the file asks for it
	w.gi_built =
		!w.exact &&
		!w.samples &&
		w.s.file.global_illumination.enabled &&
		eng.env("ZSE_WORLD_GI") != "off" &&
		!scene.has_land(&w.s) // (a land: LARGE_TERRAIN.md, stage 5)
	w.gi_on = w.gi_built
	// E3j: no GI at night (cost follows impact): adapted under GI_NIGHT_LA, the (old grid's) probes' light
	// changed the night town's views by ~1 level in 255 for a third of the frame (2.4 of 7.3 ms) and
	// brought blotches and flicker on plain walls. The open sky's light stands in (scene_shade, the
	// user's choice 2026-12-13). ZSE_WORLD_GI=on keeps GI; ZSE_WORLD_NIGHT_AO=<metres> the sky blocked by
	// a wide occlusion instead (gi.odin's night; it blackens detailed houses: a point on one is inside
	// its own box). Decided at load: a lamp-lit interior at night would want its lamps' bounce (CONCEPT
	// E6: the rule keyed to impact, not darkness).
	if w.gi_on && eng.env("ZSE_WORLD_GI") != "on" {
		if night_la, _ := eye_adaptation(w.sky, lamps); night_la < GI_NIGHT_LA {
			if eng.env("ZSE_WORLD_NIGHT_AO") != "" do w.gi_night = true
			else {
				w.gi_on, w.gi_night_off = false, true // 2026-12-19 (the user): off at night (the old grid's GI had been buggy, of little value); made though, the user's call after the new GI: the menu's switch can bring it in
				fmt.printfln("GI: off at night (adapted to %.3g cd/m², under %g; made: the F1 menu switches it on; ZSE_WORLD_GI=on: on)", night_la, GI_NIGHT_LA)
			}
		}
	}
	w.raster = eng.env("ZSE_WORLD_PRIMARY") != "march" || scene.has_land(&w.s) // drawn outlines by default (2026-12-11)
	gs := &w.gs
	if w.exact {
		w.debug_pass = shaders.compute_create(
			"scene_debug",
			[]eng.Binding {
				frame,
				&gs.shapes,
				&gs.planes,
				&gs.instances,
				&gs.materials,
				eng.Uniform{&w.light},
				&w.sky_buf,
			},
			size_of(Push),
		)
		return
	}
	room := eng.gpu_memory_left() - CARD_LATER // for the distances: what the rest leaves; the far pictures make do with what these leave (WORLD_IN_PIECES.md 4.11)
	if w.screen.images[.Depth].image == 0 do room -= SCREEN_PIXEL * int(frame.extent.width * frame.extent.height)
	w.bricks = scene.bricks_build(
		&w.s,
		gs,
		w.voxel,
		.All if w.soft || w.samples else .Lit if w.gi_built else .None,
		w.pad,
		max(room, 16e6),
	)
	w.voxel = w.bricks.voxel
	scene.bricks_report(&w.bricks)
	bricks := &w.bricks
	w.vis = screen_buffer(
		w,
		.Vis,
		int(frame.extent.width * frame.extent.height) * 16,
		{.STORAGE_BUFFER},
	)
	if scene.has_land(&w.s) do land_open(w)
	forest_open(w)
	any_faces := false // E6: a material with a face surface, worn or not yet (a shape added while running may)
	for name in w.s.surfaces do any_faces |= scene.face_material(&w.s, name)
	w.faces = screen_buffer(
		w,
		.Faces,
		int(frame.extent.width * frame.extent.height) * 16 if any_faces || w.forest.on else 16,
		{.STORAGE_BUFFER},
	)
	w.glass_list = screen_buffer(
		w,
		.Glass_List,
		(8 + (int(frame.extent.width * frame.extent.height) if any_faces else 0)) * 4,
		{.STORAGE_BUFFER, .INDIRECT_BUFFER, .TRANSFER_DST},
	) // E6
	if any_faces {
		reads := []eng.Binding {
			&w.vis,
			&gs.materials,
			eng.Table{&bricks.top, &w.gs.instances},
			eng.Texels{&gs.shapes, .R32G32B32A32_UINT},
			&w.faces,
			eng.Texels{&gs.planes, .R32G32B32A32_SFLOAT},
			&w.glass_list,
		}
		if scene.has_basalt(&w.s) {
			size := [3]u32{5 * 376, 544, 3} if scene.has_banner(&w.s) else 1 // (1 cm)
			w.signs = eng.image_create(
				size.x,
				size.y,
				.R8G8B8A8_UNORM,
				{.STORAGE, .SAMPLED},
				size.z,
			)
			eng.image_general(&w.signs)
			if size.x > 1 {
				paint := shaders.compute_create("banner_paint", []eng.Binding{&w.signs}, 0)
				defer eng.program_destroy(&paint)
				eng.compute_once(&paint, {(size.x + 7) / 8, (size.y + 7) / 8, size.z})
			}
			w.rock_pass = shaders.compute_create(
				"scene_faces_rock",
				[]eng.Binding {
					reads[0],
					reads[1],
					reads[2],
					reads[3],
					reads[4],
					reads[5],
					eng.Sampled{&w.signs, bricks.sampler},
				},
				size_of(Push),
			)
		}
		if scene.has_fieldstone(&w.s) do w.stone_pass = shaders.compute_create("scene_faces_stone", []eng.Binding{reads[0], reads[1], reads[2], reads[3], reads[4], reads[5], &w.glass_list}, size_of(Push))
		if scene.has_house_faces(&w.s) do w.faces_pass = shaders.compute_create("scene_faces", reads, size_of(Push))
		if scene.has_looks(&w.s) { 	// (step 5 of "Merging NME": the looks compiled into its include)
			w.looks_folder = shaders.generated_folder(
				"looks.slang",
				scene.looks_source(&w.s),
				context.allocator,
			)
			w.look_pass = shaders.compute_create(
				"scene_faces_look",
				reads[:6],
				size_of(Push),
				w.looks_folder,
			)
		}
	}
	// (the fires' glow in the air reads both)
	w.lights_ubo = eng.buffer_create(size_of(Lights_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	w.light_map = eng.image_create(
		FOG_LIGHT_N,
		FOG_LIGHT_N,
		.R32_SFLOAT,
		{.STORAGE, .SAMPLED},
		MAX_LIGHTS,
	)
	eng.image_general(&w.light_map)
	upscale_notes_open(w)
	fires_open(w, {frame.extent.width, frame.extent.height}) // E4 (fire.odin)
	if w.hooks.open != nil do w.hooks.open(w)
	if w.hdr.image != 0 {
		eye := []eng.Binding {
			&w.hdr,
			frame,
			&w.eye_params,
			&w.mw_map,
			&w.agx_buf,
			eng.Sampled{&w.fires.image, bricks.sampler},
		} // (the fires' image: the glow in the air)
		w.eye_apply = shaders.compute_create("eye_apply", eye, size_of(Eye_Push))
		w.flare = shaders.raster_create(
			"flare",
			[]eng.Binding{&w.vis, eng.Sampled{&w.hdr, bricks.sampler}},
			size_of(Flare_Push),
			.R8G8B8A8_UNORM,
			.UNDEFINED,
			.Added,
		)
		if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_FLARE")); ok do LENS_FLARE = v
		w.low = screen_image(
			w,
			.Low,
			frame.extent.width,
			frame.extent.height,
			.R8G8B8A8_UNORM,
			{.STORAGE, .SAMPLED},
		)
		eye[1] = &w.low
		w.eye_low = shaders.compute_create("eye_apply", eye, size_of(Eye_Push))
		w.stretch = shaders.compute_create(
			"upscale_stretch",
			[]eng.Binding{frame, eng.Sampled{&w.low, bricks.sampler}},
			16,
		)
		w.scale = 0.667
		if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_SCALE")); ok do w.scale = clamp(v, 0.25, 1)
	}
	field := eng.Sampled{&bricks.atlas, bricks.sampler}
	tiles_x, tiles_y := (frame.extent.width + 7) / 8, (frame.extent.height + 7) / 8
	w.tile_lists = screen_buffer(
		w,
		.Tile_Lists,
		int(tiles_x * tiles_y) * 32 * 4,
		{.STORAGE_BUFFER},
	)
	w.tiles_pass = shaders.compute_create(
		"instance_tiles",
		[]eng.Binding{eng.Table{&bricks.top, &w.gs.instances}, &w.tile_lists},
		size_of(Push),
	)
	w.clk = eng.buffer_create(32, {.STORAGE_BUFFER}, host = true) // binding 6 of both, read only by scene_march_clock
	for i in 0 ..< 8 do ([^]u32)(w.clk.mapped)[i] = 0
	cells := eng.Texels{&bricks.cells, .R32G32_UINT}
	list := eng.Texels{&gs.shapes, .R32G32B32A32_UINT}
	planes := eng.Texels{&gs.planes, .R32G32B32A32_SFLOAT}
	march :=
		"scene_march_clock" if shader_clock() else "scene_march_samples" if w.samples else "scene_march"
	w.march_pass = shaders.compute_create(
		march,
		[]eng.Binding {
			&w.vis,
			eng.Table{&bricks.top, &w.gs.instances},
			cells,
			field,
			list,
			planes,
			&w.clk,
			&w.tile_lists,
		},
		size_of(Push),
	)
	if w.raster {
		n_all := 0
		for inst in w.s.instances do n_all += inst.count
		w.ids = screen_image(
			w,
			.Ids,
			frame.extent.width,
			frame.extent.height,
			.R32G32_UINT,
			{.COLOR_ATTACHMENT, .STORAGE},
		)
		w.depth = screen_image(
			w,
			.Depth,
			frame.extent.width,
			frame.extent.height,
			.D32_SFLOAT,
			{.DEPTH_STENCIL_ATTACHMENT, .SAMPLED},
			false,
		)
		shapes := eng.Texels{&gs.shapes, .R32G32B32A32_UINT}
		placed_open(w, 64) // (its real room with the first viewer: placed_fit)
		{
			own := figure_pairs(w)
			w.n_figures = u32(len(own))
			w.figures = eng.buffer_create(
				max(len(own), 1) * 8,
				{.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
			)
			if len(own) > 0 {
				eng.buffer_upload(&w.figures, slice.to_bytes(own))
				w.figure_pass = shaders.raster_create(
					"figure",
					[]eng.Binding {
						eng.Table{&bricks.top, &w.gs.instances},
						shapes,
						planes,
						eng.Texels{&w.figures, .R32G32_UINT},
					},
					size_of(Push),
					.R32G32_UINT,
					.D32_SFLOAT,
				)
			}
		}
		w.shape_map = scene.shape_map_build(
			&w.s,
			w.s.to_key,
			map_from(w),
			w.flags & 1 != 0 && !w.soft && !w.samples && eng.env("ZSE_WORLD_SHAPE_MAP") != "off",
		)
		m := &w.shape_map
		lamps := lamps_in(w) if !w.samples && eng.env("ZSE_WORLD_SHAPE_MAP") != "off" else nil
		w.lamp_maps = scene.lamp_maps_build(&w.s, lamps)
		n := &w.lamp_maps
		w.light_mask = screen_buffer(
			w,
			.Light_Mask,
			int(frame.extent.width * frame.extent.height) * 4,
			{.STORAGE_BUFFER},
		)
		resolve_make(w)
		fmt.printfln("raster: %d shapes placed", n_all)
	}
	w.sun_lists = scene.sun_lists_build(&w.s, w.s.to_key, w.pad * math.SQRT_THREE)
	fmt.printfln(
		"sun lists: %dx%d cells of %.2f m, %d entries (%.1f per instance)",
		w.sun_lists.dims.x,
		w.sun_lists.dims.y,
		w.sun_lists.cell,
		w.sun_lists.n_ids,
		f32(w.sun_lists.n_ids) / f32(max(len(w.s.instances), 1)),
	)
	shadow_binds := make([dynamic]eng.Binding, context.temp_allocator)
	append(
		&shadow_binds,
		frame,
		&w.vis,
		eng.Table{&bricks.top, &w.gs.instances},
		cells,
		field,
		list,
		planes,
		eng.Uniform{&w.sun_lists.grid},
		eng.Texels{&w.sun_lists.cells, .R32G32_UINT},
		eng.Texels{&w.sun_lists.ids, .R32_UINT},
	)
	if w.soft {
		// the penumbra's pixels (scene_shadow.slang's edge_list): the disc pass's groups, a count, the pixels
		w.edges = screen_buffer(
			w,
			.Edges,
			(4 + int(frame.extent.width * frame.extent.height)) * 4,
			{.STORAGE_BUFFER, .INDIRECT_BUFFER, .TRANSFER_DST},
		)
		append(&shadow_binds, &w.edges)
		w.disc_pass = shaders.compute_create("scene_shadow_disc", shadow_binds[:], size_of(Push))
	} else {
		append(&shadow_binds, eng.Uniform{&w.lights_ubo})
	}
	w.shadow_pass = shaders.compute_create(
		"scene_shadow_samples" if w.samples else "scene_shadow_soft" if w.soft else "scene_shadow",
		shadow_binds[:],
		size_of(Push),
	)
	// E3: the lights' block, the pixels' lit bits and the pass that traces them
	if w.light_mask.buffer == 0 do w.light_mask = screen_buffer(w, .Light_Mask, int(frame.extent.width * frame.extent.height) * 4, {.STORAGE_BUFFER})
	w.lights_half = screen_buffer(
		w,
		.Lights_Half,
		int(((frame.extent.width + 1) / 2) * ((frame.extent.height + 1) / 2)) * 8,
		{.STORAGE_BUFFER},
	)
	w.lights_half_pass = shaders.compute_create(
		"scene_lights_half",
		[]eng.Binding {
			&w.vis,
			eng.Table{&bricks.top, &w.gs.instances},
			cells,
			field,
			list,
			planes,
			eng.Uniform{&w.lights_ubo},
			&w.lights_half,
		},
		size_of(Push),
	)
	w.light_edges = screen_buffer(
		w,
		.Light_Edges,
		(4 + 2 * int(frame.extent.width * frame.extent.height)) * 4,
		{.STORAGE_BUFFER, .INDIRECT_BUFFER, .TRANSFER_DST},
	)
	w.lights_pass = shaders.compute_create(
		"scene_lights",
		[]eng.Binding {
			&w.vis,
			eng.Table{&bricks.top, &w.gs.instances},
			cells,
			field,
			list,
			planes,
			eng.Uniform{&w.lights_ubo},
			&w.light_mask,
			&w.lights_half,
			&w.light_edges,
		},
		size_of(Push),
	)
	if w.faces_pass.pipeline != 0 do w.glass_pass = shaders.compute_create("scene_glass", []eng.Binding{&w.vis, eng.Table{&bricks.top, &w.gs.instances}, cells, field, list, planes, &gs.materials, eng.Uniform{&w.light}, &w.sky_buf, &w.faces, &w.glass_list, eng.Texels{&gs.shapes, .R32G32B32A32_UINT}, eng.Uniform{&w.lights_ubo}}, size_of(Push))
	w.lights_edges_pass = shaders.compute_create(
		"scene_lights_edges",
		[]eng.Binding {
			&w.vis,
			eng.Table{&bricks.top, &w.gs.instances},
			cells,
			field,
			list,
			planes,
			eng.Uniform{&w.lights_ubo},
			&w.light_mask,
			&w.light_edges,
		},
		size_of(Push),
	)
	{ 	// 2026-12-22: the air near the eye (a cell each with the grid off)
		on := eng.env("ZSE_WORLD_FOG_GRID") != "off"
		n: [3]u32 = {FOG_NX, FOG_NY, FOG_NZ + 1} if on else {1, 1, 1}
		for img in ([]^eng.Image{&w.fog_volume, &w.fog_even}) {
			img^ = eng.image_create(n.x, n.y, .R16G16B16A16_SFLOAT, {.STORAGE, .SAMPLED}, n.z)
			eng.image_general(img)
		}
		if w.raster do w.fog_lights_near = shaders.compute_create("fog_lights_near", []eng.Binding{eng.Uniform{&w.lights_ubo}, eng.Texels{&w.lamp_maps.texels, .R32G32_UINT}, eng.Texels{&w.lamp_maps.ids, .R32G32_UINT}, eng.Texels{&w.lamp_maps.planes, .R32G32B32A32_SFLOAT}, &w.light_map}, size_of(Push))
		w.fog_lights = shaders.compute_create(
			"fog_lights",
			[]eng.Binding {
				&w.vis,
				eng.Table{&bricks.top, &w.gs.instances},
				cells,
				field,
				list,
				planes,
				eng.Uniform{&w.lights_ubo},
				&w.light_map,
			},
			size_of(Push),
		)
		if on {
			w.fog_grid = shaders.compute_create(
				"fog_grid",
				[]eng.Binding {
					&w.fog_volume,
					eng.Table{&bricks.top, &w.gs.instances},
					cells,
					field,
					list,
					planes,
					eng.Uniform{&w.sun_lists.grid},
					eng.Texels{&w.sun_lists.cells, .R32G32_UINT},
					eng.Texels{&w.sun_lists.ids, .R32_UINT},
					eng.Uniform{&w.lights_ubo},
					eng.Uniform{&w.light},
					&w.sky_buf,
					&gs.materials,
					eng.Uniform{&w.fog},
					&w.vis,
				},
				size_of(Push),
			)
			w.fog_smooth = shaders.compute_create(
				"fog_smooth",
				[]eng.Binding{&w.fog_even, eng.Sampled{&w.fog_volume, bricks.sampler}},
				size_of(Push),
			)
			lb = light_block(&w.s, w.sky, lamps)
			fog_update(w, &lb)
		}
	}
	if w.gi_built {
		bounce: f32 = GI_BOUNCE
		if b, bok := strconv.parse_f32(eng.env("ZSE_WORLD_GI_BOUNCE")); bok do bounce = b
		sky: f32 = 0 if eng.env("ZSE_WORLD_SKY") == "off" else 1
		// S2d's darkening (2026-12-19: back as option 5, for detail finer than the surface cells), off by
		// default: against the 256-ray check it made the picture worse at every radius (sun 6: none 4.6,
		// 0.25 m 5.0, 0.5 m 5.7, 1 m 7.1; it darkens what the cells' rays already found hidden).
		// ZSE_WORLD_AO=<metres> brings it in
		ao: f32 = 0
		if r, rok := strconv.parse_f32(eng.env("ZSE_WORLD_AO")); rok do ao = r
		gi_create(
			&w.gi,
			{frame.extent.width, frame.extent.height},
			bounce,
			sky * w.fog_sky,
			ao,
			&w.lamp_maps,
			[]eng.Binding {
				eng.Table{&bricks.top, &w.gs.instances},
				cells,
				field,
				list,
				planes,
				&gs.materials,
				eng.Uniform{&w.light},
				&w.vis,
			},
			eng.Uniform{&w.lights_ubo},
			[]eng.Binding {
				eng.Uniform{&w.sun_lists.grid},
				eng.Texels{&w.sun_lists.cells, .R32G32_UINT},
				eng.Texels{&w.sun_lists.ids, .R32_UINT},
				&w.sky_buf,
			},
		)
		for inst in w.s.instances do append(&w.gi.was, [2][3]f32{inst.lo, inst.hi})
		w.shade_gi_pass = shaders.compute_create(
			"scene_shade_gi",
			[]eng.Binding {
				&w.hdr,
				&w.vis,
				&gs.materials,
				eng.Uniform{&w.light},
				eng.Texels{&w.gi.gather, .R32G32B32A32_UINT},
				&gs.planes,
				eng.Uniform{&w.ground_surface},
				eng.Uniform{&w.lights_ubo},
				&w.light_mask,
				&w.sky_buf,
				&w.eye_tmp,
				&w.fires.image,
				&w.faces,
				eng.Uniform{&w.fog},
				eng.Sampled{&w.fog_even, bricks.sampler},
				eng.Sampled{&w.light_map, bricks.sampler},
				&w.up.notes[0],
				&w.up.notes[1],
			},
			size_of(Push),
		)
		if w.gi_night {
			r: f32 = NIGHT_AO_RADIUS
			if v, vok := strconv.parse_f32(eng.env("ZSE_WORLD_NIGHT_AO")); vok do r = v
			w.gi.night = true
			w.gi.block.ao = {r, 1, 0, 1}
			fmt.printfln(
				"GI: night: no rays, the sky's light blocked by occlusion out to %g m (ZSE_WORLD_GI=on: GI)",
				r,
			)
		}
	}
	{
		shade_binds := land_binds(
			w,
			[]eng.Binding {
				&w.hdr,
				&w.vis,
				&gs.materials,
				eng.Uniform{&w.light},
				&gs.planes,
				&gs.planes,
				eng.Uniform{&w.ground_surface},
				eng.Uniform{&w.lights_ubo},
				&w.light_mask,
				&w.sky_buf,
				&w.eye_tmp,
				&w.fires.image,
				&w.faces,
				eng.Uniform{&w.fog},
				eng.Sampled{&w.fog_even, bricks.sampler},
				eng.Sampled{&w.light_map, bricks.sampler},
				&w.up.notes[0],
				&w.up.notes[1],
			},
			false,
		)
		if w.forest.on do shade_binds = append_to(shade_binds, []eng.Binding{eng.Uniform{&w.forest.block}, &w.forest.meadow.means})
		w.shade_pass = shaders.compute_create(
			"scene_shade_forest" if w.forest.on else "scene_shade_land" if w.land.on else "scene_shade",
			shade_binds,
			size_of(Push),
		)
	}
	if w.eye_apply.pipeline != 0 do upscale_open(w)
	if eng.env("ZSE_WORLD_PICTURES") != "off" do pictures_set(w, true)
	w.up.light = eng.env("ZSE_WORLD_UPSCALE_LIGHT") != "off"
	w.gi_at_open = w.gi_on
	if left := eng.gpu_memory_left(); left < 0 do fmt.printfln("card: %.0f MB more is taken than is free: frames may be slow; a smaller window needs less", f64(-left) / 1e6)
}

// 2026-12-18 (the town menu): GI on or off live; false when the scene has none. Switched on, the
// surface probes and the world cache start again from black (gi_frame's first frame)
gi_set :: proc(w: ^World, on: bool) -> bool {
	if !w.gi_built do return false
	if on && !w.gi_on do w.gi.frame = 0
	w.gi_on = on
	return true
}

close :: proc(w: ^World) {
	if w.exact {
		eng.program_destroy(&w.debug_pass)
	} else {
		eng.program_destroy(&w.tiles_pass)
		eng.program_destroy(&w.march_pass)
		eng.program_destroy(&w.shadow_pass)
		if w.disc_pass.pipeline != 0 do eng.program_destroy(&w.disc_pass)
		scene.sun_lists_destroy(&w.sun_lists)
		eng.program_destroy(&w.shade_pass)
		if w.gi_built {
			gi_destroy(&w.gi)
			eng.program_destroy(&w.shade_gi_pass)
		}
		if w.raster {
			placed_close(w)
			pictures_close(w)
			if w.n_figures > 0 do eng.program_destroy(&w.figure_pass)
			eng.buffer_destroy(&w.figures)
			eng.program_destroy(&w.resolve_pass)
			scene.shape_map_destroy(&w.shape_map)
			scene.lamp_maps_destroy(&w.lamp_maps)
		}
		if w.glass_pass.pipeline != 0 do eng.program_destroy(&w.glass_pass)
		if w.faces_pass.pipeline != 0 do eng.program_destroy(&w.faces_pass)
		if w.look_pass.pipeline != 0 {
			eng.program_destroy(&w.look_pass)
			delete(w.looks_folder)
			w.looks_folder = ""
		}
		if w.rock_pass.pipeline != 0 do eng.program_destroy(&w.rock_pass)
		if w.stone_pass.pipeline != 0 do eng.program_destroy(&w.stone_pass)
		if w.signs.image != 0 do eng.image_destroy(&w.signs)
		eng.buffer_destroy(&w.clk)
		eng.program_destroy(&w.lights_pass)
		eng.program_destroy(&w.lights_half_pass)
		eng.program_destroy(&w.lights_edges_pass)
		eng.buffer_destroy(&w.lights_ubo)
		fires_close(w)
		if w.hooks.close != nil do w.hooks.close(w)
		forest_close(w)
		land_close(w)
		scene.bricks_destroy(&w.bricks)
	}
	if w.hdr.image != 0 {
		upscale_close(w)
		if w.eye_apply.pipeline != 0 {
			for c in ([]^eng.GpuProgram{&w.eye_apply, &w.eye_low, &w.stretch, &w.flare}) do eng.program_destroy(c)
		}
		if w.distance_pass.pipeline != 0 do eng.program_destroy(&w.distance_pass)
		eng.buffer_destroy(&w.eye_params)
		eng.buffer_destroy(&w.mw_map)
		eng.buffer_destroy(&w.agx_buf)
	}
	screen_close(w)
	eng.buffer_destroy(&w.light)
	eng.buffer_destroy(&w.sky_buf)
	eng.buffer_destroy(&w.fog)
	if w.fog_grid.pipeline != 0 {
		eng.program_destroy(&w.fog_grid)
		eng.program_destroy(&w.fog_smooth)
	}
	eng.program_destroy(&w.fog_lights)
	eng.program_destroy(&w.fog_lights_near)
	eng.image_destroy(&w.light_map)
	eng.image_destroy(&w.fog_volume)
	eng.image_destroy(&w.fog_even)
	free(w.sky)
	eng.buffer_destroy(&w.ground_surface)
	scene.destroy(&w.gs)
	debris_clear(w) // (it takes its objects away: before their lists go)
	delete(w.debris.pieces)
	breakables_destroy(w)
	delete(w.slots)
	delete(w.sways)
	delete(w.changed)
	delete(w.unseen.slots)
	delete(w.owners)
	delete(w.free_shapes)
	delete(w.new_shapes)
	delete(w.slot_planes)
	delete(w.unsolid)
	query_destroy(&w.query)
	delete(w.lights)
	if w.shapes_folder != "" {
		shaders.set_shapes_folder("")
		delete(w.shapes_folder)
		w.shapes_folder = ""
	}
}

// ---------------------------------------------------------------- objects

// The object made from the scene file's box or prop of that name (NO_ID if none).
find :: proc(w: ^World, name: string) -> Id {
	k := -1
	for b, i in w.s.file.boxes do if b.name == name do k = i
	if k < 0 do for p, i in w.s.file.props do if p.name == name do k = len(w.s.file.boxes) + i
	if k < 0 || !w.s.protos[0].exact do return NO_ID
	k = w.s.placed_as[k]
	if k < 0 do return NO_ID
	// the exact world's objects were made in the file's order (an instance's number its Id); once removed (a breakable wall
	// broken), its shape slot may hold another object's
	return Id(k) if index(w, Id(k)) >= 0 else NO_ID
}

// A new box of the given whole size, its middle at center, turned yaw degrees about the vertical,
// in a material of the scene file's (by name; one the file lacks is drawn magenta).
box :: proc(w: ^World, center, size: [3]f32, material: string, yaw: f32 = 0) -> Id {
	world := &w.s.protos[0]
	if !world.exact || w.exact {
		fmt.eprintln(
			"world.box: needs the exact world (not ZSE_WORLD_OBJECTS=bricks, not ZSE_WORLD_RENDER=exact)",
		)
		return NO_ID
	}
	if _, known := w.s.file.materials[material]; !known do fmt.eprintfln("world.box: no material %q in the scene file", material)
	return add_shape(
		w,
		sh.Shape{kind = .Box, size = size / 2, material = scene.material(&w.s, material)},
		center,
		scene.yaw_turn(yaw),
	)
}

// E2: a new convex object: planes (at most scene.WORLD_PLANES; inside where dot(xyz, q) <= w) about
// `at` in its own axes, turned by turn (world from its own, columns), its corners within lo..hi
// (its own axes, about `at`); the first `outer` planes are its own faces (material), the rest inner
// ones (core: a breakable wall's broken faces; outer 0: all are its own). Materials are scene
// numbers (scene.material). It moves (move_turned) about `at`.
convex :: proc(
	w: ^World,
	at: [3]f32,
	turn: matrix[3, 3]f32,
	planes: [][4]f32,
	outer: int,
	lo, hi: [3]f32,
	material, core: int,
) -> Id {
	if len(planes) > scene.WORLD_PLANES {
		fmt.eprintfln("world.convex: %d planes, room for %d", len(planes), scene.WORLD_PLANES)
		return NO_ID
	}
	// the shape about its box's middle (the shaders' frame for its planes)
	mid := (lo + hi) / 2
	shifted := make([][4]f32, len(planes), context.temp_allocator)
	for pl, i in planes do shifted[i] = {pl.x, pl.y, pl.z, pl.w - linalg.dot(pl.xyz, mid)}
	shape := sh.Shape {
		kind     = .Convex,
		center   = mid,
		size     = (hi - lo) / 2 + 1e-3,
		material = material,
		core     = core,
		round    = f32(outer),
	}
	return add_shape(w, shape, at, turn, shifted)
}

@(private)
add_shape :: proc(
	w: ^World,
	shape: sh.Shape,
	at: [3]f32,
	turn: matrix[3, 3]f32,
	planes: [][4]f32 = nil,
) -> Id {
	world := &w.s.protos[0]
	if !world.exact || w.exact {
		fmt.eprintln(
			"world: adding objects needs the exact world (not ZSE_WORLD_OBJECTS=bricks, not ZSE_WORLD_RENDER=exact)",
		)
		return NO_ID
	}
	if len(w.s.instances) >= scene.MAX_INSTANCES do return NO_ID
	slot := -1
	if n := len(w.free_shapes); n > 0 {
		slot = w.free_shapes[n - 1]
		pop(&w.free_shapes)
	} else if len(world.shapes) < scene.WORLD_ROOM {
		slot = len(world.shapes)
		append(&world.shapes, sh.Shape{})
	} else {
		return NO_ID
	}
	shape := shape
	if planes != nil {
		copy(w.slot_planes[slot][:], planes)
		shape.planes = w.slot_planes[slot][:len(planes)]
	}
	world.shapes[slot] = shape
	world.traced, world.lit = len(world.shapes), len(world.shapes)
	append(&w.new_shapes, slot)
	return add(w, scene.instance_make(&w.s, 0, at, turn, slot, 1))
}

// Another placement of one of the scene's objects (a prototype by name: "house2#0" is the first
// house file's), at `at`, turned yaw degrees.
place :: proc(w: ^World, object: string, at: [3]f32, yaw: f32 = 0) -> Id {
	for p, i in w.s.protos {
		if p.name != object || p.exact do continue
		if len(w.s.instances) >= scene.MAX_INSTANCES do return NO_ID
		return add(w, scene.instance_make(&w.s, i, at, scene.yaw_turn(yaw)))
	}
	fmt.eprintfln("world.place: no object %q", object)
	return NO_ID
}

// Puts an object at `at` (its middle for boxes and the file's boxes and props, its own origin for
// placed objects), turned yaw degrees.
move :: proc(w: ^World, id: Id, at: [3]f32, yaw: f32 = 0) {
	i := index(w, id)
	if i < 0 do return
	inst := &w.s.instances[i]
	inst^ = scene.instance_make(&w.s, inst.proto, at, scene.yaw_turn(yaw), inst.first, inst.count)
	w.moved = true
	append(&w.changed, id)
	query_moved(w, id)
}

// As move, turned by turn (world from the object's own axes, columns).
move_turned :: proc(w: ^World, id: Id, at: [3]f32, turn: matrix[3, 3]f32) {
	i := index(w, id)
	if i < 0 do return
	inst := &w.s.instances[i]
	inst^ = scene.instance_make(&w.s, inst.proto, at, turn, inst.first, inst.count)
	w.moved = true
	append(&w.changed, id)
	query_moved(w, id)
}

// E2: whether an object counts in the CPU's queries (query.odin; all do at first). Debris in flight
// doesn't: it would meet itself.
solid :: proc(w: ^World, id: Id, on: bool) {
	if index(w, id) < 0 || w.unsolid[id] == !on do return
	w.unsolid[id] = !on
	query_gone(w, id)
}

// Where an object is (as move takes it).
position :: proc(w: ^World, id: Id) -> [3]f32 {
	i := index(w, id)
	return w.s.instances[i].at if i >= 0 else {}
}

remove :: proc(w: ^World, id: Id) {
	i := index(w, id)
	if i < 0 do return
	inst := w.s.instances[i]
	if inst.proto == 0 && w.s.protos[0].exact do append(&w.free_shapes, inst.first)
	last := len(w.s.instances) - 1
	w.s.instances[i] = w.s.instances[last]
	w.owners[i] = w.owners[last]
	w.slots[w.owners[i]] = i
	pop(&w.s.instances)
	pop(&w.owners)
	w.slots[id] = -1
	w.regrouped = true
	query_gone(w, id)
}

count :: proc(w: ^World) -> int {return len(w.s.instances)}

@(private)
add :: proc(w: ^World, inst: scene.Instance) -> Id {
	append(&w.s.instances, inst)
	id := Id(len(w.slots))
	append(&w.slots, len(w.s.instances) - 1)
	append(&w.owners, id)
	append(&w.unsolid, false)
	w.regrouped = true
	w.query.dirty = true
	return id
}

// The instance an object is now (-1: removed)
index :: proc(w: ^World, id: Id) -> int {
	if int(id) >= len(w.slots) do return -1
	return w.slots[id]
}

@(private)
placed_pairs :: proc(w: ^World) -> [][2]u32 {
	pairs := make([dynamic][2]u32, context.temp_allocator)
	for inst, i in w.s.instances do if !pictured(w, i) do for k in 0 ..< inst.count do if !body(w, inst, k) do append(&pairs, [2]u32{u32(i), u32(k)})
	return pairs[:]
}

@(private)
body :: proc(w: ^World, inst: scene.Instance, k: int) -> bool {return(
		inst.limb &&
		len(w.s.protos[inst.proto].shapes[inst.first + k].bones) > 0 \
	)}

@(private)
figure_pairs :: proc(w: ^World) -> [][2]u32 {
	pairs := make([dynamic][2]u32, context.temp_allocator)
	for inst, i in w.s.instances do for k in 0 ..< inst.count do if body(w, inst, k) do append(&pairs, [2]u32{u32(i), u32(k)})
	return pairs[:]
}

// The placed shapes drawn nearest first (2026-12-24: the hidden ones then fail the depth test before
// their rays run): put in order, by metres to their boxes, each time the eye has moved PLACED_STEP.
PLACED_STEP :: 2 // m
@(private)
placed_sort :: proc(w: ^World, eye: [3]f32) {
	if linalg.length(eye - w.placed_eye) < PLACED_STEP do return
	w.placed_eye = eye
	NEAR_FIRST :: 128
	counts: [NEAR_FIRST + 1]int
	pairs := placed_pairs(w)
	bins := make([]u8, len(pairs), context.temp_allocator)
	at := 0
	for inst, i in w.s.instances {
		if pictured(w, i) do continue
		p := &w.s.protos[inst.proto]
		local := linalg.transpose(inst.turn) * (eye - inst.at)
		for k in 0 ..< inst.count {
			if body(w, inst, k) do continue
			s := &p.shapes[inst.first + k]
			d := local - s.center
			if s.kind == .Box || s.kind == .Convex {
				if s.turn != {} do d = linalg.transpose(s.turn) * d
				d = linalg.max(linalg.abs(d) - s.size, [3]f32{})
			}
			b := min(int(linalg.length(d)), NEAR_FIRST - 1)
			bins[at] = u8(b)
			counts[b + 1] += 1
			at += 1
		}
	}
	for b in 0 ..< NEAR_FIRST do counts[b + 1] += counts[b]
	out := make([][2]u32, len(pairs), context.temp_allocator)
	for q, i in pairs {
		out[counts[bins[i]]] = q
		counts[bins[i]] += 1
	}
	w.placed_want = len(out)
	out = out[:min(len(out), w.placed_room)] // (no room for all: the nearest, and more room the next frame)
	w.n_placed = u32(len(out))
	eng.writes_begin()
	eng.buffer_write(&w.placed_list, 0, slice.to_bytes(out))
	pictures_fading(w)
	unseen_bases(w)
	eng.writes_end()
}

// ---------------------------------------------------------------- frame

// Writes what the program changed since the last draw (inside the frame, before its passes).
@(private)
flush :: proc(w: ^World) {
	w.flush_ms = 0
	if !w.moved && !w.regrouped && len(w.new_shapes) == 0 && w.n_materials == len(w.s.material_names) do return
	start := time.tick_now()
	defer w.flush_ms = time.duration_milliseconds(time.tick_since(start))
	eng.writes_begin()
	for slot in w.new_shapes {
		shape := &w.s.protos[0].shapes[slot]
		plane_first := w.gs.world_planes + slot * scene.WORLD_PLANES
		own := shape.look_slots if shape.look > 0 else shape.planes // (a look's slots: its room as a convex shape's planes)
		assert(len(own) <= scene.WORLD_PLANES)
		if len(own) > 0 do eng.buffer_write(&w.gs.planes, plane_first * 16, slice.to_bytes(own))
		if shape.look > 0 do shape.look_first = u32(plane_first)
		gshape := scene.shape_pack(shape^, u32(plane_first), u32(slot))
		bytes := ([^]byte)(&gshape)[:size_of(scene.Gpu_Shape)]
		eng.buffer_write(&w.gs.shapes, slot * size_of(scene.Gpu_Shape), bytes)
	}
	clear(&w.new_shapes)
	if w.n_materials != len(w.s.material_names) {
		materials := scene.materials_pack(&w.s)
		assert(
			len(materials) <= w.gs.material_blocks,
			"more materials named while running than MATERIAL_ROOM",
		)
		eng.buffer_write(&w.gs.materials, 0, slice.to_bytes(materials))
		w.n_materials = len(w.s.material_names)
	}
	if w.moved || w.regrouped {
		if w.regrouped { 	// their numbers may be others now: all of them
			insts := scene.instances_pack(&w.s, w.gs.first)
			eng.buffer_write(&w.gs.instances, 0, slice.to_bytes(insts))
			eng.buffer_write(
				&w.bricks.top,
				0,
				slice.to_bytes(insts[:min(len(insts), scene.TOP_INSTANCES)]),
			) // Top_Block starts with them
			scene.object_tree_build(&w.gs.tree, &w.s)
			tree_write(w)
		} else { 	// those that moved, and the boxes over them
			which := make([dynamic]int, context.temp_allocator)
			for id in w.changed do if i := index(w, id); i >= 0 do append(&which, i)
			slice.sort(which[:])
			records_write(w, which[:])
			if nodes, all := scene.object_tree_moved(&w.gs.tree, &w.s, which[:]); all do tree_write(w)
			else do runs_write(&w.gs.instances, scene.NODES_AT, w.gs.tree.nodes[:], nodes)
		}
		if w.regrouped && w.raster {
			w.placed_eye = 1e9 // (the shapes' list again, below)
			clear(&w.unseen.slots)
			if w.n_figures > 0 { 	// (their instances' numbers may be others now)
				own := figure_pairs(w)
				w.n_figures = u32(len(own))
				eng.buffer_write(&w.figures, 0, slice.to_bytes(own))
			}
		}
		w.sun_stale = true
		scene.shape_map_moves(&w.shape_map, &w.s)
		scene.lamp_maps_moves(&w.lamp_maps, &w.s)
		for &m in w.glow_maps do m.stale = true
		if w.gi_built do gi_wake_objects(w)
	}
	w.moved, w.regrouped = false, false
	clear(&w.changed)
	eng.writes_end()
}

// The tree's nodes, all, and how many (inside writes_begin and _end)
@(private)
tree_write :: proc(w: ^World) {
	eng.buffer_write(&w.gs.instances, scene.NODES_AT, slice.to_bytes(w.gs.tree.nodes[:]))
	counts := [4]u32{u32(len(w.gs.tree.nodes)), 0, 0, 0}
	eng.buffer_write(
		&w.bricks.top,
		int(offset_of(scene.Top_Block, counts)),
		slice.to_bytes(counts[:]),
	)
}

// These instances' records (in order), to both their places
@(private)
records_write :: proc(w: ^World, which: []int) {
	if len(which) == 0 do return
	records := make([]scene.Gpu_Instance, which[len(which) - 1] + 1, context.temp_allocator)
	last := -RUN_GAP
	for i in which { 	// (and what lies between two near one another: written with them)
		for k in (last + 1 if i - last < RUN_GAP else i) ..= i do records[k] = scene.instance_pack(&w.s, w.gs.first, w.s.instances[k])
		last = i
	}
	runs_write(&w.gs.instances, 0, records, which)
	first := which
	for len(first) > 0 && first[len(first) - 1] >= scene.TOP_INSTANCES do first = first[:len(first) - 1]
	runs_write(&w.bricks.top, 0, records, first)
}

// Of what is at `base` in a buffer the entries `which` (in order): near ones in one piece
RUN_GAP :: 8
@(private)
runs_write :: proc(b: ^eng.Buffer, base: int, all: []$T, which: []int) {
	for k := 0; k < len(which); {
		from, to := which[k], which[k]
		for k < len(which) && which[k] - to < RUN_GAP {
			to = which[k]
			k += 1
		}
		eng.buffer_write(b, base + from * size_of(T), slice.to_bytes(all[from:to + 1]))
	}
}

// Draws the frame seen from eye along forward (t: the clock, seconds). Between frame_begin
// and frame_end with w.frame.
draw :: proc(w: ^World, eye, forward: [3]f32, t: f32) {
	view := view_size(w) // E5: the scene drawn at this size, the frame's or smaller
	temporal := w.up.mode == .Temporal && !w.exact && w.flags & (8 | 16) == 0 && w.hdr.image != 0
	low := temporal || view != {w.frame.extent.width, w.frame.extent.height}
	if !w.exact {
		if w.raster {
			map_follow(w, eye)
			placed_fit(
				w,
				camera_push(&w.s, eye, forward, over = w.over).forward.w * f32(view.y) / 2,
			)
		}
		sway(w, eye, forward, t)
		w.shades, w.shaded = w.shaded, false // (once more when the last has gone)
		if w.hooks.move != nil do w.hooks.move(w, eye, forward, t)
		if temporal do upscale_motions(w)
		else do w.up.frame = 0
		flush(w)
	}
	if w.exposure_on do exposure_apply(w, eye)
	fires_update(w, t)
	if !w.exact do sway_write(w)
	push := camera_push(&w.s, eye, forward, {view.x, view.y}, t, w.over)
	set_looks_camera(eye, push.forward.xyz, push.right.xyz, push.up.xyz, push.forward.w) // (for the engine's looks over it, unjittered)
	if temporal do upscale_begin(w, &push, view)
	push.counts = {
		u32(len(w.s.instances)),
		u32(w.s.ground_material),
		w.flags | (64 if w.fires.n > 0 else 0) | (256 << u32(w.up.frame & 1) if temporal else 0),
		u32(w.bricks.layers),
	}
	push.ground = {
		w.s.file.ground.size.x / 2,
		w.s.file.ground.size.y / 2,
		w.voxel,
		w.soft_w if w.soft else w.glass_lum,
	} // (scene_shadow's: the soft sun's size, or a pane's share)
	room := !w.gi_on && w.gi_built && !w.gi_night && room_near(w, eye, forward) // E6 step 4: at night the bounce light in the room with an open door alone
	if room do push.counts.z |= ROOM_FLAG
	mapped := w.shape_map.on && w.flags & 1 != 0 && w.flags & 16 == 0 // the sun's shadow in scene_resolve, no rays
	if mapped do push.counts.z |= MAPPED_FLAG
	if w.sun_stale &&
	   !w.exact &&
	   (!mapped && w.flags & (1 | 16) != 0 || w.flags & FOG_FLAG != 0 || w.gi_on || room) { 	// (only where a pass will read them)
		eng.writes_begin()
		scene.sun_lists_update(&w.sun_lists, &w.s, w.s.to_key, w.pad * math.SQRT_THREE)
		eng.writes_end()
		w.sun_stale = false
	}
	if w.land.on do push.counts.z |= LAND_FLAG
	if w.exact {
		eng.compute_run(&w.debug_pass, view.x, view.y, &push)
		return
	}
	lb := lights_pack(w, t, eye, forward, f32(view.x) / f32(view.y)) // E3
	if temporal do upscale_fires(w, &lb)
	if room do room_fires(w, &lb, eye)
	if w.gi_built do gi_wake_lights(w)
	if w.fires.n > 0 do lb.flames = fires_seen(w, push)
	glows_near, glows_far := glow_maps(w, &lb)
	eng.buffer_update(&w.lights_ubo, ([^]byte)(&lb)[:size_of(Lights_Block)])
	lamps := w.raster && lb.count.x > 0 // every light in reach has its shape map: its shadows in scene_resolve too
	for m in lb.maps[:lb.count.x] do if m.x == 0 && m.z == 0 do lamps = false
	if lamps do push.counts.z |= LAMPS_FLAG
	if w.raster {
		pictures_update(w, &push)
		placed_sort(w, eye)
		if w.land.on do land_frame(w, eye, forward, &push, t)
		forest_frame(w, &push)
		shapes_draw(w, &push, view)
		forest_draw(w, &push, view)
		own := push
		own.right.w, own.up.w = 0, 0 // (scene_resolve: the whole picture)
		if unseen_runs(w) do own.counts.z, own.counts.w = own.counts.z | SEEN_FLAG, w.unseen.frame
		if w.pictures.n > 0 { 	// far objects in view: their program where they are, the plain (faster) one round them
			most, b := [2]u32{(u32(view.x) + 7) / 8, (u32(view.y) + 7) / 8}, w.pictures.px
			resolve_parts(
				w,
				&w.resolve_pass,
				{
					{0, 0, most.x, b.y},
					{0, b.y, b.x, b.w},
					{b.z, b.y, most.x, b.w},
					{0, b.w, most.x, most.y},
				},
				own,
			)
			resolve_parts(w, &w.pictures.resolve, {b}, own)
		} else do eng.compute_run(&w.resolve_pass, view.x, view.y, &own)
		grass_light(w, &push, view)
	} else {
		eng.compute_run(&w.tiles_pass, (view.x + 7) / 8, (view.y + 7) / 8, &push)
		eng.compute_run(&w.march_pass, view.x, view.y, &push)
	}
	if w.flags & (1 | 16) != 0 && !mapped {
		if w.soft do eng.buffer_fill(&w.edges, 0, 16, 0)
		eng.compute_run(&w.shadow_pass, view.x, view.y, &push)
		if w.disc_pass.pipeline != 0 do eng.compute_run_indirect(&w.disc_pass, &w.edges, 0, &push)
	}
	if lb.count.x > 0 && !lamps {
		eng.compute_run(&w.lights_half_pass, (view.x + 1) / 2, (view.y + 1) / 2, &push)
		eng.buffer_fill(&w.light_edges, 0, 16, 0)
		eng.compute_run(&w.lights_pass, (view.x + 1) / 2, (view.y + 1) / 2, &push)
		eng.compute_run_indirect(&w.lights_edges_pass, &w.light_edges, 0, &push)
	}
	if w.s.face_materials > 0 { 	// 2026-12-20: the face surfaces; E6: then what is seen through their glass
		if w.rock_pass.pipeline != 0 do eng.compute_run(&w.rock_pass, view.x, view.y, &push)
		if w.faces_pass.pipeline != 0 {
			eng.buffer_fill(&w.glass_list, 0, 32, 0)
			eng.compute_run(&w.faces_pass, view.x, view.y, &push)
			if w.stone_pass.pipeline != 0 do eng.compute_run_indirect(&w.stone_pass, &w.glass_list, 16, &push)
			eng.compute_run_indirect(&w.glass_pass, &w.glass_list, 0, &push)
		}
		if w.look_pass.pipeline != 0 do eng.compute_run(&w.look_pass, view.x, view.y, &push)
		if w.pictures.n_near > 0 do eng.compute_run(&w.pictures.blend, w.pictures.near_px[2], w.pictures.near_px[3], &push)
	}
	if glows_near > 0 do eng.compute_run(&w.fog_lights_near, FOG_LIGHT_N, FOG_LIGHT_N * u32(glows_near), &push) // the shadows in the lights' glow
	if glows_far > 0 do eng.compute_run(&w.fog_lights, FOG_LIGHT_N, FOG_LIGHT_N * u32(glows_far), &push)
	if w.fires.n > 0 && fires_to_march(w, &push, &lb, {u32(view.x), u32(view.y)}) do eng.compute_run(&w.fires.march, (view.x + 1) / 2, (view.y + 1) / 2, &push) // E4: the fires (fire.odin), half resolution
	if w.flags & FOG_FLAG != 0 && w.fog_grid.pipeline != 0 {
		eng.compute_run(&w.fog_grid, FOG_NX, FOG_NY, &push)
		eng.compute_run(&w.fog_smooth, FOG_NX, FOG_NY, &push)
	}
	land_air(w, &push)
	if w.gi_on || room {
		gi_frame(&w.gi, &push)
		eng.compute_run(&w.shade_gi_pass, view.x, view.y, &push)
	} else do eng.compute_run(&w.shade_pass, view.x, view.y, &push)
	if w.flags & (8 | 16) == 0 do smoke_draw(w, push, {u32(view.x), u32(view.y)})
	if w.flags & (8 | 16) == 0 && w.hooks.over != nil do w.hooks.over(w, push, {u32(view.x), u32(view.y)})
	if w.flags & (8 | 16) == 0 do sparks_draw(w, push) // E4: the fires' sparks over it
	if w.flags & 16 == 0 { 	// E3i: the eye (ZSE_WORLD_STATS=shadow: scene_shadow drew the frame)
		e := &w.eye_push
		e.moon = {}
		e.size.xy = {f32(view.x), f32(view.y)}
		e.fwd, e.right, e.up = push.forward, push.right, push.up
		e.right.w = 1 if w.mw_eye else 0
		e.up.w = 1 if lb.count.z != 0 else 0 // a light near by with a glow in the air
		if mo := w.sky.to_moon; w.sky.moon != {} && mo.y > 0 { 	// the moon on the screen, for its glow
			f := linalg.dot(mo, linalg.cross(push.up.xyz, push.right.xyz)) // (the true way it looks: upscale_begin moves it)
			if f > 0.05 {
				h := e.size.y
				ux := push.forward.w * linalg.dot(mo, push.right.xyz) / f
				uy := -push.forward.w * linalg.dot(mo, push.up.xyz) / f
				e.moon = {
					(ux * h + (1 - push.right.w) * e.size.x) / 2,
					(uy * h + (1 - push.up.w) * h) / 2,
					math.tan(w.s.file.look.moon_drawn / 2 * math.RAD_PER_DEG) *
					push.forward.w *
					h /
					2,
					1,
				}
			}
		}
		eng.compute_run(&w.eye_low if low else &w.eye_apply, view.x, view.y, e)
		if temporal do upscale_end(w, view, &lb)
		else if low {
			sizes := [4]f32{f32(w.frame.extent.width), f32(w.frame.extent.height), f32(view.x), f32(view.y)}
			eng.compute_run(&w.stretch, w.frame.extent.width, w.frame.extent.height, &sizes)
		}
		if e.eye.w == 1 do flare_draw(w, &push, view, w.sky.to_sun, w.sky.sun, w.s.file.look.moon_drawn / 2 * math.RAD_PER_DEG, LENS_FLARE)
	}
	depth_frame(w, view)
}

ROOM_FLAG :: 1024 // p.counts.z: the GI's passes work in the room (light.room) alone
ROOM_REACH :: 3 // m from it: seen from further it gets no sky light at all (scene_shade's g_open_sky)

ROOM_REACH_LIT :: 9 // m: the same with a fire in the room, its bounced light fading in over the last 3

// The fires in the room
room_fire :: proc(w: ^World) -> (at: [MAX_FIRES]int, n: int) {
	r := w.s.rooms[0]
	next: for i in 0 ..< w.fires.n {
		for row in r.rows do if abs(linalg.dot(row.xyz, w.fires.at[i]) + row.w) > 1 do continue next
		at[n] = i
		n += 1
	}
	return
}

// The bounced light of a fire in the room is worked out from its mean strength (its flicker had kept the
// GI's means starting again) and breathes with the flame where it is shown
room_fires :: proc(w: ^World, lb: ^Lights_Block, eye: [3]f32) {
	fires, n := room_fire(w)
	now, mean: f32
	for i in fires[:n] do if w.fires.light[i] != NO_LIGHT {
		now += w.lights[w.fires.light[i]].power
		mean += w.fires.power[i][0]
	}
	if now <= 0 || mean <= 0 do return
	first := true // (the candles of one holder: one light to the walls)
	for i in fires[:n] do if w.fires.light[i] != NO_LIGHT {
		l := w.lights[w.fires.light[i]]
		for j in 0 ..< int(lb.count.x) do if lb.count.y & (1 << u32(j)) != 0 && lb.at[j].xyz == l.at && l.power > 0 {
			lb.facing[j].w = -1 if !first else mean / l.power if eng.env("ZSE_WORLD_ROOM_BOUNCE") != "off" else 1e-9 // (off: the test, their own light alone)
			first = false
		}
	}
	x := clamp(
		(ROOM_REACH_LIT - (linalg.length(w.s.rooms[0].middle - eye) - w.s.rooms[0].radius)) / 3,
		0,
		1,
	)
	lb.glow_light.y = transmute(u32)max(now / mean * x * x * (3 - 2 * x), 1e-6)
}

// Whether the room with an open door is near the eye and not behind it
room_near :: proc(w: ^World, eye, forward: [3]f32) -> bool {
	if len(w.s.rooms) == 0 do return false
	r := w.s.rooms[0]
	to := r.middle - eye
	d := linalg.length(to)
	_, lit := room_fire(w)
	return(
		d < r.radius ||
		d < r.radius + (ROOM_REACH_LIT if lit > 0 else ROOM_REACH) &&
			linalg.dot(to, linalg.normalize(forward)) > -r.radius \
	)
}

// The room's own level (E6 step 5, 2026-12-23): an 18% card in it, as the scene's. Its light by the average
// daylight factor's formula (BRE, CIBSE LG10): what comes in through the doorway and the panes over what its
// surfaces take up; the openings face the lower half of the sky's light and the ground's (its sun's too). A
// torch's light is added the same way. One number a scene: no metering
ROOM_REFLECTANCE :: 0.5 // BRE's mean of a room's surfaces
room_level :: proc(w: ^World) -> f32 {
	r := &w.s.rooms[0]
	outside :=
		(w.sky.sky_up + w.s.file.atmosphere.ground_albedo * w.sky.ground_up) /
		2 *
		shade.LUX_PER_UNIT // lux on a wall
	lumens := outside * (r.open + r.panes * w.glass_lum)
	fires, n := room_fire(w)
	for i in fires[:n] do lumens += 4 * math.PI * fire_cd(&w.fires, i)
	return math.log10(max(lumens / (r.area * (1 - ROOM_REFLECTANCE)) * 0.18 / math.PI, 1e-6))
}
// How far an eye is on the room's level: by where it stands alone, from ROOM_EYE_OUT m before the doorway (0) to
// ROOM_EYE_IN m past it (1); no time in it
ROOM_EYE_OUT :: 1.0
ROOM_EYE_IN :: 1.5
room_share :: proc(r: ^scene.Room, eye: [3]f32) -> f32 {
	inside := true
	for row in r.rows do if abs(linalg.dot(row.xyz, eye) + row.w) > 1 do inside = false
	along := [3]f32{r.door[1].x - r.door[0].x, 0, r.door[1].z - r.door[0].z}
	at :=
		r.door[0] +
		along * clamp(linalg.dot(eye - r.door[0], along) / linalg.dot(along, along), 0, 1)
	at.y = clamp(eye.y, r.door[0].y, r.door[1].y)
	d := linalg.length(eye - at)
	t := clamp((ROOM_EYE_OUT + (d if inside else -d)) / (ROOM_EYE_OUT + ROOM_EYE_IN), 0, 1)
	return t * t * (3 - 2 * t)
}

// The exposure (2026-12-19, the user: "switch to fixed"): the scene's own level, an 18% card on open
// ground (incident metering, as a camera on manual; Reinhard 2002's key, shown at 18%), the night
// step made for it (display.odin). Past the night's start the eye is held at the anchor's level. A
// picture meter (the frame's log-average, then a clipped one, then one kept within a band round this
// level) let the brightness move with the view (0.7 stops by tilting the camera): removed, in
// shelved/meter_removed_2026-12-19. No adaptation over time (shelved).
// 2026-12-23 (the user: "leave everything else out ... exactly the same light as being calculated for the physical
// model, no other value and then I will adjust the exposure"): in the room by night the picture is its light as
// calculated, a cd/m² a cd/m² on the display (100 white), times 2^ROOM_EV: no night's or fires' exposure, no
// compensation curve, no night step. The town menu's Room exposure; ZSE_WORLD_ROOM_EV its start. +5: the user's pick by
// eye (+4 until the candles' direct light and the GI rework, 2026-12-24); then AgX, as on the campfire (FIRE_AGX), so what is past white goes white
ROOM_EV: f32 = 5
exposure_apply :: proc(w: ^World, eye: [3]f32) {
	v := w.scene_la
	v -= night_ev(w.s.file.sun.to_sun) * math.log10(f32(2)) // 2026-12-16: the eye held at the anchor's level (the sky dimmed by night_ev, the eye not following)
	if th := night_t(w.s.file.sun.to_sun, NIGHT_SKY_DEG); th > 0 do v = math.lerp(v, math.log10(night_la_anchor), th) // and, as the drawn sky turns to the night's, at the anchor's own
	w.eye_push.eye.y = math.pow(2, -night_ev(w.s.file.sun.to_sun)) // eye_apply: the night step and its colour fade for the anchor's light (the held sky undimmed)
	levels := [2]f32{v, v}
	x: f32
	if len(w.s.rooms) > 0 {
		x = room_share(&w.s.rooms[0], eye)
		th := night_t(w.s.file.sun.to_sun, NIGHT_SKY_DEG)
		levels[1] = math.lerp(min(room_level(w), v), v, th) // (by night the scene's: the torch there has its own exposure)
		v = math.lerp(v, levels[1], x)
	}
	if w.exposure_set && x == w.room_share && ROOM_EV == w.room_ev && abs(v - w.eye_push.adapt.x) < 0.002 do return
	first := !w.exposure_set
	w.exposure_set = true
	w.room_share, w.room_ev = x, ROOM_EV
	w.eye_push.adapt.x = v
	la := math.pow(10, v)
	dw, db := display_white()
	ep := w.eye_base
	ep.key.z = fire_shown_la(w)
	ep.look = {
		FIRE_AGX,
		x * night_t(w.s.file.sun.to_sun, NIGHT_SKY_DEG),
		math.pow(2, ROOM_EV) / dw,
		1 / fire_look_weight(w),
	}
	for l, i in levels do if first || abs(l - w.level_at[i]) >= 0.002 {
		w.level_at[i] = l
		w.level_curve[i] = w.level_curve[0] if i == 1 && l == levels[0] else display_curve(math.pow(10, l), dw, db)
	}
	ep.curve = w.level_curve[0]
	if x > 0 { 	// between the two (a curve takes milliseconds to make: not one a step through the doorway)
		c := &w.level_curve[1]
		ep.curve.range = math.lerp(ep.curve.range, c.range, x)
		ep.curve.t = math.lerp(ep.curve.t, c.t, x)
		ep.curve.scale.x = max(1, LA_REF / la)
	}
	if eng.env("ZSE_WORLD_EYE") == "agx" {
		ep.curve.t = {}
		ep.curve.scale.x = 1
	}
	w.eye_curve = ep.curve
	curve := ev_curve(la, &ep.curve) // 2026-12-16: the exposure compensation curve (ev_curve.odin)
	if eng.env("ZSE_WORLD_NIGHT_STEP") == "off" { 	// W&M's night step and its colour fade off; LUT and compensation kept (the test, 2026-12-20)
		ep.curve.t = {}
		ep.curve.scale.x = 1
	}
	w.eye_push.eye.x = math.pow(2, w.ev_comp + curve)
	eng.buffer_update(&w.eye_params, ([^]byte)(&ep)[:size_of(Eye_Params)])
	if abs(v - w.exposure_shown) > 0.05 {
		w.exposure_shown = v
		fmt.printfln(
			"eye: adapted to %.3g cd/m²: mid grey shown at %.3g cd/m² (the compensation curve %+.2f EV)",
			la,
			ep.curve.scale.y * dw * display_at(&ep.curve, la) * math.pow(2, curve),
			curve,
		)
	}
}

// 2026-12-20 (the user): 103 deg across on 16:9, as Valorant's fixed view (most shooters 90-106 across): 70.53 deg
// up and down; wider screens see more across (Hor+). Was 75 (~107.5 across, Quake's 90 at 4:3).
CAMERA_FOV_Y :: 70.53

// over: the way over one's head ({}: straight up, a level camera)
camera_push :: proc(
	s: ^scene.Scene,
	eye, forward: [3]f32,
	extent: [2]u32 = {},
	t: f32 = 0,
	over: [3]f32 = {},
) -> (
	push: Push,
) {
	right := linalg.normalize(linalg.cross(forward, over if over != {} else [3]f32{0, 1, 0}))
	up := linalg.cross(right, forward)
	fov := s.file.camera.fov_y if s.file.camera.fov_y > 0 else CAMERA_FOV_Y
	focal := 1 / math.tan(math.to_radians(fov) / 2)
	sun := s.to_key if s.to_key != {} else linalg.normalize(s.file.sun.to_sun)
	push.size_time = {f32(extent.x), f32(extent.y), t, 1} // (w: the surfaces' detail, upscale_begin)
	push.eye = {eye.x, eye.y, eye.z, 0}
	push.forward = {forward.x, forward.y, forward.z, focal}
	push.right = {right.x, right.y, right.z, 0}
	push.up = {up.x, up.y, up.z, 0}
	push.sun = {sun.x, sun.y, sun.z, 0}
	return
}
