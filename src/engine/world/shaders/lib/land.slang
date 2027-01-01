// The large ground's heights and the triangles they make (src/engine/world/land/rings.odin; LARGE_TERRAIN.md): points have world numbers and lie in
// the store at number mod N; two layers, the picture between them; the earthquake a formula.
// The includer binds `heights` and names what it knows of the frame: LAND_EYE (float2: the eye in plan), LAND_REACH (m: nothing further
// off), LAND_LAST (int2: the last ring's last point + 1), LAND_SHARE (of layer 1), LAND_WAVE (float4: the earthquake's place, its
// height (0: none), its seconds). LAND_ORIGIN (int2, in 1024 m) where its places don't count from the world's 0.
#ifndef LAND_ORIGIN
#define LAND_ORIGIN int2(0, 0)
#endif
static const int N = 1024, RINGS = 10;
static const float FINEST = 0.25;
static const float RIM = 0.8, BLEND = 0.2; // of a ring's half width: where the next one has taken over, over how much of it (rings.odin counts on it)
static const float CURVE = 1.0 / 14.88e6; // the earth's: twice its radius, a sixth more as air bends light (3.86 km x root of the height)
float drop_at(float2 at) { float2 d = at - LAND_EYE; return dot(d, d) * CURVE; } // how far the ground has curved away below the eye's level

float cell_of(int ring) { return FINEST * float(1u << uint(ring)); }
float half_of(int ring) { return cell_of(ring) * float(N / 2); }
int rings() { return RINGS; }
int step_of(int ring) { return ring == 0 ? 1 : 2; } // points a triangle's side
int2 origin_of(int ring) { return LAND_ORIGIN * (4096 >> ring); }
float plan(float2 at) { float2 d = abs(at - LAND_EYE); return max(d.x, d.y); }
int ring_of(float far_) {
    int ring = 0;
    while (ring < RINGS - 1 && far_ >= RIM * half_of(ring)) ring++;
    return ring;
}
float share_of(int ring, float far_) {
    if (ring >= RINGS - 1) return 0.0; // (the air ends the land: land_air)
    return saturate((far_ / half_of(ring) - (RIM - BLEND)) / BLEND);
}

// rings.odin's quake_lift
float wave(float2 at, float step) {
    if (LAND_WAVE.z == 0.0) return 0.0;
    float far_ = length(at - LAND_WAVE.xy), x = (80.0 * LAND_WAVE.w - far_) / 60.0;
    if (x <= 0.0) return 0.0;
    return LAND_WAVE.z * exp(-far_ / 1200.0) * smoothstep(0.0, 1.0, x) * exp(-x / 3.0) * sin(6.2831853 * x) * saturate((60.0 / step - 2.0) / 2.0);
}
float stored(int ring, int2 i) {
    if (ring == RINGS - 1) i = min(i, LAND_LAST - 1);
    int3 at = int3(i.x & (N - 1), ring * N + (i.y & (N - 1)), 0), over = int3(N, 0, 0);
    if (LAND_SHARE <= 0.0) return heights.Load(at);
    if (LAND_SHARE >= 1.0) return heights.Load(at + over);
    return lerp(heights.Load(at), heights.Load(at + over), LAND_SHARE);
}
float2 place(int ring, int2 i) { return float2(i - origin_of(ring)) * cell_of(ring); }
#ifdef LAND_RAISED // (the includer's: how far something stands over the ground there and is drawn as a part of it: the terrain test's forest)
float raised(int ring, int2 i, float2 at, float h);
#endif
float point_at(int ring, int2 i) {
    float2 at = place(ring, i);
    float h = stored(ring, i) + wave(at, cell_of(ring) * float(step_of(ring))) - drop_at(at);
#ifdef LAND_RAISED
    h += raised(ring, i, at, h);
#endif
    return h;
}

// A vertex: near the rim it goes over to the next ring's own triangles
float vertex(int ring, int2 i) {
    float h = point_at(ring, i), w = share_of(ring, plan(place(ring, i)));
    if (w <= 0.0) return h;
    int2 a = i & ~3, r = i - a, b = a >> 1; // the next ring's square: 4 of this ring's points, 2 of its own
    float u = float(r.x) * 0.25, k = float(r.y) * 0.25;
    float h00 = point_at(ring + 1, b);
    if (r.x == 0 && r.y == 0) return lerp(h, h00, w);
    float h11 = point_at(ring + 1, b + 2), side = point_at(ring + 1, b + (u >= k ? int2(2, 0) : int2(0, 2)));
    return lerp(h, u >= k ? h00 + u * (side - h00) + k * (h11 - side) : h00 + k * (side - h00) + u * (h11 - side), w);
}

// THE ground: the triangles as drawn
float ground(float2 at) {
    if (length(at - LAND_EYE) > LAND_REACH) return -1e30;
    int ring = ring_of(plan(at)), q = step_of(ring);
    float2 f = at / (cell_of(ring) * float(q));
    int2 c = int2(floor(f)), i = c * q + origin_of(ring);
    if (ring == RINGS - 1 && (any(i < LAND_LAST - N) || any(i + q > LAND_LAST))) return -1e30;
    f -= float2(c);
    float a = vertex(ring, i), d = vertex(ring, i + q);
    if (f.x >= f.y) { float b = vertex(ring, i + int2(q, 0)); return a + f.x * (b - a) + f.y * (d - b); }
    float b = vertex(ring, i + int2(0, q));
    return a + f.y * (b - a) + f.x * (d - b);
}

// For the light: the points themselves, smoothly between
float ring_height(int ring, float2 at) {
    float2 f = at / cell_of(ring);
    int2 c = int2(floor(f)), i = c + origin_of(ring);
    f -= float2(c);
    return lerp(lerp(stored(ring, i), stored(ring, i + int2(1, 0)), f.x), lerp(stored(ring, i + int2(0, 1)), stored(ring, i + 1), f.x), f.y);
}
float smooth_ground(float2 at) {
    float far_ = plan(at);
    int ring = ring_of(far_);
    float w = share_of(ring, far_), h = ring_height(ring, at);
    if (w > 0.0) h = lerp(h, ring_height(ring + 1, at), w);
    return h + wave(at, cell_of(ring) * float(step_of(ring)));
}

// Which way the ground faces at a place of it
float3 land_normal(float2 at) {
    int ring = ring_of(plan(at));
    float s = cell_of(ring) * (1.0 + share_of(ring, plan(at)));
    return normalize(float3(smooth_ground(at - float2(s, 0)) - smooth_ground(at + float2(s, 0)), 2.0 * s, smooth_ground(at - float2(0, s)) - smooth_ground(at + float2(0, s))));
}

// How steep the land is at a place (rise over run) and how far it lies below its surroundings, for its surface (src/engine/surface/land.glsl):
// from the points 8 m apart wherever they reach, whatever ring is drawn there, so nothing changes as one comes nearer
static const int COARSE = 5, ROUND = 8; // the rings: 8 m, and 64 m for the surroundings (each holds no forms finer than two of its points)
float3 ring_spline(int ring, float2 at) { // smooth over 3 x 3 points: the slope, the height
    float2 f = at / cell_of(ring);
    int2 c = int2(floor(f + 0.5)), o = c + origin_of(ring);
    float2 u = f - float2(c);
    float2 w[3] = { 0.5 * (0.5 - u) * (0.5 - u), 0.75 - u * u, 0.5 * (0.5 + u) * (0.5 + u) }, dw[3] = { u - 0.5, -2.0 * u, u + 0.5 };
    float3 sum = 0.0;
    for (int j = 0; j < 3; j++) for (int i = 0; i < 3; i++) sum += stored(ring, o + int2(i - 1, j - 1)) * float3(dw[i].x * w[j].y, w[i].x * dw[j].y, w[i].x * w[j].y);
    return float3(sum.xy / cell_of(ring), sum.z);
}
void land_lie(float2 at, out float2 rise, out float hollow) {
    float far_ = plan(at);
    int ring = max(ring_of(far_), COARSE);
    float w = share_of(ring, far_);
    float3 s = ring_spline(ring, at);
    if (w > 0.0) s = lerp(s, ring_spline(ring + 1, at), w);
    rise = s.xy;
    hollow = ring >= ROUND ? 0.0 : ring_height(ROUND, at) - s.z;
}

#ifdef LAND_SKY
// What src/engine/world/land/sky.odin keeps: the share of the sky's light that hills hide (x), of it how squarely the sun stands on them (y), the
// height cold air lies at (z)
static const int SKY_FIRST = 3, SKY_N = 512;
float3 ring_sky(int ring, float2 at) { // (the picture repeats across, each ring has its first row once more below its last: the card's own smoothing goes over the seams)
    float2 f = at / (2.0 * cell_of(ring));
    if (ring == RINGS - 1) f = min(f, float2(LAND_LAST / 2 - 1));
    f -= floor(f / float(SKY_N)) * float(SKY_N);
    float4 v = land_sky.SampleLevel(float2(f.x + 0.5, float((ring - SKY_FIRST) * (SKY_N + 1)) + f.y + 0.5) / float2(float(SKY_N), float((RINGS - SKY_FIRST) * (SKY_N + 1))), 0.0);
    return float3(v.xy, v.z + v.w);
}
// (nearer than land.mist_away its level sinks away: gone, by its own thinning out)
float mist_sunk(float2 at) {
    if (land.mist_away <= 0.0) return 0.0;
    return 8.0 / land.mist.y * (1.0 - smoothstep(0.5, 1.0, length(at - LAND_EYE) / land.mist_away));
}
float mist_level(float2 at) { // its z alone; the rings before 5 have the fifth's (sky.odin's POOL_FIRST)
    float far_ = plan(at);
    int ring = max(ring_of(far_), 5);
    float w = share_of(ring, far_), z = ring_sky(ring, at).z;
    if (w > 0.0) z = lerp(z, ring_sky(ring + 1, at).z, w);
    return z - mist_sunk(at);
}
float3 land_sky_at(float2 at) {
    float far_ = plan(at);
    int ring = max(ring_of(far_), SKY_FIRST);
    float w = share_of(ring, far_);
    float3 s = ring_sky(ring, at);
    if (w > 0.0) s = lerp(s, ring_sky(ring + 1, at), w);
    s.z -= mist_sunk(at);
    return s;
}
#endif

#ifdef LAND_SHADES
// The land's own shadow (src/engine/world/land/shade.odin): how high above its ground a point stands in it, for the sun's upper and lower rim
float2 shade_stored(int ring, int2 i) {
    if (ring == RINGS - 1) i = min(i, LAND_LAST - 1);
    int3 at = int3(i.x & (N - 1), ring * N + (i.y & (N - 1)), 0), over = int3(N, 0, 0);
    if (LAND_SHARE <= 0.0) return land_shades.Load(at);
    if (LAND_SHARE >= 1.0) return land_shades.Load(at + over);
    return lerp(land_shades.Load(at), land_shades.Load(at + over), LAND_SHARE);
}
float2 ring_shade(int ring, float2 at) {
    float2 f = at / cell_of(ring);
    int2 c = int2(floor(f)), i = c + origin_of(ring);
    f -= float2(c);
    return lerp(lerp(shade_stored(ring, i), shade_stored(ring, i + int2(1, 0)), f.x), lerp(shade_stored(ring, i + int2(0, 1)), shade_stored(ring, i + 1), f.x), f.y);
}
// Whether a place lies so far off that any ring in the land's shadow is drawn there (mountains at the horizon alone cast one under a high sun: nothing nearer asks further)
bool land_shaded_at(float2 at) {
    if (land.shaded == 0u) return false;
    int first = int(firstbitlow(land.shaded));
    return first == 0 || plan(at) >= (RIM - BLEND) * half_of(first - 1);
}
bool land_shade(float2 at, out float2 s) { // false: none about
    s = -1e5;
    if (!land_shaded_at(at)) return false;
    float far_ = plan(at);
    int ring = ring_of(far_);
    if (((land.shaded >> uint(ring)) & 3u) == 0u) return false;
    float w = share_of(ring, far_);
    s = ring_shade(ring, at);
    if (w > 0.0) s = lerp(s, ring_shade(ring + 1, at), w);
    return true;
}
// How much of the sun a place `over` metres above the ground sees past the land
float land_sun(float2 at, float over) {
    float2 s;
    if (!land_shade(at, s)) return 1.0;
    return saturate((over - 0.5 * (s.x + s.y)) / max(s.y - s.x, 1e-3) + 0.5);
}
// Where height y lies in the shadow's soft edge there (0 its lower end, 1 its upper; further out beyond), at least `wide` m tall, for the air: by a ring two wider, whose points lie about as far
// apart as scene_land_air's looks
float land_over(float2 at, float y, float wide, float low = -1e9) { // low: taken as at least this high over the ground
    int ring = min(ring_of(plan(at)) + 2, RINGS - 1);
    float2 s = ring_shade(ring, at);
    return (max(y - ring_height(ring, at), low) - 0.5 * (s.x + s.y)) / max(max(s.y - s.x, wide), 0.1) + 0.5;
}
#endif
