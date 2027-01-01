package engine

// Images, buffers and samplers for programs of a program's own (vk_compute.odin, vk_raster.odin):
// the 3D world draws its frame with them (src/engine/world). Unlike the engine's own images
// (vk_device.odin: bottom-up rows, layouts tracked, destroyed once no frame uses them), these are
// plain Vulkan ones: rows top first, kept in GENERAL layout between passes, barriers by the code
// that uses them, and destroyed at once (wait_idle first if a frame in flight may read them).
//
// What writes "in the frame" records into the frame's command buffer, between begin_frame and
// end_frame, in order with the passes; the rest runs at once and waits for the GPU.

import "core:mem"
import "core:strings"
import stbi "vendor:stb/image"
import vk "vendor:vulkan"

Image :: struct {
	image:  vk.Image,
	memory: vk.DeviceMemory,
	view:   vk.ImageView,
	format: vk.Format,
	extent: vk.Extent2D,
	depth:  u32, // 3D images: layers along z; 0: a 2D image
	taken:  int, // bytes of the GPU's memory it takes (gpu_memory_taken)
}

Buffer :: struct {
	buffer: vk.Buffer,
	memory: vk.DeviceMemory,
	size:   int,
	mapped: rawptr, // host buffers: where the CPU reads and writes it
	taken:  int, // bytes of the GPU's memory it takes
}

// Bytes buffer_write and image_write may send in one frame
FRAME_WRITES :: 16 << 20

// ---------------------------------------------------------------------------------------
// Images

// A new image, its contents undefined (image_general readies it); depth > 0 makes a 3D one
image_create :: proc(
	w, h: u32,
	format: vk.Format,
	usage: vk.ImageUsageFlags,
	depth: u32 = 0,
) -> (
	img: Image,
) {
	img = {
		format = format,
		extent = {w, h},
		depth  = depth,
	}
	info := vk.ImageCreateInfo {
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
	back_image(&img, &info)
	view := vk.ImageViewCreateInfo {
		sType = .IMAGE_VIEW_CREATE_INFO,
		image = img.image,
		viewType = .D3 if depth > 0 else .D2,
		format = format,
		subresourceRange = {aspectMask = image_aspect(format), levelCount = 1, layerCount = 1},
	}
	vk_check(vk.CreateImageView(vkx.device, &view, nil, &img.view), "vkCreateImageView")
	return
}

// Makes the image and its memory
@(private = "file")
back_image :: proc(img: ^Image, info: ^vk.ImageCreateInfo) {
	require_image(info)
	vk_check(vk.CreateImage(vkx.device, info, nil, &img.image), "vkCreateImage")
	reqs: vk.MemoryRequirements
	vk.GetImageMemoryRequirements(vkx.device, img.image, &reqs)
	img.memory, img.taken = take_memory(
		reqs,
		find_memory(reqs.memoryTypeBits, {.DEVICE_LOCAL}, {}),
	)
	vk_check(vk.BindImageMemory(vkx.device, img.image, img.memory, 0), "vkBindImageMemory")
}

image_destroy :: proc(img: ^Image) {
	vk.DestroyImageView(vkx.device, img.view, nil)
	vk.DestroyImage(vkx.device, img.image, nil)
	release_memory(img.memory, img.taken)
	img^ = {}
}

// Moves a new image to GENERAL layout, for storage and sampled use alike (at once)
image_general :: proc(img: ^Image) {
	run_once(proc(cmd: vk.CommandBuffer, user: rawptr) {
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

// Writes a w × h part of a 2D image in GENERAL layout at x, y in the frame, between writes_begin
// and writes_end, its rows one after another in `data`. false: the frame's room (FRAME_WRITES) is
// used up, nothing written.
image_write :: proc(img: ^Image, x, y, w, h: int, data: []byte) -> bool {
	buffer, at := stage(data) or_return
	region := vk.BufferImageCopy {
		bufferOffset = at,
		imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
		imageOffset = {i32(x), i32(y), 0},
		imageExtent = {u32(w), u32(h), 1},
	}
	vk.CmdCopyBufferToImage(frame_commands(), buffer, img.image, .GENERAL, 1, &region)
	return true
}

// Saves an R8G8B8A8_UNORM image that is in TRANSFER_SRC_OPTIMAL layout (show_picture leaves its
// image so; call this after end_frame) as a PNG, or a BMP, which is faster to write, if `path`
// ends in .bmp. Waits for the GPU. Returns whether the file was written.
image_save :: proc(img: ^Image, path: string) -> bool {
	wait_idle()
	w, h := int(img.extent.width), int(img.extent.height)
	buf := buffer_create(w * h * 4, {.TRANSFER_DST}, host = true)
	defer buffer_destroy(&buf)
	Copy :: struct {
		img: ^Image,
		buf: ^Buffer,
	}
	c := Copy{img, &buf}
	run_once(proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferImageCopy {
				imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
				imageExtent = {c.img.extent.width, c.img.extent.height, 1},
			}
			vk.CmdCopyImageToBuffer(
				cmd,
				c.img.image,
				.TRANSFER_SRC_OPTIMAL,
				c.buf.buffer,
				1,
				&region,
			)
		}, &c)
	// The writer reads each byte many times, and the GPU's buffer is slow to read
	pixels := make([]byte, w * h * 4)
	defer delete(pixels)
	mem.copy(raw_data(pixels), buf.mapped, len(pixels))
	file := strings.clone_to_cstring(path, context.temp_allocator)
	if strings.has_suffix(path, ".bmp") {
		return stbi.write_bmp(file, i32(w), i32(h), 4, raw_data(pixels)) != 0
	}
	return stbi.write_png(file, i32(w), i32(h), 4, raw_data(pixels), auto_cast (w * 4)) != 0
}

// A stack of square 8-bit pictures, each with all its smaller copies
PictureStack :: struct {
	// One image, two views: `seen` for filtered reads (Sampler2DArray; the color in sRGB, so its
	// means are right), `made` for a compute program to write the largest of each
	// (RWTexture2DArray, rgba8: the program encodes sRGB itself)
	seen, made:   Image,
	side, layers: u32,
}

// A new stack of pictures, ready to be written (then picture_stack_shrink makes the copies)
picture_stack_create :: proc(side, layers: u32) -> (p: PictureStack) {
	p.side, p.layers = side, layers
	levels := u32(1)
	for side >> levels > 0 {
		levels += 1
	}
	info := vk.ImageCreateInfo {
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
	img := Image {
		format = info.format,
		extent = {side, side},
	}
	back_image(&img, &info)
	view :: proc(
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
		info := vk.ImageViewCreateInfo {
			sType = .IMAGE_VIEW_CREATE_INFO,
			pNext = &used,
			image = img.image,
			viewType = .D2_ARRAY,
			format = format,
			subresourceRange = {aspectMask = {.COLOR}, levelCount = levels, layerCount = layers},
		}
		vk_check(vk.CreateImageView(vkx.device, &info, nil, &v), "vkCreateImageView")
		return
	}
	p.seen, p.made = img, img
	p.seen.view = view(img, .R8G8B8A8_SRGB, levels, layers, {.SAMPLED})
	p.made.view = view(img, .R8G8B8A8_UNORM, 1, layers, {.STORAGE})
	run_once(proc(cmd: vk.CommandBuffer, user: rawptr) {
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

// `levels` and `layers`: the first and how many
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
	vk.CmdPipelineBarrier2(
		cmd,
		&vk.DependencyInfo {
			sType = .DEPENDENCY_INFO,
			imageMemoryBarrierCount = 1,
			pImageMemoryBarriers = &b,
		},
	)
}

// Makes one picture's smaller copies, each from the one before it, in the frame
picture_stack_shrink :: proc(p: ^PictureStack, layer: u32) {
	cmd, img := frame_commands(), p.seen.image
	stack_barrier(
		cmd,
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
		region := vk.ImageBlit {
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
		vk.CmdBlitImage(cmd, img, .GENERAL, img, .GENERAL, 1, &region, .LINEAR)
		stack_barrier(
			cmd,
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

picture_stack_destroy :: proc(p: ^PictureStack) {
	vk.DestroyImageView(vkx.device, p.made.view, nil)
	image_destroy(&p.seen)
	p^ = {}
}

// ---------------------------------------------------------------------------------------
// Samplers

// A linear, clamped sampler, for filtered reads; `round`: it goes round from side to side
sampler_create :: proc(round := false) -> (s: vk.Sampler) {
	info := vk.SamplerCreateInfo {
		sType        = .SAMPLER_CREATE_INFO,
		magFilter    = .LINEAR,
		minFilter    = .LINEAR,
		mipmapMode   = .NEAREST,
		addressModeU = .REPEAT if round else .CLAMP_TO_EDGE,
		addressModeV = .CLAMP_TO_EDGE,
		addressModeW = .CLAMP_TO_EDGE,
	}
	vk_check(vk.CreateSampler(vkx.device, &info, nil, &s), "vkCreateSampler")
	return
}

// A sampler for a PictureStack: round both ways, between the smaller copies too, with up to 16
// reads along a slanted place where the GPU can (DeviceRequest.features.samplerAnisotropy)
sampler_slanted :: proc() -> (s: vk.Sampler) {
	slanted := vkx.features.samplerAnisotropy
	info := vk.SamplerCreateInfo {
		sType            = .SAMPLER_CREATE_INFO,
		magFilter        = .LINEAR,
		minFilter        = .LINEAR,
		mipmapMode       = .LINEAR,
		addressModeU     = .REPEAT,
		addressModeV     = .REPEAT,
		addressModeW     = .CLAMP_TO_EDGE,
		anisotropyEnable = slanted,
		maxAnisotropy    = min(16, vkx.props.limits.maxSamplerAnisotropy) if slanted else 1,
		maxLod           = vk.LOD_CLAMP_NONE,
	}
	vk_check(vk.CreateSampler(vkx.device, &info, nil, &s), "vkCreateSampler")
	return
}

sampler_destroy :: proc(s: ^vk.Sampler) {
	vk.DestroySampler(vkx.device, s^, nil)
	s^ = 0
}

// ---------------------------------------------------------------------------------------
// Buffers

// A new buffer. host: in memory the CPU reads and writes (Buffer.mapped), for uploads and
// read-backs; cached: one the CPU reads from. Otherwise it is the GPU's own.
buffer_create :: proc(
	size: int,
	usage: vk.BufferUsageFlags,
	host := false,
	cached := false,
) -> (
	b: Buffer,
) {
	b.size = size
	info := vk.BufferCreateInfo {
		sType       = .BUFFER_CREATE_INFO,
		size        = vk.DeviceSize(size),
		usage       = usage,
		sharingMode = .EXCLUSIVE,
	}
	vk_check(vk.CreateBuffer(vkx.device, &info, nil, &b.buffer), "vkCreateBuffer")
	reqs: vk.MemoryRequirements
	vk.GetBufferMemoryRequirements(vkx.device, b.buffer, &reqs)
	required := vk.MemoryPropertyFlags{.HOST_VISIBLE, .HOST_COHERENT} if host else {}
	preferred := required if host else vk.MemoryPropertyFlags{.DEVICE_LOCAL}
	if cached {
		preferred += {.HOST_CACHED}
	}
	b.memory, b.taken = take_memory(reqs, find_memory(reqs.memoryTypeBits, preferred, required))
	vk_check(vk.BindBufferMemory(vkx.device, b.buffer, b.memory, 0), "vkBindBufferMemory")
	if host {
		vk_check(
			vk.MapMemory(vkx.device, b.memory, 0, vk.DeviceSize(size), {}, &b.mapped),
			"vkMapMemory",
		)
	}
	return
}

buffer_destroy :: proc(b: ^Buffer) {
	vk.DestroyBuffer(vkx.device, b.buffer, nil)
	release_memory(b.memory, b.taken)
	b^ = {}
}

// Copies bytes to the start of a buffer (made with .TRANSFER_DST), at once
buffer_upload :: proc(dst: ^Buffer, data: []byte) {
	staging := buffer_create(len(data), {.TRANSFER_SRC}, host = true)
	defer buffer_destroy(&staging)
	mem.copy(staging.mapped, raw_data(data), len(data))
	buffer_copy_once(&staging, dst, len(data))
}

// Copies a buffer (made with .TRANSFER_SRC) back to the CPU, for checks and debugging, once the
// GPU has done everything submitted. `out` gets min(len(out), b.size) bytes.
buffer_read :: proc(b: ^Buffer, out: []byte) {
	wait_idle()
	n := min(len(out), b.size)
	host := buffer_create(n, {.TRANSFER_DST}, host = true)
	defer buffer_destroy(&host)
	buffer_copy_once(b, &host, n)
	mem.copy(raw_data(out), host.mapped, n)
}

// Copies the first `size` bytes of a buffer to the start of another, at once
buffer_copy_once :: proc(src, dst: ^Buffer, size: int) {
	Copy :: struct {
		src, dst: ^Buffer,
		size:     int,
	}
	run_once(proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferCopy {
				size = vk.DeviceSize(c.size),
			}
			vk.CmdCopyBuffer(cmd, c.src.buffer, c.dst.buffer, 1, &region)
		}, &Copy{src, dst, size})
}

// Fills `size` bytes of a buffer from `offset` with `value` in the frame, before the next
// compute pass
buffer_fill :: proc(b: ^Buffer, offset, size: int, value: u32) {
	cmd := frame_commands()
	vk.CmdFillBuffer(cmd, b.buffer, vk.DeviceSize(offset), vk.DeviceSize(size), value)
	memory_barrier(
		cmd,
		{.CLEAR},
		{.TRANSFER_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_READ, .SHADER_STORAGE_WRITE},
	)
}

// Writes data (at most 64 KB, a multiple of 4 bytes) to the start of a buffer in the frame:
// after the compute passes before it (and the frame before's) have read it, before the next one
buffer_update :: proc(b: ^Buffer, data: []byte) {
	cmd := frame_commands()
	memory_barrier(cmd, {.COMPUTE_SHADER}, {}, {.COPY}, {})
	vk.CmdUpdateBuffer(cmd, b.buffer, 0, vk.DeviceSize(len(data)), raw_data(data))
	memory_barrier(
		cmd,
		{.COPY},
		{.TRANSFER_WRITE},
		{.COMPUTE_SHADER},
		{.UNIFORM_READ, .SHADER_STORAGE_READ},
	)
}

// Writes of any size in the frame: writes_begin waits for every earlier command (this frame's
// and, in queue order, the frames' before) to be done reading, buffer_write and image_write copy
// data through the frame's ring, and writes_end makes it visible to every later reader. Best at
// the frame's start, before the passes.
writes_begin :: proc() {
	memory_barrier(frame_commands(), {.ALL_COMMANDS}, {}, {.COPY}, {.TRANSFER_WRITE})
}

writes_end :: proc() {
	memory_barrier(frame_commands(), {.COPY}, {.TRANSFER_WRITE}, {.ALL_COMMANDS}, {.MEMORY_READ})
}

// Writes data into a buffer at `offset` in the frame, between writes_begin and writes_end.
// false: the frame's room (FRAME_WRITES) is used up, or the buffer is too small; nothing written.
buffer_write :: proc(dst: ^Buffer, offset: int, data: []byte) -> bool {
	if len(data) == 0 {
		return true
	}
	if offset + len(data) > dst.size {
		return false
	}
	buffer, at := stage(data) or_return
	region := vk.BufferCopy {
		srcOffset = at,
		dstOffset = vk.DeviceSize(offset),
		size      = vk.DeviceSize(len(data)),
	}
	vk.CmdCopyBuffer(frame_commands(), buffer, dst.buffer, 1, &region)
	return true
}

// Puts data into the frame's ring, to be copied from there
@(private = "file")
stage :: proc(data: []byte) -> (buffer: vk.Buffer, offset: vk.DeviceSize, ok: bool) {
	after := mem.align_forward_int(vkx.written, 16) + len(data)
	if after > FRAME_WRITES {
		return
	}
	vkx.written = after
	from, at, room := ring_alloc(len(data), 16)
	mem.copy(room, raw_data(data), len(data))
	return from, vk.DeviceSize(at), true
}

// ---------------------------------------------------------------------------------------
// Commands

// Records commands with `record` and runs them at once, waiting until the GPU is done with them
// (and with everything submitted before)
run_once :: proc(record: proc(cmd: vk.CommandBuffer, user: rawptr), user: rawptr) {
	cmd: vk.CommandBuffer
	vk_check(
		vk.AllocateCommandBuffers(
			vkx.device,
			&vk.CommandBufferAllocateInfo {
				sType = .COMMAND_BUFFER_ALLOCATE_INFO,
				commandPool = vkx.pool,
				level = .PRIMARY,
				commandBufferCount = 1,
			},
			&cmd,
		),
		"vkAllocateCommandBuffers",
	)
	vk_check(
		vk.BeginCommandBuffer(
			cmd,
			&vk.CommandBufferBeginInfo {
				sType = .COMMAND_BUFFER_BEGIN_INFO,
				flags = {.ONE_TIME_SUBMIT},
			},
		),
		"vkBeginCommandBuffer",
	)
	record(cmd, user)
	vk_check(vk.EndCommandBuffer(cmd), "vkEndCommandBuffer")
	cmd_info := vk.CommandBufferSubmitInfo {
		sType         = .COMMAND_BUFFER_SUBMIT_INFO,
		commandBuffer = cmd,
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
			0,
		),
		"vkQueueSubmit2",
	)
	vk.QueueWaitIdle(vkx.queue)
	vk.FreeCommandBuffers(vkx.device, vkx.pool, 1, &cmd)
}

// Waits until the GPU has done everything submitted (before replacing what frames in flight read)
wait_idle :: proc() {
	vk.DeviceWaitIdle(vkx.device)
}

memory_barrier :: proc(
	cmd: vk.CommandBuffer,
	src: vk.PipelineStageFlags2,
	src_access: vk.AccessFlags2,
	dst: vk.PipelineStageFlags2,
	dst_access: vk.AccessFlags2,
) {
	b := vk.MemoryBarrier2 {
		sType         = .MEMORY_BARRIER_2,
		srcStageMask  = src,
		srcAccessMask = src_access,
		dstStageMask  = dst,
		dstAccessMask = dst_access,
	}
	vk.CmdPipelineBarrier2(
		cmd,
		&vk.DependencyInfo{sType = .DEPENDENCY_INFO, memoryBarrierCount = 1, pMemoryBarriers = &b},
	)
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
	b := vk.ImageMemoryBarrier2 {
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
	vk.CmdPipelineBarrier2(
		cmd,
		&vk.DependencyInfo {
			sType = .DEPENDENCY_INFO,
			imageMemoryBarrierCount = 1,
			pImageMemoryBarriers = &b,
		},
	)
}
