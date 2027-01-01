package main

// Entity editor: write a look script on the left, see it rendered live on the right, and
// tweak its params with sliders. Params declared with `animate` swing between their bounds.
// A look that reads the camera (camera_origin, camera_dir, camera_pixel) is seen through an
// orbit camera around the origin: drag in the preview to turn it, ctrl+wheel to move it
// nearer or farther, right-click to put it back.
//
//     odin run src/tools/editor                  open the editor (on the first preset)
//     odin run src/tools/editor -- FILE.look     open the editor on a look script
//     odin run src/tools/editor -- assets/surfaces/planks.json
//                                                open it on a face surface of the shared library,
//                                                shown on a box as the 3D world draws it (surface.odin)
//     odin run src/tools/editor -- --check       compile the look library, every preset and the
//                                                3D world's shaders and the face surfaces' looks,
//                                                and exit (non-zero on errors)

import eng "../../engine"
import fx "../../engine/vfx"
import world "../../engine/world/gpu"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:time"

PRESET_DIR :: #directory + "/presets"
RECOMPILE_DELAY :: 0.25 // seconds without typing before the script is recompiled
// The orbit camera of 3D looks: its field of view (degrees, over the look's height) and where
// it starts, in meters from the origin (looking along +z from in front)
PREVIEW_FOV :: 58
PREVIEW_DISTANCE :: 3.2

TOOLBAR_H :: 48
SIDEBAR_W :: 170
STATUS_H :: 56

View :: enum {
	Params,
	Reference,
	Glsl,
}

ParamState :: struct {
	spec:    fx.ScriptParam, // name owned
	value:   [4]f32,
	playing: bool, // animated params can be held still to tweak them
	json:    bool, // a number of a surface file (surface.odin), not a param of the look
}

App :: struct {
	editor:       TextEditor,
	path:         string, // owned
	modified:     bool,
	surface:      bool, // a surface file (surface.odin) instead of a look script
	surface_key:  [3]int, // the surface look's kind, kind under it and number of values
	presets:      [dynamic]string, // owned paths
	pending_open: int, // preset clicked while there were unsaved changes
	// Current look
	material:     eng.Material,
	has_look:     bool,
	look_size:    [2]f32,
	pad:          f32,
	lifetime:     f32,
	params:       [dynamic]ParamState,
	nodes:        int,
	compile_ms:   f64,
	glsl:         string, // owned: generated source, or the driver's error log
	// Errors from the last compile; the previous look stays on screen meanwhile
	error:        string, // owned
	error_line:   int,
	// Editing and preview state
	dirty:        bool,
	idle:         f32,
	spawn_time:   f32,
	paused:       bool,
	zoom:         f32,
	// The orbit camera, for looks that read the camera (is_3d): around y and up (radians),
	// and the distance from the origin
	is_3d:        bool,
	orbit:        [2]f32,
	distance:     f32,
	dragging:     bool,
	drag_from:    eng.Vector2,
	view:         View,
	scroll:       f32,
	status:       string, // owned
	status_time:  f64,
}

app: App

main :: proc() {
	check := slice.contains(os.args, "--check")
	eng.init_context(
		eng.InitOptions {
			width              = 1600,
			height             = 900,
			fps                = 60,
			title              = "VFX Editor",
			gpu                = .Low_Power, // light enough for an integrated GPU
			num_layers         = 1,
			bg_color           = BACKGROUND,
			resizable          = true,
			match_window       = true,
			no_shader_manifest = true,
		},
	)
	app.zoom = 1
	app.distance = PREVIEW_DISTANCE
	app.pending_open = -1
	load_preset_list()
	if check {
		os.exit(0 if check_presets() else 1)
	}
	file := ""
	for arg in os.args[1:] {
		if !strings.has_prefix(arg, "--") {
			file = arg
		}
	}
	if file != "" {
		open_file(file)
	} else if len(app.presets) > 0 {
		open_file(app.presets[0])
	} else {
		new_file()
	}
	eng.set_overlay(draw)
	eng.run(update)
}

load_preset_list :: proc() {
	entries, err := os.read_directory_by_path(PRESET_DIR, -1, context.temp_allocator)
	if err != nil {
		fmt.eprintln("editor: can't read", PRESET_DIR, err)
		return
	}
	for p in app.presets {
		delete(p)
	}
	clear(&app.presets)
	for entry in entries {
		if strings.has_suffix(entry.name, ".look") {
			append(&app.presets, strings.clone(entry.fullpath))
		}
	}
	slice.sort(app.presets[:])
}

// Checks the shared GLSL library, then compiles every preset and the 3D world's shaders,
// printing errors; true if all of them compile.
check_presets :: proc() -> bool {
	if ok, log := eng.check_glsl_library(); !ok {
		fmt.eprintf("FAIL glsl library (src/engine/vfx/glsl)\n%s\n", log)
		return false
	}
	fmt.println("ok   glsl library")
	all_ok := check_world_shaders()
	if !check_world_looks() do all_ok = false
	if !check_surfaces() do all_ok = false
	for path in app.presets {
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil {
			fmt.eprintln("FAIL", path, err)
			all_ok = false
			continue
		}
		script, script_err, parsed := fx.parse_script(string(data))
		if !parsed {
			fmt.eprintf(
				"FAIL %s:%d:%d: %s\n",
				filepath.base(path),
				script_err.line,
				script_err.col,
				script_err.message,
			)
			all_ok = false
			continue
		}
		m, glsl_err, compiled := eng.try_make_material(script.look, filepath.base(path))
		if !compiled {
			fmt.eprintf("FAIL %s: generated GLSL rejected\n%s\n", filepath.base(path), glsl_err)
			all_ok = false
			continue
		}
		fmt.printf(
			"ok   %-16s % 3d calls  % 2d params\n",
			filepath.base(path),
			script.nodes,
			len(script.params),
		)
		eng.delete_material(m)
	}
	return all_ok
}

// The world's looks (assets/looks): each compiled for the world (fx.world_function), the
// materials all into the 3D world's scene_faces_look and the shapes (a distance of point3) all
// into the shaders that meet shapes (WORLD_SHAPE_SHADERS: the march, the camera's hits and the
// shape maps' shadows, the bricks, GI, the raster outline), as a scene wearing them all would have them
WORLD_LOOKS :: "assets/looks"
WORLD_SHAPE_SHADERS :: [?]string {
	"scene_march.spv",
	"scene_resolve.spv",
	"scene_faces_near.spv",
	"brick_fill.spv",
	"gi_gather.spv",
	"outline.frag.spv",
}
check_world_looks :: proc() -> bool {
	entries, err := os.read_all_directory_by_path(WORLD_LOOKS, context.temp_allocator)
	if err != nil {
		fmt.eprintln("FAIL", WORLD_LOOKS, err)
		return false
	}
	looks, shapes: [dynamic]fx.WorldFunction
	look_names, shape_names: [dynamic]string
	looks.allocator, shapes.allocator = context.temp_allocator, context.temp_allocator
	look_names.allocator, shape_names.allocator = context.temp_allocator, context.temp_allocator
	ok := true
	for e in entries {
		if filepath.ext(e.name) != ".look" do continue
		data, rerr := os.read_entire_file(e.fullpath, context.temp_allocator)
		if rerr != nil {
			fmt.eprintln("FAIL", e.fullpath, rerr)
			ok = false
			continue
		}
		script, script_err, parsed := fx.parse_script(string(data))
		if !parsed {
			fmt.eprintf(
				"FAIL %s:%d:%d: %s\n",
				e.name,
				script_err.line,
				script_err.col,
				script_err.message,
			)
			ok = false
			continue
		}
		shape := fx.is_shape_look(script.look)
		look := fx.world_function(
			script.look,
			script.size,
			shape,
			allocator = context.temp_allocator,
		)
		if look.error != "" {
			fmt.eprintf(
				"FAIL %s: not a world %s: %s\n",
				e.name,
				"shape" if shape else "material",
				look.error,
			)
			ok = false
			continue
		}
		append(&shapes if shape else &looks, look)
		append(&shape_names if shape else &look_names, e.name)
	}
	if len(looks) > 0 {
		start := time.now()
		folder := world.generated_folder(
			"looks.slang",
			fx.world_source(looks[:], "vfx_materials", "materials", context.temp_allocator),
		)
		if log := world.check_shader("scene_faces_look.spv", folder); log != "" {
			fmt.eprintf("FAIL world looks (%s)\n%s", WORLD_LOOKS, log)
			ok = false
		} else {
			fmt.printfln(
				"ok   world looks      %s in scene_faces_look (%.1f s)",
				strings.join(look_names[:], ", ", context.temp_allocator),
				time.duration_seconds(time.since(start)),
			)
		}
	}
	if len(shapes) > 0 {
		start := time.now()
		folder := world.generated_folder(
			"shapes.slang",
			fx.world_source(shapes[:], "vfx_shapes", "planes", context.temp_allocator),
		)
		shaders := WORLD_SHAPE_SHADERS
		failed := false
		for f in shaders {
			if log := world.check_shader(f, "", folder); log != "" {
				fmt.eprintf("FAIL world shapes (%s)\n%s", WORLD_LOOKS, log)
				failed = true
			}
		}
		if failed do ok = false
		else {
			fmt.printfln("ok   world shapes     %s in %s (%.1f s)", strings.join(shape_names[:], ", ", context.temp_allocator), strings.join(shaders[:], ", ", context.temp_allocator), time.duration_seconds(time.since(start)))
		}
	}
	return ok
}

// Compiles every shader of the 3D world (src/engine/world/shaders, Slang), as the world's programs do,
// without keeping them
check_world_shaders :: proc() -> bool {
	start := time.now()
	count, failures := world.check_shaders()
	if failures != "" {
		fmt.eprintf("FAIL world shaders (src/engine/world/shaders)\n%s", failures)
		return false
	}
	fmt.printfln(
		"ok   world shaders    %d in %.1f s",
		count,
		time.duration_seconds(time.since(start)),
	)
	return true
}

set_owned :: proc(field: ^string, value: string) {
	delete(field^)
	field^ = strings.clone(value)
}

show_status :: proc(text: string) {
	set_owned(&app.status, text)
	app.status_time = eng.get_time()
}

open_file :: proc(path: string) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		show_status(fmt.tprintf("can't open %s: %v", path, err))
		return
	}
	editor_set_text(&app.editor, string(data))
	set_owned(&app.path, path)
	app.modified = false
	app.surface, app.surface_key = is_surface_file(path), {}
	app.pending_open = -1
	app.zoom = 1
	reset_orbit()
	recompile()
	restart()
}

new_file :: proc() {
	n := 1
	for {
		path := fmt.tprintf("%s/untitled_%d.look", PRESET_DIR, n)
		if !os.exists(path) {
			set_owned(&app.path, path)
			break
		}
		n += 1
	}
	editor_set_text(
		&app.editor,
		"// A new look\nsize 160 160\nparam radius = 50 in [10, 80] animate 3\n\nlet d = sd_circle(coord, radius)\nstack(mask(#ff8a3c, glow(d, 16)), mask(#fff3c4, fill(d)))\n",
	)
	app.modified = true
	app.surface = false
	recompile()
	restart()
}

save_file :: proc() {
	if err := os.write_entire_file(app.path, transmute([]byte)editor_text(&app.editor));
	   err != nil {
		show_status(fmt.tprintf("can't save %s: %v", app.path, err))
		return
	}
	app.modified = false
	load_preset_list()
	show_status(fmt.tprintf("saved %s", filepath.base(app.path)))
}

// The orbit camera where it starts: in front of a look, at three quarters above a surface's box
// (its sun's side), so three faces show
reset_orbit :: proc() {
	app.orbit, app.distance = {}, PREVIEW_DISTANCE
	if app.surface do app.orbit, app.distance = SURFACE_ORBIT, SURFACE_DISTANCE
}

// Restarts age() for one-shot effects.
restart :: proc() {
	app.spawn_time = eng.time()
}

// Parses and compiles the script. On failure the previous look stays and the error is shown.
recompile :: proc() {
	app.dirty = false
	if app.surface {
		surface_recompile()
		return
	}
	script, err, ok := fx.parse_script(editor_text(&app.editor))
	if !ok {
		set_owned(&app.error, err.message)
		app.error_line = err.line
		return
	}
	start := time.tick_now()
	m, glsl_err, compiled := eng.try_make_material(script.look, "editor")
	app.compile_ms = time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
	if !compiled {
		set_owned(&app.error, "the driver rejected the generated GLSL (see the GLSL tab)")
		set_owned(&app.glsl, glsl_err)
		app.error_line = 0
		return
	}
	set_owned(&app.error, "")
	app.error_line = 0
	if app.has_look {
		eng.delete_material(app.material)
	}
	app.material, app.has_look = m, true
	app.look_size, app.pad, app.lifetime = script.size, script.pad, script.lifetime
	app.nodes = len(script.params) + script.nodes
	set_owned(&app.glsl, eng.material_source(m))
	app.is_3d = strings.contains(app.glsl, "u_cameras")

	// Keep slider positions for params that didn't change in the script.
	next := make([dynamic]ParamState)
	for sp in script.params {
		state := ParamState {
			spec    = sp,
			value   = sp.default,
			playing = sp.animate > 0,
		}
		for old in app.params {
			s := old.spec
			if s.name == sp.name &&
			   s.type == sp.type &&
			   s.default == sp.default &&
			   s.min == sp.min &&
			   s.max == sp.max &&
			   s.animate == sp.animate {
				state.value, state.playing = old.value, old.playing
			}
		}
		state.spec.name = strings.clone(sp.name)
		append(&next, state)
	}
	for old in app.params {
		delete(old.spec.name)
	}
	delete(app.params)
	app.params = next
	apply_params()
}

apply_params :: proc() {
	for p in app.params {
		if p.json do continue
		eng.set_material_param(&app.material, p.spec.name, p.value)
	}
}

// Animated params swing between their bounds (every component of a vector the same way).
animate_params :: proc() {
	seconds := f64(eng.time())
	for &p in app.params {
		if !p.playing || p.spec.animate <= 0 {
			continue
		}
		k := fx.animation_phase(p.spec, seconds)
		for i in 0 ..< 4 {
			p.value[i] = p.spec.min + (p.spec.max - p.spec.min) * k
		}
		if p.spec.type == .Vec4 {
			p.value[3] = 1
		}
	}
}

update :: proc(dt: f32) {
	ctrl := eng.key_down(.LEFT_CONTROL) || eng.key_down(.RIGHT_CONTROL)
	if ctrl && eng.key_pressed(.S) {
		save_file()
	}
	if ctrl && eng.key_pressed(.R) {
		restart()
	}
	if ctrl && eng.key_pressed(.N) {
		new_file()
	}
	if ctrl && eng.key_pressed(.P) {
		app.paused = !app.paused
	}
	if eng.key_pressed(.F1) {
		app.view = .Params if app.view == .Reference else .Reference
		app.scroll = 0
	}
	if eng.key_pressed(.F2) {
		app.view = .Params if app.view == .Glsl else .Glsl
		app.scroll = 0
	}
	eng.set_time_scale(0 if app.paused else 1)

	app.idle += eng.frame_time()
	if app.dirty && (app.idle > RECOMPILE_DELAY || (ctrl && eng.key_pressed(.ENTER))) {
		recompile()
	}
	if app.has_look {
		if app.lifetime > 0 && eng.time() - app.spawn_time > app.lifetime {
			restart()
		}
		animate_params()
		apply_params()
	}
	set_preview_camera()
}

// The orbit camera in slot 0, which the preview draws with: looking at the origin from
// `distance` away, centered on the look (the preview's world origin) and seeing PREVIEW_FOV
// degrees over its height
set_preview_camera :: proc() {
	yaw, pitch := app.orbit.x, app.orbit.y
	pos :=
		app.distance *
		eng.Vec3 {
				math.cos(pitch) * math.sin(yaw),
				math.sin(pitch),
				-math.cos(pitch) * math.cos(yaw),
			}
	c := eng.camera_looking(pos, {0, 0, 0}, PREVIEW_FOV)
	c.center = {0, 0}
	c.focal = max(app.look_size.y, 1) / 2 / math.tan(f32(PREVIEW_FOV * math.RAD_PER_DEG / 2))
	eng.set_camera(0, c)
}

// ---------------------------------------------------------------------------------------
// Layout and drawing (immediate mode: widgets draw and report clicks)

draw :: proc() {
	w, h := eng.screen_size().x, eng.screen_size().y
	body_h := h - TOOLBAR_H - STATUS_H
	code_w := (w - SIDEBAR_W) * 0.52
	right_x := SIDEBAR_W + code_w
	right_w := w - right_x
	preview_h := body_h * 0.6

	draw_toolbar({0, 0, w, TOOLBAR_H})
	draw_sidebar({0, TOOLBAR_H, SIDEBAR_W, body_h})
	if text_editor(&app.editor, {SIDEBAR_W, TOOLBAR_H, code_w, body_h}, app.error_line) {
		app.dirty, app.idle, app.modified = true, 0, true
	}
	draw_preview({right_x, TOOLBAR_H, right_w, preview_h})
	lower := eng.Rectangle{right_x, TOOLBAR_H + preview_h, right_w, body_h - preview_h}
	switch app.view {
	case .Params:
		draw_params(lower)
	case .Reference:
		draw_reference(lower)
	case .Glsl:
		draw_glsl(lower)
	}
	draw_status({0, h - STATUS_H, w, STATUS_H})
}

draw_toolbar :: proc(r: eng.Rectangle) {
	panel(r)
	name := filepath.base(app.path)
	label_clipped(
		fmt.tprintf("%s%s", name, " *" if app.modified else ""),
		12,
		r.y + 14,
		SIDEBAR_W - 16,
		ACCENT,
	)
	x := f32(SIDEBAR_W) + 10
	y := r.y + 8
	bw: f32 = 86
	if button({x, y, bw, 32}, "New") {
		new_file()
	}
	x += bw + 8
	if button({x, y, bw, 32}, "Save") {
		save_file()
	}
	x += bw + 8
	if button({x, y, bw, 32}, "Restart") {
		restart()
	}
	x += bw + 8
	if button({x, y, bw, 32}, "Play" if app.paused else "Pause", app.paused) {
		app.paused = !app.paused
	}
	x += bw + 20
	tabs := [View]string {
		.Params    = "Params",
		.Reference = "Reference",
		.Glsl      = "GLSL",
	}
	for v in View {
		tw := text_width(tabs[v]) + 28
		if button({x, y, tw, 32}, tabs[v], app.view == v) {
			app.view = v
			app.scroll = 0
		}
		x += tw + 8
	}
}

draw_sidebar :: proc(r: eng.Rectangle) {
	panel(r)
	label("PRESETS", r.x + 12, r.y + 12, DIM)
	y := r.y + 44
	for path, i in app.presets {
		name := strings.trim_suffix(filepath.base(path), ".look")
		if list_item({r.x + 4, y, r.width - 8, LINE + 6}, name, path == app.path) &&
		   path != app.path {
			if app.modified && app.pending_open != i {
				app.pending_open = i
				show_status("unsaved changes: click the preset again to discard them")
			} else {
				open_file(path)
			}
		}
		y += LINE + 8
	}
}

draw_preview :: proc(r: eng.Rectangle) {
	// Checkerboard backdrop, so transparency shows.
	eng.begin_clip(r)
	cell: f32 = 16
	for y := r.y; y < r.y + r.height; y += cell {
		for x := r.x; x < r.x + r.width; x += cell {
			even := (int((x - r.x) / cell) + int((y - r.y) / cell)) % 2 == 0
			eng.draw_rect({x, y, cell, cell}, CHECKER_A if even else CHECKER_B)
		}
	}
	center := eng.Vector2{r.x + r.width / 2, r.y + r.height / 2}
	ctrl := eng.key_down(.LEFT_CONTROL) || eng.key_down(.RIGHT_CONTROL)
	if hovered(r) {
		wheel := eng.mouse_wheel()
		step: f32 = 1.1 if wheel > 0 else 1 / 1.1
		switch {
		case wheel == 0:
		case app.is_3d && ctrl:
			app.distance = clamp(app.distance / step, 0.5, 50)
		case:
			app.zoom = clamp(app.zoom * step, 0.1, 8)
		}
		if app.is_3d && eng.mouse_pressed(.LEFT) {
			app.dragging, app.drag_from = true, eng.mouse_position()
		}
		if app.is_3d && eng.mouse_pressed(.RIGHT) {
			reset_orbit()
		}
	}
	if app.dragging {
		// Dragging right turns the camera to the right of the shape, dragging down raises it
		mouse := eng.mouse_position()
		d := mouse - app.drag_from
		app.drag_from = mouse
		app.orbit.x -= d.x * 0.01
		app.orbit.y = clamp(app.orbit.y + d.y * 0.01, -1.5, 1.5)
		app.dragging = eng.mouse_down(.LEFT)
	}
	if app.has_look {
		eng.draw_material_at(
			&app.material,
			center,
			app.look_size,
			app.pad,
			app.zoom,
			eng.time() - app.spawn_time,
			world_center = eng.Vector2{0, 0},
		)
		// The logical size, as a faint frame.
		s := app.look_size * app.zoom
		eng.draw_rect_lines(
			{center.x - s.x / 2, center.y - s.y / 2, s.x, s.y},
			1,
			{255, 255, 255, 40},
		)
	}
	eng.end_clip()
	label(
		fmt.tprintf(
			"%.0f x %.0f   zoom %.0f%% (wheel)",
			app.look_size.x,
			app.look_size.y,
			app.zoom * 100,
		),
		r.x + 10,
		r.y + r.height - LINE - 4,
		DIM,
	)
	if app.is_3d {
		label(
			fmt.tprintf(
				"camera %.1f m (ctrl+wheel)   drag: orbit   right-click: reset",
				app.distance,
			),
			r.x + 10,
			r.y + r.height - 2 * LINE - 8,
			DIM,
		)
	}
	eng.draw_rect_lines(r, 1, PANEL_EDGE)
}

draw_params :: proc(r: eng.Rectangle) {
	panel(r)
	if len(app.params) == 0 {
		label("No params. Declare one with:", r.x + 14, r.y + 14, DIM)
		label("param speed = 1 in [0, 4] animate 2", r.x + 14, r.y + 14 + LINE, KEYWORD)
		return
	}
	if hovered(r) {
		app.scroll = max(app.scroll - eng.mouse_wheel() * LINE * 2, 0)
	}
	eng.begin_clip(r)
	defer eng.end_clip()
	// Two lines per param: name, value and hold/play button; then its slider(s).
	x := r.x + 12
	width := r.width - 24
	y := r.y + 10 - app.scroll
	for &p, index in app.params {
		value_text: string
		switch p.spec.type {
		case .Float:
			value_text = fmt.tprintf("%.3g", p.value[0])
		case .Vec2:
			value_text = fmt.tprintf("%.3g, %.3g", p.value[0], p.value[1])
		case .Vec4:
			c := [3]u8 {
				u8(clamp(p.value[0], 0, 1) * 255),
				u8(clamp(p.value[1], 0, 1) * 255),
				u8(clamp(p.value[2], 0, 1) * 255),
			}
			value_text = fmt.tprintf("#%02x%02x%02x", c[0], c[1], c[2])
		}
		button_w: f32 = 70 if p.spec.animate > 0 else 0
		label_clipped(p.spec.name, x, y, width * 0.5)
		label(value_text, x + width - button_w - 10 - text_width(value_text), y, DIM)
		if p.spec.animate > 0 &&
		   button(
			   {x + width - button_w, y - 3, button_w, LINE + 2},
			   "hold" if p.playing else "play",
			   !p.playing,
		   ) {
			p.playing = !p.playing
		}
		y += LINE + 4

		row := eng.Rectangle{x, y, width, 14}
		before := p.value
		switch p.spec.type {
		case .Float:
			p.value[0] = slider(index * 4, row, p.value[0], p.spec.min, p.spec.max)
		case .Vec2:
			half := (width - 16) / 2
			for i in 0 ..< 2 {
				p.value[i] = slider(
					index * 4 + i,
					{x + f32(i) * (half + 16), y, half, 14},
					p.value[i],
					p.spec.min,
					p.spec.max,
				)
			}
		case .Vec4:
			swatch := eng.Color {
				u8(clamp(p.value[0], 0, 1) * 255),
				u8(clamp(p.value[1], 0, 1) * 255),
				u8(clamp(p.value[2], 0, 1) * 255),
				255,
			}
			eng.draw_rect({x, y - 3, 30, 20}, swatch)
			eng.draw_rect_lines({x, y - 3, 30, 20}, 1, PANEL_EDGE)
			third := (width - 40 - 24) / 3
			channel_colors := [3]eng.Color {
				{200, 70, 70, 255},
				{70, 170, 80, 255},
				{70, 110, 210, 255},
			}
			for i in 0 ..< 3 {
				p.value[i] = slider(
					index * 4 + i,
					{x + 40 + f32(i) * (third + 12), y, third, 14},
					p.value[i],
					0,
					1,
					channel_colors[i],
				)
			}
		}
		if p.value != before {
			p.playing = false // dragging an animated param's slider holds it there
			if p.json {
				surface_number_changed(p.spec.name, p.value[0])
			} else if app.surface {
				surface_repack() // the color: under the setts, a knob and bars too
			}
		}
		y += 30
	}
}

draw_reference :: proc(r: eng.Rectangle) {
	panel(r)
	if hovered(r) {
		app.scroll = max(app.scroll - eng.mouse_wheel() * LINE * 3, 0)
	}
	eng.begin_clip(r)
	defer eng.end_clip()
	y := r.y + 10 - app.scroll
	lines := [?]string {
		"size W H  /  pad N  /  lifetime N",
		"param NAME = VALUE in [MIN, MAX] animate PERIOD [sine|saw|pingpong]",
		"let NAME = EXPR      then end with the look expression",
		"numbers, #rrggbb colors, [x, y] vectors, + - * /, .x .yx .rgba, pi, tau",
	}
	for l in lines {
		label(l, r.x + 12, y, KEYWORD)
		y += LINE
	}
	y += 8
	for b in fx.BUILTINS {
		label(fx.builtin_signature(b), r.x + 12, y, FUNCTION)
		y += LINE
		label(b.help, r.x + 32, y, DIM)
		y += LINE + 4
	}
}

draw_glsl :: proc(r: eng.Rectangle) {
	panel(r)
	if hovered(r) {
		app.scroll = max(app.scroll - eng.mouse_wheel() * LINE * 3, 0)
	}
	eng.begin_clip(r)
	defer eng.end_clip()
	y := r.y + 8 - app.scroll
	small: f32 = 10
	for line, i in strings.split_lines(app.glsl, context.temp_allocator) {
		if y > r.y - LINE && y < r.y + r.height {
			label(fmt.tprintf("%4d  %s", i + 1, line), r.x + 8, y, TEXT, small)
		}
		y += 12
	}
}

// The function call the cursor is inside: "name(" before the innermost open parenthesis.
call_at_cursor :: proc() -> (fx.Builtin, bool) {
	text := editor_text(&app.editor)
	depth := 0
	for i := min(app.editor.cursor, len(text)) - 1; i >= 0; i -= 1 {
		switch text[i] {
		case ')':
			depth += 1
		case '(':
			if depth > 0 {
				depth -= 1
				continue
			}
			end := i
			start := end
			for start > 0 &&
			    (text[start - 1] == '_' ||
					    (text[start - 1] >= 'a' && text[start - 1] <= 'z') ||
					    (text[start - 1] >= '0' && text[start - 1] <= '9')) {
				start -= 1
			}
			return fx.find_builtin(text[start:end])
		}
	}
	return {}, false
}

draw_status :: proc(r: eng.Rectangle) {
	panel(r)
	y := r.y + 6
	switch {
	case app.error != "":
		where_ := fmt.tprintf("line %d: ", app.error_line) if app.error_line > 0 else ""
		label_clipped(fmt.tprintf("%s%s", where_, app.error), r.x + 12, y, r.width - 24, ERROR)
	case eng.get_time() - app.status_time < 4 && app.status != "":
		label(app.status, r.x + 12, y, ACCENT)
	case:
		label(
			fmt.tprintf(
				"compiled: %d calls, %d params, %.1f ms",
				app.nodes,
				len(app.params),
				app.compile_ms,
			),
			r.x + 12,
			y,
			SUCCESS,
		)
	}
	y += LINE
	if b, found := call_at_cursor(); found {
		label(fmt.tprintf("%s  -  %s", fx.builtin_signature(b), b.help), r.x + 12, y, FUNCTION)
	} else {
		label(
			"Ctrl+S save   Ctrl+N new   Ctrl+R restart age   Ctrl+P pause   Ctrl+/ comment   Ctrl+Z / Ctrl+Y undo / redo",
			r.x + 12,
			y,
			DIM,
		)
	}
}
