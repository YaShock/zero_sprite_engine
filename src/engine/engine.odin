package engine

import "base:intrinsics"
import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

VSync :: enum {
	// On, unless it holds the game below its target FPS (e.g. fps = 144 on a 60 Hz monitor);
	// then frames are paced by the engine's own limiter instead. Off when fps is 0.
	Auto,
	On, // never faster than the monitor's refresh rate
	Off,
}

// Which GPU to draw with when there are several that can (a laptop's integrated and
// dedicated ones, say): ranked by kind, see InitOptions.gpu. ZSE_GPU overrides it.
GpuPreference :: enum {
	High_Performance, // a dedicated GPU first, then an integrated one
	Low_Power, // an integrated GPU first, then a dedicated one: enough for light games
}

InitOptions :: struct {
	width, height:      i32, // virtual resolution; the window letterboxes it at any size
	fullscreen:         bool, // start filling a whole monitor (fill_monitor; ZSE_MONITOR: which)
	fps:                i32, // target frame rate; 0 = unlimited
	vsync:              VSync,
	title:              string,
	num_layers:         int,
	bg_color:           Color, // letterbox bars
	show_fps:           bool,
	resizable:          bool,
	match_window:       bool, // virtual resolution follows the window at 1:1 (for tools)
	// Don't remember compiled shaders across runs (see shader_manifest.odin); for tools that
	// compile many throwaway shaders.
	no_shader_manifest: bool,
	// Constants in looks become literals in their shaders (see vfx.compile): faster shaders,
	// but looks that differ only in a constant compile apart. For games whose looks don't
	// differ that way between many entities.
	bake_constants:     bool,
	// The GPU to prefer. On Windows the engine takes the first GPU in the order Windows gives,
	// which follows the user's graphics setting for the program and the drivers' profiles,
	// unless gpu_over_os is set; elsewhere it ranks the GPUs by this.
	gpu:                GpuPreference,
	gpu_over_os:        bool, // on Windows too, rank by `gpu` instead of Windows' order
	// For code that records its own Vulkan commands on the engine's device (vulkan.odin): what
	// it needs of the GPU
	device:             DeviceHooks,
}

@(private)
Viewport :: struct {
	scale:  f32,
	offset: Vector2,
}

@(private)
Engine :: struct {
	width, height:  f32,
	bg_color:       Color,
	show_fps:       bool,
	time:           f64, // scene time, advances with time_scale
	frame_dt:       f32, // this frame's step of scene time
	frame_seconds:  f32, // the same before time_scale
	time_scale:     f32,
	frame_budget:   f64, // seconds per frame at the target FPS; 0 = unlimited
	vsync:          VSync,
	vsync_on:       bool, // whether the swap currently waits for the monitor
	pacing:         Pacing,
	shake:          f32,
	viewport:       Viewport,
	match_window:   bool,
	overlay:        proc(),
	frame:          int, // frames rendered so far
	px_factor:      f32, // target pixels per screen pixel: > 1 while drawing an out-of-focus layer's image
	bake_constants: bool, // see InitOptions
	quitting:       bool, // quit() was called: run() ends after this frame
	fixed_dt:       f32, // every frame advances this many seconds (ZSE_FIXED_DT: repeatable frames for comparing builds; set_fixed_step); 0 = real time
	shot_at:        f64, // ZSE_SHOT: scene time at which to save a screenshot and quit; 0 = none
	shot_frames:    int, // ZSE_SHOT_FRAMES: or after how many frames; 0 = none
	shot_file:      string, // where (ZSE_SHOT_FILE, default <title>.png)
	cameras:        [MAX_CAMERAS]Camera3D, // 3D cameras for ray-casting looks (camera3d.odin)
	previous:       [MAX_CAMERAS * 4][4]f32, // the cameras' values as the last frame drew them (camera_uniforms), for vfx.previous_screen
	previous_set:   bool, // `previous` holds a frame's (false in the first frame)
	jitter:         Vector2, // this frame's sub-pixel offset of the 3D cameras (virtual units), under a temporal layer (set_layer_temporal)
	last_jitter:    Vector2, // the last frame's
	hard_edges:     bool, // the depth layers being drawn are below a temporal layer: their vfx.depth looks have hard edges
	lights_3d:      [MAX_LIGHTS_3D]Light3D, // 3D lights for looks that read vfx.lights_3d (lights.odin)
}

// Frame timing gathered while VSync.Auto decides whether vsync holds the game back.
@(private)
Pacing :: struct {
	frames:          int,
	frame_seconds:   f64,
	present_seconds: f64,
	decided:         bool,
}

@(private)
engine: Engine

init_context :: proc(options: InitOptions) {
	init := with_settings(options)
	engine = Engine {
		width          = f32(options.width),
		height         = f32(options.height),
		bg_color       = init.bg_color,
		show_fps       = init.show_fps,
		time_scale     = 1,
		px_factor      = 1,
		match_window   = init.match_window,
		bake_constants = init.bake_constants,
	}
	init_scene(init.num_layers)
	init_lighting()

	engine.frame_budget = 1 / f64(init.fps) if init.fps > 0 else 0
	engine.vsync = init.vsync
	engine.vsync_on = init.vsync == .On || (init.vsync == .Auto && init.fps > 0)
	gfx_open_window(init)
	if init.fullscreen {
		// Waited for, so that what the program makes next is made for the size it fills
		fill_monitor(monitor_setting(), wait = true)
	}
	load_input_script()
	init_profiler(init.title)
	if !init.no_shader_manifest {
		load_shader_manifest(init.title)
	}
	if s, ok := strconv.parse_f32(os.get_env("ZSE_FIXED_DT", context.temp_allocator));
	   ok && s > 0 {
		engine.fixed_dt = s
	}
	engine.shot_at = strconv.parse_f64(env("ZSE_SHOT")) or_else 0
	engine.shot_frames = strconv.parse_int(env("ZSE_SHOT_FRAMES")) or_else 0
	if engine.shot_at > 0 || engine.shot_frames > 0 {
		engine.shot_file = strings.clone(os.get_env("ZSE_SHOT_FILE", context.temp_allocator))
		if engine.shot_file == "" {
			title, _ := strings.replace_all(init.title, " ", "_", context.temp_allocator)
			engine.shot_file = strings.concatenate({title, ".png"})
		}
	}
	update_viewport()
}

// Sets a procedure that draws after the scene each frame, in virtual coordinates (tool UIs,
// debug drawing). Pass nil to remove it.
set_overlay :: proc(overlay: proc()) {
	engine.overlay = overlay
}

// Scene time in seconds, as seen by shaders through time().
time :: proc() -> f32 {
	return f32(engine.time)
}

// Ends run() after the current frame, as closing the window does.
quit :: proc() {
	engine.quitting = true
}

// Whether the game should play itself: during benchmarks (ZSE_PROFILE_SECONDS), so that they
// measure the game being played rather than its title or serve screen, or when asked to
// (ZSE_AUTOPLAY=on, to watch it). Games then also take a fixed seed, so that every run plays
// the same level. ZSE_AUTOPLAY=off turns it off in benchmarks too, to compare with versions
// that had no autoplay.
autoplay :: proc() -> bool {
	switch os.get_env("ZSE_AUTOPLAY", context.temp_allocator) {
	case "on":
		return true
	case "off":
		return false
	}
	return os.get_env("ZSE_PROFILE_SECONDS", context.temp_allocator) != ""
}

// Makes the window cover a whole monitor without decorations (borderless windowed): the
// monitor at `monitor` in the list (monitor_name etc.), or with -1 the one the window is on.
// On Wayland, applications can't see or set where their window is, so "the one it's on" is
// taken to be monitor 0: games should let the player choose (find_monitor). The window takes its
// new size a moment later; `wait` waits for it (up to half a second), for programs that then make
// images of the window's size.
fill_monitor :: proc(monitor := -1, wait := false) {
	if monitor < 0 || monitor >= monitor_count() {
		toggle_borderless()
	} else {
		vk_fill_monitor(monitor)
	}
	if wait {
		vk_wait_for_size(monitor_size(max(monitor, 0)))
	}
}

// The index of a monitor for fill_monitor, from its number in the list or its name
// ("HDMI-A-1"); -1 if there is none such.
find_monitor :: proc(number_or_name: string) -> int {
	count := monitor_count()
	if i, ok := strconv.parse_int(number_or_name); ok {
		return i if i >= 0 && i < count else -1
	}
	for i in 0 ..< count {
		if monitor_name(i) == number_or_name {
			return i
		}
	}
	return -1
}

// Scales how fast scene time (shader animation, lifetimes) advances; 0 freezes the scene.
set_time_scale :: proc(scale: f32) {
	engine.time_scale = scale
}

// Makes every frame advance scene time by `seconds` (times set_time_scale), however long it
// takes, as ZSE_FIXED_DT does; 0 goes back to real time. For films, whose frames are that far
// apart when they are played.
set_fixed_step :: proc(seconds: f32) {
	engine.fixed_dt = seconds
	skip_time()
}

// The step set_fixed_step or ZSE_FIXED_DT set; 0 in real time
fixed_step :: proc() -> f32 {
	return engine.fixed_dt
}

// Leaves out of scene time what has passed since the last frame: call it after something long
// (a level loaded), so that the scene goes on from where it was instead of leaping ahead
skip_time :: proc() {
	vk_skip_frame_time()
}

screen_size :: proc() -> Vector2 {
	return {engine.width, engine.height}
}

// Mouse position in virtual coordinates.
mouse_position :: proc() -> Vector2 {
	return (window_mouse_position() - engine.viewport.offset) / engine.viewport.scale
}

// Kicks the camera; the shake decays on its own.
add_shake :: proc(strength: f32) {
	engine.shake = max(engine.shake, strength)
}

@(private)
update_viewport :: proc() {
	win := gfx_screen_size()
	if engine.match_window {
		engine.width, engine.height = win.x, win.y
	}
	scale := min(win.x / engine.width, win.y / engine.height)
	engine.viewport = {
		scale  = scale,
		offset = (win - Vector2{engine.width, engine.height} * scale) * 0.5,
	}
}

// Limits drawing to the letterboxed virtual screen
@(private)
viewport_scissor :: proc() {
	vp := engine.viewport
	gfx_begin_scissor(
		i32(vp.offset.x),
		i32(vp.offset.y),
		i32(engine.width * vp.scale),
		i32(engine.height * vp.scale),
	)
}

// Switches vsync on or off at runtime. Auto starts with vsync on and turns it off if it keeps
// the game below its target FPS.
set_vsync :: proc(mode: VSync) {
	engine.vsync = mode
	engine.pacing = {}
	apply_vsync(mode == .On || (mode == .Auto && engine.frame_budget > 0))
}

@(private)
apply_vsync :: proc(on: bool) {
	engine.vsync_on = on
	vk_set_vsync(on)
}

// For VSync.Auto: after the frame rate settles, turns vsync off if frames run slower than the
// target while most of their time is spent waiting in the swap, i.e. the monitor's refresh
// rate is below the target. Monitor refresh rates can't be queried reliably (Wayland doesn't
// say which monitor a window is on), so this measures instead.
@(private)
check_vsync :: proc(frame_seconds, present_seconds: f64) {
	WARMUP :: 30
	SAMPLE :: 60
	pacing := &engine.pacing
	if engine.vsync != .Auto || !engine.vsync_on || pacing.decided || engine.frame_budget <= 0 {
		return
	}
	pacing.frames += 1
	if pacing.frames <= WARMUP {
		return
	}
	pacing.frame_seconds += frame_seconds
	pacing.present_seconds += present_seconds
	if pacing.frames < WARMUP + SAMPLE {
		return
	}
	pacing.decided = true
	frame := pacing.frame_seconds / SAMPLE
	present := pacing.present_seconds / SAMPLE
	if frame > engine.frame_budget * 1.1 && present > 0.5 * frame {
		apply_vsync(false)
	}
}

// Sleeps through all but the last millisecond and spins through that, for pacing accurate to
// well under a millisecond without burning a core (time.accurate_sleep spins up to ~5 ms).
@(private)
precise_sleep :: proc(d: time.Duration) {
	start := time.tick_now()
	if d > 2 * time.Millisecond {
		time.sleep(d - time.Millisecond)
	}
	for time.tick_since(start) < d {
		intrinsics.cpu_relax()
	}
}

// Sleeps off the rest of the frame budget when vsync doesn't already pace frames at or below
// the target. Without vsync it spins only for the last moment, for accurate pacing.
@(private)
limit_frame_rate :: proc() -> (frame_seconds: f64) {
	@(static) frame_start: time.Tick
	if frame_start != {} {
		elapsed := time.duration_seconds(time.tick_diff(frame_start, time.tick_now()))
		if remaining := engine.frame_budget - elapsed;
		   engine.frame_budget > 0 && remaining > 0.0005 {
			wait := time.Duration(remaining * f64(time.Second))
			if engine.vsync_on {
				time.sleep(wait)
			} else {
				precise_sleep(wait)
			}
		}
		frame_seconds = time.duration_seconds(time.tick_diff(frame_start, time.tick_now()))
	}
	frame_start = time.tick_now()
	return
}

run :: proc(on_update: proc(delta_time: f32)) {
	// Count allocations per frame for the profiler.
	profiler.heap.backing = context.allocator
	profiler.temp.backing = context.temp_allocator
	context.allocator = counting_allocator(&profiler.heap)
	context.temp_allocator = counting_allocator(&profiler.temp)

	for {
		dt := begin_frame() or_break
		profile_begin("update")
		on_update(dt)
		profile_end()
		end_frame()
		free_all(context.temp_allocator)
	}
	close_context()
}

// One frame of run, for programs that keep their own loop (the 3D world's demos): begin_frame
// starts it and returns the time step, or false once the window is closing, quit was called
// or a benchmark is over (then close_context); the program updates and records its own work,
// and end_frame draws the layers and shows the frame. run also counts allocations for the
// profiler and frees the temporary allocator after each frame, which these leave to the program.
begin_frame :: proc() -> (delta_time: f32, ok: bool) {
	if gfx_window_should_close() || engine.quitting || profiler_should_quit() {
		return 0, false
	}
	pace_film()
	engine.frame += 1
	profiler_begin_frame()
	// Raylib times the first frame from InitWindow, so the second frame's delta would be the
	// whole startup (seconds with shaders to compile) and the scene would leap ahead at once
	frame_time := gfx_frame_time() if engine.frame > 2 else 0
	engine.frame_seconds = engine.fixed_dt if engine.fixed_dt > 0 else frame_time
	dt := engine.frame_seconds * engine.time_scale
	engine.time += f64(dt)
	engine.frame_dt = dt
	update_viewport()
	hide_text_grids()
	return dt, true
}

// Draws the frame begun by begin_frame and shows it (see begin_frame)
end_frame :: proc() {
	keep_sound(engine.frame_seconds)
	vp := engine.viewport
	jitter: Vector2
	if engine.shake > 0.01 {
		jitter = {rand.float32_range(-1, 1), rand.float32_range(-1, 1)} * engine.shake
		engine.shake *= math.pow(0.002, engine.frame_dt) // falls to 0.2% after one second
	}
	camera := Camera2D {
		offset = vp.offset + jitter * vp.scale,
		zoom   = vp.scale,
	}

	profile_begin("render")
	engine.jitter = temporal_jitter(engine.frame, vp.scale) if scene.temporal >= 0 else {}
	place_3d_entities()
	// The frame's first GPU work: where some drivers wait for the display (see FLUSH_ZONE)
	profile_begin(OFFSCREEN_ZONE)
	refresh_caches()
	render_layer_images(camera)
	profile_end()
	gfx_begin_drawing()
	gfx_clear(engine.bg_color)
	viewport_scissor()
	gfx_begin_mode2d(camera)
	render_entities(camera)
	if engine.overlay != nil {
		engine.overlay()
	}
	// Some drivers (e.g. NVIDIA on Windows) return from the buffer swap at once and block
	// here instead, where raylib hands over its batched drawing, until the display is
	// ready for another frame; that wait is timed apart from the work.
	profile_begin(FLUSH_ZONE)
	gfx_end_mode2d()
	gfx_end_scissor()
	gfx_flush()
	profile_end()
	if engine.show_fps {
		gfx_draw_text_simple(
			fmt.tprintf("%d FPS", int(math.round(1 / max(gfx_frame_time(), 1e-6)))),
			10,
			10,
			20,
			{0, 228, 48, 255},
		)
	}
	// ZSE_SHOT, ZSE_SHOT_FRAMES: the frame without the profiler's overlay; with ZSE_FIXED_DT the
	// same frame in every build and backend, for comparing them
	if engine.shot_at > 0 && engine.time >= engine.shot_at ||
	   engine.shot_frames > 0 && engine.frame >= engine.shot_frames {
		save_screenshot(engine.shot_file)
		engine.shot_at, engine.shot_frames, engine.quitting = 0, 0, true
	}
	gpu_end_frame()
	profile_end()
	// For looks that reproject what the next frame draws onto this one (vfx.previous_screen)
	engine.previous, engine.previous_set = camera_uniforms(), true
	engine.last_jitter = engine.jitter
	// Timed apart, so that `render` is the game's drawing only (left out of the verdict)
	if profiler.overlay {
		profile_begin(OVERLAY_ZONE)
		draw_profiler_overlay()
		profile_end()
	}

	// Swapping waits for vsync / the target frame rate, so this is mostly idle time.
	profile_begin("present")
	present_start := time.tick_now()
	gfx_end_drawing()
	present_seconds := time.duration_seconds(time.tick_diff(present_start, time.tick_now()))
	profile_end()

	profile_begin("cleanup")
	remove_expired_entities()
	profile_end()
	check_vsync(limit_frame_rate(), present_seconds)
}

// Ends the sound and a film being made, writes the profiler's report (if asked for) and the
// shader manifest, and closes the window and the device: after run, or after the last end_frame
close_context :: proc() {
	close_sound()
	if film.on {
		fmt.println(stop_film())
	}
	finish_film()
	if profiler.report_on_exit {
		write_report()
	}
	write_shader_manifest()
	clear_scene()
	unload_materials()
	unload_shader_manifest()
	gfx_close_window()
}
