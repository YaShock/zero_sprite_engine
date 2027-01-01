// Haze and mist (2026-12-22, the user: "distant houses fade into the air, with mist lying low over the
// street in the morning or at night"): two layers of air that thin out with height, each exp(-y / its
// height), their optical depth along a ray in closed form (no march, one frame only: nothing lags).
// GLSL, read by NME through Slang's glsl module (world/fog.odin packs the values).
//   haze   a deep, thin layer: takes the colour of the sky at the horizon behind it, never brighter than
//          the light that reaches the haze lets it be (fog_air_light)
//   mist   a shallow, dense one: lit by the sky all round and by the sun or moon, brighter towards it
// They add no light (2026-12-22, the user: the haze "multiplies light, instead of absorbing it
// partially"): what they take from the sun is gone from the surfaces (world/fog.odin for the haze,
// fog_sun for the mist), a part of it absorbed.
// Near the eye NME works the same air out in a grid (nme/shaders/fog_grid.slang): the sun's rays and the
// houses' shadows in it, the fires' and lamps' glow. The closed form goes on past it, with only
// the share of the whole town's mist that is in the sun.

// The constants are worked out once a change of light, on the CPU (world/fog.odin): per pixel only what
// the ray changes.

struct Fog {
	vec4 haze;     // extinction at the ground (1/m; 0: none), 1 / the layer's height (1/m), the share it scatters on (the rest absorbed), what the mist takes of a lamp's or fire's light (1/m at the ground)
	vec4 mist;     // extinction, 1 / height, the sunlight it takes from the ground (an optical depth along the sun's way), 0
	vec4 haze_air; // the haze's own light, luminance: the sky's part, the sun's or moon's part, 1 + g^2, 2 g (fog_phase)
	vec4 mist_key; // rgb: the mist's own light from the sun or moon; w: 1 + g^2
	vec4 mist_sky; // rgb: the mist's own light from the sky and the ground; w: 2 g
	vec4 mist_open; // rgb: mist_key's where the sun or moon does reach (the near grid finds where itself)
	vec4 grid;     // the near grid (nme/shaders/fog_grid.slang): how far out (m; 0: none), its light's store, how soon the moon's disc is seen to dim (what comes through at half: small, it is far past white), the mist's light a unit of a lamp's irradiance (fog_phase's)
};

// The near grid's cells: FOG_NX x FOG_NY over the view, FOG_NZ out to grid.x metres, each a little longer
// than the one before it
#define FOG_NX 128u
#define FOG_NY 72u
#define FOG_NZ 32u
#define FOG_STRETCH 53.598150 // e^4 - 1
float fog_slice_far(Fog f, float k) { return f.grid.x * (exp(4.0 * k / float(FOG_NZ)) - 1.0) / FOG_STRETCH; }
float fog_slice_of(Fog f, float t) { return log(1.0 + t / f.grid.x * FOG_STRETCH) * float(FOG_NZ) / 4.0; }
// Where a ray from height y climbing dy a metre meets the ground
float fog_ground(float y, float dy) { return dy < -1e-5 ? max(y, 0.0) / -dy : 1e9; }
// How many slices of the grid lie before t metres, the last by its share of the slice's mist (cells far
// longer than the mist is deep, seen from above, drew rings with their length's share), which ends at the ground
float fog_slices(Fog f, float y, float dy, float t) {
	float s = clamp(fog_slice_of(f, t), 0.0, float(FOG_NZ) - 1e-3), k = floor(s);
	float t0 = fog_slice_far(f, k), t1 = max(min(fog_slice_far(f, k + 1.0), fog_ground(y, dy)), t0 + 1e-4);
	float u = clamp((t - t0) / (t1 - t0), 0.0, 1.0), e = clamp(dy * (t1 - t0) * f.mist.y, -30.0, 30.0);
	return k + (abs(e) < 0.01 ? u : (1.0 - exp(-e * u)) / (1.0 - exp(-e)));
}

// A layer's optical depth from height y along a ray climbing dy a metre, over t metres
float fog_depth(vec2 layer, float y, float dy, float t) {
	float k = dy * t * layer.y;
	float mean = abs(k) < 1e-3 ? 1.0 - 0.5 * k : (1.0 - exp(-k)) / k; // the layer's mean density along it
	return layer.x * exp(-max(y, 0.0) * layer.y) * t * mean;
}

// The share of light that comes through t metres of both
float fog_through(Fog f, float y, float dy, float t) {
	return exp(-fog_depth(f.haze.xy, y, dy, t) - fog_depth(f.mist.xy, y, dy, t));
}

// How far along the ray (0..1 of its t metres) the mist one sees lies, on average: its density changing
// as exp(-k s), hidden by the mist before it
float fog_mist_place(vec2 layer, float y, float dy, float t) {
	float x = (dy * layer.y + layer.x * exp(-max(y, 0.0) * layer.y)) * t;
	return abs(x) < 0.05 ? 0.5 - x / 12.0 : 1.0 / x - 1.0 / (exp(clamp(x, -60.0, 60.0)) - 1.0);
}

// Henyey-Greenstein's shape, its constant (1 - g^2) / 4 pi left to the light: one = 1 + g^2, two = 2 g,
// c: cos of the angle to the sun or moon
float fog_phase(float one, float two, float c) {
	float r = inversesqrt(max(one - two * c, 1e-4));
	return r * r * r;
}

// The share of the sun's or moon's light the mist lets down to height y
float fog_sun(Fog f, float y) {
	return f.mist.z > 0.0 ? exp(-f.mist.z * exp(-max(y, 0.0) * f.mist.y)) : 1.0;
}

// The same past the near grid, both layers as one (the grid's cells do so too). haze: its colour that way,
// worked out a column (fog_grid)
vec3 fog_far(Fog f, vec3 col, float y, vec3 d, float t, vec3 haze, vec3 key, out float through) {
	float dh = fog_depth(f.haze.xy, y, d.y, t), dm = fog_depth(f.mist.xy, y, d.y, t);
	through = exp(-dh - dm);
	vec3 mist = f.mist_sky.rgb + f.mist_key.rgb * fog_phase(f.mist_key.w, f.mist_sky.w, dot(d, key));
	return mix((dh * haze + dm * mist) / max(dh + dm, 1e-6), col, through);
}

// The light col from t metres away along unit d as seen through both: the haze's share behind the mist,
// the mist, the haze before it. horizon: the sky's light at the horizon behind; key: towards the sun or
// moon; through: how much of col is left
vec3 fog_over(Fog f, vec3 col, float y, vec3 d, float t, vec3 horizon, vec3 key, out float through) {
	float c = dot(d, key), dh = 0.0;
	if (f.haze.x > 0.0) { // the sky's colour, at most as bright as the haze can be
		dh = fog_depth(f.haze.xy, y, d.y, t);
		float air = f.haze_air.x + f.haze_air.y * fog_phase(f.haze_air.z, f.haze_air.w, c);
		horizon *= min(f.haze.z, air / max(dot(horizon, vec3(0.2126, 0.7152, 0.0722)), 1e-30));
	}
	if (f.mist.x <= 0.0) {
		through = exp(-dh);
		return mix(horizon, col, through);
	}
	float dm = fog_depth(f.mist.xy, y, d.y, t), at = fog_mist_place(f.mist.xy, y, d.y, t);
	float behind = exp(-dh * (1.0 - at)), mist = exp(-dm), before = exp(-dh * at);
	through = behind * mist * before;
	col = mix(horizon, col, behind);
	col = mix(f.mist_sky.rgb + f.mist_key.rgb * fog_phase(f.mist_key.w, f.mist_sky.w, c), col, mist);
	return mix(horizon, col, before);
}
