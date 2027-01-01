// The farthest thing found in each 8 x 8 pixels: what lies wholly behind that isn't drawn (live_seen)
#include "live_ground.slang"
[[vk::binding(1, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> hides;
groupshared float most[64];
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID, uint i : SV_GroupIndex, uint3 g : SV_GroupID) {
    int2 c = min(int2(id.xy), int2(p.size_time.xy) - 1);
    most[i] = abs(found[c]);
    GroupMemoryBarrierWithGroupSync();
    if (i > 0u) return;
    float m = 0.0;
    for (int k = 0; k < 64; k++) m = max(m, most[k]);
    hides[g.xy] = m;
}
