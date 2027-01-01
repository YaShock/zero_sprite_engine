// The trees whose shadows fall on one level of the forest's shade (forest.slang's sun_through; world/forest.odin's shade_draw). counts.xy: the
// first place asked, z: places across, w: down; ground.x: the level
#include "push.slang"
#define FOREST_AT 0
#define FOREST_LAYER
[[vk::binding(3, 0)]] Texture2D<uint> canopy;
#include "land_ask.slang"
#include "forest.slang"
[[vk::binding(4, 0)]] Texture2D<uint> places;
[[vk::binding(5, 0)]] RWStructuredBuffer<uint> args; // two draws: crowns, trunks
[[vk::binding(6, 0)]] RWStructuredBuffer<uint4> list;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    int2 c = int2(p.counts.xy) + int2(id.xy);
    uint v = places.Load(int3(c & 1023, 0));
    if (v == 0u) return;
    float2 at = place_at(c, v);
    float3 foot = float3(at.x, ground(at) - 0.05, at.y);
    float4 s = forest.shade[int(p.ground.x)];
    float2 a = shade_place(foot) - s.xy, b = shade_place(foot + float3(0, 17.0, 0)) - s.xy;
    if (any(max(a, b) < -3.0) || any(min(a, b) > SHADE * s.z + 3.0)) return;
    uint n;
    InterlockedAdd(args[1], 1u, n);
    InterlockedAdd(args[5], 1u);
    list[n] = uint4(asuint(foot), stand_pack(v, 1.0, false, 0.0));
}
