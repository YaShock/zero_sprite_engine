// FOREST.md, stage 1: the rule that says where each tree stands, and what turns the forest from trees into a raised layer of the land.
// The trees drawn, the layer's bumps, the light under them and the measured mean light all ask this. (src/demos/terrain/forest.odin)
// Of the push's fields the earthquake's are free here: wave_at: where the change begins and ends (m from the eye); wave_t: 1: trees
// at a forest's edges stay twice as long, 2: show it in colours, 4: the layer soft, by its points alone
#include "live_ground.slang"
static const float TALL = 12.0, HIGHEST = 16.0; // m: a tree's mean height; what 16 bits of height reach
static const float CROWN[2] = { 0.22, 0.15 }, FOOT[2] = { 0.15, 0.5 }, TOP[2] = { 0.72, 1.0 }; // two cones of six sides, in the tree's height
static const float TURN = 6.2831853;

#include "../lib/forest_rule.slang"
float2 world_of(float2 at) { return at + float2(p.origin) * 1024.0; }
// By the pattern (forest.odin has it too), then by the land
float dense_at(float2 at) {
    float d = pattern(world_of(at));
    if (d <= 0.0) return 0.0;
    float2 rise; float hollow;
    land_lie(at, rise, hollow);
    float h = ring_height(max(ring_of(plan(at)), COARSE), at);
    return d * (1.0 - smoothstep(0.7, 0.9, length(rise))) * (1.0 - smoothstep(400.0, 460.0, h));
}

// Where a ray meets one of a tree's two cones, pyramids of six sides (q: from the tree's foot); the distance along d, or 1e9
float3 along_sides(float2 v, float2 cs) { // v along three of the sides' ways, turned as the tree is; the other three are against them
    float x = dot(v, cs), y = v.y * cs.x - v.x * cs.y;
    return float3(x, 0.5 * x + 0.8660254 * y, 0.8660254 * y - 0.5 * x);
}
float2 turned(uint turn) { float2 cs; sincos(float(turn) / 16.0 * TURN, cs.y, cs.x); return cs; }
float cones(float3 q, float3 d, float tall, uint turn) {
    float2 cs = turned(turn);
    float3 qs = along_sides(q.xz, cs), ds = along_sides(d.xz, cs);
    float best = 1e9;
    [unroll] for (int k = 0; k < 2; k++) {
        float lean = 0.8660254 * CROWN[k] / (TOP[k] - FOOT[k]), off = lean * (q.y - tall * TOP[k]), tilt = lean * d.y;
        float bottom = (tall * FOOT[k] - q.y) / d.y; // (its plane)
        float3 a = -(qs + off) / (ds + tilt), b = (qs - off) / (tilt - ds);
        bool3 ia = ds + tilt < 0.0, ib = tilt - ds < 0.0;
        float3 in3 = max(select(ia, a, float3(-1e9)), select(ib, b, float3(-1e9))), out3 = min(select(ia, float3(1e9), a), select(ib, float3(1e9), b));
        float in_ = max(max(in3.x, in3.y), max(in3.z, d.y > 0.0 ? bottom : -1e9)), out_ = min(min(out3.x, out3.y), min(out3.z, d.y > 0.0 ? 1e9 : bottom));
        if (in_ < out_ && in_ > 0.0) best = min(best, in_);
    }
    return best;
}
uint side_at(float2 v, uint turn) { // which of the six sides a spot on a cone is on
    float3 s = along_sides(v, turned(turn)), m = abs(s);
    uint k = m.x > m.y && m.x > m.z ? 0u : m.y > m.z ? 1u : 2u;
    return k + ((k == 0u ? s.x : k == 1u ? s.y : s.z) < 0.0 ? 3u : 0u);
}

// The places about the eye, kept (forest_place): a bit that a tree stands there, where in its place, how tall, its turn and tint
static const int PLACES = 1024; // (forest.odin's F_PLACES)
uint place_pack(int2 c, Tree t) {
    uint2 j = uint2(saturate((t.at / STEP - float2(c) - 0.1) / 0.8) * 255.0 + 0.5);
    return 1u << 31 | j.x | j.y << 8 | uint((t.tall - 9.0) / 6.0 * 63.0 + 0.5) << 16 | t.turn << 22 | t.tint << 26;
}
float2 place_at(int2 c, uint v) { return (float2(c) + 0.1 + 0.8 / 255.0 * float2(v & 255u, (v >> 8) & 255u)) * STEP; }
float place_tall(uint v) { return 9.0 + 6.0 / 63.0 * float((v >> 16) & 63u); }

// How far the change has gone at a place so seen (v: from the eye): 0: trees, 1: the layer alone
float change(float3 v, float dense) {
    float k = (uint(p.wave_t) & 1u) != 0u ? lerp(2.0, 1.0, smoothstep(0.25, 0.6, dense)) : 1.0;
    return saturate((length(v) - k * p.wave_at.x) / (k * max(p.wave_at.y - p.wave_at.x, 1.0)));
}
float stays(Tree t, float w) { return saturate((1.25 * (1.0 - w) - t.leaves) / 0.25); } // a tree's share still drawn

// ---------------------------------------------------------------- the light, the same for tree, layer and ground

static const float3 SUN_AT = float3(0.701126, 0.584272, 0.408991), SUN = float3(2.6, 2.4, 2.1), SKY = float3(0.45, 0.55, 0.75);
float3 lit_by(float3 n) { return SUN * saturate(dot(n, SUN_AT)) + SKY * (0.5 + 0.5 * n.y); }
float open_at(float above, float dense) { return exp(-2.5 * dense * saturate(1.0 - above / TALL)); } // how much light comes down so far between the trees
float3 tree_color(uint tint) { return float3(0.05, 0.085, 0.03) * (0.7 + 0.6 * float(tint) / 7.0); }
float3 tree_face(uint facing) { float w = float(facing) / 32.0 * TURN; return normalize(float3(cos(w), 0.4, sin(w))); }
static const float3 FLOOR = float3(0.16, 0.19, 0.07); // the ground's own (live_light's grass)

// ---------------------------------------------------------------- what is kept a point: the layer's height over the ground, how dense

#ifdef CANOPY
[[vk::binding(1, 0)]] Texture2D<uint> canopy;
float2 canopy_stored(int ring, int2 i) {
    uint v = canopy.Load(int3(i.x & (N - 1), ring * N + (i.y & (N - 1)), 0));
    return float2(float(v & 0xffffu) / 65535.0 * HIGHEST, float(v >> 16) / 65535.0);
}
float2 ring_canopy(int ring, float2 at) {
    float2 f = at / cell_of(ring);
    int2 c = int2(floor(f)), i = c + origin_of(ring);
    f -= float2(c);
    return lerp(lerp(canopy_stored(ring, i), canopy_stored(ring, i + int2(1, 0)), f.x), lerp(canopy_stored(ring, i + int2(0, 1)), canopy_stored(ring, i + 1), f.x), f.y);
}
float2 canopy_at(float2 at) {
    float far_ = plan(at);
    int ring = ring_of(far_);
    float w = share_of(ring, far_);
    float2 h = ring_canopy(ring, at);
    if (w > 0.0) h = lerp(h, ring_canopy(ring + 1, at), w);
    return h;
}
#endif
