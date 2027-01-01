// Those bunches' blades (lib/meadow_near.slang)
#include "wood.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint4> blades;
[[vk::binding(7, 0)]] StructuredBuffer<uint4> cells;
#include "../lib/meadow_map_patch.slang"
#include "../lib/meadow_near.slang"
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation uint what : WHAT; nointerpolation float there : THERE; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID) {
    static const uint POINTS = 6u * PARTS - 3u;
    uint one = vid / POINTS;
    uint4 c = cells[(PARTS == 3 ? 0u : MAP_LIST) + one / BUNCH];
    uint n = ((c.w >> 2) & 15u) * BUNCH + one % BUNCH;
    Near_Corner k = near_corner(wood.meadow, blades[c.z * uint(TILE_BLADES) + n], n, c.z, c.w, float3((float2(int2(c.xy)) + 0.5) * wood.meadow.blade.z, 0.0).xzy, 0.0, 1.0, vid % POINTS);
    VOut o;
    o.pos = k.there > 0.0 ? clip_of(k.at) : 0.0; o.at = k.on; o.what = k.what; o.there = k.there;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target {
    if (i.there < 1.0 && grain(floor(i.pos.xy) + 17.0) >= i.there) discard;
    return blade_pixel(i.what, i.at);
}
