package engine

// Controllers, and scripts that play in place of a person, beside the keys and the mouse
// (window.odin). All input is taken once per frame, in vk_poll_input.

import "core:fmt"
import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import "vendor:glfw"

// GLFW's values
GamepadButton :: enum {
	A,
	B,
	X,
	Y,
	LEFT_BUMPER,
	RIGHT_BUMPER,
	BACK,
	START,
	GUIDE,
	LEFT_THUMB,
	RIGHT_THUMB,
	DPAD_UP,
	DPAD_RIGHT,
	DPAD_DOWN,
	DPAD_LEFT,
}

GamepadButtons :: bit_set[GamepadButton]

Gamepad :: struct {
	connected:                   bool, // and the window is in front
	used:                        bool, // touched last, not a key or the mouse (which names a game should show)
	left, right:                 Vector2, // the sticks: x to the right, y up; length 0 (near the middle) to 1
	left_trigger, right_trigger: f32, // 0 to 1
	down:                        GamepadButtons, // held
	pressed:                     GamepadButtons, // went down since the last frame
}

// How far off their middle worn sticks rest, as a share of their way
@(private)
STICK_REST :: f32(0.16)
// Makes sticks fine near their middle: pushed halfway gives about a third
@(private)
STICK_CURVE :: f32(1.6)

@(private)
GamepadReader :: struct {
	wanted: bool, // the program has asked for it
	state:  Gamepad,
}

@(private)
gamepad_reader: GamepadReader

// The first controller there is, whether it was there at the start or not. Controllers are only
// looked for once a program calls this.
gamepad :: proc() -> Gamepad {
	r := &gamepad_reader
	if !r.wanted {
		r.wanted = true
		read_gamepad()
	}
	return r.state
}

@(private)
read_gamepad :: proc() {
	s: glfw.GamepadState
	found := false
	if input_script.parts != nil {
		s, found = scripted_gamepad()
	} else if glfw.GetWindowAttrib(vk_window.handle, glfw.FOCUSED) != 0 {
		for j in i32(0) ..= glfw.JOYSTICK_LAST {
			found = bool(glfw.GetGamepadState(j, &s))
			if found {
				break
			}
		}
	}
	p := &gamepad_reader.state
	before, used := p.down, p.used
	p^ = {
		connected = found,
		used      = used,
	}
	if found {
		// Round, so that a slant is as even as a side
		stick :: proc(x, y: f32) -> Vector2 {
			l := math.sqrt(x * x + y * y)
			if l <= STICK_REST {
				return {}
			}
			way := min((l - STICK_REST) / (0.98 - STICK_REST), 1)
			return Vector2{x, -y} / l * math.pow(way, STICK_CURVE)
		}
		trigger :: proc(x: f32) -> f32 {
			return clamp((x + 1) / 1.9 - 0.05, 0, 1)
		}
		p.left, p.right = stick(s.axes[0], s.axes[1]), stick(s.axes[2], s.axes[3])
		p.left_trigger, p.right_trigger = trigger(s.axes[4]), trigger(s.axes[5])
		for b in GamepadButton {
			if s.buttons[int(b)] != 0 {
				p.down += {b}
			}
		}
		p.pressed = p.down - before
	}
	touched :=
		p.left != {} || p.right != {} || p.left_trigger > 0 || p.right_trigger > 0 || p.down != {}
	if touched {
		p.used = true
	} else if !found || any_key_down() || abs(vk_window.moved.x) + abs(vk_window.moved.y) > 3 {
		p.used = false
	}
}

@(private)
any_key_down :: proc() -> bool {
	for k in vk_window.keys {
		if k.down {
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------------------
// Scripts

// ZSE_KEYS=<what>@<frame>[-<frame>],... or @<file> with that in it: these keys and mouse moves
// in place of the real ones (but Escape), by the frame's number from 1, for films and for
// checks that play the same every time (with ZSE_FIXED_DT). <what> is
//   a letter or a digit, SHIFT, SPACE, F1 .. F12    a key held
//   x<units>, y<units>                              the mouse moved so far each frame
//   LX, LY, RX, RY<-1 .. 1>, LT, RT<0 .. 1>         a controller's sticks and triggers
//   PA, PB, PX, PY, PM                              its buttons (PM: START, the menu button)
@(private)
ScriptPart :: struct {
	from, to: int, // frames, both included
	what:     union {
		Key,
		Vector2, // the mouse's move
		ScriptAxis,
		GamepadButton,
	},
}

@(private)
ScriptAxis :: struct {
	axis: int, // GLFW's
	to:   f32, // in GLFW's terms: sticks' y down, triggers from -1
}

@(private)
input_script: struct {
	parts: []ScriptPart, // nil: real input
	frame: int, // the one they were last played for
}

// Reads ZSE_KEYS and plays the first frame's part (init_context, once the window is open)
@(private)
load_input_script :: proc() {
	text := os.get_env("ZSE_KEYS", context.temp_allocator)
	if text == "" {
		return
	}
	if text[0] == '@' {
		data, err := os.read_entire_file(text[1:], context.temp_allocator)
		if err != nil {
			fmt.eprintln("ZSE_KEYS: could not read", text[1:])
		}
		text = string(data)
	}
	parts := make([dynamic]ScriptPart)
	for part in strings.split(text, ",", context.temp_allocator) {
		name, _, when_ := strings.partition(strings.trim_space(part), "@")
		if name == "" {
			continue
		}
		from, _, to := strings.partition(when_, "-")
		p: ScriptPart
		p.from = strconv.parse_int(from) or_else 0
		p.to = strconv.parse_int(to) or_else p.from
		p.what = script_what(name)
		append(&parts, p)
	}
	input_script.parts = parts[:]
	play_input_script(1)
}

@(private)
script_what :: proc(name: string) -> type_of(ScriptPart{}.what) {
	AXES := [?]string{"LX", "LY", "RX", "RY", "LT", "RT"}
	switch name {
	case "SHIFT":
		return Key.LEFT_SHIFT
	case "SPACE":
		return Key.SPACE
	case "PA":
		return GamepadButton.A
	case "PB":
		return GamepadButton.B
	case "PX":
		return GamepadButton.X
	case "PY":
		return GamepadButton.Y
	case "PM":
		return GamepadButton.START
	}
	switch name[0] {
	case 'x':
		return Vector2{strconv.parse_f32(name[1:]) or_else 0, 0}
	case 'y':
		return Vector2{0, strconv.parse_f32(name[1:]) or_else 0}
	case 'F':
		if n, ok := strconv.parse_int(name[1:]); ok && n >= 1 && n <= 12 {
			return Key(i32(Key.F1) + i32(n) - 1)
		}
	}
	if len(name) > 2 {
		for axis, i in AXES {
			if name[:2] == axis {
				v := strconv.parse_f32(name[2:]) or_else 0
				return ScriptAxis{i, v * 2 - 1 if i >= 4 else -v if i % 2 == 1 else v}
			}
		}
	}
	return Key(name[0])
}

// Puts the script's keys and mouse moves for frame number `frame` in place of the real ones
@(private)
play_input_script :: proc(frame: int) {
	input_script.frame = frame
	held: [len(vk_window.keys)]bool
	vk_window.moved = {}
	for p in input_script.parts {
		if frame < p.from || frame > p.to {
			continue
		}
		#partial switch what in p.what {
		case Key:
			held[int(what)] = true
		case Vector2:
			vk_window.moved += what
		}
	}
	vk_window.scripted_cursor += vk_window.moved
	for &k, i in vk_window.keys {
		if i != int(Key.ESCAPE) {
			k = {
				down     = held[i],
				pressed  = held[i] && !vk_window.scripted[i],
				released = !held[i] && vk_window.scripted[i],
			}
		}
	}
	vk_window.scripted = held
	vk_window.buttons = {}
}

// The script's controller in the frame it was last played for
@(private)
scripted_gamepad :: proc() -> (s: glfw.GamepadState, found: bool) {
	s.axes[4], s.axes[5] = -1, -1
	for p in input_script.parts {
		if input_script.frame < p.from || input_script.frame > p.to {
			continue
		}
		#partial switch what in p.what {
		case ScriptAxis:
			s.axes[what.axis], found = what.to, true
		case GamepadButton:
			s.buttons[int(what)], found = 1, true
		}
	}
	return
}
