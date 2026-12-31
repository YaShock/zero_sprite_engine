// Near the eye the meadow has its own blades: the cells in view that hold some, those within ends.x / 2 in the first list (three parts), the rest in the second
#include "wood.slang"
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> cells; // which, moved to where in the piece
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    Meadow m = wood.meadow;
    int2 c = p.more.xy + int2(id.xy);
    if (int(id.x) >= p.more.z || int(id.y) >= p.more.z) return;
    float2 mid = (float2(c) + 0.5) * m.blade.z;
    float3 to = float3(mid.x, 0.2, mid.y) - p.eye.xyz;
    float side = wood.litter.w - max(abs(mid.x), abs(mid.y)), z = dot(to, p.forward.xyz), f = p.forward.w, wide = p.size_time.x / p.size_time.y, r = 0.6, away = length(to);
    if (side < 0.0 || away > m.ends.y + 0.3 || z < -r || abs(dot(to, p.right.xyz)) * f > wide * max(z, 0.0) + r * sqrt(f * f + wide * wide) || abs(dot(to, p.up.xyz)) * f > max(z, 0.0) + r * sqrt(f * f + 1.0)) return;
    uint k = away < 0.5 * m.ends.x ? 0u : 1u, at;
    InterlockedAdd(args[12u + k], 1u, at);
    if (at >= CELLS_MOST) return;
    InterlockedAdd(args[4u * k], uint(TILE_BLADES) * (k == 0u ? 15u : 9u));
    int2 in_ = (c + tile_moved(mid)) & (TILE_CELLS - 1);
    cells[k * CELLS_MOST + at] = uint4(uint2(c), uint(in_.y * TILE_CELLS + in_.x), 0u);
}
