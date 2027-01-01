// A slice of the far circle: 2 x 2 samples a square of what was drawn for it, lit; the share that is anything at all; how deep
#include "live_light.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(3, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> far_color; // the colour times the share (sharpened into the store by live_far_sharp)
[[vk::binding(4, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> deeps; // along the slice's middle; 0: nothing
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(p.size_time.xy) / 2, c = int2(id.xy);
    if (any(c >= size)) return;
    float4 sum = 0.0;
    float deep = 1e30;
    for (int k = 0; k < 4; k++) {
        int2 q = c * 2 + int2(k & 1, k >> 1);
        float t = found[q];
        if (t >= NONE_T) continue;
        float3 d = ray_of(float2(q)), col = lit(d, t);
        sum += float4(col, 1.0) * 0.25;
        deep = min(deep, t * dot(d, p.forward.xyz));
    }
    far_color[c] = sum;
    deeps[c] = sum.w > 0.0 ? deep : 0.0;
}
