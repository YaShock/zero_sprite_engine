package engine

// What the GPU can do, and how much of its memory the images, buffers and programs of
// vk_resources.odin and vk_compute.odin may take. One that can't do what is asked of it ends the
// program with the reason in plain words (gpu_refuse), instead of a crash in the driver.
//
//   ZSE_CARD="memory=800 uniform=16384 texels=65536"   a smaller GPU than the one there, for
//       tests (it can only lower): megabytes that may be taken, bytes in a uniform block,
//       entries in a texel buffer

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import vk "vendor:vulkan"

// Bytes of push constants a program may have (what Vulkan guarantees)
@(private)
PROGRAM_PUSH :: 128

// The GPU's own memory taken by images and buffers (vk_resources.odin), counted as it is taken
// and given back, so it needs nothing from the driver and holds on every GPU. What lies in the
// computer's memory isn't in it, nor the window's images and the driver's programs.
@(private)
GpuMemory :: struct {
	now, most: int,
	heap:      int, // bytes of the heap it is taken from
	heap_at:   u32,
	budget:    bool, // the driver says how much of it is free (VK_EXT_memory_budget)
	pretend:   int, // ZSE_CARD's memory; 0: none
}

@(private)
gpu_memory: GpuMemory

// Bytes of the GPU's own memory that images and buffers take now, and the most since the start
gpu_memory_taken :: proc() -> (now, most: int) {
	return sync.atomic_load(&gpu_memory.now), sync.atomic_load(&gpu_memory.most)
}

// Bytes of the GPU's own memory in all
gpu_memory_size :: proc() -> int {
	return gpu_memory.heap
}

// How many bytes more may be taken of the GPU's memory now without anything being moved out to
// the computer's (slow): what the driver says is free, a tenth left to others; where it says
// nothing, four fifths of all there is. Below 0: too much is taken.
gpu_memory_left :: proc() -> int {
	m := &gpu_memory
	now := sync.atomic_load(&m.now)
	left := m.heap / 5 * 4 - now
	if m.budget {
		b := vk.PhysicalDeviceMemoryBudgetPropertiesEXT {
			sType = .PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT,
		}
		p := vk.PhysicalDeviceMemoryProperties2 {
			sType = .PHYSICAL_DEVICE_MEMORY_PROPERTIES_2,
			pNext = &b,
		}
		vk.GetPhysicalDeviceMemoryProperties2(vkx.physical, &p)
		left = int(b.heapBudget[m.heap_at]) / 10 * 9 - int(b.heapUsage[m.heap_at])
	}
	if m.pretend > 0 {
		left = min(left, m.pretend - now)
	}
	return left
}

// Whether a GPU has an extension
device_has :: proc(physical: vk.PhysicalDevice, extension: string) -> bool {
	count: u32
	vk.EnumerateDeviceExtensionProperties(physical, nil, &count, nil)
	props := make([]vk.ExtensionProperties, count, context.temp_allocator)
	vk.EnumerateDeviceExtensionProperties(physical, nil, &count, raw_data(props))
	for &p in props {
		if string(cstring(&p.extensionName[0])) == extension {
			return true
		}
	}
	return false
}

// A GPU's limits, lowered by ZSE_CARD
device_limits :: proc(physical: vk.PhysicalDevice) -> vk.PhysicalDeviceLimits {
	props: vk.PhysicalDeviceProperties
	vk.GetPhysicalDeviceProperties(physical, &props)
	l := props.limits
	if v := pretended("uniform"); v > 0 {
		l.maxUniformBufferRange = min(l.maxUniformBufferRange, u32(v))
	}
	if v := pretended("texels"); v > 0 {
		l.maxTexelBufferElements = min(l.maxTexelBufferElements, u32(v))
	}
	return l
}

@(private = "file")
pretended :: proc(key: string) -> int {
	setting := os.get_env("ZSE_CARD", context.temp_allocator)
	for part in strings.fields(setting, context.temp_allocator) {
		if at := strings.index_byte(part, '='); at > 0 && part[:at] == key {
			return strconv.parse_int(part[at + 1:]) or_else 0
		}
	}
	return 0
}

// The heap images and buffers are taken from, once the GPU is picked (vk_open_window)
@(private)
init_gpu_memory :: proc() {
	gpu_memory = {
		budget  = device_has(vkx.physical, vk.EXT_MEMORY_BUDGET_EXTENSION_NAME),
		pretend = pretended("memory") * 1e6,
	}
	for i in 0 ..< vkx.memory.memoryTypeCount { 	// the first of the GPU's own, as find_memory
		if .DEVICE_LOCAL in vkx.memory.memoryTypes[i].propertyFlags {
			gpu_memory.heap_at = vkx.memory.memoryTypes[i].heapIndex
			break
		}
	}
	gpu_memory.heap = int(vkx.memory.memoryHeaps[gpu_memory.heap_at].size)
}

// Memory for an image or a buffer, counted if it is the GPU's own (`taken` bytes: give them back
// with release_memory)
@(private)
take_memory :: proc(
	reqs: vk.MemoryRequirements,
	type_index: u32,
) -> (
	memory: vk.DeviceMemory,
	taken: int,
) {
	heap := vkx.memory.memoryHeaps[vkx.memory.memoryTypes[type_index].heapIndex]
	own := .DEVICE_LOCAL in heap.flags
	size := int(reqs.size)
	r := vk.AllocateMemory(
		vkx.device,
		&vk.MemoryAllocateInfo {
			sType = .MEMORY_ALLOCATE_INFO,
			allocationSize = reqs.size,
			memoryTypeIndex = type_index,
		},
		nil,
		&memory,
	)
	if r == .ERROR_OUT_OF_DEVICE_MEMORY || r == .ERROR_OUT_OF_HOST_MEMORY {
		gpu_refuse(
			"%s has no room for another %.0f MB (%.0f of the GPU's %.0f are taken). A smaller window or a smaller drawn size (ZSE_WORLD_SCALE) needs less.",
			"the GPU" if own else "the computer's memory",
			f64(size) / 1e6,
			f64(gpu_memory.now) / 1e6,
			f64(gpu_memory.heap) / 1e6,
		)
	}
	vk_check(r, "vkAllocateMemory")
	if !own {
		return
	}
	now := sync.atomic_add(&gpu_memory.now, size) + size
	for most := sync.atomic_load(&gpu_memory.most); now > most; {
		ok: bool
		most, ok = sync.atomic_compare_exchange_strong(&gpu_memory.most, most, now)
		if ok {
			break
		}
	}
	return memory, size
}

@(private)
release_memory :: proc(memory: vk.DeviceMemory, taken: int) {
	vk.FreeMemory(vkx.device, memory, nil)
	sync.atomic_sub(&gpu_memory.now, taken)
}

// The program can't go on with this GPU: says why, and ends it
gpu_refuse :: proc(why: string, args: ..any) -> ! {
	fmt.eprintf("\nCannot run here: ")
	fmt.eprintfln(why, ..args)
	os.exit(1)
}

// Ends the program if the GPU makes no such images
@(private)
require_image :: proc(info: ^vk.ImageCreateInfo) {
	p: vk.ImageFormatProperties
	r := vk.GetPhysicalDeviceImageFormatProperties(
		vkx.physical,
		info.format,
		info.imageType,
		info.tiling,
		info.usage,
		info.flags,
		&p,
	)
	if r != .SUCCESS {
		gpu_refuse(
			"%s makes no images of the kind %v for %v",
			vkx.device_name,
			info.format,
			info.usage,
		)
	}
	e, m := info.extent, p.maxExtent
	if e.width > m.width || e.height > m.height || e.depth > m.depth {
		gpu_refuse(
			"an image of %d x %d x %d is needed, %s makes them up to %d x %d x %d",
			e.width,
			e.height,
			e.depth,
			vkx.device_name,
			m.width,
			m.height,
			m.depth,
		)
	}
}

// Ends the program if the GPU can't read a buffer of `size` bytes as texels of `format`
@(private)
require_texels :: proc(format: vk.Format, size: int) {
	p: vk.FormatProperties
	vk.GetPhysicalDeviceFormatProperties(vkx.physical, format, &p)
	if .UNIFORM_TEXEL_BUFFER not_in p.bufferFeatures {
		gpu_refuse("%s reads no buffers of the kind %v", vkx.device_name, format)
	}
	each: int
	#partial switch format {
	case .R16_UNORM:
		each = 2
	case .R32_UINT, .R32_SFLOAT, .R32_SINT:
		each = 4
	case .R32G32_UINT, .R32G32_SFLOAT:
		each = 8
	case:
		each = 16
	}
	if most := vkx.props.limits.maxTexelBufferElements; size / each > int(most) {
		gpu_refuse(
			"a table of %d entries is needed, %s reads them up to %d (maxTexelBufferElements)",
			size / each,
			vkx.device_name,
			most,
		)
	}
}

// What a program's bindings take, by kind
@(private)
BindingCounts :: struct {
	images, buffers, sampled, uniform, texels: u32,
}

// Ends the program if the GPU can't bind a program's resources at once
@(private)
require_bindings :: proc(name: string, push_size: u32, n: BindingCounts) {
	l := &vkx.props.limits
	Need :: struct {
		n, most: u32,
		what:    string,
	}
	needs := []Need {
		{n.images, l.maxPerStageDescriptorStorageImages, "images it writes"},
		{n.buffers, l.maxPerStageDescriptorStorageBuffers, "buffers"},
		{n.sampled + n.texels, l.maxPerStageDescriptorSampledImages, "images and tables it reads"},
		{n.sampled, l.maxPerStageDescriptorSamplers, "samplers"},
		{n.uniform, l.maxPerStageDescriptorUniformBuffers, "uniform blocks"},
		{
			n.images + n.buffers + n.sampled + n.uniform + n.texels,
			l.maxPerStageResources,
			"bindings in all",
		},
		{push_size, min(l.maxPushConstantsSize, PROGRAM_PUSH), "bytes of push constants"},
	}
	for need in needs {
		if need.n > need.most {
			gpu_refuse(
				"the program %s needs %d %s, %s takes %d",
				name,
				need.n,
				need.what,
				vkx.device_name,
				need.most,
			)
		}
	}
}
