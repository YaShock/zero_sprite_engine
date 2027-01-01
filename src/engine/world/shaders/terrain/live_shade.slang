// The picture: what was drawn, else what the far circle shows there, else sky; haze; a pixel's samples summed, the last one writes
#include "live_light.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(3, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(4, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(5, 0)]] Sampler2D<float3> far_color;
[[vk::binding(6, 0)]] Texture2D<uint> far_deep;
[[vk::binding(7, 0)]] StructuredBuffer<Slice> slices;
static const float2 SLICE = float2(288.0, 0.0); // squares across

// Where a place is in a slice's picture (squares from its corner); behind it or outside: false
bool in_slice(Slice s, float3 z, float3 x, float3 at, out float2 q, out float deep) {
    float3 v = at - s.at.xyz;
    deep = dot(v, z);
    q = float2(0.5 * SLICE.x + dot(v, x) / deep * s.at.w, 0.5 * s.how.w - (v.y / deep - s.how.z) * s.at.w);
    return deep > 0.0 && all(q >= 0.5) && q.x <= SLICE.x - 0.5 && q.y <= s.how.w - 0.5;
}
// Over what is behind it: rgb, and how much still shows through
float4 far_circle(float3 d, float3 sky) {
    float3 col = 0.0;
    float open = 1.0;
    float turn = atan2(d.z, d.x) / 6.2831853;
    int i = int(floor((turn - floor(turn)) * float(SLICES))) % SLICES;
    float3 z, x;
    slice_axes(i, z, x);
    float along = dot(d, z);
    for (int k = 0; k < SHELLS && open > 0.004; k++) {
        Slice s = slices[k * SLICES + i];
        if (s.at.w <= 0.0) continue;
        float at_eye = dot(s.at.xyz - p.eye.xyz, z), t = 1.4 * FROM * float(1u << uint(k)) / along;
        // the ray's place in the picture moves with how far off what it shows is: followed a few steps
        float2 q, between = circle_between(k); float deep, seen = 0.0;
        bool inside = false;
        for (int n = 0; n < 4; n++) {
            inside = in_slice(s, z, x, p.eye.xyz + d * t, q, deep);
            if (!inside) break;
            uint there = far_deep.Load(int3(int2(q + s.how.xy), 0));
            if (there == 0u) break;
            float t1 = (deep_of(there, between) + at_eye) / along;
            seen = t1;
            if (abs(t1 - t) < 0.001 * t) { t = t1; break; }
            t = t1;
        }
        if (!inside) continue;
        float2 size; far_color.GetDimensions(size.x, size.y);
        float2 at = q + s.how.xy - 0.5, w = at - floor(at);
        int3 b = int3(int2(floor(at)), 0);
        float4 share = float4(far_deep.Load(b) >> 12, far_deep.Load(b + int3(1, 0, 0)) >> 12, far_deep.Load(b + int3(0, 1, 0)) >> 12, far_deep.Load(b + int3(1, 1, 0)) >> 12) / 15.0;
        float4 c = float4(far_color.SampleLevel((q + s.how.xy) / size, 0.0), lerp(lerp(share.x, share.y, w.x), lerp(share.z, share.w, w.x), w.y));
        if (c.w <= 0.004) continue;
        float3 through = air(d, seen > 0.0 ? seen : t);
        col += open * (c.rgb * through + sky * c.w * (1.0 - through)) * (p.more.x == 2 ? float3(1.35, 0.75, 1.0 + 0.25 * float(k)) : float3(1.0));
        open *= 1.0 - c.w;
    }
    return float4(col, open);
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    float3 d = ray_of(float2(id.xy)), sky = sky_of(d), col = sky;
    float t = found[id.xy];
    if (t < NONE_T) {
        col = lit(d, t);
        col = lerp(sky, col, air(d, t));
    } else if (p.more.x > 0) {
        float4 f = far_circle(d, sky);
        col = f.rgb + f.w * sky;
    }
    col = saturate(col / (1.0 + 0.25 * col));
    uint i = id.y * uint(p.size_time.x) + id.x;
    float3 sum = p.more.y == 0 ? col : sums[i].rgb + col;
    sums[i] = float4(sum, 0.0);
    if (float(p.more.y) == p.samples - 1.0) frame_image[id.xy] = float4(pow(sum / p.samples, 1.0 / 2.2), 1.0);
}
