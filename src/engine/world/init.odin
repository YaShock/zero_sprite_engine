// Opening the engine for a world: its window, and a device with what the world needs of it
// (card.odin). The world records its frame into the engine's command buffer and shows its
// picture on one of the engine's picture layers (frame.odin).
//
// The frame is compute passes writing storage images. Raster is a tool, not content
// (eng.raster_draw: the shapes' box faces drawn as the places to meet them exactly); never
// triangles.
package world

import eng ".."
import "core:fmt"
import "core:os"
import "shaders"
import vk "vendor:vulkan"

// The engine's layers over the world's window (init):
PICTURE_LAYER :: 0 // the world's picture, and its depth when the world shares it (share_depth)
LOOKS_LAYER :: 1 // the engine's looks in the world: a depth layer, through camera 0, the world's camera (set_looks_camera)
TEXT_LAYER :: 2 // text and 2D over all of it (eng.add_text_grid)

// The window's pixels as init left it: a world's pictures are made for this size
@(private)
window: vk.Extent2D

window_extent :: proc() -> vk.Extent2D {return window}

Settings :: struct {
	title:      cstring,
	width:      i32,
	height:     i32,
	fullscreen: bool, // the whole of a monitor (NME_MONITOR: which, by number or name; else the one the window is on)
	borderless: bool, // the same (the engine's windows fill a monitor without a frame either way)
	vsync:      bool,
}

// Opens the engine's window and device for the world (eng.init_context) and readies the
// world's own part of it: its shaders.
init :: proc(s: Settings) {
	// NME's names of the engine's settings
	if v := eng.env("NME_FIXED_DT"); v != "" do os.set_env("ZSE_FIXED_DT", v)
	if v := eng.env("NME_PROFILE_SECONDS"); v != "" { 	// (the scene as it is set up, measured without the overlay)
		os.set_env("ZSE_PROFILE_SECONDS", v)
		if eng.env("ZSE_PROFILE_OVERLAY") == "" do os.set_env("ZSE_PROFILE_OVERLAY", "off")
	}
	if v := eng.env("NME_PROFILE_WARMUP"); v != "" do os.set_env("ZSE_PROFILE_WARMUP", v)
	if v := eng.env("NME_KEYS"); v != "" do os.set_env("ZSE_KEYS", v)
	if v := eng.env("NME_SOUND"); v != "" do os.set_env("ZSE_SOUND", v)
	if v := eng.env("NME_FFMPEG"); v != "" do os.set_env("ZSE_FFMPEG", v)
	if v := eng.env("NME_SHADER_LOG"); v != "" do os.set_env("ZSE_SHADER_LOG", v)
	if eng.env("NME_VALIDATE") == "on" do os.set_env("ZSE_VALIDATE", "on") // (the engine makes the device)
	eng.init_context(
		{
			title = string(s.title),
			width = s.width,
			height = s.height,
			vsync = .On if s.vsync else .Off,
			match_window = true, // the virtual screen is the window's pixels
			num_layers = TEXT_LAYER + 1,
			no_shader_manifest = true, // (the world compiles no looks)
			device = {lacks = card_lacks, request = device_request},
		},
	)
	eng.set_layer_picture(PICTURE_LAYER)
	eng.set_layer_depth(PICTURE_LAYER, true) // (its depth when the world shares its distances)
	eng.set_layer_depth(LOOKS_LAYER, true)
	if s.fullscreen || s.borderless {
		monitor := -1
		if name := eng.env("NME_MONITOR"); name != "" {
			monitor = eng.find_monitor(name)
			if monitor < 0 do fmt.eprintfln("NME_MONITOR=%s: no such monitor", name)
		}
		eng.fill_monitor(monitor, wait = true) // (the world's images take the window's size when it opens)
	}
	card_print()
	size := eng.window_pixels()
	window = {u32(size.x), u32(size.y)}
	shaders.precompile() // the stale ones, all at once, before the programs ask for them one by one
}

// Closes the engine (eng.close_context), after everything made on its device is destroyed
shutdown :: proc() {
	eng.wait_idle()
	if eng.profiling() do disk_row()
	eng.close_context()
}
