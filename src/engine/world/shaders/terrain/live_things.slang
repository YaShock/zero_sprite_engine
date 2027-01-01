// Forests and villages out to the horizon (src/demos/terrain/things.odin): bundles of up to 146 plain trees and houses. Told from
// the ground by a distance below zero; its last 8 bits: 5 of the facing, then 6 (tree) or 7 (house; the 5 bits' highest: its roof)
#include "live_ground.slang"
struct Thing { float2 at; float y; uint what; }; // world place (x, z), foot; how tall in 1/8 m (12 bits), kind << 12, turn << 16; 0: none
[[vk::binding(1, 0)]] StructuredBuffer<Thing> things;
[[vk::binding(2, 0)]] Buffer<uint> bundles;
static const uint BUNDLE = 146u;
static const uint HALF = 1u << 21; // room in the list of trees seen, then of the things to draw whole
float3 foot_of(Thing th) {
    float3 f = float3(th.at.x - float(p.origin.x) * 1024.0, th.y, th.at.y - float(p.origin.y) * 1024.0);
    f.y -= drop_at(f.xz);
    return f;
}
#ifdef LIST
[[vk::binding(3, 0)]] StructuredBuffer<uint> list; // live_seen's: p.more.x: 0: trees by their near sides, 30 corners; 1: whole, 42
#endif
struct VOut { float4 pos : SV_Position; float3 at : AT; nointerpolation uint code : CODE; };
static const float TURN = 6.2831853;
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    static const float2 SIGN[4] = { float2(1, 1), float2(-1, 1), float2(-1, -1), float2(1, -1) };
    VOut o;
    o.pos = float4(0, 0, -1, 1); o.at = 0.0; o.code = 0u;
#ifdef LIST
    Thing th = things[list[iid + uint(p.more.x) * HALF]];
#else
    uint n = vid / 42u;
    if (n >= BUNDLE) return o;
    Thing th = things[bundles[iid + uint(p.more.y)] * BUNDLE + n];
    if (th.what == 0u) return o;
    vid %= 42u;
#endif
    float tall = float(th.what & 4095u) / 8.0;
    uint turn = th.what >> 16;
    float3 foot = foot_of(th), v;
#ifdef LIST
    if (p.more.x == 0) { // the four of six sides that can face the eye
        if (vid < 24u) {
            float s = (atan2(p.eye.z - foot.z, p.eye.x - foot.x) / TURN - float(turn) / 16.0) * 6.0;
            uint side = uint(int(floor(s)) - 1 + int(vid % 12u) / 3 + 24) % 6u;
            vid = vid / 12u * 18u + side * 3u + vid % 3u;
        } else vid += 12u;
    }
#endif
    if (((th.what >> 12) & 1u) == 0u) { // a tree: two cones of six sides, a trunk
        if (vid < 36u) {
            uint tier = vid / 18u, side = (vid % 18u) / 3u, c = vid % 3u;
            float r = tall * (tier == 0u ? 0.22 : 0.15), lo = tall * (tier == 0u ? 0.15 : 0.5), hi = tall * (tier == 0u ? 0.72 : 1.0);
            uint facing = (turn * 2u + side * 32u / 6u) & 31u;
            float a = (float(turn) / 16.0 + (float(side) + (c == 1u ? 0.5 : -0.5)) / 6.0) * TURN;
            v = c == 2u ? float3(0, hi, 0) : float3(cos(a) * r, lo, sin(a) * r);
            o.code = facing << 3 | 6u;
        } else {
            float2 q = Q[vid - 36u];
            v = float3((q.x - 0.5) * tall * 0.05, lerp(-1.0, tall * 0.2, q.y), 0);
            o.code = 6u;
        }
    } else { // a house, live_house's
        float3 h = float3(4.0, 4.0, 3.0) * (tall / 7.0);
        float roof = tall * 3.0 / 7.0;
        uint side; bool top = false;
        if (vid < 24u) {
            side = vid / 6u;
            float2 q = Q[vid % 6u], a = lerp(SIGN[side], SIGN[(side + 1u) % 4u], q.x);
            v = float3(a.x * h.x, lerp(-3.0, h.y, q.y), a.y * h.z);
        } else if (vid < 36u) {
            uint k = (vid - 24u) / 6u;
            side = k * 2u; top = true;
            float2 q = Q[(vid - 24u) % 6u];
            float z = (k == 0u ? 1.0 : -1.0) * (1.0 - q.y) * 1.15;
            v = float3((q.x * 2.0 - 1.0) * (h.x + 0.4), h.y + roof * (1.0 - abs(z)), z * h.z);
        } else {
            uint k = (vid - 36u) / 3u, c = (vid - 36u) % 3u;
            side = k == 0u ? 3u : 1u;
            v = float3((k == 0u ? 1.0 : -1.0) * h.x, h.y + (c == 2u ? roof : 0.0), c == 2u ? 0.0 : (c == 0u ? 1.0 : -1.0) * h.z);
        }
        // sides: +z, -x, -z, +x: a quarter turn each, from +z
        o.code = ((turn + 4u + side * 4u) & 15u | (top ? 16u : 0u)) << 3 | 7u;
        float a = float(turn) / 16.0 * TURN;
        v = float3(v.x * cos(a) - v.z * sin(a), v.y, v.x * sin(a) + v.z * cos(a));
    }
    o.at = foot + v;
    o.pos = clip_of(o.at);
    return o;
}
[shader("fragment")]
float fs_main(VOut i) : SV_Target { if (cut_off(i.at)) discard; return asfloat((asuint(-length(i.at - p.eye.xyz)) & ~255u) | i.code); }
