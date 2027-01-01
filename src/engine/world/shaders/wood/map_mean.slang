// The meadow's mean colour by direction (tile_way's rows and rounds) and by how coarse the map is read: so nothing gets brighter or darker with distance. Again when the sun moves
#include "meadow_host.slang"
[[vk::binding(6, 0)]] ConstantBuffer<Light> light;
[[vk::binding(7, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(8, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(9, 0)]] Sampler2DArray<float4> map;
[[vk::binding(10, 0)]] RWStructuredBuffer<float4> means; // two each: of a sunlight of 1, of the sky's light
#include "../lib/light.slang"
#include "../lib/meadow_light.slang"
#include "../lib/meadow_map.slang"
static const int LOOKS = 24; // squared
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) { // across: round, down: row, level after level
    int row = int(id.y) % (TILE_ROWS + 1), level = int(id.y) / (TILE_ROWS + 1);
    if (level >= FIELD_LEVELS) return;
    if (p.more.w == 1) { // then: w: how much brighter it is read finest
        float3 of = float3(0.2126, 0.7152, 0.0722);
        for (uint k = 0u; k < 2u; k++) {
            uint i = 2u * (id.y * uint(TILE_ROUND) + id.x) + k;
            means[i].w = dot(means[2u * (uint(row * TILE_ROUND) + id.x) + k].rgb, of) / max(means[i].w, 1e-12);
        }
        return;
    }
    Both sum; sum.sun = 0.0; sum.sky = 0.0;
    float2 calm = 0.0; // how bright as it is shown; the finest row itself: as every blade is lit
    float2 way = tile_way(row, int(id.x));
    for (int i = 0; i < LOOKS * LOOKS; i++) {
        Area area; area.moved = 0; area.turned = uint(i + i / LOOKS) & 3u;
        float2 r = field_parts(field_mix(uint2(uint(i), 77u)));
        uint kinds = level == 0 ? 2u : 1u;
        for (uint k = 0u; k < kinds; k++) {
        Both o = map_seen(wood.meadow, map, (float2(i % LOOKS, i / LOOKS) + r) / float(LOOKS), way, area, 1.0, float(level), field_part(field_mix(uint2(uint(i), 78u)).x), light.sun.xyz, light.sun.xyz, k == 0u);
        if (k == 0u) calm += float2(dot(o.sun, float3(0.2126, 0.7152, 0.0722)), dot(o.sky, float3(0.2126, 0.7152, 0.0722)));
        if (k == kinds - 1u) { sum.sun += o.sun; sum.sky += o.sky; }
        }
    }
    uint i = 2u * (id.y * uint(TILE_ROUND) + id.x);
    means[i] = float4(sum.sun, calm.x) / float(LOOKS * LOOKS); means[i + 1u] = float4(sum.sky, calm.y) / float(LOOKS * LOOKS);
}
