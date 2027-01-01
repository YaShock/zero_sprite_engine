// The shading model shared by ZSE and NME (moved here from ZSE's prelude.glsl and courtyard.glsl
// on 2026-12-11), in GLSL: ZSE appends it to its prelude, NME's Slang includes it after
// `import glsl;`. The includer defines, before it, pbr_sh_coef(sh, k): the sky light's
// spherical-harmonic coefficient k (0..8, rgb) of the set numbered sh.

// The shared shading model (since 2026-12-08, first used by the courtyard): Godot 4.6's, so a
// scene set up with its values looks the same in both engines. Colours are linear (albedo from
// sRGB with srgb_to_linear), a light's radiance is colour × energy × π as Godot stores it, and
// pbr_display turns the result into the value shown. Sources: Godot 4.6.1
// scene_forward_lights_inc.glsl (light_compute: Burley diffuse, GGX), scene_forward_clustered.glsl
// (f0, ambient and reflections from the sky's radiance), effects/tonemap.glsl.

vec3 srgb_to_linear(vec3 c) {
	return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThan(c, vec3(0.04045)));
}

vec3 linear_to_srgb(vec3 c) {
	return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, 12.92 * c, lessThan(c, vec3(0.0031308)));
}

float pbr_schlick(float u) {
	float m = 1.0 - u;
	float m2 = m * m;
	return m2 * m2 * m;
}

// Reflectance straight on: `specular` (Godot's metallic_specular, 0.5 = 4%) for dielectrics, the
// albedo for metals
vec3 pbr_f0(vec3 albedo, float metallic, float specular) {
	return mix(vec3(0.16 * specular * specular), albedo, metallic);
}

// How much light Cycles' Principled diffuse (IOR 1.5) sends towards the eye against a plain matte
// (Lambert) surface's, seen at NdotV, whatever the light's slant: the specular layer takes its
// share first (0.96 straight on, down to 0.62 at a grazing view when smooth). Fitted (rms
// 0.0035, at most 0.021) to Cycles under light from every direction alike, roughness 0.3-1
// (../courtyard/reference/cycles_furnace.py, cycles_furnace.json). Until 2026-12-10 Burley's
// albedo, fitted to Mitsuba: up to 40% more at a slant (the town's shade 10% too bright).
float pbr_diffuse_albedo(float NdotV, float roughness) {
	float m = 1.0 - clamp(NdotV, 0.0, 1.0);
	float r = roughness;
	return 0.9568 - (0.9147 - 1.8003 * r + 0.9343 * r * r) * pow(m, 3.7102 - 1.6483 * r);
}

// How much of the light from every direction alike Cycles' Principled specular (IOR 1.5, 4%
// straight on) sends towards the eye at NdotV, same fit (rms 0.003; its GGX keeps the light
// scattered more than once, which Karis' split-sum fit leaves out: a third of it on rough
// surfaces at a slant)
float pbr_specular_albedo(float NdotV, float roughness) {
	float m = 1.0 - clamp(NdotV, 0.0, 1.0);
	float r = roughness;
	return 0.0338 + 0.038 * r - 0.058 * r * r + (0.8099 - 1.6824 * r + 0.945 * r * r) * pow(m, 2.842 + 0.3722 * r);
}

// One light on a surface: diffuse (times albedo) plus GGX specular (times spec_amount, the
// light's specular), both times N·L. The diffuse is Cycles' Principled BSDF's (Blender is the
// judge since 2026-12-10): plain matte times pbr_diffuse_albedo at the viewing slant, the
// light's slant aside (measured: ../courtyard/reference/cycles_furnace.py; Burley's, until
// then, sent up to 42% more light from surfaces lit at a slant); `light` is its radiance reaching the point (after
// shadows). N, V (to the eye) and L (to the light) are unit vectors.
vec3 pbr_direct(vec3 N, vec3 V, vec3 L, vec3 light, float spec_amount, vec3 albedo, float roughness, float metallic, float specular) {
	float cNdotL = max(dot(N, L), 0.0);
	if (cNdotL <= 0.0) return vec3(0.0);
	float cNdotV = max(dot(N, V), 1e-4);
	vec3 H = normalize(V + L);
	float cLdotH = clamp(dot(L, H), 0.0, 1.0);
	float cNdotH = clamp(dot(N, H), 0.0, 1.0);
	float diffuse = 0.31830989 * pbr_diffuse_albedo(cNdotV, roughness) * cNdotL;
	vec3 f0 = pbr_f0(albedo, metallic, specular);
	float alpha = roughness * roughness;
	float a = cNdotH * alpha;
	float k = alpha / (1.0 - cNdotH * cNdotH + a * a);
	float D = k * k * 0.31830989;
	// Smith's height-correlated masking exactly, over 4 N·L N·V (Godot's approximation of it,
	// with Schlick's Fresnel, left the sun's reflection 10-27% under Cycles'; these match it)
	float a2 = alpha * alpha;
	float lv = sqrt(1.0 + a2 * (1.0 - cNdotV * cNdotV) / (cNdotV * cNdotV));
	float ll = sqrt(1.0 + a2 * (1.0 - cNdotL * cNdotL) / (cNdotL * cNdotL));
	float G = 0.5 / ((lv + ll) * cNdotL * cNdotV);
	float f90 = clamp(dot(f0, vec3(50.0 * 0.33)), metallic, 1.0);
	// dielectrics: the exact Fresnel of the refractive index giving f0 (1.5 at 4%); metals: Schlick's
	float s0 = sqrt(0.16) * specular;
	float eta = (1.0 + s0) / max(1.0 - s0, 1e-4);
	float g = sqrt(max(eta * eta - 1.0 + cLdotH * cLdotH, 0.0));
	float fa = (g - cLdotH) / max(g + cLdotH, 1e-6), fb = (cLdotH * (g + cLdotH) - 1.0) / (cLdotH * (g - cLdotH) + 1.0);
	float fd = 0.5 * fa * fa * (1.0 + fb * fb);
	vec3 F = mix(vec3(fd), f0 + (f90 - f0) * pbr_schlick(cLdotH), metallic);
	vec3 spec = roughness > 0.0 ? cNdotL * D * F * G * spec_amount : vec3(0.0);
	return light * (diffuse * albedo * (1.0 - metallic) + spec);
}

// The sky's light as 9 spherical-harmonic coefficients (rgb, from slot sh on) already convolved
// with the cosine and divided by π: the radiance averaged over the hemisphere around n, weighted
// by the cosine. That is what Godot's ambient reads from its roughest radiance level.
vec3 pbr_sh(vec3 n, int sh) {
	vec3 c = pbr_sh_coef(sh, 0) * 0.282095;
	c += pbr_sh_coef(sh, 1) * (0.488603 * n.y) + pbr_sh_coef(sh, 2) * (0.488603 * n.z) + pbr_sh_coef(sh, 3) * (0.488603 * n.x);
	c += pbr_sh_coef(sh, 4) * (1.092548 * n.x * n.y) + pbr_sh_coef(sh, 5) * (1.092548 * n.y * n.z);
	c += pbr_sh_coef(sh, 6) * (0.315392 * (3.0 * n.z * n.z - 1.0)) + pbr_sh_coef(sh, 7) * (1.092548 * n.x * n.z);
	c += pbr_sh_coef(sh, 8) * (0.546274 * (n.x * n.x - n.y * n.y));
	return max(c, vec3(0.0));
}

// The sky's light on a surface: diffuse ambient (albedo × the averaged sky × Cycles' diffuse
// albedo at that slant, pbr_diffuse_albedo) plus its rough
// reflection (the sky towards the reflected ray, bent to the normal by roughness², weighted by
// Karis' split-sum fit). Reflections are read from the same coefficients, right only for rough
// surfaces. `light` is the diffuse light reaching the surface in pbr_sh's form (the sky's,
// or global illumination's, times any ambient occlusion); the reflection is dimmed by how
// bright that light is (Godot's specular occlusion, scene_forward_clustered.glsl) and by how
// much of the open sky's light arrives.
vec3 pbr_ambient_light(vec3 N, vec3 V, int sh, vec3 light, vec3 albedo, float roughness, float metallic, float specular) {
	vec3 sky = light;
	vec3 diffuse = albedo * (1.0 - metallic) * sky * pbr_diffuse_albedo(dot(N, V), roughness);
	float occlusion = min(dot(sky, vec3(0.3, 0.59, 0.11)) * 8.0, 1.0);
	occlusion = max(min((1.0 - roughness) * metallic * occlusion * 10.0, 1.0), occlusion);
	vec3 ref = normalize(mix(reflect(-V, N), N, roughness * roughness));
	float horizon = min(1.0 + dot(ref, N), 1.0);
	float NdotV = clamp(dot(N, V), 1e-4, 1.0);
	const vec4 c0 = vec4(-1.0, -0.0275, -0.572, 0.022);
	const vec4 c1 = vec4(1.0, 0.0425, 1.04, -0.04);
	vec4 r = roughness * c0 + c1;
	float a004 = min(r.x * r.x, exp2(-9.28 * NdotV)) * r.x + r.y;
	vec2 ab = vec2(-1.04, 1.04) * a004 + r.zw;
	vec3 f0 = pbr_f0(albedo, metallic, specular);
	float f90 = clamp(50.0 * f0.g, metallic, 1.0);
	// dielectrics as Cycles' (pbr_specular_albedo, scaled by their reflectance against 4%),
	// metals by Karis' fit
	vec3 karis = f0 * ab.x + f90 * ab.y;
	vec3 cycles = f0 / 0.04 * pbr_specular_albedo(NdotV, roughness);
	vec3 spec = pbr_sh(ref, sh) * horizon * horizon * mix(cycles, karis, metallic);
	// the sky reflected only as far as it is seen: the light reaching the surface against the
	// open sky's (since 2026-12-09; GI's walls and corners hide sky, which it reflected anyway:
	// 4-8% of the courtyard's shade, half of it too much)
	const vec3 lum = vec3(0.2126, 0.7152, 0.0722);
	float seen = clamp(dot(sky, lum) / max(dot(pbr_sh(N, sh), lum), 1e-4), 0.0, 1.0);
	return diffuse + spec * occlusion * seen;
}

// The same lit by the sky, ao (ambient occlusion, 0..1) scaling its light
vec3 pbr_ambient(vec3 N, vec3 V, int sh, vec3 albedo, float roughness, float metallic, float specular, float ao) {
	return pbr_ambient_light(N, V, sh, pbr_sh(N, sh) * ao, albedo, roughness, metallic, specular);
}

vec3 pbr_ambient(vec3 N, vec3 V, int sh, vec3 albedo, float roughness, float metallic, float specular) {
	return pbr_ambient(N, V, sh, albedo, roughness, metallic, specular, 1.0);
}

// Godot's Filmic tone curve (white 1)
vec3 pbr_filmic(vec3 c) {
	const float A = 0.22 * 4.0;
	const float B = 0.30 * 2.0;
	const float C = 0.10;
	const float D = 0.20;
	const float E = 0.01;
	const float F = 0.30;
	vec3 t = ((c * (A * c + C * B) + D * E) / (c * (A * c + B) + D * F)) - E / F;
	const float w = ((1.0 * (A * 1.0 + C * B) + D * E) / (1.0 * (A * 1.0 + B) + D * F)) - E / F;
	return t / w;
}

// The value shown for linear radiance c: times exposure, tone mapped (mode 0 linear, 2 Godot's
// Filmic; Godot's Reinhard at its default white 1 is linear too), clamped, as sRGB
vec3 pbr_display(vec3 c, float exposure, float mode) {
	c = max(c * exposure, vec3(0.0));
	if (mode > 1.5) {
		c = pbr_filmic(c);
	}
	return linear_to_srgb(clamp(c, 0.0, 1.0));
}

// Godot's procedural sky along d (linear radiance): sky top to horizon (top.w: the inverse sky
// curve), ground bottom to horizon below (ground_bottom.w: the inverse ground curve), and the
// sun's halo (sun.xyz towards the sun, sun.w the cosine of its disc; halo.rgb the sun's colour ×
// energy, halo.w the cosine of the halo's edge, horizon.w the inverse sun curve)
vec3 godot_sky(vec3 d, vec4 top, vec4 horizon, vec4 ground_bottom, vec4 ground_horizon, vec4 sun, vec4 halo) {
	float v = clamp(d.y, -1.0, 1.0);
	vec3 sky = mix(top.rgb, horizon.rgb, clamp(pow(1.0 - v, top.w), 0.0, 1.0));
	float s = dot(sun.xyz, d);
	if (s > sun.w) {
		sky = halo.rgb;
	} else if (s > halo.w) {
		float c2 = (sun.w - s) / (sun.w - halo.w);
		sky = mix(sky, halo.rgb, clamp(pow(1.0 - c2, horizon.w), 0.0, 1.0));
	}
	vec3 ground = mix(ground_bottom.rgb, ground_horizon.rgb, clamp(pow(1.0 + v, ground_bottom.w), 0.0, 1.0));
	return v >= 0.0 ? sky : ground;
}
