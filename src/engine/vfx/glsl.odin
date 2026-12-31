package vfx

import "core:strings"

// The GLSL library behind generated look shaders, embedded at compile time.

// Inputs every look shader reads.
@(private)
FRAGMENT_HEADER :: #load("glsl/header.glsl", string)

// Vertex shader of every look: one quad per instance, from the instance records.
VERTEX_SHADER :: #load("glsl/vertex.glsl", string)

// Vertex shader of instanced looks (Program.instances): one quad per record of the look's
// instances array.
VERTEX_INSTANCED_SHADER :: #load("glsl/vertex_instanced.glsl", string)

// Helper functions that generated code calls by name.
@(private)
PRELUDE :: #load("glsl/prelude.glsl", string)

// What the prelude reads, for looks compiled as the 3D world's materials (world_source).
@(private)
WORLD_HEADER :: #load("glsl/world.glsl", string)

// The sphere tracing and normal written for each shape a look evaluates (emit_shape).
@(private)
SHAPE_TEMPLATE :: #load("glsl/shape.glsl", string)

// The first line of an instanced look's fragment shader after the header, so that the right
// vertex shader can be told from the source alone (see vertex_shader_of).
@(private)
INSTANCED_MARKER :: "// instanced look\n"

// The shared library's face surfaces (src/shared/surface, the same GLSL as the 3D world's) and
// library.glsl, which calls them for vfx.library_surface: written after the prelude into the
// looks that use them. Their blocks are read from the look's param array (SURFACE_BLOCK).
@(private)
LIBRARY_GLSL ::
	"int surface_slot = 0;\n#define SURFACE_BLOCK(i) pget4(surface_slot + 4 * int(i))\n" +
	#load("../../shared/surface/surface.glsl", string) +
	#load("../../shared/surface/setts.glsl", string) +
	#load("../../shared/surface/end_grain.glsl", string) +
	#load("../../shared/surface/knob.glsl", string) +
	#load("../../shared/surface/planks.glsl", string) +
	#load("../../shared/surface/bars.glsl", string) +
	#load("../../shared/surface/glass.glsl", string) +
	#load("../../shared/surface/stones.glsl", string) +
	#load("../../shared/surface/limewash.glsl", string) +
	#load("../../shared/surface/shingles.glsl", string) +
	#load("../../shared/surface/faces.glsl", string) +
	#load("glsl/library.glsl", string)

// The distance to a 3D scene written for each scene shape a look evaluates (emit_scene).
@(private)
SCENE_TEMPLATE :: #load("glsl/scene.glsl", string)

// The vertex shader a generated fragment shader is linked with.
vertex_shader_of :: proc(fragment_source: string) -> string {
	if len(fragment_source) > len(FRAGMENT_HEADER) &&
	   strings.has_prefix(fragment_source[len(FRAGMENT_HEADER):], INSTANCED_MARKER) {
		return VERTEX_INSTANCED_SHADER
	}
	return VERTEX_SHADER
}

// How header.glsl reads parameter slots: at constant indices (one instance per draw call),
// or from the instance's record (the batched variant).
@(private)
PARAMS_SINGLE :: "#define u_p(i) u_inst[3 + (i)]\n"
@(private)
PARAMS_BATCHED :: "#define u_p(i) u_inst[v_params + (i)]\n"

// The variant of a generated fragment shader for draw calls of several instances. Reading
// parameters at an offset only known per instance makes some drivers load each one from
// memory (on Intel, Light Room's letters took 75% longer), so a look gets this variant only
// once it's drawn batched. Instanced looks never are, so it's always linked with
// VERTEX_SHADER.
batched_source :: proc(source: string, allocator := context.allocator) -> string {
	i := strings.index(source, PARAMS_SINGLE)
	assert(i >= 0, "vfx: header.glsl lost its u_p definition")
	return strings.concatenate(
		{source[:i], PARAMS_BATCHED, source[i + len(PARAMS_SINGLE):]},
		allocator,
	)
}

// A complete shader that only declares the inputs and helpers, plus the shape template for
// one shape and the scene template for one scene, for checking the library on its own (see
// engine.check_glsl_library).
library_test_source :: proc(allocator := context.temp_allocator) -> string {
	parts := shape_template_parts()
	params := ", float a0"
	return strings.concatenate(
		{
			FRAGMENT_HEADER,
			PRELUDE,
			"float shape_0(vec3 q, float a0) { return sd3_sphere(q, a0); }\n",
			instantiate_shape_template(parts[.March], 0, params, 1),
			instantiate_shape_template(parts[.Normal], 0, params, 1),
			instantiate_shape_template(parts[.Shadow], 0, params, 1),
			instantiate_shape_template(parts[.Shadows], 0, params, 1),
			instantiate_shape_template(parts[.Occlusion], 0, params, 1),
			"float object_0(vec3 q, int o, float a0) { return sd3_sphere(q, scene_vec4(o).x + a0); }\n",
			instantiate_scene_template(0, params, 1),
			"\nvoid main() { finalColor = march_0(vec3(0.0), vec3(0.0, 0.0, 1.0), 1.0, 0.01, 8, 0.5) + " +
			"vec4(normal_0(vec3(1.0), 0.5), 0.0) + shadow_0(vec3(1.0), vec3(0.0, 1.0, 0.0), 3.0, 0.3, 2.0, 16, 0.5) + " +
			"occlusion_0(vec3(1.0), vec3(0.0, 1.0, 0.0), 0.2, 5, 0.5) + scene_0(vec3(1.0), ivec2(-1), 0.5) + " +
			"shadows_0(vec3(1.0), vec3(0.0, 1.0, 0.0), vec4(2.0), vec4(3.0), vec4(0.0), vec4(0.0), 0.3, 16, 0.5); }\n",
		},
		allocator,
	)
}
