// NME's Vulkan base, on the engine's window and device (src/engine/vulkan.odin): the world asks
// the engine for the features it needs, records its frame into the engine's command buffer and
// copies its picture onto the engine's picture layer, which the engine draws and shows.
//
// The frame is compute passes writing storage images, and frame_end copies the final image to
// the picture layer. Raster is a tool, not content (eng.raster_draw: the shapes' box faces drawn
// as the places to meet them exactly); never triangles.
package gpu

import eng "../.."
import "core:fmt"
import "core:os"
import "core:time"
import "vendor:glfw"
import vk "vendor:vulkan"

FRAMES_IN_FLIGHT :: 2 // the engine's (VulkanContext.frames)
// The engine's layers over the world's window (gpu.init):
PICTURE_LAYER :: 0 // the world's picture, and its depth when the world shares it (picture_distance)
LOOKS_LAYER :: 1 // the engine's looks in the world: a depth layer, through camera 0, the world's camera (set_camera)
TEXT_LAYER :: 2 // text and 2D over all of it (text.odin)

Gpu :: struct {
	window:          glfw.WindowHandle, // the engine's
	device_name:     string,
	extent:          vk.Extent2D, // the window's pixels, as the world was opened
	vsync:           bool,
	pace:            Pace, // pace.odin
	slot:            int, // frame slot in flight (the engine's)
	cmd:             vk.CommandBuffer, // the frame's command buffer (the engine's), between frame_begin and frame_end
	on_timings:      proc(g: ^Gpu, names: []string, ms: []f64), // called with last finished frame's pass times
	fragment_writes: bool, // programs that draw may write images too
	shader_clock:    bool, // NME_STATS=clock: VK_KHR_shader_clock on (scene_march_clock)
	user:            rawptr,
	input:           Input, // input.odin
	gpu_ms:          f64, // the last finished frame's GPU time (its stamps' sum)
	texts:           [dynamic]int, // the engine's entities of the text grids (text.odin)
	distance:        ^eng.Image, // the frame's distances to share with the engine this frame (picture_distance)
}

Settings :: struct {
	title:      cstring,
	width:      i32,
	height:     i32,
	fullscreen: bool, // the whole of a monitor (NME_MONITOR: which, by number or name; else the one the window is on)
	borderless: bool, // the same (the engine's windows fill a monitor without a frame either way)
	vsync:      bool,
	late:       bool, // NME_VSYNC=late: Vsync with each frame begun as late as can be; not in the engine yet, so plain Vsync (pace.odin)
}

// What the device was made with (device_request), for init
@(private)
made: struct {
	stats, clock: bool, // asked for
}

// Blender's AgX with a look (contrast, white point; 1 and 1 for AgX Base), as the engine bakes
// and caches it (eng.agx_table_data): 57³ nodes of r, g, b, red fastest
agx_table :: proc(contrast, white: f64) -> []f32 {
	return eng.agx_table_data({contrast, white})
}

env :: proc(key: string) -> string {
	return os.get_env(key, context.temp_allocator)
}

// Opens the engine's window and device for the world (eng.init_context) and readies the
// world's own parts of it: its input, its pace and its shaders.
init :: proc(g: ^Gpu, s: Settings) {
	// The engine's settings for repeatable frames serve the world's clock too (frame.odin)
	if env("NME_FIXED_DT") == "" && env("ZSE_FIXED_DT") != "" do os.set_env("NME_FIXED_DT", env("ZSE_FIXED_DT"))
	if env("NME_VALIDATE") == "on" do os.set_env("ZSE_VALIDATE", "on") // (the engine makes the device)
	g.shader_clock = env("NME_STATS") == "clock"
	made.stats, made.clock = env("NME_SHADER_STATS") == "on", g.shader_clock
	g.vsync = s.vsync || s.late
	eng.init_context(
		{
			title = string(s.title),
			width = s.width,
			height = s.height,
			vsync = .On if g.vsync else .Off,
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
		if name := env("NME_MONITOR"); name != "" {
			monitor = eng.find_monitor(name)
			if monitor < 0 do fmt.eprintfln("NME_MONITOR=%s: no such monitor", name)
		}
		eng.fill_monitor(monitor)
		// The world's images take the window's size when it opens: wait until the window has it
		want := eng.monitor_size(max(monitor, 0))
		for _ in 0 ..< 100 {
			glfw.PollEvents()
			if w, h := glfw.GetFramebufferSize(eng.vulkan_context().window); w == want.x && h == want.y do break
			time.sleep(5 * time.Millisecond)
		}
	}

	c := eng.vulkan_context()
	g.window, g.device_name = c.window, c.name
	assert(c.frames == FRAMES_IN_FLIGHT)
	g.fragment_writes = bool(c.features.fragmentStoresAndAtomics)
	card_print()
	w, h := glfw.GetFramebufferSize(g.window)
	g.extent = {u32(w), u32(h)}
	pace_open(g)

	// the shaders that are stale, all at once (shaders.odin), before the programs ask for them one by one
	precompile_shaders(all_shader_files())
}

// What the world needs of the device beside what the engine turns on (eng.DeviceHooks)
@(private)
device_request :: proc(physical: vk.PhysicalDevice, r: ^eng.DeviceRequest) {
	r.vulkan13.maintenance4 = true
	r.vulkan11.shaderDrawParameters = true // Slang's SV_InstanceID / SV_VertexID read the base instance and vertex
	r.features.shaderStorageImageExtendedFormats = true
	has: vk.PhysicalDeviceFeatures // (the terrain test's far circle alone; what the world can't do without: card.odin)
	vk.GetPhysicalDeviceFeatures(physical, &has)
	r.features.shaderStorageImageReadWithoutFormat = has.shaderStorageImageReadWithoutFormat
	r.features.shaderStorageImageWriteWithoutFormat = has.shaderStorageImageWriteWithoutFormat
	r.features.fragmentStoresAndAtomics = has.fragmentStoresAndAtomics // (a fire's smoke marks its pixels for the upscaler; without it none is drawn)
	r.features.samplerAnisotropy = has.samplerAnisotropy // (without it slanted grass is softer)
	if eng.device_has(physical, vk.EXT_MEMORY_BUDGET_EXTENSION_NAME) do append(&r.extensions, vk.EXT_MEMORY_BUDGET_EXTENSION_NAME)
	// NME_SHADER_STATS=on: the driver's statistics of each compute program (registers etc.)
	r.statistics = made.stats
	// NME_STATS=clock: shaders may read the warp's clock (VK_KHR_shader_clock)
	@(static) fclk: vk.PhysicalDeviceShaderClockFeaturesKHR
	if made.clock {
		fclk = {
			sType               = .PHYSICAL_DEVICE_SHADER_CLOCK_FEATURES_KHR,
			pNext               = r.next,
			shaderSubgroupClock = true,
		}
		r.next = &fclk
		append(&r.extensions, vk.KHR_SHADER_CLOCK_EXTENSION_NAME)
	}
}

has_layer :: proc(name: string) -> bool {
	n: u32
	vk.EnumerateInstanceLayerProperties(&n, nil)
	props := make([]vk.LayerProperties, n, context.temp_allocator)
	vk.EnumerateInstanceLayerProperties(&n, raw_data(props))
	for &p in props {
		if string(cstring(&p.layerName[0])) == name do return true
	}
	return false
}

// Closes the engine (eng.close_context), after everything made on its device is destroyed
shutdown :: proc(g: ^Gpu) {
	eng.wait_idle()
	delete(g.texts)
	eng.close_context()
}
