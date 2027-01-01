// Weathered basalt on a column or a broken piece of one (2026-12-24, the maze's rock): each stone's own
// tone, cooler and warmer patches, hairline cracks across it, its foot darker, a grain if asked for, its faces
// gently uneven and its edges worn round. Solid (cut from the block: p in the stone's prototype), so a
// crack runs on round an edge; the edges' wear needs the shape: the engine gives how far p is from
// its face's nearest edge and the way there. Needs surface.glsl and solid.glsl. Its numbers: a
// material's surface file (basalt.json; basalt.odin packs them); the albedo is the material's.

struct Basalt {
	vec4 tone;  // each stone's brightness ±, patches' ±, their size (m), warm/cool ±
	vec4 grain; // grain ±, its size (m), roughness, the edge's wear (brighter by)
	vec4 bump;  // unevenness: size (m), height (m); grain's height (m); the edges' radius (m)
	vec4 crack; // spacing (m), the share of rows with one, width (m), darkness (0..1)
	vec4 foot; // how much darker a column's foot is (damp, soiled), up to what height (m), 0, 0
	vec4 marks; // the unevenness' height to its width (under 1: bands across a column, its cooling's marks), streaks down it ±, their width (m), 0
};

// away: m to the face's nearest edge; to_edge: the way there in the face; turn_: half the angle between
// the two faces (radians)
Surface basalt_surface(Basalt b, vec3 base, vec3 p, vec3 n, vec3 right, vec3 up, vec3 middle, uint seed, float away, vec2 to_edge, float turn_, float fp) {
	uint h = seed;
	float r0 = surf_next(h), r1 = surf_next(h), r2 = surf_next(h);
	vec3 own = vec3(r0, r1, r2) * 37.0; // (each stone cut from elsewhere: no pattern runs on into the next)
	float patch_ = solid_noise(p / b.tone.z + own, 21.0) - 0.5;
	float streak = surf_noise(vec2(dot(p, right) / b.marks.z + 1.5 * patch_ + 0.25 * p.y, p.y * 0.5 + own.x), 24.0) * surf_keep(b.marks.z, fp) * (1.0 - abs(n.y));
	float keep = surf_keep(b.bump.x, fp), keep_fine = surf_keep(b.grain.y, fp);
	vec4 lumps = vec4(0.5, 0.0, 0.0, 0.0), fine = lumps;
	vec3 lump = vec3(1.0, 1.0 / b.marks.x, 1.0) / b.bump.x;
	keep = surf_keep(b.bump.x * b.marks.x, fp);
	// (its rows aslant and bent by the patches: straight ones looked woven)
	vec3 lp = p + vec3(0.0, 0.3 * (p.x - p.z) + 0.5 * patch_, 0.0);
	if (keep > 0.0) lumps = solid_noise_d(lp * lump + own, 22.0);
	if (keep_fine > 0.0 && b.grain.x + b.bump.z > 0.0) fine = solid_noise_d(p / b.grain.y, 23.0);
	vec3 grad = keep * b.bump.y * lump * lumps.yzw + keep_fine * b.bump.z / b.grain.y * fine.yzw;
	vec3 a = base * (1.0 + b.tone.x * (2.0 * r0 - 1.0)) * (1.0 + 2.0 * b.tone.y * patch_ + b.marks.y * streak + 0.2 * keep * (lumps.x - 0.5));
	a *= 1.0 + 2.0 * b.tone.w * patch_ * vec3(1.0, 0.1, -1.0);
	a *= 1.0 + 2.0 * b.grain.x * keep_fine * (fine.x - 0.5);
	Surface s;
	s.slope = vec2(dot(grad, right), dot(grad, up));
	s.roughness = b.grain.z;
	a *= 1.0 - b.foot.x * (1.0 - smoothstep(0.0, b.foot.y, p.y + 1.5 * patch_));
	// the cracks: rows across the stone, each aslant its own way, some without one, none all the way round
	if (b.crack.y > 0.0 && abs(n.y) < 0.8) {
		float wide = max(b.crack.z, fp), spacing = b.crack.x * (0.7 + 0.6 * r1);
		vec2 q = p.xz - middle.xz;
		float along = dot(q, vec2(0.8, 0.6));
		float row = floor(p.y / spacing + 0.5);
		float c0 = surf_lattice(vec2(row, float(seed & 1023u)), 31.0), c1 = surf_lattice(vec2(row, float(seed & 1023u)), 32.0);
		// (only within a crack's reach of it: its bends move it 24 mm at most)
		float near_ = p.y - (row + 0.3 * c0) * spacing - 0.12 * dot(q, vec2(c1, c0));
		if (c0 * 0.5 + 0.5 < b.crack.y && abs(near_) < wide + 0.0241) {
			float line = (row + 0.3 * c0) * spacing + 0.12 * dot(q, vec2(c1, c0)) + 0.02 * surf_noise(vec2(along * 7.0, row), 33.0) + 0.004 * surf_noise(vec2(along * 40.0, row), 34.0);
			float d = p.y - line;
			float on = c0 * 0.5 + 0.5 < b.crack.y ? smoothstep(-0.35, 0.0, surf_noise(vec2(along * 1.5 + 9.0 * c1, row), 35.0)) : 0.0;
			float dark = on * (1.0 - smoothstep(0.5 * wide, wide, abs(d))) * min(b.crack.z / wide, 1.0);
			a *= 1.0 - b.crack.w * dark;
		}
	}
	// the edge, worn round: the normal leans over it, and it is a little paler
	float lean = 1.0 - clamp(away / (b.bump.w * (0.92 + 0.16 * lumps.x)) /* (nearly even: a low light drew a wider one's ends as a wavy line) */, 0.0, 1.0);
	s.slope -= tan(turn_ * lean * 0.95) * to_edge;
	a *= 1.0 + b.grain.w * lean;
	s.albedo = max(a, vec3(0.0));
	return s;
}
