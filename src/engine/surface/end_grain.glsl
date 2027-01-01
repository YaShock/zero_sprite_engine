// End grain: the sawn end of a beam, a log or a plank, drawn on the face itself (2026-12-20, pass
// 3: it replaces House2's 62 log-end shapes; the faces are a piece's core planes, see
// src/engine/world/gen/house.odin). Needs surface.glsl. Its numbers are a material's "end_grain" block
// (end_grain.json; end_grain.odin packs them into the EndGrain struct below).
//
// At a point q of the face (surf_face_frame: metres from its middle, half its half extents) and
// the material's albedo base (linear):
//   pith     the rings' middle: in a log (a section about as wide as deep) near the face's middle
//            (± pith.x of the half size); in a board (thinner than pith.y of its width) outside
//            it, pith.z..pith.w beyond its thin side (a board sawn off the log's side: arcs)
//   rings    spacing rings.x (± rings.y, slowly varying out from the pith); each ring a dark
//            latewood band rings.z of it wide (albedo × rings.w) that ends sharp and fades in
//   wobble   the rings not round: wobble.x of the radius in wobble.y lobes, and a fine wobble
//            wobble.z high, wobble.w across
//   checks   radial cracks from the pith (logs only): checks.x of them, checks.y of the radius
//            long, checks.z wide, albedo × checks.w
//   edge     a weathered rim edge.x wide (albedo × edge.y), the heartwood darker (× edge.z)
//            inside edge.w of the radius to the corner
//   rough    roughness (earlywood, latewood), the latewood standing rough.z proud (a bump: the
//            normal tilts, the face stays flat)
// Each detail fades once a pixel covers too much of it (surf_keep): far away the face is the
// mean (base × the latewood's share of darkening), flat.

struct EndGrain {
	vec4 rings;  // spacing (m), its variation (0..1), latewood width (0..1 of a ring), latewood darkness (× albedo)
	vec4 pith;   // log: pith jitter (0..1 of the half size); board below this thickness/width; board pith distance min, max (m)
	vec4 wobble; // lobed wobble (0..1 of the radius), lobes, fine wobble (m), fine wobble size (m)
	vec4 checks; // count (0..4), length (0..1 of the radius to the corner), width (m), darkness (× albedo)
	vec4 edge;   // rim width (m), rim darkness (×), heartwood darkness (×), heartwood radius (0..1 of the radius to the corner)
	vec4 rough;  // earlywood roughness, latewood roughness, latewood relief (m), 0
};

// The latewood's share (0..1) at the radius-like distance rr (m) with the ring variation salt
float end_grain_late(EndGrain g, float rr, float salt, float keep) {
	float ph = rr / g.rings.x + g.rings.y * 3.0 * surf_noise(vec2(rr / (g.rings.x * 7.0), salt), 3.0);
	float f = fract(ph);
	float lw = g.rings.z;
	float late = smoothstep(1.0 - lw - 0.6 * lw, 1.0 - lw + 0.1 * lw, f); // fades in, ends sharp at the ring's end
	return mix(lw * 0.8, late, keep);
}

Surface end_grain_surface(EndGrain g, vec3 base, vec2 q, vec2 half_size, uint seed, float fp) {
	uint h = surf_hash(seed ^ 0x5bd1e995u);
	float r0 = surf_next(h), r1 = surf_next(h), r2 = surf_next(h), r3 = surf_next(h);
	float thin = min(half_size.x, half_size.y), wide = max(half_size.x, half_size.y);
	bool board = thin < g.pith.y * wide;
	vec2 pith;
	if (board) {
		float out_ = thin + mix(g.pith.z, g.pith.w, r0);
		float along = (r1 * 2.0 - 1.0) * 0.6 * wide;
		float side = r2 < 0.5 ? -1.0 : 1.0;
		pith = half_size.x < half_size.y ? vec2(side * out_, along) : vec2(along, side * out_);
	} else {
		pith = (vec2(r0, r1) * 2.0 - 1.0) * half_size * g.pith.x;
	}
	vec2 d = q - pith;
	float r = length(d);
	float a = atan(d.y, d.x);
	float salt = r3 * 97.0;
	float lobes = 1.0 + g.wobble.x * (0.6 * sin(a * g.wobble.y + r2 * 6.283) + 0.4 * sin(a * (g.wobble.y + 1.0) + r3 * 6.283));
	float keep_fine = surf_keep(g.wobble.w, fp);
	float rr = r * lobes + g.wobble.z * keep_fine * surf_noise(q / g.wobble.w, salt);
	float keep = surf_keep(g.rings.x, fp);
	float late = end_grain_late(g, rr, salt, keep);
	float k = mix(1.0, g.rings.w, late);
	float corner = length(half_size - abs(pith)) + length(half_size); // a radius out to the far corner
	float rmax = board ? corner : length(half_size);
	k *= mix(1.0, g.edge.z, 1.0 - smoothstep(0.85 * g.edge.w, 1.15 * g.edge.w, r / rmax));
	if (!board) {
		for (int i = 0; i < 4; i++) {
			if (float(i) >= g.checks.x) break;
			float ai = surf_next(h) * 6.2832;
			float da = abs(mod(a - ai + 3.1416, 6.2832) - 3.1416) * r;
			float len_ = (0.5 + 0.5 * surf_next(h)) * g.checks.y * rmax;
			float crack = (1.0 - smoothstep(0.3 * g.checks.z, g.checks.z, da)) * (1.0 - smoothstep(0.7 * len_, len_, r)) * surf_keep(g.checks.z * 4.0, fp);
			k *= mix(1.0, g.checks.w, crack);
		}
	}
	float e = min(half_size.x - abs(q.x), half_size.y - abs(q.y));
	k *= mix(1.0, g.edge.y, (1.0 - smoothstep(0.0, g.edge.x, e)) * surf_keep(g.edge.x, fp));
	Surface s;
	s.albedo = base * k;
	s.roughness = mix(g.rough.x, g.rough.y, late);
	// the latewood's relief: its slope across the rings (numerically, one ring step)
	float eps = 0.15 * g.rings.x;
	float l1 = end_grain_late(g, rr + eps, salt, keep);
	vec2 dir = r > 1e-5 ? d / r : vec2(0.0);
	s.slope = dir * (g.rough.z * (l1 - late) / eps) * keep;
	return s;
}
