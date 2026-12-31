package engine

// The Vulkan backend's drawing: pipelines, look shaders and their draws, and a 2D batch of
// textured quads and lines that stands in for raylib's (text, layer images, cached looks,
// the profiler's overlay), drawn with the same shaders, corners and triangles as raylib.

import "core:fmt"
import "core:hash"
import "core:math"
import "core:os"
import "core:strings"
import vk "vendor:vulkan"
import "vfx"

@(private)
VkPipelineKey :: struct {
	program:     u32, // a look shader's id; 0 for the 2D batch
	shader:      ImageShader, // the 2D batch's fragment shader
	lines:       bool,
	blend:       BlendMode,
	color_blend: bool,
	format:      vk.Format, // the target's (bind_pipeline sets it)
	depth:       VkDepthMode,
	samples:     u8, // the target's samples per pixel (bind_pipeline sets it)
}

// How a pipeline uses the target's depth image (vk_set_depth)
@(private)
VkDepthMode :: enum u8 {
	None, // the rendering has no depth image
	Test, // drawn where nothing nearer was drawn; z is 0, so for looks without vfx.depth: always
	Write, // a look with vfx.depth: tested at its depth, and writes it
	Replace, // a picture layer's depth (PICTURE_SHADER): written everywhere, untested
}

@(private)
VkProgram :: struct {
	fragment:  vk.ShaderModule,
	instanced: bool,
	depth:     bool, // writes gl_FragDepth and depth (vfx.depth with write)
	live:      bool,
}

// ---------------------------------------------------------------------------------------
// Pipelines

@(private)
init_pipeline_cache :: proc() {
	info := vk.PipelineCacheCreateInfo {
		sType = .PIPELINE_CACHE_CREATE_INFO,
	}
	if path := pipeline_cache_path(); path != "" {
		if data, err := os.read_entire_file(path, context.temp_allocator); err == nil {
			info.initialDataSize, info.pInitialData = len(data), raw_data(data)
		}
	}
	if vk.CreatePipelineCache(vkx.device, &info, nil, &vkx.pipeline_cache) != .SUCCESS {
		// A cache from another driver: start empty
		info.initialDataSize, info.pInitialData = 0, nil
		vk_check(
			vk.CreatePipelineCache(vkx.device, &info, nil, &vkx.pipeline_cache),
			"vkCreatePipelineCache",
		)
	}
}

@(private)
pipeline_cache_path :: proc() -> string {
	if shaderc.dir == "" {
		return ""
	}
	id := fmt.tprintf(
		"%s|%x|%x",
		vkx.device_name,
		vkx.props.driverVersion,
		vkx.props.pipelineCacheUUID,
	)
	return fmt.tprintf("%s/pipelines-%016x.bin", shaderc.dir, hash.fnv64a(transmute([]u8)id))
}

@(private)
save_pipeline_cache :: proc() {
	path := pipeline_cache_path()
	if path == "" || vkx.pipeline_cache == 0 {
		return
	}
	size: int
	vk.GetPipelineCacheData(vkx.device, vkx.pipeline_cache, &size, nil)
	data := make([]u8, size, context.temp_allocator)
	if vk.GetPipelineCacheData(vkx.device, vkx.pipeline_cache, &size, raw_data(data)) == .SUCCESS {
		_ = os.write_entire_file(path, data[:size])
	}
}

@(private)
make_module :: proc(spirv: []u32) -> (m: vk.ShaderModule) {
	vk_check(
		vk.CreateShaderModule(
			vkx.device,
			&vk.ShaderModuleCreateInfo {
				sType = .SHADER_MODULE_CREATE_INFO,
				codeSize = len(spirv) * 4,
				pCode = raw_data(spirv),
			},
			nil,
			&m,
		),
		"vkCreateShaderModule",
	)
	return
}

// A shader of the engine's own: it must compile
@(private)
engine_module :: proc(source: string, kind: ShadercKind) -> vk.ShaderModule {
	spirv, err, ok := compile_spirv(source, kind)
	if !ok {
		fmt.panicf("Vulkan: an engine shader failed to compile:\n%s\n%s", source, err)
	}
	return make_module(spirv)
}

@(private)
pipeline :: proc(key: VkPipelineKey) -> vk.Pipeline {
	if p, ok := vkx.pipelines[key]; ok {
		return p
	}
	stages: [2]vk.PipelineShaderStageCreateInfo
	stages[0] = {
		sType = .PIPELINE_SHADER_STAGE_CREATE_INFO,
		stage = {.VERTEX},
		pName = "main",
	}
	stages[1] = {
		sType = .PIPELINE_SHADER_STAGE_CREATE_INFO,
		stage = {.FRAGMENT},
		pName = "main",
	}
	vertex_input := vk.PipelineVertexInputStateCreateInfo {
		sType = .PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
	}
	topology: vk.PrimitiveTopology = .TRIANGLE_STRIP
	binding := vk.VertexInputBindingDescription {
		binding   = 0,
		stride    = size_of(VkSpriteVertex),
		inputRate = .VERTEX,
	}
	attributes := [3]vk.VertexInputAttributeDescription {
		{
			location = 0,
			binding = 0,
			format = .R32G32_SFLOAT,
			offset = u32(offset_of(VkSpriteVertex, pos)),
		},
		{
			location = 1,
			binding = 0,
			format = .R32G32_SFLOAT,
			offset = u32(offset_of(VkSpriteVertex, uv)),
		},
		{
			location = 2,
			binding = 0,
			format = .R8G8B8A8_UNORM,
			offset = u32(offset_of(VkSpriteVertex, color)),
		},
	}
	if key.program == 0 {
		stages[0].module = vkx.sprite_vertex
		stages[1].module = vkx.sprite_fragment[key.shader]
		vertex_input.vertexBindingDescriptionCount = 1
		vertex_input.pVertexBindingDescriptions = &binding
		vertex_input.vertexAttributeDescriptionCount = len(attributes)
		vertex_input.pVertexAttributeDescriptions = &attributes[0]
		topology = .LINE_LIST if key.lines else .TRIANGLE_LIST
	} else {
		p := vkx.programs[key.program - 1]
		stages[0].module = vkx.look_vertex[1 if p.instanced else 0]
		stages[1].module = p.fragment
	}
	assembly := vk.PipelineInputAssemblyStateCreateInfo {
		sType    = .PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
		topology = topology,
	}
	viewport := vk.PipelineViewportStateCreateInfo {
		sType         = .PIPELINE_VIEWPORT_STATE_CREATE_INFO,
		viewportCount = 1,
		scissorCount  = 1,
	}
	raster := vk.PipelineRasterizationStateCreateInfo {
		sType       = .PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
		polygonMode = .FILL,
		cullMode    = {},
		frontFace   = .COUNTER_CLOCKWISE,
		lineWidth   = 1,
	}
	multisample := vk.PipelineMultisampleStateCreateInfo {
		sType                = .PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
		rasterizationSamples = transmute(vk.SampleCountFlags)u32(max(key.samples, 1)),
	}
	// raylib's blend modes, the same factors for color and alpha
	attachment := vk.PipelineColorBlendAttachmentState {
		// Not into 32-bit float targets, which only take BlendMode.Replace (gfx_load_target)
		blendEnable    = b32(key.color_blend && key.format != .R32G32B32A32_SFLOAT),
		colorWriteMask = {.R, .G, .B, .A},
		colorBlendOp   = .ADD,
		alphaBlendOp   = .ADD,
	}
	src, dst: vk.BlendFactor
	switch key.blend {
	case .Alpha:
		src, dst = .SRC_ALPHA, .ONE_MINUS_SRC_ALPHA
	case .Additive:
		src, dst = .SRC_ALPHA, .ONE
	case .Premultiplied:
		src, dst = .ONE, .ONE_MINUS_SRC_ALPHA
	case .Max:
		src, dst = .SRC_ALPHA, .ONE
		attachment.colorBlendOp, attachment.alphaBlendOp = .MAX, .MAX
	case .Replace:
		src, dst = .ONE, .ZERO
	}
	attachment.srcColorBlendFactor, attachment.dstColorBlendFactor = src, dst
	attachment.srcAlphaBlendFactor, attachment.dstAlphaBlendFactor = src, dst
	if key.samples > 1 {
		// A multisampled layer's image is laid over the screen premultiplied (see
		// set_layer_samples), so its alpha must be how much each draw covers: blended
		// draws add theirs, additive ones none
		#partial switch key.blend {
		case .Alpha, .Premultiplied:
			attachment.srcAlphaBlendFactor, attachment.dstAlphaBlendFactor =
				.ONE, .ONE_MINUS_SRC_ALPHA
		case .Additive:
			attachment.srcAlphaBlendFactor, attachment.dstAlphaBlendFactor = .ZERO, .ONE
		}
	}
	blend := vk.PipelineColorBlendStateCreateInfo {
		sType           = .PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
		attachmentCount = 1,
		pAttachments    = &attachment,
	}
	dynamic_states := [2]vk.DynamicState{.VIEWPORT, .SCISSOR}
	dynamic_state := vk.PipelineDynamicStateCreateInfo {
		sType             = .PIPELINE_DYNAMIC_STATE_CREATE_INFO,
		dynamicStateCount = 2,
		pDynamicStates    = &dynamic_states[0],
	}
	format := key.format
	rendering := vk.PipelineRenderingCreateInfo {
		sType                   = .PIPELINE_RENDERING_CREATE_INFO,
		colorAttachmentCount    = 1,
		pColorAttachmentFormats = &format,
	}
	depth := vk.PipelineDepthStencilStateCreateInfo {
		sType            = .PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
		depthTestEnable  = key.depth != .None,
		depthWriteEnable = key.depth == .Write || key.depth == .Replace,
		depthCompareOp   = .ALWAYS if key.depth == .Replace else .LESS,
	}
	if key.depth != .None {
		rendering.depthAttachmentFormat = VK_DEPTH_FORMAT
	}
	info := vk.GraphicsPipelineCreateInfo {
		sType               = .GRAPHICS_PIPELINE_CREATE_INFO,
		pNext               = &rendering,
		stageCount          = 2,
		pStages             = &stages[0],
		pVertexInputState   = &vertex_input,
		pInputAssemblyState = &assembly,
		pViewportState      = &viewport,
		pRasterizationState = &raster,
		pMultisampleState   = &multisample,
		pDepthStencilState  = &depth,
		pColorBlendState    = &blend,
		pDynamicState       = &dynamic_state,
		layout              = vkx.layout,
	}
	p: vk.Pipeline
	vk_check(
		vk.CreateGraphicsPipelines(vkx.device, vkx.pipeline_cache, 1, &info, nil, &p),
		"vkCreateGraphicsPipelines",
	)
	vkx.pipelines[key] = p
	return p
}

@(private)
bind_pipeline :: proc(key: VkPipelineKey) {
	key := key
	key.samples = vkx.images[vkx.target - 1].samples
	key.format = vkx.images[vkx.target - 1].format
	p := pipeline(key)
	if p != vkx.bound {
		vk.CmdBindPipeline(vk_cmd(), .GRAPHICS, p)
		vkx.bound = p
	}
}

// ---------------------------------------------------------------------------------------
// Look shaders

// The program of a generated look shader (GL source, see vfx.vulkan_sources); err holds the
// numbered Vulkan source and the compiler's log
@(private)
vk_load_program :: proc(source: string) -> (id: u32, err: string, ok: bool) {
	vertex, fragment, generated := vfx.vulkan_sources(source, context.temp_allocator)
	if !generated {
		return 0, "not a look shader of this build", false
	}
	instanced := vertex == vfx.VERTEX_INSTANCED_SHADER_VK
	if vkx.look_vertex[0] == 0 {
		vkx.look_vertex[0] = engine_module(vfx.VERTEX_SHADER_VK, .Vertex)
		vkx.look_vertex[1] = engine_module(vfx.VERTEX_INSTANCED_SHADER_VK, .Vertex)
	}
	spirv, log, compiled := compile_spirv(fragment, .Fragment)
	if !compiled {
		sb := strings.builder_make(context.temp_allocator)
		for line, i in strings.split_lines(fragment, context.temp_allocator) {
			fmt.sbprintf(&sb, "%4d  %s\n", i + 1, line)
		}
		fmt.sbprintf(&sb, "\n%s", log)
		return 0, strings.to_string(sb), false
	}
	append(
		&vkx.programs,
		VkProgram {
			fragment = make_module(spirv),
			instanced = instanced,
			depth = strings.contains(fragment, "gl_FragDepth") &&
			!strings.contains(fragment, vfx.DEPTH_TEST_ONLY_MARKER),
			live = true,
		},
	)
	return u32(len(vkx.programs)), "", true
}

@(private)
vk_unload_program :: proc(id: u32) {
	if id == 0 || int(id) > len(vkx.programs) || !vkx.programs[id - 1].live {
		return
	}
	for key, p in vkx.pipelines {
		if key.program == id {
			vk_discard({pipeline = p})
			delete_key(&vkx.pipelines, key)
		}
	}
	vk_discard({module = vkx.programs[id - 1].fragment})
	vkx.programs[id - 1] = {}
}

// A look draw's push constants (vfx/glsl/header_vk.glsl)
@(private)
VkLookPush :: struct #packed {
	modelview:  [16]f32,
	projection: [16]f32,
	screen:     [2]f32,
	px:         f32,
	time:       f32,
	stride:     i32,
	draw:       i32, // the 3D camera slot (u_cameras in the Frame block) | the target's samples << 8 | premultiplied << 16 | hard edges << 17
	instances:  [2]i32,
}

#assert(size_of(VkLookPush) == 160)

@(private)
vk_upload_instances :: proc(records: [][4]f32) {
	if len(records) == 0 {
		return
	}
	size := len(records) * size_of([4]f32)
	// Every draw binds a whole window of records, so there's a window of room after the last
	buffer, offset, data := ring_alloc(
		size + VK_INSTANCE_WINDOW,
		int(vkx.props.limits.minUniformBufferOffsetAlignment),
	)
	copy(data[:size], ([^]u8)(raw_data(records))[:size])
	vkx.instances = {buffer, offset}
}

// The frame's block of lights and cameras (Frame in vfx/glsl/header_vk.glsl), written at the
// first look draw of the frame
@(private)
VK_FRAME_BLOCK ::
	272 +
	MAX_CAMERAS * 4 * size_of([4]f32) +
	size_of(type_of(engine.lights_3d)) +
	MAX_CAMERAS * 4 * size_of([4]f32) +
	size_of([4]f32)

@(private)
frame_block :: proc() -> VkBufferRange {
	if vkx.frame_block_of != engine.frame {
		l := light_uniforms()
		buffer, offset, data := ring_alloc(
			VK_FRAME_BLOCK,
			int(vkx.props.limits.minUniformBufferOffsetAlignment),
		)
		block := ([^]f32)(data)
		for i in 0 ..< MAX_LIGHTS {
			for k in 0 ..< 4 {
				block[i * 4 + k] = l.pos[i][k]
				block[32 + i * 4 + k] = l.color[i][k]
			}
		}
		block[64], block[65], block[66] = l.ambient[0], l.ambient[1], l.ambient[2]
		([^]i32)(data)[67] = l.count
		cameras := camera_uniforms()
		copy(block[68:][:len(cameras) * 4], ([^]f32)(&cameras[0][0])[:len(cameras) * 4])
		lights := ([^]f32)(&engine.lights_3d[0])[:size_of(engine.lights_3d) / size_of(f32)]
		copy(block[68 + len(cameras) * 4:][:len(lights)], lights)
		// The cameras as the last frame drew them (the same in the first), then the frame
		previous := engine.previous if engine.previous_set else cameras
		at := 68 + len(cameras) * 4 + len(lights)
		copy(block[at:][:len(previous) * 4], ([^]f32)(&previous[0][0])[:len(previous) * 4])
		at += len(previous) * 4
		block[at], block[at + 1], block[at + 2], block[at + 3] =
			f32(engine.frame & 0xffff), 0, 0, 0
		vkx.frame_block = {buffer, offset}
		vkx.frame_block_of = engine.frame
	}
	return vkx.frame_block
}

// The 3D scene's values (scene3d.odin, glsl/scene.glsl), written at the first look draw of
// the frame
@(private)
scene_block :: proc() -> VkBufferRange {
	if vkx.scene_of != engine.frame {
		values := scene_3d_values()
		size := len(values) * size_of(f32)
		buffer, offset, data := ring_alloc(
			size,
			int(vkx.props.limits.minStorageBufferOffsetAlignment),
		)
		copy(data[:size], ([^]u8)(raw_data(values))[:size])
		vkx.scene = {buffer, offset}
		vkx.scene_size = size
		vkx.scene_of = engine.frame
	}
	return vkx.scene
}

@(private)
vk_draw_instances :: proc(entry: ^ShaderEntry, program: ^LookProgram, call: DrawCall) {
	data := i32(call.texture) if call.texture != 0 else i32(vkx.white.id)
	layer := i32(vkx.white.id)
	layer2 := i32(vkx.white.id)
	// A layer with no image yet (or no history) reads as white
	if l := entry.program.layer; l >= 0 && layer_texture(l).id != 0 {
		layer = i32(layer_texture(l).id)
	}
	if l := entry.program.layer2; l >= 0 && layer_texture(l).id != 0 {
		layer2 = i32(layer_texture(l).id)
	}
	vk_prepare_sampled(data)
	vk_prepare_sampled(layer)
	vk_prepare_sampled(layer2)
	vk_flush()
	vk_ensure_rendering()
	block := frame_block()
	scene := scene_block()
	depth := VkDepthMode.None
	if vkx.depth_on {
		depth = .Write if vkx.programs[program.shader.id - 1].depth else .Test
	}
	bind_pipeline(
		{
			program = program.shader.id,
			blend = vkx.blend,
			color_blend = vkx.color_blend,
			depth = depth,
		},
	)
	cmd := vk_cmd()
	push := VkLookPush {
		modelview  = vkx.modelview,
		projection = vk_projection(),
		screen     = {engine.width, engine.height},
		px         = call.px,
		time       = f32(engine.time),
		stride     = i32(entry.stride),
		draw       = i32(
			call.camera,
		) | i32(vkx.images[vkx.target - 1].samples) << 8 | (1 << 16 if vkx.blend == .Premultiplied else 0) | (1 << 17 if engine.hard_edges && vkx.depth_on else 0),
		instances  = {i32(entry.program.instances[0]), i32(entry.program.instances[1])},
	}
	vk.CmdPushConstants(cmd, vkx.layout, {.VERTEX, .FRAGMENT}, 0, size_of(push), &push)
	buffers := [3]vk.DescriptorBufferInfo {
		{
			buffer = vkx.instances.buffer,
			offset = vk.DeviceSize(vkx.instances.offset + call.first * size_of([4]f32)),
			range = VK_INSTANCE_WINDOW,
		},
		{buffer = block.buffer, offset = vk.DeviceSize(block.offset), range = VK_FRAME_BLOCK},
		{
			buffer = scene.buffer,
			offset = vk.DeviceSize(scene.offset),
			range = vk.DeviceSize(vkx.scene_size),
		},
	}
	images := [3]vk.DescriptorImageInfo{image_info(data), image_info(layer), image_info(layer2)}
	writes := [6]vk.WriteDescriptorSet {
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 0,
			descriptorCount = 1,
			descriptorType = .UNIFORM_BUFFER,
			pBufferInfo = &buffers[0],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 1,
			descriptorCount = 1,
			descriptorType = .UNIFORM_BUFFER,
			pBufferInfo = &buffers[1],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 2,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[0],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 3,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[1],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 4,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[2],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 5,
			descriptorCount = 1,
			descriptorType = .STORAGE_BUFFER,
			pBufferInfo = &buffers[2],
		},
	}
	vk.CmdPushDescriptorSetKHR(cmd, .GRAPHICS, vkx.layout, 0, len(writes), &writes[0])
	vk.CmdDraw(cmd, 4, u32(call.count), 0, 0)
}

@(private)
image_info :: proc(id: i32) -> vk.DescriptorImageInfo {
	img := &vkx.images[id - 1]
	return {
		sampler = vkx.samplers[img.sampler],
		imageView = img.view,
		imageLayout = .SHADER_READ_ONLY_OPTIMAL,
	}
}

// ---------------------------------------------------------------------------------------
// The 2D batch

@(private)
VkSpriteVertex :: struct {
	pos:   [2]f32,
	uv:    [2]f32,
	color: [4]u8,
}

@(private)
VkBatch :: struct {
	texture: i32,
	key:     VkPipelineKey,
	buffer:  vk.Buffer,
	offset:  int, // of the first vertex
	count:   u32,
}

// The 2D batch's push constants
@(private)
VkSpritePush :: struct #packed {
	mvp:       [16]f32,
	step:      [2]f32,
	threshold: f32,
	pad:       f32,
	weights:   [5]f32,
	extra:     f32, // Temporal's u_motion_on
}

@(private)
SPRITE_VERTEX :: `#version 450
layout(location = 0) in vec2 a_pos;
layout(location = 1) in vec2 a_uv;
layout(location = 2) in vec4 a_color;
layout(push_constant) uniform Push {
	mat4 u_mvp;
	vec2 u_step;
	float u_threshold;
	float u_pad;
	float u_weights[5];
};
layout(location = 0) out vec2 fragTexCoord;
layout(location = 1) out vec4 fragColor;
void main() {
	fragTexCoord = a_uv;
	fragColor = a_color;
	gl_Position = u_mvp * vec4(a_pos, 0.0, 1.0);
}
`

@(private)
SPRITE_HEADER :: `#version 450
layout(push_constant) uniform Push {
	mat4 u_mvp;
	vec2 u_step;
	float u_threshold;
	float u_pad;
	float u_weights[5];
};
layout(set = 0, binding = 2) uniform sampler2D texture0;
layout(location = 0) in vec2 fragTexCoord;
layout(location = 1) in vec4 fragColor;
layout(location = 0) out vec4 finalColor;
`

// raylib's default shader
@(private)
SPRITE_FRAGMENT :: `void main() {
	finalColor = texture(texture0, fragTexCoord) * fragColor;
}
`

@(private)
create_sprite_shaders :: proc() {
	vkx.sprite_vertex = engine_module(SPRITE_VERTEX, .Vertex)
	vkx.sprite_fragment[.None] = engine_module(SPRITE_HEADER + SPRITE_FRAGMENT, .Fragment)
	// The GL versions' bodies (gpu.odin), after their declarations
	body :: proc(gl_source: string) -> string {
		i := strings.index(gl_source, "void main()")
		return strings.concatenate({SPRITE_HEADER, gl_source[i:]}, context.temp_allocator)
	}
	vkx.sprite_fragment[.Soften] = engine_module(body(SOFTEN_SHADER), .Fragment)
	vkx.sprite_fragment[.Bloom] = engine_module(body(BLOOM_SHADER), .Fragment)
	// With the Frame block as looks declare it, for the cameras
	temporal, _ := strings.replace(
		TEMPORAL_SHADER,
		"FRAME_BLOCK",
		vfx.frame_block_glsl(),
		1,
		context.temp_allocator,
	)
	vkx.sprite_fragment[.Temporal] = engine_module(temporal, .Fragment)
	vkx.sprite_fragment[.Picture] = engine_module(PICTURE_SHADER, .Fragment)
	vkx.sprite_fragment[.ToneMap] = engine_module(TONE_MAP_SHADER, .Fragment)
}

// Linear light to display values (set_layer_tone_map), the copy of the screen drawn so far
// laid back over it, through Blender's AgX, as the 3D world's eye (its
// eye_apply.slang and display.odin) has it by day: the light times the exposure (u_threshold),
// mid grey at 0.18, to Linear FilmLight E-Gamut, log2 over -12.47393 to +12.5260688, the AgX
// table (u_agx: 57³ nodes, 57 × 57 a row, red fastest; read tetrahedrally), its Rec.1886 code
// values to display light (^2.4), then sRGB's encoding.
@(private)
TONE_MAP_SHADER :: `#version 450
layout(push_constant) uniform Push {
	mat4 u_mvp;
	vec2 u_step;
	float u_threshold;
};
layout(set = 0, binding = 2) uniform sampler2D texture0;
layout(set = 0, binding = 3) uniform sampler2D u_agx;
layout(location = 0) in vec2 fragTexCoord;
layout(location = 1) in vec4 fragColor;
layout(location = 0) out vec4 finalColor;
vec3 node(ivec3 p) {
	return texelFetch(u_agx, ivec2(p.y * 57 + p.x, p.z), 0).rgb;
}
vec3 agx(vec3 c) {
	vec3 e = vec3(
		dot(vec3(0.559371130, 0.304783259, 0.135845563), c),
		dot(vec3(0.076220705, 0.787971829, 0.135807478), c),
		dot(vec3(0.065526697, 0.164546750, 0.769926534), c));
	vec3 t = clamp((log2(max(e, 1e-30)) + 12.47393) / 25.0, 0.0, 1.0) * 56.0;
	ivec3 i0 = min(ivec3(t), ivec3(55));
	vec3 f = t - vec3(i0);
	ivec3 a = ivec3(1, 0, 0), b = ivec3(0, 1, 0), d = ivec3(0, 0, 1);
	float fa = f.x, fb = f.y, fd = f.z;
	if (fa < fb) { ivec3 q = a; a = b; b = q; float r = fa; fa = fb; fb = r; }
	if (fb < fd) { ivec3 q = b; b = d; d = q; float r = fb; fb = fd; fd = r; }
	if (fa < fb) { ivec3 q = a; a = b; b = q; float r = fa; fa = fb; fb = r; }
	vec3 v = node(i0) * (1.0 - fa) + node(i0 + a) * (fa - fb) + node(i0 + a + b) * (fb - fd)
		+ node(i0 + ivec3(1)) * fd;
	return pow(clamp(v, 0.0, 1.0), vec3(2.4));
}
vec3 to_srgb(vec3 c) {
	return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c));
}
void main() {
	vec3 x = max(texture(texture0, fragTexCoord).rgb, 0.0) * u_threshold;
	finalColor = vec4(to_srgb(agx(x)), 1.0);
}
`

// A picture layer's image (texture0) with its depth: the distance (u_distance, along the ray
// of the layer's camera, at least 1e30 where the picture shows nothing) as vfx.depth writes it,
// t / (t + 1), so 1 where it shows nothing. Drawn untested (VkDepthMode.Replace).
@(private)
PICTURE_SHADER :: `#version 450
layout(set = 0, binding = 2) uniform sampler2D texture0;
layout(set = 0, binding = 3) uniform sampler2D u_distance;
layout(location = 0) in vec2 fragTexCoord;
layout(location = 1) in vec4 fragColor;
layout(location = 0) out vec4 finalColor;
void main() {
	finalColor = texture(texture0, fragTexCoord) * fragColor;
	float t = max(texture(u_distance, fragTexCoord).r, 0.0);
	gl_FragDepth = t >= 1e30 ? 1.0 : t / (t + 1.0);
}
`

// A temporal layer's resolve (set_layer_temporal), drawn into its history image: per pixel
// the screen so far (texture0, the screen image itself, from u_origin on), blended with the
// history where the same point was last frame. The point is found from the screen's depth
// image (vfx.depth's t / (t + 1); 1, where nothing wrote depth, counts as far away) along the
// camera's ray without this frame's jitter. If the layer has a motion buffer (u_motion_on)
// and some of the four buffer pixels around this one hold a point at about that distance,
// the point moved as they say (bilinearly weighted); otherwise it stood still, and is put through the
// camera as it was then, without its jitter (as previous_screen in glsl/prelude.glsl). The
// history is read there through a Catmull-Rom
// filter (bilinear reads would blur it more every frame) and kept within the spread of the
// pixel's 3×3 neighborhood in this frame (its mean ± its standard deviation), so what the
// reprojection gets wrong (things that moved, or came into view) can't linger; blending
// weighs colors by 1 / (1 + their largest channel), so a bright pixel in linear light
// doesn't flicker. Its push constants are the 2D batch's (VkSpritePush), named for it.
@(private)
TEMPORAL_SHADER :: `#version 450
layout(push_constant) uniform Push {
	mat4 u_mvp;
	vec2 u_jitter;          // this frame's camera jitter, virtual units
	float u_weight;         // how much of this frame goes into the history (1: all)
	float u_camera_slot;    // the camera the depth was drawn through
	vec2 u_previous_jitter; // the last frame's
	vec2 u_origin;          // where the history's first texel is in the screen and its depth image
	float u_scale;          // screen pixels per virtual unit
	float u_motion_on;      // 1 if u_motion is the layer's motion buffer
};
FRAME_BLOCK
layout(set = 0, binding = 2) uniform sampler2D texture0; // the screen so far, all of it
layout(set = 0, binding = 3) uniform sampler2D u_history;
layout(set = 0, binding = 4) uniform sampler2D u_depth;
layout(set = 0, binding = 6) uniform sampler2D u_motion; // per pixel: how far its point moved (rg), its distance (b), a > 0.5 where set
layout(location = 0) in vec2 fragTexCoord;
layout(location = 1) in vec4 fragColor;
layout(location = 0) out vec4 finalColor;

vec3 weighed(vec3 c) {
	return c / (1.0 + max(c.r, max(c.g, c.b)));
}

vec3 unweighed(vec3 c) {
	return c / max(1.0 - max(c.r, max(c.g, c.b)), 1e-3);
}

// The history at uv through a Catmull-Rom filter, in 5 bilinear reads (the corners' weights
// are left out)
vec3 history_at(vec2 uv, vec2 size) {
	vec2 pos = uv * size;
	vec2 center = floor(pos - 0.5) + 0.5;
	vec2 f = pos - center;
	vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
	vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
	vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
	vec2 w3 = f * f * (-0.5 + 0.5 * f);
	vec2 w12 = w1 + w2;
	vec2 at0 = (center - 1.0) / size;
	vec2 at3 = (center + 2.0) / size;
	vec2 at12 = (center + w2 / w12) / size;
	vec3 sum = texture(u_history, vec2(at12.x, at0.y)).rgb * (w12.x * w0.y) +
		texture(u_history, vec2(at0.x, at12.y)).rgb * (w0.x * w12.y) +
		texture(u_history, at12).rgb * (w12.x * w12.y) +
		texture(u_history, vec2(at3.x, at12.y)).rgb * (w3.x * w12.y) +
		texture(u_history, vec2(at12.x, at3.y)).rgb * (w12.x * w3.y);
	float total = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
	return max(sum / total, 0.0);
}

void main() {
	ivec2 size = textureSize(u_history, 0);
	ivec2 texel = ivec2(gl_FragCoord.xy);
	ivec2 origin = ivec2(u_origin);
	vec4 current = texelFetch(texture0, texel + origin, 0);
	if (u_weight >= 1.0) {
		finalColor = current;
		return;
	}
	vec3 mean = vec3(0.0), square = vec3(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec3 c = weighed(texelFetch(texture0, clamp(texel + ivec2(x, y), ivec2(0), size - 1) + origin, 0).rgb);
			mean += c;
			square += c * c;
		}
	}
	mean /= 9.0;
	vec3 spread = sqrt(max(square / 9.0 - mean * mean, 0.0));
	// The pixel's place on the virtual screen (the image's rows count up from the bottom)
	vec2 virtual_size = vec2(size) / u_scale;
	vec2 s = vec2(gl_FragCoord.x / float(size.x), 1.0 - gl_FragCoord.y / float(size.y)) * virtual_size;
	// What it shows, along the ray without the jitter (the jittered camera's at s + jitter)
	int c = int(u_camera_slot) * 4;
	vec3 dir = normalize(u_cameras[c + 1].xyz + u_cameras[c + 2].xyz * (s.x + u_jitter.x) +
		u_cameras[c + 3].xyz * (s.y + u_jitter.y));
	float d = texelFetch(u_depth, texel + origin, 0).r;
	float t = d < 1.0 ? d / max(1.0 - d, 1e-6) : 1e4;
	// How it moved, if the motion buffer has its point: the four buffer pixels around this
	// one that hold a point at its distance (within 5 cm + 2%), weighted as bilinear
	// filtering weighs them
	vec2 motion = vec2(0.0);
	float weights = 0.0;
	if (u_motion_on > 0.5) {
		ivec2 msize = textureSize(u_motion, 0);
		vec2 at = (vec2(texel) + 0.5) * vec2(msize) / vec2(size) - 0.5;
		ivec2 base = ivec2(floor(at));
		vec2 f = at - vec2(base);
		for (int i = 0; i < 4; i++) {
			ivec2 o = ivec2(i & 1, i >> 1);
			vec4 m = texelFetch(u_motion, clamp(base + o, ivec2(0), msize - 1), 0);
			vec2 b = mix(1.0 - f, f, vec2(o));
			float w = m.a > 0.5 && abs(m.b - t) < 0.05 + 0.02 * t ? b.x * b.y + 1e-4 : 0.0;
			motion += m.rg * w;
			weights += w;
		}
	}
	vec2 q;
	float z = 1.0;
	if (weights > 0.0) {
		motion /= weights;
		// Where it was as drawn, then without either frame's jitter
		q = s + motion + u_jitter - u_previous_jitter;
	} else {
		// Where that was in the last frame, through its camera without its jitter
		vec3 v = u_cameras[c].xyz + dir * t - u_previous_cameras[c].xyz;
		vec3 a = u_previous_cameras[c + 1].xyz;
		vec3 r = u_previous_cameras[c + 2].xyz;
		vec3 dn = u_previous_cameras[c + 3].xyz;
		vec3 ahead = a - r * dot(a, r) - dn * dot(a, dn);
		z = dot(v, ahead);
		float k = dot(ahead, ahead) / max(z, 1e-6);
		q = vec2(dot(v, r) * k - dot(a, r), dot(v, dn) * k - dot(a, dn)) - u_previous_jitter;
	}
	vec2 uv = vec2(q.x / virtual_size.x, 1.0 - q.y / virtual_size.y);
	if (z <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		finalColor = current;
		return;
	}
	vec3 history = clamp(weighed(history_at(uv, vec2(size))), mean - spread, mean + spread);
	finalColor = vec4(unweighed(mix(history, weighed(current.rgb), u_weight)), current.a);
}
`

// Room for n vertices of the batch drawn with `texture`; starts a new draw where the state
// changed
@(private)
batch_vertices :: proc(texture: i32, lines: bool, n: int) -> []VkSpriteVertex {
	vk_prepare_sampled(texture)
	if vkx.image_shader == .Temporal {
		vk_prepare_sampled(temporal_texture(vkx.image_params.history))
		vk_prepare_sampled(temporal_texture(vkx.image_params.depth))
		vk_prepare_sampled(temporal_texture(vkx.image_params.motion))
	} else if vkx.image_shader == .Picture || vkx.image_shader == .ToneMap {
		vk_prepare_sampled(temporal_texture(vkx.image_params.history))
	}
	vk_ensure_rendering()
	key := VkPipelineKey {
		shader      = vkx.image_shader,
		lines       = lines,
		blend       = vkx.blend,
		color_blend = vkx.color_blend,
		depth       = .Test if vkx.depth_on else .None,
	}
	if vkx.image_shader == .Picture && vkx.depth_on {
		key.depth = .Replace
	}
	b := &vkx.batch
	if b.count > 0 && (b.texture != texture || b.key != key) {
		vk_flush()
	}
	buffer, offset, data := ring_alloc(n * size_of(VkSpriteVertex), 4)
	if b.count > 0 &&
	   (buffer != b.buffer || offset != b.offset + int(b.count) * size_of(VkSpriteVertex)) {
		vk_flush()
	}
	if b.count == 0 {
		b^ = {
			texture = texture,
			key     = key,
			buffer  = buffer,
			offset  = offset,
		}
	}
	b.count += u32(n)
	return ([^]VkSpriteVertex)(data)[:n]
}

// A temporal layer's image (history or depth), or white where it has none
@(private)
temporal_texture :: proc(id: u32) -> i32 {
	return i32(id) if id != 0 else i32(vkx.white.id)
}

// Draws what has been batched
@(private)
vk_flush :: proc() {
	b := &vkx.batch
	if b.count == 0 {
		return
	}
	cmd := vk_cmd()
	bind_pipeline(b.key)
	p := vkx.image_params
	push := VkSpritePush {
		mvp       = vk_mvp(),
		step      = p.step,
		threshold = p.exposure if b.key.shader == .ToneMap else p.threshold,
		weights   = p.weights,
	}
	if b.key.shader == .Temporal {
		// Named for it in TEMPORAL_SHADER
		push.step, push.threshold, push.pad = p.jitter, p.weight, f32(p.camera)
		push.weights = {p.previous.x, p.previous.y, p.origin.x, p.origin.y, p.scale}
		push.extra = 1 if p.motion != 0 else 0
	}
	vk.CmdPushConstants(cmd, vkx.layout, {.VERTEX, .FRAGMENT}, 0, size_of(push), &push)
	images := [4]vk.DescriptorImageInfo {
		image_info(b.texture),
		image_info(temporal_texture(p.history)),
		image_info(temporal_texture(p.depth)),
		image_info(temporal_texture(p.motion)),
	}
	writes := [5]vk.WriteDescriptorSet {
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 2,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[0],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 3,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[1],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 4,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[2],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 6,
			descriptorCount = 1,
			descriptorType = .COMBINED_IMAGE_SAMPLER,
			pImageInfo = &images[3],
		},
		{
			sType = .WRITE_DESCRIPTOR_SET,
			dstBinding = 1,
			descriptorCount = 1,
			descriptorType = .UNIFORM_BUFFER,
		},
	}
	count: u32 = 1
	block: vk.DescriptorBufferInfo
	if b.key.shader == .Temporal {
		// Its history, the screen's depth and the motion buffer, and the cameras from the
		// frame block
		f := frame_block()
		block = {
			buffer = f.buffer,
			offset = vk.DeviceSize(f.offset),
			range  = VK_FRAME_BLOCK,
		}
		writes[4].pBufferInfo = &block
		count = 5
	} else if b.key.shader == .Picture || b.key.shader == .ToneMap {
		count = 2 // and its distances, or the AgX table
	}
	vk.CmdPushDescriptorSetKHR(cmd, .GRAPHICS, vkx.layout, 0, count, &writes[0])
	offset := vk.DeviceSize(b.offset)
	vk.CmdBindVertexBuffers(cmd, 0, 1, &b.buffer, &offset)
	vk.CmdDraw(cmd, b.count, 1, 0, 0)
	b.count = 0
}

// A quad from its corners in raylib's order (top left, bottom left, bottom right, top
// right), as raylib's two triangles
@(private)
batch_quad :: proc(texture: i32, corners, uvs: [4][2]f32, color: Color) {
	v := batch_vertices(texture, false, 6)
	c := [4]u8{color.r, color.g, color.b, color.a}
	for k, i in ([6]int{0, 1, 2, 0, 2, 3}) {
		v[i] = {corners[k], uvs[k], c}
	}
}

// raylib's DrawTexturePro
@(private)
vk_draw_texture_pro :: proc(
	t: Texture,
	source, dest: Rectangle,
	origin: Vector2,
	rotation: f32,
	tint: Color,
) {
	if t.id == 0 {
		return
	}
	src, dst := source, dest
	width, height := f32(t.width), f32(t.height)
	flip_x := false
	if src.width < 0 {
		flip_x = true
		src.width *= -1
	}
	if src.height < 0 {
		src.y -= src.height
	}
	dst.width, dst.height = abs(dst.width), abs(dst.height)
	tl, tr, bl, br: [2]f32
	if rotation == 0 {
		x, y := dst.x - origin.x, dst.y - origin.y
		tl, tr, bl, br =
			{x, y}, {x + dst.width, y}, {x, y + dst.height}, {x + dst.width, y + dst.height}
	} else {
		s, c := math.sin(rotation * math.RAD_PER_DEG), math.cos(rotation * math.RAD_PER_DEG)
		x, y := dst.x, dst.y
		dx, dy := -origin.x, -origin.y
		tl = {x + dx * c - dy * s, y + dx * s + dy * c}
		tr = {x + (dx + dst.width) * c - dy * s, y + (dx + dst.width) * s + dy * c}
		bl = {x + dx * c - (dy + dst.height) * s, y + dx * s + (dy + dst.height) * c}
		br = {
			x + (dx + dst.width) * c - (dy + dst.height) * s,
			y + (dx + dst.width) * s + (dy + dst.height) * c,
		}
	}
	u0, u1 := src.x / width, (src.x + src.width) / width
	if flip_x {
		u0, u1 = u1, u0
	}
	v0, v1 := src.y / height, (src.y + src.height) / height
	batch_quad(i32(t.id), {tl, bl, br, tr}, {{u0, v0}, {u0, v1}, {u1, v1}, {u1, v0}}, tint)
}

@(private)
vk_draw_rect :: proc(r: Rectangle, color: Color) {
	tl, tr := [2]f32{r.x, r.y}, [2]f32{r.x + r.width, r.y}
	bl, br := [2]f32{r.x, r.y + r.height}, [2]f32{r.x + r.width, r.y + r.height}
	batch_quad(i32(vkx.white.id), {tl, bl, br, tr}, {{0, 0}, {0, 1}, {1, 1}, {1, 0}}, color)
}

@(private)
vk_draw_line :: proc(x0, y0, x1, y1: i32, color: Color) {
	v := batch_vertices(i32(vkx.white.id), true, 2)
	c := [4]u8{color.r, color.g, color.b, color.a}
	v[0] = {{f32(x0), f32(y0)}, {0, 0}, c}
	v[1] = {{f32(x1), f32(y1)}, {0, 0}, c}
}

// ---------------------------------------------------------------------------------------
// Timestamps (see gpu_stamp): one query pool per frame of the GPU timer

@(private)
vk_stamp :: proc(index: int) -> bool {
	if index >= VK_QUERIES {
		return false
	}
	vk_flush()
	vk.CmdWriteTimestamp2(
		vk_cmd(),
		{.ALL_COMMANDS},
		vkx.queries[gpu_timer.frame % GPU_FRAMES_IN_FLIGHT],
		u32(index),
	)
	return true
}

// Readies the GPU timer's current pool for this frame's stamps
@(private)
vk_reset_stamps :: proc() {
	vk_end_rendering()
	vk.CmdResetQueryPool(
		vk_cmd(),
		vkx.queries[gpu_timer.frame % GPU_FRAMES_IN_FLIGHT],
		0,
		VK_QUERIES,
	)
}

// The times of a finished frame's stamps, in nanoseconds; false until they're all there
@(private)
vk_read_stamps :: proc(frame: int, times: []u64) -> bool {
	if len(times) == 0 {
		return false
	}
	pool := vkx.queries[frame % GPU_FRAMES_IN_FLIGHT]
	if vk.GetQueryPoolResults(
		   vkx.device,
		   pool,
		   0,
		   u32(len(times)),
		   len(times) * 8,
		   raw_data(times),
		   8,
		   {._64},
	   ) !=
	   .SUCCESS {
		return false
	}
	period := f64(vkx.props.limits.timestampPeriod)
	for &t in times {
		t = u64(f64(t & vkx.timestamp_mask) * period)
	}
	return true
}
