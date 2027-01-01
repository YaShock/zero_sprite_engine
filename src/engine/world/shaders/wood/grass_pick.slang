// The blades in the picture: cells of the ground round the eye, those in view (lib/grass_cell.slang)
#include "wood.slang"
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> blades;
#include "../lib/grass_cell.slang"
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID, uint nr : SV_GroupIndex) {
    if (nr == 0u) held[0] = held[1] = held[2] = 0u;
    GroupMemoryBarrierWithGroupSync();
    Grass g = wood.grass;
    int2 c = p.more.xy + int2(id.xy);
    float2 mid = (float2(c) + 0.5) * g.place.x;
    float3 to = float3(mid.x, 0.5 * g.blade.y, mid.y) - p.eye.xyz, base = float3(mid.x, 0.0, mid.y);
    float z = dot(to, p.forward.xyz), r = g.blade.y + g.place.x, f = p.forward.w, wide = p.size_time.x / p.size_time.y, stands = 0.0;
    if (id.x < uint(p.more.z) && id.y < uint(p.more.w) && all(abs(mid) <= wood.litter.w) && z >= -r && abs(dot(to, p.right.xyz)) * f <= wide * max(z, 0.0) + r * sqrt(f * f + wide * wide)
        && abs(dot(to, p.up.xyz)) * f <= max(z, 0.0) + r * sqrt(f * f + 1.0)) {
        float side = wood.litter.w - max(abs(mid.x), abs(mid.y));
        stands = saturate(0.7 * side - 1.6 * grass_noise(mid * 1.1) + 0.6); // the patch's ragged edge
    }
    Grass_Cell o = grass_ask(g, c, base, stands, p.eye.xyz, 0.5 * f * p.size_time.y, p.size_time.z);
    GroupMemoryBarrierWithGroupSync();
    if (nr == 0u) grass_room();
    GroupMemoryBarrierWithGroupSync();
    grass_cell(g, o, c, base, float2(0.0, 0.0), stands, grass_patch(g, mid, 0.0), p.eye.xyz, p.size_time.z);
}
