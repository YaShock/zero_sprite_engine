package engine

// The engine's Vulkan device for code that records its own commands beside the engine's (the
// 3D world, src/engine/world). Such code asks for what it needs of the GPU when the device is made
// (InitOptions.device), records into the frame's command buffer between begin_frame and
// end_frame (frame_commands), and shows its picture on a picture layer (set_layer_picture,
// show_picture), which the engine draws in z order with the others.

import "core:fmt"
import "core:strings"
import "vendor:glfw"
import vk "vendor:vulkan"

// What code beside the engine needs of the GPU (InitOptions.device); both are optional
DeviceHooks :: struct {
	// What a GPU lacks, in words; one that lacks something isn't picked
	lacks:   proc(physical: vk.PhysicalDevice) -> []string,
	// Called with the GPU picked, before the device is made: turns on more features and
	// extensions (the engine's own are on already)
	request: proc(physical: vk.PhysicalDevice, request: ^DeviceRequest),
}

DeviceRequest :: struct {
	features:   vk.PhysicalDeviceFeatures,
	vulkan11:   vk.PhysicalDeviceVulkan11Features,
	vulkan12:   vk.PhysicalDeviceVulkan12Features,
	vulkan13:   vk.PhysicalDeviceVulkan13Features,
	extensions: [dynamic]cstring, // beside the engine's
	next:       rawptr, // more feature structures, chained after these
	// Prints the driver's statistics of every compute and raster program made
	// (VK_KHR_pipeline_executable_properties)
	statistics: bool,
}

// The engine's window and device
VulkanContext :: struct {
	window:   glfw.WindowHandle,
	instance: vk.Instance,
	physical: vk.PhysicalDevice,
	device:   vk.Device,
	queue:    vk.Queue, // the one queue, for graphics, compute and presenting
	family:   u32,
	name:     string, // the GPU's
	features: vk.PhysicalDeviceFeatures, // turned on (DeviceHooks.request)
}

vulkan_context :: proc() -> VulkanContext {
	return {
		window = vk_window.handle,
		instance = vkx.instance,
		physical = vkx.physical,
		device = vkx.device,
		queue = vkx.queue,
		family = vkx.family,
		name = vkx.device_name,
		features = vkx.features,
	}
}

// The command buffer of the frame being recorded, outside rendering. What is recorded into it
// goes to the GPU with the engine's commands at end_frame, in the order recorded; the engine
// binds its own pipelines and state again after it.
frame_commands :: proc() -> vk.CommandBuffer {
	vk_end_rendering()
	vkx.bound = 0
	return vk_cmd()
}

// The slot of the frame being recorded (0 ..< FRAMES_IN_FLIGHT): the GPU has finished the last
// frame that had it, so what is kept per slot may be read and written again.
frame_slot :: proc() -> int {
	return vkx.frame
}

// Makes layer `z` show a picture that code beside the engine writes with its own commands
// (layer_picture), over the whole virtual screen, unblended. Its entities aren't drawn.
set_layer_picture :: proc(z: int) {
	scene.layers[z].picture = true
}

// The image of picture layer `z` to write this frame, made or remade at `width` × `height`:
// in TRANSFER_DST_OPTIMAL layout, its rows top first, with TRANSFER_DST and SAMPLED usage and
// the format R8G8B8A8_UNORM. Write it before end_frame; the engine waits for the writes before
// drawing it. Until then (or in a frame that doesn't write it) the layer shows the last picture.
layer_picture :: proc(z: int, width, height: i32) -> vk.Image {
	layer := &scene.layers[z]
	assert(layer.picture, "layer_picture: not a picture layer (set_layer_picture)")
	t := layer.image.texture
	if t.id == 0 || t.width != width || t.height != height {
		if t.id != 0 {
			vk_free_image(i32(t.id))
		}
		id := vk_create_image(width, height, .R8G8B8A8_UNORM, {.TRANSFER_DST, .SAMPLED}, .Nearest)
		layer.image = {
			id      = u32(id),
			texture = {u32(id), width, height},
		}
	}
	vk_transition(i32(layer.image.texture.id), .TRANSFER_DST_OPTIMAL)
	return vkx.images[layer.image.texture.id - 1].image
}

// The distances of picture layer `z` for this frame, made or remade at `width` × `height`: per
// pixel the distance along the ray of its 3D camera (set_layer_camera) to what it shows, at
// least 1e30 where it shows nothing; the format R32_SFLOAT, rows top first, in
// TRANSFER_DST_OPTIMAL layout. On a depth layer (set_layer_depth), the frames that write them
// also write the picture's depth, as vfx.depth does (t / (t + 1)), so the depth layers drawn
// after it hide behind what it shows.
layer_picture_depth :: proc(z: int, width, height: i32) -> vk.Image {
	layer := &scene.layers[z]
	assert(layer.picture, "layer_picture_depth: not a picture layer (set_layer_picture)")
	t := layer.distance
	if t.id == 0 || t.width != width || t.height != height {
		if t.id != 0 {
			vk_free_image(i32(t.id))
		}
		id := vk_create_image(width, height, .R32_SFLOAT, {.TRANSFER_DST, .SAMPLED}, .Nearest)
		layer.distance = {u32(id), width, height}
	}
	layer.distance_frame = engine.frame
	vk_transition(i32(layer.distance.id), .TRANSFER_DST_OPTIMAL)
	return vkx.images[layer.distance.id - 1].image
}

// Shows `img` on picture layer `z` this frame, in an image of `width` × `height` (stretched if it
// has another size). `distance`, if given, is an R32_SFLOAT image with the distances of what it
// shows (layer_picture_depth). Both are in GENERAL layout, written by compute passes of this
// frame; `img` is left in TRANSFER_SRC_OPTIMAL (image_save). A GPU pass, "picture".
show_picture :: proc(z: int, img: ^Image, width, height: i32, distance: ^Image = nil) {
	cmd := frame_commands()
	picture := layer_picture(z, width, height)
	image_barrier(
		cmd,
		img.image,
		.GENERAL,
		.TRANSFER_SRC_OPTIMAL,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.BLIT},
		{.TRANSFER_READ},
	)
	layers := vk.ImageSubresourceLayers {
		aspectMask = {.COLOR},
		layerCount = 1,
	}
	blit := vk.ImageBlit {
		srcSubresource = layers,
		srcOffsets     = {{}, {i32(img.extent.width), i32(img.extent.height), 1}},
		dstSubresource = layers,
		dstOffsets     = {{}, {width, height, 1}},
	}
	same := img.extent == {u32(width), u32(height)}
	vk.CmdBlitImage(
		cmd,
		img.image,
		.TRANSFER_SRC_OPTIMAL,
		picture,
		.TRANSFER_DST_OPTIMAL,
		1,
		&blit,
		.NEAREST if same else .LINEAR,
	)
	if d := distance; d != nil {
		depth := layer_picture_depth(z, i32(d.extent.width), i32(d.extent.height))
		image_barrier(
			cmd,
			d.image,
			.GENERAL,
			.TRANSFER_SRC_OPTIMAL,
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
			{.COPY},
			{.TRANSFER_READ},
		)
		region := vk.ImageCopy {
			srcSubresource = layers,
			dstSubresource = layers,
			extent         = {d.extent.width, d.extent.height, 1},
		}
		vk.CmdCopyImage(
			cmd,
			d.image,
			.TRANSFER_SRC_OPTIMAL,
			depth,
			.TRANSFER_DST_OPTIMAL,
			1,
			&region,
		)
		image_barrier(
			cmd,
			d.image,
			.TRANSFER_SRC_OPTIMAL,
			.GENERAL,
			{.COPY},
			{.TRANSFER_READ},
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
		)
	}
	gpu_pass("picture")
}

// Draws a picture layer's image over the virtual screen (render_entities), and its depth if it
// is a depth layer and its distances were written this frame
@(private)
draw_layer_picture :: proc(layer: ^Layer) {
	t := layer.image.texture
	if t.id == 0 {
		return
	}
	depth := layer.depth && layer.distance.id != 0 && layer.distance_frame == engine.frame
	if depth {
		gfx_set_depth(true)
		gfx_begin_image_shader(.Picture, {history = layer.distance.id})
	}
	gfx_begin_blend(.Replace)
	gfx_draw_texture_pro(
		t,
		{0, 0, f32(t.width), f32(t.height)},
		{0, 0, engine.width, engine.height},
		{},
		0,
		WHITE,
	)
	gfx_end_blend(.Replace)
	if depth {
		gfx_end_image_shader()
		gfx_set_depth(false)
	}
	gpu_timer.dirty = true
}

// The GPUs that lack what DeviceHooks.lacks names, said on stderr; whether `physical` may be
// picked (pick_device)
@(private)
device_will_do :: proc(hooks: DeviceHooks, physical: vk.PhysicalDevice, name: string) -> bool {
	if hooks.lacks == nil {
		return true
	}
	lacks := hooks.lacks(physical)
	for l in lacks {
		fmt.eprintfln("%s lacks %s", name, l)
	}
	return len(lacks) == 0
}

// The profiler's row of a GPU pass (gpu_pass), timed from the previous timestamp: with the looks,
// as "<name> (gpu pass)"
@(private)
profile_pass :: proc(name: string) {
	if !gpu_timer.active {
		return
	}
	index := -1
	for n, i in profiler.pass_names {
		if n == name {
			index = i
			break
		}
	}
	if index < 0 {
		index = len(profiler.pass_names)
		append(&profiler.pass_names, strings.clone(name))
		append(&profiler.passes, LookStats{})
	}
	gpu_stamp(-2 - index, 0)
}
