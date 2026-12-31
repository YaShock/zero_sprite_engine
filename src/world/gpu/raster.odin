// Raster passes: a vertex and a fragment program drawing into a colour and a depth image with
// dynamic rendering. NME's content is never triangles: raster only draws shapes' bounds as
// places to start (raster/outline.slang meets each shape exactly in its fragments).
package gpu

import "core:fmt"
import vk "vendor:vulkan"

// A raster program: build/shaders/<name>.vert.spv and .frag.spv, one descriptor set seen by
// both, push constants. Depth: reversed (cleared to 0, test GREATER, written).
// What stays where several things are drawn: the nearest, by depth; no depth: r over what is there and the highest a; the highest g and b; added
Mix :: enum {
	Last,
	Over_Highest,
	Highest,
	Added,
	Over,
}

raster_create :: proc(
	g: ^Gpu,
	name: string,
	bindings: []Binding,
	push_size: u32,
	color_format, depth_format: vk.Format,
	mix := Mix.Last,
) -> (
	c: Compute,
) {
	vert := shader_module(g, fmt.tprintf("%s.vert.spv", name))
	frag := shader_module(g, fmt.tprintf("%s.frag.spv", name))
	defer vk.DestroyShaderModule(g.device, vert, nil)
	defer vk.DestroyShaderModule(g.device, frag, nil)
	program_setup(g, &c, name, bindings, push_size, {.VERTEX, .FRAGMENT})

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
		depthTestEnable  = true,
		depthWriteEnable = true,
		depthCompareOp   = .GREATER,
	}
	if depth_format == .UNDEFINED do depth.depthTestEnable, depth.depthWriteEnable = false, false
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
		// (its light already by its share; that share added to the image's alpha: on the sky how much of it is hidden, nothing beside a surface's -60000)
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
	gpci := vk.GraphicsPipelineCreateInfo {
		sType               = .GRAPHICS_PIPELINE_CREATE_INFO,
		pNext               = &rendering,
		flags               = {.CAPTURE_STATISTICS_KHR} if g.shader_stats else {},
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
		layout              = c.layout,
	}
	check(
		vk.CreateGraphicsPipelines(g.device, g.programs, 1, &gpci, nil, &c.pipeline),
		"vkCreateGraphicsPipelines",
	)
	if g.shader_stats do print_shader_stats(g, name, c.pipeline)
	return
}

Raster_More :: struct {
	program:   ^Compute,
	instances: u32,
	vertices:  u32, // 0: as the first program's
}

// A further program into the same images (its bindings its own)
@(private = "file")
also_draw :: proc(cmd: vk.CommandBuffer, then: Raster_More, push: rawptr, vertices: u32) {
	vk.CmdBindPipeline(cmd, .GRAPHICS, then.program.pipeline)
	vk.CmdBindDescriptorSets(cmd, .GRAPHICS, then.program.layout, 0, 1, &then.program.set, 0, nil)
	vk.CmdPushConstants(
		cmd,
		then.program.layout,
		then.program.stages,
		0,
		then.program.push_size,
		push,
	)
	vk.CmdDraw(cmd, then.vertices if then.vertices > 0 else vertices, then.instances, 0, 0)
}

// raster_draw's depth, kept, for a compute pass to read; then drawn onto again (onto)
depth_to_read :: proc(g: ^Gpu, depth: ^Image) {
	image_barrier(
		g.cmd,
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

// Draws `instances` Ã— `vertices` into `color` (kept in GENERAL, cleared to `clear`, then read by
// compute passes) and `depth` (cleared to 0), then a barrier for the compute passes after it. args: the number of
// instances from the GPU itself, a draw's four numbers at args_at; onto: what is there stays; first: drawn before c, timed on its own
raster_draw :: proc(
	g: ^Gpu,
	c: ^Compute,
	color, depth: ^Image,
	clear: [4]u32,
	vertices, instances: u32,
	push: rawptr = nil,
	size: [2]u32 = {},
	more: []Raster_More = nil,
	args: ^Buffer = nil,
	args_at := 0,
	keep_depth := false,
	onto := false,
	first: Raster_More = {},
) {
	cmd := g.cmd
	if args != nil do memory_barrier(cmd, {.COMPUTE_SHADER}, {.SHADER_STORAGE_WRITE}, {.DRAW_INDIRECT, .VERTEX_SHADER}, {.INDIRECT_COMMAND_READ, .SHADER_SAMPLED_READ, .SHADER_STORAGE_READ})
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
	if depth != nil do image_barrier(cmd, depth.image, .GENERAL if onto else .UNDEFINED, .DEPTH_ATTACHMENT_OPTIMAL, {.EARLY_FRAGMENT_TESTS, .LATE_FRAGMENT_TESTS, .COMPUTE_SHADER}, {.DEPTH_STENCIL_ATTACHMENT_WRITE}, {.EARLY_FRAGMENT_TESTS, .LATE_FRAGMENT_TESTS}, {.DEPTH_STENCIL_ATTACHMENT_READ, .DEPTH_STENCIL_ATTACHMENT_WRITE}, {.DEPTH})
	color_att := vk.RenderingAttachmentInfo {
		sType       = .RENDERING_ATTACHMENT_INFO,
		imageView   = color.view,
		imageLayout = .GENERAL,
		loadOp      = .LOAD if onto else .CLEAR,
		storeOp     = .STORE,
	}
	color_att.clearValue.color.uint32 = clear
	depth_att := vk.RenderingAttachmentInfo {
		sType       = .RENDERING_ATTACHMENT_INFO,
		imageView   = depth.view if depth != nil else 0,
		imageLayout = .DEPTH_ATTACHMENT_OPTIMAL,
		loadOp      = .LOAD if onto else .CLEAR,
		storeOp     = .STORE if keep_depth else .DONT_CARE,
	}
	area := vk.Rect2D {
		extent = color.extent if size == {} else {size.x, size.y},
	} 	// (size: only the images' corner)
	ri := vk.RenderingInfo {
		sType                = .RENDERING_INFO,
		renderArea           = area,
		layerCount           = 1,
		colorAttachmentCount = 1,
		pColorAttachments    = &color_att,
		pDepthAttachment     = &depth_att if depth != nil else nil,
	}
	vk.CmdBeginRendering(cmd, &ri)
	vp := vk.Viewport {
		width    = f32(area.extent.width),
		height   = f32(area.extent.height),
		minDepth = 0,
		maxDepth = 1,
	}
	vk.CmdSetViewport(cmd, 0, 1, &vp)
	vk.CmdSetScissor(cmd, 0, 1, &area)
	if first.instances > 0 {
		also_draw(cmd, first, push, vertices)
		stamp(g, first.program.name)
	}
	vk.CmdBindPipeline(cmd, .GRAPHICS, c.pipeline)
	if c.set != 0 do vk.CmdBindDescriptorSets(cmd, .GRAPHICS, c.layout, 0, 1, &c.set, 0, nil)
	if c.push_size > 0 do vk.CmdPushConstants(cmd, c.layout, c.stages, 0, c.push_size, push)
	if args != nil do vk.CmdDrawIndirect(cmd, args.buffer, vk.DeviceSize(args_at), 1, 16)
	else do vk.CmdDraw(cmd, vertices, instances, 0, 0)
	for then in more do if then.instances > 0 do also_draw(cmd, then, push, vertices)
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
	stamp(g, c.name)
}
