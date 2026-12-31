// Per 8×8 tile of the screen, the instances whose bounds' outline may cover it (the camera's
// rays test only those): one thread a tile. tile_lists: 32 uints a tile, the count then up to 31
// instance numbers; ALL when more (the rays then test every instance). Bounds reaching behind
// the eye cover every tile.
#include "lib/scene.slang"

struct Push {
    float4 size_time; // width, height, time, 0
    float4 eye;
    float4 forward;   // xyz, w = focal length
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ...
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] ConstantBuffer<Top> top;
[[vk::binding(1, 0)]] RWStructuredBuffer<uint> tile_lists;
[[vk::binding(2, 0)]] StructuredBuffer<float4> planes; // named by lib/scene.slang's shape_dist, unused here

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    uint2 tiles = (uint2(size) + 7u) / 8u;
    if (any(id.xy >= tiles)) return;
    float2 lo = float2(id.xy * 8u) - 1.0, hi = float2(id.xy * 8u + 8u); // pixel centres, a pixel of room
    uint base = (id.y * tiles.x + id.x) * TILE_LIST;
    uint n = 0;
    for (uint i = 0; i < p.counts.x; i++) {
        Instance I = instance_at(i);
        float2 mn = float2(1e30), mx = float2(-1e30);
        bool behind = false;
        for (uint c = 0; c < 8; c++) {
            float3 corner = float3((c & 1u) != 0u ? I.hi.x : I.lo.x, (c & 2u) != 0u ? I.hi.y : I.lo.y, (c & 4u) != 0u ? I.hi.z : I.lo.z);
            float3 v = corner - p.eye.xyz;
            float z = dot(v, p.forward.xyz);
            if (z < 0.05) { behind = true; break; }
            float2 uv = p.forward.w * float2(dot(v, p.right.xyz), -dot(v, p.up.xyz)) / z;
            float2 px = (uv * size.y + size) * 0.5 - 0.5;
            mn = min(mn, px); mx = max(mx, px);
        }
        if (!behind && (any(mx < lo) || any(mn > hi))) continue;
        if (n == TILE_LIST - 1u) { n = ALL; break; }
        tile_lists[base + 1u + n] = i;
        n++;
    }
    tile_lists[base] = n;
}
