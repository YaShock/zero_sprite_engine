// Setts: a paved surface of squarish stones laid in rows (a procedural surface of the shared
// library, 2026-12-11; the first one). GLSL, used by ZSE (appended to its prelude) and NME
// (Slang, after `import glsl;`), like src/engine/world/shade/shade.glsl. Its numbers are a scene material's
// "setts" block (setts.json; CPU side setts.odin packs them into the Setts struct below).
//
// The surface is flat geometry; the formula gives, at a point p of it (metres, in its own 2D
// frame), the albedo, the roughness and the height field's slope (a bump: the normal tilts, the
// surface stays where it is). Layers, each faded out once a pixel covers too much of it, so a far
// surface turns into its mean (base albedo, mean roughness, flat) instead of shimmering:
//   rows        rows of depth size.y, wandering (± rows.x, rows.y along); in each, setts of
//               length size.x ± jitter (random joints), each turned a little (± rows.z radians)
//   joints      width joint.x ± joint.y, rougher, their colour dirt_colour.rgb (linear; if its w
//               is 0: base × colour.z)
//   outline     each sett's outline wobbles (± wobble.x, wobble.y across): worn, chipped edges
//   edges       each sett's edges drop by joint.w over joint.z (± 40% around the sett: chips),
//               steeper towards the joint (power rows.w), and darker there (pits.z: dirt, occlusion)
//   pits        dents in the tops (pits.x deep, pits.y across)
//   dirt        the joints filled with dirt to dirt.x of the edge's drop, its top lumpy (± dirt.z
//               high, dirt.y across): it climbs the edges unevenly and spills over them in places;
//               its colour varies (± pebble.z), with pebbles in it (dirt.w across, pebble.x high,
//               pebble.y brighter) and a fine gravel (gravel.y high, gravel.x across, ± gravel.z)
//   undulation  each sett's top a little uneven (wobble.z high, wobble.w across)
//   crown, tilt each sett a little domed (shape.x) and tilted (shape.y, a slope)
//   colour      each sett's brightness (± colour.x) and warm/cool shift (± colour.y)
//   mottle      soft stains across the stones (± colour.w, detail.y across)
//   grain       a fine bump and speckle (shape.w high, detail.x across)
//   wear        the stones' tops smoother (rough.z) by rough.w
// shape.z (relief) scales every slope: 0 is flat, 1 as set.
//
// base is the stones' albedo, the dirt's is its own (dirt_colour); far away the surface fades to
// their mix by area (setts_mean in setts.odin gives the same for GI's ray hits and flat materials).

struct Setts {
	vec4 size;   // sett length along its row (m), row depth (m), length jitter (0..0.9 of a length), rows' angle (radians)
	vec4 joint;  // joint width (m), its jitter (m), edge rounding width (m), edge drop (m)
	vec4 shape;  // crown height (m), tilt (largest slope), relief (scales every slope), grain height (m)
	vec4 colour; // brightness ±, warm/cool ±, joint darkness (joint albedo = base × this), mottle ±
	vec4 rough;  // stone, joint, worn top roughness, wear (0..1)
	vec4 detail; // grain size (m), mottle size (m), corner rounding (0..1 of half the shorter side), 0
	vec4 wobble; // outline wobble (m), its size (m), the top's undulation height (m), its size (m)
	vec4 rows;   // row wander (m), its length (m), sett turn (radians), edge steepness (power, 1..4)
	vec4 pits;   // pit depth (m), pit size (m), edge darkness (albedo × this at the joint), 0
	vec4 gravel; // gravel size (m), gravel height (m), gravel speckle ±, 0
	vec4 dirt;   // fill (0..1 of the edge drop), lump size (m), lump height (m), pebble size (m)
	vec4 pebble; // pebble height (m), pebble brightness ±, dirt colour variation ±, 0
	vec4 dirt_colour; // the dirt's albedo (linear), w: 1 if given (else base × colour.z)
	vec4 far;    // seen from afar: the mean albedo (linear), the mean roughness (setts.odin's setts_pack)
};

#ifndef SURFACE_STRUCT // also in surface.glsl (2026-12-20)
#define SURFACE_STRUCT
struct Surface {
	vec3 albedo;     // linear
	float roughness;
	vec2 slope;      // the height's gradient in the surface's frame (dh/dx, dh/dy)
};
#endif

uint setts_hash(uint x) {
	x ^= x >> 16u;
	x *= 0x7feb352du;
	x ^= x >> 15u;
	x *= 0x846ca68bu;
	x ^= x >> 16u;
	return x;
}

// A random number in 0..1 for the integer pair (a, b) and a salt (which property it is)
float setts_rand(int a, int b, uint salt) {
	uint h = setts_hash(uint(a) * 0x9e3779b1u ^ uint(b) * 0x85ebca77u ^ salt * 0xc2b2ae3du);
	return float(h >> 8u) * (1.0 / 16777216.0);
}

// A random number in -1..1 at a lattice point c (whole numbers; a float hash, cheaper than
// setts_rand's for the noise's four corners: after Dave Hoskins' hash12)
float setts_lattice(vec2 c, float salt) {
	vec3 p3 = fract(vec3(c.xyx) * 0.1031 + salt * 0.3713);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z) * 2.0 - 1.0;
}

// The next random number in 0..1 from a sett's state h (an LCG step: cheap, enough for a
// handful of numbers after one setts_hash)
float setts_next(inout uint h) {
	h = h * 747796405u + 2891336453u;
	return float(h >> 8u) * (1.0 / 16777216.0);
}

// Value noise in -1..1 with its gradient: (value, d/dx, d/dy), per unit of p
vec3 setts_noise(vec2 p, uint salt) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec2 du = 6.0 * f * (1.0 - f);
	float sf = float(salt);
	float a = setts_lattice(i, sf);
	float b = setts_lattice(i + vec2(1.0, 0.0), sf);
	float c = setts_lattice(i + vec2(0.0, 1.0), sf);
	float d = setts_lattice(i + vec2(1.0, 1.0), sf);
	float k1 = b - a, k2 = c - a, k4 = a - b - c + d;
	return vec3(a + k1 * u.x + k2 * u.y + k4 * u.x * u.y, du * vec2(k1 + k4 * u.y, k2 + k4 * u.x));
}

// How much of a detail `size` across survives at a pixel footprint fp (metres): all of it while
// a pixel is under a quarter of it, none from half of it (it would alias)
float setts_keep(float size, float fp) {
	return 1.0 - smoothstep(0.25 * size, 0.5 * size, fp);
}

// The row's joint j: its position along the row
float setts_joint_at(Setts s, int row, int j) {
	return (float(j) + (setts_rand(row, j, 2u) - 0.5) * s.size.z) * s.size.x;
}

// The surface at p (metres, the surface's 2D frame), seen with a pixel footprint fp (metres),
// over a material of albedo base (linear)
Surface setts_surface(Setts s, vec2 p, float fp, vec3 base) {
	float L = s.size.x, D = s.size.y;
	Surface o;
	if (fp >= 0.5 * max(min(L, D), s.detail.y)) { // every layer faded: the mean
		o.albedo = s.far.rgb;
		o.roughness = s.far.w;
		o.slope = vec2(0.0);
		return o;
	}
	float ca = cos(s.size.w), sa = sin(s.size.w);
	vec2 q = vec2(ca * p.x + sa * p.y, -sa * p.x + ca * p.y); // along the rows, across them
	vec2 qw = q; // the rows wander: the pattern bent across them
	qw.y += s.rows.x * setts_noise(vec2(q.x / s.rows.y, 0.5), 15u).x;

	// which sett: the row, then the joints either side
	int row = int(floor(qw.y / D));
	float x = qw.x + setts_rand(row, 0, 1u) * L; // each row shifted
	int k = int(floor(x / L));
	float b0 = setts_joint_at(s, row, k), b1 = setts_joint_at(s, row, k + 1);
	if (x < b0) {
		k -= 1;
		b1 = b0;
		b0 = setts_joint_at(s, row, k);
	} else if (x >= b1) {
		k += 1;
		b0 = b1;
		b1 = setts_joint_at(s, row, k + 1);
	}
	uint h = setts_hash(uint(row) * 0x9e3779b1u ^ uint(k) * 0x85ebca77u ^ 0x27d4eb2fu); // the sett's own numbers
	float r1 = setts_next(h), r2 = setts_next(h), r3 = setts_next(h), r4 = setts_next(h);
	float r5 = setts_next(h), r6 = setts_next(h), r7 = setts_next(h), r8 = setts_next(h);

	// the sett's plan: a rounded rectangle, a little smaller than its cell (the joint), shifted
	// and turned; l is the point in the sett's own frame
	vec2 half_size = 0.5 * vec2(b1 - b0, D) - 0.5 * (s.joint.x + s.joint.y * vec2(r4, r5));
	half_size = max(half_size, vec2(0.25 * s.joint.x));
	vec2 centre = vec2(0.5 * (b0 + b1), (float(row) + 0.5) * D) + (vec2(r5, r6) - 0.5) * s.joint.y;
	float turn = (r7 - 0.5) * 2.0 * s.rows.z;
	float ct = 1.0 - 0.5 * turn * turn, st = turn; // a few degrees: cos and sin to second order
	vec2 l0 = vec2(x, qw.y) - centre;
	vec2 l = vec2(ct * l0.x + st * l0.y, -st * l0.x + ct * l0.y);
	float corner = s.detail.z * min(half_size.x, half_size.y);
	vec2 a = abs(l) - (half_size - corner);
	float d; // distance to the sett's outline, negative inside
	vec2 grad; // its gradient
	if (a.x > 0.0 && a.y > 0.0) {
		float m = length(a);
		d = m - corner;
		grad = a / m;
	} else if (a.x > a.y) {
		d = a.x - corner;
		grad = vec2(1.0, 0.0);
	} else {
		d = a.y - corner;
		grad = vec2(0.0, 1.0);
	}
	grad *= sign(l + 1e-9);
	// the outline's wobble: noise of the sett's own (offset by its number), so neighbours differ
	vec2 own = vec2(float(k) * 7.31, float(row) * 3.17);
	// fading: joints and edges, the setts themselves, pits, mottle, grain, gravel (a layer
	// faded out is skipped)
	float keep_edge = setts_keep(2.0 * s.joint.z + s.joint.x, fp);
	float wob = keep_edge > 0.0 ? setts_noise((l + own) / s.wobble.y, 13u).x : 0.0;
	d += s.wobble.x * wob;
	float keep_sett = setts_keep(min(L, D), fp);
	float keep_pits = setts_keep(s.pits.y, fp);
	float keep_mottle = setts_keep(s.detail.y, fp);
	float keep_grain = setts_keep(s.detail.x, fp);
	float keep_gravel = setts_keep(s.gravel.x, fp);

	// how much of the pixel is stone (the joint's edge smoothed over the footprint)
	float stone = clamp(0.5 - d / max(fp, 1e-5), 0.0, 1.0);

	// the sett's slopes, in its own frame: the edge's drop (its width varying around the sett:
	// chips), crown, tilt, undulation, pits
	vec2 ls = vec2(0.0);
	float R = max(s.joint.z * (1.0 - 0.4 * wob), 1e-5); // where the outline bulges, the edge is steeper
	float e = clamp(-d / R, 0.0, 1.0); // 0 at the edge, 1 on the top
	float P = max(s.rows.w, 1.0);
	float drop = pow(1.0 - e, P - 1.0); // the edge's profile: height -E (1-e)^P
	if (d < 0.0 && e < 1.0) ls -= keep_edge * s.joint.w * P * drop / R * grad; // down towards the joint
	vec2 tilt = (vec2(r2, r3) - 0.5) * 2.0 * s.shape.y;
	vec2 crown = -s.shape.x * 2.0 * l / (half_size * half_size);
	ls += keep_sett * (tilt + crown);
	float keep_und = setts_keep(s.wobble.w, fp);
	if (keep_und > 0.0) ls += keep_und * s.wobble.z * setts_noise((l + own) / s.wobble.w, 14u).yz / s.wobble.w;
	float pit = 0.0; // 0..1, the dents' depth
	if (keep_pits > 0.0) {
		vec2 lp = vec2(0.866 * l.x + 0.5 * l.y, -0.5 * l.x + 0.866 * l.y) + own; // turned off the sett's axes
		vec3 pn = setts_noise(lp / s.pits.y, 16u) + 0.5 * setts_noise(lp / (0.47 * s.pits.y), 19u) * vec3(1.0, vec2(1.0 / 0.47));
		float pt = clamp((pn.x - 0.55) / 0.4, 0.0, 1.0);
		pit = pt * pt * (3.0 - 2.0 * pt);
		vec2 pg = vec2(0.866 * pn.y - 0.5 * pn.z, 0.5 * pn.y + 0.866 * pn.z); // back to l's axes
		ls -= keep_pits * s.pits.x * (6.0 * pt * (1.0 - pt) / 0.4) * pg / s.pits.y;
	}

	// the dirt: where its lumpy top lies above the stone's edge, it covers the stone
	float drop_e = s.joint.w;
	float hs = d < 0.0 ? -drop_e * drop * (1.0 - e) : -2.0 * drop_e - 1.0; // the stone's height (the joint: far below)
	float keep_dirt = setts_keep(s.dirt.y, fp);
	vec3 dn = vec3(0.0); // its lumps (the cover needs them as long as the edges show)
	if (keep_edge > 0.0) dn = 1.2 * setts_noise(q / s.dirt.y, 20u);
	float hd = -drop_e * s.dirt.x + s.dirt.z * dn.x;
	float w = 0.0003 + fp * drop_e * P / R; // the cover's edge smoothed over the footprint
	float cover = smoothstep(-w, w, hd - hs);
	float bare = stone * (1.0 - cover); // how much of the pixel is bare stone
	float keep_pebble = setts_keep(s.dirt.w, fp);
	vec3 pb = keep_pebble > 0.0 ? setts_noise(q / s.dirt.w, 22u) : vec3(0.0);
	float bt = clamp((pb.x - 0.35) / 0.35, 0.0, 1.0);
	float pebble = bt * bt * (3.0 - 2.0 * bt);

	vec2 slope = bare * vec2(ct * ls.x - st * ls.y, st * ls.x + ct * ls.y); // to q's frame
	// grain everywhere; in the dirt its lumps, pebbles and gravel
	vec3 g1 = vec3(0.0);
	if (keep_grain > 0.0) {
		g1 = setts_noise(q / s.detail.x, 9u);
		vec3 g2 = setts_noise(q / (0.43 * s.detail.x), 10u);
		slope += keep_grain * s.shape.w * (g1.yz / s.detail.x + 0.5 * g2.yz / (0.43 * s.detail.x));
	}
	vec3 gv = keep_gravel > 0.0 ? setts_noise(q / s.gravel.x, 18u) : vec3(0.0);
	vec2 dirt_slope = keep_gravel * s.gravel.y * gv.yz / s.gravel.x + keep_dirt * s.dirt.z * dn.yz / s.dirt.y
		+ keep_pebble * s.pebble.x * (6.0 * bt * (1.0 - bt) / 0.35) * pb.yz / s.dirt.w;
	slope += (1.0 - bare) * dirt_slope;
	slope *= s.shape.z;

	// colour as factors of base, each about 1 on average: joint against stone, the edges'
	// dirt, the sett's own shade, pits, mottle, speckle, gravel
	float wear = s.rough.w * e * bare; // the tops wear more than the edges
	float area = (2.0 * half_size.x * 2.0 * half_size.y) / (L * D); // about how much is stone
	float band = min(1.0, (half_size.x + half_size.y) * s.joint.z / (half_size.x * half_size.y)); // the edges' share of it
	float dirt = mix(s.pits.z, 1.0, sqrt(e)); // darker towards the joint
	float dirt_mean = 1.0 - band * (1.0 - s.pits.z) * 0.33;
	area *= 1.0 - 0.5 * band * s.dirt.x; // less of it bare, the dirt up its edges
	vec3 j = s.dirt_colour.w > 0.5 ? s.dirt_colour.rgb / max(base, vec3(1e-4)) : vec3(s.colour.z); // the dirt against base
	vec3 mean = mix(j, vec3(1.0), area); // stone and dirt by area: what the far surface shows
	vec3 f_ground = j * (1.0 + keep_dirt * s.pebble.z * dn.x) * (1.0 + keep_pebble * s.pebble.y * pebble);
	vec3 f_joint = mix(mean, mix(f_ground, vec3(dirt / dirt_mean), bare), keep_edge);
	float shade = 1.0 + (r1 - 0.5) * 2.0 * s.colour.x;
	float warm = (r8 - 0.5) * 2.0 * s.colour.y;
	vec3 f_sett = mix(vec3(1.0), shade * vec3(1.0 + warm, 1.0, 1.0 - warm), keep_sett);
	float f_pit = 1.0 - keep_pits * bare * 0.15 * pit;
	vec3 m = keep_mottle > 0.0 ? setts_noise(q / s.detail.y, 12u) : vec3(0.0);
	float f_mottle = 1.0 + keep_mottle * s.colour.w * m.x;
	float f_speck = 1.0 + keep_grain * 0.5 * s.colour.x * g1.x;
	float f_gravel = 1.0 + (1.0 - bare) * keep_gravel * s.gravel.z * gv.x;

	o.albedo = base * f_joint * f_sett * f_pit * f_mottle * f_speck * f_gravel;
	float r_stone = mix(s.rough.x, s.rough.z, wear);
	float r_mean = mix(s.rough.y, mix(s.rough.x, s.rough.z, 0.5 * s.rough.w), area);
	o.roughness = mix(r_mean, mix(s.rough.y, r_stone, bare), keep_edge);
	o.slope = vec2(ca * slope.x - sa * slope.y, sa * slope.x + ca * slope.y); // back to p's frame
	return o;
}
