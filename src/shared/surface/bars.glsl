// Window bars painted on the glass: a window's mullions and transoms as part of its pane (2026-12-20,
// pass 3: House2's ground-floor windows' middle bars, a shape each, go into their panes). Needs
// surface.glsl. Its numbers are a material's "bars" block (bars.json; bars.odin packs them into the
// Bars struct below).
//
// On a face (surf_face_frame: q from its middle, half its half extents) of the glass (`glass`, the
// pane's own surface): grid.x upright bars evenly across, grid.y level bars evenly up, each grid.z
// wide (all moved by grid.w of the half size), in the bar material's albedo (`bar`, linear), darker by look.y at their edges, rounded
// look.z proud (a bump), roughness look.x. Nothing on faces too small for a bar (a pane's edges).

struct Bars {
	vec4 grid; // upright bars, level bars, bar width (m), offset (0..1 of the half size, rightwards and upwards)
	vec4 look; // bar roughness, edge darkness (×), relief (m), 0
};

// The nearest bar either way at q: its signed distance (negative to the left / below)
void bars_near(Bars b, vec2 q, vec2 half_size, out float dx, out float dy) {
	dx = 1e3; dy = 1e3;
	if (b.grid.x > 0.5) {
		float step_ = 2.0 * half_size.x / (b.grid.x + 1.0);
		float i = clamp(floor((q.x + half_size.x) / step_ + 0.5), 1.0, b.grid.x);
		dx = q.x - (-half_size.x + i * step_ + b.grid.w * half_size.x);
	}
	if (b.grid.y > 0.5) {
		float step_ = 2.0 * half_size.y / (b.grid.y + 1.0);
		float i = clamp(floor((q.y + half_size.y) / step_ + 0.5), 1.0, b.grid.y);
		dy = q.y - (-half_size.y + i * step_ + b.grid.w * half_size.y);
	}
}

// The bars' share of the pixel at q (0..1): what a pane's light does not get through
float bars_cover(Bars b, vec2 q, vec2 half_size, float fp) {
	float w = b.grid.z;
	if (min(half_size.x, half_size.y) < 2.0 * w) return 0.0;
	float aa = max(fp, 1e-4), dx, dy, hw = 0.5 * w;
	bars_near(b, q, half_size, dx, dy);
	return (1.0 - smoothstep(hw - 0.5 * aa, hw + 0.5 * aa, min(abs(dx), abs(dy)))) * surf_keep(w, fp);
}

Surface bars_surface(Bars b, vec2 q, vec2 half_size, Surface glass, vec3 bar, float fp) {
	float w = b.grid.z;
	if (min(half_size.x, half_size.y) < 2.0 * w) return glass;
	float aa = max(fp, 1e-4);
	float dx, dy;
	bars_near(b, q, half_size, dx, dy);
	float hw = 0.5 * w;
	float keep = surf_keep(w, fp);
	float on_x = (1.0 - smoothstep(hw - 0.5 * aa, hw + 0.5 * aa, abs(dx))) * keep;
	float on_y = (1.0 - smoothstep(hw - 0.5 * aa, hw + 0.5 * aa, abs(dy))) * keep;
	float on = max(on_x, on_y);
	float t = on_x >= on_y ? dx / hw : dy / hw; // -1..1 across the bar
	float edge = smoothstep(0.6, 1.0, abs(t));
	Surface s = glass;
	s.albedo = mix(glass.albedo, bar * mix(1.0, b.look.y, edge), on);
	s.roughness = mix(glass.roughness, b.look.x, on);
	// a round bar: height look.z × sqrt(1 - t²), its slope across
	float tc = clamp(t, -0.95, 0.95);
	float dh = -b.look.z * tc / (hw * sqrt(1.0 - tc * tc));
	vec2 g = on_x >= on_y ? vec2(dh, 0.0) : vec2(0.0, dh);
	s.slope = mix(glass.slope, g, on);
	return s;
}
