// Planks: boards laid side by side as one shape, drawn on its faces (2026-12-20, pass 3: the
// user's rule, "the smaller the object part and the more shapes it requires, the better candidate";
// House2's stair treads, two boards a step, and its balcony floor become one shape each). Needs
// surface.glsl. Its numbers are a material's "planks" block (planks.json; planks.odin packs them
// into the Planks struct below).
//
// In the shape's own frame (centre c, turn, half sizes size: Shape.center, .turn, .size) the
// boards run along its longest axis and lie side by side across its middle one; their count is the
// width over board.x, rounded, so each is as wide as the shape allows. At a point p (world) on a
// face with the outward normal n and the face frame right/up (surf_face_frame):
//   seams   board.y wide, albedo × board.z, sunk board.w (a bump), on every face but the outer
//           sides (those along the boards)
//   tone    each board its own shade (± tone.x), grain streaks along it tone.y strong, tone.z
//           across and tone.w long
//   rough   roughness rough.x, in the seams rough.y
//   chamfer heavy boards' edges bevelled rough.z wide, down by rough.w towards the seam (0: none;
//           2026-12-20, House2's doors)
//   frame   (frame.x > 0; 2026-12-20, House2's window frames: one box behind the glass) a frame's
//           members instead of boards side by side: on the face across the thin axis, the stiles
//           frame.x wide at the long sides, full length, their grain along them; the rails
//           between them at the ends, their grain across; inside, the member of the nearer edge;
//           a joint (the seam) where a rail meets a stile
// Each detail fades once a pixel covers too much of it (surf_keep).

struct Planks {
	vec4 board; // board width (m; the count is rounded from it), seam width (m), seam darkness (× albedo), seam depth (m)
	vec4 tone;  // per-board variation (0..1), grain contrast (0..1), grain width across (m), grain length (m)
	vec4 rough; // roughness, seam roughness, chamfer width (m), chamfer depth (m)
	vec4 frame; // a frame's member width (m; 0: boards side by side), 0, 0, 0
};

Surface planks_surface(Planks k, vec3 base, vec3 p, vec3 n, vec3 c, mat3 turn, vec3 size, vec3 right, vec3 up, uint seed, float fp) {
	vec3 d = p - c;
	vec3 l = vec3(dot(turn[0], d), dot(turn[1], d), dot(turn[2], d));
	// the axes by size: a along the boards, b across them, t through them
	int a = 0, b = 1, t = 2;
	if (size[b] > size[a]) { int x = a; a = b; b = x; }
	if (size[t] > size[a]) { int x = a; a = t; t = x; }
	if (size[t] > size[b]) { int x = b; b = t; t = x; }
	vec3 axis_b = turn[b];
	float hb = size[b];
	float count = max(1.0, floor(2.0 * hb / k.board.x + 0.5));
	float pw = 2.0 * hb / count;
	float s = (l[b] + hb) / pw;
	float idx = clamp(floor(s), 0.0, count - 1.0);
	float j = clamp(floor(s + 0.5), 1.0, max(count - 1.0, 1.0));
	float dist = count > 1.0 ? abs(s - j) * pw : 1e3;
	float side = abs(dot(n, axis_b)); // 1 on the outer sides: no seams there
	float aa = max(fp, 1e-4);
	float hw = 0.5 * k.board.y;
	float gs = sign(s - j); // the seam's side along axis_b
	vec3 axis_a = turn[a];
	float la = l[a], lb = l[b]; // along and across the grain
	if (k.frame.x > 0.0) {
		float w = k.frame.x;
		float da = size[a] - abs(l[a]), db = size[b] - abs(l[b]);
		bool rail = (da < w && db > w) || (da >= w && db >= w && da < db);
		idx = rail ? 2.0 + step(0.0, l[a]) : step(0.0, l[b]);
		dist = da < w ? abs(db - w) : 1e3;
		gs = (db > w ? 1.0 : -1.0) * (l[b] > 0.0 ? -1.0 : 1.0);
		side = 1.0 - abs(dot(n, turn[t])); // the joints on the front and back only
		if (rail) { axis_a = turn[b]; la = l[b]; lb = l[a]; }
	}
	float keep_seam = surf_keep(k.board.y * 3.0, fp) * (1.0 - smoothstep(0.5, 0.8, side));
	float seam = (1.0 - smoothstep(hw - 0.5 * aa, hw + 0.5 * aa, dist)) * keep_seam;
	uint h = surf_hash(seed ^ (uint(idx) * 0x9e3779b1u) ^ 0x68e31da4u);
	float tone = 1.0 + k.tone.x * (surf_next(h) * 2.0 - 1.0);
	float salt = surf_next(h) * 61.0;
	float along_end = abs(dot(n, axis_a)); // the boards' ends: grain is end grain there, not streaks
	float keep_grain = surf_keep(k.tone.z * 2.0, fp) * (1.0 - smoothstep(0.5, 0.8, along_end));
	float streak = surf_noise(vec2(la / k.tone.w, (lb + l[t]) / k.tone.z), salt)
	             + 0.5 * surf_noise(vec2(la / (0.3 * k.tone.w), (lb + l[t]) / (0.4 * k.tone.z)), salt + 5.0);
	Surface o;
	o.albedo = base * tone * (1.0 + k.tone.y * 0.6 * streak * keep_grain) * mix(1.0, k.board.z, seam);
	o.roughness = mix(k.rough.x, k.rough.y, seam);
	// the seam's walls: the height falls by board.w over its half width, towards the seam
	float wall = 1.0 - smoothstep(hw, hw + aa, dist);
	vec3 g = axis_b * (gs * k.board.w / max(hw, 1e-4) * wall * keep_seam);
	if (k.rough.z > 0.0) { // the chamfers: from the seam's lip up to the board's face
		float on = smoothstep(hw - aa, hw, dist) * (1.0 - smoothstep(hw + k.rough.z, hw + k.rough.z + aa, dist));
		g += axis_b * (gs * k.rough.w / k.rough.z * on * surf_keep(k.rough.z * 2.0, fp) * (1.0 - smoothstep(0.5, 0.8, side)));
	}
	o.slope = vec2(dot(g, right), dot(g, up));
	return o;
}
