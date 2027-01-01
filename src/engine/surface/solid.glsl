// Solid (3D) helpers for surfaces drawn on tilted, rounded objects (2026-12-20: the campfire's
// wood and stones, char.glsl and rock.glsl): value noise and Voronoi cells in world space, so a
// pattern needs no face frame and runs on round a capsule or a split stick. Needs surface.glsl
// (surf_hash). GLSL as surface.glsl's (ZSE, NME, WebGL).

float solid_rand(vec3 c, float salt) {
	ivec3 k = ivec3(c);
	return float(surf_hash(uint(k.x) * 0x9e3779b1u ^ uint(k.y) * 0x85ebca77u ^ uint(k.z) * 0xc2b2ae3du ^ uint(salt * 7919.0)) >> 8u) * (1.0 / 16777216.0);
}

// Value noise in 0..1, smooth, one per unit
float solid_noise(vec3 p, float salt) {
	vec3 i = floor(p);
	vec3 f = p - i;
	vec3 u = f * f * (3.0 - 2.0 * f);
	float a = mix(solid_rand(i, salt), solid_rand(i + vec3(1.0, 0.0, 0.0), salt), u.x);
	float b = mix(solid_rand(i + vec3(0.0, 1.0, 0.0), salt), solid_rand(i + vec3(1.0, 1.0, 0.0), salt), u.x);
	float c = mix(solid_rand(i + vec3(0.0, 0.0, 1.0), salt), solid_rand(i + vec3(1.0, 0.0, 1.0), salt), u.x);
	float d = mix(solid_rand(i + vec3(0.0, 1.0, 1.0), salt), solid_rand(i + vec3(1.0, 1.0, 1.0), salt), u.x);
	return mix(mix(a, b, u.y), mix(c, d, u.y), u.z);
}

// Value noise and its gradient (x the value 0..1, yzw d/dp): one call for a bump's normal
vec4 solid_noise_d(vec3 p, float salt) {
	vec3 i = floor(p);
	vec3 f = p - i;
	vec3 u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
	float a = solid_rand(i, salt), b = solid_rand(i + vec3(1.0, 0.0, 0.0), salt);
	float c = solid_rand(i + vec3(0.0, 1.0, 0.0), salt), d = solid_rand(i + vec3(1.0, 1.0, 0.0), salt);
	float e = solid_rand(i + vec3(0.0, 0.0, 1.0), salt), g = solid_rand(i + vec3(1.0, 0.0, 1.0), salt);
	float h = solid_rand(i + vec3(0.0, 1.0, 1.0), salt), k = solid_rand(i + vec3(1.0, 1.0, 1.0), salt);
	float k1 = b - a, k2 = c - a, k3 = e - a, k4 = a - b - c + d, k5 = a - c - e + h, k6 = a - b - e + g, k7 = -a + b + c - d + e - g - h + k;
	float v = a + k1 * u.x + k2 * u.y + k3 * u.z + k4 * u.x * u.y + k5 * u.y * u.z + k6 * u.z * u.x + k7 * u.x * u.y * u.z;
	vec3 gr = du * vec3(k1 + k4 * u.y + k6 * u.z + k7 * u.y * u.z,
	                    k2 + k5 * u.z + k4 * u.x + k7 * u.z * u.x,
	                    k3 + k6 * u.x + k5 * u.y + k7 * u.x * u.y);
	return vec4(v, gr);
}

// Voronoi cells, one point jittered (by under ~0.6) in each unit cell, searched in the 2×2×2 cells
// round p's nearest corner (cheap; a jitter that big lets the odd far point be missed, unseen in a
// crack pattern): the nearest point's cell (its corner, as the cell's own number), and the
// distance e from p to the border with the second nearest (along their join: e's gradient is -dir)
void solid_cells(vec3 p, float jitter, out vec3 cell, out float e, out vec3 dir) {
	vec3 i = floor(p - 0.5);
	vec3 p1 = vec3(0.0), p2 = vec3(0.0), c1 = i;
	float d1 = 1e9, d2 = 1e9;
	for (int z = 0; z <= 1; z++)
	for (int y = 0; y <= 1; y++)
	for (int x = 0; x <= 1; x++) {
		vec3 c = i + vec3(float(x), float(y), float(z));
		ivec3 kc = ivec3(c);
		uint h = surf_hash(uint(kc.x) * 0x9e3779b1u ^ uint(kc.y) * 0x85ebca77u ^ uint(kc.z) * 0xc2b2ae3du);
		vec3 j = vec3(float(h & 1023u), float((h >> 10u) & 1023u), float((h >> 20u) & 1023u)) * (1.0 / 1023.0) - 0.5;
		vec3 q = c + 0.5 + jitter * j;
		vec3 r = q - p;
		float d = dot(r, r);
		if (d < d1) { d2 = d1; p2 = p1; d1 = d; p1 = q; c1 = c; }
		else if (d < d2) { d2 = d; p2 = q; }
	}
	cell = c1;
	dir = normalize(p2 - p1);
	e = dot(0.5 * (p1 + p2) - p, dir);
}
