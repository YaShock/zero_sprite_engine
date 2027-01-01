// A pine's picture from one side (drawn before by forest_twigs, forest_limbs four times as fine): 16 spots a texel. counts.x: the pine, y: the
// side, z: the height
#include "push.slang"
#define FOREST_AT 0
#define FOREST_TREES
[[vk::binding(4, 0)]] Sampler2D<float4> needles;
[[vk::binding(5, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> ways;
#include "forest.slang"
[[vk::binding(1, 0)]] StructuredBuffer<Twig> twigs;
[[vk::binding(2, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> what;
[[vk::binding(3, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> pictures;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(int2(id.xy) >= CELL)) return;
    float4 sum = 0.0, way = 0.0;
    float needles_ = 0.0;
    float tall = forest.pines[p.counts.x].x;
    for (uint j = 0u; j < 4u; j++) for (uint i = 0u; i < 4u; i++) {
        uint2 v = what[id.xy * 4u + uint2(i, j)];
        if (!is_tree(v.x)) continue;
        float z = asfloat(v.y);
        if (((v.x >> 28) & 3u) == 0u) {
            Twig w = twigs[uint(forest.pines[p.counts.x].y) + (v.x & 2047u)];
            sum += float4(1.0, z, frac(w.face.w), 1.0);
            float2 at = (float2(id.xy * 4u + uint2(i, j)) + 0.5) / float2(CELL * 4) * 2.0 - 1.0;
            float3 r = p.eye.xyz + p.right.xyz * (at.x * p.ground.x) - p.up.xyz * (at.y * p.ground.y) - p.forward.xyz * ((z * 2.0 - 1.0) * p.ground.z) - w.at.xyz, across = cross(w.face.xyz, w.along.xyz);
            float4 k = needles_at(float2(dot(r, w.along.xyz), dot(r, across)), uint(w.along.w), 0.09); // (as wide as a pixel where the twigs end)
            float3 to = w.along.xyz * k.x + across * k.y + w.face.xyz * k.z;
            if (forest.kinds[uint(forest.has[p.counts.x].z)].more.x > 0.0) way += float4(dot(to, p.forward.xyz) > 0.0 ? -to : to, w.at.w); // a leaf: what the side seen faces; shorter: they differ
            else way += float4(normalize(to + w.along.xyz * 1e-3), w.at.w);
            needles_ += 1.0;
        }
        else {
            float y = (0.5 - (float(id.y) + 0.25 * float(j) + 0.125) / float(CELL.y)) * 2.0 * p.ground.y * p.up.y + (z * 2.0 - 1.0) * p.ground.z * -p.forward.y;
            sum += float4(1.0, z, by_height(forest.kinds[uint(forest.has[p.counts.x].z)].alone, 0.5 + y / tall), ((v.x >> 28) & 3u) == 1u ? 0.7 : 0.0); // (a thin branch: greyer than the trunk, and rarely all of a pixel)
        }
    }
    ways[uint2(level_at(0) + cell_at(p.counts.x, int(p.counts.y), int(p.counts.z)) * CELL) + id.xy] = way / max(needles_, 1.0) * 0.5 + 0.5;
    pictures[uint2(level_at(0) + cell_at(p.counts.x, int(p.counts.y), int(p.counts.z)) * CELL) + id.xy] = float4(sum.x / 16.0, sum.yzw / max(sum.x, 1.0));
}
