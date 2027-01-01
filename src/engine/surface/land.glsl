// The large ground's surface (2026-12-27; nme/LARGE_TERRAIN.md, 4.5): grass, earth, rock and snow by rule, from how steep the land is, how
// high, and whether it lies in a hollow (damp) or on a rise (dry). GLSL as surface.glsl's, which it needs. Its numbers: land.json
// (land.odin packs them into the struct below).
// Four sizes of patches are worked out once and serve all four: they shift where one goes over into another, vary the brightness, and give the
// bumps. A patch smaller than about two pixels fades out to its mean, and the edges between materials widen by as much as the patches had moved them:
// from afar each has the same share of the ground as close by.

struct Land_Surface {
	vec4 lush;  // damp grass's albedo (linear), its roughness
	vec4 dry;   // dry grass's, its bumps' height (m)
	vec4 earth; // its albedo, its bumps' height
	vec4 rock;  // its albedo, its bumps' height
	vec4 snow;  // its albedo, its bumps' height
	vec4 near;  // the finest patches, seen only close by: size (m), brightness +-, their bumps' height against the others' (x); how much steeper ground holds snow a km higher up
	vec4 steep; // the slope (rise over run) where grass gives way to earth, earth to rock, how soft the edges are, how far patches move them
	vec4 high;  // where snow begins (m), over how many m, the slope that sheds it, how far patches move the line (m)
	vec4 damp;  // m of hollow that make it damp, the damp that turns grass to earth (0..1, over 1: never), how much lower snow lies in hollows (m a m), how much higher it begins on slopes (m a unit of slope)
	vec4 size;  // the patches (m), the largest first
	vec4 vary;  // brightness +-: each size's
	vec4 beds;  // rock's layers: thickness (m), brightness +-, how far they wander (m), how dark its creases
};

// Gradient noise, about -1..1, and its slope a unit (round forms: noise from values alone gives squares once an edge cuts it)
vec2 land_way(uint h) {
	h = surf_hash(h);
	return vec2(float(h & 0xffffu), float(h >> 16u)) * (1.0 / 32767.5) - 1.0;
}
vec3 land_noise(vec2 p, uint salt) {
	vec2 i = floor(p), f = p - i;
	uvec2 k = uvec2(ivec2(i));
	uint r0 = k.x * 0x9e3779b1u + salt, r1 = r0 + 0x9e3779b1u, c0 = k.y * 0x85ebca77u, c1 = c0 + 0x85ebca77u;
	vec2 ga = land_way(r0 ^ c0), gb = land_way(r1 ^ c0), gc = land_way(r0 ^ c1), gd = land_way(r1 ^ c1);
	float a = dot(ga, f), b = dot(gb, f - vec2(1.0, 0.0)), c = dot(gc, f - vec2(0.0, 1.0)), d = dot(gd, f - vec2(1.0, 1.0));
	vec2 u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
	float m = a - b - c + d;
	return 1.6 * vec3(a + (b - a) * u.x + (c - a) * u.y + m * u.x * u.y,
	                  ga + u.x * (gb - ga) + u.y * (gc - ga) + u.x * u.y * (ga - gb - gc + gd) + du * (vec2(b - a, c - a) + m * u.yx));
}

// p: the place (y: above the sea); rise: the land's slope there at a few metres' scale, hollow: m below its surroundings; fp: a pixel's width there (m)
// kind: the grass's share of what lies there, how damp it is (0..1), its brightness against the mean (+-)
Surface land_surface_of(Land_Surface s, vec3 p, vec2 rise, float hollow, float fp, out vec3 kind) {
	float slope = length(rise);
	vec4 n = vec4(0.0), keep;
	vec2 g2 = vec2(0.0), g3 = vec2(0.0);
	vec2 q = vec2(0.8 * p.x - 0.6 * p.z, 0.6 * p.x + 0.8 * p.z);
	for (int k = 0; k < 4; k++) {
		keep[k] = surf_keep(s.size[k], fp);
		if (keep[k] <= 0.0) continue;
		vec3 v = land_noise((k == 1 || k == 3 ? q : p.xz) / s.size[k], uint(k) * 977u);
		n[k] = v.x * keep[k];
		if (k == 2) g2 = v.yz * (keep[k] / s.size[k]);
		if (k == 3) g3 = vec2(0.8 * v.y + 0.6 * v.z, 0.8 * v.z - 0.6 * v.y) * (keep[k] / s.size[k]); // (turned back)
	}
	float fine = 0.0, kf = surf_keep(s.near.x, fp);
	if (kf > 0.0) { // tufts, clods, chips
		vec3 v = land_noise((q + p.zx * 0.31) / s.near.x, 4885u);
		fine = v.x * kf;
		g3 += vec2(0.8 * v.y + 0.91 * v.z, 0.8 * v.z - 0.29 * v.y) * (kf * s.near.z / s.near.x);
	}
	const vec4 SHARE = vec4(0.3, 0.27, 0.23, 0.2);
	float patch_ = dot(n, SHARE) + 0.12 * fine, lost = 0.62 * sqrt(dot((vec4(1.0) - keep * keep) * SHARE, SHARE) + 0.0144 * (1.0 - kf * kf)); // the faded ones' spread, as a soft edge's half width
	float wet = clamp(hollow / s.damp.x, -1.0, 1.0);
	// the materials' shares
	float edge = length(vec2(s.steep.z, s.steep.w * lost)), x = slope + s.steep.w * patch_;
	float soft = length(vec2(0.25, lost));
	float earth = max(smoothstep(s.steep.x - edge, s.steep.x + edge, x), smoothstep(s.damp.y - soft, s.damp.y + soft, wet + patch_));
	float rock = smoothstep(s.steep.y - edge, s.steep.y + edge, x);
	float over_ = length(vec2(s.high.y, s.high.w * lost));
	float snow = smoothstep(s.high.x - over_, s.high.x + over_, p.y + s.high.w * patch_ + s.damp.z * hollow - s.damp.w * slope) * (1.0 - smoothstep(s.high.z - edge, s.high.z + edge, x - s.near.w * 0.001 * max(p.y - s.high.x, 0.0)));
	earth *= 1.0 - rock;
	float grass = 1.0 - earth - rock, bare = 1.0 - snow;
	// their colour
	float dark = 0.0; // rock's: layers one over the other, their edges ledges, and creases where the two smaller patches cross their middle
	vec2 ledge = vec2(0.0), crease = vec2(0.0);
	if (rock * bare > 0.0) {
		vec3 bed = land_noise(vec2((p.y + s.beds.z * n.y) / s.beds.x, 0.02 * p.x), 3907u) * surf_keep(s.beds.x, fp * max(slope, 0.1));
		vec2 c = vec2(1.0) - min(abs(n.zw) * 3.0 / max(keep.zw, vec2(0.001)), vec2(1.0)); // 1 in a crease
		dark = s.beds.y * bed.x - s.beds.w * dot((c * c - 0.31) * keep.zw, vec2(0.6, 0.4)); // (0.31: their mean)
		ledge = rise * (s.rock.w * 4.0 / s.beds.x * bed.y);
		crease = g2 * (4.0 * sign(n.z)) + g3 * sign(n.w);
	}
	kind = vec3(grass * bare, clamp(0.5 + 0.5 * wet + 0.9 * patch_, 0.0, 1.0), dot(n, s.vary));
	vec3 a = mix(s.dry.rgb, s.lush.rgb, kind.y) * grass + s.earth.rgb * earth + s.rock.rgb * (rock * (1.0 + dark));
	a = a * (bare * max(1.0 + dot(n, s.vary) + s.near.y * fine, 0.0)) + s.snow.rgb * snow;
	Surface o;
	o.albedo = a;
	o.roughness = s.lush.w;
	o.slope = (bare * (grass * s.dry.w + earth * s.earth.w) + snow * s.snow.w) * g3 + (bare * rock) * (s.rock.w * crease + ledge);
	return o;
}
Surface land_surface(Land_Surface s, vec3 p, vec2 rise, float hollow, float fp) {
	vec3 kind;
	return land_surface_of(s, p, rise, hollow, fp, kind);
}
