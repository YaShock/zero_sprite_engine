package engine

// The engine's settings from the environment, the same for every program built on it. Those of
// the window (this file) replace what the program asked for in InitOptions:
//   ZSE_SIZE=1600x900       the window's size (the virtual resolution stays, unless it follows
//                           the window, InitOptions.match_window)
//   ZSE_FULLSCREEN=on|off   fill a whole monitor, or start in a window
//   ZSE_MONITOR=1           which monitor it fills, by number or name (HDMI-A-1)
//   ZSE_VSYNC=on|off|auto   see VSync
// The others, where they are read:
//   ZSE_FIXED_DT, ZSE_AUTOPLAY, ZSE_SHOT, ZSE_SHOT_FRAMES, ZSE_SHOT_FILE    engine.odin
//   ZSE_PROFILE, ZSE_PROFILE_SECONDS, _WARMUP, _OVERLAY, _REPORT            profiler.odin
//   ZSE_KEYS input.odin   ZSE_SOUND sound.odin   ZSE_FFMPEG film.odin
//   ZSE_GPU, ZSE_VALIDATE, ZSE_VERBOSE vk_device.odin   ZSE_CARD vk_limits.odin
//   ZSE_SHADER_CACHE vk_shaderc.odin   ZSE_SHADER_LOG slang_cache.odin
// The 3D world has its own, ZSE_WORLD_* (src/engine/world), and so has each demo, under its own
// name (TOWN_*, WOOD_*, TERRAIN_*, ROOM_*, ...).

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"

// A variable of the environment, "" if it isn't set (temporary memory)
env :: proc(name: string) -> string {
	return os.get_env(name, context.temp_allocator)
}

// What a program asked for, with the window's settings from the environment in place
@(private)
with_settings :: proc(init: InitOptions) -> InitOptions {
	init := init
	if size := env("ZSE_SIZE"); size != "" {
		if w, h, ok := parse_size(size); ok {
			init.width, init.height = w, h
		} else {
			fmt.eprintfln("ZSE_SIZE=%s: not a size such as 1600x900", size)
		}
	}
	switch env("ZSE_FULLSCREEN") {
	case "on":
		init.fullscreen = true
	case "off":
		init.fullscreen = false
	}
	switch env("ZSE_VSYNC") {
	case "on":
		init.vsync = .On
	case "off":
		init.vsync = .Off
	case "auto":
		init.vsync = .Auto
	}
	return init
}

@(private = "file")
parse_size :: proc(s: string) -> (w, h: i32, ok: bool) {
	parts := strings.split(s, "x", context.temp_allocator)
	if len(parts) != 2 {
		return
	}
	pw, okw := strconv.parse_int(parts[0])
	ph, okh := strconv.parse_int(parts[1])
	return i32(pw), i32(ph), okw && okh && pw > 0 && ph > 0
}

// The monitor ZSE_MONITOR names, for fill_monitor: -1, the one the window is on, if it names
// none (then it says which there are)
@(private)
monitor_setting :: proc() -> int {
	name := env("ZSE_MONITOR")
	if name == "" {
		return -1
	}
	monitor := find_monitor(name)
	if monitor < 0 {
		fmt.eprintfln("ZSE_MONITOR=%s: no such monitor; there are:", name)
		for i in 0 ..< monitor_count() {
			size := monitor_size(i)
			fmt.eprintfln("  %d  %s  %dx%d", i, monitor_name(i), size.x, size.y)
		}
	}
	return monitor
}
