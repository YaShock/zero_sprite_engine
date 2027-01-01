// Goblin banners' cloth and signs (2026-12-24; the signs as ZSE's, rooms/banners.glsl, the user's choice of
// designs): dirty cloth, a crude painted sign, folds. Dear to work out, so it is painted once at the start
// into an image (NME: shaders/banner_paint.slang) and a pixel only reads that.
// p: across -1 .. 1, down from the top edge 0 .. 1.

float bn_h21(vec2 p) {p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y);}
float bn_vn(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(bn_h21(i), bn_h21(i + vec2(1, 0)), f.x), mix(bn_h21(i + vec2(0, 1)), bn_h21(i + 1.0), f.x), f.y);
}
float bn_fbm(vec2 p) {float s = 0.0, a = 0.5; for (int i = 0; i < 3; i++) {s += a * bn_vn(p); p = p * 2.03 + 7.1; a *= 0.5;} return s * 1.0714;} // (three octaves, scaled to the range four gave)
float bn_seg(vec2 p, vec2 a, vec2 b, float r) {vec2 pa = p - a, ba = b - a; float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0); return length(pa - ba * h) - r;}

// The emblem of variant k at banner point p (x across -1 .. 1, y down from the rod 0 .. 1): a
// distance (< 0 painted) and the paint's colour. In `a` the units are the preview's tile (round
// looks round): the banner is 0.54 of them wide, 0.78 tall
float bn_emblem(int k, vec2 p, out vec3 paint) {
	vec2 q = p - vec2(0.0, 0.42);
	q += 0.035 * (vec2(bn_fbm(p * 7.0), bn_fbm(p * 7.0 + 5.0)) - 0.5); // (daubed by hand)
	float d = 1e9;
	paint = vec3(0.0);
	if (k == 0) { // a red hand print, a drip under it, older blood round it
		paint = vec3(0.45, 0.06, 0.04);
		d = length(q * vec2(1.0, 1.15)) - 0.2;
		d = min(d, bn_seg(q, vec2(-0.17, -0.06), vec2(-0.33, -0.2), 0.055));
		for (int i = 0; i < 4; i++) {float x = -0.12 + 0.08 * float(i); d = min(d, bn_seg(q, vec2(x, -0.12), vec2(x * 1.3, -0.36 + 0.04 * abs(float(i) - 1.5)), 0.045));}
		d = min(d, bn_seg(q, vec2(0.05, 0.15), vec2(0.05, 0.36), 0.02));
		d = min(d, length(q - vec2(0.05, 0.37)) - 0.03);
		vec2 a = q * vec2(0.27, 0.78);
		float stain = length((a - vec2(-0.1, 0.14)) * vec2(1.0, 2.2)) - 0.05 - 0.025 * bn_fbm(a * 30.0);
		stain = min(stain, bn_seg(a, vec2(0.07, -0.2), vec2(0.15, -0.05), 0.012 + 0.01 * bn_fbm(a * 25.0)));
		stain = min(stain, length((a - vec2(0.11, 0.2)) * vec2(1.6, 1.0)) - 0.03 - 0.02 * bn_fbm(a * 30.0 + 4.0));
		for (int i = 0; i < 10; i++) {
			vec2 at = vec2(-0.2 + 0.4 * bn_h21(vec2(float(i), 1.0)), -0.25 + 0.5 * bn_h21(vec2(float(i), 2.0)));
			if (length(at) < 0.09) continue; // (not on the print itself)
			stain = min(stain, length(a - at) - (0.004 + 0.009 * bn_h21(vec2(float(i), 3.0))));
		}
		if (stain < d) paint = vec3(0.28, 0.05, 0.03);
		d = min(d, stain);
	} else if (k == 1) { // a child's skull: lopsided, a crooked jaw, odd eyes, uneven stick teeth
		paint = vec3(0.78, 0.74, 0.62);
		vec2 a = mat2(0.995, 0.1, -0.1, 0.995) * (q * vec2(0.27, 0.78));
		a += 0.022 * (vec2(bn_fbm(p * 3.0 + 2.0), bn_fbm(p * 3.0 + 8.0)) - 0.5);
		vec2 hc = a - vec2(0.0, -0.06);
		float ang = atan(hc.y, hc.x);
		float head = length(hc * vec2(1.0, 1.08)) - (0.19 + 0.02 * sin(3.0 * ang + 1.0) + 0.012 * sin(5.0 * ang + 2.0));
		vec2 jc = a - vec2(0.015, 0.17);
		jc.y += 0.12 * jc.x;
		d = min(head, max(abs(jc.x) - 0.12, abs(jc.y) - 0.07));
		float eyes = min(length(a - vec2(-0.085, -0.06)) - 0.062, length((a - vec2(0.09, -0.08)) * vec2(0.9, 1.1)) - 0.045);
		vec2 t = a - vec2(0.015, 0.05);
		float nose = max(abs(t.x) - 0.55 * (t.y + 0.036), abs(t.y) - 0.036);
		d = max(d, -min(eyes, nose));
		for (int i = 0; i < 4; i++) {float x = -0.07 + 0.045 * float(i) + 0.01 * bn_h21(vec2(float(i), 6.0)); d = max(d, -bn_seg(a, vec2(x, 0.13 + 0.03 * bn_h21(vec2(float(i), 7.0))), vec2(x + 0.01, 0.23), 0.008));}
	} else if (k == 2) { // a child's big black eye: a wobbly almond, a fat pupil, stick lashes, bleeding
		paint = vec3(0.04, 0.035, 0.03);
		vec2 a = q * vec2(0.27, 0.78);
		a += 0.02 * (vec2(bn_fbm(p * 3.0 + 1.0), bn_fbm(p * 3.0 + 6.0)) - 0.5);
		const float R = 0.237, C = 0.127;
		d = abs(max(length(a - vec2(0.0, C)) - R, length(a - vec2(0.0, -C)) - R)) - 0.013;
		d = min(d, length(a - vec2(0.025, 0.012)) - 0.058);
		for (int i = 0; i < 5; i++) {
			float x = -0.15 + 0.075 * float(i);
			vec2 o = vec2(x, C - sqrt(R * R - x * x));
			d = min(d, bn_seg(a, o, o + normalize(o - vec2(0.0, C)) * (0.04 + 0.015 * bn_h21(vec2(float(i), 9.0))), 0.008));
		}
		float blood = 1e9;
		for (int i = 0; i < 3; i++) {
			float x = -0.08 + 0.075 * float(i) + 0.02 * bn_h21(vec2(float(i), 4.0));
			float y = -C + sqrt(R * R - x * x), l = 0.08 + 0.1 * bn_h21(vec2(float(i), 3.0));
			blood = min(blood, bn_seg(a, vec2(x, y), vec2(x, y + l), 0.007));
			blood = min(blood, length(a - vec2(x, y + l + 0.004)) - 0.013);
		}
		if (blood < d) paint = vec3(0.45, 0.04, 0.03);
		d = min(d, blood);
	} else if (k == 3) { // three claw marks smeared in blood, drips running down
		paint = vec3(0.45, 0.03, 0.02) * (0.7 + 0.5 * bn_fbm(p * 6.0));
		vec2 a = q * vec2(0.27, 0.78);
		for (int i = 0; i < 3; i++) {
			float fi = float(i);
			vec2 s0 = vec2(-0.14 + 0.095 * fi, -0.22 + 0.025 * abs(fi - 1.0)), s1 = s0 + vec2(0.095, 0.34);
			vec2 pa = a - s0, ba = s1 - s0;
			float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
			float w = 0.026 * sqrt(sin(3.1416 * h)) * (0.7 + 0.6 * bn_fbm(vec2(h * 6.0, fi * 3.0))) + 0.002;
			d = min(d, length(pa - ba * h) - w);
			for (int j = 0; j < 2; j++) {
				vec2 o = mix(s0, s1, 0.45 + 0.35 * float(j) + 0.1 * bn_h21(vec2(fi, float(j))));
				float l = 0.04 + 0.12 * bn_h21(vec2(fi + 4.0, float(j) + 2.0));
				d = min(d, bn_seg(a, o, o + vec2(0.0, l), 0.005));
				d = min(d, length(a - o - vec2(0.0, l + 0.004)) - 0.01);
			}
		}
	} else { // a black grinning mouth full of yellow fangs, slit eyes
		paint = vec3(0.05, 0.03, 0.02);
		float outer = length(q - vec2(0.0, -0.2)) - 0.42, inner = length(q - vec2(0.0, -0.32)) - 0.42;
		d = max(max(outer, -inner), abs(q.x) - 0.34);
		float up = 1.0 - 2.0 * abs(fract(q.x * 7.0) - 0.5), low = 1.0 - 2.0 * abs(fract(q.x * 7.0 + 0.5) - 0.5);
		if (d < 0.0 && (inner < 0.09 * up || -outer < 0.07 * low)) paint = vec3(0.75, 0.62, 0.25);
		d = min(d, bn_seg(q, vec2(-0.26, -0.24), vec2(-0.08, -0.17), 0.035));
		d = min(d, bn_seg(q, vec2(0.26, -0.24), vec2(0.08, -0.17), 0.035));
	}
	return d;
}

// The cloth of sign k at p: its colour (the root of the linear one) and how its folds slope across (-0.5 .. 0.5)
vec4 banner_paint(int k, vec2 p) {
	float seed = 3.7 * float(k) + 1.3;
	vec3 base = k == 0 ? vec3(0.68, 0.64, 0.55) : k == 1 ? vec3(0.32, 0.4, 0.24) : k == 2 ? vec3(0.5, 0.47, 0.4)
	          : k == 3 ? vec3(0.36, 0.3, 0.26) : vec3(0.64, 0.28, 0.2); // (the red one lighter than ZSE's: by the moon red cloth is near black)
	if (k == 3) base *= 0.8 + 0.35 * bn_h21(vec2(floor((p.x + 1.0) * 1.5), floor(p.y * 3.0))); // (stitched patches)
	float hang = smoothstep(0.0, 0.12, p.y); // (pulled flat along the top)
	float a = p.x * 7.0 + 2.5 * bn_vn(vec2(p.y * 1.5, seed)) + seed, b = p.x * 19.0 + 4.0 * bn_vn(vec2(p.y * 2.5, seed + 9.0));
	float dirt = smoothstep(0.3, 1.0, p.y) * 0.5 + 0.35 * bn_fbm(p * 4.0 + seed) * smoothstep(0.6, 1.0, abs(p.x));
	vec3 c = mix(base, vec3(0.12, 0.09, 0.06), clamp(dirt, 0.0, 0.75));
	c *= 0.9 + 0.2 * bn_fbm(p * vec2(26.0, 40.0)); // (worn unevenly)
	vec3 paint;
	float d = bn_emblem(k, p, paint);
	if (d < 0.02) {
		float flaky = smoothstep(0.25, 0.55, bn_fbm(p * 14.0 + seed));
		c = mix(c, paint * (0.85 + 0.3 * bn_vn(p * 9.0)), smoothstep(0.012, -0.012, d) * mix(0.55, 0.95, flaky));
	}
	c *= mix(1.0, 0.92 + 0.08 * sin(a), hang); // (deep in a fold)
	return vec4(clamp(c, 0.0, 1.0), hang * (0.2 * cos(a) + 0.09 * cos(b)));
}
