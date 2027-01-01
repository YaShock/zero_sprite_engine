// S0b-E1: the benchmark scene file (default assets/scenes/town.json), drawn by the world package
// (src/engine/world: prototypes and instances on the GPU, the drawn shapes' outlines, sun shadow, probe GI
// and AO). E1 (2026-12-12): a free camera, on-screen stats, and moving objects through the world's
// calls (box, move, remove).
//
//   odin run src/demos/town (TOWN=<words>: presets.odin)
//   keys: F walk on foot or fly; on foot W A S D and the mouse, Shift: run, C: crouch and stand up; flying W A S D move, Q E down and up, Shift faster, right mouse button held: look around;
//         G over a land: a flight by itself, 50 m/s where the mouse looks, W S higher and lower, A D aside; G again: stops there;
//         any of them leaves the walk for the free camera; F1 the settings menu (menu.odin: the night's
//         levers, the moon, stats, moving boxes, next view, back to the walk; the mouse is the menu's
//         while it is open; 2026-12-18, it replaced F2-F5); F12 a debug shot (debug/town-<time>.png and
//         .txt: what was seen, the menu's values, and the command that draws it again); Esc quits
//   NME_SCENE=<file>     another scene file
//   NME_VIEW=<name>      stand at one of the file's views (else walk the file's loop)
//   NME_SHOTS=<dir>      save every view of the file as <dir>/<name>.png and quit
//   NME_SIZE=1600x900    window size (shots: the same size as ZSE's and Godot's)
//   NME_FULLSCREEN=on|window  the whole screen (window: a frameless window the screen's size)
//   NME_WALK=on          start on foot (F); ahead: walking straight on (scripts)
//   NME_AUTO=on          start in G's flight by itself (over a land); up, down: with W or S held (scripts)
//   NME_KEYS=W@100-200,x3@50-80  these keys and mouse moves instead of the real ones, by frame (engine/input.odin; with NME_SHOT too)
//   NME_FLY=<file>       fly along the file's path, round and round (fly.odin); NME_FLY_LOG=<file.csv>: each frame's
//                        second and milliseconds (with NME_PROFILE_SECONDS)
//   NME_WAY_LOG=<file.csv>  each frame's eye, where it looks (degrees), and the gyrocopter's place, heading, speed, height, state, the real second
//   NME_DEMO=boxes       start with the moving boxes (E1: boxes added and moved every frame)
//   NME_FOV=<deg>        the view up and down, instead of the file's (70.53, 103 across): 27.97 (47.8 across)
//                        is true to life on a 32 inch 16:9 screen seen from 80 cm, full screen
//   NME_CAMERA=ex,ey,ez,fx,fy,fz  stand at e looking along f;  NME_TIME=<s>  the clock held there
//   NME_FIXED_DT=<s>     the clock advances this much a frame (repeatable runs: 0.016667, as ZSE's
//                        ZSE_FIXED_DT and Godot's --fixed-fps 60)
//   NME_DESTRUCTION=off|static, NME_DEBRIS=off  the file's breakable wall (E2, destruction.odin)
//   NME_SHOT=<file.png>  save one frame (after NME_SHOT_FRAMES, 150 with GI) and quit (F12's repro)
//   NME_SHOT_COUNT=<n>   with it: that many frames one after another, as <file>_0001.bmp and on
//   NME_SHOT_EVERY=<n>   and only every nth of them
//   NME_TEXT=off|on      the stats (default on, off for benchmarks and shots)
//   NME_RENDER=exact     the S0b check view instead of the bricks
//   NME_VOXEL=0.04       the bricks' voxel (metres)
//   NME_SHADOW=off       no sun shadow (the camera's rays alone); NME_LAND_SHADOW=off: none from the hills alone
//   NME_SOFT=on          a soft sun shadow if the file's sun has a size (S2b, parked: 0.4% of the
//                        pixels for 2-5 ms; the hard shadow is the default)
//   NME_FOG=2000,60,80,1.2  haze and mist (2026-12-22): how far one sees in the haze, its height, the
//                        same for the mist (metres; 0: none), instead of the file's "fog"
//   NME_FOG_GRID=off     the closed form alone: no sun rays, shadows or fire glow in the mist
//   NME_PICTURES=off     far houses are drawn from all their shapes, not from the engine's pictures of them (world/pictures.odin)
//   NME_UNSEEN=off       shapes outside the view or behind others are drawn too (world/unseen.odin; always: skipped in small scenes too)
//   NME_UPSCALE=off|fsr|stretch  E5: the scene drawn smaller (NME_SCALE=0.667 of the frame's width) and built up
//                        (without it: fsr at 0.85, the town's default since 2026-12-23)
//                        over the frames, or stretched; NME_SHARPNESS=0..1; the F1 menu has all three
//   NME_GI=off           no global illumination (on when the file's global_illumination is enabled;
//                        its light replaces the open sky's; 2026-12-19: surface probes and a world
//                        cache, the probe grid removed; NME_GI_CHECKER=off every surface probe every
//                        frame), NME_GI_BOUNCE=<x>
//   NME_SURFACE=off      the ground flat in its surface's mean colour (S3: a material's "surface", e.g.
//                        assets/surfaces/setts.json, drawn per pixel by scene_shade)
//   NME_TONEMAP=linear   instead of the file's tone mapper (for comparing with Cycles)
//   NME_SUN=off, NME_SKY=off  the sun or the sky lights nothing (as ZSE's COURTYARD_SUN, _SKY)
//   NME_EXACT=off        march the bricks' samples alone (no exact shapes in brick cells)
//   NME_STATS=camera|shadow  per pixel: instances entered, cells visited, shapes met (R, G, B)
//   NME_PRIMARY=march   the camera's rays marched through the bricks (instance_tiles + scene_march)
//                       instead of the default: the shapes' box faces drawn, each met exactly per
//                       fragment (raster/outline.slang + scene_resolve)
//   NME_STATS=clock      with NME_SHOTS: the march's cycles per warp by section (VK_KHR_shader_clock)
//   NME_WORLD=bricks     the file's boxes and props through bricks, one instance (S0-S3; since E0 each
//                        is an exact instance without bricks)
//   NME_TRACE=all, NME_TRACE_GI=all|core  which house pieces the traced passes meet (README, traced versions)
//   NME_SHADER_STATS=on  print the driver's statistics of each program (registers)
//   the scene file's "look" is read again while running when the file changes (E3k)
//   NME_MENU=open        with NME_SHOT: the settings menu drawn in the shot (NME_MENU_STEP=<lever>,<step>: one set)
package main

import zse "../../engine"
import nw "../../engine/world"
import eng "../../engine/world/gpu"
import "../../engine/world/scene"
import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"
import "vendor:glfw"

main :: proc() {
	town_presets() // TOWN=<words> (presets.odin): NME's run_town.bat
	path := eng.env("NME_SCENE")
	if path == "" do path = "assets/scenes/town.json"
	w, h: i32 = 1280, 720
	if parts := strings.split(eng.env("NME_SIZE"), "x", context.temp_allocator); len(parts) == 2 {
		a, _ := strconv.parse_int(parts[0])
		b, _ := strconv.parse_int(parts[1])
		w, h = i32(a), i32(b)
	}
	g: eng.Gpu
	eng.init(
		&g,
		{
			title = "NME town",
			width = w,
			height = h,
			fullscreen = eng.env("NME_FULLSCREEN") == "on",
			borderless = eng.env("NME_FULLSCREEN") == "window",
			vsync = eng.env("NME_VSYNC") == "on",
			late = eng.env("NME_VSYNC") == "late",
		},
	)
	defer eng.shutdown(&g)

	wd := new(nw.World) // the world drawn
	hour: Maybe(bool) // NME_DAY=on|off: by day or by night, whatever the file's hour (N)
	switch eng.env("NME_DAY") {
	case "on":
		hour = true
	case "off":
		hour = false
	}
	wd.day = hour
	if !nw.open(wd, &g, path) do return
	worlds := make([dynamic]^nw.World) // and those its portals lead to (below)
	append(&worlds, wd)
	defer for o in worlds do nw.close(o)
	rec: eng.Record // R: a film (engine/record.odin)
	// 2026-12-23 (the user): anti-aliased over the frames, drawn at 85% (E5)
	if eng.env("NME_UPSCALE") == "" {
		wd.up.mode = .Temporal
		if eng.env("NME_SCALE") == "" do wd.scale = 0.85
	}
	s := &wd.s
	frame := &wd.frame

	shots_dir := eng.env("NME_SHOTS")
	view_name := eng.env("NME_VIEW")
	// shots: frames drawn at each view before saving it (GI's probes settle over ~100 frames)
	per_shot := 150 if wd.gi_on else 40 if wd.up.mode == .Temporal else 4 // (the upscaler builds its picture over ~20)
	if v, vok := strconv.parse_int(eng.env("NME_SHOT_FRAMES")); vok && v > 0 do per_shot = v
	prof: eng.Profile
	eng.profile_start(&prof, &g, "town")
	shot_one := eng.env("NME_SHOT")
	shot_count := strconv.parse_int(eng.env("NME_SHOT_COUNT")) or_else 0
	shot_every := max(strconv.parse_int(eng.env("NME_SHOT_EVERY")) or_else 1, 1)
	interactive :=
		shots_dir == "" && (shot_one == "" && !prof.enabled || eng.env("NME_KEYS") != "")
	if interactive { 	// every world a portal leads to, open from the start: stepping through takes no loading
		nw.park(wd)
		for k := 0; k < len(worlds); k += 1 do next: for _, i in worlds[k].s.file.portals {
			to := nw.portal_to(worlds[k], i)
			for o in worlds do if filepath.base(o.s.path) == filepath.base(to) do continue next
			o := new(nw.World)
			o.linked, o.day, o.screen = true, hour, wd.screen
			if !nw.open(o, &g, strings.clone(to)) {
				free(o)
				continue
			}
			nw.park(o)
			append(&worlds, o)
		}
		nw.resume(wd)
	}
	cam, has_cam := parse_floats(eng.env("NME_CAMERA"), 6)
	flight: Flight
	flying := eng.env("NME_FLY") != ""
	if flying && !flight_load(&flight, eng.env("NME_FLY")) {
		fmt.eprintln("cannot read the flight", eng.env("NME_FLY"))
		return
	}
	defer flight_end(&flight, eng.env("NME_FLY_LOG"))
	throw, has_throw := parse_floats(eng.env("NME_THROW"), 6) // NME_THROW=<eye>,<forward>: a fireball thrown at NME_THROW_AT s, and each NME_THROW_EVERY s after (scripts)
	throw_every, _ := strconv.parse_f32(eng.env("NME_THROW_EVERY"))
	throw_at, _ := strconv.parse_f32(eng.env("NME_THROW_AT"))
	held_t, has_t := strconv.parse_f32(eng.env("NME_TIME"))
	f12_at := -1 // NME_F12_AT=<frame>: F12 pressed at that frame (scripts testing the debug shot)
	if v, vok := strconv.parse_int(eng.env("NME_F12_AT")); vok do f12_at = v
	n_at := -1 // NME_N_AT=<frame>: N (day or night) pressed at that frame (scripts)
	if v, vok := strconv.parse_int(eng.env("NME_N_AT")); vok do n_at = v
	f4_at := -1 // NME_F4_AT=<frame>: F4 (the moon off/on) pressed at that frame (scripts)
	if v, vok := strconv.parse_int(eng.env("NME_F4_AT")); vok do f4_at = v
	crater: [4]f32 // NME_CRATER_AT=<frame>,<x>,<z>,<rim's radius>: on a land, at that frame (scripts)
	for v, i in strings.split(eng.env("NME_CRATER_AT"), ",", context.temp_allocator) do if x, vok := strconv.parse_f32(v); vok && i < 4 do crater[i] = x
	message: string // after F12: where the shot went, for a few seconds
	message_until: f64
	text_on := interactive && eng.env("NME_TEXT") != "off" || eng.env("NME_TEXT") == "on"
	text := eng.text_create(&g, frame)
	defer eng.text_destroy(&g, &text)
	said := eng.text_create(&g, frame, SAID_COLS, 1, SAID_SCALE) // the gyrocopter's line (gyro.odin)
	defer eng.text_destroy(&g, &said)
	menu: Menu
	menu_create(&menu, &g, frame, wd)
	defer menu_destroy(&menu, &g)
	view_label := view_name
	demo: Demo
	if eng.env("NME_DEMO") == "boxes" do demo_start(&demo, wd)
	defer delete(demo.boxes)
	ruin: Destruction
	destruction_start(&ruin, wd)
	fixed_dt, has_fixed := strconv.parse_f32(eng.env("NME_FIXED_DT"))

	free: Free_Camera
	foot: On_Foot // E8: walking (F, or NME_WALK=on)
	ride: Ride // aboard the gyrocopter (gyro.odin: E, near it)
	way: strings.Builder // NME_WAY_LOG
	way_log := eng.env("NME_WAY_LOG")
	defer if way_log != "" do _ = os.write_entire_file(way_log, way.buf[:])
	sounds := new(nw.Sounds) // (its thread reads it: it stays in its place)
	if interactive && !zse.autoplay() do nw.sounds_open(sounds) // (benchmarks play silent)
	defer nw.sounds_close(sounds)
	if eng.env("NME_WALK") != "" do foot.wanted = true
	auto_wanted := eng.env("NME_AUTO") != ""
	view_at := -1 // F5: the file's view the free camera was last put at
	live: nw.Watch // E8: the scene's files, taken over when they are saved (E3k: at first its look alone)
	if interactive do nw.watch_start(wd, &live)
	reload_problem: string // on screen until the file is right again
	defer delete(reload_problem)
	reload_at := -1 // NME_RELOAD_AT=<frames>: reloaded each so many frames (scripts)
	if v, vok := strconv.parse_int(eng.env("NME_RELOAD_AT")); vok && v > 0 do reload_at = v
	clock := eng.clock_start()
	defer eng.record_close(&rec)
	defer if rec.on do fmt.println(eng.record_stop(&g, &rec, &clock))
	last_t: f32
	cpu_ms: f32
	for n := 0;; n += 1 {
		runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD() // the frame's temporary memory (text, the lights' picks) given back at its end
		seen := nw.watch(wd, &live) if interactive else .Nothing
		if seen == .Changed ||
		   seen == .Look && reload_problem != "" ||
		   reload_at > 0 && n > 0 && n % reload_at == 0 {
			from := time.now()
			boxes := len(demo.boxes) > 0
			delete(reload_problem)
			reload_problem = strings.clone(nw.reload(wd))
			if reload_problem != "" do fmt.eprintln("reload:", reload_problem)
			else { 	// what the program had of the old world, made again
				world_new(&g, wd, &text, &said, &menu)
				if ride.y.on do foot.on, foot.k.feet = true, ride.y.at // (it stands where the file has it again)
				ride = {}
				wd.over = {}
				clear(&demo.boxes)
				if boxes do demo_start(&demo, wd)
				ruin = {}
				destruction_start(&ruin, wd)
				if foot.on { 	// (a house may stand there now)
					low := foot.k.crouch
					nw.walker_place(wd, &foot.k, foot.k.feet + {0, nw.WALK_EYE, 0}, nw.walker_forward(&foot.k))
					foot.k.crouch = low
				}
				nw.watch_start(wd, &live)
				delete(message)
				message = fmt.aprintf("Scene reloaded in %.1f s", time.duration_seconds(time.since(from)))
				message_until = glfw.GetTime() + 3
				fmt.println(message)
				clock.last = glfw.GetTime() // the scene's clock goes on from where it was
			}
		}
		if n > 0 && n == int(crater[0]) do nw.land_change(wd, {kind = .Crater, at = crater.yz, r = crater.w})
		eng.record_pace(&rec)
		if !eng.frame_begin(&g, frame) do break
		t := f32(eng.clock_tick(&clock, g.pace.step))
		if has_fixed do t = f32(n) * fixed_dt
		dt := t - last_t
		last_t = t
		if flying && eng.env("NME_FLY_LOG") != "" do fmt.sbprintfln(&flight.log, "%.4f,%.4f", t, dt * 1000)
		if has_t do t = held_t // NME_TIME: the clock held (the free camera still moves)
		eye, forward: [3]f32
		shot_view := ""
		if shots_dir != "" {
			if n / per_shot >= len(s.file.views) do break
			vw := s.file.views[n / per_shot]
			if n % per_shot == per_shot - 1 do shot_view = vw.name
			if vw.time > 0 do t = vw.time // E3: the view's moment (moving lights)
			if vw.eye == vw.look_at {
				eye, forward = scene.walk_camera(s, vw.walk_time) // a walk view
			} else {
				eye, forward = vw.eye, linalg.normalize(vw.look_at - vw.eye)
			}
		} else if view_name != "" {
			e, at, vok := scene.view_camera(s, view_name)
			if !vok {
				fmt.eprintfln("no view %q in the file", view_name)
				break
			}
			eye, forward = e, linalg.normalize(at - e)
			if e == at { 	// a walk view (2026-12-15: had given a NaN direction, a black frame)
				for v in s.file.views do if v.name == view_name do eye, forward = scene.walk_camera(s, v.walk_time)
			}
		} else if flying {
			eye, forward = flight_at(&flight, t)
		} else if has_cam {
			eye, forward =
				{cam[0], cam[1], cam[2]}, linalg.normalize([3]f32{cam[3], cam[4], cam[5]})
		} else {
			eye, forward = scene.walk_camera(s, t)
		}
		snap := false
		if interactive {
			snap = eng.key_pressed(&g, glfw.KEY_F12) || n == f12_at
			if eng.key_pressed(&g, glfw.KEY_R) ||
			   eng.pad_pressed(&g, glfw.GAMEPAD_BUTTON_START) ||
			   rec.failed && rec.on {
				said :=
					eng.record_stop(&g, &rec, &clock) if rec.on else eng.record_start(&g, &rec, &clock, frame, "town")
				if said != "" {
					fmt.println(said)
					delete(message)
					message, message_until = strings.clone(said), glfw.GetTime() + 5
				}
			}
			if eng.key_pressed(&g, glfw.KEY_F2) do text_on = !text_on // the lines at the top left (the user, 2026-12-31)
			if eng.key_pressed(&g, glfw.KEY_F1) { 	// the settings menu (menu.odin)
				menu.open = !menu.open
				if menu.open do menu_sync(&menu, wd)
			}
			if eng.key_pressed(&g, glfw.KEY_N) || n == n_at { 	// day or night, in every world open
				from, day := time.now(), !nw.is_day(wd)
				nw.park(wd)
				for o in worlds do if o != wd {
					nw.resume(o)
					nw.set_day(o, day)
					nw.park(o)
				}
				nw.resume(wd)
				nw.set_day(wd, day)
				clock.last = glfw.GetTime()
				fmt.printfln(
					"%s, in %.0f ms",
					"day" if day else "night",
					time.duration_milliseconds(time.since(from)),
				)
			}
			if (eng.key_pressed(&g, glfw.KEY_F) || foot.wanted) && !ride.y.on {
				eye, forward = free_hold(&free, eye, forward)
				foot_switch(&foot, &free, wd, eye, forward)
			}
			if wd.land.on &&
			   (eng.key_pressed(&g, glfw.KEY_G) || auto_wanted) &&
			   !menu.open &&
			   !ride.y.on { 	// a flight by itself
				auto_wanted = false
				if foot.on do foot_switch(&foot, &free, wd, eye, forward)
				auto_switch(&free, wd, eye, forward)
			}
			was := foot.k.feet
			ride_switch(&ride, &foot, &g, wd, menu.open)
			if ride.y.on {
				if menu.open {
					act := menu_frame(
						&menu,
						&g,
						wd,
						frame,
						text_on,
						len(demo.boxes) > 0,
						"aboard",
						false,
					)
					if act.toggle_stats do text_on = !text_on
					if act.toggle_moon && wd.s.file.moon.to_moon != {} do nw.set_moon(wd, wd.moon_off)
				}
				eye, forward = ride_frame(&ride, &g, wd, dt, !menu.open)
			} else if menu.open {
				act := menu_frame(
					&menu,
					&g,
					wd,
					frame,
					text_on,
					len(demo.boxes) > 0,
					view_label,
					foot.on,
				)
				if act.toggle_stats do text_on = !text_on
				if act.toggle_moon && wd.s.file.moon.to_moon != {} do nw.set_moon(wd, wd.moon_off) // E3i: the moon off and on
				if act.on_foot do foot_switch(&foot, &free, wd, eye, forward, held = true)
				if act.next_view && len(s.file.views) > 0 { 	// the file's next view, as the free camera
					foot.on = false
					view_at = (view_at + 1) % len(s.file.views)
					vw := s.file.views[view_at]
					ve, vf := vw.eye, linalg.normalize(vw.look_at - vw.eye)
					if vw.eye == vw.look_at do ve, vf = scene.walk_camera(s, vw.walk_time)
					free.on, free.auto, free.eye = true, false, ve
					free.yaw = math.to_degrees(math.atan2(vf.x, -vf.z))
					free.pitch = math.to_degrees(math.asin(clamp(vf.y, -1, 1)))
					view_label = vw.name
				}
				if act.toggle_boxes {
					if len(demo.boxes) > 0 do demo_stop(&demo, wd)
					else do demo_start(&demo, wd)
				}
				if act.walk do foot.on, free.on, free.auto, view_label = false, false, false, "walk"
				if foot.on do eye, forward = foot_frame(&foot, &g, wd, dt, false)
				else do eye, forward = free_hold(&free, eye, forward) // the camera still while the mouse is the menu's
			} else if foot.on {
				eye, forward = foot_frame(&foot, &g, wd, dt, true)
			} else if free.auto {
				eye, forward = auto_frame(&free, &g, wd, dt)
			} else {
				eye, forward = free_camera(&free, &g, wd, eye, forward, dt)
			}
			if foot.on do if i := nw.portal_met(wd, was, &foot.k); i >= 0 { 	// E8: through a portal, into the other world
				to := nw.portal_to(wd, i)
				for o in worlds do if o != wd && filepath.base(o.s.path) == filepath.base(to) && nw.portal_step(wd, i, o, &foot.k) {
					from := time.now()
					if len(demo.boxes) > 0 do demo_stop(&demo, wd)
					eng.wait_idle(&g)
					nw.park(wd)
					o.up.mode, o.up.sharpness, o.scale = wd.up.mode, wd.up.sharpness, wd.scale
					wd = o
					nw.resume(wd)
					s, frame = &wd.s, &wd.frame
					eng.frame_target(&g, frame)
					world_new(&g, wd, &text, &said, &menu)
					ruin = {}
					destruction_start(&ruin, wd)
					nw.watch_start(wd, &live)
					view_name, view_label, view_at, has_cam = "", "", -1, false // (where it started was the other world's)
					eye, forward = nw.walker_eye(&foot.k), nw.walker_forward(&foot.k)
					fmt.printfln("portal: into %s in %.1f ms", filepath.base(wd.s.path), time.duration_milliseconds(time.since(from)))
					break
				}
			}
		}
		if n == f4_at && wd.s.file.moon.to_moon != {} do nw.set_moon(wd, wd.moon_off)
		if len(demo.boxes) > 0 do demo_frame(&demo, wd, t)
		destruction_frame(&ruin, wd, t, dt)
		if interactive && !menu.open && !ride.y.on && eng.key_pressed(&g, glfw.KEY_SPACE) do nw.fireball_throw(wd, eye, forward) // E8
		if has_throw && t >= throw_at {
			throw_at += throw_every
			has_throw = throw_every > 0
			nw.fireball_throw(wd, {throw[0], throw[1], throw[2]}, {throw[3], throw[4], throw[5]})
		}
		if n == 0 && eng.env("NME_LOOKS") == "on" do looks_place(wd, eye, forward)
		nw.draw(wd, eye, forward, t)
		if y := &ride.y; way_log != "" do fmt.sbprintfln(&way, "%d,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%d,%.5f", g.input.frame, eye.x, eye.y, eye.z, math.to_degrees(math.atan2(forward.x, -forward.z)), math.to_degrees(math.asin(clamp(forward.y, -1, 1))), y.at.x, y.at.y, y.at.z, y.yaw, y.speed, y.high, int(y.state) if y.on else -1, glfw.GetTime())
		nw.sounds_frame(sounds, wd, &ride.y, eye, forward, dt)
		if rec.on {
			part := nw.sounds_film(sounds)
			eng.record_sound(&rec, &part)
		}
		eng.record_frame(&g, &rec, frame) // (before the text: none in the film)
		if text_on && !snap { 	// the debug shot without the text
			fps := 1000 / max(cpu_ms, 0.001)
			eng.text_line(
				&text,
				0,
				fmt.tprintf(
					"NME  %.0f fps   frame %.2f ms   GPU %.2f ms   %dx%d%s",
					fps,
					cpu_ms,
					g.gpu_ms,
					frame.extent.width,
					frame.extent.height,
					fmt.tprintf("   Vsync, input to screen %.0f ms", g.pace.lag * 1000) if g.pace.can else "",
				),
			)
			eng.text_line(
				&text,
				1,
				fmt.tprintf(
					"Objects %d   shapes drawn %d   moving %d   debris %d flying of %d (%.2f ms)   lights %d of %d",
					nw.count(wd),
					wd.n_placed,
					len(demo.boxes),
					wd.debris.flying,
					len(wd.debris.pieces),
					wd.debris.solver_ms,
					wd.lights_used,
					len(wd.lights),
				),
			)
			eng.text_line(
				&text,
				2,
				fmt.tprintf(
					"Camera: %s   at %.1f, %.1f, %.1f   eye adapted to %.3g cd/m2, shown at %.3g cd/m2",
					"aboard" if ride.y.on else "on foot" if foot.on else "flying by itself" if free.auto else "free" if free.on else "walk",
					eye.x,
					eye.y,
					eye.z,
					math.pow(10, wd.eye_push.adapt.x),
					wd.eye_curve.scale.y *
					wd.eye_curve.range.w *
					nw.display_at(&wd.eye_curve, math.pow(10, wd.eye_push.adapt.x)),
				),
			)
			eng.text_line(
				&text,
				3,
				ride_help(&ride, eng.pad(&g).used) if ride.y.on else "left stick: walk   right stick: look   right trigger: run   X: board the gyrocopter   menu button: record" if foot.on && eng.pad(&g).used else "W A S D: walk   mouse: look   Shift: run   C: crouch   Space: fireball   F: fly   G: fly by itself   R: record   N: day or night   F1: settings menu   F2: hide this   F12: debug shot   Esc: quit" if foot.on else "W: higher   S: lower   A D: aside   mouse: steer   G: stop   F: walk   R: record   N: day or night   F1: settings menu   F2: hide this   F12: debug shot   Esc: quit" if free.auto else "W A S D, Q E: move   right mouse: look   Shift: fast   Space: fireball   F: walk   G: fly by itself   R: record   N: day or night   F1: settings menu   F2: hide this   F12: debug shot   Esc: quit",
			)
		}
		if line := ride_line(&ride, &foot, wd, eng.pad(&g).used) if interactive else "";
		   !snap && line != "" {
			eng.text_line(&said, 0, line)
			wide, tall := i32(frame.extent.width), i32(frame.extent.height)
			eng.text_draw(
				&g,
				&said,
				{
					(wide - i32(len(line)) * 6 * SAID_SCALE) / 2,
					tall * 4 / 5 if ride.y.on else tall * 3 / 4,
				},
			) // (aboard: on the shield before the hands)
		}
		if !snap && rec.on do eng.text_line(&text, 7, fmt.tprintf("REC %.1f s   R: stop", f32(rec.frames) / eng.RECORD_RATE))
		if !snap && reload_problem != "" do eng.text_line(&text, 6, fmt.tprintf("NOT RELOADED: %s", reload_problem))
		if !snap && message != "" && glfw.GetTime() < message_until do eng.text_line(&text, 5, message)
		if !interactive && eng.env("NME_MENU") == "open" { 	// the menu drawn in a scripted shot (its look checked)
			menu.open = true
			if n == 0 { 	// NME_MENU_STEP=<lever number>,<step>: one lever set (checks its relight)
				if eng.env("NME_MENU_GI") == "on" do nw.gi_set(wd, true) // (the menu's GI switch, for a check)
				if ms, mok := parse_floats(eng.env("NME_MENU_STEP"), 2); mok && int(ms[0]) >= 0 && int(ms[0]) < len(Lever_Id) do lever_set(&menu, wd, Lever_Id(int(ms[0])), int(ms[1]))
			}
			menu_frame(&menu, &g, wd, frame, text_on, len(demo.boxes) > 0, view_label)
		}
		eng.text_draw(&g, &text)
		if menu.open && !snap do eng.text_draw(&g, &menu.text, MENU_ORIGIN)
		eng.frame_end(&g, frame)
		cpu_ms = math.lerp(cpu_ms, dt * 1000, f32(0.05)) if n > 0 else 0
		if snap {
			delete(message)
			message = debug_shot(
				&g,
				wd,
				wd.s.path,
				eye,
				forward,
				t,
				free.on || foot.on || ride.y.on,
				len(demo.boxes) > 0,
				cpu_ms,
				menu_summary(&menu),
			)
			message_until = glfw.GetTime() + 4
			continue
		}
		if shot_one != "" {
			if n + 1 < per_shot do continue
			if shot_count > 0 {
				if (n + 1 - per_shot) % shot_every != 0 do continue
				k := (n + 1 - per_shot) / shot_every + 1
				eng.image_save_png(
					&g,
					frame,
					fmt.tprintf("%s_%04d.bmp", strings.trim_suffix(shot_one, ".png"), k),
				) or_break
				if k < shot_count do continue
				break
			}
			fmt.println(
				"shot:",
				shot_one,
				"ok" if eng.image_save_png(&g, frame, shot_one) else "FAILED",
			)
			break
		}
		if shots_dir != "" && shot_view == "" do continue
		if shot_view != "" {
			out := fmt.tprintf("%s/%s.png", shots_dir, shot_view)
			fmt.println("shot:", out, "ok" if eng.image_save_png(&g, frame, out) else "FAILED")
			if g.shader_clock { 	// image_save_png waited for the GPU
				c := ([^]u32)(wd.clk.mapped)
				warps := f64(max(c[7], 1))
				fmt.printfln(
					"  cycles per warp: whole %.0f, trace %.0f (marching instances %.0f, of it shape tests %.0f); %d warps",
					f64(c[0]) * 16 / warps,
					f64(c[1]) * 16 / warps,
					f64(c[2]) * 16 / warps,
					f64(c[3]) * 16 / warps,
					c[7],
				)
				for i in 0 ..< 8 do c[i] = 0
			}
			continue
		}
		if !eng.profile_frame(&prof, &g) do break
	}
}

// What the program draws on a world's frame, made for this one (after a reload, or through a portal)
world_new :: proc(g: ^eng.Gpu, w: ^nw.World, text, said: ^eng.Text, menu: ^Menu) {
	eng.text_destroy(g, text)
	eng.text_destroy(g, said)
	said^ = eng.text_create(g, &w.frame, SAID_COLS, 1, SAID_SCALE)
	eng.text_destroy(g, &menu.text)
	text^ = eng.text_create(g, &w.frame)
	menu.text = eng.text_create(g, &w.frame, MENU_COLS, MENU_ROWS, MENU_SCALE)
	menu_sync(menu, w)
}

// ---------------------------------------------------------------- debug shots

// F12: saves the frame just drawn as debug/town-<UTC time>.png and, beside it, a .txt with what was seen
// and a command that draws the same view again (NME_CAMERA, NME_TIME, NME_DEMO, NME_SHOT). Returns the
// line to show on screen.
debug_shot :: proc(
	g: ^eng.Gpu,
	w: ^nw.World,
	scene_path: string,
	eye, forward: [3]f32,
	t: f32,
	free, boxes: bool,
	cpu_ms: f32,
	settings: string,
) -> string {
	os.make_directory("debug")
	now := time.now()
	y, mo, d := time.date(now)
	h, mi, sec := time.clock(now)
	name := fmt.tprintf("debug/town-%04d%02d%02d-%02d%02d%02d", y, int(mo), d, h, mi, sec)
	ok := eng.image_save_png(g, &w.frame, fmt.tprintf("%s.png", name))
	cwd, _ := os.get_working_directory(context.temp_allocator)
	camera := fmt.tprintf(
		"%.3f,%.3f,%.3f,%.4f,%.4f,%.4f",
		eye.x,
		eye.y,
		eye.z,
		forward.x,
		forward.y,
		forward.z,
	)
	size := fmt.tprintf("%dx%d", w.frame.extent.width, w.frame.extent.height)
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintfln(
		&b,
		"NME town debug shot, %04d-%02d-%02d %02d:%02d:%02d UTC",
		y,
		int(mo),
		d,
		h,
		mi,
		sec,
	)
	fmt.sbprintfln(&b, "scene:   %s", scene_path)
	fmt.sbprintfln(&b, "size:    %s", size)
	fmt.sbprintfln(
		&b,
		"camera:  %s, eye %.2f %.2f %.2f, looking %.3f %.3f %.3f",
		"free" if free else "walk",
		eye.x,
		eye.y,
		eye.z,
		forward.x,
		forward.y,
		forward.z,
	)
	fmt.sbprintfln(&b, "time:    %.3f s", t)
	fmt.sbprintfln(&b, "moving boxes: %s", "on" if boxes else "off")
	fmt.sbprintfln(&b, "objects: %d, shapes drawn %d", nw.count(w), w.n_placed)
	fmt.sbprintfln(&b, "frame %.2f ms, GPU %.2f ms", cpu_ms, g.gpu_ms)
	fmt.sbprintfln(&b, "settings (F1 menu): %s", settings)
	fmt.sbprintln(&b, "")
	// the settings that draw it again, as a command for the platform's shell
	vars := make([dynamic][2]string, context.temp_allocator)
	append(
		&vars,
		[2]string{"NME_SCENE", scene_path},
		[2]string{"NME_SIZE", size},
		[2]string{"NME_CAMERA", camera},
	)
	append(&vars, [2]string{"NME_TIME", fmt.tprintf("%.3f", t)})
	if fov := eng.env("NME_FOV"); fov != "" do append(&vars, [2]string{"NME_FOV", fov})
	if boxes do append(&vars, [2]string{"NME_DEMO", "boxes"})
	append(&vars, [2]string{"NME_DAY", "on" if nw.is_day(w) else "off"})
	if w.s.file.moon.to_moon != {} do append(&vars, [2]string{"NME_MOON", "off" if w.moon_off else "on"})
	append(&vars, [2]string{"NME_SHOT", fmt.tprintf("%s-repro.png", name)})
	when ODIN_OS == .Windows {
		fmt.sbprintln(&b, "draw it again (PowerShell):")
		fmt.sbprintf(&b, "cd \"%s\"; ", cwd)
		for v in vars do fmt.sbprintf(&b, "$env:%s=\"%s\"; ", v[0], v[1])
	} else {
		fmt.sbprintln(&b, "draw it again:")
		fmt.sbprintf(&b, "cd '%s' && ", cwd)
		for v in vars do fmt.sbprintf(&b, "%s='%s' ", v[0], v[1])
	}
	fmt.sbprintln(&b, "odin run src/demos/town")
	fmt.sbprintln(&b, "(leave out NME_SHOT to look around from there; the clock stays held)")
	text := strings.to_string(b)
	if err := os.write_entire_file(fmt.tprintf("%s.txt", name), transmute([]byte)text); err != nil do ok = false
	fmt.print(text)
	return fmt.aprintf("Saved %s.png and .txt", name) if ok else strings.clone("Debug shot FAILED")
}

parse_floats :: proc(s: string, n: int) -> (out: [6]f32, ok: bool) {
	parts := strings.split(s, ",", context.temp_allocator)
	if len(parts) != n do return
	for p, i in parts {
		v, vok := strconv.parse_f32(strings.trim_space(p))
		if !vok do return
		out[i] = v
	}
	return out, true
}

// ---------------------------------------------------------------- free camera

MOUSE_TURN :: f32(0.085) // degrees a pixel of the mouse (the user, 2026-12-24; 0.12 before)
PAD_TURN :: [2]f32{120, 80} // degrees/s: a controller's stick held all the way, round and up

// How far one looks round this frame, degrees to the right and up: by the mouse, by a controller
look_moved :: proc(g: ^eng.Gpu, dt: f32) -> [2]f32 {return(
		eng.mouse_moved(g) * [2]f32{MOUSE_TURN, -MOUSE_TURN} +
		eng.pad(g).right * PAD_TURN * min(dt, 0.1) \
	)}

Free_Camera :: struct {
	on:         bool,
	eye:        [3]f32,
	yaw, pitch: f32, // degrees; yaw 0 looks along -z
	auto:       bool, // flying by itself (G)
	fly:        Auto_Flight,
}

// The camera as it stands (the menu open: no keys or mouse for it)
free_hold :: proc(c: ^Free_Camera, eye, forward: [3]f32) -> ([3]f32, [3]f32) {
	if !c.on do return eye, forward
	y, p := math.to_radians(c.yaw), math.to_radians(c.pitch)
	return c.eye, {math.sin(y) * math.cos(p), math.sin(p), -math.cos(y) * math.cos(p)}
}

// The walk's camera until a movement key or the right mouse button is used, then the free one.
free_camera :: proc(
	c: ^Free_Camera,
	g: ^eng.Gpu,
	w: ^nw.World,
	eye, forward: [3]f32,
	dt: f32,
) -> (
	[3]f32,
	[3]f32,
) {
	keys := []i32{glfw.KEY_W, glfw.KEY_A, glfw.KEY_S, glfw.KEY_D, glfw.KEY_Q, glfw.KEY_E}
	looking := eng.mouse_down(g, glfw.MOUSE_BUTTON_RIGHT)
	eng.mouse_capture(g, looking)
	if !c.on {
		used := looking
		for k in keys do used ||= eng.key_down(g, k)
		if !used do return eye, forward
		c.on, c.eye = true, eye // start where the walk is, looking its way
		c.yaw = math.to_degrees(math.atan2(forward.x, -forward.z))
		c.pitch = math.to_degrees(math.asin(clamp(forward.y, -1, 1)))
	}
	if looking {
		m := eng.mouse_moved(g)
		c.yaw += m.x * MOUSE_TURN
		c.pitch = clamp(c.pitch - m.y * MOUSE_TURN, -89, 89)
	}
	y, p := math.to_radians(c.yaw), math.to_radians(c.pitch)
	f := [3]f32{math.sin(y) * math.cos(p), math.sin(p), -math.cos(y) * math.cos(p)}
	right := linalg.normalize(linalg.cross(f, [3]f32{0, 1, 0}))
	move: [3]f32
	if eng.key_down(g, glfw.KEY_W) do move += f
	if eng.key_down(g, glfw.KEY_S) do move -= f
	if eng.key_down(g, glfw.KEY_D) do move += right
	if eng.key_down(g, glfw.KEY_A) do move -= right
	if eng.key_down(g, glfw.KEY_E) do move.y += 1
	if eng.key_down(g, glfw.KEY_Q) do move.y -= 1
	speed: f32 = (FREE_FAST if w.land.on else 16) if eng.key_down(g, glfw.KEY_LEFT_SHIFT) else 4 // metres a second (over a land: there is far to go)
	if move != {} do c.eye += linalg.normalize(move) * speed * min(dt, 0.1)
	c.eye.y = max(c.eye.y, nw.ground_height(w, c.eye.xz) + 0.1)
	return c.eye, f
}

// The flight by itself (2026-12-28, the user: as in the forest's test, but W and S change the height; 50 m/s felt too fast, the take-off a jump).
// Nothing starts or stops at once: speed, climb and the ground's rise and fall each have a speed of their own that eases in
AUTO_SPEED :: f32(25) // m/s, level
AUTO_CLIMB :: f32(10)
AUTO_HIGH :: f32(90) // m: where a flight from the ground goes: up over the trees
FREE_FAST :: f32(50) // Shift's over a land (120 was too fast)

Auto_Flight :: struct {
	flow:         [2]f32, // m/s, level
	base, base_v: f32, // the ground it keeps its height over, softly
	high, high_v: f32, // its height over that
	above:        f32, // the height it goes to
}

auto_ground :: proc(c: ^Free_Camera, w: ^nw.World, way: [2]f32) -> f32 { 	// the highest ground just ahead: less far when low
	most := nw.ground_height(w, c.eye.xz)
	for k in 1 ..= 6 do most = max(most, nw.ground_height(w, c.eye.xz + way * clamp(0.5 * c.fly.high, 5, 50) * f32(k)))
	return most
}

auto_switch :: proc(c: ^Free_Camera, w: ^nw.World, eye, forward: [3]f32) {
	if c.auto {
		c.auto = false
		return
	}
	if !c.on {
		c.on, c.eye = true, eye
		c.yaw = math.to_degrees(math.atan2(forward.x, -forward.z))
		c.pitch = math.to_degrees(math.asin(clamp(forward.y, -1, 1)))
	}
	c.auto = true
	base := nw.ground_height(w, c.eye.xz)
	high := c.eye.y - base
	c.fly = {
		base  = base,
		high  = high,
		above = high if high >= 5 else AUTO_HIGH,
	} // (in the air: the height it has)
}

auto_frame :: proc(c: ^Free_Camera, g: ^eng.Gpu, w: ^nw.World, dt: f32) -> ([3]f32, [3]f32) {
	dt := min(dt, 0.1)
	a := &c.fly
	eng.mouse_capture(g, true)
	m := eng.mouse_moved(g)
	c.yaw += m.x * MOUSE_TURN
	c.pitch = clamp(c.pitch - m.y * MOUSE_TURN, -89, 89)
	y, p := math.to_radians(c.yaw), math.to_radians(c.pitch)
	way, side := [2]f32{math.sin(y), -math.cos(y)}, [2]f32{math.cos(y), math.sin(y)}
	climb, aside: f32
	test := eng.env("NME_AUTO")
	if eng.key_down(g, glfw.KEY_W) || test == "up" do climb += AUTO_CLIMB
	if eng.key_down(g, glfw.KEY_S) || test == "down" do climb -= AUTO_CLIMB
	if eng.key_down(g, glfw.KEY_D) do aside += 1
	if eng.key_down(g, glfw.KEY_A) do aside -= 1

	taken_off := clamp(a.high / min(a.above, 30), 0.1, 1) // (from the ground: up first, then on)
	a.flow +=
		((way + side * aside * 0.5) * AUTO_SPEED * taken_off - a.flow) * (1 - math.exp(-dt / 2.5))
	c.eye.xz += a.flow * dt

	wanted := clamp((a.above - a.high) * 0.4, -AUTO_CLIMB, AUTO_CLIMB) // (0.4 and 0.6 s: it comes to rest without swinging)
	if climb != 0 do wanted = max(climb, (3 - a.high) * 0.4)
	more := (wanted - a.high_v) * (1 - math.exp(-dt / 0.6))
	if climb == 0 && abs(wanted) > abs(a.high_v) do more = clamp(more, -2 * dt, 2 * dt) // (a take-off: 5 s to its full climb; the keys: sooner)
	a.high_v += more
	a.high += a.high_v * dt
	if climb != 0 do a.above = max(a.high + 1.2 * a.high_v, 3) // (where it comes to rest when the key is let go)

	quick :=
		clamp(63 / max(a.high, 1), 0.7, 4) * clamp(linalg.length(a.flow) / AUTO_SPEED, 0.15, 1) // quicker when low
	a.base_v += (quick * quick * (auto_ground(c, w, way) - a.base) - 2 * quick * a.base_v) * dt
	a.base += a.base_v * dt

	c.eye.y = max(a.base + a.high, nw.ground_height(w, c.eye.xz) + 1.5)
	if eng.env("NME_AUTO_LOG") != "" do fmt.eprintfln("AF %.4f %.2f %.2f %.2f", dt, c.eye.y, c.eye.y - nw.ground_height(w, c.eye.xz), linalg.length(a.flow))
	return c.eye, {math.sin(y) * math.cos(p), math.sin(p), -math.cos(y) * math.cos(p)}
}

// ---------------------------------------------------------------- on foot

// E8 (2026-12-24): the world's walker (src/engine/world/walker.odin) with the keys and the mouse
On_Foot :: struct {
	on:     bool,
	wanted: bool, // from the first frame (NME_WALK=on)
	k:      nw.Walker,
}

// From flying to walking, where the camera stands (it falls to the ground), and back (held: the
// menu is open, the camera given is not yet the free one's)
foot_switch :: proc(
	f: ^On_Foot,
	c: ^Free_Camera,
	w: ^nw.World,
	eye, forward: [3]f32,
	held := false,
) {
	f.wanted = false
	f.on = !f.on
	if f.on {
		eye, forward := eye, forward
		if held do eye, forward = free_hold(c, eye, forward)
		nw.walker_place(w, &f.k, eye, forward)
		c.on = false
	} else {
		c^ = {
			on    = true,
			eye   = nw.walker_eye(&f.k),
			yaw   = f.k.yaw,
			pitch = f.k.pitch,
		}
	}
}

// One frame on foot (playing: the keys and the mouse are the walker's; else it only stands or falls)
foot_frame :: proc(
	f: ^On_Foot,
	g: ^eng.Gpu,
	w: ^nw.World,
	dt: f32,
	playing: bool,
) -> (
	eye, forward: [3]f32,
) {
	ahead, right: f32
	run := false
	if eng.env("NME_WALK") == "ahead" do ahead = 1 // (scripts: straight on)
	if playing {
		eng.mouse_capture(g, true)
		m, p := look_moved(g, dt), eng.pad(g)
		f.k.yaw += m.x
		f.k.pitch = clamp(f.k.pitch + m.y, -89, 89)
		ahead, right = ahead + p.left.y, right + p.left.x
		if eng.key_down(g, glfw.KEY_W) do ahead += 1
		if eng.key_down(g, glfw.KEY_S) do ahead -= 1
		if eng.key_down(g, glfw.KEY_D) do right += 1
		if eng.key_down(g, glfw.KEY_A) do right -= 1
		run = eng.key_down(g, glfw.KEY_LEFT_SHIFT) || p.fast > 0.4
		if eng.key_pressed(g, glfw.KEY_C) do f.k.crouch = !f.k.crouch
	}
	nw.walker_move(w, &f.k, ahead, right, run, dt)
	return nw.walker_eye(&f.k), nw.walker_forward(&f.k)
}

// ---------------------------------------------------------------- moving boxes

// E1's test of the world's calls: boxes added on the street around the courtyard, circling and
// bobbing every frame, and one of the file's objects (the ball) rolled along; F3 removes them.
DEMO_BOXES :: 24

Demo :: struct {
	boxes:   [dynamic]nw.Id,
	ball:    nw.Id,
	ball_at: [3]f32,
}

demo_start :: proc(d: ^Demo, w: ^nw.World) {
	materials := []string{"wood", "stone", "plaster", "rubble"}
	for i in 0 ..< DEMO_BOXES {
		size := [3]f32{0.8 + 0.6 * f32(i % 3), 0.8 + 0.5 * f32(i % 4), 0.8 + 0.4 * f32(i % 2)}
		id := nw.box(w, {}, size, materials[i % len(materials)])
		if id == nw.NO_ID do break
		append(&d.boxes, id)
	}
	d.ball = nw.find(w, "ball")
	if d.ball != nw.NO_ID do d.ball_at = nw.position(w, d.ball)
}

demo_frame :: proc(d: ^Demo, w: ^nw.World, t: f32) {
	for id, i in d.boxes {
		a := 2 * math.PI * (f32(i) / f32(len(d.boxes)) + t / 60)
		r: f32 = 22 + 2 * math.sin(f32(i) * 1.7)
		lift := 1.0 + 0.8 * math.sin(t * 1.5 + f32(i))
		nw.move(w, id, {r * math.cos(a), lift, r * math.sin(a)}, math.to_degrees(-a) + 40 * t)
	}
	if d.ball != nw.NO_ID do nw.move(w, d.ball, d.ball_at + {3 * math.sin(t * 0.7), 0, 0})
}

demo_stop :: proc(d: ^Demo, w: ^nw.World) {
	for id in d.boxes do nw.remove(w, id)
	clear(&d.boxes)
	if d.ball != nw.NO_ID do nw.move(w, d.ball, d.ball_at)
}
