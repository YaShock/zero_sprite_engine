// What the world needs of a GPU beside what the engine does (eng.DeviceHooks). Everything asked for
// here is used by a program or a table; a GPU without it is not taken, and if none is left the
// reason is said in plain words. Nothing is asked of one maker's GPUs alone. The engine checks the
// rest as images and programs are made (vk_limits.odin, with ZSE_CARD for a smaller GPU).
package world

import eng ".."
import "core:fmt"
import vk "vendor:vulkan"

CARD_UNIFORM :: 65536 // bytes: scene/bricks.odin's Top_Block, the largest

// What the world needs and this card lacks, in words (temp allocator); none: it can be taken
@(private)
card_lacks :: proc(d: vk.PhysicalDevice) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	props: vk.PhysicalDeviceProperties
	vk.GetPhysicalDeviceProperties(d, &props)
	l, version := eng.device_limits(d), props.apiVersion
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
	if !eng.device_has(d, vk.KHR_SWAPCHAIN_EXTENSION_NAME) do append(&out, "pictures in a window (VK_KHR_swapchain)")
	if !f.features.shaderStorageImageExtendedFormats do append(&out, "images of one and two channels written by programs (shaderStorageImageExtendedFormats)")
	if !f11.shaderDrawParameters do append(&out, "a drawn thing's number in its program (shaderDrawParameters)")
	if !f13.synchronization2 || !f13.dynamicRendering || !f13.maintenance4 do append(&out, "Vulkan 1.3's drawing without passes (dynamicRendering, synchronization2)")
	if !(group.supportedOperations >= {.BASIC, .ARITHMETIC, .BALLOT}) || .COMPUTE not_in group.supportedStages do append(&out, "sums over a group of pixels (subgroup arithmetic and ballot)")
	if l.maxUniformBufferRange < CARD_UNIFORM do append(&out, fmt.tprintf("a table of %d KB in its fastest memory (it takes %d: maxUniformBufferRange)", CARD_UNIFORM >> 10, l.maxUniformBufferRange >> 10))
	return out[:]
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
	// ZSE_WORLD_SHADER_STATS=on: the driver's statistics of each compute program (registers etc.)
	r.statistics = eng.env("ZSE_WORLD_SHADER_STATS") == "on"
	// ZSE_WORLD_STATS=clock: shaders may read the warp's clock (VK_KHR_shader_clock)
	@(static) fclk: vk.PhysicalDeviceShaderClockFeaturesKHR
	if shader_clock() {
		fclk = {
			sType               = .PHYSICAL_DEVICE_SHADER_CLOCK_FEATURES_KHR,
			pNext               = r.next,
			shaderSubgroupClock = true,
		}
		r.next = &fclk
		append(&r.extensions, vk.KHR_SHADER_CLOCK_EXTENSION_NAME)
	}
}

// ZSE_WORLD_STATS=clock: what each pixel's march took on the GPU (scene_march_clock)
shader_clock :: proc() -> bool {return eng.env("ZSE_WORLD_STATS") == "clock"}

// Whether programs that draw may write images too
fragment_writes :: proc() -> bool {
	return bool(eng.vulkan_context().features.fragmentStoresAndAtomics)
}

@(private)
card_print :: proc() {
	fmt.printfln(
		"card: %s, %.0f MB, %.0f of them for the engine now%s",
		eng.vulkan_context().name,
		f64(eng.gpu_memory_size()) / 1e6,
		f64(eng.gpu_memory_left()) / 1e6,
		" (ZSE_CARD: a smaller one)" if eng.env("ZSE_CARD") != "" else "",
	)
}
