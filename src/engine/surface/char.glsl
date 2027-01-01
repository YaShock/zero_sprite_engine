// Charred wood (2026-12-20, the campfire's sticks; 2026-12-23 redone to a burning log by day, the user's
// clip youtu.be/urTHtxFyxrw: "reddish-orangish at places", "other parts which are black and grey", "the cooler and
// less burned part of the logs will be the lower ones"): char cracked into small blocks ("alligator" char), its
// cracks black; pale grey ash on its outer side in patches, block by block; glowing red to orange where it is
// hottest, on the side facing the fire and in patches, up from the foot; brown wood not burnt through at the
// foot. The side facing the fire needs no fire: leaning together, the logs' undersides are their inner sides
// (n.y < 0). Solid (world space): on any tilted log. One search of the cells a pixel, only near;
// one random number a block. Needs surface.glsl and solid.glsl. Its numbers: a material's surface file (char.json;
// solid.odin packs them into the Char struct below).
//   cells   cells.x across, stretched cells.y times along world up (± heat.w in patches)
//   cracks  cells.z wide, sunk cells.w (shallow: steep ones mirrored the sky, white lines by day)
//   tone    char albedo tone.x (linear grey, tinted by wood.rgb's hue), ash tone.y on a share tone.z; wood
//           (wood.rgb) up to about tone.w m above the ground; patches wood.w across; cracks rough.z of their
//           block's albedo
//   rough   char rough.x (char has a faint sheen), ash and wood rough.y
//   glow    glow.rgb the hottest's radiance (linear), cooler darker and redder; on a share glow.w of the char;
//           from none at the ground to all of it heat.x m up; heat.y more of it on the inner side; a block's
//           crust glows heat.z of its cracks. A texture: no light of its own (the fire's light is one)
// Far away the detail fades out (surf_keep) into the blocks' mean, patch by patch.

struct Char {
	vec4 cells; // cell size (m), stretch along up, crack width (m), crack depth (m)
	vec4 tone;  // char albedo (linear), ash albedo (linear), ash share, the wood's height (m)
	vec4 wood;  // unburnt wood albedo (linear rgb), patch size (m)
	vec4 rough; // char roughness, ash/wood roughness, crack darkness (×), block crown (m)
	vec4 glow;  // the hottest's glow (linear radiance rgb), share of the char glowing
	vec4 heat;  // glow height (m), the inner side's more, the crust's glow (× the cracks'), stretch variation (±)
};

// The surface at p (world) with the shape's normal n and pixel footprint fp (m); nb the bumped
// normal, em its glow (radiance, linear)
Surface char_surface(Char c, vec3 p, vec3 n, float fp, out vec3 nb, out vec3 em) {
	float keep = surf_keep(c.cells.x, fp);
	// the patches, 0..1: two bent waves (a value noise's 8 random numbers cost more than all the rest far off)
	vec3 q = p * (2.6 / c.wood.w);
	float pz = 0.5 + 0.15 * (sin(dot(q, vec3(0.71, 0.33, -0.62)) + 1.4 * sin(dot(q, vec3(-0.41, 0.52, 0.93))))
	                      + sin(dot(q, vec3(-0.37, 0.58, 0.81)) + 1.4 * sin(dot(q, vec3(0.88, 0.47, 0.29)))));
	// the blocks, only where they can be seen (from ~2 m at 1440p their search is skipped)
	float r = 0.5, t = 1.0, t2 = 0.0, em_ = c.cells.x;
	vec3 g = vec3(0.0);
	if (keep > 0.0) {
		vec3 s = vec3(1.0, 1.0 / max(c.cells.y * (1.0 + c.heat.w * (2.0 * pz - 1.0)), 0.1), 1.0) / c.cells.x;
		vec3 cell, dir; float e;
		solid_cells(p * s + pz * 1.7, 0.75, cell, e, dir);
		float len = length(dir * s);
		g = dir * s / len; // e's direction in metres
		em_ = e / len; // the distance to the crack (m)
		r = mix(0.5, solid_rand(cell, 4.0), keep);
		t = clamp(em_ / (c.cells.z * (0.4 + 1.2 * r)), 0.0, 1.0); // (a block's own crack width: uneven)
		t2 = clamp(em_ * 3.0 / c.cells.x, 0.0, 1.0); // (the ash thickest on a block's middle)
	}
	float r2 = fract(r * 37.0);
	float crack = keep * (1.0 - t * t * (3.0 - 2.0 * t));
	float inner = clamp(0.4 - 1.3 * n.y, 0.0, 1.0); // the side facing the fire
	// black char, its ash (pale, a block more or less of it), the wood at the foot
	float ash = clamp((1.4 * pz + 0.35 * r - 1.35 + c.tone.z) * 2.5, 0.0, 1.0) * (1.0 - 0.6 * inner) * mix(1.0, 0.35 + 0.65 * t2, keep);
	float burnt = smoothstep(0.5, 1.0, p.y / max(c.tone.w, 1e-3) + 0.8 * (pz - 0.5) + 0.3 * (r - 0.5));
	crack *= 0.25 + 0.75 * burnt; // (wood barely cracked)
	vec3 hue = c.wood.rgb / max(max(c.wood.r, c.wood.g), 1e-4);
	vec3 a = mix(c.tone.x * mix(vec3(1.0), hue, 0.35), vec3(c.tone.y), ash);
	a = mix(c.wood.rgb, a, burnt) * (0.75 + 0.5 * r2);
	// the glow: h the heat (1 the hottest), its colour cooler to red then dark
	float hot = smoothstep(0.2, 1.0, p.y / max(c.heat.x, 1e-3)) * burnt * smoothstep(1.0 - c.glow.w, 1.3 - c.glow.w, 1.0 - pz + c.heat.y * inner + 0.25 * (r2 - 0.5) + 0.2 * crack); // (the cracks first)
	float h = hot * mix(c.heat.z * (0.5 + r) * (1.0 - 0.7 * ash), 1.0, crack);
	em = c.glow.rgb * vec3(h, h * h, h * h * h);
	Surface o;
	o.albedo = a * mix(1.0, c.rough.z, crack);
	o.roughness = mix(mix(c.rough.y, c.rough.x, burnt * (1.0 - ash)), 1.0, crack);
	o.slope = vec2(0.0);
	// height: -depth in the cracks, a crown over the block; its gradient along -g
	float dh = burnt * c.cells.w * 6.0 * t * (1.0 - t) / c.cells.z + c.rough.w * 2.0 / c.cells.x * (1.0 - clamp(em_ * 2.0 / c.cells.x, 0.0, 1.0));
	vec3 grad = -g * dh;
	nb = normalize(n - keep * (grad - n * dot(grad, n)));
	return o;
}
