package engine

// The window and input, through GLFW (whose key codes and mouse buttons Key and MouseButton
// use). Input is gathered by callbacks between frames: vk_poll_input runs after the frame is
// presented, as raylib polled in EndDrawing.

import "base:runtime"
import "core:strings"
import "core:time"
import "vendor:glfw"

@(private)
VkButton :: struct {
	down:     bool, // held
	pressed:  bool, // went down since the last frame
	released: bool, // went up since the last frame
	repeated: bool, // the system's key repeat fired since the last frame
}

@(private)
VkWindow :: struct {
	handle:          glfw.WindowHandle,
	keys:            [512]VkButton,
	buttons:         [8]VkButton,
	cursor:          Vector2, // at the last poll, for `moved`
	cursor_known:    bool, // not before the first poll, or after the cursor's mode changed (a jump, no move)
	moved:           Vector2, // the cursor's move since the last frame
	captured:        bool, // the cursor hidden and unbounded (capture_mouse)
	scripted:        [512]bool, // the keys a script holds (input.odin)
	scripted_cursor: Vector2,
	wheel:           f32,
	wheel_next:      f32, // turned since the last poll
	chars:           [dynamic]rune, // typed since the last frame, oldest first
	chars_next:      [dynamic]rune,
	char_read:       int,
	frame_time:      f32,
	last_present:    f64,
	borderless:      bool,
	saved_rect:      [4]i32, // the window before it went borderless: x, y, width, height
	resized:         bool, // the framebuffer changed size since the swapchain was made
	key_events:      [dynamic]VkKeyEvent,
	button_events:   [dynamic]VkKeyEvent,
}

@(private)
VkKeyEvent :: struct {
	code, action: i32,
}

@(private)
vk_window: VkWindow

@(private)
vk_create_window :: proc(init: InitOptions) {
	if !glfw.Init() {
		panic("GLFW could not start")
	}
	glfw.WindowHint(glfw.CLIENT_API, glfw.NO_API)
	glfw.WindowHint(glfw.RESIZABLE, b32(init.resizable))
	title := strings.clone_to_cstring(init.title, context.temp_allocator)
	vk_window.handle = glfw.CreateWindow(init.width, init.height, title, nil, nil)
	if vk_window.handle == nil {
		panic("GLFW could not open a window")
	}
	glfw.SetKeyCallback(vk_window.handle, on_key)
	glfw.SetMouseButtonCallback(vk_window.handle, on_button)
	glfw.SetScrollCallback(vk_window.handle, on_scroll)
	glfw.SetCharCallback(vk_window.handle, on_char)
	glfw.SetFramebufferSizeCallback(vk_window.handle, on_resize)
	vk_window.last_present = glfw.GetTime()

	// Callbacks only queue what happened; vk_poll_input applies it once per frame.
	on_key :: proc "c" (window: glfw.WindowHandle, key, scancode, action, mods: i32) {
		context = runtime.default_context()
		append(&vk_window.key_events, VkKeyEvent{key, action})
	}
	on_button :: proc "c" (window: glfw.WindowHandle, button, action, mods: i32) {
		context = runtime.default_context()
		append(&vk_window.button_events, VkKeyEvent{button, action})
	}
	on_scroll :: proc "c" (window: glfw.WindowHandle, x, y: f64) {
		vk_window.wheel_next += f32(y)
	}
	on_char :: proc "c" (window: glfw.WindowHandle, codepoint: rune) {
		context = runtime.default_context()
		append(&vk_window.chars_next, codepoint)
	}
	on_resize :: proc "c" (window: glfw.WindowHandle, w, h: i32) {
		vk_window.resized = true
	}
}

@(private)
vk_destroy_window :: proc() {
	glfw.DestroyWindow(vk_window.handle)
	glfw.Terminate()
	delete(vk_window.chars)
	delete(vk_window.chars_next)
	delete(vk_window.key_events)
	delete(vk_window.button_events)
	vk_window = {}
	delete(input_script.parts)
	input_script = {}
	gamepad_reader = {}
}

// Starts the next frame's input: what happened since the last call
@(private)
vk_poll_input :: proc() {
	now := glfw.GetTime()
	vk_window.frame_time = f32(now - vk_window.last_present)
	vk_window.last_present = now
	for &k in vk_window.keys {
		k.pressed, k.released, k.repeated = false, false, false
	}
	for &b in vk_window.buttons {
		b.pressed, b.released = false, false
	}
	glfw.PollEvents()
	apply :: proc(states: []VkButton, events: ^[dynamic]VkKeyEvent) {
		for e in events {
			if e.code < 0 || int(e.code) >= len(states) {
				continue
			}
			s := &states[e.code]
			switch e.action {
			case glfw.PRESS:
				s.down, s.pressed = true, true
			case glfw.RELEASE:
				s.down, s.released = false, true
			case glfw.REPEAT:
				s.repeated = true
			}
		}
		clear(events)
	}
	apply(vk_window.keys[:], &vk_window.key_events)
	apply(vk_window.buttons[:], &vk_window.button_events)
	vk_window.wheel, vk_window.wheel_next = vk_window.wheel_next, 0
	vk_window.chars, vk_window.chars_next = vk_window.chars_next, vk_window.chars
	clear(&vk_window.chars_next)
	vk_window.char_read = 0
	cursor := vk_mouse_position()
	vk_window.moved = cursor - vk_window.cursor if vk_window.cursor_known else {}
	vk_window.cursor, vk_window.cursor_known = cursor, true
	if input_script.parts != nil {
		play_input_script(engine.frame + 1)
	}
	if gamepad_reader.wanted {
		read_gamepad()
	}
}

@(private)
vk_window_should_close :: proc() -> bool {
	return bool(glfw.WindowShouldClose(vk_window.handle))
}

@(private)
vk_frame_time :: proc() -> f32 {
	return vk_window.frame_time
}

// The next frame time counts from now
@(private)
vk_skip_frame_time :: proc() {
	vk_window.last_present = glfw.GetTime()
}

@(private)
vk_screen_size :: proc() -> Vector2 {
	w, h := glfw.GetWindowSize(vk_window.handle)
	return {f32(w), f32(h)}
}

@(private)
vk_render_size :: proc() -> (w, h: i32) {
	return glfw.GetFramebufferSize(vk_window.handle)
}

@(private)
vk_key_state :: proc(key: Key) -> VkButton {
	k := int(key)
	return vk_window.keys[k] if k >= 0 && k < len(vk_window.keys) else {}
}

@(private)
vk_mouse_state :: proc(button: MouseButton) -> VkButton {
	b := int(button)
	return vk_window.buttons[b] if b >= 0 && b < len(vk_window.buttons) else {}
}

@(private)
vk_mouse_wheel :: proc() -> f32 {
	return vk_window.wheel
}

@(private)
vk_mouse_position :: proc() -> Vector2 {
	if input_script.parts != nil {
		return vk_window.scripted_cursor
	}
	x, y := glfw.GetCursorPos(vk_window.handle)
	return {f32(x), f32(y)}
}

@(private)
vk_capture_mouse :: proc(on: bool) {
	if vk_window.captured == on || input_script.parts != nil {
		return
	}
	vk_window.captured, vk_window.cursor_known = on, false
	glfw.SetInputMode(
		vk_window.handle,
		glfw.CURSOR,
		glfw.CURSOR_DISABLED if on else glfw.CURSOR_NORMAL,
	)
}

@(private)
vk_char_pressed :: proc() -> rune {
	if vk_window.char_read >= len(vk_window.chars) {
		return 0
	}
	vk_window.char_read += 1
	return vk_window.chars[vk_window.char_read - 1]
}

@(private)
vk_get_time :: proc() -> f64 {
	return glfw.GetTime()
}

@(private)
vk_monitor_count :: proc() -> int {
	return len(glfw.GetMonitors())
}

@(private)
vk_monitor_name :: proc(monitor: int) -> string {
	monitors := glfw.GetMonitors()
	return(
		glfw.GetMonitorName(monitors[monitor]) if monitor >= 0 && monitor < len(monitors) else "" \
	)
}

@(private)
vk_monitor_size :: proc(monitor: int) -> [2]i32 {
	monitors := glfw.GetMonitors()
	if monitor < 0 || monitor >= len(monitors) {
		return {}
	}
	mode := glfw.GetVideoMode(monitors[monitor])
	return {mode.width, mode.height} if mode != nil else {}
}

@(private)
vk_set_clipboard :: proc(text: string) {
	glfw.SetClipboardString(
		vk_window.handle,
		strings.clone_to_cstring(text, context.temp_allocator),
	)
}

@(private)
vk_get_clipboard :: proc() -> string {
	return strings.clone(glfw.GetClipboardString(vk_window.handle), context.temp_allocator)
}

// Borderless on the monitor the window is on: the one its center is in, or monitor 0 where
// window positions are unknown (Wayland)
@(private)
vk_toggle_borderless :: proc() {
	if vk_window.borderless {
		r := vk_window.saved_rect
		glfw.SetWindowMonitor(vk_window.handle, nil, r[0], r[1], r[2], r[3], glfw.DONT_CARE)
		glfw.SetWindowAttrib(vk_window.handle, glfw.DECORATED, 1)
		vk_window.borderless = false
		return
	}
	monitor := 0
	if glfw.GetPlatform() != glfw.PLATFORM_WAYLAND {
		x, y := glfw.GetWindowPos(vk_window.handle)
		w, h := glfw.GetWindowSize(vk_window.handle)
		cx, cy := x + w / 2, y + h / 2
		for m, i in glfw.GetMonitors() {
			mx, my := glfw.GetMonitorPos(m)
			mode := glfw.GetVideoMode(m)
			if mode != nil &&
			   cx >= mx &&
			   cx < mx + mode.width &&
			   cy >= my &&
			   cy < my + mode.height {
				monitor = i
			}
		}
	}
	vk_fill_monitor(monitor)
}

// Waits until the window has `size` pixels, for half a second at most
@(private)
vk_wait_for_size :: proc(size: [2]i32) {
	for _ in 0 ..< 100 {
		glfw.PollEvents()
		if w, h := glfw.GetFramebufferSize(vk_window.handle); w == size.x && h == size.y {
			return
		}
		time.sleep(5 * time.Millisecond)
	}
}

@(private)
vk_fill_monitor :: proc(monitor: int) {
	monitors := glfw.GetMonitors()
	if monitor < 0 || monitor >= len(monitors) {
		return
	}
	mode := glfw.GetVideoMode(monitors[monitor])
	if mode == nil {
		return
	}
	if !vk_window.borderless {
		x, y := glfw.GetWindowPos(vk_window.handle)
		w, h := glfw.GetWindowSize(vk_window.handle)
		vk_window.saved_rect = {x, y, w, h}
	}
	glfw.SetWindowAttrib(vk_window.handle, glfw.DECORATED, 0)
	glfw.SetWindowMonitor(
		vk_window.handle,
		monitors[monitor],
		0,
		0,
		mode.width,
		mode.height,
		mode.refresh_rate,
	)
	glfw.FocusWindow(vk_window.handle)
	vk_window.borderless = true
}
