// The surface preview: one surface of the shared procedural library (src/engine/surface) on a flat
// ground under a scene file's sun and sky, through the shared shading model, to tune it before it
// goes into a scene. It reads the surface's parameters (a JSON block, the same as a scene
// material's) and redraws whenever that file is saved.
//
// The frame is 2×2 panels, the camera looking across the sun's light (the relief shows most):
//   top left: close (0.5 m up, looking down)    top right: walking (1.7 m, 22° down)
//   bottom left: far (1.7 m, 5° down: to 100 m)  bottom right: walking, relief halved
// Keys: 1..4 one panel alone, 0 the four; F12 saves the frame as debug/preview/<n>.png.
//
//   odin run src/tools/surface_preview
//   NME_SURFACE=<file>   the parameters (default assets/surfaces/setts.json)
//   NME_SCENE=<file>     the sun, sky, tone mapper and base material (default assets/scenes/town_same.json)
//   NME_MATERIAL=<name>  the scene's material the surface sits on (default: the ground's)
//   NME_PANEL=1..4       start with one panel alone
//   NME_SHOT=<png>       save after NME_SHOT_FRAMES frames (default 30) and quit
//   NME_SIZE=1600x900    window size
package main

import surface "../../engine/surface"
import eng "../../engine/world/gpu"
import "../../engine/world/scene"
import shade "../../engine/world/shade"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "vendor:glfw"

Push :: struct {
	size_time: [4]f32,
	mode:      [4]u32,
}

View :: struct {
	eye, forward, right, up: [4]f32,
}

// lib/light.slang's Light, as the town demo fills it
Light_Block :: struct {
	sun:                                      [4]f32,
	sh:                                       [shade.SH_VALUES]f32,
	sun_light:                                [4]f32,
	display:                                  [4]f32,
	sun_disc, sun_seen, moon_disc, moon_seen: [4]f32,
}

// E3f: the air's sky (src/engine/world/shade/atmosphere.odin), exposed for its light on open ground
// E3f: a dielectric's reflectance straight on from its refractive index (0: 1.5, 4%)
f0_of :: proc(ior: f32) -> f32 {
	n := ior if ior > 0 else 1.5
	return ((n - 1) / (n + 1)) * ((n - 1) / (n + 1))
}

light_block :: proc(s: ^scene.Scene, m: ^shade.Sky_Map) -> (l: Light_Block) {
	shade.sky_build(
		m,
		{to_sun = linalg.normalize(s.file.sun.to_sun)},
		{haze = s.file.atmosphere.haze, ground_albedo = s.file.atmosphere.ground_albedo},
	)
	l.sun = {m.to_key.x, m.to_key.y, m.to_key.z, m.origin}
	l.sh = m.sh
	l.sun_light = {m.key.x, m.key.y, m.key.z, 1}
	l.sun_disc = {m.to_sun.x, m.to_sun.y, m.to_sun.z, math.cos(f32(0.53 / 2 * math.RAD_PER_DEG))}
	l.sun_seen = {m.sun.x, m.sun.y, m.sun.z, 1}
	x, _ := shade.exposure(
		shade.light_ev(m.ground_up),
		s.file.exposure.stops,
		s.file.exposure.curve,
	)
	l.display = {2 if s.file.tonemap == "filmic" else 0, 1 if s.file.exposure.fixed else x, 1, 1}
	return
}

// A camera at eye, turned to `heading` (horizontal, unit) and pitched down by `down` degrees
view :: proc(eye: [3]f32, heading: [2]f32, down, fov, relief: f32) -> View {
	c, s := math.cos(math.to_radians(down)), math.sin(math.to_radians(down))
	forward := [3]f32{heading.x * c, -s, heading.y * c}
	right := linalg.normalize(linalg.cross(forward, [3]f32{0, 1, 0}))
	up := linalg.cross(right, forward)
	focal := 1 / math.tan(math.to_radians(fov) / 2)
	return {
		{eye.x, eye.y, eye.z, relief},
		{forward.x, forward.y, forward.z, focal},
		{right.x, right.y, right.z, 0},
		{up.x, up.y, up.z, 0},
	}
}

load_params :: proc(
	path: string,
	m: scene.Material,
) -> (
	p: surface.Setts,
	params: surface.Setts_Params,
	ok: bool,
) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("preview: can't read %s", path)
		return
	}
	pok: bool
	params, pok = surface.setts_parse(data)
	if !pok {
		fmt.eprintfln("preview: %s isn't valid JSON (kept the last values)", path)
		return
	}
	return surface.setts_pack(params, scene.surface_base(m, params)), params, true
}

// The base material: the surface's own albedo if it gives one, else the scene material's
base_material :: proc(m: scene.Material, params: surface.Setts_Params) -> [2][4]f32 {
	a := scene.surface_base(m, params)
	return {{a.x, a.y, a.z, m.roughness}, {m.metallic, 0 if m.no_specular else f0_of(m.ior), 0, 0}}
}

main :: proc() {
	scene_path := eng.env("NME_SCENE")
	if scene_path == "" do scene_path = "assets/scenes/town_same.json"
	params_path := eng.env("NME_SURFACE")
	if params_path == "" do params_path = "assets/surfaces/setts.json"
	s, sok := scene.load(scene_path)
	if !sok do return
	mat_name := eng.env("NME_MATERIAL")
	if mat_name == "" do mat_name = s.file.ground.material
	m, mok := s.file.materials[mat_name]
	if !mok {
		fmt.eprintfln("preview: no material %q in %s", mat_name, scene_path)
		return
	}

	w, h: i32 = 1600, 900
	if parts := strings.split(eng.env("NME_SIZE"), "x", context.temp_allocator); len(parts) == 2 {
		a, _ := strconv.parse_int(parts[0])
		b, _ := strconv.parse_int(parts[1])
		w, h = i32(a), i32(b)
	}
	g: eng.Gpu
	eng.init(&g, {title = "NME surface preview", width = w, height = h, vsync = true})
	defer eng.shutdown(&g)

	sky := new(shade.Sky_Map)
	defer free(sky)
	lb := light_block(&s, sky)
	light := eng.buffer_create(&g, size_of(Light_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	defer eng.buffer_destroy(&g, &light)
	eng.buffer_upload(&g, &light, ([^]byte)(&lb)[:size_of(Light_Block)])
	sky_buf := eng.buffer_create(&g, size_of(sky.texels), {.STORAGE_BUFFER, .TRANSFER_DST})
	defer eng.buffer_destroy(&g, &sky_buf)
	eng.buffer_upload(&g, &sky_buf, ([^]byte)(&sky.texels)[:size_of(sky.texels)])

	params, sp, pok := load_params(params_path, m)
	if !pok do return
	mats := base_material(m, sp)
	materials := eng.buffer_create(&g, size_of(mats), {.STORAGE_BUFFER, .TRANSFER_DST})
	defer eng.buffer_destroy(&g, &materials)
	eng.buffer_upload(&g, &materials, ([^]byte)(&mats)[:size_of(mats)])

	setts := eng.buffer_create(&g, size_of(surface.Setts), {.UNIFORM_BUFFER, .TRANSFER_DST})
	defer eng.buffer_destroy(&g, &setts)
	eng.buffer_upload(&g, &setts, ([^]byte)(&params)[:size_of(surface.Setts)])
	stamp, _ := os.modification_time_by_path(params_path)

	// looking across the sun's light: the heading at right angles to the sun's, sun on the left
	sun := linalg.normalize([2]f32{s.file.sun.to_sun.x, s.file.sun.to_sun.z})
	heading := [2]f32{sun.y, -sun.x}
	views := [4]View {
		view({0, 0.5, 0}, heading, 55, 60, 1),
		view({0, 1.7, 0}, heading, 22, 60, 1),
		view({0, 1.7, 0}, heading, 5, 60, 1),
		view({0, 1.7, 0}, heading, 22, 60, 0.5),
	}
	views_buf := eng.buffer_create(&g, size_of(views), {.STORAGE_BUFFER, .TRANSFER_DST})
	defer eng.buffer_destroy(&g, &views_buf)
	eng.buffer_upload(&g, &views_buf, ([^]byte)(&views)[:size_of(views)])

	frame := eng.image_create(
		&g,
		g.extent.width,
		g.extent.height,
		.R8G8B8A8_UNORM,
		{.STORAGE, .TRANSFER_SRC},
	)
	defer eng.image_destroy(&g, &frame)
	pass := eng.compute_create(
		&g,
		"surface_preview",
		[]eng.Binding {
			&frame,
			&materials,
			eng.Uniform{&light},
			eng.Uniform{&setts},
			&views_buf,
			&sky_buf,
		},
		size_of(Push),
	)
	defer eng.compute_destroy(&g, &pass)
	fmt.printfln(
		"preview: %s on %s's %q; edit and save the file to redraw, 1-4/0 panels, F12 saves",
		params_path,
		scene_path,
		mat_name,
	)

	mode: u32 = 0
	if v, vok := strconv.parse_int(eng.env("NME_PANEL")); vok && v >= 1 && v <= 4 do mode = u32(v)
	saved := 0
	f12_was := false
	last_check := time.now()
	clock := eng.clock_start()
	for n := 0; eng.frame_begin(&g, &frame); n += 1 {
		t := f32(eng.clock_tick(&clock))
		for k in 0 ..= 4 do if glfw.GetKey(g.window, glfw.KEY_0 + i32(k)) == glfw.PRESS do mode = u32(k)
		if time.since(last_check) > 250 * time.Millisecond { 	// the file saved again: its new values
			last_check = time.now()
			if st, err := os.modification_time_by_path(params_path); err == nil && st != stamp {
				stamp = st
				if np, nsp, ok := load_params(params_path, m); ok {
					params = np
					mats = base_material(m, nsp)
					eng.buffer_update(&g, &setts, ([^]byte)(&params)[:size_of(surface.Setts)])
					eng.buffer_update(&g, &materials, ([^]byte)(&mats)[:size_of(mats)])
					fmt.println("preview: reloaded", params_path)
				}
			}
		}
		push := Push{{f32(frame.extent.width), f32(frame.extent.height), t, 0}, {mode, 0, 0, 0}}
		eng.compute_run(&g, &pass, frame.extent.width, frame.extent.height, &push)
		eng.frame_end(&g, &frame)
		if path := eng.shot_due(n); path != "" {
			fmt.println("shot:", path, "ok" if eng.image_save_png(&g, &frame, path) else "FAILED")
			break
		}
		f12 := glfw.GetKey(g.window, glfw.KEY_F12) == glfw.PRESS
		if f12 && !f12_was {
			os.make_directory_all("debug/preview")
			saved += 1
			out := fmt.tprintf("debug/preview/%d.png", saved)
			fmt.println("saved:", out, "ok" if eng.image_save_png(&g, &frame, out) else "FAILED")
		}
		f12_was = f12
	}
}
