// Split field stone (2026-12-25, after the user's photo of a dry-laid wall's corner): matt, grey, dry. The form is all shapes
// (src/engine/world/gen/boulders.odin: a few large facets at clear angles); this adds what makes it stone and not plastic: a broken skin (low
// broken ripples, not soft dents), crisp uneven ridges between the facets, and dark cracks. No grain. The same at every distance. Two noises a pixel.
// Needs surface.glsl and solid.glsl. Its numbers: fieldstone.json.
//   wear   the broad breaks: wear.x across, wear.y high; wear.z: brightness x (1 +- wear.z); wear.w: how far the edges are worn round
//   tone   brightness +- tone.x and warm/cool +- tone.y from stone to stone; tone.w: the share of stones with rust
//   rust   its colour (linear), and the most of it (rust.w)
//   split  the split's ripples: split.x across (eight times that along the stone's bedding), split.y high; the cracks: dark up to
//          split.z over the wall's bed, by split.w at the bottom

struct FieldStone {
	vec4 wear;
	vec4 tone;
	vec4 rust;
	vec4 split;
};

// The skin at q (the stone's axes): x the broad noise 0..1, yzw the skin's slope; ripple: the fine one, 0..1
vec4 fieldstone_wear(FieldStone k, vec3 q, uint id, bool corner, out float ripple) {
	const mat3 R = mat3(0.36, 0.48, -0.8, -0.8, 0.6, 0.0, 0.48, 0.64, 0.6); // (the noise's lattice turned off the faces' axes)
	vec4 v = solid_noise_d((R * q) / k.wear.x + float(id & 255u), 23.0);
	// its bedding: any way across the face; a corner stone's nearly upright, so along both its faces
	float a = float((id >> 8) & 255u) / 256.0 * (corner ? 1.0 : 6.2831853) - 1.43, ca = cos(a), sa = sin(a);
	const vec3 S = vec3(1.0, 0.12, 1.0); // (R's second row lies in the face: long along any other they showed end on, as rows of dimples)
	vec4 f = solid_noise_d((R * vec3(ca * q.x + sa * q.y, ca * q.y - sa * q.x, q.z)) * S / k.split.x + v.x, 29.0);
	vec3 g = (v.yzw * R) * (k.wear.y / k.wear.x), e = (f.yzw * S) * R;
	// (it rises slowly and breaks off, softly: a hard break read as pocks; strong here, gone there: a stone all over ripples looks like hide)
	g += vec3(ca * e.x - sa * e.y, sa * e.x + ca * e.y, e.z) * (smoothstep(0.2, 0.7, f.x) * smoothstep(0.25, 0.8, v.x) * 2.0 * k.split.y / k.split.x);
	ripple = f.x;
	return vec4(v.x, g);
}

// id: the stone's number; w, ripple: fieldstone_wear's; n: its plane's normal; ns: that with the edges worn round; l: to the sun; up: m over the
// wall's bed; nb: the uneven normal; sun: the share of the sun it takes
Surface fieldstone_surface(FieldStone k, vec4 w, float ripple, vec3 n, vec3 ns, vec3 l, float up, uint id, vec3 base, out vec3 nb, out float sun) {
	uint h = surf_hash(id);
	float r1 = 2.0 * surf_next(h) - 1.0, r2 = 2.0 * surf_next(h) - 1.0, r3 = surf_next(h), r4 = surf_next(h);
	vec3 grad = w.yzw;
	nb = normalize(ns - grad + ns * dot(grad, ns));
	sun = smoothstep(-0.02, 0.1, dot(ns, l)) * smoothstep(0.0, 0.06, dot(n, l)); // (a plane turned from the sun: its shadow was never looked for)
	vec3 col = base * vec3(1.0 + k.tone.y * r1, 1.0, 1.0 - k.tone.y * r1);
	if (r3 < k.tone.w) col = mix(col, k.rust.rgb, k.rust.w * smoothstep(0.25, 0.7, w.x + 0.5 * r4 - 0.2)); // (in clouds)
	col *= 1.0 + k.tone.x * r2 + k.wear.z * (w.x + ripple - 1.0);
	col *= 1.0 - k.split.w * (1.0 - smoothstep(0.0, k.split.z, up));
	Surface o;
	o.albedo = max(col, vec3(0.0));
	o.roughness = 1.0;
	o.slope = vec2(0.0);
	return o;
}
