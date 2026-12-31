// A painted knob: a shutter's (or a door's) iron knob on its back plate, drawn on the face itself
// (2026-12-20, pass 3: the user, "shutters are two solid rectangles with painted knobs"; it
// replaces House2's 16 handle shapes). Needs surface.glsl. Its numbers are a material's "knob"
// block (knob.json; knob.odin packs them into the Knob struct below).
//
// At a point q of the face (surf_face_frame: metres from its middle, half its half extents), over
// the face's own surface `under`:
//   place  the knob's middle at place.x of the half width (rightwards as seen from outside;
//          mirror -1 puts it on the left: a pair of shutters) and place.y of the half height
//   plate  a square back plate place.w across half (plate albedo, roughness), its rim darker
//          (shape.z); none when place.w is 0
//   knob   a round knob place.z across (radius), domed shape.x high (a bump), or a ring pull
//          place.z in outer radius when shape.y (its thickness) is above 0 (a round tube
//          shape.x proud), darker at its rim (shape.z)
// Fades to `under` once a pixel covers the plate.

struct Knob {
	vec4 place; // x (0..1 of the half width), y (0..1 of the half height), knob radius (m), plate half size (m)
	vec4 knob;  // knob albedo (linear), roughness
	vec4 plate; // plate albedo (linear), roughness
	vec4 shape; // dome height (m), ring thickness (m; 0: a solid knob), rim darkness (×), 0
};

Surface knob_surface(Knob k, vec2 q, vec2 half_size, Surface under, float mirror, float fp) {
	if (min(half_size.x, half_size.y) < 2.0 * max(k.place.z, k.place.w)) return under; // no room: a pane's or a shutter's edge
	vec2 c = vec2(k.place.x * mirror * half_size.x, k.place.y * half_size.y);
	vec2 d = q - c;
	float aa = max(fp, 1e-4);
	float keep = surf_keep(2.0 * max(k.place.w, k.place.z), fp);
	Surface s = under;
	float box = max(abs(d.x), abs(d.y));
	float on_plate = (1.0 - smoothstep(k.place.w - aa, k.place.w, box)) * keep;
	vec3 plate = k.plate.rgb * mix(1.0, k.shape.z, 1.0 - smoothstep(0.0, 0.004 + aa, k.place.w - box)); // its rim darker
	s.albedo = mix(s.albedo, plate, on_plate);
	s.roughness = mix(s.roughness, k.plate.a, on_plate);
	float r = length(d), R = k.place.z;
	float body = k.shape.y > 0.0 ? abs(r - (R - 0.5 * k.shape.y)) - 0.5 * k.shape.y : r - R; // <0 on the knob
	float on_knob = (1.0 - smoothstep(-aa, 0.0, body)) * keep;
	float rim = smoothstep(-0.35 * R, 0.0, body);
	s.albedo = mix(s.albedo, k.knob.rgb * mix(1.0, k.shape.z, rim), on_knob);
	s.roughness = mix(s.roughness, k.knob.a, on_knob);
	// its relief: a dome over the knob, or a round tube across the ring (shape.x high)
	float hw = k.shape.y > 0.0 ? 0.5 * k.shape.y : R;
	float t = clamp(k.shape.y > 0.0 ? (r - (R - hw)) / hw : r / R, -0.95, 0.95);
	vec2 dome = r > 1e-5 ? -k.shape.x * t / (hw * sqrt(1.0 - t * t)) * (d / r) : vec2(0.0);
	s.slope = mix(s.slope, dome, on_knob);
	return s;
}
