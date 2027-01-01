// E5: the built picture onto the frame, sharpened (FSR 1's RCAS: as much as the four pixels beside it allow
// without ringing), then the frame's dither (eye_apply's: the history averaged its own away).
#include "lib/upscale.slang"
struct Push {
    float4 size; // the frame's; z: the sharpening, 0 none..1 the most
};
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] Sampler2D<float4> now; // (texture reads: faster than an image's here)
[[vk::binding(1, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;

uint dither_hash(uint x) { // Wellons' lowbias32
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return x;
}
float3 dither(float3 v, uint2 px) {
    uint h1 = dither_hash(px.x + 65536u * px.y), h2 = dither_hash(h1), h3 = dither_hash(h2);
    uint3 h = uint3(h1, h2, h3);
    float3 n = (float3(h & 0xffffu) + float3(h.yzx >> 16)) / 65536.0 - 1.0;
    float3 room = min(1.0, min(v, 1.0 - v) * 255.0);
    return v + n * room / 255.0;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    int2 q = int2(id.xy), last = int2(p.size.xy) - 1;
    if (any(q > last)) return;
    float3 e = saturate(now.Load(int3(q, 0)).rgb);
    if (p.size.z > 0.0) {
        float3 b = saturate(now.Load(int3(max(q - int2(0, 1), 0), 0)).rgb), d = saturate(now.Load(int3(max(q - int2(1, 0), 0), 0)).rgb);
        float3 f = saturate(now.Load(int3(min(q + int2(1, 0), last), 0)).rgb), h = saturate(now.Load(int3(min(q + int2(0, 1), last), 0)).rgb);
        float3 lo = min(min(b, d), min(f, h)), hi = max(max(b, d), max(f, h));
        float3 low = min(lo, e) / max(4.0 * hi, 1e-4), high = (1.0 - max(hi, e)) / min(4.0 * lo - 4.0, -1e-4);
        float3 l = max(-low, high);
        float lobe = max(-0.1875, min(max(l.r, max(l.g, l.b)), 0.0)) * p.size.z;
        e = (lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0);
    }
    frame_image[q] = float4(dither(saturate(e), id.xy), 1.0);
}
