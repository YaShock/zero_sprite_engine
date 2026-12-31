// Helper functions available to every generated look shader (see codegen.odin, which
// calls them by name). Relies on the uniforms declared in header.glsl.

// The pixel size anti-aliasing uses: the screen's, unless the look colors a surface, whose
// generated code defines it before this (see vfx.surface)
#ifndef LOOK_PX
#define LOOK_PX u_px
#endif

vec2 rot2(vec2 v, float a) {
	float c = cos(a), s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

float angle2(vec2 v) {
	return atan(v.y, v.x);
}

// The depth buffer's value for a distance t from the camera (vfx.depth): 0 at the eye, rising
// towards 1 far away, any order-keeping function would do since only values along one
// ray are compared. 1, the cleared value, where the look doesn't cover the pixel: it fails
// the test there, which drops nothing that would show.
float depth_value(float t, float coverage) {
	t = max(t, 0.0);
	return coverage > 0.0 ? t / (t + 1.0) : 1.0;
}

// Where the 3D point p was on the virtual screen in the previous frame, seen through this
// draw's camera as it was then (vfx.previous_screen): x, y, the distance from the camera, and
// w 1 if p was in front of it. The ray through (x, y) is a + r x + d y, r and d unit and at
// right angles to the camera's forward direction, so p - the camera's position, v, lies
// along it for x = (v.r) s - a.r, y = (v.d) s - a.d, s scaling v's forward part to a's.
vec4 previous_screen(vec4 p) {
	int c = u_camera * 4;
	vec3 v = p.xyz - u_previous_cameras[c].xyz;
	vec3 a = u_previous_cameras[c + 1].xyz;
	vec3 r = u_previous_cameras[c + 2].xyz;
	vec3 d = u_previous_cameras[c + 3].xyz;
	vec3 ahead = a - r * dot(a, r) - d * dot(a, d); // forward, as long as the focal length
	float z = dot(v, ahead);
	float s = dot(ahead, ahead) / max(z, 1e-6);
	return vec4(dot(v, r) * s - dot(a, r), dot(v, d) * s - dot(a, d), length(v), step(1e-6, z));
}

// The four values from `offset` in the record of scene object k (vfx.scene_record4; the
// layout in scene.glsl), zero if there is no such object
vec4 scene_record4(float k, int offset) {
	vec4 h2 = scene_vec4(8);
	int i = int(k + 0.5);
	if (i < 0 || i >= int(h2.x)) return vec4(0.0);
	return scene_vec4(int(h2.z) + i * int(h2.w) + 4 + offset);
}

// Sample s of n's position from the pixel's center (Vulkan's standard sample locations, in
// framebuffer coordinates: y down, as dFdy)
vec2 sample_offset(int n, int s) {
	if (n == 2) {
		return s == 0 ? vec2(0.25, 0.25) : vec2(-0.25, -0.25);
	}
	if (n == 4) {
		const vec2 at4[4] = vec2[](vec2(0.375, 0.125), vec2(0.875, 0.375), vec2(0.125, 0.625), vec2(0.625, 0.875));
		return at4[s] - 0.5;
	}
	const vec2 at8[8] = vec2[](vec2(0.5625, 0.3125), vec2(0.4375, 0.6875), vec2(0.8125, 0.5625), vec2(0.3125, 0.1875),
		vec2(0.1875, 0.8125), vec2(0.0625, 0.4375), vec2(0.6875, 0.9375), vec2(0.9375, 0.0625));
	return at8[s] - 0.5;
}

// The color of a vfx.depth look. Drawn into a multisampled image (u_samples > 1), the look
// covers as many samples as its coverage says (rounded), those farthest along the way the
// coverage grows across the pixel (its derivatives), so an edge covers the samples on its
// side, two looks meeting along an edge cover the two halves, and a line thinner than a
// pixel keeps its weight. Those samples get the color as if the look covered the whole
// pixel (its alpha, and its rgb when premultiplied, divided by the coverage), so resolving
// the image gives the edge back, and depth decides per sample which look shows: edges come
// out right in any order. With hard edges (u_hard, below a temporal layer, whose jittered
// frames add up to the edge) a pixel is the look's sample if the look covers half of it or
// more, and none of it otherwise. Elsewhere the color stays as it is.
vec4 cover_samples(vec4 color, float coverage) {
	int n = u_samples;
	if (n <= 1 && u_hard == 0) {
		gl_SampleMask[0] = -1;
		return color;
	}
	float c = clamp(coverage, 0.0, 1.0);
	vec2 g = vec2(dFdxFine(c), dFdyFine(c)); // before any branch, where its neighbors run too
	int k = int(c * float(n) + 0.5);
	if (k <= 0 || k >= n) {
		// None or all: most pixels of a quad, outside the look or inside it
		gl_SampleMask[0] = k <= 0 ? 0 : -1;
		return k <= 0 ? color : u_premultiplied != 0 ? color / max(c, 1e-3) : vec4(color.rgb, color.a / max(c, 1e-3));
	}
	int mask = 0;
	for (int s = 0; s < n; s++) {
		// Its rank: how many samples lie farther along g (ties by index)
		float v = dot(g, sample_offset(n, s));
		int rank = 0;
		for (int r = 0; r < n; r++) {
			float w = dot(g, sample_offset(n, r));
			rank += (w > v || (w == v && r < s)) ? 1 : 0;
		}
		mask |= rank < k ? 1 << s : 0;
	}
	gl_SampleMask[0] = mask;
	float scale = 1.0 / max(c, 1e-3);
	return u_premultiplied != 0 ? color * scale : vec4(color.rgb, color.a * scale);
}

// The k-th parameter slot (param_array values are read by index), and the four slots from
// k on (k a multiple of 4).
float pget(int k) {
	return u_p(k >> 2)[k & 3];
}

vec4 pget4(int k) {
	return u_p(k >> 2);
}

// The k-th value of the look's data texture (data_array values, read by index; 1024
// texels of 4 values per row).
float dget(int k) {
	return texelFetch(u_data, ivec2((k >> 2) & 1023, k >> 12), 0)[k & 3];
}

vec4 dget4(int k) {
	return texelFetch(u_data, ivec2((k >> 2) & 1023, k >> 12), 0);
}

// The k-th value of the engine's 3D lights (vfx.lights_3d), and the four from k on.
float lget(int k) {
	return u_lights3d[k >> 2][k & 3];
}

vec4 lget4(int k) {
	return u_lights3d[k >> 2];
}

// A soft round light at distance r (in radii): 1, 2/3, 1/5 and 0 at 0, 0.2, 0.5 and 1.
float glow_falloff(float r) {
	return r < 0.2 ? mix(1.0, 0.6667, r / 0.2) : r < 0.5 ? mix(0.6667, 0.2, (r - 0.2) / 0.3) : mix(0.2, 0.0, min(1.0, (r - 0.5) / 0.5));
}

// A light with a brighter core (1, 0.53 and 0 at 0, 0.25 and 1 of its radius), and one
// fading as (1 − r)².
float dot_falloff(float r) {
	return r < 0.25 ? mix(1.0, 0.5333, r / 0.25) : mix(0.5333, 0.0, min(1.0, (r - 0.25) / 0.75));
}

float quadratic_falloff(float r) {
	float k = max(1.0 - r, 0.0);
	return k * k;
}

// Integer hashing for value noise that matches a CPU implementation bit for bit (the
// usual 32-bit multiply-xorshift mix), in [0, 1).
float int_hash(uint seed, int i) {
	uint h = (seed ^ (uint(i) * 0x27d4eb2du)) * 0x165667b1u;
	h ^= h >> 15u;
	h *= 0x85ebca6bu;
	h ^= h >> 13u;
	h *= 0xc2b2ae35u;
	h ^= h >> 16u;
	return float(h) / 4294967296.0;
}

float int_value_noise(uint seed, vec2 p) {
	vec2 fi = floor(p), f = p - fi;
	int i = int(fi.x), j = int(fi.y);
	vec2 t = f * f * (3.0 - 2.0 * f);
	uint row0 = seed ^ (uint(j) * 0x632be5abu), row1 = seed ^ (uint(j + 1) * 0x632be5abu);
	float a = int_hash(row0, i), b = int_hash(row0, i + 1), c = int_hash(row1, i), d = int_hash(row1, i + 1);
	float top = a + (b - a) * t.x, bottom = c + (d - c) * t.x;
	return top + (bottom - top) * t.y;
}

float int_fbm(vec2 p, uint seed, int octaves) {
	float sum = 0.0, amp = 1.0, freq = 1.0, norm = 0.0;
	for (int o = 0; o < octaves; o++) {
		sum += int_value_noise(seed + uint(o) * 1013u, p * freq) * amp;
		norm += amp;
		amp *= 0.5;
		freq *= 2.0;
	}
	return sum / norm;
}

// Distance to a segment whose radius goes from ra at a to rb at b.
float sd_capsule(vec2 p, vec2 a, vec2 b, float ra, float rb) {
	vec2 pa = p - a, ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
	return length(pa - ba * h) - mix(ra, rb, h);
}

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
	           mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p, int octaves, float lacunarity, float gain) {
	float v = 0.0, amp = 1.0, total = 0.0;
	mat2 r = mat2(0.8, 0.6, -0.6, 0.8);
	for (int i = 0; i < octaves; i++) {
		v += amp * vnoise(p);
		total += amp;
		p = r * p * lacunarity + 17.13;
		amp *= gain;
	}
	return v / total;
}

float voronoi(vec2 x) {
	vec2 n = floor(x), f = fract(x);
	float md = 8.0;
	for (int j = -1; j <= 1; j++)
	for (int i = -1; i <= 1; i++) {
		vec2 g = vec2(i, j);
		vec2 r = g + hash22(n + g) - f;
		md = min(md, dot(r, r));
	}
	return sqrt(md);
}

// Exact distance to the cell borders (two-pass, iquilezles.org/articles/voronoilines).
float voronoi_edge(vec2 x) {
	vec2 n = floor(x), f = fract(x);
	vec2 mg, mr;
	float md = 8.0;
	for (int j = -1; j <= 1; j++)
	for (int i = -1; i <= 1; i++) {
		vec2 g = vec2(i, j);
		vec2 r = g + hash22(n + g) - f;
		float d = dot(r, r);
		if (d < md) { md = d; mr = r; mg = g; }
	}
	md = 8.0;
	for (int j = -2; j <= 2; j++)
	for (int i = -2; i <= 2; i++) {
		vec2 g = mg + vec2(i, j);
		vec2 r = g + hash22(n + g) - f;
		if (dot(mr - r, mr - r) > 1e-5)
			md = min(md, dot(0.5 * (mr + r), normalize(r - mr)));
	}
	return md;
}

vec2 tile2(vec2 p, vec2 cell) {
	return (fract(p / cell) - 0.5) * cell;
}

vec2 brick_shifted(vec2 p, vec2 cell, float shift) {
	float row = floor(p.y / cell.y);
	p.x += mod(row, 2.0) * shift * cell.x;
	return p;
}

vec2 brick_local(vec2 p, vec2 cell, float shift) {
	return tile2(brick_shifted(p, cell, shift), cell);
}

vec2 brick_id(vec2 p, vec2 cell, float shift) {
	return floor(brick_shifted(p, cell, shift) / cell);
}

float sd_box(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

float sd_segment(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a, ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
	return length(pa - ba * h);
}

// One screen pixel of anti-aliasing regardless of window scale (or one pixel of the surface a
// look colors, see vfx.surface).
float fill_aa(float d) {
	return clamp(0.5 - d / LOOK_PX, 0.0, 1.0);
}

vec4 over(vec4 top, vec4 bottom) {
	float a = top.a + bottom.a * (1.0 - top.a);
	vec3 c = (top.rgb * top.a + bottom.rgb * bottom.a * (1.0 - top.a)) / max(a, 1e-5);
	return vec4(c, a);
}

// Lambert + Blinn-Phong for a height-field normal; a flat surface keeps its color.
vec4 light(vec4 color, vec2 slope, float specular, float shininess, vec2 dir) {
	vec3 n = normalize(vec3(-slope, 1.0));
	vec3 l = normalize(vec3(dir, 0.9));
	float flat_term = l.z;
	float diffuse = max(dot(n, l), 0.0) / flat_term;
	vec3 hv = normalize(l + vec3(0.0, 0.0, 1.0));
	float spec = specular * pow(max(dot(n, hv), 0.0), shininess);
	return vec4(color.rgb * (0.25 + 0.75 * diffuse) + spec, color.a);
}

// Lambert + Blinn-Phong under the scene lights plus ambient. `slope` is the height field's
// gradient in the object's own frame (rotated into the world here) and `world` the pixel's
// world position.
vec4 scene_light(vec4 color, vec2 slope, float specular, float shininess, vec2 world) {
	vec3 n = normalize(vec3(-rot2(slope, u_rot), 1.0));
	vec3 total = u_ambient * color.rgb;
	for (int i = 0; i < u_light_count; i++) {
		vec4 pos = u_light_pos[i];
		vec4 col = u_light_color[i];
		vec3 l = normalize(pos.xyz);
		float falloff = 1.0;
		if (pos.w > 0.5) {
			vec3 to_light = vec3(pos.xy - world, pos.z);
			l = normalize(to_light);
			float k = clamp(1.0 - dot(to_light.xy, to_light.xy) / (col.a * col.a), 0.0, 1.0);
			falloff = k * k;
		}
		float diffuse = max(dot(n, l), 0.0);
		vec3 hv = normalize(l + vec3(0.0, 0.0, 1.0));
		float spec = specular * pow(max(dot(n, hv), 0.0), shininess);
		total += (color.rgb * diffuse + spec) * col.rgb * falloff;
	}
	return vec4(total, color.a);
}

// A burst of glowing streaks on ballistic paths, `t` seconds after emission from `origin`.
// Each particle gets its own direction within `spread` of `dir`, speed and lifetime.
vec4 sparks(vec2 p, float t, vec2 origin, float dir, float spread, float speed, float grav,
            float radius, float life, float seed, vec4 color, int count) {
	float acc = 0.0;
	for (int i = 0; i < count; i++) {
		vec2 h = hash22(vec2(float(i) * 1.37, seed));
		float l = life * (0.4 + 0.6 * hash11(float(i) * 5.11 + seed));
		float k = t / l;
		if (k >= 1.0) continue;
		float ang = dir + (h.x * 2.0 - 1.0) * spread;
		vec2 v = vec2(cos(ang), sin(ang)) * speed * (0.25 + 0.75 * h.y);
		vec2 pos = origin + v * t + vec2(0.0, 0.5 * grav * t * t);
		vec2 vnow = v + vec2(0.0, grav * t);
		float d = sd_segment(p, pos, pos - vnow * 0.02);
		acc += (1.0 - k) * exp(-d * d / (radius * radius));
	}
	acc = clamp(acc, 0.0, 1.5);
	return vec4(mix(color.rgb, vec3(1.0), clamp(acc - 0.5, 0.0, 1.0) * 0.7), min(acc, 1.0) * color.a);
}

// ---------------------------------------------------------------------------------------
// 3D, for looks that cast a ray through each pixel (point_lights, capsule_shadows,
// capsule_occlusion, haze_lights, vfx.march). Positions in meters, directions unit length.

// Where a ray (unit d) comes closest to the segment a-b: x = how far along the ray (0 if the
// closest point is behind its origin), y = how far apart they are there
vec2 ray_segment_approach(vec3 o, vec3 d, vec3 a, vec3 b) {
	vec3 ba = b - a;
	vec3 oa = o - a;
	float bard = dot(ba, d);
	float rdoa = dot(d, oa);
	float s = clamp((dot(ba, oa) - bard * rdoa) / max(dot(ba, ba) - bard * bard, 1e-6), 0.0, 1.0);
	float t = max(bard * s - rdoa, 0.0);
	return vec2(t, length(oa + d * t - ba * s));
}

// How much of a light (direction l, `dist` away, a disc `size` across) reaches p past the
// capsule a-b of radius r: the share of the disc that the capsule's edge leaves uncovered,
// the edge being (gap - r) / t off the light's direction at t along it
float capsule_light(vec3 p, vec3 l, float dist, vec3 a, vec3 b, float r, float size) {
	vec2 near = ray_segment_approach(p, l, a, b);
	if (near.x < 1e-3 || near.x > dist) return 1.0;
	return smoothstep(-1.0, 1.0, (near.y - r) * dist / (near.x * size));
}

// Light scattered towards the eye by air around a point light at l, along a ray (unit d)
// from o up to `far`: the integral of 1 / distance², (atan((far - b) / h) + atan(b / h)) / h,
// b being how far along the ray the light is closest and h (at least `core`) how close
float light_haze(vec3 o, vec3 d, float far, vec3 l, float core) {
	vec3 to = l - o;
	float b = dot(to, d);
	float h = max(sqrt(max(dot(to, to) - b * b, 0.0)), core);
	return (atan((far - b) / h) + atan(b / h)) / h;
}

// 3D shapes (vfx.sd_sphere ...): signed distances from p to primitives centered at the
// origin. sd3_ellipsoid is approximate.
float sd3_sphere(vec3 p, float radius) {
	return length(p) - radius;
}

float sd3_box(vec3 p, vec3 half_size, float rounding) {
	vec3 q = abs(p) - half_size + rounding;
	return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - rounding;
}

// Along y
float sd3_cylinder(vec3 p, float radius, float half_height, float rounding) {
	vec2 q = vec2(length(p.xz), abs(p.y)) - vec2(radius, half_height) + rounding;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rounding;
}

float sd3_ellipsoid(vec3 p, vec3 radii) {
	float k0 = length(p / radii);
	return k0 * (k0 - 1.0) / max(length(p / (radii * radii)), 1e-6);
}

// In the xz plane
float sd3_torus(vec3 p, float radius, float tube) {
	return length(vec2(length(p.xz) - radius, p.y)) - tube;
}

// Along y
float sd3_capsule(vec3 p, float radius, float half_length) {
	p.y -= clamp(p.y, -half_length, half_length);
	return length(p) - radius;
}

// Polynomial smooth minimum and maximum of two distances over a width k
float smin(float a, float b, float k) {
	float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
	return mix(b, a, h) - k * h * (1.0 - h);
}

float smax(float a, float b, float k) {
	float h = clamp(0.5 - 0.5 * (a - b) / k, 0.0, 1.0);
	return mix(a, b, h) + k * h * (1.0 - h);
}

// A 3D point (w 0) turned by a radians around x, y or z (right-handed)
vec4 rot_x(vec4 p, float a) {
	p.yz = mat2(cos(a), sin(a), -sin(a), cos(a)) * p.yz;
	return p;
}

vec4 rot_y(vec4 p, float a) {
	p.xz = mat2(cos(a), -sin(a), sin(a), cos(a)) * p.xz;
	return p;
}

vec4 rot_z(vec4 p, float a) {
	p.xy = mat2(cos(a), sin(a), -sin(a), cos(a)) * p.xy;
	return p;
}

// A 3D point folded into its cell of a grid `period` apart, around the cell's center
vec4 repeat3(vec4 p, vec3 period) {
	return vec4(p.xyz - period * round(p.xyz / period), 0.0);
}

float hash13(vec3 p3) {
	p3 = fract(p3 * 0.1031);
	p3 += dot(p3, p3.zyx + 31.32);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), u.x),
		    mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), u.x), u.y),
		mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), u.x),
		    mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), u.x), u.y),
		u.z);
}

float fbm3(vec3 p, int octaves, float lacunarity, float gain) {
	float v = 0.0, amp = 1.0, total = 0.0;
	mat3 r = mat3(0.0, 0.8, 0.6, -0.8, 0.36, -0.48, -0.6, -0.48, 0.64);
	for (int i = 0; i < octaves; i++) {
		v += amp * vnoise3(p);
		total += amp;
		p = r * p * lacunarity + 17.13;
		amp *= gain;
	}
	return v / total;
}
