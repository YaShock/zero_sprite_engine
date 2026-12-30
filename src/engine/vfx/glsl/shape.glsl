// The sphere tracing and the normal of one shape (vfx.march, vfx.shape_normal), written for
// each shape a look evaluates (codegen.odin's emit_shape): the generator replaces the
// upper-case names with the shape's number, the parameters its function takes besides the
// point (the parts of the shape that don't depend on it) and the arguments passing them on.
// The part after the line `// normal` is written only for shapes whose normal is used.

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
