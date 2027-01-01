// The face surfaces (kinds 11..19 of material.odin's surface_kind: end_grain, knob, planks, bars,
// glass, stones, limewash, shingles, setts) on a convex shape's face, chosen by a material's kind:
// one dispatch for the 3D world (src/engine/world/shaders/lib/faces.slang, Slang after `import glsl;`)
// and the engine's looks (vfx.library_surface, src/engine/vfx/glsl/library.glsl). GLSL that both
// take, like the surfaces themselves. Moved here from the world's lib/faces.slang (2026-12-31,
// step 5 of "Merging NME", docs/3D_TRANSITION.md).
//
// The includer defines SURFACE_BLOCK(i), the material's vec4 number i (the world: its materials
// buffer; a look: its param array), and includes surface.glsl, setts.glsl and the face surfaces
// before this file. A material's blocks, from so (material.odin's surface_blocks):
//   [so]      kind, the kind of the surface under it (0: none), mirror (-1: a knob on the left), 0
//   [so + 1]  the colour under it (linear rgb: a knob's planks, the bars' wood), the glass's haze
//   [so + 2]  the surface's own blocks (face_blocks of them), then those of the surface under it

uint face_blocks(int kind) {
	if (kind == 11) return 6u; // end grain
	if (kind == 12) return 4u; // knob
	if (kind == 13) return 4u; // planks
	if (kind == 14) return 2u; // bars
	if (kind == 15) return 5u; // glass
	if (kind == 16) return 7u; // stones
	return 4u;                 // limewash, shingles
}

Planks face_planks(uint k) {
	Planks g;
	g.board = SURFACE_BLOCK(k); g.tone = SURFACE_BLOCK(k + 1u); g.rough = SURFACE_BLOCK(k + 2u); g.frame = SURFACE_BLOCK(k + 3u);
	return g;
}

Glass face_glass(uint k) {
	Glass g;
	g.tint = SURFACE_BLOCK(k); g.quarry = SURFACE_BLOCK(k + 1u); g.relief = SURFACE_BLOCK(k + 2u); g.look = SURFACE_BLOCK(k + 3u); g.lead = SURFACE_BLOCK(k + 4u);
	return g;
}

Setts face_setts(uint k) {
	Setts g;
	g.size = SURFACE_BLOCK(k); g.joint = SURFACE_BLOCK(k + 1u); g.shape = SURFACE_BLOCK(k + 2u); g.colour = SURFACE_BLOCK(k + 3u); g.rough = SURFACE_BLOCK(k + 4u);
	g.detail = SURFACE_BLOCK(k + 5u); g.wobble = SURFACE_BLOCK(k + 6u); g.rows = SURFACE_BLOCK(k + 7u); g.pits = SURFACE_BLOCK(k + 8u); g.gravel = SURFACE_BLOCK(k + 9u);
	g.dirt = SURFACE_BLOCK(k + 10u); g.pebble = SURFACE_BLOCK(k + 11u); g.dirt_colour = SURFACE_BLOCK(k + 12u); g.far = SURFACE_BLOCK(k + 13u);
	return g;
}

// The surface of kind `kind` (with the surface of kind uk under it) at p on the face with normal
// n of the shape (centre c, axes turn: turn[i] its axis i, half sizes size), the material's blocks
// from so; base its colour (linear); sun and view towards them (the shape's frame); fp the pixel's
// footprint (m); seed the shape's own (surf_seed). Gives the face's frame (right, up: the slope's
// axes), how much the relief shades the sun (stones, shingles) and what a glass lets through (0
// elsewhere). A look passes the kinds as constants, so only that surface is compiled in.
Surface face_surface_of(int kind, int uk, uint so, vec3 base, vec3 p, vec3 n, vec3 c, mat3 turn, vec3 size, vec3 sun, vec3 view, float fp, uint seed,
                        out vec3 right, out vec3 up, out float sun_shade, out vec3 through) {
	vec4 h = SURFACE_BLOCK(so);
	vec3 und = SURFACE_BLOCK(so + 1u).rgb;
	uint k = so + 2u, ku = k + face_blocks(kind);
	vec2 q, hs;
	surf_face_frame(p, n, c, turn, size, q, hs, right, up);
	sun_shade = 1.0;
	through = vec3(0.0);
	Surface s; s.albedo = base; s.roughness = 0.8; s.slope = vec2(0.0, 0.0);
	if (kind == 11) {
		EndGrain g; g.rings = SURFACE_BLOCK(k); g.pith = SURFACE_BLOCK(k + 1u); g.wobble = SURFACE_BLOCK(k + 2u); g.checks = SURFACE_BLOCK(k + 3u); g.edge = SURFACE_BLOCK(k + 4u); g.rough = SURFACE_BLOCK(k + 5u);
		s = end_grain_surface(g, base, q, hs, seed, fp);
	} else if (kind == 12) {
		Knob g; g.place = SURFACE_BLOCK(k); g.knob = SURFACE_BLOCK(k + 1u); g.plate = SURFACE_BLOCK(k + 2u); g.shape = SURFACE_BLOCK(k + 3u);
		Surface u; u.albedo = und; u.roughness = 0.8; u.slope = vec2(0.0, 0.0);
		if (uk == 13) u = planks_surface(face_planks(ku), und, p, n, c, turn, size, right, up, seed, fp);
		s = knob_surface(g, q, hs, u, h.z, fp);
	} else if (kind == 13) {
		s = planks_surface(face_planks(k), base, p, n, c, turn, size, right, up, seed, fp);
	} else if (kind == 14) {
		Bars g; g.grid = SURFACE_BLOCK(k); g.look = SURFACE_BLOCK(k + 1u);
		Surface u; u.albedo = base; u.roughness = 0.1; u.slope = vec2(0.0, 0.0);
		if (uk == 15) { float solid; u = glass_surface(face_glass(ku), q, hs, seed, fp, through, solid); through *= 1.0 - bars_cover(g, q, hs, fp); }
		s = bars_surface(g, q, hs, u, und, fp);
	} else if (kind == 15) {
		float solid;
		s = glass_surface(face_glass(k), q, hs, seed, fp, through, solid);
	} else if (kind == 16) {
		Stones g; g.course = SURFACE_BLOCK(k); g.joint = SURFACE_BLOCK(k + 1u); g.relief = SURFACE_BLOCK(k + 2u); g.tone = SURFACE_BLOCK(k + 3u); g.mortar = SURFACE_BLOCK(k + 4u); g.rough = SURFACE_BLOCK(k + 5u); g.unwrap = SURFACE_BLOCK(k + 6u);
		vec3 sf = vec3(dot(sun, right), dot(sun, up), dot(sun, n));
		float ss;
		s = stones_surface(g, base, vec2(stones_x(g, p, n), dot(p, up)), sf, fp, ss);
		sun_shade = ss;
	} else if (kind == 17) {
		Limewash g; g.mottle = SURFACE_BLOCK(k); g.brush = SURFACE_BLOCK(k + 1u); g.thin = SURFACE_BLOCK(k + 2u); g.relief = SURFACE_BLOCK(k + 3u);
		s = limewash_surface(g, base, vec2(dot(p, right), dot(p, up)), fp);
	} else if (kind == 18) {
		Shingles g; g.rows = SURFACE_BLOCK(k); g.relief = SURFACE_BLOCK(k + 1u); g.tone = SURFACE_BLOCK(k + 2u); g.rough = SURFACE_BLOCK(k + 3u);
		vec3 vf = vec3(dot(view, right), dot(view, up), dot(view, n)), sf = vec3(dot(sun, right), dot(sun, up), dot(sun, n));
		float ss;
		s = shingles_surface(g, base, q, n.y, vf, sf, seed, fp, ss);
		sun_shade = ss;
	} else if (kind == 19) { // E6: the paving's setts on any face
		s = setts_surface(face_setts(k), vec2(dot(p, right), dot(p, up)), fp, und);
	}
	return s;
}

// The same, with the kinds read from the material's first block (the world's materials)
Surface face_surface(uint so, vec3 base, vec3 p, vec3 n, vec3 c, mat3 turn, vec3 size, vec3 sun, vec3 view, float fp, uint seed,
                     out vec3 right, out vec3 up, out float sun_shade, out vec3 through) {
	vec4 h = SURFACE_BLOCK(so);
	return face_surface_of(int(h.x + 0.5), int(h.y + 0.5), so, base, p, n, c, turn, size, sun, view, fp, seed, right, up, sun_shade, through);
}
