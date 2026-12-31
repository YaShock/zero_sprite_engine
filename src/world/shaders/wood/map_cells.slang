// Which cells round the eye still have blades of their own, and how many: a list of bunches of BUNCH. Each blade leaves at its own distance (map_leaves), the
// first of a cell last, so nothing ends all at once. Close by (three parts) the first list, the rest (two) the second
#include "wood.slang"
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> cells; // which, moved to where in the piece, map_packed
[[vk::binding(8, 0)]] Sampler2DArray<float4> map;
#include "../lib/meadow_map_patch.slang"
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    Meadow m = wood.meadow;
    int2 c = p.more.xy + int2(id.xy);
    if (int(id.x) >= p.more.z || int(id.y) >= p.more.z) return;
    float2 mid = (float2(c) + 0.5) * m.blade.z;
    float3 to = float3(mid.x, 0.2, mid.y) - p.eye.xyz;
    float side = wood.litter.w - max(abs(mid.x), abs(mid.y)), z = dot(to, p.forward.xyz), f = p.forward.w, wide = p.size_time.x / p.size_time.y, r = 0.6, away = length(to);
    if (side < 0.0 || z < -r || abs(dot(to, p.right.xyz)) * f > wide * max(z, 0.0) + r * sqrt(f * f + wide * wide) || abs(dot(to, p.up.xyz)) * f > max(z, 0.0) + r * sqrt(f * f + 1.0)) return;
    float left = map_left(m, max(away - 0.3, 0.1), p.eye.y);
    if (left <= 0.0) return;
    uint k = away < 0.5 * m.ends.x ? 0u : 1u, n = min((uint(ceil(left * m.blade.y)) + BUNCH - 1u) / BUNCH, uint(TILE_BLADES) / BUNCH), at;
    InterlockedAdd(args[12u + k], n, at);
    if (at + n > (k == 0u ? MAP_LIST : MAP_LIST_ALL - MAP_LIST)) return;
    InterlockedAdd(args[4u * k], n * BUNCH * (k == 0u ? 15u : 9u));
    Area area = map_area(mid);
    int2 in_ = (area_cell(area, c) + area.moved) & (TILE_CELLS - 1);
    uint packed_ = map_packed(area.turned, map_patch(m, map, mid));
    for (uint i = 0u; i < n; i++) cells[(k == 0u ? 0u : MAP_LIST) + at + i] = uint4(uint2(c), uint(in_.y * TILE_CELLS + in_.x), packed_ | i << 2);
}
