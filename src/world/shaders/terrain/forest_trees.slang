// A tree of the list (forest_seen): two cones of six sides and a trunk, as live_things'. Written: its distance below zero, the last 8
// bits: 5 of the facing, 3 of its tint. One on its way out loses pixels in a fine pattern, other ones in each of a pixel's samples
#include "forest.slang"
[[vk::binding(1, 0)]] StructuredBuffer<uint4> list;
static const uint HALF = 1u << 19;
struct VOut { float4 pos : SV_Position; float3 at : AT; nointerpolation uint code : CODE; nointerpolation float keep : KEEP; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    uint4 e = list[iid + uint(p.more.x) * HALF];
    float3 foot = asfloat(e.xyz), v;
    float tall = float(e.w & 4095u) / 64.0;
    uint turn = (e.w >> 12) & 15u, tint = (e.w >> 16) & 7u;
    if (p.more.x == 0) { // the four of six sides that can face the eye
        if (vid < 24u) {
            float s = (atan2(p.eye.z - foot.z, p.eye.x - foot.x) / TURN - float(turn) / 16.0) * 6.0;
            uint side = uint(int(floor(s)) - 1 + int(vid % 12u) / 3 + 24) % 6u;
            vid = vid / 12u * 18u + side * 3u + vid % 3u;
        } else vid += 12u;
    }
    VOut o;
    o.keep = float(e.w >> 20) / 255.0;
    if (vid < 36u) {
        uint tier = vid / 18u, side = (vid % 18u) / 3u, c = vid % 3u;
        float r = tall * CROWN[tier], a = (float(turn) / 16.0 + (float(side) + (c == 1u ? 0.5 : -0.5)) / 6.0) * TURN;
        v = c == 2u ? float3(0, tall * TOP[tier], 0) : float3(cos(a) * r, tall * FOOT[tier], sin(a) * r);
        o.code = ((turn * 2u + side * 32u / 6u) & 31u) << 3 | tint;
    } else {
        float2 q = Q[vid - 36u];
        v = float3((q.x - 0.5) * tall * 0.05, lerp(-1.0, tall * 0.2, q.y), 0);
        o.code = tint;
    }
    o.at = foot + v;
    o.pos = clip_of(o.at);
    return o;
}
[shader("fragment")]
float fs_main(VOut i) : SV_Target {
    if (i.keep < 1.0) {
        float2 px = i.pos.xy + 5.588238 * float(p.more.y);
        if (frac(52.9829189 * frac(dot(px, float2(0.06711056, 0.00583715)))) >= i.keep) discard;
    }
    return asfloat((asuint(-length(i.at - p.eye.xyz)) & ~255u) | i.code);
}
