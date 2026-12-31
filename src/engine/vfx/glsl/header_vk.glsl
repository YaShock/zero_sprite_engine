#version 450
// header.glsl for the Vulkan backend (see vfx.vulkan_sources): the same inputs, with explicit
// locations and bindings, and the loose uniforms moved into the push constants (per draw) and
// the Frame block (per frame).

layout(location = 0) in vec2 fragTexCoord;
layout(location = 1) flat in vec4 v_shape;  // logical size, rotation, age
layout(location = 2) flat in vec4 v_frame;  // drawn extent, world origin
layout(location = 3) flat in int v_params;  // index of the instance's first parameter vec4 in u_inst
layout(location = 0) out vec4 finalColor;

// Per draw call (the engine's VkLookPush)
layout(push_constant) uniform Push {
	mat4 u_modelview;
	mat4 u_projection; // raylib's, with z sent to 0 (Vulkan clips z to 0..1)
	vec2 u_screen;    // virtual screen size, for sampling a layer at a world position
	float u_px;       // virtual units per screen pixel
	float u_time;     // scene time
	int u_stride;     // vec4s per instance record
	int u_draw;       // the 3D camera this draw sees through (see header.glsl) | target's samples << 8 | premultiplied << 16 | hard edges << 17
	ivec2 u_instances; // instanced looks: first value and values per record in u_data
};
#define u_camera (u_draw & 255)
#define u_samples ((u_draw >> 8) & 255)
#define u_premultiplied ((u_draw >> 16) & 1)
#define u_hard ((u_draw >> 17) & 1)

// This draw call's instance records (see header.glsl)
layout(std140, set = 0, binding = 0) uniform Instances {
	vec4 u_inst[4096];
};
#define u_p(i) u_inst[3 + (i)]

// Per-instance values, set at the start of main() from the inputs above.
float u_age;     // seconds since the object spawned
float u_rot;     // object rotation, radians
vec2 u_size;     // logical object size
vec2 u_extent;   // drawn quad size (size + padding)
vec2 u_origin;   // object center in world space

// Scene lights, 3D cameras and 3D lights (see header.glsl)
const int MAX_LIGHTS = 8;
const int MAX_CAMERAS = 4;
const int MAX_LIGHTS_3D = 32;
layout(std140, set = 0, binding = 1) uniform Frame {
	vec4 u_light_pos[MAX_LIGHTS];
	vec4 u_light_color[MAX_LIGHTS];
	vec3 u_ambient;
	int u_light_count;
	vec4 u_cameras[MAX_CAMERAS * 4];
	vec4 u_lights3d[MAX_LIGHTS_3D * 2];
	vec4 u_previous_cameras[MAX_CAMERAS * 4];
	vec4 u_frame;
};

// The 3D scene (see header.glsl), in a storage buffer
layout(std430, set = 0, binding = 5) readonly buffer Scene {
	vec4 u_scene[];
};
float scene_value(int i) {
	return u_scene[i >> 2][i & 3];
}
vec4 scene_vec4(int i) {
	return u_scene[i >> 2];
}

layout(set = 0, binding = 2) uniform sampler2D u_data;  // the material's data_array values
layout(set = 0, binding = 3) uniform sampler2D u_layer; // the buffer layer the look samples
