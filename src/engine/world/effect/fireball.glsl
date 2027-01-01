// A thrown fireball (2026-12-24, the user: "the old, ultra-cheap fire ball shader"): ZSE's, copied from its
// rooms/fire.glsl (fireball_color). No marching: where a ray passes closest to the ball's middle gives the fire's
// thickness along it (a sphere's chord) and a point on the slice facing the eye; the fire is noise there (its
// outline, its tail's tongues) and on its front (the churning detail). Its colours are ZSE's light by temperature,
// without the roll-off it had there (past white the fires' own look takes over: AgX's share, then the display's top)
// and drawn to the colour of NME's flames (FB_REDDEN: its dark orange is then their soot's, 1 : 0.2 : 0.005).
// Read by NME's Slang (after `import glsl;`); world/flying_fires.odin packs it.

struct Fireball {
	vec4 tail; // xyz the way its tail streams (unit; behind it in flight), w its length (ball radii)
	vec4 look; // x its clock (s), y its size now (1: its radius), z its heat now (1: usual), w the light the display shows as white (radiance) x its brightness
	vec4 body; // x radius (m), y noise octaves (2 .. 4, by its size on the screen)
	vec4 heat; // x how much cooler than ZSE's, y how strongly its temperature varies (ZSE's: 2.4), z the least temperature its colours are taken at, cubed (the dark parts lifted, the hot ones as they were)
};

#define FB_REDDEN 1.7

float fb_hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float fb_noise(vec3 x) {
	vec3 i = floor(x), f = fract(x);
	vec3 u = f * f * (3.0 - 2.0 * f);
	float a = fb_hash(i), b = fb_hash(i + vec3(1, 0, 0)), c = fb_hash(i + vec3(0, 1, 0)), d = fb_hash(i + vec3(1, 1, 0));
	float e = fb_hash(i + vec3(0, 0, 1)), f1 = fb_hash(i + vec3(1, 0, 1)), g = fb_hash(i + vec3(0, 1, 1)), h = fb_hash(i + vec3(1, 1, 1));
	return mix(mix(mix(a, b, u.x), mix(c, d, u.x), u.y), mix(mix(e, f1, u.x), mix(g, h, u.x), u.y), u.z);
}

float fb_fbm(vec3 p, int octaves) {
	float sum = 0.0, amp = 0.5, norm = 0.0;
	for (int i = 0; i < octaves; i++) {
		sum += amp * fb_noise(p);
		norm += amp;
		p = (vec3(0.6, -0.8, 0.0) * p.x + vec3(0.48, 0.36, 0.8) * p.y + vec3(-0.64, -0.48, 0.6) * p.z) * 2.03 + vec3(1.7, 9.2, 3.1); // (turned, so the lattice doesn't show)
		amp *= 0.5;
	}
	return sum / norm;
}

// Its colour at temperature t (dark red, orange, yellow, nearly white) and how strongly it glows
vec3 fb_heat(float t) {
	vec3 c = vec3(1.0, 0.24, 0.03) * (2.2 * t) + vec3(0.0, 0.5, 0.08) * (2.2 * t * t * t) + vec3(0.05, 0.2, 0.55) * (1.6 * pow(t, 8.0));
	return c.r * pow(c / max(c.r, 1e-6), vec3(FB_REDDEN)) * (0.05 + 5.0 * t * t); // (red is always its greatest)
}

// The ball seen along ro + rd·x (ro from its middle), up to tmax: its light, and the share of what is behind let through
vec4 fb_seen(Fireball f, vec3 ro, vec3 rd, float tmax) {
	const vec4 NOTHING = vec4(0.0, 0.0, 0.0, 1.0);
	float r = f.body.x, b = dot(ro, rd);
	if (-b - 0.5 * r <= 0.05 || -b - 0.5 * r > tmax) return NOTHING; // behind the eye, or something (its middle, a little towards the eye: not cut through where it touches)
	vec3 mid = (ro - b * rd) / r; // where the ray passes closest, in ball radii
	float d = length(mid);
	// the tail as seen: its direction across the view and its length there, the same for the whole ball
	vec3 to = -normalize(ro);
	vec3 tp = f.tail.xyz - dot(f.tail.xyz, to) * to;
	float tl = length(tp);
	vec3 tdir = tl > 1e-4 ? tp / tl : vec3(0.0);
	float tail_len = max(f.tail.w * tl, 1e-3);
	float a = dot(mid, tdir), across = length(mid - a * tdir);
	float along = clamp(a / tail_len, 0.0, 1.0); // 0 at the ball, 1 at the tip
	float seen = smoothstep(0.08, 0.3, tl); // nearly end-on it would lie over the ball and cool it: it fades out,
	float head_on = 1.0 - tl; // and its flames lick out round the ball instead
	float tail_width = a > 0.0 ? 0.9 * pow(1.0 - along, 0.75) * seen * f.look.y : 0.0;
	if (d > (1.17 + 0.28 * head_on) * f.look.y && !(a > 0.0 && a < tail_len && across < 1.5 * tail_width + 0.05)) return NOTHING;
	int octaves = int(f.body.y);
	vec3 flow = -f.tail.xyz * 2.2 * f.look.x;
	vec3 streak = tdir * max(a, 0.0) * 1.3; // noise stretched along the tail
	// the outline: a ragged ball, the tail frayed into tongues where the noise is low
	float n = fb_fbm(mid * 2.3 - streak + flow, max(2, octaves - 1));
	float edge = (0.92 + 0.45 * (n - 0.5) + head_on * 0.55 * max(n - 0.42, 0.0)) * f.look.y;
	float ball_chord = sqrt(max(edge * edge - d * d, 0.0));
	float tail_edge = tail_width * (0.55 + 0.9 * n) * smoothstep(0.2, 0.55, n + 0.25 * (1.0 - along));
	float tail_chord = sqrt(max(tail_edge * tail_edge - across * across, 0.0));
	float half_chord = max(ball_chord, tail_chord), inside = max(edge - d, tail_edge - across);
	if (inside <= 0.0) return NOTHING;
	// the churning detail on its front, folded by the outline's noise
	vec3 front = mid - rd * half_chord;
	float n2 = fb_fbm(front * 2.6 - 1.2 * streak + 1.2 * flow + 1.6 * n, octaves);
	float cooling = a > 0.0 ? along * along * seen : 0.0;
	float temp = clamp(0.22 + f.heat.y * (n2 - 0.44) + 0.45 * half_chord - 0.5 * cooling + 0.35 * (f.look.z - 1.0) - f.heat.x, 0.0, 1.0);
	float alpha = 1.0 - exp(-2.0 * half_chord * (0.7 + 0.6 * n2) * (4.2 - 3.0 * temp));
	alpha *= smoothstep(0.0, 0.1, inside); // a soft outline
	alpha *= mix(1.0, 0.3 + 0.7 * smoothstep(0.05, 0.4, temp), a > 0.0 ? along * seen : 0.0); // (its cool end: smoke, not soot)
	return vec4(alpha * f.look.w * fb_heat(pow(temp * temp * temp + f.heat.z, 1.0 / 3.0)), 1.0 - alpha);
}
