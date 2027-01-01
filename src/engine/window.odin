package engine

// Input, time, monitors and the clipboard, for games and tools, from the GLFW window
// (vk_window.odin). Keys and mouse buttons have GLFW's values, under raylib's names.

Key :: enum i32 {
	KEY_NULL      = 0,
	APOSTROPHE    = 39,
	COMMA         = 44,
	MINUS         = 45,
	PERIOD        = 46,
	SLASH         = 47,
	ZERO          = 48,
	ONE           = 49,
	TWO           = 50,
	THREE         = 51,
	FOUR          = 52,
	FIVE          = 53,
	SIX           = 54,
	SEVEN         = 55,
	EIGHT         = 56,
	NINE          = 57,
	SEMICOLON     = 59,
	EQUAL         = 61,
	A             = 65,
	B             = 66,
	C             = 67,
	D             = 68,
	E             = 69,
	F             = 70,
	G             = 71,
	H             = 72,
	I             = 73,
	J             = 74,
	K             = 75,
	L             = 76,
	M             = 77,
	N             = 78,
	O             = 79,
	P             = 80,
	Q             = 81,
	R             = 82,
	S             = 83,
	T             = 84,
	U             = 85,
	V             = 86,
	W             = 87,
	X             = 88,
	Y             = 89,
	Z             = 90,
	LEFT_BRACKET  = 91,
	BACKSLASH     = 92,
	RIGHT_BRACKET = 93,
	GRAVE         = 96,
	SPACE         = 32,
	ESCAPE        = 256,
	ENTER         = 257,
	TAB           = 258,
	BACKSPACE     = 259,
	INSERT        = 260,
	DELETE        = 261,
	RIGHT         = 262,
	LEFT          = 263,
	DOWN          = 264,
	UP            = 265,
	PAGE_UP       = 266,
	PAGE_DOWN     = 267,
	HOME          = 268,
	END           = 269,
	CAPS_LOCK     = 280,
	SCROLL_LOCK   = 281,
	NUM_LOCK      = 282,
	PRINT_SCREEN  = 283,
	PAUSE         = 284,
	F1            = 290,
	F2            = 291,
	F3            = 292,
	F4            = 293,
	F5            = 294,
	F6            = 295,
	F7            = 296,
	F8            = 297,
	F9            = 298,
	F10           = 299,
	F11           = 300,
	F12           = 301,
	LEFT_SHIFT    = 340,
	LEFT_CONTROL  = 341,
	LEFT_ALT      = 342,
	LEFT_SUPER    = 343,
	RIGHT_SHIFT   = 344,
	RIGHT_CONTROL = 345,
	RIGHT_ALT     = 346,
	RIGHT_SUPER   = 347,
	KB_MENU       = 348,
	KP_0          = 320,
	KP_1          = 321,
	KP_2          = 322,
	KP_3          = 323,
	KP_4          = 324,
	KP_5          = 325,
	KP_6          = 326,
	KP_7          = 327,
	KP_8          = 328,
	KP_9          = 329,
	KP_DECIMAL    = 330,
	KP_DIVIDE     = 331,
	KP_MULTIPLY   = 332,
	KP_SUBTRACT   = 333,
	KP_ADD        = 334,
	KP_ENTER      = 335,
	KP_EQUAL      = 336,
}

MouseButton :: enum i32 {
	LEFT    = 0,
	RIGHT   = 1,
	MIDDLE  = 2,
	SIDE    = 3,
	EXTRA   = 4,
	FORWARD = 5,
	BACK    = 6,
}

// Whether a key is held
key_down :: proc(key: Key) -> bool {
	return vk_key_state(key).down
}

// Whether a key went down since the last frame
key_pressed :: proc(key: Key) -> bool {
	return vk_key_state(key).pressed
}

// Whether a held key repeated since the last frame (the system's key repeat, for text input)
key_pressed_repeat :: proc(key: Key) -> bool {
	return vk_key_state(key).repeated
}

// Whether a key went up since the last frame
key_released :: proc(key: Key) -> bool {
	return vk_key_state(key).released
}

mouse_down :: proc(button: MouseButton) -> bool {
	return vk_mouse_state(button).down
}

mouse_pressed :: proc(button: MouseButton) -> bool {
	return vk_mouse_state(button).pressed
}

mouse_released :: proc(button: MouseButton) -> bool {
	return vk_mouse_state(button).released
}

// How far the mouse wheel turned since the last frame (notches, up positive)
mouse_wheel :: proc() -> f32 {
	return vk_mouse_wheel()
}

// The mouse in window coordinates (screen units from the window's top left corner); see
// mouse_position for virtual coordinates
window_mouse_position :: proc() -> Vector2 {
	return vk_mouse_position()
}

// How far the mouse moved since the last frame, in screen units
mouse_moved :: proc() -> Vector2 {
	return vk_window.moved
}

// Hides the cursor and lets it move without bounds (looking around with mouse_moved), or
// gives it back
capture_mouse :: proc(on: bool) {
	vk_capture_mouse(on)
}

// The next character typed since the last frame, 0 when there are no more (call it until 0)
char_pressed :: proc() -> rune {
	return vk_char_pressed()
}

// Real seconds since the window opened (not scene time, see time())
get_time :: proc() -> f64 {
	return vk_get_time()
}

// Real seconds the last frame took (not scaled by set_time_scale)
frame_time :: proc() -> f32 {
	return gfx_frame_time()
}

// The window's size in screen units
window_size :: proc() -> Vector2 {
	return gfx_screen_size()
}

// The window's size in pixels, which differs from window_size where the desktop scales windows
window_pixels :: proc() -> [2]i32 {
	w, h := vk_render_size()
	return {w, h}
}

monitor_count :: proc() -> int {
	return vk_monitor_count()
}

monitor_name :: proc(monitor: int) -> string {
	return vk_monitor_name(monitor)
}

// A monitor's resolution, in pixels of its current video mode
monitor_size :: proc(monitor: int) -> [2]i32 {
	return vk_monitor_size(monitor)
}

set_clipboard :: proc(text: string) {
	vk_set_clipboard(text)
}

// The clipboard's text, in temporary memory
get_clipboard :: proc() -> string {
	return vk_get_clipboard()
}

// Switches between a window and a borderless one covering the monitor it's on
toggle_borderless :: proc() {
	vk_toggle_borderless()
}
