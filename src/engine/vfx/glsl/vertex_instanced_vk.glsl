#version 450
// vertex_instanced.glsl for the Vulkan backend (see vfx.vulkan_sources).
// Vertex shader of instanced looks (vfx.instances): one entity draws a quad per instance
// record, all in one draw call. The entity's own record (laid out as in vertex.glsl) is the
// first in the Instances block; each instance record starts with its quad (center x, y,
// half width, height, in the entity's frame: virtual units around its position, turned with
// it), read from the material's data texture like the fragment shader's dget4.

layout(push_constant) uniform Push {
	mat4 u_modelview;
	mat4 u_projection; // raylib's, with z sent to 0 (Vulkan clips z to 0..1)
	vec2 u_screen;
	float u_px;
	float u_time;
	int u_stride; // vec4s per record: 3 + the look's parameter vec4s
	int u_push_pad;
	ivec2 u_instances; // first value and values per record of the instance records in u_data
};
layout(set = 0, binding = 2) uniform sampler2D u_data;
layout(std140, set = 0, binding = 0) uniform Instances {
	vec4 u_inst[4096];
};

layout(location = 0) out vec2 fragTexCoord;
layout(location = 1) flat out vec4 v_shape;
layout(location = 2) flat out vec4 v_frame;
layout(location = 3) flat out int v_params;
layout(location = 4) flat out int v_instance;
layout(location = 5) out vec2 v_local;  // position from the instance's center (coord())
layout(location = 6) out vec2 v_center; // the instance's center in the entity's frame

void main() {
	vec4 entity = u_inst[0]; // center in the drawing space, drawn extent there
	v_shape = u_inst[1];
	v_frame = u_inst[2];
	v_params = 3;
	// Drawing units per virtual unit
	float scale = v_frame.x > 0.0 ? entity.z / v_frame.x : 1.0;

	int k = u_instances.x + gl_InstanceIndex * u_instances.y;
	vec4 quad = texelFetch(u_data, ivec2((k >> 2) & 1023, k >> 12), 0);
	// Corners in the order of vertex.glsl: top-left, bottom-left, top-right, bottom-right
	vec2 corner = vec2(gl_VertexIndex >> 1, gl_VertexIndex & 1);
	fragTexCoord = corner;
	v_instance = gl_InstanceIndex;
	v_local = (corner * 2.0 - 1.0) * quad.zw;
	v_center = quad.xy;
	vec2 l = (quad.xy + v_local) * scale;
	float c = cos(v_shape.z), s = sin(v_shape.z);
	vec2 pos = entity.xy + vec2(c * l.x - s * l.y, s * l.x + c * l.y);
	gl_Position = u_projection * u_modelview * vec4(pos, 0.0, 1.0);
}
