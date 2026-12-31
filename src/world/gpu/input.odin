// Input (E1, 2026-12-12): keys and the mouse, read once a frame in frame_begin from what the engine
// gathered for its window, so a key's press is seen in exactly one frame. Key and button numbers are GLFW's
// (vendor:glfw KEY_*, MOUSE_BUTTON_*).
package gpu

import zse "../../engine"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "vendor:glfw"

Input :: struct {
	now, before:    [glfw.KEY_LAST + 1]bool,
	buttons:        [8]bool,
	buttons_before: [8]bool,
	cursor, last:   [2]f64,
	moved:          [2]f32, // the cursor's move this frame, pixels
	has_last:       bool,
	captured:       bool, // the cursor hidden and unbounded (mouse look)
	script:         []Scripted, // NME_KEYS: these instead of the keyboard and the mouse
	frame:          int,
	pad:            Pad,
}

// A controller (2026-12-31), beside the keys and the mouse: the first one there is, known or not when the program starts. Only while the window is in front
Pad :: struct {
	on:          bool,
	used:        bool, // the last thing touched, not a key or the mouse (which names to show)
	left, right: [2]f32, // the sticks: x to the right, y up; -1 .. 1, none near their middle, fine about it
	slow, fast:  f32, // the triggers, left and right: 0 .. 1
	now, before: [glfw.GAMEPAD_BUTTON_LAST + 1]bool,
}
PAD_REST :: f32(0.16) // of a stick's way: worn sticks rest so far off their middle
PAD_CURVE :: f32(1.6) // half pushed is a third

// NME_KEYS=<what>@<frame>[-<frame>],... or @<file> with that in it: scripts that play (films, checks): a letter, SHIFT, SPACE; x<pixels>, y<pixels>: the mouse moved so far each frame;
// LX, LY, RX, RY<-1 .. 1>, LT, RT<0 .. 1>: a controller's sticks and triggers, PA, PB, PX, PY, PM: its buttons (PM: menu)
@(private)
Scripted :: struct {
	key:      i32, // 0: the mouse, or the controller's
	axis:     int, // 1 ..: GLFW's axis and one
	push:     f32,
	button:   int, // 1 ..: GLFW's button and one
	move:     [2]f32,
	from, to: int,
}

@(private)
input_script :: proc(text: string) -> []Scripted {
	out := make([dynamic]Scripted)
	for part in strings.split(text, ",", context.temp_allocator) {
		what, _, when_ := strings.partition(part, "@")
		if what == "" do continue
		from, _, to := strings.partition(when_, "-")
		s: Scripted
		s.from = strconv.parse_int(from) or_else 0
		s.to = strconv.parse_int(to) or_else s.from
		switch {
		case what == "SHIFT":
			s.key = glfw.KEY_LEFT_SHIFT
		case what == "SPACE":
			s.key = glfw.KEY_SPACE
		case what == "F2":
			s.key = glfw.KEY_F2
		case what[0] == 'x':
			s.move.x = strconv.parse_f32(what[1:]) or_else 0
		case what[0] == 'y':
			s.move.y = strconv.parse_f32(what[1:]) or_else 0
		case len(what) > 2 &&
		     (what[:2] == "LX" ||
				     what[:2] == "LY" ||
				     what[:2] == "RX" ||
				     what[:2] == "RY" ||
				     what[:2] == "LT" ||
				     what[:2] == "RT"):
			s.axis =
				1 +
				((4 if what[0] == 'L' else 5) if what[1] == 'T' else (0 if what[0] == 'L' else 2) + (1 if what[1] == 'Y' else 0))
			s.push = strconv.parse_f32(what[2:]) or_else 0
		case len(what) == 2 && what[0] == 'P':
			s.button =
				1 +
				(glfw.GAMEPAD_BUTTON_B if what[1] == 'B' else glfw.GAMEPAD_BUTTON_X if what[1] == 'X' else glfw.GAMEPAD_BUTTON_Y if what[1] == 'Y' else glfw.GAMEPAD_BUTTON_START if what[1] == 'M' else glfw.GAMEPAD_BUTTON_A)
		case:
			s.key = i32(what[0])
		}
		append(&out, s)
	}
	return out[:]
}

@(private)
input_frame :: proc(g: ^Gpu) {
	in_ := &g.input
	in_.before = in_.now
	if in_.frame == 0 do if text := env("NME_KEYS"); text != "" do in_.script = input_script(text if text[0] != '@' else string(os.read_entire_file(text[1:], context.temp_allocator) or_else nil))
	in_.frame += 1
	if in_.script != nil {
		in_.now, in_.moved = {}, {}
		pad: glfw.GamepadState
		pad.axes[4], pad.axes[5] = -1, -1
		has: bool
		for s in in_.script do if in_.frame >= s.from && in_.frame <= s.to {
			if s.key != 0 do in_.now[s.key] = true
			in_.moved += s.move
			if s.axis > 0 do pad.axes[s.axis - 1], has = s.push * 2 - 1 if s.axis > 4 else -s.push if s.axis % 2 == 0 else s.push, true
			if s.button > 0 do pad.buttons[s.button - 1], has = 1, true
		}
		pad_frame(in_, &pad, has)
		return
	}
	// Keys, buttons and the cursor as the engine read them for this frame (its window's)
	for k in glfw.KEY_SPACE ..= glfw.KEY_LAST do in_.now[k] = zse.key_down(zse.Key(k))
	in_.buttons_before = in_.buttons
	for b in 0 ..< len(in_.buttons) do in_.buttons[b] = zse.mouse_down(zse.MouseButton(b))
	cursor := zse.window_mouse_position()
	x, y := f64(cursor.x), f64(cursor.y)
	in_.cursor = {x, y}
	in_.moved = {f32(x - in_.last.x), f32(y - in_.last.y)} if in_.has_last else {}
	in_.last, in_.has_last = in_.cursor, true
	pad: glfw.GamepadState
	has: bool
	if glfw.GetWindowAttrib(g.window, glfw.FOCUSED) != 0 do for j in i32(0) ..= glfw.JOYSTICK_LAST {
		if has = bool(glfw.GetGamepadState(j, &pad)); has do break
	}
	pad_frame(in_, &pad, has)
}

@(private)
pad_frame :: proc(in_: ^Input, s: ^glfw.GamepadState, has: bool) {
	p := &in_.pad
	before, used := p.now, p.used
	p^ = {
		on     = has,
		before = before,
		used   = used,
	}
	if has {
		stick :: proc(x, y: f32) -> [2]f32 { 	// round, so a slant is as even as a side
			l := math.sqrt(x * x + y * y)
			if l <= PAD_REST do return {}
			return(
				[2]f32{x, -y} /
				l *
				math.pow(min((l - PAD_REST) / (0.98 - PAD_REST), 1), PAD_CURVE) \
			)
		}
		p.left, p.right = stick(s.axes[0], s.axes[1]), stick(s.axes[2], s.axes[3])
		p.slow, p.fast =
			clamp((s.axes[4] + 1) / 1.9 - 0.05, 0, 1), clamp((s.axes[5] + 1) / 1.9 - 0.05, 0, 1)
		for b in 0 ..< len(p.now) do p.now[b] = s.buttons[b] != 0
	}
	if has && (p.left != {} || p.right != {} || p.slow > 0 || p.fast > 0 || p.now != {}) do p.used = true
	else if !has || in_.now != {} || abs(in_.moved.x) + abs(in_.moved.y) > 3 do p.used = false
}
pad :: proc(g: ^Gpu) -> ^Pad {return &g.input.pad}
pad_pressed :: proc(g: ^Gpu, button: int) -> bool {return(
		g.input.pad.now[button] &&
		!g.input.pad.before[button] \
	)}

key_down :: proc(g: ^Gpu, key: i32) -> bool {return g.input.now[key]}
key_pressed :: proc(g: ^Gpu, key: i32) -> bool {return g.input.now[key] && !g.input.before[key]}
mouse_down :: proc(g: ^Gpu, button: i32) -> bool {return g.input.buttons[button]}
mouse_pressed :: proc(g: ^Gpu, button: i32) -> bool {return(
		g.input.buttons[button] &&
		!g.input.buttons_before[button] \
	)}
mouse_moved :: proc(g: ^Gpu) -> [2]f32 {return g.input.moved}
// The cursor in the window, pixels from its top-left (2026-12-18: the town demo's menu)
mouse_position :: proc(g: ^Gpu) -> [2]f32 {return {f32(g.input.cursor.x), f32(g.input.cursor.y)}}

// Hides the cursor and lets it move without bounds (mouse look), or gives it back.
mouse_capture :: proc(g: ^Gpu, on: bool) {
	if g.input.captured == on || g.input.script != nil do return
	g.input.captured = on
	glfw.SetInputMode(g.window, glfw.CURSOR, glfw.CURSOR_DISABLED if on else glfw.CURSOR_NORMAL)
	g.input.has_last = false // the jump when the mode changes is no move
}
