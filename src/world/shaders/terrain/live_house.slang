// Plain houses into the ground's own depth: walls, two roofs, two gables. Told from the ground by a distance below zero; its last
// 8 bits: which house, which side (live_shade)
#include "live_ground.slang"
[[vk::binding(1, 0)]] StructuredBuffer<House> houses;
struct VOut { float4 pos : SV_Position; float3 at : AT; nointerpolation uint code : CODE; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    static const float2 SIGN[4] = { float2(1, 1), float2(-1, 1), float2(-1, -1), float2(1, -1) };
    float3 v; uint side;
    if (vid >= 42u) { VOut none; none.pos = float4(0, 0, -1, 1); none.at = 0.0; none.code = 0u; return none; } // (drawn with the tiles' count of vertices)
    if (vid < 24u) { // walls: +z, -x, -z, +x, 2 m into the ground
        side = vid / 6u;
        float2 q = Q[vid % 6u], a = lerp(SIGN[side], SIGN[(side + 1u) % 4u], q.x);
        v = float3(a.x * HOUSE.x, lerp(-2.0, HOUSE.y, q.y), a.y * HOUSE.z);
    } else if (vid < 36u) { // roofs: +z, -z, a little over the walls
        uint k = (vid - 24u) / 6u;
        side = 4u + k;
        float2 q = Q[(vid - 24u) % 6u];
        float z = (k == 0u ? 1.0 : -1.0) * (1.0 - q.y) * 1.15;
        v = float3((q.x * 2.0 - 1.0) * (HOUSE.x + 0.4), HOUSE.y + ROOF * (1.0 - abs(z)), z * HOUSE.z);
    } else { // gables
        uint k = (vid - 36u) / 3u, c = (vid - 36u) % 3u;
        side = k == 0u ? 3u : 1u;
        v = float3((k == 0u ? 1.0 : -1.0) * HOUSE.x, HOUSE.y + (c == 2u ? ROOF : 0.0), c == 2u ? 0.0 : (c == 0u ? 1.0 : -1.0) * HOUSE.z);
    }
    House h = houses[iid];
    float3 x, y, z;
    house_axes(h, x, y, z);
    VOut o;
    o.at = h.at.xyz + x * v.x + y * v.y + z * v.z;
    o.at.y -= drop_at(o.at.xz);
    o.pos = clip_of(o.at);
    o.code = iid << 3 | side;
    return o;
}
[shader("fragment")]
float fs_main(VOut i) : SV_Target { if (cut_off(i.at)) discard; return asfloat((asuint(-length(i.at - p.eye.xyz)) & ~255u) | i.code); }
