// What the shared library's surfaces have in common (2026-12-20, pass 3 of the Shapeshifter
// Module): the Surface they give, a hash, value noise, the detail fade, and the frame of a convex
// shape's face that the face surfaces (end_grain.glsl, knob.glsl) are drawn in. GLSL, for ZSE
// (its prelude), NME (Slang, after `import glsl;`) and the module's WebGL preview (GLSL ES 3.00):
// keep to what all three take (no implicit int/float mixing, no overloads by out-parameters).
// Include it before end_grain.glsl and knob.glsl. setts.glsl defines the same Surface (guarded).

#ifndef SURFACE_STRUCT
#define SURFACE_STRUCT
struct Surface {
	vec3 albedo;     // linear
	float roughness;
	vec2 slope;      // the height's gradient in the surface's frame (dh/dx, dh/dy)
};
#endif

uint surf_hash(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

// The next random number in 0..1 from the state h (an LCG step after one surf_hash)
float surf_next(inout uint h) {
	h = h * 747796405u + 2891336453u;
	return float(h >> 8u) * (1.0 / 16777216.0);
}

// A random number in -1..1 at a lattice point c (whole numbers; after Dave Hoskins' hash12)
float surf_lattice(vec2 c, float salt) {
	vec3 p3 = fract(vec3(c.xyx) * 0.1031 + salt * 0.3713);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z) * 2.0 - 1.0;
}

// Value noise in -1..1 per unit of p
float surf_noise(vec2 p, float salt) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = surf_lattice(i, salt);
	float b = surf_lattice(i + vec2(1.0, 0.0), salt);
	float c = surf_lattice(i + vec2(0.0, 1.0), salt);
	float d = surf_lattice(i + vec2(1.0, 1.0), salt);
	return a + (b - a) * u.x + (c - a) * u.y + (a - b - c + d) * u.x * u.y;
}

// How much of a detail `size` across survives at a pixel footprint fp (metres): all of it while
// a pixel is under a quarter of it, none from half of it (it would alias)
float surf_keep(float size, float fp) {
	return 1.0 - smoothstep(0.25 * size, 0.5 * size, fp);
}

// The frame of a convex shape's face at the point p (world) with the outward normal n: q is p on
// the face, from the face's middle (the shape's centre c moved onto the face's plane), x
// rightwards and y upwards as seen from outside (an upright face: x along the level, y up its
// slope; a level face: x along world x); half is the shape's half extent along x and y (its own
// axes t0..t2, the columns of turn, with half sizes size). The engines have c, turn and size per
// shape (Shape.center, .turn, .size).
void surf_face_frame(vec3 p, vec3 n, vec3 c, mat3 turn, vec3 size, out vec2 q, out vec2 half_size, out vec3 right, out vec3 up) {
	vec3 w = abs(n.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, -1.0);
	right = normalize(cross(w, n));
	up = cross(n, right);
	vec3 m = c + n * dot(p - c, n);
	q = vec2(dot(p - m, right), dot(p - m, up));
	half_size = vec2(abs(dot(turn[0], right)) * size.x + abs(dot(turn[1], right)) * size.y + abs(dot(turn[2], right)) * size.z,
	                 abs(dot(turn[0], up)) * size.x + abs(dot(turn[1], up)) * size.y + abs(dot(turn[2], up)) * size.z);
}

// A shape's own number for its random choices, from its centre (stable while it stays put)
uint surf_seed(vec3 c) {
	ivec3 k = ivec3(floor(c * 100.0));
	return surf_hash(uint(k.x) * 0x9e3779b1u ^ uint(k.y) * 0x85ebca77u ^ uint(k.z) * 0xc2b2ae3du);
}
