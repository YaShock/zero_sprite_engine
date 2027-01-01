// The meadow's blades: ribbons that stand as they grow, the same from every side and from the sun; PARTS as their distance asks
#include "wood.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint4> blades;
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation uint what : WHAT; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID) {
    static const uint FIRST = PARTS == 3 ? 0u : PARTS == 2 ? MEADOW_CLOSE : 2u * MEADOW_CLOSE;
    static const uint POINTS = 6u * PARTS - 3u;
    uint4 b = blades[FIRST + vid / POINTS];
    VOut o;
    if (b.w == 0u) { o.pos = 0.0; o.at = 0.0; o.what = 0u; return o; }
    Blade_Corner k = blade_corner(wood.meadow, b.w, vid % POINTS);
    float3 at = float3(asfloat(b.x), 0.0, asfloat(b.z)) + k.at;
    if (from_sun()) {
        float4 of = (p.more.w & 4) != 0 ? wood.meadow.far_ : wood.meadow.near_;
        float3 v = at - of.xyz;
        o.pos = float4(dot(v, wood.sun_right.xyz) / of.w, -dot(v, wood.sun_up.xyz) / of.w, 0.5 - 0.5 * dot(v, wood.sun_ahead.xyz) / wood.sun_ahead.w, 1.0);
    } else o.pos = clip_of(at);
    o.at = k.on; o.what = k.what;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target {
    if (from_sun()) return asuint(i.pos.z);
    return blade_pixel(i.what, i.at);
}
