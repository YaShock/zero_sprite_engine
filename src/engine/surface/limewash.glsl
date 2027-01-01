// Limewash on plaster (2026-12-20, Shapeshifter pass 3: the user's "add some limewash texture to the
// yellowish wall parts"): a thin, chalky coat brushed on by hand, uneven and matte. Needs
// surface.glsl. Its numbers are a material's "limewash" block (limewash.json; limewash.odin packs
// them into the Limewash struct below). base is the wash's colour (the material's albedo).
//
// In the wall's plane, anchored to the world (x along the face's right, y its up), as stones.glsl:
//   mottle   soft clouds of denser and thinner wash (± mottle.x, mottle.y across, a second octave
//            mottle.z strong), a little warmer or cooler (± mottle.w)
//   brush    the strokes: streaks brush.y wide and brush.z long, each patch of the wall (a few
//            strokes across) brushed its own way (± brush.w radians from level, criss-cross),
//            ± brush.x in brightness, with a faint ridge (relief.z high) along them
//   thin     where the wash is thin (thin.x of the wall, in patches thin.z across) the plaster under
//            it shows: darker and warmer by thin.y
//   relief   the hand-thrown render under it (2026-12-20, after the user's look reference
//            courtyard/look_reference/medieval_street.png: coarse and lumpy): lumps relief.x high,
//            relief.y across, in three octaves (relief.y, 0.45 and 0.2 of it)
//   hollows  dirt and shade in the render's hollows, its lumps lighter (± thin.w by the height)
//   rough    roughness relief.w (limewash is very matte)
// Far away every detail fades out (surf_keep) into the base colour.

struct Limewash {
	vec4 mottle; // contrast ±, size (m), second octave share, warm/cool ±
	vec4 brush;  // stroke contrast ±, stroke width (m), stroke length (m), direction spread (radians)
	vec4 thin;   // thin share (0..1 of the wall), thin darkness (×), patch size (m), hollow darkness (±)
	vec4 relief; // plaster bump height (m), its size (m), stroke ridge height (m), roughness
};

// The brush streaks at x: one patch's strokes (a direction per patch), blended over the patches
float limewash_strokes(Limewash k, vec2 x, float fp, out vec2 grad) {
	float cell = 6.0 * k.brush.y * 4.0; // a patch: a few strokes across
	vec2 c = x / cell - 0.5;
	vec2 i = floor(c), f = c - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float v = 0.0;
	grad = vec2(0.0);
	for (int j = 0; j < 4; j++) {
		vec2 o = vec2(float(j & 1), float(j >> 1));
		float wgt = (o.x > 0.5 ? u.x : 1.0 - u.x) * (o.y > 0.5 ? u.y : 1.0 - u.y);
		float a = k.brush.w * surf_lattice(i + o, 17.0);
		vec2 along = vec2(cos(a), sin(a)), across = vec2(-along.y, along.x);
		vec2 l = vec2(dot(x, along) / k.brush.z, dot(x, across) / k.brush.y);
		float salt = surf_lattice(i + o, 23.0) * 40.0;
		float n = surf_noise(l, salt) + 0.5 * surf_noise(l * vec2(2.0, 2.3), salt + 3.0);
		// the streak's gradient across it (for the ridge's bump)
		float dn = (surf_noise(l + vec2(0.0, 0.2), salt) - surf_noise(l - vec2(0.0, 0.2), salt)) / (0.4 * k.brush.y);
		v += wgt * n;
		grad += wgt * dn * across;
	}
	float keep = surf_keep(k.brush.y, fp);
	grad *= keep;
	return v * keep;
}

Surface limewash_surface(Limewash k, vec3 base, vec2 x, float fp) {
	Surface s;
	float km = surf_keep(k.mottle.y, fp);
	float m = 0.0; // (2026-12-20, NME's port: the parts at no strength, and those faded out, not worked out)
	if (km > 0.0 && (k.mottle.x != 0.0 || k.mottle.w != 0.0)) m = (surf_noise(x / k.mottle.y, 1.0) + k.mottle.z * surf_noise(x / (0.3 * k.mottle.y), 2.0)) * km;
	float t = (surf_noise(x / k.thin.z, 4.0) + 0.5 * surf_noise(x / (0.35 * k.thin.z), 5.0)) * surf_keep(k.thin.z, fp);
	// thin where the noise is in its lowest thin.x share (value noise runs about -1..1)
	float thin = 1.0 - smoothstep(-1.0 + 2.0 * k.thin.x - 0.15, -1.0 + 2.0 * k.thin.x + 0.15, t);
	thin *= surf_keep(k.thin.z, fp);
	vec2 sg = vec2(0.0);
	float st = 0.0;
	if (k.brush.x > 0.0 || k.relief.z > 0.0) st = limewash_strokes(k, x, fp, sg);
	// the render's lumps: three octaves, their height (about -1..1) and gradient (per metre)
	float hgt = 0.0;
	vec2 g = vec2(0.0);
	float e = 0.25;
	for (int o = 0; o < 3; o++) {
		float sz = k.relief.y * (o == 0 ? 1.0 : (o == 1 ? 0.45 : 0.2));
		float wt = (o == 0 ? 0.6 : (o == 1 ? 0.3 : 0.18)) * surf_keep(sz, fp);
		if (wt <= 0.0) continue;
		vec2 b = x / sz;
		float salt = 8.0 + 3.0 * float(o);
		hgt += wt * surf_noise(b, salt);
		g += wt / (2.0 * e * sz) * vec2(surf_noise(b + vec2(e, 0.0), salt) - surf_noise(b - vec2(e, 0.0), salt),
		                               surf_noise(b + vec2(0.0, e), salt) - surf_noise(b - vec2(0.0, e), salt));
	}
	vec3 c = base * (1.0 + k.mottle.x * m + k.brush.x * st) * (1.0 + k.thin.w * hgt);
	c *= vec3(1.0 + k.mottle.w * m, 1.0, 1.0 - k.mottle.w * m);
	c = mix(c, c * k.thin.y * vec3(1.04, 1.0, 0.9), thin);
	s.albedo = c;
	s.roughness = k.relief.w;
	// the render's lumps and the strokes' ridges
	s.slope = k.relief.x * g + k.relief.z * sg;
	return s;
}
