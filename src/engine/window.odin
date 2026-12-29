package engine

// Input, time, monitors and the clipboard, for games and tools: raylib's on the OpenGL
// backend, GLFW's on the Vulkan backend (vk_window.odin). Keys and mouse buttons are raylib's
// enums, whose values are GLFW's.

import "core:strings"
import rl "vendor:raylib"

Key :: rl.KeyboardKey
MouseButton :: rl.MouseButton

// Whether a key is held
key_down :: proc(key: Key) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_key_state(key).down}}
	return rl.IsKeyDown(key)
}

// Whether a key went down since the last frame
key_pressed :: proc(key: Key) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_key_state(key).pressed}}
	return rl.IsKeyPressed(key)
}

// Whether a held key repeated since the last frame (the system's key repeat, for text input)
key_pressed_repeat :: proc(key: Key) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_key_state(key).repeated}}
	return rl.IsKeyPressedRepeat(key)
}

// Whether a key went up since the last frame
key_released :: proc(key: Key) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_key_state(key).released}}
	return rl.IsKeyReleased(key)
}

mouse_down :: proc(button: MouseButton) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_mouse_state(button).down}}
	return rl.IsMouseButtonDown(button)
}

mouse_pressed :: proc(button: MouseButton) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_mouse_state(button).pressed}}
	return rl.IsMouseButtonPressed(button)
}

mouse_released :: proc(button: MouseButton) -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_mouse_state(button).released}}
	return rl.IsMouseButtonReleased(button)
}

// How far the mouse wheel turned since the last frame (notches, up positive)
mouse_wheel :: proc() -> f32 {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_mouse_wheel()}}
	return rl.GetMouseWheelMove()
}

// The mouse in window coordinates (screen units from the window's top left corner); see
// mouse_position for virtual coordinates
window_mouse_position :: proc() -> Vector2 {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_mouse_position()}}
	return rl.GetMousePosition()
}

// The next character typed since the last frame, 0 when there are no more (call it until 0)
char_pressed :: proc() -> rune {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_char_pressed()}}
	return rune(rl.GetCharPressed())
}

// Real seconds since the window opened (not scene time, see time())
get_time :: proc() -> f64 {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_get_time()}}
	return rl.GetTime()
}

// Real seconds the last frame took (not scaled by set_time_scale)
frame_time :: proc() -> f32 {
	return gfx_frame_time()
}

// The window's size in screen units
window_size :: proc() -> Vector2 {
	return gfx_screen_size()
}

monitor_count :: proc() -> int {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_monitor_count()}}
	return int(rl.GetMonitorCount())
}

monitor_name :: proc(monitor: int) -> string {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_monitor_name(monitor)}}
	return string(rl.GetMonitorName(i32(monitor)))
}

// A monitor's resolution, in pixels of its current video mode
monitor_size :: proc(monitor: int) -> [2]i32 {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_monitor_size(monitor)}}
	return {rl.GetMonitorWidth(i32(monitor)), rl.GetMonitorHeight(i32(monitor))}
}

set_clipboard :: proc(text: string) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_set_clipboard(text); return}}
	rl.SetClipboardText(strings.clone_to_cstring(text, context.temp_allocator))
}

// The clipboard's text, in temporary memory
get_clipboard :: proc() -> string {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_get_clipboard()}}
	return strings.clone(string(rl.GetClipboardText()), context.temp_allocator)
}

// Switches between a window and a borderless one covering the monitor it's on
toggle_borderless :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_toggle_borderless(); return}}
	rl.ToggleBorderlessWindowed()
}
