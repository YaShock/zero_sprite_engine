// The ground along each pixel's ray. LID: from where the lid is drawn (way A); else from the blocks' distances (way B)
#include "ground.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> starts;
[[vk::binding(3, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
#ifdef COUNT
[[vk::binding(4, 0)]] RWStructuredBuffer<uint> counts; // steps, pixels, the most
#endif
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    float3 d = ray_of(float2(id.xy));
    uint steps = 0u;
#ifdef LID
    float t = starts[id.xy];
    if (t > 0.0) t = march(p.eye.xyz, d, t * 0.9999, 1, steps);
    else t = p.more.y == 1u ? march(p.eye.xyz, d, 0.0, 1, steps) : NONE_T; // (the eye under the lid)
#else
    float t = starts[id.xy / 8u];
    if (t < NONE_T) t = march(p.eye.xyz, d, t, 2, steps);
#endif
    found[id.xy] = t;
#ifdef COUNT
    InterlockedAdd(counts[0], steps); InterlockedAdd(counts[1], 1u); InterlockedMax(counts[2], steps);
#endif
}
