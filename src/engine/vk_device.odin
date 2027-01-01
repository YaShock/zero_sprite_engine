package engine

// The renderer's device, frames and images (see gfx.odin for what it implements). It draws as
// the engine's earlier OpenGL renderer (raylib) did, so that frames stayed the same pixel for
// pixel when it replaced it:
//
// - Everything is drawn with raylib's matrices (y down, onto rows that count up), so every
//   image holds its rows bottom-up, as GL's did: textures, render targets, and the screen,
//   which is an image of its own, blitted upside down onto the swapchain at the end of the
//   frame. Sampling, gl_FragCoord and copies keep the meaning they had on OpenGL.
// - One command buffer is always open: the current frame's, begun when the previous one was
//   submitted (the first at startup), so uploads and draws can be recorded at any time.
//   Drawing into an image starts dynamic rendering lazily; anything that must happen outside
//   it (layout transitions, copies, uploads) ends it, and the next draw resumes it.
// - Each image's layout is tracked and changed where needed, with full barriers.
// - Per-frame data (instance records, the frame block, 2D vertices, uploads) goes into a
//   ring of host-visible buffers owned by the frame; FRAMES_IN_FLIGHT frames are in flight, and
//   whatever is unloaded is destroyed once the GPU is done with the frame that last used it.
// - Descriptors are pushed per draw (VK_KHR_push_descriptor), with one pipeline layout for
//   every shader.

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "vendor:glfw"
import vk "vendor:vulkan"

// Frames the CPU and the GPU work on at once (frame_slot)
FRAMES_IN_FLIGHT :: 2

// Bytes of uniform data a look's draw binds of its instance records (vfx/glsl/header_vk.glsl)
@(private)
VK_INSTANCE_WINDOW :: INSTANCE_VEC4S * size_of([4]f32)

@(private)
VK_QUERIES :: 8192 // timestamps per frame (see gpu_stamp)

@(private)
VkSamplerKind :: enum {
	Nearest, // raylib's default (and the font's): nearest texel, repeating
	Linear, // raylib's BILINEAR filter, repeating: 8-bit targets
	Linear_Clamp, // float targets (vk_load_target)
}

@(private)
VkImage :: struct {
	image:   vk.Image,
	memory:  vk.DeviceMemory,
	view:    vk.ImageView,
	format:  vk.Format,
	width:   i32,
	height:  i32,
	layout:  vk.ImageLayout,
	sampler: VkSamplerKind,
	live:    bool,
	depth:   i32, // a color image's depth image, made when a depth layer first draws into it; 0 = none
	stale:   bool, // the depth image is to be cleared the next time it's used (the image was cleared)
	samples: u8, // per pixel: > 1 for a multisampled image (vk_load_target), only resolved, never sampled
}

@(private)
VK_DEPTH_FORMAT :: vk.Format.D32_SFLOAT

// A host-visible buffer of a frame's ring
@(private)
VkChunk :: struct {
	buffer: vk.Buffer,
	memory: vk.DeviceMemory,
	mapped: [^]u8,
	size:   int,
}

@(private)
VkRing :: struct {
	chunks:  [dynamic]VkChunk,
	current: int,
	offset:  int,
}

// Something to destroy once the frame that may still use it has finished
@(private)
VkGarbage :: struct {
	image:    vk.Image,
	view:     vk.ImageView,
	memory:   vk.DeviceMemory,
	buffer:   vk.Buffer,
	pipeline: vk.Pipeline,
	module:   vk.ShaderModule,
}

@(private)
VkFrame :: struct {
	cmd:      vk.CommandBuffer,
	fence:    vk.Fence,
	acquired: vk.Semaphore,
	ring:     VkRing,
	garbage:  [dynamic]VkGarbage,
}

// Where a draw's uniform data is
@(private)
VkBufferRange :: struct {
	buffer: vk.Buffer,
	offset: int,
}

@(private)
VkState :: struct {
	instance:        vk.Instance,
	messenger:       vk.DebugUtilsMessengerEXT,
	surface:         vk.SurfaceKHR,
	physical:        vk.PhysicalDevice,
	device:          vk.Device,
	queue:           vk.Queue,
	family:          u32,
	props:           vk.PhysicalDeviceProperties,
	memory:          vk.PhysicalDeviceMemoryProperties,
	ring_memory:     u32, // the memory type of ring buffers
	features:        vk.PhysicalDeviceFeatures, // turned on
	statistics:      bool, // of every program made (DeviceRequest.statistics)
	device_name:     string,
	timestamp_mask:  u64,

	// Presentation
	swapchain:       vk.SwapchainKHR,
	swap_format:     vk.Format,
	swap_extent:     vk.Extent2D,
	swap_images:     [dynamic]vk.Image,
	swap_done:       [dynamic]vk.Semaphore, // per swapchain image: rendered, may be presented
	swap_vsync:      bool, // what the swapchain was made with
	vsync:           bool, // what it should be made with
	pool:            vk.CommandPool,
	frames:          [FRAMES_IN_FLIGHT]VkFrame,
	frame:           int,
	images:          [dynamic]VkImage, // texture ids are indices + 1
	free_images:     [dynamic]int,
	screen:          i32, // the screen image's texture id
	screen_float:    bool, // whether it should be half-float (gfx_set_screen_float)
	white:           Texture, // 1 × 1, for rectangles and lines
	samplers:        [VkSamplerKind]vk.Sampler,
	set_layout:      vk.DescriptorSetLayout,
	layout:          vk.PipelineLayout,
	pipeline_cache:  vk.PipelineCache,
	pipelines:       map[VkPipelineKey]vk.Pipeline,
	programs:        [dynamic]VkProgram, // look shaders: ids are indices + 1
	look_vertex:     [2]vk.ShaderModule, // vertex_vk.glsl, vertex_instanced_vk.glsl
	sprite_vertex:   vk.ShaderModule,
	sprite_fragment: [ImageShader]vk.ShaderModule,
	queries:         [GPU_FRAMES_IN_FLIGHT]vk.QueryPool,

	// Recording
	target:          i32, // the texture id drawn into
	rendering:       bool,
	depth:           bool, // rendering with the target's depth image (vk_set_depth)
	depth_on:        bool, // the rendering under way has it
	scissor:         Maybe([4]i32), // x, y, w, h in the target's rows (bottom-up, as GL's)
	modelview:       [16]f32,
	projection:      [16]f32,
	blend:           BlendMode,
	color_blend:     bool,
	image_shader:    ImageShader,
	image_params:    ImageShaderParams,
	batch:           VkBatch,
	bound:           vk.Pipeline,
	instances:       VkBufferRange, // the records last uploaded (upload_instances)
	frame_block:     VkBufferRange,
	frame_block_of:  int, // the engine frame frame_block was written in
	scene:           VkBufferRange, // the 3D scene's values (set_scene_3d), and their size
	scene_size:      int,
	scene_of:        int, // the engine frame they were written in

	// Programs of a program's own (vk_compute.odin)
	program_cache:   vk.PipelineCache, // what they were made as: one made again (a scene reloaded) is ready at once
	written:         int, // bytes buffer_write and image_write sent this frame
}

@(private)
vkx: VkState

@(private)
vk_check :: proc(r: vk.Result, what: string, loc := #caller_location) {
	if r != .SUCCESS {
		fmt.panicf("Vulkan: %s failed: %v", what, r, loc = loc)
	}
}

@(private)
IDENTITY :: [16]f32{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}

// rlgl's rlMatrixMultiply, on matrices as raylib's m0..m15 (column-major, as GL takes them)
@(private)
mat_mul :: proc(l, r: [16]f32) -> (m: [16]f32) {
	for row in 0 ..< 4 {
		for col in 0 ..< 4 {
			m[row * 4 + col] =
				l[row * 4 + 0] * r[0 * 4 + col] +
				l[row * 4 + 1] * r[1 * 4 + col] +
				l[row * 4 + 2] * r[2 * 4 + col] +
				l[row * 4 + 3] * r[3 * 4 + col]
		}
	}
	return
}

// rlOrtho(0, w, h, 0, 0, 1), as raylib sets up the screen and each render texture
@(private)
ortho :: proc(w, h: i32) -> (m: [16]f32) {
	rl_ := f32(w)
	tb := -f32(h)
	fn := f32(1)
	m[0] = 2 / rl_
	m[5] = 2 / tb
	m[10] = -2 / fn
	m[12] = -f32(w) / rl_
	m[13] = -f32(h) / tb
	m[14] = -1 / fn
	m[15] = 1
	return
}

// The modelview and projection as one matrix (as raylib's batch does), with z sent to 0:
// GL clips z to -1..1, Vulkan to 0..1, and raylib's projection puts the 2D plane at -1.
@(private)
vk_mvp :: proc() -> [16]f32 {
	m := mat_mul(vkx.modelview, vkx.projection)
	m[2], m[6], m[10], m[14] = 0, 0, 0, 0
	return m
}

// The projection alone, z sent to 0 likewise: looks multiply the two in the vertex shader,
// as on the GL backend, so their vertices land on exactly the same positions
@(private)
vk_projection :: proc() -> [16]f32 {
	m := vkx.projection
	m[2], m[6], m[10], m[14] = 0, 0, 0, 0
	return m
}

// ---------------------------------------------------------------------------------------
// Startup and shutdown

@(private)
vk_open_window :: proc(init: InitOptions) {
	vk_create_window(init)
	vk.load_proc_addresses_global(rawptr(glfw.GetInstanceProcAddress))
	validate := os.get_env("ZSE_VALIDATE", context.temp_allocator) == "on"

	// Instance
	extensions := make([dynamic]cstring, context.temp_allocator)
	append(&extensions, ..glfw.GetRequiredInstanceExtensions())
	layers := make([dynamic]cstring, context.temp_allocator)
	if validate {
		append(&extensions, vk.EXT_DEBUG_UTILS_EXTENSION_NAME)
		append(&layers, "VK_LAYER_KHRONOS_validation")
	}
	app := vk.ApplicationInfo {
		sType            = .APPLICATION_INFO,
		pApplicationName = strings.clone_to_cstring(init.title, context.temp_allocator),
		pEngineName      = "Zero Sprite Engine",
		apiVersion       = vk.API_VERSION_1_3,
	}
	vk_check(
		vk.CreateInstance(
			&vk.InstanceCreateInfo {
				sType = .INSTANCE_CREATE_INFO,
				pApplicationInfo = &app,
				enabledExtensionCount = u32(len(extensions)),
				ppEnabledExtensionNames = raw_data(extensions),
				enabledLayerCount = u32(len(layers)),
				ppEnabledLayerNames = raw_data(layers),
			},
			nil,
			&vkx.instance,
		),
		"vkCreateInstance",
	)
	vk.load_proc_addresses_instance(vkx.instance)
	if validate {
		info := vk.DebugUtilsMessengerCreateInfoEXT {
			sType           = .DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT,
			messageSeverity = {.WARNING, .ERROR},
			messageType     = {.GENERAL, .VALIDATION, .PERFORMANCE},
			pfnUserCallback = on_message,
		}
		vk_check(
			vk.CreateDebugUtilsMessengerEXT(vkx.instance, &info, nil, &vkx.messenger),
			"vkCreateDebugUtilsMessengerEXT",
		)
	}
	vk_check(
		glfw.CreateWindowSurface(vkx.instance, vk_window.handle, nil, &vkx.surface),
		"glfwCreateWindowSurface",
	)

	pick_device(init.gpu, ODIN_OS == .Windows && !init.gpu_over_os, init.device)
	vk.GetPhysicalDeviceProperties(vkx.physical, &vkx.props)
	vkx.props.limits = device_limits(vkx.physical)
	vk.GetPhysicalDeviceMemoryProperties(vkx.physical, &vkx.memory)
	init_gpu_memory()
	vkx.device_name = strings.clone(string(cstring(&vkx.props.deviceName[0])))
	if validate || os.get_env("ZSE_VERBOSE", context.temp_allocator) == "on" {
		fmt.eprintln("Vulkan:", vkx.device_name)
	}
	limits := vkx.props.limits
	assert(
		limits.maxUniformBufferRange >= VK_INSTANCE_WINDOW,
		"the GPU's uniform buffers are too small for the instance records",
	)
	assert(
		limits.maxPushConstantsSize >= 160,
		"the GPU has too few push constants (a look draw takes 160 bytes)",
	)
	instances.align = max(int(limits.minUniformBufferOffsetAlignment) / size_of([4]f32), 1)

	// Device: one queue for graphics and presenting
	priority: f32 = 1
	queue_info := vk.DeviceQueueCreateInfo {
		sType            = .DEVICE_QUEUE_CREATE_INFO,
		queueFamilyIndex = vkx.family,
		queueCount       = 1,
		pQueuePriorities = &priority,
	}
	// The engine's features and extensions, and those code beside it asks for (vulkan.odin)
	request := DeviceRequest {
		vulkan13 = {dynamicRendering = true, synchronization2 = true},
		extensions = make([dynamic]cstring, context.temp_allocator),
	}
	append(
		&request.extensions,
		vk.KHR_SWAPCHAIN_EXTENSION_NAME,
		vk.KHR_PUSH_DESCRIPTOR_EXTENSION_NAME,
	)
	if init.device.request != nil {
		init.device.request(vkx.physical, &request)
	}
	vkx.features, vkx.statistics = request.features, request.statistics
	statistics := vk.PhysicalDevicePipelineExecutablePropertiesFeaturesKHR {
		sType                  = .PHYSICAL_DEVICE_PIPELINE_EXECUTABLE_PROPERTIES_FEATURES_KHR,
		pNext                  = request.next,
		pipelineExecutableInfo = true,
	}
	if request.statistics {
		request.next = &statistics
		append(&request.extensions, vk.KHR_PIPELINE_EXECUTABLE_PROPERTIES_EXTENSION_NAME)
	}
	request.vulkan13.sType, request.vulkan13.pNext =
		.PHYSICAL_DEVICE_VULKAN_1_3_FEATURES, request.next
	request.vulkan12.sType, request.vulkan12.pNext =
		.PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &request.vulkan13
	request.vulkan11.sType, request.vulkan11.pNext =
		.PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &request.vulkan12
	features := vk.PhysicalDeviceFeatures2 {
		sType    = .PHYSICAL_DEVICE_FEATURES_2,
		pNext    = &request.vulkan11,
		features = request.features,
	}
	device_extensions := request.extensions[:]
	vk_check(
		vk.CreateDevice(
			vkx.physical,
			&vk.DeviceCreateInfo {
				sType = .DEVICE_CREATE_INFO,
				pNext = &features,
				queueCreateInfoCount = 1,
				pQueueCreateInfos = &queue_info,
				enabledExtensionCount = u32(len(device_extensions)),
				ppEnabledExtensionNames = raw_data(device_extensions),
			},
			nil,
			&vkx.device,
		),
		"vkCreateDevice",
	)
	vk.load_proc_addresses_device(vkx.device)
	vk.GetDeviceQueue(vkx.device, vkx.family, 0, &vkx.queue)
	vkx.ring_memory = find_memory(
		~u32(0),
		{.HOST_VISIBLE, .HOST_COHERENT, .DEVICE_LOCAL},
		{.HOST_VISIBLE, .HOST_COHERENT},
	)

	// Frames; the first is begun at once
	vk_check(
		vk.CreateCommandPool(
			vkx.device,
			&vk.CommandPoolCreateInfo {
				sType = .COMMAND_POOL_CREATE_INFO,
				flags = {.RESET_COMMAND_BUFFER},
				queueFamilyIndex = vkx.family,
			},
			nil,
			&vkx.pool,
		),
		"vkCreateCommandPool",
	)
	for &f in vkx.frames {
		vk_check(
			vk.AllocateCommandBuffers(
				vkx.device,
				&vk.CommandBufferAllocateInfo {
					sType = .COMMAND_BUFFER_ALLOCATE_INFO,
					commandPool = vkx.pool,
					level = .PRIMARY,
					commandBufferCount = 1,
				},
				&f.cmd,
			),
			"vkAllocateCommandBuffers",
		)
		vk_check(
			vk.CreateFence(
				vkx.device,
				&vk.FenceCreateInfo{sType = .FENCE_CREATE_INFO, flags = {.SIGNALED}},
				nil,
				&f.fence,
			),
			"vkCreateFence",
		)
		vk_check(
			vk.CreateSemaphore(
				vkx.device,
				&vk.SemaphoreCreateInfo{sType = .SEMAPHORE_CREATE_INFO},
				nil,
				&f.acquired,
			),
			"vkCreateSemaphore",
		)
	}
	for &q in vkx.queries {
		vk_check(
			vk.CreateQueryPool(
				vkx.device,
				&vk.QueryPoolCreateInfo {
					sType = .QUERY_POOL_CREATE_INFO,
					queryType = .TIMESTAMP,
					queryCount = VK_QUERIES,
				},
				nil,
				&q,
			),
			"vkCreateQueryPool",
		)
	}
	vk_start_frame()

	vkx.vsync = engine.vsync_on
	vkx.modelview = IDENTITY
	vkx.color_blend = true
	create_samplers()
	create_layouts()
	init_shaderc()
	init_pipeline_cache()
	vk_check(
		vk.CreatePipelineCache(
			vkx.device,
			&vk.PipelineCacheCreateInfo{sType = .PIPELINE_CACHE_CREATE_INFO},
			nil,
			&vkx.program_cache,
		),
		"vkCreatePipelineCache",
	)
	create_sprite_shaders()
	create_swapchain()
	vk_begin_target_id(vkx.screen)
	vkx.white = vk_load_texture_rgba8({255, 255, 255, 255}, 1, 1, .Nearest)
	default_font_pixels_ := default_font_pixels()
	default_font.texture = vk_load_texture_rgba8(
		default_font_pixels_,
		FONT_SIZE,
		FONT_SIZE,
		.Nearest,
	)
	vk_poll_input()

	on_message :: proc "system" (
		severity: vk.DebugUtilsMessageSeverityFlagsEXT,
		types: vk.DebugUtilsMessageTypeFlagsEXT,
		data: ^vk.DebugUtilsMessengerCallbackDataEXT,
		user: rawptr,
	) -> b32 {
		context = runtime.default_context()
		fmt.eprintln("Vulkan:", data.pMessage)
		return false
	}

	// The first device (in the loader's order, which puts the one driving the display first)
	// that can draw into the window; ZSE_GPU=<part of its name> picks another.
	// The GPU to draw with, among those with Vulkan 1.3 and VK_KHR_push_descriptor that can
	// draw into the window: ZSE_GPU's (a part of its name, or its kind: discrete, integrated,
	// virtual, cpu), else the first in the loader's order if `os_order` (Windows: the order
	// Windows prefers for the program), else the best kind for `preference`, ties in the
	// loader's order
	pick_device :: proc(preference: GpuPreference, os_order: bool, hooks: DeviceHooks) {
		Candidate :: struct {
			device: vk.PhysicalDevice,
			family: u32,
			bits:   u32, // timestamp bits of the family
			type:   vk.PhysicalDeviceType,
			name:   string,
		}
		count: u32
		vk.EnumeratePhysicalDevices(vkx.instance, &count, nil)
		devices := make([]vk.PhysicalDevice, count, context.temp_allocator)
		vk.EnumeratePhysicalDevices(vkx.instance, &count, raw_data(devices))
		candidates := make([dynamic]Candidate, context.temp_allocator)
		for d in devices {
			props: vk.PhysicalDeviceProperties
			vk.GetPhysicalDeviceProperties(d, &props)
			if props.apiVersion < vk.API_VERSION_1_3 ||
			   !device_has(d, vk.KHR_PUSH_DESCRIPTOR_EXTENSION_NAME) {
				continue
			}
			families: u32
			vk.GetPhysicalDeviceQueueFamilyProperties(d, &families, nil)
			family_props := make([]vk.QueueFamilyProperties, families, context.temp_allocator)
			vk.GetPhysicalDeviceQueueFamilyProperties(d, &families, raw_data(family_props))
			for f, i in family_props {
				present: b32
				vk.GetPhysicalDeviceSurfaceSupportKHR(d, u32(i), vkx.surface, &present)
				if f.queueFlags >= {.GRAPHICS, .COMPUTE} && present {
					name := strings.clone(
						string(cstring(&props.deviceName[0])),
						context.temp_allocator,
					)
					if !device_will_do(hooks, d, name) {
						break
					}
					append(
						&candidates,
						Candidate{d, u32(i), f.timestampValidBits, props.deviceType, name},
					)
					break
				}
			}
		}
		KIND_NAMES := [vk.PhysicalDeviceType]string {
			.OTHER          = "other",
			.INTEGRATED_GPU = "integrated",
			.DISCRETE_GPU   = "discrete",
			.VIRTUAL_GPU    = "virtual",
			.CPU            = "cpu",
		}
		wanted := strings.to_lower(
			os.get_env("ZSE_GPU", context.temp_allocator),
			context.temp_allocator,
		)
		best := -1
		if wanted != "" {
			for c, i in candidates {
				if wanted == KIND_NAMES[c.type] ||
				   strings.contains(strings.to_lower(c.name, context.temp_allocator), wanted) {
					best = i
					break
				}
			}
		} else if os_order {
			best = 0 if len(candidates) > 0 else -1
		} else {
			// Lower ranks first; a CPU (software rendering) always last
			rank :: proc(type: vk.PhysicalDeviceType, preference: GpuPreference) -> int {
				#partial switch type {
				case .DISCRETE_GPU:
					return 0 if preference == .High_Performance else 1
				case .INTEGRATED_GPU:
					return 1 if preference == .High_Performance else 0
				case .VIRTUAL_GPU:
					return 2
				case .CPU:
					return 4
				}
				return 3
			}
			for c, i in candidates {
				if best < 0 || rank(c.type, preference) < rank(candidates[best].type, preference) {
					best = i
				}
			}
		}
		if best < 0 {
			if wanted != "" {
				fmt.eprintfln(
					"ZSE_GPU=%s: no such GPU can draw into the window; these can:",
					wanted,
				)
				for c in candidates {
					fmt.eprintfln("  %s (%s)", c.name, KIND_NAMES[c.type])
				}
			}
			panic(
				"Vulkan: no GPU can draw into the window (with Vulkan 1.3 and VK_KHR_push_descriptor)",
			)
		}
		c := candidates[best]
		vkx.physical, vkx.family = c.device, c.family
		vkx.timestamp_mask = ~u64(0) if c.bits >= 64 else (u64(1) << c.bits) - 1
	}
}

@(private)
vk_close_window :: proc() {
	vk.DeviceWaitIdle(vkx.device)
	save_pipeline_cache()
	d := vkx.device
	for &f in vkx.frames {
		collect_garbage(&f)
		delete(f.garbage)
		for c in f.ring.chunks {
			vk.DestroyBuffer(d, c.buffer, nil)
			vk.FreeMemory(d, c.memory, nil)
		}
		delete(f.ring.chunks)
		vk.DestroyFence(d, f.fence, nil)
		vk.DestroySemaphore(d, f.acquired, nil)
	}
	for _, p in vkx.pipelines {
		vk.DestroyPipeline(d, p, nil)
	}
	delete(vkx.pipelines)
	for p in vkx.programs {
		vk.DestroyShaderModule(d, p.fragment, nil)
	}
	delete(vkx.programs)
	for m in vkx.look_vertex {
		vk.DestroyShaderModule(d, m, nil)
	}
	vk.DestroyShaderModule(d, vkx.sprite_vertex, nil)
	for m in vkx.sprite_fragment {
		vk.DestroyShaderModule(d, m, nil)
	}
	for img in vkx.images {
		if img.live {
			vk.DestroyImageView(d, img.view, nil)
			vk.DestroyImage(d, img.image, nil)
			vk.FreeMemory(d, img.memory, nil)
		}
	}
	delete(vkx.images)
	delete(vkx.free_images)
	for s in vkx.samplers {
		vk.DestroySampler(d, s, nil)
	}
	for q in vkx.queries {
		vk.DestroyQueryPool(d, q, nil)
	}
	destroy_swapchain(vkx.swapchain)
	for sem in vkx.swap_done {
		vk.DestroySemaphore(d, sem, nil)
	}
	delete(vkx.swap_images)
	delete(vkx.swap_done)
	close_pass_timer()
	vk.DestroyPipelineCache(d, vkx.pipeline_cache, nil)
	vk.DestroyPipelineCache(d, vkx.program_cache, nil)
	vk.DestroyPipelineLayout(d, vkx.layout, nil)
	vk.DestroyDescriptorSetLayout(d, vkx.set_layout, nil)
	vk.DestroyCommandPool(d, vkx.pool, nil)
	vk.DestroyDevice(d, nil)
	vk.DestroySurfaceKHR(vkx.instance, vkx.surface, nil)
	if vkx.messenger != 0 {
		vk.DestroyDebugUtilsMessengerEXT(vkx.instance, vkx.messenger, nil)
	}
	vk.DestroyInstance(vkx.instance, nil)
	delete(vkx.device_name)
	vkx = {}
	close_shaderc()
	vk_destroy_window()
}

@(private)
create_samplers :: proc() {
	make_sampler :: proc(filter: vk.Filter, address: vk.SamplerAddressMode) -> (s: vk.Sampler) {
		info := vk.SamplerCreateInfo {
			sType        = .SAMPLER_CREATE_INFO,
			magFilter    = filter,
			minFilter    = filter,
			mipmapMode   = .NEAREST,
			addressModeU = address,
			addressModeV = address,
			addressModeW = address,
			maxLod       = 0,
		}
		vk_check(vk.CreateSampler(vkx.device, &info, nil, &s), "vkCreateSampler")
		return
	}
	vkx.samplers[.Nearest] = make_sampler(.NEAREST, .REPEAT)
	vkx.samplers[.Linear] = make_sampler(.LINEAR, .REPEAT)
	vkx.samplers[.Linear_Clamp] = make_sampler(.LINEAR, .CLAMP_TO_EDGE)
}

// One pipeline layout for every shader: binding 0 the instance records, 1 the frame block,
// 2..4 textures (a look's data, layer and second layer; a 2D draw's texture at 2; a temporal
// layer's history and depth at 3 and 4), 5 the 3D scene (a storage buffer, set_scene_3d), 6
// a temporal layer's motion buffer, and 160 bytes of push constants (VkLookPush,
// VkSpritePush).
@(private)
create_layouts :: proc() {
	stages: vk.ShaderStageFlags = {.VERTEX, .FRAGMENT}
	bindings := []vk.DescriptorSetLayoutBinding {
		{binding = 0, descriptorType = .UNIFORM_BUFFER, descriptorCount = 1, stageFlags = stages},
		{binding = 1, descriptorType = .UNIFORM_BUFFER, descriptorCount = 1, stageFlags = stages},
		{
			binding = 2,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			descriptorCount = 1,
			stageFlags = stages,
		},
		{
			binding = 3,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			descriptorCount = 1,
			stageFlags = stages,
		},
		{
			binding = 4,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			descriptorCount = 1,
			stageFlags = stages,
		},
		{binding = 5, descriptorType = .STORAGE_BUFFER, descriptorCount = 1, stageFlags = stages},
		{
			binding = 6,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			descriptorCount = 1,
			stageFlags = stages,
		},
	}
	vk_check(
		vk.CreateDescriptorSetLayout(
			vkx.device,
			&vk.DescriptorSetLayoutCreateInfo {
				sType = .DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
				flags = {.PUSH_DESCRIPTOR_KHR},
				bindingCount = u32(len(bindings)),
				pBindings = raw_data(bindings),
			},
			nil,
			&vkx.set_layout,
		),
		"vkCreateDescriptorSetLayout",
	)
	push := vk.PushConstantRange {
		stageFlags = stages,
		offset     = 0,
		size       = size_of(VkLookPush),
	}
	vk_check(
		vk.CreatePipelineLayout(
			vkx.device,
			&vk.PipelineLayoutCreateInfo {
				sType = .PIPELINE_LAYOUT_CREATE_INFO,
				setLayoutCount = 1,
				pSetLayouts = &vkx.set_layout,
				pushConstantRangeCount = 1,
				pPushConstantRanges = &push,
			},
			nil,
			&vkx.layout,
		),
		"vkCreatePipelineLayout",
	)
}

// ---------------------------------------------------------------------------------------
// Presentation

@(private)
create_swapchain :: proc() {
	old := vkx.swapchain
	caps: vk.SurfaceCapabilitiesKHR
	vk_check(
		vk.GetPhysicalDeviceSurfaceCapabilitiesKHR(vkx.physical, vkx.surface, &caps),
		"vkGetPhysicalDeviceSurfaceCapabilitiesKHR",
	)
	w, h := vk_render_size()
	extent := caps.currentExtent
	if extent.width == max(u32) {
		extent = {u32(max(w, 1)), u32(max(h, 1))}
	}
	extent.width = clamp(extent.width, caps.minImageExtent.width, caps.maxImageExtent.width)
	extent.height = clamp(extent.height, caps.minImageExtent.height, caps.maxImageExtent.height)

	vkx.swapchain = 0
	if extent.width == 0 || extent.height == 0 || w == 0 || h == 0 {
		destroy_swapchain(old)
		if vkx.screen == 0 {
			make_screen_image(1, 1)
		}
		return // minimized: the screen image stays as it was, and nothing is presented
	}
	// The screen image, at the framebuffer's size
	if vkx.screen == 0 ||
	   vkx.images[vkx.screen - 1].width != i32(extent.width) ||
	   vkx.images[vkx.screen - 1].height != i32(extent.height) ||
	   vkx.images[vkx.screen - 1].format != screen_format() {
		make_screen_image(i32(extent.width), i32(extent.height))
	}

	count: u32
	vk.GetPhysicalDeviceSurfaceFormatsKHR(vkx.physical, vkx.surface, &count, nil)
	formats := make([]vk.SurfaceFormatKHR, count, context.temp_allocator)
	vk.GetPhysicalDeviceSurfaceFormatsKHR(vkx.physical, vkx.surface, &count, raw_data(formats))
	format := formats[0]
	for f in formats {
		// Not an sRGB format: colors are stored as they are, as on the GL backend
		if (f.format == .B8G8R8A8_UNORM || f.format == .R8G8B8A8_UNORM) &&
		   f.colorSpace == .SRGB_NONLINEAR {
			format = f
			break
		}
	}
	vk.GetPhysicalDeviceSurfacePresentModesKHR(vkx.physical, vkx.surface, &count, nil)
	modes := make([]vk.PresentModeKHR, count, context.temp_allocator)
	vk.GetPhysicalDeviceSurfacePresentModesKHR(vkx.physical, vkx.surface, &count, raw_data(modes))
	mode := vk.PresentModeKHR.FIFO
	if !vkx.vsync {
		for m in modes {
			if m == .IMMEDIATE {
				mode = .IMMEDIATE
			} else if m == .MAILBOX && mode != .IMMEDIATE {
				mode = .MAILBOX
			}
		}
	}
	image_count := caps.minImageCount + 1
	if caps.maxImageCount > 0 {
		image_count = min(image_count, caps.maxImageCount)
	}
	info := vk.SwapchainCreateInfoKHR {
		sType            = .SWAPCHAIN_CREATE_INFO_KHR,
		surface          = vkx.surface,
		minImageCount    = image_count,
		imageFormat      = format.format,
		imageColorSpace  = format.colorSpace,
		imageExtent      = extent,
		imageArrayLayers = 1,
		imageUsage       = {.TRANSFER_DST, .COLOR_ATTACHMENT},
		imageSharingMode = .EXCLUSIVE,
		preTransform     = caps.currentTransform,
		compositeAlpha   = {.OPAQUE} if .OPAQUE in caps.supportedCompositeAlpha else {.INHERIT},
		presentMode      = mode,
		clipped          = true,
		oldSwapchain     = old,
	}
	vk_check(vk.CreateSwapchainKHR(vkx.device, &info, nil, &vkx.swapchain), "vkCreateSwapchainKHR")
	destroy_swapchain(old)
	vkx.swap_format, vkx.swap_extent, vkx.swap_vsync = format.format, extent, vkx.vsync
	vk.GetSwapchainImagesKHR(vkx.device, vkx.swapchain, &count, nil)
	resize(&vkx.swap_images, int(count))
	vk.GetSwapchainImagesKHR(vkx.device, vkx.swapchain, &count, raw_data(vkx.swap_images))
	for s in vkx.swap_done {
		vk.DestroySemaphore(vkx.device, s, nil)
	}
	resize(&vkx.swap_done, int(count))
	for &s in vkx.swap_done {
		vk_check(
			vk.CreateSemaphore(
				vkx.device,
				&vk.SemaphoreCreateInfo{sType = .SEMAPHORE_CREATE_INFO},
				nil,
				&s,
			),
			"vkCreateSemaphore",
		)
	}
}

@(private)
destroy_swapchain :: proc(s: vk.SwapchainKHR) {
	if s != 0 {
		vk.DestroySwapchainKHR(vkx.device, s, nil)
	}
}

@(private)
vk_set_vsync :: proc(on: bool) {
	vkx.vsync = on
}

@(private)
vk_begin_drawing :: proc() {
	w, h := vk_render_size()
	screen := &vkx.images[vkx.screen - 1]
	visible := w > 0 && h > 0
	if visible &&
	   (vk_window.resized ||
			   vkx.vsync != vkx.swap_vsync ||
			   vkx.swapchain == 0 ||
			   screen.width != w ||
			   screen.height != h) {
		vk_end_rendering()
		vk.DeviceWaitIdle(vkx.device)
		vk_window.resized = false
		create_swapchain()
	} else if screen.format != screen_format() {
		make_screen_image(screen.width, screen.height) // the swapchain stays
	}
	vk_begin_target_id(vkx.screen)
}

// (Re)creates the screen image, w × h, in screen_format (the old one is destroyed once the
// frames in flight are done with it)
@(private)
make_screen_image :: proc(w, h: i32) {
	if vkx.screen != 0 {
		vk_free_image(vkx.screen)
	}
	vkx.screen = vk_create_image(
		w,
		h,
		screen_format(),
		{.COLOR_ATTACHMENT, .SAMPLED, .TRANSFER_SRC, .TRANSFER_DST},
		.Linear,
	)
}

// The screen image's format: 8-bit, or half-float for a scene drawn in linear light and tone
// mapped (set_layer_tone_map; the blit at present converts it)
@(private)
screen_format :: proc() -> vk.Format {
	return .R16G16B16A16_SFLOAT if vkx.screen_float else .R8G8B8A8_UNORM
}

// Presents the screen image and begins the next frame
@(private)
vk_end_drawing :: proc() {
	vk_end_rendering()
	f := &vkx.frames[vkx.frame]
	index: u32
	presenting := false
	if vkx.swapchain != 0 {
		#partial switch vk.AcquireNextImageKHR(
			vkx.device,
			vkx.swapchain,
			max(u64),
			f.acquired,
			0,
			&index,
		) {
		case .SUCCESS:
			presenting = true
		case .SUBOPTIMAL_KHR:
			presenting, vk_window.resized = true, true
		case .ERROR_OUT_OF_DATE_KHR:
			vk_window.resized = true
		case:
			panic("Vulkan: vkAcquireNextImageKHR failed")
		}
	}
	cmd := f.cmd
	if presenting {
		vk_transition(vkx.screen, .TRANSFER_SRC_OPTIMAL)
		swap := vkx.swap_images[index]
		layout_barrier(cmd, swap, .UNDEFINED, .TRANSFER_DST_OPTIMAL)
		// Upside down: the screen image's rows count up from the bottom
		sw, sh := i32(vkx.images[vkx.screen - 1].width), i32(vkx.images[vkx.screen - 1].height)
		ew, eh := i32(vkx.swap_extent.width), i32(vkx.swap_extent.height)
		region := vk.ImageBlit {
			srcSubresource = {aspectMask = {.COLOR}, layerCount = 1},
			srcOffsets = {{0, sh, 0}, {sw, 0, 1}},
			dstSubresource = {aspectMask = {.COLOR}, layerCount = 1},
			dstOffsets = {{0, 0, 0}, {ew, eh, 1}},
		}
		vk.CmdBlitImage(
			cmd,
			vkx.images[vkx.screen - 1].image,
			.TRANSFER_SRC_OPTIMAL,
			swap,
			.TRANSFER_DST_OPTIMAL,
			1,
			&region,
			.NEAREST,
		)
		layout_barrier(cmd, swap, .TRANSFER_DST_OPTIMAL, .PRESENT_SRC_KHR)
	}
	vk_check(vk.EndCommandBuffer(cmd), "vkEndCommandBuffer")
	wait := vk.SemaphoreSubmitInfo {
		sType     = .SEMAPHORE_SUBMIT_INFO,
		semaphore = f.acquired,
		stageMask = {.ALL_TRANSFER},
	}
	signal := vk.SemaphoreSubmitInfo {
		sType     = .SEMAPHORE_SUBMIT_INFO,
		semaphore = vkx.swap_done[index] if presenting else 0,
		stageMask = {.ALL_COMMANDS},
	}
	cmd_info := vk.CommandBufferSubmitInfo {
		sType         = .COMMAND_BUFFER_SUBMIT_INFO,
		commandBuffer = cmd,
	}
	submit := vk.SubmitInfo2 {
		sType                    = .SUBMIT_INFO_2,
		commandBufferInfoCount   = 1,
		pCommandBufferInfos      = &cmd_info,
		waitSemaphoreInfoCount   = 1 if presenting else 0,
		pWaitSemaphoreInfos      = &wait,
		signalSemaphoreInfoCount = 1 if presenting else 0,
		pSignalSemaphoreInfos    = &signal,
	}
	vk_check(vk.QueueSubmit2(vkx.queue, 1, &submit, f.fence), "vkQueueSubmit2")
	if presenting {
		present := vk.PresentInfoKHR {
			sType              = .PRESENT_INFO_KHR,
			waitSemaphoreCount = 1,
			pWaitSemaphores    = &vkx.swap_done[index],
			swapchainCount     = 1,
			pSwapchains        = &vkx.swapchain,
			pImageIndices      = &index,
		}
		#partial switch vk.QueuePresentKHR(vkx.queue, &present) {
		case .SUCCESS:
		case .SUBOPTIMAL_KHR, .ERROR_OUT_OF_DATE_KHR:
			vk_window.resized = true
		case:
			panic("Vulkan: vkQueuePresentKHR failed")
		}
	}
	vkx.frame = (vkx.frame + 1) % FRAMES_IN_FLIGHT
	vk_start_frame()
	vk_poll_input()
}

// Waits until the GPU is done with the frame's previous use, then begins its command buffer
@(private)
vk_start_frame :: proc() {
	f := &vkx.frames[vkx.frame]
	vk_check(vk.WaitForFences(vkx.device, 1, &f.fence, true, max(u64)), "vkWaitForFences")
	vk_check(vk.ResetFences(vkx.device, 1, &f.fence), "vkResetFences")
	collect_garbage(f)
	f.ring.current, f.ring.offset = 0, 0
	vkx.written = 0
	reset_pass_timer()
	vk.ResetCommandBuffer(f.cmd, {})
	vk_check(
		vk.BeginCommandBuffer(
			f.cmd,
			&vk.CommandBufferBeginInfo {
				sType = .COMMAND_BUFFER_BEGIN_INFO,
				flags = {.ONE_TIME_SUBMIT},
			},
		),
		"vkBeginCommandBuffer",
	)
	vkx.rendering = false
	vkx.bound = 0
	vkx.frame_block_of = -1
	vkx.scene_of = -1
}

// Submits what has been recorded and waits for it, then goes on recording (for reading back)
@(private)
vk_submit_and_wait :: proc() {
	vk_end_rendering()
	f := &vkx.frames[vkx.frame]
	vk_check(vk.EndCommandBuffer(f.cmd), "vkEndCommandBuffer")
	cmd_info := vk.CommandBufferSubmitInfo {
		sType         = .COMMAND_BUFFER_SUBMIT_INFO,
		commandBuffer = f.cmd,
	}
	vk_check(
		vk.QueueSubmit2(
			vkx.queue,
			1,
			&vk.SubmitInfo2 {
				sType = .SUBMIT_INFO_2,
				commandBufferInfoCount = 1,
				pCommandBufferInfos = &cmd_info,
			},
			f.fence,
		),
		"vkQueueSubmit2",
	)
	vk_check(vk.WaitForFences(vkx.device, 1, &f.fence, true, max(u64)), "vkWaitForFences")
	vk_check(vk.ResetFences(vkx.device, 1, &f.fence), "vkResetFences")
	vk.ResetCommandBuffer(f.cmd, {})
	vk_check(
		vk.BeginCommandBuffer(
			f.cmd,
			&vk.CommandBufferBeginInfo {
				sType = .COMMAND_BUFFER_BEGIN_INFO,
				flags = {.ONE_TIME_SUBMIT},
			},
		),
		"vkBeginCommandBuffer",
	)
	vkx.bound = 0
}

@(private)
vk_cmd :: proc() -> vk.CommandBuffer {
	return vkx.frames[vkx.frame].cmd
}

@(private)
collect_garbage :: proc(f: ^VkFrame) {
	d := vkx.device
	for g in f.garbage {
		if g.pipeline != 0 {vk.DestroyPipeline(d, g.pipeline, nil)}
		if g.module != 0 {vk.DestroyShaderModule(d, g.module, nil)}
		if g.view != 0 {vk.DestroyImageView(d, g.view, nil)}
		if g.image != 0 {vk.DestroyImage(d, g.image, nil)}
		if g.buffer != 0 {vk.DestroyBuffer(d, g.buffer, nil)}
		if g.memory != 0 {vk.FreeMemory(d, g.memory, nil)}
	}
	clear(&f.garbage)
}

@(private)
vk_discard :: proc(g: VkGarbage) {
	append(&vkx.frames[vkx.frame].garbage, g)
}

// ---------------------------------------------------------------------------------------
// Memory

@(private)
find_memory :: proc(type_bits: u32, preferred, required: vk.MemoryPropertyFlags) -> u32 {
	for want in ([]vk.MemoryPropertyFlags{preferred, required}) {
		for i in 0 ..< vkx.memory.memoryTypeCount {
			if type_bits & (1 << i) != 0 && vkx.memory.memoryTypes[i].propertyFlags >= want {
				return i
			}
		}
	}
	panic("Vulkan: no suitable memory type")
}

@(private)
allocate :: proc(reqs: vk.MemoryRequirements, type_index: u32) -> (memory: vk.DeviceMemory) {
	vk_check(
		vk.AllocateMemory(
			vkx.device,
			&vk.MemoryAllocateInfo {
				sType = .MEMORY_ALLOCATE_INFO,
				allocationSize = reqs.size,
				memoryTypeIndex = type_index,
			},
			nil,
			&memory,
		),
		"vkAllocateMemory",
	)
	return
}

// Room for `size` bytes in the current frame's ring, `align`ed: valid until the frame is
// done on the GPU
@(private)
ring_alloc :: proc(size, align: int) -> (buffer: vk.Buffer, offset: int, data: [^]u8) {
	ring := &vkx.frames[vkx.frame].ring
	for {
		if ring.current < len(ring.chunks) {
			c := &ring.chunks[ring.current]
			at := (ring.offset + align - 1) / align * align
			if at + size <= c.size {
				ring.offset = at + size
				return c.buffer, at, c.mapped[at:]
			}
			ring.current += 1
			ring.offset = 0
			continue
		}
		// A new chunk, twice as large as the last
		chunk_size := max(
			size + align,
			4 << 20,
			2 * ring.chunks[len(ring.chunks) - 1].size if len(ring.chunks) > 0 else 0,
		)
		c: VkChunk
		c.size = chunk_size
		usage: vk.BufferUsageFlags = {
			.UNIFORM_BUFFER,
			.STORAGE_BUFFER,
			.VERTEX_BUFFER,
			.TRANSFER_SRC,
			.TRANSFER_DST,
		}
		vk_check(
			vk.CreateBuffer(
				vkx.device,
				&vk.BufferCreateInfo {
					sType = .BUFFER_CREATE_INFO,
					size = vk.DeviceSize(chunk_size),
					usage = usage,
					sharingMode = .EXCLUSIVE,
				},
				nil,
				&c.buffer,
			),
			"vkCreateBuffer",
		)
		reqs: vk.MemoryRequirements
		vk.GetBufferMemoryRequirements(vkx.device, c.buffer, &reqs)
		c.memory = allocate(
			reqs,
			find_memory(
				reqs.memoryTypeBits,
				{.HOST_VISIBLE, .HOST_COHERENT, .DEVICE_LOCAL},
				{.HOST_VISIBLE, .HOST_COHERENT},
			),
		)
		vk_check(vk.BindBufferMemory(vkx.device, c.buffer, c.memory, 0), "vkBindBufferMemory")
		ptr: rawptr
		vk_check(
			vk.MapMemory(vkx.device, c.memory, 0, vk.DeviceSize(chunk_size), {}, &ptr),
			"vkMapMemory",
		)
		c.mapped = ([^]u8)(ptr)
		inject_at(&ring.chunks, ring.current, c)
	}
}

// ---------------------------------------------------------------------------------------
// Images

// A new image (contents undefined); returns its texture id
@(private)
vk_create_image :: proc(
	w, h: i32,
	format: vk.Format,
	usage: vk.ImageUsageFlags,
	sampler: VkSamplerKind,
	samples: u8 = 1,
) -> i32 {
	img := VkImage {
		format  = format,
		width   = w,
		height  = h,
		layout  = .UNDEFINED,
		sampler = sampler,
		live    = true,
		samples = samples,
	}
	info := vk.ImageCreateInfo {
		sType         = .IMAGE_CREATE_INFO,
		imageType     = .D2,
		format        = format,
		extent        = {u32(w), u32(h), 1},
		mipLevels     = 1,
		arrayLayers   = 1,
		samples       = transmute(vk.SampleCountFlags)u32(samples),
		tiling        = .OPTIMAL,
		usage         = usage,
		sharingMode   = .EXCLUSIVE,
		initialLayout = .UNDEFINED,
	}
	vk_check(vk.CreateImage(vkx.device, &info, nil, &img.image), "vkCreateImage")
	reqs: vk.MemoryRequirements
	vk.GetImageMemoryRequirements(vkx.device, img.image, &reqs)
	img.memory = allocate(reqs, find_memory(reqs.memoryTypeBits, {.DEVICE_LOCAL}, {}))
	vk_check(vk.BindImageMemory(vkx.device, img.image, img.memory, 0), "vkBindImageMemory")
	view := vk.ImageViewCreateInfo {
		sType = .IMAGE_VIEW_CREATE_INFO,
		image = img.image,
		viewType = .D2,
		format = format,
		subresourceRange = {aspectMask = image_aspect(format), levelCount = 1, layerCount = 1},
	}
	vk_check(vk.CreateImageView(vkx.device, &view, nil, &img.view), "vkCreateImageView")
	if n := len(vkx.free_images); n > 0 {
		i := vkx.free_images[n - 1]
		pop(&vkx.free_images)
		vkx.images[i] = img
		return i32(i + 1)
	}
	append(&vkx.images, img)
	return i32(len(vkx.images))
}

@(private)
vk_free_image :: proc(id: i32) {
	if id <= 0 || int(id) > len(vkx.images) || !vkx.images[id - 1].live {
		return
	}
	img := &vkx.images[id - 1]
	depth := img.depth
	vk_discard({image = img.image, view = img.view, memory = img.memory})
	img^ = {}
	append(&vkx.free_images, int(id - 1))
	vk_free_image(depth)
}

@(private)
image_aspect :: proc(format: vk.Format) -> vk.ImageAspectFlags {
	#partial switch format {
	case .D32_SFLOAT, .D16_UNORM, .X8_D24_UNORM_PACK32:
		return {.DEPTH}
	}
	return {.COLOR}
}

// Changes an image's layout, waiting for all before it and holding back all after it
@(private)
layout_barrier :: proc(
	cmd: vk.CommandBuffer,
	image: vk.Image,
	from, to: vk.ImageLayout,
	aspect: vk.ImageAspectFlags = {.COLOR},
) {
	b := vk.ImageMemoryBarrier2 {
		sType = .IMAGE_MEMORY_BARRIER_2,
		srcStageMask = {.ALL_COMMANDS},
		srcAccessMask = {.MEMORY_WRITE},
		dstStageMask = {.ALL_COMMANDS},
		dstAccessMask = {.MEMORY_READ, .MEMORY_WRITE},
		oldLayout = from,
		newLayout = to,
		srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		image = image,
		subresourceRange = {aspectMask = aspect, levelCount = 1, layerCount = 1},
	}
	vk.CmdPipelineBarrier2(
		cmd,
		&vk.DependencyInfo {
			sType = .DEPENDENCY_INFO,
			imageMemoryBarrierCount = 1,
			pImageMemoryBarriers = &b,
		},
	)
}

// Puts an image in `layout` (outside rendering, which it ends)
@(private)
vk_transition :: proc(id: i32, layout: vk.ImageLayout) {
	img := &vkx.images[id - 1]
	if img.layout == layout {
		return
	}
	vk_end_rendering()
	layout_barrier(vk_cmd(), img.image, img.layout, layout, image_aspect(img.format))
	img.layout = layout
}

// Makes an image ready to be sampled by the next draw
@(private)
vk_prepare_sampled :: proc(id: i32) {
	if vkx.images[id - 1].layout != .SHADER_READ_ONLY_OPTIMAL {
		vk_transition(id, .SHADER_READ_ONLY_OPTIMAL)
	}
}

// Writes rows first ..< first + count of an image (all of its width) from `pixels`
@(private)
vk_upload_rows :: proc(id: i32, first, count: i32, pixels: []u8) {
	buffer, offset, data := ring_alloc(len(pixels), 16)
	copy(data[:len(pixels)], pixels)
	vk_end_rendering() // copies happen outside it, even where no transition ends it
	vk_transition(id, .TRANSFER_DST_OPTIMAL)
	img := &vkx.images[id - 1]
	region := vk.BufferImageCopy {
		bufferOffset = vk.DeviceSize(offset),
		imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		imageOffset = {0, first, 0},
		imageExtent = {u32(img.width), u32(count), 1},
	}
	vk.CmdCopyBufferToImage(vk_cmd(), buffer, img.image, .TRANSFER_DST_OPTIMAL, 1, &region)
}

@(private)
vk_load_texture_rgba8 :: proc(pixels: []u8, w, h: i32, sampler: VkSamplerKind) -> Texture {
	id := vk_create_image(w, h, .R8G8B8A8_UNORM, {.SAMPLED, .TRANSFER_DST}, sampler)
	vk_upload_rows(id, 0, h, pixels)
	return {id = u32(id), width = w, height = h}
}

@(private)
vk_load_data_texture :: proc(data: []f32, w, h: i32) -> Texture {
	id := vk_create_image(w, h, .R32G32B32A32_SFLOAT, {.SAMPLED, .TRANSFER_DST}, .Nearest)
	vk_upload_rows(id, 0, h, slice.to_bytes(data))
	return {id = u32(id), width = w, height = h}
}

@(private)
vk_update_data_rows :: proc(t: Texture, first, count: i32, values: []f32) {
	vk_upload_rows(i32(t.id), first, count, slice.to_bytes(values))
}

@(private)
vk_unload_texture :: proc(t: Texture) {
	vk_free_image(i32(t.id))
}

@(private)
vk_load_target :: proc(w, h: i32, float: bool, samples: u8 = 1, float32 := false) -> RenderTarget {
	format: vk.Format = .R16G16B16A16_SFLOAT if float else .R8G8B8A8_UNORM
	sampler: VkSamplerKind = .Linear_Clamp if float else .Linear
	if float32 {
		format, sampler = .R32G32B32A32_SFLOAT, .Nearest
	}
	usage: vk.ImageUsageFlags = {.COLOR_ATTACHMENT, .SAMPLED, .TRANSFER_SRC, .TRANSFER_DST}
	if samples > 1 {
		usage = {.COLOR_ATTACHMENT, .TRANSFER_SRC} // only drawn into and resolved
	}
	id := vk_create_image(w, h, format, usage, sampler, samples)
	texture := Texture {
		id     = u32(id),
		width  = w,
		height = h,
	}
	return {id = u32(id), texture = texture}
}

// Resolves a multisampled target into a target of its size and format (each pixel the
// average of its samples)
@(private)
vk_resolve_target :: proc(from, to: RenderTarget) {
	vk_end_rendering()
	vk_transition(i32(from.id), .TRANSFER_SRC_OPTIMAL)
	vk_transition(i32(to.id), .TRANSFER_DST_OPTIMAL)
	src, dst := &vkx.images[from.id - 1], &vkx.images[to.id - 1]
	assert(src.format == dst.format && src.width == dst.width && src.height == dst.height)
	region := vk.ImageResolve {
		srcSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		dstSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		extent = {u32(src.width), u32(src.height), 1},
	}
	vk.CmdResolveImage(
		vk_cmd(),
		src.image,
		.TRANSFER_SRC_OPTIMAL,
		dst.image,
		.TRANSFER_DST_OPTIMAL,
		1,
		&region,
	)
}

// The most samples per pixel up to `wanted` that targets of both formats and their depth
// images support, of 2, 4 and 8 (1 if none). The cover_samples of vfx.depth looks assumes
// the standard sample positions, so without them it's 1.
@(private)
vk_target_samples :: proc(wanted: int) -> u8 {
	limits := vkx.props.limits
	if !limits.standardSampleLocations {
		return 1
	}
	counts := transmute(u32)(limits.framebufferColorSampleCounts &
		limits.framebufferDepthSampleCounts)
	for n := 8; n >= 2; n /= 2 {
		if n <= wanted && counts & u32(n) != 0 {
			return u8(n)
		}
	}
	return 1
}

@(private)
vk_unload_target :: proc(t: RenderTarget) {
	vk_free_image(i32(t.id))
}

// ---------------------------------------------------------------------------------------
// Rendering into the current target

@(private)
vk_begin_target_id :: proc(id: i32) {
	vk_end_rendering()
	vkx.target = id
	img := &vkx.images[id - 1]
	vkx.projection = ortho(img.width, img.height)
	vkx.modelview = IDENTITY
	vkx.scissor = nil
}

@(private)
vk_begin_target :: proc(t: RenderTarget) {
	vk_begin_target_id(i32(t.id))
}

@(private)
vk_end_target :: proc() {
	vk_begin_target_id(vkx.screen)
}

// Starts dynamic rendering into the target unless it's on; `clear` clears it first
@(private)
vk_ensure_rendering :: proc(clear: Maybe([4]f32) = nil) {
	if vkx.rendering {
		return
	}
	vk_transition(vkx.target, .COLOR_ATTACHMENT_OPTIMAL)
	img := &vkx.images[vkx.target - 1]
	attachment := vk.RenderingAttachmentInfo {
		sType       = .RENDERING_ATTACHMENT_INFO,
		imageView   = img.view,
		imageLayout = .COLOR_ATTACHMENT_OPTIMAL,
		loadOp      = .LOAD,
		storeOp     = .STORE,
	}
	if c, ok := clear.?; ok {
		attachment.loadOp = .CLEAR
		attachment.clearValue.color.float32 = c
	}
	info := vk.RenderingInfo {
		sType = .RENDERING_INFO,
		renderArea = {extent = {u32(img.width), u32(img.height)}},
		layerCount = 1,
		colorAttachmentCount = 1,
		pColorAttachments = &attachment,
	}
	depth: vk.RenderingAttachmentInfo
	if vkx.depth {
		if img.depth == 0 {
			// Sampled too where it isn't multisampled, by a temporal layer (TEMPORAL_SHADER)
			usage: vk.ImageUsageFlags = {.DEPTH_STENCIL_ATTACHMENT}
			if img.samples <= 1 {
				usage += {.SAMPLED}
			}
			depth := vk_create_image(
				img.width,
				img.height,
				VK_DEPTH_FORMAT,
				usage,
				.Nearest,
				img.samples,
			)
			img = &vkx.images[vkx.target - 1] // vk_create_image may have moved it
			img.depth, img.stale = depth, true
		}
		vk_transition(img.depth, .DEPTH_ATTACHMENT_OPTIMAL)
		depth = {
			sType       = .RENDERING_ATTACHMENT_INFO,
			imageView   = vkx.images[img.depth - 1].view,
			imageLayout = .DEPTH_ATTACHMENT_OPTIMAL,
			loadOp      = .CLEAR if img.stale else .LOAD,
			storeOp     = .STORE,
		}
		depth.clearValue.depthStencil.depth = 1
		img.stale = false
		info.pDepthAttachment = &depth
	}
	cmd := vk_cmd()
	vk.CmdBeginRendering(cmd, &info)
	vkx.depth_on = vkx.depth
	viewport := vk.Viewport{0, 0, f32(img.width), f32(img.height), 0, 1}
	vk.CmdSetViewport(cmd, 0, 1, &viewport)
	vkx.rendering = true
	vkx.bound = 0
	apply_scissor()
}

@(private)
apply_scissor :: proc() {
	img := &vkx.images[vkx.target - 1]
	rect := vk.Rect2D {
		extent = {u32(img.width), u32(img.height)},
	}
	if s, ok := vkx.scissor.?; ok {
		x0, y0 := clamp(s[0], 0, img.width), clamp(s[1], 0, img.height)
		x1, y1 := clamp(s[0] + s[2], 0, img.width), clamp(s[1] + s[3], 0, img.height)
		rect = {{x0, y0}, {u32(max(x1 - x0, 0)), u32(max(y1 - y0, 0))}}
	}
	vk.CmdSetScissor(vk_cmd(), 0, 1, &rect)
}

@(private)
vk_end_rendering :: proc() {
	if !vkx.rendering {
		return
	}
	vk_flush()
	vk.CmdEndRendering(vk_cmd())
	vkx.rendering = false
	vkx.depth_on = false
}

// Draws from here on test against (and the looks that write it, write) the target's depth
// image, which a clear of the target clears too
@(private)
vk_set_depth :: proc(on: bool) {
	if on != vkx.depth {
		vk_end_rendering()
		vkx.depth = on
	}
}

@(private)
vk_clear :: proc(color: Color) {
	c := [4]f32{f32(color.r), f32(color.g), f32(color.b), f32(color.a)} / 255
	if vkx.scissor == nil {
		vkx.images[vkx.target - 1].stale = true
	}
	if !vkx.rendering && vkx.scissor == nil {
		vk_ensure_rendering(c)
		return
	}
	// As glClear: within the scissor rectangle
	vk_flush()
	vk_ensure_rendering()
	img := &vkx.images[vkx.target - 1]
	rect := vk.ClearRect {
		rect = {extent = {u32(img.width), u32(img.height)}},
		layerCount = 1,
	}
	if s, ok := vkx.scissor.?; ok {
		rect.rect = {{max(s[0], 0), max(s[1], 0)}, {u32(max(s[2], 0)), u32(max(s[3], 0))}}
	}
	attachments := [2]vk.ClearAttachment{{aspectMask = {.COLOR}, colorAttachment = 0}, {}}
	attachments[0].clearValue.color.float32 = c
	count: u32 = 1
	if vkx.depth_on && vkx.scissor == nil {
		// The depth image is attached already: cleared with the image, as the next rendering would
		attachments[1] = {
			aspectMask = {.DEPTH},
		}
		attachments[1].clearValue.depthStencil.depth = 1
		count = 2
		img.stale = false
	}
	vk.CmdClearAttachments(vk_cmd(), count, &attachments[0], 1, &rect)
}

// raylib's BeginScissorMode: x, y from the top left corner, turned into the target's rows
@(private)
vk_begin_scissor :: proc(x, y, w, h: i32) {
	vk_flush()
	vkx.scissor = [4]i32{x, vkx.images[vkx.target - 1].height - (y + h), w, h}
	if vkx.rendering {
		apply_scissor()
	}
}

@(private)
vk_end_scissor :: proc() {
	vk_flush()
	vkx.scissor = nil
	if vkx.rendering {
		apply_scissor()
	}
}

@(private)
vk_begin_mode2d :: proc(camera: Camera2D) {
	vk_flush()
	vkx.modelview = camera_matrix(camera)
}

@(private)
vk_end_mode2d :: proc() {
	vk_flush()
	vkx.modelview = IDENTITY
}

@(private)
vk_color_blend :: proc(on: bool) {
	vk_flush()
	vkx.color_blend = on
}

@(private)
vk_begin_blend :: proc(blend: BlendMode) {
	if blend != vkx.blend {
		vk_flush()
		vkx.blend = blend
	}
}

@(private)
vk_end_blend :: proc(blend: BlendMode) {
	vk_begin_blend(.Alpha)
}

@(private)
vk_begin_image_shader :: proc(shader: ImageShader, params: ImageShaderParams) {
	vk_flush()
	vkx.image_shader, vkx.image_params = shader, params
}

@(private)
vk_end_image_shader :: proc() {
	vk_flush()
	vkx.image_shader = .None
}

// The screen's depth image, if a depth layer drew into it since it was last cleared (else 0)
@(private)
vk_screen_depth :: proc() -> i32 {
	img := vkx.images[vkx.screen - 1]
	return img.depth if !img.stale else 0
}

// A rectangle of the screen (x, y from its bottom left corner) into a target of its size
@(private)
vk_copy_screen :: proc(to: RenderTarget, x, y, w, h: i32) {
	vk_end_rendering()
	vk_transition(vkx.screen, .TRANSFER_SRC_OPTIMAL)
	vk_transition(i32(to.id), .TRANSFER_DST_OPTIMAL)
	region := vk.ImageCopy {
		srcSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		srcOffset = {x, y, 0},
		dstSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		extent = {u32(w), u32(h), 1},
	}
	vk.CmdCopyImage(
		vk_cmd(),
		vkx.images[vkx.screen - 1].image,
		.TRANSFER_SRC_OPTIMAL,
		vkx.images[to.id - 1].image,
		.TRANSFER_DST_OPTIMAL,
		1,
		&region,
	)
}

@(private)
vk_save_screenshot :: proc(path: string) {
	img := vkx.images[vkx.screen - 1]
	texel := 8 if img.format == .R16G16B16A16_SFLOAT else 4
	size := int(img.width * img.height) * texel
	buffer, offset, data := ring_alloc(size, 16)
	vk_end_rendering()
	vk_transition(vkx.screen, .TRANSFER_SRC_OPTIMAL)
	region := vk.BufferImageCopy {
		bufferOffset = vk.DeviceSize(offset),
		imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		imageExtent = {u32(img.width), u32(img.height), 1},
	}
	vk.CmdCopyImageToBuffer(vk_cmd(), img.image, .TRANSFER_SRC_OPTIMAL, buffer, 1, &region)
	vk_submit_and_wait()
	pixels := data[:size]
	if texel == 8 {
		// Half-float (display values by then, after the tone map): to 8 bits as the blit to
		// the swapchain rounds them
		halves := ([^]f16)(raw_data(pixels))[:size / 2]
		pixels = make([]u8, size / 2, context.temp_allocator)
		for v, i in halves {
			pixels[i] = u8(clamp(f32(v), 0, 1) * 255 + 0.5)
		}
	}
	write_png_rows(path, pixels, int(img.width), int(img.height), bottom_up = true)
}

@(private)
vk_renderer :: proc() -> string {
	return vkx.device_name
}
