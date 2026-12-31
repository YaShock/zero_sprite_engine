// Field stones (2026-12-20, the campfire's ring; the user: "irregular, yet rounded and elongated
// boulders", as the reference video's): the stone's lumps (two sizes) bumping its normal, its
// tone varied in patches, a fine speckle, darker low down where it sits in the dirt. Solid (world
// space): on any shape. Needs surface.glsl and solid.glsl. Its numbers: a material's surface file
// (rock.json; rock.odin packs them into the Rock struct below); the albedo is the material's.
//   bump   lumps bump.x across, bump.y high; fine ones bump.z across, bump.w high
//   tone   brightness ± tone.x and warm/cool ± tone.y in patches bump.x across; speckle ± tone.z, tone.w across
//   dirt   below rough.y (m above the ground) darker to rough.z (×) at the ground
// Far away the detail fades out (surf_keep).

struct Rock {
	vec4 bump;  // lump size (m), lump height (m), fine size (m), fine height (m)
	vec4 tone;  // brightness ±, warm/cool ±, speckle ±, speckle size (m)
	vec4 rough; // roughness, dirt height (m), dirt darkness (×), 0
};

Surface rock_surface(Rock r, vec3 p, vec3 n, float fp, vec3 base, out vec3 nb) {
	float keep = surf_keep(r.bump.z, fp), keep2 = surf_keep(r.tone.w, fp);
	// the lumps' height and its gradient: two octaves, each one noise call with its own gradient
	vec4 n1 = solid_noise_d(p / r.bump.x, 11.0), n2 = solid_noise_d(p / r.bump.z, 12.0);
	vec3 grad = r.bump.y / r.bump.x * n1.yzw + keep * r.bump.w / r.bump.z * n2.yzw;
	nb = normalize(n - grad + n * dot(grad, n));
	float pt = n1.x - 0.5, pw = solid_noise(p / r.bump.x, 14.0) - 0.5; // (the brightness follows the lumps)
	float sp = (solid_noise(p / r.tone.w, 15.0) - 0.5) * keep2;
	vec3 a = base * (1.0 + 2.0 * r.tone.x * pt + 2.0 * r.tone.z * sp) * (1.0 + 2.0 * r.tone.y * pw * vec3(1.0, 0.0, -1.0));
	a *= mix(r.rough.z, 1.0, clamp(p.y / max(r.rough.y, 1e-3), 0.0, 1.0));
	Surface o;
	o.albedo = max(a, vec3(0.0));
	o.roughness = r.rough.x;
	o.slope = vec2(0.0);
	return o;
}
