// Mist on the land (LARGE_TERRAIN.md, stage 5): as thick as land.mist.x below the level cold air lies at (src/engine/world/land/sky.odin's pool), thinning out over
// 1 / land.mist.y above it: src/engine/world/effect/fog.glsl's mist with that level for its ground.
// Each pixel adds up its own way through it (mist_depth): from where it comes near the mist to what it sees, in MIST_STEPS parts, in each as if the
// level ran straight. (Steps shared by all, at set distances, showed as circles round the eye and as lines far off: the user, 2026-12-27.)
// scene_land_mist gives the rest, coarse: where the way comes near it, how much of it the sun reaches, what the air leaves of it.
#define MIST_NX 192u
#define MIST_NY 108u
#define MIST_NZ 65u
static const float MIST_STRETCH = 7.5;
float mist_slice_far(float k) { return land.reach * (exp(MIST_STRETCH * k / float(MIST_NZ - 1u)) - 1.0) / (exp(MIST_STRETCH) - 1.0); } // (across the ground)
float mist_slice_of(float far_) { return log(1.0 + far_ / land.reach * (exp(MIST_STRETCH) - 1.0)) * (float(MIST_NZ - 1u) / MIST_STRETCH); }
float mist_up(float u) { float k = land.mist.y; return u < 0.0 ? u : (1.0 - exp(-u * k)) / k; } // (the density added up from the level to u over it)
float mist_mean(float a, float b) { return abs(b - a) < 0.02 ? exp(-max(0.5 * (a + b), 0.0) * land.mist.y) : (mist_up(b) - mist_up(a)) / (b - a); }
float mist_over(float u) { return land.mist.x * (1.0 / land.mist.y - mist_up(u)); } // how much of it lies over a place
static const float MIST_NEAR = 6.0; // so many of its heights over its level it begins (0.2% of its density)
static const float MIST_LEAST = 0.02; // so little of it (optical depth) isn't drawn, and as much taken off all: no edge where it begins
static const uint MIST_STEPS = 5u;
#ifdef MIST_DEPTH
// The mist (optical depth) from the eye to `end` off along d, coming near it `from` off; end_over: how high over its level the way ends
float mist_depth(float3 eye, float3 d, float from, float end, float end_over) {
    float curve = dot(d.xz, d.xz) * CURVE, t0 = from, sum = 0.0;
    float u0 = from <= 0.0 ? land.mist_eye : eye.y + d.y * from + curve * from * from - mist_level(eye.xz + d.xz * from);
    float up0 = mist_up(u0);
    for (uint k = 1u; k <= MIST_STEPS; k++) {
        float f = float(k) / float(MIST_STEPS), t = lerp(from, end, f * f);
        float u = k == MIST_STEPS ? end_over : eye.y + d.y * t + curve * t * t - mist_level(eye.xz + d.xz * t);
        float up1 = mist_up(u);
        sum += (t - t0) * (abs(u - u0) < 0.02 ? mist_mean(u0, u) : (up1 - up0) / (u - u0));
        t0 = t; u0 = u; up0 = up1;
    }
    return max(land.mist.x * sum - MIST_LEAST, 0.0);
}
#endif
