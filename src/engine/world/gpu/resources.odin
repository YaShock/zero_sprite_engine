// Images, buffers and compute programs.
package gpu

import "core:fmt"
import "core:mem"
import "core:os"
import "core:sync"
import vk "vendor:vulkan"

Image :: struct {
	image:  vk.Image,
	memory: vk.DeviceMemory,
	view:   vk.ImageView,
	format: vk.Format,
	extent: vk.Extent2D,
	depth:  u32, // 3D images: layers along z (0: a 2D image)
	taken:  int, // the card's memory it takes (memory_take)
}

Buffer :: struct {
	buffer: vk.Buffer,
	memory: vk.DeviceMemory,
	size:   int,
	mapped: rawptr, // non-nil for host-visible buffers
	taken:  int, // the card's memory it takes (memory_take)
}

// The card's memory the engine takes (2026-12-27; every timing report prints it): counted here as it is taken and given back, so
// it needs nothing from the driver and holds on every card. What lies in the computer's own memory (staging) is not in it, nor
// the window's own images and the driver's programs.
Card_Memory :: struct {
	now, most: int,
}
card_memory: Card_Memory

@(private)
memory_take :: proc(g: ^Gpu, mai: ^vk.MemoryAllocateInfo) -> int {
	if .DEVICE_LOCAL not_in g.memory.memoryHeaps[g.memory.memoryTypes[mai.memoryTypeIndex].heapIndex].flags do return 0
	size := int(mai.allocationSize)
	now := sync.atomic_add(&card_memory.now, size) + size
	for most := sync.atomic_load(&card_memory.most); now > most; {
		ok: bool
		most, ok = sync.atomic_compare_exchange_strong(&card_memory.most, most, now)
		if ok do break
	}
	return size
}

// depth > 0 makes a 3D image.
image_create :: proc(
	g: ^Gpu,
	w, h: u32,
	format: vk.Format,
	usage: vk.ImageUsageFlags,
	depth: u32 = 0,
) -> (
	img: Image,
) {
	img.format = format
	img.extent = {w, h}
	img.depth = depth
	ici := vk.ImageCreateInfo {
		sType         = .IMAGE_CREATE_INFO,
		imageType     = .D3 if depth > 0 else .D2,
		format        = format,
		extent        = {w, h, max(depth, 1)},
		mipLevels     = 1,
		arrayLayers   = 1,
		samples       = {._1},
		tiling        = .OPTIMAL,
		usage         = usage,
		sharingMode   = .EXCLUSIVE,
		initialLayout = .UNDEFINED,
	}
	card_image(g, &ici)
	check(vk.CreateImage(g.device, &ici, nil, &img.image), "vkCreateImage")
	req: vk.MemoryRequirements
	vk.GetImageMemoryRequirements(g.device, img.image, &req)
	mai := vk.MemoryAllocateInfo {
		sType           = .MEMORY_ALLOCATE_INFO,
		allocationSize  = req.size,
		memoryTypeIndex = memory_type(g, req.memoryTypeBits, {.DEVICE_LOCAL}),
	}
	card_allocated(
		g,
		vk.AllocateMemory(g.device, &mai, nil, &img.memory),
		int(mai.allocationSize),
		true,
	)
	img.taken = memory_take(g, &mai)
	check(vk.BindImageMemory(g.device, img.image, img.memory, 0), "vkBindImageMemory")
	vci := vk.ImageViewCreateInfo {
		sType = .IMAGE_VIEW_CREATE_INFO,
		image = img.image,
		viewType = .D3 if depth > 0 else .D2,
		format = format,
		subresourceRange = {aspectMask = image_aspect(format), levelCount = 1, layerCount = 1},
	}
	check(vk.CreateImageView(g.device, &vci, nil, &img.view), "vkCreateImageView")
	return
}

// A stack of square pictures, each with all its smaller copies (2026-12-30: the meadow's tile from many directions): `seen` for filtered
// reads (Sampler2DArray; colour in sRGB, so its means are right), `made` for a compute program to write the largest of each (RWTexture2DArray,
// rgba8, the program encodes sRGB itself). pictures_shrink then makes the smaller ones.
Pictures :: struct {
	seen, made:   Image, // one image, two views
	side, layers: u32,
}
pictures_create :: proc(g: ^Gpu, side, layers: u32) -> (p: Pictures) {
	p.side, p.layers = side, layers
	levels := u32(1)
	for side >> levels > 0 do levels += 1
	ici := vk.ImageCreateInfo {
		sType       = .IMAGE_CREATE_INFO,
		flags       = {.MUTABLE_FORMAT, .EXTENDED_USAGE},
		imageType   = .D2,
		format      = .R8G8B8A8_SRGB,
		extent      = {side, side, 1},
		mipLevels   = levels,
		arrayLayers = layers,
		samples     = {._1},
		tiling      = .OPTIMAL,
		usage       = {.SAMPLED, .STORAGE, .TRANSFER_SRC, .TRANSFER_DST},
		sharingMode = .EXCLUSIVE,
	}
	card_image(g, &ici)
	img := Image {
		format = ici.format,
		extent = {side, side},
	}
	check(vk.CreateImage(g.device, &ici, nil, &img.image), "vkCreateImage")
	req: vk.MemoryRequirements
	vk.GetImageMemoryRequirements(g.device, img.image, &req)
	mai := vk.MemoryAllocateInfo {
		sType           = .MEMORY_ALLOCATE_INFO,
		allocationSize  = req.size,
		memoryTypeIndex = memory_type(g, req.memoryTypeBits, {.DEVICE_LOCAL}),
	}
	card_allocated(
		g,
		vk.AllocateMemory(g.device, &mai, nil, &img.memory),
		int(mai.allocationSize),
		true,
	)
	img.taken = memory_take(g, &mai)
	check(vk.BindImageMemory(g.device, img.image, img.memory, 0), "vkBindImageMemory")
	view :: proc(
		g: ^Gpu,
		img: Image,
		format: vk.Format,
		levels, layers: u32,
		usage: vk.ImageUsageFlags,
	) -> (
		v: vk.ImageView,
	) {
		used := vk.ImageViewUsageCreateInfo {
			sType = .IMAGE_VIEW_USAGE_CREATE_INFO,
			usage = usage,
		}
		vci := vk.ImageViewCreateInfo {
			sType = .IMAGE_VIEW_CREATE_INFO,
			pNext = &used,
			image = img.image,
			viewType = .D2_ARRAY,
			format = format,
			subresourceRange = {aspectMask = {.COLOR}, levelCount = levels, layerCount = layers},
		}
		check(vk.CreateImageView(g.device, &vci, nil, &v), "vkCreateImageView")
		return
	}
	p.seen, p.made = img, img
	p.seen.view = view(g, img, .R8G8B8A8_SRGB, levels, layers, {.SAMPLED})
	p.made.view = view(g, img, .R8G8B8A8_UNORM, 1, layers, {.STORAGE})
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			stack_barrier(
				cmd,
				(^Image)(user).image,
				{0, vk.REMAINING_MIP_LEVELS},
				{0, vk.REMAINING_ARRAY_LAYERS},
				.UNDEFINED,
				{},
				{},
				{.COMPUTE_SHADER},
				{.SHADER_SAMPLED_READ, .SHADER_STORAGE_WRITE},
			)
		}, &img)
	return
}

@(private = "file")
stack_barrier :: proc(
	cmd: vk.CommandBuffer,
	image: vk.Image,
	levels, layers: [2]u32,
	old: vk.ImageLayout,
	src: vk.PipelineStageFlags2,
	src_access: vk.AccessFlags2,
	dst: vk.PipelineStageFlags2,
	dst_access: vk.AccessFlags2,
) {
	b := vk.ImageMemoryBarrier2 {
		sType = .IMAGE_MEMORY_BARRIER_2,
		srcStageMask = src,
		srcAccessMask = src_access,
		dstStageMask = dst,
		dstAccessMask = dst_access,
		oldLayout = old,
		newLayout = .GENERAL,
		srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		image = image,
		subresourceRange = {
			aspectMask = {.COLOR},
			baseMipLevel = levels[0],
			levelCount = levels[1],
			baseArrayLayer = layers[0],
			layerCount = layers[1],
		},
	}
	d := vk.DependencyInfo {
		sType                   = .DEPENDENCY_INFO,
		imageMemoryBarrierCount = 1,
		pImageMemoryBarriers    = &b,
	}
	vk.CmdPipelineBarrier2(cmd, &d)
}

// One picture's smaller copies, each from the one before it, inside the frame
pictures_shrink :: proc(g: ^Gpu, p: ^Pictures, layer: u32) {
	img := p.seen.image
	stack_barrier(
		g.cmd,
		img,
		{0, 1},
		{layer, 1},
		.GENERAL,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.BLIT},
		{.TRANSFER_READ},
	)
	for level := u32(1); p.side >> level > 0; level += 1 {
		from, to := i32(p.side >> (level - 1)), i32(p.side >> level)
		r := vk.ImageBlit {
			srcSubresource = {
				aspectMask = {.COLOR},
				mipLevel = level - 1,
				baseArrayLayer = layer,
				layerCount = 1,
			},
			srcOffsets = {{}, {from, from, 1}},
			dstSubresource = {
				aspectMask = {.COLOR},
				mipLevel = level,
				baseArrayLayer = layer,
				layerCount = 1,
			},
			dstOffsets = {{}, {to, to, 1}},
		}
		vk.CmdBlitImage(g.cmd, img, .GENERAL, img, .GENERAL, 1, &r, .LINEAR)
		stack_barrier(
			g.cmd,
			img,
			{level, 1},
			{layer, 1},
			.GENERAL,
			{.BLIT},
			{.TRANSFER_WRITE},
			{.BLIT, .COMPUTE_SHADER},
			{.TRANSFER_READ, .SHADER_SAMPLED_READ},
		)
	}
}

pictures_destroy :: proc(g: ^Gpu, p: ^Pictures) {
	vk.DestroyImageView(g.device, p.made.view, nil)
	image_destroy(g, &p.seen)
	p^ = {}
}

// Goes round both ways, between the smaller copies too, up to 16 looks along a slanted place where the card can
sampler_slanted :: proc(g: ^Gpu) -> (s: vk.Sampler) {
	sci := vk.SamplerCreateInfo {
		sType            = .SAMPLER_CREATE_INFO,
		magFilter        = .LINEAR,
		minFilter        = .LINEAR,
		mipmapMode       = .LINEAR,
		addressModeU     = .REPEAT,
		addressModeV     = .REPEAT,
		addressModeW     = .CLAMP_TO_EDGE,
		anisotropyEnable = b32(g.slanted),
		maxAnisotropy    = min(16, g.card.limits.maxSamplerAnisotropy) if g.slanted else 1,
		maxLod           = vk.LOD_CLAMP_NONE,
	}
	check(vk.CreateSampler(g.device, &sci, nil, &s), "vkCreateSampler")
	return
}

image_aspect :: proc(format: vk.Format) -> vk.ImageAspectFlags {
	#partial switch format {
	case .D32_SFLOAT, .D16_UNORM, .X8_D24_UNORM_PACK32:
		return {.DEPTH}
	}
	return {.COLOR}
}

image_destroy :: proc(g: ^Gpu, img: ^Image) {
	vk.DestroyImageView(g.device, img.view, nil)
	vk.DestroyImage(g.device, img.image, nil)
	vk.FreeMemory(g.device, img.memory, nil)
	sync.atomic_sub(&card_memory.now, img.taken)
	img^ = {}
}

// host = true: mapped, host-visible (uploads, read-backs); otherwise device-local.
// cached: a host buffer the CPU reads back from
buffer_create :: proc(
	g: ^Gpu,
	size: int,
	usage: vk.BufferUsageFlags,
	host := false,
	cached := false,
) -> (
	b: Buffer,
) {
	b.size = size
	bci := vk.BufferCreateInfo {
		sType       = .BUFFER_CREATE_INFO,
		size        = vk.DeviceSize(size),
		usage       = usage,
		sharingMode = .EXCLUSIVE,
	}
	check(vk.CreateBuffer(g.device, &bci, nil, &b.buffer), "vkCreateBuffer")
	req: vk.MemoryRequirements
	vk.GetBufferMemoryRequirements(g.device, b.buffer, &req)
	props: vk.MemoryPropertyFlags = {.HOST_VISIBLE, .HOST_COHERENT} if host else {.DEVICE_LOCAL}
	if cached do props += {.HOST_CACHED}
	mai := vk.MemoryAllocateInfo {
		sType           = .MEMORY_ALLOCATE_INFO,
		allocationSize  = req.size,
		memoryTypeIndex = memory_type(g, req.memoryTypeBits, props),
	}
	card_allocated(
		g,
		vk.AllocateMemory(g.device, &mai, nil, &b.memory),
		int(mai.allocationSize),
		!host,
	)
	b.taken = memory_take(g, &mai)
	check(vk.BindBufferMemory(g.device, b.buffer, b.memory, 0), "vkBindBufferMemory")
	if host do check(vk.MapMemory(g.device, b.memory, 0, vk.DeviceSize(size), {}, &b.mapped), "vkMapMemory")
	return
}

buffer_destroy :: proc(g: ^Gpu, b: ^Buffer) {
	vk.DestroyBuffer(g.device, b.buffer, nil)
	vk.FreeMemory(g.device, b.memory, nil)
	sync.atomic_sub(&card_memory.now, b.taken)
	b^ = {}
}

// Copies bytes into a device-local buffer through a temporary host buffer (blocking).
buffer_upload :: proc(g: ^Gpu, dst: ^Buffer, data: []byte) {
	staging := buffer_create(g, len(data), {.TRANSFER_SRC}, host = true)
	defer buffer_destroy(g, &staging)
	mem.copy(staging.mapped, raw_data(data), len(data))
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			p := (^[2]^Buffer)(user)
			region := vk.BufferCopy {
				size = vk.DeviceSize(p[0].size),
			}
			vk.CmdCopyBuffer(cmd, p[0].buffer, p[1].buffer, 1, &region)
		}, &[2]^Buffer{&staging, dst})
}

// Moves an image to GENERAL (storage and sampled use alike), once, after creating it.
image_general :: proc(g: ^Gpu, img: ^Image) {
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			image_barrier(
				cmd,
				(^Image)(user).image,
				.UNDEFINED,
				.GENERAL,
				{},
				{},
				{.COMPUTE_SHADER},
				{.SHADER_STORAGE_WRITE, .SHADER_SAMPLED_READ},
			)
		}, img)
}

// A linear, clamped sampler (for filtered reads such as distance bricks); round: it goes round from side to side.
sampler_create :: proc(g: ^Gpu, round := false) -> (s: vk.Sampler) {
	sci := vk.SamplerCreateInfo {
		sType        = .SAMPLER_CREATE_INFO,
		magFilter    = .LINEAR,
		minFilter    = .LINEAR,
		mipmapMode   = .NEAREST,
		addressModeU = .REPEAT if round else .CLAMP_TO_EDGE,
		addressModeV = .CLAMP_TO_EDGE,
		addressModeW = .CLAMP_TO_EDGE,
	}
	check(vk.CreateSampler(g.device, &sci, nil, &s), "vkCreateSampler")
	return
}

// Records and runs a one-off command buffer, waiting for it to finish.
once :: proc(g: ^Gpu, record: proc(cmd: vk.CommandBuffer, user: rawptr), user: rawptr) {
	cai := vk.CommandBufferAllocateInfo {
		sType              = .COMMAND_BUFFER_ALLOCATE_INFO,
		commandPool        = g.pool,
		level              = .PRIMARY,
		commandBufferCount = 1,
	}
	cmd: vk.CommandBuffer
	check(vk.AllocateCommandBuffers(g.device, &cai, &cmd), "vkAllocateCommandBuffers")
	cbi := vk.CommandBufferBeginInfo {
		sType = .COMMAND_BUFFER_BEGIN_INFO,
		flags = {.ONE_TIME_SUBMIT},
	}
	vk.BeginCommandBuffer(cmd, &cbi)
	record(cmd, user)
	vk.EndCommandBuffer(cmd)
	csi := vk.CommandBufferSubmitInfo {
		sType         = .COMMAND_BUFFER_SUBMIT_INFO,
		commandBuffer = cmd,
	}
	si := vk.SubmitInfo2 {
		sType                  = .SUBMIT_INFO_2,
		commandBufferInfoCount = 1,
		pCommandBufferInfos    = &csi,
	}
	check(vk.QueueSubmit2(g.queue, 1, &si, 0), "vkQueueSubmit2")
	vk.QueueWaitIdle(g.queue)
	vk.FreeCommandBuffers(g.device, g.pool, 1, &cmd)
}

// The first size bytes of a buffer into another's, at once
buffer_copy_once :: proc(g: ^Gpu, src, dst: ^Buffer, size: int) {
	Copy :: struct {
		src, dst: ^Buffer,
		size:     int,
	}
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferCopy {
				size = vk.DeviceSize(c.size),
			}
			vk.CmdCopyBuffer(cmd, c.src.buffer, c.dst.buffer, 1, &region)
		}, &Copy{src, dst, size})
}

// Waits until the GPU has done everything submitted (before replacing what frames in flight read)
wait_idle :: proc(g: ^Gpu) {
	vk.DeviceWaitIdle(g.device)
}

// Copies a device buffer (made with .TRANSFER_SRC) back to the CPU, for checks and debugging: waits
// for the GPU. out gets min(len(out), b.size) bytes.
buffer_read :: proc(g: ^Gpu, b: ^Buffer, out: []byte) {
	vk.DeviceWaitIdle(g.device)
	n := min(len(out), b.size)
	host := buffer_create(g, n, {.TRANSFER_DST}, host = true)
	defer buffer_destroy(g, &host)
	Copy :: struct {
		src, dst: ^Buffer,
		n:        int,
	}
	c := Copy{b, &host, n}
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferCopy {
				size = vk.DeviceSize(c.n),
			}
			vk.CmdCopyBuffer(cmd, c.src.buffer, c.dst.buffer, 1, &region)
		}, &c)
	mem.copy(raw_data(out), host.mapped, n)
}

// A compute program: one SPIR-V module, one descriptor set (storage images, storage
// buffers and sampled images at bindings 0..n-1, in the order given) and push constants.
Binding :: union {
	^Image,
	^Buffer,
	Sampled,
	Uniform,
	Texels,
	Table,
}

// A uniform buffer and, at binding ROWS_BINDING, the larger rows that go with it, read as a texel buffer of uint4 (E7: the
// scene's objects, lib/scene.slang's Top and object_rows). One a program.
Table :: struct {
	buffer, rows: ^Buffer,
}
ROWS_BINDING :: 60

// A buffer read as a uniform texel buffer (Buffer<T> in Slang) of the given format: through the
// texture cache, which Pascal keeps in L1 (storage buffer reads go to L2). Needs the buffer made
// with .UNIFORM_TEXEL_BUFFER.
Texels :: struct {
	buffer: ^Buffer,
	format: vk.Format,
}

// A buffer read as a uniform buffer (data every lane reads alike: the constant cache broadcasts
// it; storage buffers are not kept in L1 on Pascal).
Uniform :: struct {
	buffer: ^Buffer,
}

// An image read through a sampler (a combined image sampler; the image in GENERAL).
Sampled :: struct {
	image:   ^Image,
	sampler: vk.Sampler,
}

Compute :: struct {
	name:       string,
	pipeline:   vk.Pipeline,
	layout:     vk.PipelineLayout,
	set_layout: vk.DescriptorSetLayout,
	pool:       vk.DescriptorPool,
	set:        vk.DescriptorSet,
	push_size:  u32,
	stages:     vk.ShaderStageFlags, // where the bindings and push constants are seen
	views:      [dynamic]vk.BufferView, // for Texels bindings
}

// A shader module of a world shader (shaders.odin: compiled first if it is stale; `include`: a
// generated_folder for its includes)
shader_module :: proc(g: ^Gpu, file: string, include := "") -> (module: vk.ShaderModule) {
	code := shader_spirv(file, include)
	smci := vk.ShaderModuleCreateInfo {
		sType    = .SHADER_MODULE_CREATE_INFO,
		codeSize = len(code),
		pCode    = cast(^u32)raw_data(code),
	}
	check(vk.CreateShaderModule(g.device, &smci, nil, &module), "vkCreateShaderModule")
	return
}

compute_create :: proc(
	g: ^Gpu,
	name: string,
	bindings: []Binding,
	push_size: u32 = 0,
	include := "",
) -> (
	c: Compute,
) {
	module := shader_module(g, fmt.tprintf("%s.spv", name), include)
	defer vk.DestroyShaderModule(g.device, module, nil)
	program_setup(g, &c, name, bindings, push_size, {.COMPUTE})
	cpci := vk.ComputePipelineCreateInfo {
		sType = .COMPUTE_PIPELINE_CREATE_INFO,
		flags = {.CAPTURE_STATISTICS_KHR} if g.shader_stats else {},
		stage = {
			sType = .PIPELINE_SHADER_STAGE_CREATE_INFO,
			stage = {.COMPUTE},
			module = module,
			pName = "main",
		},
		layout = c.layout,
	}
	check(
		vk.CreateComputePipelines(g.device, g.programs, 1, &cpci, nil, &c.pipeline),
		"vkCreateComputePipelines",
	)
	if g.shader_stats do print_shader_stats(g, name, c.pipeline)
	return
}

// A program's descriptor set (bindings 0..n-1 in the order given) and layout, seen by `stages`.
program_setup :: proc(
	g: ^Gpu,
	c: ^Compute,
	name: string,
	bindings: []Binding,
	push_size: u32,
	stages: vk.ShaderStageFlags,
) {
	c.name = name
	c.push_size = push_size
	c.stages = stages
	layout_bindings := make(
		[dynamic]vk.DescriptorSetLayoutBinding,
		len(bindings),
		context.temp_allocator,
	)
	n_images, n_buffers, n_sampled, n_uniform, n_texels: u32
	for b, i in bindings {
		kind: vk.DescriptorType
		switch _ in b {
		case ^Image:
			kind = .STORAGE_IMAGE; n_images += 1
		case ^Buffer:
			kind = .STORAGE_BUFFER; n_buffers += 1
		case Sampled:
			kind = .COMBINED_IMAGE_SAMPLER; n_sampled += 1
		case Uniform:
			kind = .UNIFORM_BUFFER; n_uniform += 1
		case Texels:
			kind = .UNIFORM_TEXEL_BUFFER; n_texels += 1
		case Table:
			kind = .UNIFORM_BUFFER; n_uniform += 1; n_texels += 1
			append(
				&layout_bindings,
				vk.DescriptorSetLayoutBinding {
					binding = ROWS_BINDING,
					descriptorType = .UNIFORM_TEXEL_BUFFER,
					descriptorCount = 1,
					stageFlags = stages,
				},
			)
		}
		layout_bindings[i] = {
			binding         = u32(i),
			descriptorType  = kind,
			descriptorCount = 1,
			stageFlags      = stages,
		}
	}
	card_program(g, name, push_size, n_images, n_buffers, n_sampled, n_uniform, n_texels)
	dslci := vk.DescriptorSetLayoutCreateInfo {
		sType        = .DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
		bindingCount = u32(len(layout_bindings)),
		pBindings    = raw_data(layout_bindings),
	}
	check(
		vk.CreateDescriptorSetLayout(g.device, &dslci, nil, &c.set_layout),
		"vkCreateDescriptorSetLayout",
	)

	push := vk.PushConstantRange {
		stageFlags = stages,
		size       = push_size,
	}
	plci := vk.PipelineLayoutCreateInfo {
		sType                  = .PIPELINE_LAYOUT_CREATE_INFO,
		setLayoutCount         = 1,
		pSetLayouts            = &c.set_layout,
		pushConstantRangeCount = 1 if push_size > 0 else 0,
		pPushConstantRanges    = &push,
	}
	check(vk.CreatePipelineLayout(g.device, &plci, nil, &c.layout), "vkCreatePipelineLayout")

	sizes: [5]vk.DescriptorPoolSize
	n_sizes: u32
	if n_images > 0 {sizes[n_sizes] = {
			type            = .STORAGE_IMAGE,
			descriptorCount = n_images,
		}; n_sizes += 1}
	if n_buffers > 0 {sizes[n_sizes] = {
			type            = .STORAGE_BUFFER,
			descriptorCount = n_buffers,
		}; n_sizes += 1}
	if n_sampled > 0 {sizes[n_sizes] = {
			type            = .COMBINED_IMAGE_SAMPLER,
			descriptorCount = n_sampled,
		}; n_sizes += 1}
	if n_uniform > 0 {sizes[n_sizes] = {
			type            = .UNIFORM_BUFFER,
			descriptorCount = n_uniform,
		}; n_sizes += 1}
	if n_texels > 0 {sizes[n_sizes] = {
			type            = .UNIFORM_TEXEL_BUFFER,
			descriptorCount = n_texels,
		}; n_sizes += 1}
	if n_sizes > 0 {
		dpci := vk.DescriptorPoolCreateInfo {
			sType         = .DESCRIPTOR_POOL_CREATE_INFO,
			maxSets       = 1,
			poolSizeCount = n_sizes,
			pPoolSizes    = &sizes[0],
		}
		check(vk.CreateDescriptorPool(g.device, &dpci, nil, &c.pool), "vkCreateDescriptorPool")
		dsai := vk.DescriptorSetAllocateInfo {
			sType              = .DESCRIPTOR_SET_ALLOCATE_INFO,
			descriptorPool     = c.pool,
			descriptorSetCount = 1,
			pSetLayouts        = &c.set_layout,
		}
		check(vk.AllocateDescriptorSets(g.device, &dsai, &c.set), "vkAllocateDescriptorSets")
		compute_bind(g, c, bindings)
	}
}

// The driver's statistics of a compute pipeline (VK_KHR_pipeline_executable_properties).
print_shader_stats :: proc(g: ^Gpu, name: string, pipeline: vk.Pipeline) {
	info := vk.PipelineExecutableInfoKHR {
		sType    = .PIPELINE_EXECUTABLE_INFO_KHR,
		pipeline = pipeline,
	}
	n: u32
	vk.GetPipelineExecutableStatisticsKHR(g.device, &info, &n, nil)
	stats := make([]vk.PipelineExecutableStatisticKHR, n, context.temp_allocator)
	for &s in stats do s.sType = .PIPELINE_EXECUTABLE_STATISTIC_KHR
	vk.GetPipelineExecutableStatisticsKHR(g.device, &info, &n, raw_data(stats))
	fmt.printf("shader %s:", name)
	for &s in stats {
		label := cstring(raw_data(s.name[:]))
		switch s.format {
		case .BOOL32:
			fmt.printf(" %s=%v", label, s.value.b32)
		case .INT64:
			fmt.printf(" %s=%d", label, s.value.i64)
		case .UINT64:
			fmt.printf(" %s=%d", label, s.value.u64)
		case .FLOAT64:
			fmt.printf(" %s=%.2f", label, s.value.f64)
		}
	}
	fmt.println()
}

// Points the program's bindings at (new) resources, e.g. after a resize.
compute_bind :: proc(g: ^Gpu, c: ^Compute, bindings: []Binding) {
	writes := make(
		[dynamic]vk.WriteDescriptorSet,
		len(bindings),
		len(bindings) + 1,
		context.temp_allocator,
	)
	images := make([]vk.DescriptorImageInfo, len(bindings), context.temp_allocator)
	buffers := make([]vk.DescriptorBufferInfo, len(bindings), context.temp_allocator)
	texels := make([]vk.BufferView, len(bindings), context.temp_allocator)
	texel_view :: proc(
		g: ^Gpu,
		c: ^Compute,
		buffer: ^Buffer,
		format: vk.Format,
	) -> (
		view: vk.BufferView,
	) {
		card_texels(g, format, buffer.size)
		bvci := vk.BufferViewCreateInfo {
			sType  = .BUFFER_VIEW_CREATE_INFO,
			buffer = buffer.buffer,
			format = format,
			range  = vk.DeviceSize(vk.WHOLE_SIZE),
		}
		check(vk.CreateBufferView(g.device, &bvci, nil, &view), "vkCreateBufferView")
		append(&c.views, view)
		return
	}
	for v in c.views do vk.DestroyBufferView(g.device, v, nil)
	clear(&c.views)
	for b, i in bindings {
		writes[i] = {
			sType           = .WRITE_DESCRIPTOR_SET,
			dstSet          = c.set,
			dstBinding      = u32(i),
			descriptorCount = 1,
		}
		switch r in b {
		case ^Image:
			images[i] = {
				imageView   = r.view,
				imageLayout = .GENERAL,
			}
			writes[i].descriptorType = .STORAGE_IMAGE
			writes[i].pImageInfo = &images[i]
		case ^Buffer:
			buffers[i] = {
				buffer = r.buffer,
				range  = vk.DeviceSize(vk.WHOLE_SIZE),
			}
			writes[i].descriptorType = .STORAGE_BUFFER
			writes[i].pBufferInfo = &buffers[i]
		case Sampled:
			images[i] = {
				sampler     = r.sampler,
				imageView   = r.image.view,
				imageLayout = .GENERAL,
			}
			writes[i].descriptorType = .COMBINED_IMAGE_SAMPLER
			writes[i].pImageInfo = &images[i]
		case Uniform:
			buffers[i] = {
				buffer = r.buffer.buffer,
				range  = vk.DeviceSize(vk.WHOLE_SIZE),
			}
			writes[i].descriptorType = .UNIFORM_BUFFER
			writes[i].pBufferInfo = &buffers[i]
		case Texels:
			texels[i] = texel_view(g, c, r.buffer, r.format)
			writes[i].descriptorType = .UNIFORM_TEXEL_BUFFER
			writes[i].pTexelBufferView = &texels[i]
		case Table:
			buffers[i] = {
				buffer = r.buffer.buffer,
				range  = vk.DeviceSize(vk.WHOLE_SIZE),
			}
			writes[i].descriptorType = .UNIFORM_BUFFER
			writes[i].pBufferInfo = &buffers[i]
			texels[i] = texel_view(g, c, r.rows, .R32G32B32A32_UINT)
			append(
				&writes,
				vk.WriteDescriptorSet {
					sType = .WRITE_DESCRIPTOR_SET,
					dstSet = c.set,
					dstBinding = ROWS_BINDING,
					descriptorCount = 1,
					descriptorType = .UNIFORM_TEXEL_BUFFER,
					pTexelBufferView = &texels[i],
				},
			)
		}
	}
	vk.UpdateDescriptorSets(g.device, u32(len(writes)), raw_data(writes), 0, nil)
}

compute_destroy :: proc(g: ^Gpu, c: ^Compute) {
	vk.DestroyPipeline(g.device, c.pipeline, nil)
	vk.DestroyPipelineLayout(g.device, c.layout, nil)
	vk.DestroyDescriptorPool(g.device, c.pool, nil)
	vk.DestroyDescriptorSetLayout(g.device, c.set_layout, nil)
	for v in c.views do vk.DestroyBufferView(g.device, v, nil)
	delete(c.views)
	c^ = {}
}

// Dispatches enough 8×8 groups to cover w×h, then a compute→compute barrier
// so the next pass sees the writes. Push data must be push_size bytes.
compute_run :: proc(g: ^Gpu, c: ^Compute, w, h: u32, push: rawptr = nil) {
	compute_record(g.cmd, c, {(w + 7) / 8, (h + 7) / 8, 1}, push)
	stamp(g, c.name)
}

// Fills size bytes of b from offset with value inside the frame, before the next compute pass.
buffer_fill :: proc(g: ^Gpu, b: ^Buffer, offset, size: int, value: u32) {
	vk.CmdFillBuffer(g.cmd, b.buffer, vk.DeviceSize(offset), vk.DeviceSize(size), value)
	memory_barrier(
		g.cmd,
		{.CLEAR},
		{.TRANSFER_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_READ, .SHADER_STORAGE_WRITE},
	)
}

// Writes data (at most 64 KB, a multiple of 4 bytes) into b inside the frame: after the passes
// before it (and the frame before's) have read b, before the next compute pass reads it.
buffer_update :: proc(g: ^Gpu, b: ^Buffer, data: []byte) {
	memory_barrier(g.cmd, {.COMPUTE_SHADER}, {}, {.COPY}, {})
	vk.CmdUpdateBuffer(g.cmd, b.buffer, 0, vk.DeviceSize(len(data)), raw_data(data))
	memory_barrier(
		g.cmd,
		{.COPY},
		{.TRANSFER_WRITE},
		{.COMPUTE_SHADER},
		{.UNIFORM_READ, .SHADER_STORAGE_READ},
	)
}

// In-frame writes of any size (E1): writes_begin waits for every earlier command (this frame's
// and the frames' before, in queue order) to be done reading; buffer_write copies data through the
// frame slot's staging buffer into dst at offset; writes_end makes the writes visible to every
// later reader. Use them at the frame's start, before the passes. false: the frame's room
// (STAGING_SIZE) is used up, nothing written.
writes_begin :: proc(g: ^Gpu) {
	memory_barrier(g.cmd, {.ALL_COMMANDS}, {}, {.COPY}, {.TRANSFER_WRITE})
}

buffer_write :: proc(g: ^Gpu, dst: ^Buffer, offset: int, data: []byte) -> bool {
	if len(data) == 0 do return true
	at := (g.staged + 15) &~ 15
	if at + len(data) > STAGING_SIZE || offset + len(data) > dst.size do return false
	st := &g.staging[g.slot]
	mem.copy(rawptr(uintptr(st.mapped) + uintptr(at)), raw_data(data), len(data))
	region := vk.BufferCopy {
		srcOffset = vk.DeviceSize(at),
		dstOffset = vk.DeviceSize(offset),
		size      = vk.DeviceSize(len(data)),
	}
	vk.CmdCopyBuffer(g.cmd, st.buffer, dst.buffer, 1, &region)
	g.staged = at + len(data)
	return true
}

writes_end :: proc(g: ^Gpu) {
	memory_barrier(g.cmd, {.COPY}, {.TRANSFER_WRITE}, {.ALL_COMMANDS}, {.MEMORY_READ})
}

// Dispatches the groups a pass before wrote at args + offset (3 u32; the buffer needs
// INDIRECT_BUFFER usage), timed like compute_run.
compute_run_indirect :: proc(
	g: ^Gpu,
	c: ^Compute,
	args: ^Buffer,
	offset: int,
	push: rawptr = nil,
) {
	memory_barrier(
		g.cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.DRAW_INDIRECT},
		{.INDIRECT_COMMAND_READ},
	)
	vk.CmdBindPipeline(g.cmd, .COMPUTE, c.pipeline)
	if c.set != 0 do vk.CmdBindDescriptorSets(g.cmd, .COMPUTE, c.layout, 0, 1, &c.set, 0, nil)
	if c.push_size > 0 do vk.CmdPushConstants(g.cmd, c.layout, c.stages, 0, c.push_size, push)
	vk.CmdDispatchIndirect(g.cmd, args.buffer, vk.DeviceSize(offset))
	memory_barrier(
		g.cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_READ, .SHADER_STORAGE_WRITE, .SHADER_SAMPLED_READ},
	)
	stamp(g, c.name)
}

// Records a dispatch of whole groups and the barrier after it (no timestamp).
compute_record :: proc(cmd: vk.CommandBuffer, c: ^Compute, groups: [3]u32, push: rawptr = nil) {
	vk.CmdBindPipeline(cmd, .COMPUTE, c.pipeline)
	if c.set != 0 do vk.CmdBindDescriptorSets(cmd, .COMPUTE, c.layout, 0, 1, &c.set, 0, nil)
	if c.push_size > 0 do vk.CmdPushConstants(cmd, c.layout, c.stages, 0, c.push_size, push)
	vk.CmdDispatch(cmd, groups.x, groups.y, groups.z)
	memory_barrier(
		cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_READ, .SHADER_STORAGE_WRITE, .SHADER_SAMPLED_READ},
	)
}

// Runs one dispatch outside the frame and waits for it (building things at the start).
compute_once :: proc(g: ^Gpu, c: ^Compute, groups: [3]u32, push: rawptr = nil) {
	Job :: struct {
		c:      ^Compute,
		groups: [3]u32,
		push:   rawptr,
	}
	job := Job{c, groups, push}
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			j := (^Job)(user)
			compute_record(cmd, j.c, j.groups, j.push)
		}, &job)
}

memory_barrier :: proc(
	cmd: vk.CommandBuffer,
	src: vk.PipelineStageFlags2,
	src_access: vk.AccessFlags2,
	dst: vk.PipelineStageFlags2,
	dst_access: vk.AccessFlags2,
) {
	mb := vk.MemoryBarrier2 {
		sType         = .MEMORY_BARRIER_2,
		srcStageMask  = src,
		srcAccessMask = src_access,
		dstStageMask  = dst,
		dstAccessMask = dst_access,
	}
	di := vk.DependencyInfo {
		sType              = .DEPENDENCY_INFO,
		memoryBarrierCount = 1,
		pMemoryBarriers    = &mb,
	}
	vk.CmdPipelineBarrier2(cmd, &di)
}

image_barrier :: proc(
	cmd: vk.CommandBuffer,
	image: vk.Image,
	old, new: vk.ImageLayout,
	src: vk.PipelineStageFlags2,
	src_access: vk.AccessFlags2,
	dst: vk.PipelineStageFlags2,
	dst_access: vk.AccessFlags2,
	aspect: vk.ImageAspectFlags = {.COLOR},
) {
	ib := vk.ImageMemoryBarrier2 {
		sType = .IMAGE_MEMORY_BARRIER_2,
		srcStageMask = src,
		srcAccessMask = src_access,
		dstStageMask = dst,
		dstAccessMask = dst_access,
		oldLayout = old,
		newLayout = new,
		srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		image = image,
		subresourceRange = {aspectMask = aspect, levelCount = 1, layerCount = 1},
	}
	di := vk.DependencyInfo {
		sType                   = .DEPENDENCY_INFO,
		imageMemoryBarrierCount = 1,
		pImageMemoryBarriers    = &ib,
	}
	vk.CmdPipelineBarrier2(cmd, &di)
}
