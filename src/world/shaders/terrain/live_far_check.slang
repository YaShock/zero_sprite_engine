// The far circle against drawing everything. ADD: a picture into the sum of the clean one (16 samples). MASK: which pixels are far
// ground or things (from the all-drawn picture's distances). Else: a picture against the clean one, there only: how far off, and how
// much that changed since the frame before (what the eye sees as flicker), in display levels
#include "live_ground.slang"
[[vk::binding(1, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(3, 0)]] RWStructuredBuffer<float4> clean; // rgb: the sum; w: far pixel
[[vk::binding(4, 0)]] RWStructuredBuffer<float2> before; // each way's last error
[[vk::binding(5, 0)]] RWStructuredBuffer<uint> counts; // a way's 8: pixels; off by over 50; over 20; changed by over 50; over 20; the change, the error (x 16)
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    uint i = id.y * uint(p.size_time.x) + id.x;
    float3 c = frame_image[id.xy].rgb;
#if defined(ADD)
    clean[i] = float4((p.more.x == 0 ? 0.0 : clean[i].rgb) + pow(c, 2.2) / 16.0, 0.0);
#elif defined(MASK)
    float t = abs(found[id.xy]);
    clean[i].w = t > p.wave_t && t < 1e29 ? 1.0 : 0.0; // (wave_t: from how far on)
#else
    static const float3 LUMA = float3(0.2126, 0.7152, 0.0722);
    uint way = uint(p.more.x), k = way * 8u;
    float e = 255.0 * (dot(c, LUMA) - dot(pow(clean[i].rgb, 1.0 / 2.2), LUMA)), change = abs(e - before[i][way]);
    before[i][way] = e;
    if (clean[i].w == 0.0) return;
    InterlockedAdd(counts[k], 1u);
    if (abs(e) > 50.0) InterlockedAdd(counts[k + 1u], 1u);
    if (abs(e) > 20.0) InterlockedAdd(counts[k + 2u], 1u);
    if (change > 50.0) InterlockedAdd(counts[k + 3u], 1u);
    if (change > 20.0) InterlockedAdd(counts[k + 4u], 1u);
    InterlockedAdd(counts[k + 5u], uint(change * 16.0));
    InterlockedAdd(counts[k + 6u], uint(abs(e) * 16.0));
#endif
}
