// The meadow's blades near the eye (lib/meadow_near.slang; grass_pick.slang's bunches), into the ids: a tree's pixel of form 0 with bit 27
#include "../lib/halves.slang"
#include "push.slang"
#define FOREST_AT 0
#include "forest.slang"
#include "tree_clip.slang"
#include "../lib/meadow_map_patch.slang"
#include "../lib/meadow_near.slang"
[[vk::binding(1, 0)]] StructuredBuffer<uint4> blades;
[[vk::binding(2, 0)]] StructuredBuffer<uint4> bunches;
struct VOut { float4 pos : SV_Position; float2 at : AT; float3 v : V; nointerpolation uint what : WHAT; nointerpolation float there : THERE; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID) {
    static const uint POINTS = 6u * PARTS - 3u;
    Meadow m = forest.grass;
    uint one = vid / POINTS;
    uint4 c = bunches[(PARTS == 3 ? 0u : MAP_LIST) + one / BUNCH];
    uint n = ((c.w >> 2) & 15u) * BUNCH + one % BUNCH, in_piece = c.x & 1023u;
    float2 mid = (floor(p.eye.xz / m.blade.z) + float2(int2(c.x >> 10u & 1023u, c.x >> 20u & 1023u) - 512) + 0.5) * m.blade.z;
    Near_Corner k = near_corner(m, blades[in_piece * uint(TILE_BLADES) + n], n, in_piece, c.w, float3(mid.x, asfloat(c.y), mid.y), float2(half_read(c.z), half_read(c.z >> 16)), float(c.w >> 24) / 255.0, vid % POINTS);
    VOut o;
    o.pos = k.there > 0.0 ? clip_of(k.at) : 0.0; o.at = k.on; o.v = k.at - p.eye.xyz; o.what = k.what; o.there = k.there;
    return o;
}
[shader("fragment")]
uint2 fs_main(VOut i) : SV_Target {
    if (i.there < 1.0 && grain(floor(i.pos.xy) + 17.0) >= i.there) discard;
    uint w = blade_pixel(i.what, i.at);
    return uint2(TREE | BLADE | (w & 0x07ffffffu), (asuint(length(i.v)) & ~3u) | (w >> 27 & 3u));
}
