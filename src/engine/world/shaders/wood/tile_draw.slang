// The piece seen along one direction, laid on its plane: eye.xy: m level for each m down, eye.z: the plane (m up), eye.w: texels across; more.xy: the first of its
// copies, more.z: how many beside each other; more.w 2: only how high (the sun's)
#include "meadow_host.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint4> blades;
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation uint what : WHAT; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint copy : SV_InstanceID) {
    static const uint POINTS = 6u * PARTS - 3u;
    uint4 b = blades[vid / POINTS];
    VOut o;
    if (b.w == 0u) { o.pos = 0.0; o.at = 0.0; o.what = 0u; return o; }
    Blade_Corner k = blade_corner(wood.meadow, b.w, vid % POINTS);
    float3 at = float3(asfloat(b.x), 0.0, asfloat(b.z)) + k.at;
    float2 q = at.xz + MEADOW_TILE * float2(p.more.xy + int2(copy % uint(p.more.z), copy / uint(p.more.z))) + p.eye.xy * (at.y - p.eye.z);
    o.pos = float4(q / MEADOW_TILE * 2.0 - 1.0 + 2.0 * float2(p.right.w, p.up.w) / p.eye.w, clamp(at.y, 0.001, 1.0), 1.0); // the higher is the nearer
    o.at = k.on; o.what = k.what;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target {
    return (p.more.w & 2) != 0 ? asuint(i.pos.z) : blade_pixel(i.what, i.at);
}
