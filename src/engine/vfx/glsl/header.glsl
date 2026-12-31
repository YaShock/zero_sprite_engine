#version 330
// Inputs shared by every generated look shader, drawn by vertex.glsl (or
// vertex_instanced.glsl for instanced looks).

in vec2 fragTexCoord;
flat in vec4 v_shape;  // logical size, rotation, age
flat in vec4 v_frame;  // drawn extent, world origin
flat in int v_params;  // index of the instance's first parameter vec4 in u_inst
out vec4 finalColor;

// This draw call's instance records (see vertex.glsl). Generated code reads parameter slots
// (packed four per vec4) from the instance's record with u_p(i). A call of one instance has
// its record at the start of the block, so its slots are at constant indices, which drivers
// can keep in registers. Calls of several instances use the shader's batched variant
// (vfx.batched_source), which reads from u_inst[v_params + (i)] instead.
layout(std140) uniform Instances {
	vec4 u_inst[4096];
};
#define u_p(i) u_inst[3 + (i)]

uniform float u_time;   // scene time
uniform float u_px;     // virtual units per screen pixel

// Per-instance values, set at the start of main() from the inputs above.
float u_age;     // seconds since the object spawned
float u_rot;     // object rotation, radians
vec2 u_size;     // logical object size
vec2 u_extent;   // drawn quad size (size + padding)
vec2 u_origin;   // object center in world space

// Scene lights (engine.add_light). Position: xy in the world and z the height above the
// scene, w = 1 for point lights; or a direction towards the light with w = 0 for directional
// ones. Color: rgb scaled by intensity, a = the radius where a point light fades out.
const int MAX_LIGHTS = 8;
uniform int u_light_count;
uniform vec4 u_light_pos[MAX_LIGHTS];
uniform vec4 u_light_color[MAX_LIGHTS];
uniform vec3 u_ambient;

// 3D cameras (engine.set_camera), for looks that cast a ray through each pixel: per camera
// its position with w = 1 / focal length, then the direction of the ray through the virtual
// screen's origin and its change per virtual unit right and down (w 0). u_camera is the one
// this draw sees through, its layer's (engine.set_layer_camera).
const int MAX_CAMERAS = 4;
uniform vec4 u_cameras[MAX_CAMERAS * 4];
uniform int u_camera;

// The target's samples per pixel (> 1: a multisampled layer, engine.set_layer_samples),
// whether the draw blends premultiplied, and whether its edges are hard (a depth layer below
// a temporal one, engine.set_layer_temporal), for vfx.depth looks (cover_samples)
uniform int u_samples;
uniform int u_premultiplied;
uniform int u_hard;

// 3D lights (engine.set_lights_3d, read through vfx.lights_3d): per light its position and
// range, then its linear color and intensity.
const int MAX_LIGHTS_3D = 32;
uniform vec4 u_lights3d[MAX_LIGHTS_3D * 2];

// The 3D cameras as the previous frame drew them (as u_cameras; in the first frame the same),
// for vfx.previous_screen, and the frame's number in x, for vfx.frame_number
uniform vec4 u_previous_cameras[MAX_CAMERAS * 4];
uniform vec4 u_frame;

// The 3D scene (engine.set_scene_3d, read by vfx.scene_shape through glsl/scene.glsl): its
// grid and its objects' spheres and records, four values a texel; scene_vec4 reads the four
// from a multiple of 4
uniform samplerBuffer u_scene;
float scene_value(int i) {
	return texelFetch(u_scene, i >> 2)[i & 3];
}
vec4 scene_vec4(int i) {
	return texelFetch(u_scene, i >> 2);
}

uniform sampler2D u_data;  // the material's data_array values (unbound if it has none)
uniform sampler2D u_layer; // the buffer layer the look samples (vfx.layer_sample)
uniform vec2 u_screen;     // virtual screen size, for sampling a layer at a world position
