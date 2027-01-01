package engine

// Raster passes of a program's own: a vertex and a fragment program (GpuProgram, as in
// vk_compute.odin) drawing into a color image and a depth image with dynamic rendering. There are
// no vertex buffers: the vertex program makes its corners from their number and its bindings. The
// 3D world draws its shapes' bounds so, as places to meet each shape exactly in the fragments.

import vk "vendor:vulkan"

// What stays where several things are drawn
RasterMix :: enum {
	Last, // the nearest, by depth; the last one without a depth image
	Over_Highest, // r over what is there, and the highest a
	Highest, // the highest g and b
	Added, // r, g and b added
	Over, // premultiplied color over what is there, the alphas added
}

// A raster program from its SPIR-V, whose entries are both `main`; one descriptor set and the push
// constants are seen by both stages. Depth is reversed: cleared to 0, nearer is greater
// (`depth_format` .UNDEFINED: none).
raster_create :: proc(
	name: string,
	vertex, fragment: []byte,
	bindings: []Binding,
	push_size: u32,
	color_format, depth_format: vk.Format,
	mix := RasterMix.Last,
) -> (
	p: GpuProgram,
) {
	vert, frag := program_module(vertex), program_module(fragment)
	defer vk.DestroyShaderModule(vkx.device, vert, nil)
	defer vk.DestroyShaderModule(vkx.device, frag, nil)
	program_setup(&p, name, bindings, push_size, {.VERTEX, .FRAGMENT})

	stages := [2]vk.PipelineShaderStageCreateInfo {
		{
			sType = .PIPELINE_SHADER_STAGE_CREATE_INFO,
			stage = {.VERTEX},
			module = vert,
			pName = "main",
		},
		{
			sType = .PIPELINE_SHADER_STAGE_CREATE_INFO,
			stage = {.FRAGMENT},
			module = frag,
			pName = "main",
		},
	}
	vertex_input := vk.PipelineVertexInputStateCreateInfo {
		sType = .PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
	}
	assembly := vk.PipelineInputAssemblyStateCreateInfo {
		sType    = .PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
		topology = .TRIANGLE_LIST,
	}
	viewport := vk.PipelineViewportStateCreateInfo {
		sType         = .PIPELINE_VIEWPORT_STATE_CREATE_INFO,
		viewportCount = 1,
		scissorCount  = 1,
	}
	raster := vk.PipelineRasterizationStateCreateInfo {
		sType       = .PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
		polygonMode = .FILL,
		cullMode    = {}, // the vertex program drops back faces itself (boxes may be mirrored)
		frontFace   = .COUNTER_CLOCKWISE,
		lineWidth   = 1,
	}
	multisample := vk.PipelineMultisampleStateCreateInfo {
		sType                = .PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
		rasterizationSamples = {._1},
	}
	depth := vk.PipelineDepthStencilStateCreateInfo {
		sType            = .PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
		depthTestEnable  = b32(depth_format != .UNDEFINED),
		depthWriteEnable = b32(depth_format != .UNDEFINED),
		depthCompareOp   = .GREATER,
	}
	attachment := vk.PipelineColorBlendAttachmentState {
		colorWriteMask = {.R, .G, .B, .A},
	}
	switch mix {
	case .Last:
	case .Over_Highest:
		attachment = {
			blendEnable         = true,
			srcColorBlendFactor = .ONE,
			dstColorBlendFactor = .ONE_MINUS_SRC_COLOR,
			colorBlendOp        = .ADD,
			srcAlphaBlendFactor = .ONE,
			dstAlphaBlendFactor = .ONE,
			alphaBlendOp        = .MAX,
			colorWriteMask      = {.R, .A},
		}
	case .Added:
		attachment = {
			blendEnable         = true,
			srcColorBlendFactor = .ONE,
			dstColorBlendFactor = .ONE,
			colorBlendOp        = .ADD,
			srcAlphaBlendFactor = .ZERO,
			dstAlphaBlendFactor = .ONE,
			alphaBlendOp        = .ADD,
			colorWriteMask      = {.R, .G, .B},
		}
	case .Over:
		// The light comes multiplied by its share, and that share is added to the image's alpha (in
		// the world: how much of the sky is hidden; nothing beside a surface's -60000)
		attachment = {
			blendEnable         = true,
			srcColorBlendFactor = .ONE,
			dstColorBlendFactor = .ONE_MINUS_SRC_ALPHA,
			colorBlendOp        = .ADD,
			srcAlphaBlendFactor = .ONE,
			dstAlphaBlendFactor = .ONE,
			alphaBlendOp        = .ADD,
			colorWriteMask      = {.R, .G, .B, .A},
		}
	case .Highest:
		attachment = {
			blendEnable         = true,
			srcColorBlendFactor = .ONE,
			dstColorBlendFactor = .ONE,
			colorBlendOp        = .MAX,
			srcAlphaBlendFactor = .ONE,
			dstAlphaBlendFactor = .ONE,
			alphaBlendOp        = .MAX,
			colorWriteMask      = {.G, .B},
		}
	}
	blend := vk.PipelineColorBlendStateCreateInfo {
		sType           = .PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
		attachmentCount = 1,
		pAttachments    = &attachment,
	}
	dynamic_states := [2]vk.DynamicState{.VIEWPORT, .SCISSOR}
	dyn := vk.PipelineDynamicStateCreateInfo {
		sType             = .PIPELINE_DYNAMIC_STATE_CREATE_INFO,
		dynamicStateCount = 2,
		pDynamicStates    = &dynamic_states[0],
	}
	color_format := color_format
	rendering := vk.PipelineRenderingCreateInfo {
		sType                   = .PIPELINE_RENDERING_CREATE_INFO,
		colorAttachmentCount    = 1,
		pColorAttachmentFormats = &color_format,
		depthAttachmentFormat   = depth_format,
	}
	info := vk.GraphicsPipelineCreateInfo {
		sType               = .GRAPHICS_PIPELINE_CREATE_INFO,
		pNext               = &rendering,
		flags               = program_flags(),
		stageCount          = 2,
		pStages             = &stages[0],
		pVertexInputState   = &vertex_input,
		pInputAssemblyState = &assembly,
		pViewportState      = &viewport,
		pRasterizationState = &raster,
		pMultisampleState   = &multisample,
		pDepthStencilState  = &depth,
		pColorBlendState    = &blend,
		pDynamicState       = &dyn,
		layout              = p.layout,
	}
	vk_check(
		vk.CreateGraphicsPipelines(vkx.device, vkx.program_cache, 1, &info, nil, &p.pipeline),
		"vkCreateGraphicsPipelines",
	)
	print_statistics(&p)
	return
}

// A further program of a raster_draw, drawn into the same images with the same push constants
RasterMore :: struct {
	program:   ^GpuProgram,
	instances: u32, // 0: not drawn
	vertices:  u32, // 0: as the draw's own program
}

@(private = "file")
draw_more :: proc(cmd: vk.CommandBuffer, more: RasterMore, push: rawptr, vertices: u32) {
	use_program(cmd, .GRAPHICS, more.program, push)
	vk.CmdDraw(cmd, more.vertices if more.vertices > 0 else vertices, more.instances, 0, 0)
}

// Readies a raster_draw's depth (kept with keep_depth) for compute passes to read; it can be
// drawn onto again afterwards (onto)
depth_to_read :: proc(depth: ^Image) {
	image_barrier(
		frame_commands(),
		depth.image,
		.DEPTH_ATTACHMENT_OPTIMAL,
		.GENERAL,
		{.LATE_FRAGMENT_TESTS},
		{.DEPTH_STENCIL_ATTACHMENT_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_SAMPLED_READ},
		{.DEPTH},
	)
}

// Draws `instances` × `vertices` in the frame into `color` (kept in GENERAL layout, cleared to
// `clear`) and `depth` (nil: none; cleared to 0), then readies the color for the compute passes
// after it. Timed as the program's pass.
//   size        only the images' corner, so large ({}: all)
//   first       drawn before the program, timed on its own
//   more        drawn after it
//   args        the draw's four numbers come from this buffer at args_at, written on the GPU
//   keep_depth  the depth is read or drawn onto later
//   onto        what the images hold stays (the depth after depth_to_read)
raster_draw :: proc(
	p: ^GpuProgram,
	color, depth: ^Image,
	clear: [4]u32,
	vertices, instances: u32,
	push: rawptr = nil,
	size: [2]u32 = {},
	more: []RasterMore = nil,
	args: ^Buffer = nil,
	args_at := 0,
	keep_depth := false,
	onto := false,
	first: RasterMore = {},
) {
	cmd := frame_commands()
	if args != nil {
		memory_barrier(
			cmd,
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
			{.DRAW_INDIRECT, .VERTEX_SHADER},
			{.INDIRECT_COMMAND_READ, .SHADER_SAMPLED_READ, .SHADER_STORAGE_READ},
		)
	}
	image_barrier(
		cmd,
		color.image,
		.GENERAL if onto else .UNDEFINED,
		.GENERAL,
		{.COMPUTE_SHADER, .COLOR_ATTACHMENT_OUTPUT},
		{.SHADER_STORAGE_READ, .COLOR_ATTACHMENT_WRITE},
		{.COLOR_ATTACHMENT_OUTPUT},
		{.COLOR_ATTACHMENT_WRITE, .COLOR_ATTACHMENT_READ},
	)
	if depth != nil {
		image_barrier(
			cmd,
			depth.image,
			.GENERAL if onto else .UNDEFINED,
			.DEPTH_ATTACHMENT_OPTIMAL,
			{.EARLY_FRAGMENT_TESTS, .LATE_FRAGMENT_TESTS, .COMPUTE_SHADER},
			{.DEPTH_STENCIL_ATTACHMENT_WRITE},
			{.EARLY_FRAGMENT_TESTS, .LATE_FRAGMENT_TESTS},
			{.DEPTH_STENCIL_ATTACHMENT_READ, .DEPTH_STENCIL_ATTACHMENT_WRITE},
			{.DEPTH},
		)
	}
	color_target := vk.RenderingAttachmentInfo {
		sType       = .RENDERING_ATTACHMENT_INFO,
		imageView   = color.view,
		imageLayout = .GENERAL,
		loadOp      = .LOAD if onto else .CLEAR,
		storeOp     = .STORE,
	}
	color_target.clearValue.color.uint32 = clear
	depth_target := vk.RenderingAttachmentInfo {
		sType       = .RENDERING_ATTACHMENT_INFO,
		imageView   = depth.view if depth != nil else 0,
		imageLayout = .DEPTH_ATTACHMENT_OPTIMAL,
		loadOp      = .LOAD if onto else .CLEAR,
		storeOp     = .STORE if keep_depth else .DONT_CARE,
	}
	area := vk.Rect2D {
		extent = color.extent if size == {} else {size.x, size.y},
	}
	rendering := vk.RenderingInfo {
		sType                = .RENDERING_INFO,
		renderArea           = area,
		layerCount           = 1,
		colorAttachmentCount = 1,
		pColorAttachments    = &color_target,
		pDepthAttachment     = &depth_target if depth != nil else nil,
	}
	vk.CmdBeginRendering(cmd, &rendering)
	viewport := vk.Viewport {
		width    = f32(area.extent.width),
		height   = f32(area.extent.height),
		minDepth = 0,
		maxDepth = 1,
	}
	vk.CmdSetViewport(cmd, 0, 1, &viewport)
	vk.CmdSetScissor(cmd, 0, 1, &area)
	if first.instances > 0 {
		draw_more(cmd, first, push, vertices)
		gpu_pass(first.program.name)
	}
	use_program(cmd, .GRAPHICS, p, push)
	if args != nil {
		vk.CmdDrawIndirect(cmd, args.buffer, vk.DeviceSize(args_at), 1, 16)
	} else {
		vk.CmdDraw(cmd, vertices, instances, 0, 0)
	}
	for m in more {
		if m.instances > 0 {
			draw_more(cmd, m, push, vertices)
		}
	}
	vk.CmdEndRendering(cmd)
	image_barrier(
		cmd,
		color.image,
		.GENERAL,
		.GENERAL,
		{.COLOR_ATTACHMENT_OUTPUT},
		{.COLOR_ATTACHMENT_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_READ},
	)
	gpu_pass(p.name)
}
