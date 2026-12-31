package vfx

import "core:strings"

// The Vulkan forms of generated look shaders. Looks are generated as GLSL 330, as for the
// engine's earlier OpenGL renderer (codegen.odin); vulkan_sources swaps the parts that differ:
// the header (explicit locations and bindings, uniforms in blocks), the instanced looks'
// inputs, the second layer's sampler and the vertex shaders. The shader manifest keeps the
// GLSL 330 form.

@(private)
FRAGMENT_HEADER_VK :: #load("glsl/header_vk.glsl", string)

VERTEX_SHADER_VK :: #load("glsl/vertex_vk.glsl", string)

// The Frame block of header_vk.glsl (the scene lights, 3D cameras and 3D lights, the previous
// frame's cameras and the frame), for the engine's own shaders that read it
frame_block_glsl :: proc() -> string {
	header := FRAGMENT_HEADER_VK
	from := strings.index(header, "const int MAX_LIGHTS")
	end := "vec4 u_frame;\n};"
	to := from + strings.index(header[from:], end) + len(end)
	return header[from:to]
}

VERTEX_INSTANCED_SHADER_VK :: #load("glsl/vertex_instanced_vk.glsl", string)

// INSTANCED_HEADER with the locations of vertex_instanced_vk.glsl's outputs; u_instances is
// in the push constants
@(private)
INSTANCED_HEADER_VK :: `layout(location = 4) flat in int v_instance; // this pixel's instance
layout(location = 5) in vec2 v_local;  // position from the instance's center (coord())
layout(location = 6) in vec2 v_center; // the instance's center in the entity's frame
int instance_base() {
	return u_instances.x + v_instance * u_instances.y;
}
`

@(private)
LAYER2_GL :: "uniform sampler2D u_layer2;"
@(private)
LAYER2_VK :: "layout(set = 0, binding = 4) uniform sampler2D u_layer2;"

// The Vulkan vertex and fragment shaders of a generated fragment shader (as compile or
// batched_source made it), in `allocator`; ok = false for any other source, e.g. one
// generated with another version of the header (a stale shader manifest entry).
vulkan_sources :: proc(
	fragment_source: string,
	allocator := context.allocator,
) -> (
	vertex, fragment: string,
	ok: bool,
) {
	header_batched := batched_source(FRAGMENT_HEADER, context.temp_allocator)
	rest: string
	header_vk := FRAGMENT_HEADER_VK
	switch {
	case strings.has_prefix(fragment_source, FRAGMENT_HEADER):
		rest = fragment_source[len(FRAGMENT_HEADER):]
	case strings.has_prefix(fragment_source, header_batched):
		rest = fragment_source[len(header_batched):]
		header_vk = batched_source(FRAGMENT_HEADER_VK, context.temp_allocator)
	case:
		return
	}
	vertex = VERTEX_SHADER_VK
	if strings.has_prefix(rest, INSTANCED_MARKER) {
		vertex = VERTEX_INSTANCED_SHADER_VK
		body := rest[len(INSTANCED_MARKER):]
		assert(
			strings.has_prefix(body, INSTANCED_HEADER),
			"vfx: an instanced look lost its inputs",
		)
		rest = strings.concatenate(
			{INSTANCED_MARKER, INSTANCED_HEADER_VK, body[len(INSTANCED_HEADER):]},
			context.temp_allocator,
		)
	}
	if i := strings.index(rest, LAYER2_GL); i >= 0 {
		rest = strings.concatenate(
			{rest[:i], LAYER2_VK, rest[i + len(LAYER2_GL):]},
			context.temp_allocator,
		)
	}
	return vertex, strings.concatenate({header_vk, rest}, allocator), true
}

// library_test_source for Vulkan
library_test_source_vk :: proc(allocator := context.temp_allocator) -> string {
	_, fragment, ok := vulkan_sources(library_test_source(context.temp_allocator), allocator)
	assert(ok)
	return fragment
}
