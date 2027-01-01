// Trunks (TRUNK: tubes of 12 sides) and branches (strips turned to the eye; both lit as round). Never thinner than a pixel: rather
// some of their pixels left out
#include "wood.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint> list; // tree << 14 | limb
struct VOut { float4 pos : SV_Position; nointerpolation uint what : WHAT; nointerpolation float keep : KEEP; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
#ifdef TRUNK
    uint e = list[iid + uint(p.more.y)];
#else
    uint e = list[iid + uint(p.more.x)];
#endif
    Tree t = trees[e >> 14];
    Limb l = limbs[t.what.y + (e & 16383u)];
    float3 a = placed(t, l.a.xyz), b = placed(t, l.b.xyz), way = normalize(b - a);
    float2 r = float2(l.a.w, l.b.w) * t.at.w, q = Q[vid % 6u];
    VOut o;
    o.keep = 1.0;
#ifdef TRUNK
    float3 x = normalize(cross(way, float3(0, 0, 1))), y = cross(way, x);
    float w = (float(vid / 6u) + q.x) / 12.0 * 6.2831853;
    float3 at = lerp(a, b, q.y) + (x * cos(w) + y * sin(w)) * lerp(r.x, r.y, q.y);
#else
    float3 end = q.y > 0.5 ? b : a, view = from_sun() ? wood.sun_ahead.xyz : end - p.eye.xyz;
    float thick = q.y > 0.5 ? r.y : r.x, least = 0.5 * pixel_at(max(dot(view, p.forward.xyz), 0.1));
    o.keep = saturate(0.5 * (r.x + r.y) / least);
    float3 at = end + normalize(cross(way, view)) * (2.0 * q.x - 1.0) * max(thick, least);
#endif
    o.pos = clip_of(at);
    o.what = e;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target {
    if (i.keep < 1.0 && grain(i.pos.xy) >= i.keep) discard;
    return from_sun() ? asuint(i.pos.z) : i.what + 1u;
}
