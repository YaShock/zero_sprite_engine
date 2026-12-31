// Pavement variant B (2026-12-25, approved by the user): longer worn stones (about 29 x 17 cm) in wandering rows, joints
// full of dirt, for other streets and places; the town's square keeps variant A, setts.glsl. Under half of A's cost: 3 noises
// a pixel, not about 10; big cells cut by chance into about four stones, no search of neighbours.
// It uses A's block and helpers (setts.glsl: Setts, setts_noise, setts_rand, setts_hash, setts_next, setts_joint_at,
// setts_keep): include it after setts.glsl. Its numbers: setts_b.json. Not hooked up in NME yet: a scene cannot ask for it
// until the ground's shading picks between the two. sett_length and row_depth are a cell's, two stones each way, so the
// mean colour from afar (setts.odin, setts_area) must be taken with half of each.
Surface setts_b_surface(Setts s, vec2 p, float fp, vec3 base) {
	float L = s.size.x, D = s.size.y;
	Surface o;
	if (fp >= 0.3 * D) {
		o.albedo = s.far.rgb;
		o.roughness = s.far.w;
		o.slope = vec2(0.0);
		return o;
	}
	float ca = cos(s.size.w), sa = sin(s.size.w);
	vec2 q = vec2(ca * p.x + sa * p.y, -sa * p.x + ca * p.y);
	vec3 far_ = setts_noise(q / s.rows.y, 15u); // the ground's bends: rows and joints wander, patches lighter and darker
	vec2 w = q + s.rows.x * vec2(0.6 * far_.y, far_.x);

	// the cell, then its stones: split across, then along
	int row = int(floor(w.y / D));
	float x = w.x + setts_rand(row, 0, 1u) * L;
	int k = int(floor(x / L));
	float b0 = setts_joint_at(s, row, k), b1 = setts_joint_at(s, row, k + 1);
	if (x < b0) { k -= 1; b1 = b0; b0 = setts_joint_at(s, row, k); }
	else if (x >= b1) { k += 1; b0 = b1; b1 = setts_joint_at(s, row, k + 1); }
	uint h = setts_hash(uint(row) * 0x9e3779b1u ^ uint(k) * 0x85ebca77u ^ 0x27d4eb2fu);
	vec2 lo = vec2(b0, float(row) * D), hi = vec2(b1, lo.y + D), at = vec2(x, w.y);
	float lean = setts_next(h) - 0.5; // a cell's stones lean alike: their joints stay open
	float part = 0.43 + 0.14 * setts_next(h);
	float cut = lo.y + D * part + 0.06 * (x - 0.5 * (b0 + b1)) * (2.0 * setts_next(h) - 1.0); // two rows, their line a little askew
	if (at.y < cut) hi.y = cut; else { lo.y = cut; part = 1.0 - part; h ^= 0x5bd1e995u; }
	float len = b1 - b0, depth = D * part; // (the same all over the stone, so its cell's count is too)
	float n = clamp(floor(len / (depth * (1.5 + 0.4 * setts_next(h))) + 0.5), 1.0, 3.0); // stones along: by how long they would be
	if (n > 1.5) {
		float u = (at.x - lo.x) / len * n, shift = 0.3 * setts_next(h) - 0.15;
		float c1 = 1.0 + shift, c2 = 2.0 - shift; // (n 3: two cuts; n 2: one)
		if (u < c1) hi.x = lo.x + len * c1 / n;
		else if (n < 2.5 || u < c2) { float a = lo.x; lo.x = a + len * c1 / n; if (n > 2.5) hi.x = a + len * c2 / n; h ^= 0x3c6ef372u; }
		else { lo.x += len * c2 / n; h ^= 0x78dde6e4u; }
	}
	h = setts_hash(h);
	float r1 = setts_next(h), r2 = setts_next(h), r3 = setts_next(h), r4 = setts_next(h), r5 = setts_next(h), r6 = setts_next(h);

	// its outline: a rounded box, its sides askew
	vec2 half_ = 0.5 * (hi - lo) - 0.5 * (s.joint.x + s.joint.y * vec2(r4, r5));
	vec2 l = at - 0.5 * (lo + hi);
	l.x += l.y * lean * 1.6 * s.rows.z;
	l.y += l.x * (r3 - 0.5) * s.rows.z;
	float small_ = min(half_.x, half_.y), corner = small_ * s.detail.z * (0.6 + 0.8 * r6);
	vec2 a = abs(l) - (half_ - corner);
	vec2 m = max(a, vec2(0.0));
	float len_m = length(m);
	float d = (len_m > 0.0 ? len_m : max(a.x, a.y)) - corner;
	float keep = setts_keep(0.34 * D, fp), bump = setts_keep(0.16 * D, fp), keep_sett = setts_keep(0.6 * D, fp), keep_fine = setts_keep(s.detail.x, fp);
	vec3 u1 = bump > 0.0 ? setts_noise((q + 7.0 * vec2(r1, r2)) / s.wobble.y, 13u) : vec3(0.0); // lumps: outline, top and stains
	vec3 u2 = keep_fine > 0.0 ? setts_noise(mat2(0.8, -0.6, 0.6, 0.8) * (q + 3.0 * vec2(r3, r1)) / s.detail.x, 9u) : vec3(0.0); // the skin, and the grit in the joints; turned off the rows, each stone its own
	u2.yz = u2.yz * mat2(0.8, -0.6, 0.6, 0.8); // (back)
	d += s.wobble.x * u1.x;

	float stone = clamp(0.5 - d / max(fp, 1e-5), 0.0, 1.0);
	float R = min(s.joint.z, 0.95 * small_);
	vec2 fa = clamp(1.0 - (half_ - abs(l)) / R, 0.0, 1.0); // (each way by itself: no ridge where two sides meet)
	fa *= fa;
	float f2 = min(fa.x + fa.y, 1.0), e = 1.0 - f2; // (steep at the joint, flat on the top)
	vec2 slope = -(bump * 3.0 * s.joint.w / R) * fa * sign(l); // worn round towards the joint
	slope += bump * ((vec2(r2, r3) - 0.5) * 2.0 * s.shape.y - s.shape.x * 2.0 * l / (half_ * half_));
	slope += bump * s.wobble.z / s.wobble.y * u1.yz;
	slope *= stone;
	float pt = clamp((u2.x - 0.48) * 4.0, 0.0, 1.0), pit = pt * pt * (3.0 - 2.0 * pt) * stone * e; // dents: the skin's highest, turned in
	slope += keep_fine * (mix(s.gravel.y, s.shape.w, stone) - s.pits.x * 24.0 * pt * (1.0 - pt) * stone * e) / s.detail.x * u2.yz;
	slope *= s.shape.z;

	vec3 j = s.dirt_colour.w > 0.5 ? s.dirt_colour.rgb / max(base, vec3(1e-4)) : vec3(s.colour.z);
	float edge = mix(s.pits.z, 1.0, e);
	float shade = 1.0 + keep_sett * (r1 - 0.5) * 2.0 * s.colour.x;
	float warm = keep_sett * (r6 - 0.5) * 2.0 * s.colour.y;
	vec3 top = 1.065 * edge * shade * vec3(1.0 + warm, 1.0, 1.0 - warm) * (1.0 + keep * s.colour.w * u1.x);
	vec3 col = mix(j * (1.0 + s.gravel.z * (keep_fine * u2.x + 0.8 * keep * u1.x)), top * (1.0 - 0.15 * keep_fine * pit), stone);
	col *= 1.0 + 0.12 * far_.x;
	vec3 mean = s.far.rgb / max(base, vec3(1e-4));
	o.albedo = base * mix(mean * shade * (1.0 + 0.12 * far_.x), col, keep);
	o.roughness = mix(s.far.w, mix(s.rough.y, mix(s.rough.x, s.rough.z, s.rough.w * e), stone), keep);
	o.slope = vec2(ca * slope.x - sa * slope.y, sa * slope.x + ca * slope.y);
	return o;
}
