// ADD: a picture into the sum of the clean one (in light). Else: how far the picture is off the clean one, and how much that
// changed since the frame before (what the eye sees as flicker), in display levels
#include "ground.slang"
[[vk::binding(2, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(3, 0)]] RWStructuredBuffer<float4> sums; // rgb: the sum; w: the last frame's error
#ifndef ADD
[[vk::binding(4, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(5, 0)]] RWStructuredBuffer<uint> counts; // ground pixels; changed by over 50 levels; over 20; the change, summed; the error, summed (x 16)
#endif
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    uint i = id.y * uint(p.size_time.x) + id.x;
    float3 c = frame_image[id.xy].rgb;
#ifdef ADD
    sums[i].rgb += pow(c, 2.2) / 16.0;
#else
    static const float3 LUMA = float3(0.2126, 0.7152, 0.0722);
    float e = 255.0 * (dot(c, LUMA) - dot(pow(sums[i].rgb, 1.0 / 2.2), LUMA)), change = abs(e - sums[i].w);
    sums[i] = float4(0, 0, 0, e);
    if (found[id.xy] >= NONE_T) return;
    InterlockedAdd(counts[0], 1u);
    if (change > 50.0) InterlockedAdd(counts[1], 1u);
    if (change > 20.0) InterlockedAdd(counts[2], 1u);
    InterlockedAdd(counts[3], uint(change * 16.0));
    InterlockedAdd(counts[4], uint(abs(e) * 16.0));
#endif
}
