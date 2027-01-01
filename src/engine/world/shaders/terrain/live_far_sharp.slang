// A slice into the store, sharpened once by about as much as reading between its squares will soften it. Packed: 6 bytes a square
#include "live_light.slang"
[[vk::binding(5, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> taken;
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> deeps;
[[vk::binding(3, 0)]] [[vk::image_format("unknown")]] RWTexture2D<float3> far_color; // (r11g11b10f)
[[vk::binding(4, 0)]] [[vk::image_format("unknown")]] RWTexture2D<uint> far_deep; // (r16ui): live_light's deep_code
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(p.size_time.xy) / 2, c = int2(id.xy);
    if (any(c >= size)) return;
    float4 m = taken[c], lo = m, hi = m, sum = 0.0;
    static const int2 BY[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };
    for (int k = 0; k < 4; k++) {
        float4 n = taken[clamp(c + BY[k], int2(0), size - 1)];
        sum += n; lo = min(lo, n); hi = max(hi, n);
    }
    float4 o = m + p.samples * (4.0 * m - sum); // (samples: how much)
    o = clamp(o, max(lo - 0.25 * (hi - lo), 0.0), hi + 0.25 * (hi - lo)); // no bright rims
    o.w = saturate(o.w);
    far_color[c + p.more.xy] = o.w > 0.0 ? o.rgb : float3(0.0);
    far_deep[c + p.more.xy] = deep_code(deeps[c], o.w, p.wave_at);
}
