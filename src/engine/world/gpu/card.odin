// What the engine needs of a graphics card, and how much of its memory it may take (2026-12-28; WORLD_IN_PIECES.md 4.11). Everything
// asked for here is used by a program or a table; a card without it is not taken, and if none is left the reason is said in plain
// words. Nothing is asked of one maker's cards alone.
//   NME_CARD="memory=800 uniform=16384 texels=65536"   a smaller card than the one there: megabytes the engine may take, bytes
//                                                      in a uniform block, entries in a texel buffer (for tests: it can only lower)
package gpu

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import vk "vendor:vulkan"

CARD_UNIFORM :: 65536 // bytes: scene/bricks.odin's Top_Block, the largest
CARD_PUSH :: 128 // bytes of push constants (what Vulkan guarantees)

Card :: struct {
	limits:  vk.PhysicalDeviceLimits,
	heap:    int, // bytes of the memory the engine's images and buffers lie in
	heap_at: u32,
	budget:  bool, // the driver says how much of it is free (VK_EXT_memory_budget)
	pretend: int, // NME_CARD's memory (0: none)
}

// A card's limits, lowered by NME_CARD
@(private)
card_limits :: proc(
	d: vk.PhysicalDevice,
) -> (
	l: vk.PhysicalDeviceLimits,
	name: string,
	version: u32,
) {
	props: vk.PhysicalDeviceProperties
	vk.GetPhysicalDeviceProperties(d, &props)
	l = props.limits
	if v := card_pretend("uniform"); v > 0 do l.maxUniformBufferRange = min(l.maxUniformBufferRange, u32(v))
	if v := card_pretend("texels"); v > 0 do l.maxTexelBufferElements = min(l.maxTexelBufferElements, u32(v))
	return l,
		strings.clone(
			strings.truncate_to_byte(string(props.deviceName[:]), 0),
			context.temp_allocator,
		),
		props.apiVersion
}

@(private)
card_pretend :: proc(key: string) -> int {
	for part in strings.fields(env("NME_CARD"), context.temp_allocator) {
		if at := strings.index_byte(part, '='); at > 0 && part[:at] == key do return strconv.parse_int(part[at + 1:]) or_else 0
	}
	return 0
}

@(private)
card_has :: proc(d: vk.PhysicalDevice, extension: string) -> bool {
	n: u32
	vk.EnumerateDeviceExtensionProperties(d, nil, &n, nil)
	list := make([]vk.ExtensionProperties, n, context.temp_allocator)
	vk.EnumerateDeviceExtensionProperties(d, nil, &n, raw_data(list))
	for &e in list do if strings.truncate_to_byte(string(e.extensionName[:]), 0) == extension do return true
	return false
}

// What the engine needs and this card lacks, in words (temp allocator); none: it can be taken
@(private)
card_lacks :: proc(d: vk.PhysicalDevice) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	l, _, version := card_limits(d)
	if version < vk.API_VERSION_1_3 {
		append(
			&out,
			fmt.tprintf(
				"Vulkan 1.3 (it has %d.%d; a newer driver may bring it)",
				version >> 22 & 127,
				version >> 12 & 1023,
			),
		)
		return out[:]
	}
	f13 := vk.PhysicalDeviceVulkan13Features {
		sType = .PHYSICAL_DEVICE_VULKAN_1_3_FEATURES,
	}
	f11 := vk.PhysicalDeviceVulkan11Features {
		sType = .PHYSICAL_DEVICE_VULKAN_1_1_FEATURES,
		pNext = &f13,
	}
	f := vk.PhysicalDeviceFeatures2 {
		sType = .PHYSICAL_DEVICE_FEATURES_2,
		pNext = &f11,
	}
	vk.GetPhysicalDeviceFeatures2(d, &f)
	group := vk.PhysicalDeviceSubgroupProperties {
		sType = .PHYSICAL_DEVICE_SUBGROUP_PROPERTIES,
	}
	p := vk.PhysicalDeviceProperties2 {
		sType = .PHYSICAL_DEVICE_PROPERTIES_2,
		pNext = &group,
	}
	vk.GetPhysicalDeviceProperties2(d, &p)
	if !card_has(d, vk.KHR_SWAPCHAIN_EXTENSION_NAME) do append(&out, "pictures in a window (VK_KHR_swapchain)")
	if !f.features.shaderStorageImageExtendedFormats do append(&out, "images of one and two channels written by programs (shaderStorageImageExtendedFormats)")
	if !f11.shaderDrawParameters do append(&out, "a drawn thing's number in its program (shaderDrawParameters)")
	if !f13.synchronization2 || !f13.dynamicRendering || !f13.maintenance4 do append(&out, "Vulkan 1.3's drawing without passes (dynamicRendering, synchronization2)")
	if !(group.supportedOperations >= {.BASIC, .ARITHMETIC, .BALLOT}) || .COMPUTE not_in group.supportedStages do append(&out, "sums over a group of pixels (subgroup arithmetic and ballot)")
	if l.maxUniformBufferRange < CARD_UNIFORM do append(&out, fmt.tprintf("a table of %d KB in its fastest memory (it takes %d: maxUniformBufferRange)", CARD_UNIFORM >> 10, l.maxUniformBufferRange >> 10))
	return out[:]
}

// The engine cannot run on this card: why, and the end of the program
card_refuse :: proc(why: string, args: ..any) -> ! {
	fmt.eprintf("\nNME cannot run here: ")
	fmt.eprintfln(why, ..args)
	os.exit(1)
}

@(private)
card_open :: proc(g: ^Gpu) {
	c := &g.card
	c.limits, _, _ = card_limits(g.physical)
	c.budget = card_has(g.physical, vk.EXT_MEMORY_BUDGET_EXTENSION_NAME)
	c.pretend = card_pretend("memory") * 1e6
	for i in 0 ..< g.memory.memoryTypeCount { 	// the first of the card's own: what memory_type takes
		if .DEVICE_LOCAL not_in g.memory.memoryTypes[i].propertyFlags do continue
		c.heap_at = g.memory.memoryTypes[i].heapIndex
		break
	}
	c.heap = int(g.memory.memoryHeaps[c.heap_at].size)
	fmt.printfln(
		"card: %s, %.0f MB, %.0f of them for the engine now%s",
		g.device_name,
		f64(c.heap) / 1e6,
		f64(card_left(g)) / 1e6,
		" (NME_CARD: a smaller one)" if env("NME_CARD") != "" else "",
	)
}

// How many bytes more the engine may take of the card's memory now, so that nothing is moved out to the computer's (slow): what the
// driver says is free, a tenth left to others; where it says nothing, four fifths of all there is. Below 0: too much is taken.
card_left :: proc(g: ^Gpu) -> int {
	c := &g.card
	now := sync.atomic_load(&card_memory.now)
	left := c.heap / 5 * 4 - now
	if c.budget {
		b := vk.PhysicalDeviceMemoryBudgetPropertiesEXT {
			sType = .PHYSICAL_DEVICE_MEMORY_BUDGET_PROPERTIES_EXT,
		}
		p := vk.PhysicalDeviceMemoryProperties2 {
			sType = .PHYSICAL_DEVICE_MEMORY_PROPERTIES_2,
			pNext = &b,
		}
		vk.GetPhysicalDeviceMemoryProperties2(g.physical, &p)
		left = int(b.heapBudget[c.heap_at]) / 10 * 9 - int(b.heapUsage[c.heap_at])
	}
	if c.pretend > 0 do left = min(left, c.pretend - now)
	return left
}

@(private)
card_allocated :: proc(g: ^Gpu, r: vk.Result, size: int, own: bool) {
	if r == .SUCCESS do return
	if r == .ERROR_OUT_OF_DEVICE_MEMORY || r == .ERROR_OUT_OF_HOST_MEMORY do card_refuse("%s has no room for another %.0f MB (the engine has taken %.0f of the graphics card's %.0f). A smaller window or a smaller drawn size (NME_SCALE) needs less.", "the graphics card" if own else "the computer's memory", f64(size) / 1e6, f64(card_memory.now) / 1e6, f64(g.card.heap) / 1e6)
	check(r, "vkAllocateMemory")
}

// Whether the card makes an image so
@(private)
card_image :: proc(g: ^Gpu, ici: ^vk.ImageCreateInfo) {
	p: vk.ImageFormatProperties
	r := vk.GetPhysicalDeviceImageFormatProperties(
		g.physical,
		ici.format,
		ici.imageType,
		ici.tiling,
		ici.usage,
		ici.flags,
		&p,
	)
	e, m := ici.extent, p.maxExtent
	if r != .SUCCESS do card_refuse("%s makes no images of the kind %v for %v", g.device_name, ici.format, ici.usage)
	if e.width > m.width || e.height > m.height || e.depth > m.depth do card_refuse("an image of %d x %d x %d is needed, %s makes them up to %d x %d x %d", e.width, e.height, e.depth, g.device_name, m.width, m.height, m.depth)
}

@(private)
card_texels :: proc(g: ^Gpu, format: vk.Format, size: int) {
	p: vk.FormatProperties
	vk.GetPhysicalDeviceFormatProperties(g.physical, format, &p)
	if .UNIFORM_TEXEL_BUFFER not_in p.bufferFeatures do card_refuse("%s reads no buffers of the kind %v", g.device_name, format)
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
	if size / each > int(g.card.limits.maxTexelBufferElements) do card_refuse("a table of %d entries is needed, %s reads them up to %d (maxTexelBufferElements)", size / each, g.device_name, g.card.limits.maxTexelBufferElements)
}

// A program's bindings against what the card takes at once
@(private)
card_program :: proc(
	g: ^Gpu,
	name: string,
	push_size, images, buffers, sampled, uniform, texels: u32,
) {
	l := &g.card.limits
	Need :: struct {
		n, most: u32,
		what:    string,
	}
	needs := []Need {
		{images, l.maxPerStageDescriptorStorageImages, "images it writes"},
		{buffers, l.maxPerStageDescriptorStorageBuffers, "buffers"},
		{sampled + texels, l.maxPerStageDescriptorSampledImages, "images and tables it reads"},
		{sampled, l.maxPerStageDescriptorSamplers, "samplers"},
		{uniform, l.maxPerStageDescriptorUniformBuffers, "uniform blocks"},
		{images + buffers + sampled + uniform + texels, l.maxPerStageResources, "bindings in all"},
		{push_size, min(l.maxPushConstantsSize, CARD_PUSH), "bytes of push constants"},
	}
	for q in needs do if q.n > q.most do card_refuse("the program %s needs %d %s, %s takes %d", name, q.n, q.what, g.device_name, q.most)
}
