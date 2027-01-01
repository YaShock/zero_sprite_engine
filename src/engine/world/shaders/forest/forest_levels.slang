// The pictures' next smaller level (counts.x): each texel the mean of four
#include "push.slang"
#define FOREST_AT 0
#include "forest.slang"
[[vk::binding(1, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> pictures;
[[vk::binding(2, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> ways;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    int l = int(p.counts.x);
    if (any(int2(id.xy) >= int2(ACROSS, 10) * (CELL >> l))) return;
    float4 sum = 0.0, way = 0.0;
    float needles_ = 0.0;
    for (uint k = 0u; k < 4u; k++) {
        uint2 at = uint2(level_at(l - 1)) + id.xy * 2u + uint2(k & 1u, k >> 1);
        float4 v = pictures[at];
        sum += float4(1.0, v.yzw) * v.x;
        way += (ways[at] * 2.0 - 1.0) * (v.x * v.w); needles_ += v.x * v.w;
    }
    ways[uint2(level_at(l)) + id.xy] = way / max(needles_, 1e-3) * 0.5 + 0.5;
    pictures[uint2(level_at(l)) + id.xy] = float4(sum.x / 4.0, sum.yzw / max(sum.x, 1e-3));
}
