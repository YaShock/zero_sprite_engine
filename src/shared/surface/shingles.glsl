// Wooden shingles: a roof's rows of split shingles, with parallax occlusion and their own sun
// shadow (2026-12-20, pass 3: "roof tiles as parallax mapping"; House2's roof texture is weathered
// shingles: rows about 0.3 m, shingles 0.10-0.20 m wide). Needs surface.glsl. Its numbers are a
// material's "shingles" block (shingles.json; shingles.odin packs them into the Shingles struct
// below).
//
// On a face with an upward normal (surf_face_frame: q.x along the eaves, q.y up the slope): rows
// rows.x high, each shingle rows.y..rows.z wide (each row's joints moved), rows.w gaps between
// them. Each shingle is thickest at its butt (relief.x, sometimes lifted by rough.z) and thins
// towards the next row's butt, so the surface steps down the slope at each butt. The face is
// the shingles' top: they lie inside the shape. view_f and sun_f are the eye's and the sun's
// directions in the face frame (right, up, normal); relief.y steps find where the view ray meets
// the shingles (parallax occlusion), relief.z steps whether the sun reaches that point; sun_shade
// says how much of the sun does (1 lit). Faces facing down or sideways, and faces too far for the
// rows, are the material's flat mean.

struct Shingles {
	vec4 rows;   // row height (m), shingle width min, max (m), gap width (m)
	vec4 relief; // butt thickness (m), parallax steps, shadow steps, 0
	vec4 tone;   // per-shingle variation (0..1), grain contrast (0..1), grain width (m), butt darkness (×)
	vec4 rough;  // roughness, gap darkness (×), butt lift (m), 0
};

// The shingles' height (0..thickness) at q, and the shingle there: cell = (row, shingle, f up the
// row 0..1, in a gap 0/1)
float shingles_height(Shingles k, vec2 q, float salt, out vec4 cell) {
	float r = floor(q.y / k.rows.x);
	float f = q.y / k.rows.x - r;
	float wavg = 0.5 * (k.rows.y + k.rows.z);
	float jit = (k.rows.z - k.rows.y) / (k.rows.z + k.rows.y);
	float x = q.x + wavg * surf_lattice(vec2(r, 3.0), salt) * 7.3;
	float i = floor(x / wavg);
	float b0 = (i + 0.5 * jit * surf_lattice(vec2(i, r), salt)) * wavg;
	float b1 = (i + 1.0 + 0.5 * jit * surf_lattice(vec2(i + 1.0, r), salt)) * wavg;
	if (x < b0) { b1 = b0; i -= 1.0; b0 = (i + 0.5 * jit * surf_lattice(vec2(i, r), salt)) * wavg; }
	else if (x >= b1) { b0 = b1; i += 1.0; b1 = (i + 1.0 + 0.5 * jit * surf_lattice(vec2(i + 1.0, r), salt)) * wavg; }
	float gap = step(min(x - b0, b1 - x), 0.5 * k.rows.w);
	float lift = k.rough.z * max(surf_lattice(vec2(i, r + 17.0), salt), 0.0);
	cell = vec4(r, i, f, gap);
	float h = (k.relief.x + lift) * (1.0 - f);
	return gap > 0.5 ? 0.0 : min(h, k.relief.x);
}

Surface shingles_surface(Shingles k, vec3 base, vec2 q, float n_up, vec3 view_f, vec3 sun_f, uint seed, float fp, out float sun_shade) {
	Surface s;
	sun_shade = 1.0;
	float salt = float(seed & 1023u) * 0.37;
	float keep = surf_keep(k.rows.x, fp) * smoothstep(0.15, 0.3, n_up);
	float mean = mix(1.0, k.tone.w, 0.15) * mix(1.0, k.rough.y, k.rows.w / (0.5 * (k.rows.y + k.rows.z)));
	s.albedo = base * mean;
	s.roughness = k.rough.x;
	s.slope = vec2(0.0);
	if (keep < 0.01) return s;
	float thick = k.relief.x;
	// parallax occlusion: down from the top (the face) along the view ray
	vec4 cell;
	vec2 qq = q;
	float vz = max(view_f.z, 0.08);
	int steps = int(k.relief.y);
	vec2 dq = -view_f.xy / vz * (thick / float(steps));
	float layer = 0.0, prev_d = 0.0, h = 0.0;
	float prev_layer = 0.0;
	vec2 prev_q = q;
	for (int j = 0; j < 32; j++) {
		if (j > steps) break;
		h = shingles_height(k, qq, salt, cell);
		float dpt = thick - h; // depth of the shingles below the face here
		if (dpt <= layer) {
			// between the last two steps: where the ray's depth meets the shingles' (linear)
			float a = prev_d - prev_layer, b = dpt - layer;
			float t = a / max(a - b, 1e-5);
			qq = mix(prev_q, qq, clamp(t, 0.0, 1.0));
			layer = mix(prev_layer, layer, clamp(t, 0.0, 1.0));
			h = shingles_height(k, qq, salt, cell);
			break;
		}
		prev_q = qq; prev_d = dpt; prev_layer = layer;
		qq += dq;
		layer += thick / float(steps);
	}
	qq = mix(q, qq, keep);
	h = shingles_height(k, qq, salt, cell);
	float ray_h = thick - layer;
	bool butt = cell.w < 0.5 && ray_h < h - 0.15 * thick; // the ray met a butt's face (the step)
	// the shingle's look
	uint hs = surf_hash(seed ^ uint(int(cell.x) * 7919 + int(cell.y) * 104729));
	float tone = 1.0 + k.tone.x * (surf_next(hs) * 2.0 - 1.0);
	float sx = surf_next(hs) * 50.0;
	float grain = surf_noise(vec2((qq.x) / k.tone.z + sx, qq.y / (8.0 * k.tone.z)), salt) * surf_keep(k.tone.z * 2.0, fp);
	vec3 c = base * tone * (1.0 + k.tone.y * 0.6 * grain);
	// the gaps, the butts' faces and the next row's shade: thin, sharp-edged lines; once under a few
	// pixels (fine) they fade into their mean share, as the whole surface does further away (2026-12-20,
	// NME's port, the user: the roofs shimmered far away)
	float fine = surf_keep(4.0 * max(k.rows.w, 0.5 * k.relief.x), fp);
	float line = 1.0;
	if (cell.w > 0.5) line *= k.rough.y;
	if (butt) line *= k.tone.w;
	line *= mix(1.0, 0.85, smoothstep(0.75, 1.0, cell.z)); // darker where the next row's butt shades it
	c *= mix(mean, line, fine);
	s.albedo = mix(s.albedo, c, keep);
	s.roughness = k.rough.x;
	// the shingle's tilt (thinner up the row), the butt's face down the slope
	vec2 g = vec2(0.0, -thick / k.rows.x);
	if (butt) g = mix(g, vec2(0.0, 3.0), fine);
	s.slope = g * keep;
	// its own shadow: from the hit up towards the sun
	if (sun_f.z <= 0.0) { sun_shade = 0.0; return s; }
	int ss = int(k.relief.z);
	vec2 sq = sun_f.xy / max(sun_f.z, 0.05) * (thick / float(max(ss, 1)));
	float lit = 1.0;
	for (int j = 1; j <= 16; j++) {
		if (j > ss) break;
		vec4 c2;
		float hh = shingles_height(k, qq + sq * float(j), salt, c2);
		if (hh > ray_h + thick * float(j) / float(ss) * 0.999 + 1e-4) { lit = 0.0; break; }
	}
	sun_shade = mix(1.0, lit, keep * fine);
	return s;
}
