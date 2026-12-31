// Medieval window glass (2026-12-20, Shapeshifter pass 3: the user's "medieval looking glass,
// translucent to a degree that matches it"): small quarries of thick, uneven forest glass set in
// lead cames. Needs surface.glsl. Its numbers are a material's "glass" block (glass.json; glass.odin
// packs them into the Glass struct below).
//
// Measured basis (Meulebroeck et al. 2021, Sci Rep 11:21338, window glass from the Low Countries):
// 16th-century cylinder glass 2 mm thick, green-yellow (CIELAB a* -4.6, b* 7.3 per mm), about 34% of
// daylight through (15th-century: 3 mm, paler, 21%). tint.rgb is that transmittance (linear) at the glass's own thickness.
//
// On a pane's face (surf_face_frame: q from its middle, half its half extents): a lattice of
// lozenges (quarry.w 1; or rectangles, 0), quarry.x across and quarry.y high, one centred; between
// them and round the pane's edge, lead cames quarry.z wide, rounded lead.w proud. Each quarry:
//   - its own thickness (± tint.w), so its own depth of tint (thicker: darker and greener);
//   - set a little askew (± relief.x radians), so each reflects the sky its own way;
//   - wavy (relief.y high, relief.z across: the blown glass's ripples);
//   - with a few bubbles (relief.w a quarry, look.w across), which scatter light.
// It gives the Surface (the came's albedo and roughness; on the glass, the light it scatters back:
// √tint × look.y, the veil of old, weathered glass) and, as out-parameters, `transmit` (the
// transmittance, linear rgb: 0 on the lead) and `solid` (the lead's share of the pixel). An engine
// draws the glass as: what lies behind × transmit (the haze's share of it spread evenly: glass.json's
// haze, the engine's to apply) + the reflection (Fresnel, roughness) + the
// Surface lit as usual. Far away the cames fade into their share of the pane (surf_keep).

struct Glass {
	vec4 tint;   // transmittance (linear rgb) at the glass's thickness, thickness variation (± share)
	vec4 quarry; // quarry width (m), height (m), came width (m), lozenge (1) or rectangle (0)
	vec4 relief; // quarry tilt (± radians), ripple height (m), ripple size (m), bubbles a quarry
	vec4 look;   // glass roughness, veil (share scattered back), came roughness, bubble size (m)
	vec4 lead;   // came albedo (linear rgb), came relief (m)
};

Surface glass_surface(Glass g, vec2 q, vec2 half_size, uint seed, float fp, out vec3 transmit, out float solid) {
	float aa = max(fp, 1e-4);
	float W = g.quarry.x, H = g.quarry.y, cw = g.quarry.z;
	// distances to the two families of lead lines (metres), and the quarry's cell
	// (s1, s2: signed, along the unit directions n1, n2 across each family)
	vec2 cell, n1, n2; float s1, s2, sp;
	if (g.quarry.w > 0.5) {
		float a = q.x / W + q.y / H + 0.5, b = q.x / W - q.y / H + 0.5;
		sp = 1.0 / sqrt(1.0 / (W * W) + 1.0 / (H * H)); // the lines' spacing
		s1 = (a - floor(a + 0.5)) * sp;
		s2 = (b - floor(b + 0.5)) * sp;
		n1 = vec2(1.0 / W, 1.0 / H) * sp;
		n2 = vec2(1.0 / W, -1.0 / H) * sp;
		cell = vec2(floor(a), floor(b));
	} else {
		float a = q.x / W + 0.5, b = q.y / H + 0.5;
		sp = min(W, H);
		s1 = (a - floor(a + 0.5)) * W;
		s2 = (b - floor(b + 0.5)) * H;
		n1 = vec2(1.0, 0.0);
		n2 = vec2(0.0, 1.0);
		cell = vec2(floor(a), floor(b));
	}
	float d1 = abs(s1), d2 = abs(s2);
	float d_edge = min(half_size.x - abs(q.x), half_size.y - abs(q.y)); // the came round the pane
	float hw = 0.5 * cw;
	float d = min(min(d1, d2), max(d_edge - hw, 0.0));
	float line = 1.0 - smoothstep(hw - 0.5 * aa, hw + 0.5 * aa, d);
	// far away: the lead's share of the pane instead of the lines (they would shimmer)
	float keep = surf_keep(2.0 * cw, fp);
	float share = min(1.0, 2.0 * cw / sp);
	solid = mix(share, line, keep);

	// the quarry's own numbers
	uint h = surf_hash(seed ^ (uint(int(cell.x) + 4096) * 0x9e3779b1u) ^ (uint(int(cell.y) + 4096) * 0x85ebca77u));
	float thick = 1.0 + g.tint.w * (surf_next(h) * 2.0 - 1.0);
	vec2 tilt = g.relief.x * vec2(surf_next(h) * 2.0 - 1.0, surf_next(h) * 2.0 - 1.0);
	float salt = surf_next(h) * 37.0;
	// ripples: the height's gradient by central differences of value noise, faded when too fine
	float rs = g.relief.z, e = 0.25 * rs;
	vec2 wq = q / rs;
	float ke = keep * surf_keep(rs, fp);
	vec2 wave = g.relief.y / (2.0 * e) * vec2(surf_noise(wq + vec2(0.25, 0.0), salt) - surf_noise(wq - vec2(0.25, 0.0), salt),
	                                          surf_noise(wq + vec2(0.0, 0.25), salt) - surf_noise(wq - vec2(0.0, 0.25), salt)) * ke;
	// streaks of thicker glass along the ripples: a little more tint
	thick *= 1.0 + 0.15 * surf_noise(wq * vec2(0.5, 2.0), salt + 3.0) * ke;
	// bubbles: a few small round seeds in the quarry, scattering light
	float bub = 0.0;
	float r = 0.5 * g.look.w;
	vec2 cq = g.quarry.w > 0.5 ? vec2((cell.x + cell.y + 1.0 - 1.0) * 0.5 * W, (cell.x - cell.y) * 0.5 * H) : vec2(cell.x * W, cell.y * H);
	for (int i = 0; i < 6; i++) {
		if (float(i) >= g.relief.w) break;
		vec2 at = cq + vec2((surf_next(h) - 0.5) * 0.4 * W, (surf_next(h) - 0.5) * 0.4 * H);
		float sz = r * (0.5 + surf_next(h));
		bub = max(bub, 1.0 - smoothstep(0.6 * sz, sz + 0.5 * aa, length(q - at)));
	}
	bub *= surf_keep(4.0 * r, fp);

	transmit = pow(max(g.tint.rgb, vec3(1e-4)), vec3(thick)) * (1.0 - solid);
	Surface s;
	vec3 glow = sqrt(g.tint.rgb) * g.look.y * (1.0 + 4.0 * bub); // light scattered back by the weathered glass and the bubbles (about half way through it)
	s.albedo = mix(glow, g.lead.rgb * mix(1.0, 0.6, smoothstep(0.5, 1.0, d / max(hw, 1e-4))), solid);
	s.roughness = mix(g.look.x, g.look.z, solid);
	// the came's round top: height lead.w × sqrt(1 - t²) across it
	float t = clamp(d / max(hw, 1e-4), 0.0, 0.95);
	vec2 dir = d == d1 ? n1 * sign(s1) : (d == d2 ? n2 * sign(s2) : vec2(0.0)); // (none on the pane's edge came)
	vec2 came_slope = -g.lead.w * t / (hw * sqrt(1.0 - t * t)) * dir * keep;
	s.slope = mix(tilt + wave, came_slope, solid);
	return s;
}
