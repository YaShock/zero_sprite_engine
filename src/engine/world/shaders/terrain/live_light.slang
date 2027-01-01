// The plain light on whatever a distance and its code tell of (ground, village, things): the same for the picture and the far circle
#include "live_ground.slang"
[[vk::binding(1, 0)]] StructuredBuffer<House> houses;
float3 sky_of(float3 d) { return lerp(float3(0.62, 0.72, 0.85), float3(0.22, 0.4, 0.75), saturate(d.y * 1.6)); }
#include "../lib/land_air.slang"
float3 air(float3 d, float t) { return land_air(p.eye.xyz, d, t, float(p.more.w & 0x7fff) * 0.001, reach()); }
// t: in: what the draw wrote; out: the distance
float3 lit(float3 d, inout float t) {
    float3 n, a;
    if (t < 0.0) {
        uint code = asuint(t) & 255u, side = code & 7u, facing = code >> 3;
        t = -t;
        if (side == 6u) {
            float w = float(facing) / 32.0 * 6.2831853;
            n = normalize(float3(cos(w), 0.4, sin(w))); a = float3(0.05, 0.085, 0.03);
        } else if (side == 7u) {
            float w = float(facing & 15u) / 16.0 * 6.2831853;
            bool roof = facing > 15u;
            n = roof ? normalize(float3(cos(w), 1.0, sin(w))) : float3(cos(w), 0, sin(w));
            a = roof ? float3(0.36, 0.14, 0.09) : float3(0.55, 0.47, 0.36);
        } else {
            House h = houses[facing];
            float3 x, y, z;
            house_axes(h, x, y, z);
            float2 r = normalize(float2(HOUSE.z, ROOF)); // the roof's facing: up, out
            n = side == 0u ? z : side == 1u ? -x : side == 2u ? -z : side == 3u ? x : y * r.x + (side == 4u ? z : -z) * r.y;
            a = side < 4u ? float3(0.55, 0.47, 0.36) : float3(0.36, 0.14, 0.09);
        }
    } else {
        float3 at = p.eye.xyz + d * t;
        n = land_normal(at.xz);
        float3 grass = float3(0.16, 0.19, 0.07), rock = float3(0.27, 0.25, 0.22), snow = float3(0.75, 0.78, 0.82);
        a = lerp(rock, grass, smoothstep(0.72, 0.88, n.y));
        if (sea() && at.y + drop_at(at.xz) < 0.25 + 1e-5 * t) { a = float3(0.03, 0.09, 0.17); n = float3(0, 1, 0); }
        else a = lerp(a, snow, smoothstep(420.0, 520.0, at.y + drop_at(at.xz)) * smoothstep(0.6, 0.8, n.y));
    }
    float3 sun = normalize(float3(0.6, 0.5, 0.35));
    return a * (float3(2.6, 2.4, 2.1) * saturate(dot(n, sun)) + float3(0.45, 0.55, 0.75) * (0.5 + 0.5 * n.y));
}
// The far circle (src/demos/terrain/far.odin): SHELLS circles, each from so far to twice that, of SLICES flat pictures all round
static const int SLICES = 32, SHELLS = 3;
static const float FROM = 2000.0; // m: the first circle begins (far.odin's FAR_FROM)
struct Slice { float4 at; float4 how; }; // where it was taken (from p.origin), squares for one across at one away (0: none); its corner in the store, its middle's slope, its rows
void slice_axes(int i, out float3 z, out float3 x) {
    float a = (float(i) + 0.5) / float(SLICES) * 6.2831853;
    z = float3(cos(a), 0, sin(a)); x = float3(-z.z, 0, z.x);
}
// A square's depth and how much of it is anything in 16 bits: 12 for the depth between a circle's nearest and farthest (between: 5 parts
// in 10,000 of it at worst), 4 for the share; 0: nothing
uint deep_code(float deep, float share, float2 between) {
    if (share <= 0.0 || deep <= 0.0) return 0u;
    return max(uint(round(share * 15.0)), 1u) << 12 | uint(round(saturate(log(deep / between.x) / log(between.y / between.x)) * 4095.0));
}
float deep_of(uint code, float2 between) { return between.x * pow(between.y / between.x, float(code & 4095u) / 4095.0); }
float2 circle_between(int k) { float from = FROM * float(1u << uint(k)); return float2(0.9 * from, k == SHELLS - 1 ? 70000.0 : 2.2 * from); }
