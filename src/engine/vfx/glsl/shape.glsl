// The sphere tracing, normal, soft shadow and occlusion of one shape (vfx.march,
// vfx.shape_normal, vfx.shape_shadow, vfx.shape_occlusion), written for each shape a look
// evaluates (codegen.odin's emit_shape): the generator replaces the upper-case names with the
// shape's number, the parameters its function takes besides the point (the parts of the shape
// that don't depend on it) and the arguments passing them on. Each part (the march, then the
// one after each line `// normal`, `// shadow` and `// occlusion`, in that order) is written
// only for shapes that use it.

// Sphere tracing along a ray (unit d) from o, within a sphere of radius `bound` around the
// origin, at most `steps` steps. x = distance to the hit, or to the closest pass on a miss;
// y = coverage of the pixel: 1 on a hit, else from how close the ray passed relative to the
// pixel's angle `pix` (anti-aliasing at the outline); z = 1 on a hit
vec4 march_SHAPE(vec3 o, vec3 d, float bound, float pix, int steps SHAPE_PARAMS) {
	float b = dot(o, d);
	float h = b * b - dot(o, o) + bound * bound;
	if (h <= 0.0) return vec4(0.0);
	h = sqrt(h);
	float t = max(-b - h, 0.0);
	float t_end = -b + h;
	float best = 1e9;
	float best_t = t;
	for (int i = 0; i < steps; i++) {
		float dist = shape_SHAPE(o + d * t SHAPE_ARGS);
		if (dist < 0.25 * pix * t) return vec4(t, 1.0, 1.0, 0.0);
		float ratio = dist / max(t, 1e-3);
		if (ratio < best) {
			best = ratio;
			best_t = t;
		}
		t += dist;
		if (t > t_end) break;
	}
	return vec4(best_t, clamp(0.5 - best / pix, 0.0, 1.0), 0.0, 0.0);
}
// normal
// The outward normal at p (the distance's gradient, tetrahedral differences)
vec3 normal_SHAPE(vec3 p SHAPE_PARAMS) {
	const vec2 k = vec2(1.0, -1.0);
	const float e = 5e-4;
	return normalize(
		k.xyy * shape_SHAPE(p + k.xyy * e SHAPE_ARGS) + k.yyx * shape_SHAPE(p + k.yyx * e SHAPE_ARGS) +
		k.yxy * shape_SHAPE(p + k.yxy * e SHAPE_ARGS) + k.xxx * shape_SHAPE(p + k.xxx * e SHAPE_ARGS)
	);
}
// shadow
// How much of a light `dist` away along d (unit) from o, a disc `size` across, reaches o past
// the shape: traced to the light or `reach`, at most `steps` steps, the ray's clearance h at
// each distance t covering the disc as a capsule's edge does (the prelude's capsule_light):
// smoothstep(-1, 1, h · dist / (t · size)), the least of them. Steps are at least 2% and at
// most 25% of the way, so thin parts and grazing rays don't use up the steps.
float shadow_SHAPE(vec3 o, vec3 d, float dist, float size, float reach, int steps SHAPE_PARAMS) {
	float t_end = min(dist, reach);
	float k = dist / max(size, 1e-6);
	float least = 1.0;
	float t = 0.0;
	for (int i = 0; i < steps; i++) {
		float h = shape_SHAPE(o + d * t SHAPE_ARGS);
		if (t > 0.0) least = min(least, h * k / t);
		if (least <= -1.0) break;
		t += clamp(h, 0.02 * t_end, 0.25 * t_end);
		if (t > t_end) break;
	}
	return smoothstep(-1.0, 1.0, least);
}
// occlusion
// What of the sky reaches p, on the surface with unit normal n, past the shape itself: at
// `samples` points out to `reach` along the normal, how much nearer the shape is than the
// point is to p (0 on a flat surface), each point counting 0.6 times the one before
float occlusion_SHAPE(vec3 p, vec3 n, float reach, int samples SHAPE_PARAMS) {
	float hidden = 0.0;
	float weight = 1.0;
	float total = 0.0;
	for (int i = 1; i <= samples; i++) {
		float h = reach * float(i) / float(samples);
		hidden += weight * clamp(1.0 - shape_SHAPE(p + n * h SHAPE_ARGS) / h, 0.0, 1.0);
		total += weight;
		weight *= 0.6;
	}
	return 1.0 - hidden / total;
}
