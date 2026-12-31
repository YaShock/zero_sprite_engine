// A portal's light (2026-12-24): thin veils of light drifting up and through each other, no face of its own:
// drawn by its place in the world, so on any shape. Its colour and strength are the material's emission;
// this gives how much of it (0..1) and how far towards white. Needs solid.glsl.
//   veil   a veil's size across (m), its height (× that), how sharp, the darkest between them (0..1)
//   drift  up (m/s), how fast they change (1/s), how far they bend (sizes), white in the brightest (0..1)

struct Portal {
	vec4 veil;
	vec4 drift;
};

vec2 portal_light(Portal o, vec3 p, float t) {
	vec3 q = vec3(p.x, (p.y - o.drift.x * t) / o.veil.y, p.z) / o.veil.x;
	float bend = solid_noise(q * 0.6 + vec3(0.0, 0.0, o.drift.y * t), 31.0) - 0.5;
	float a = solid_noise(q + vec3(2.0, 1.0, 2.0) * (o.drift.z * bend) + vec3(0.0, o.drift.y * t, 0.0), 32.0);
	float v = pow(clamp(1.0 - abs(2.0 * a - 1.0), 0.0, 1.0), o.veil.z); // (bright where the noise crosses its middle: thin lines)
	return vec2(mix(o.veil.w, 1.0, v), o.drift.w * v * v);
}
