// The found ground in plain light, the same for all ways: sun and sky on a simple rock, grass and snow, haze
#include "ground.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(3, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    float3 d = ray_of(float2(id.xy)), sun = normalize(float3(0.6, 0.5, 0.35));
    float3 sky = lerp(float3(0.62, 0.72, 0.85), float3(0.22, 0.4, 0.75), saturate(d.y * 1.6)), col = sky;
    float t = found[id.xy];
    if (t < NONE_T) {
        float3 at = p.eye.xyz + d * t;
        int ring = ring_of(plan(at.xz));
        float w = share_of(ring, plan(at.xz)), s = cell_of(ring) * (1.0 + w);
        float3 n = normalize(float3(ground(at.xz - float2(s, 0)) - ground(at.xz + float2(s, 0)), 2.0 * s, ground(at.xz - float2(0, s)) - ground(at.xz + float2(0, s))));
        float3 grass = float3(0.16, 0.19, 0.07), rock = float3(0.27, 0.25, 0.22), snow = float3(0.75, 0.78, 0.82);
        float3 a = lerp(rock, grass, smoothstep(0.72, 0.88, n.y));
        a = lerp(a, snow, smoothstep(420.0, 520.0, at.y) * smoothstep(0.6, 0.8, n.y));
        col = a * (float3(2.6, 2.4, 2.1) * saturate(dot(n, sun)) + float3(0.45, 0.55, 0.75) * (0.5 + 0.5 * n.y));
        col = lerp(sky, col, exp(-t / 9000.0));
    }
    frame_image[id.xy] = float4(pow(saturate(col / (1.0 + 0.25 * col)), 1.0 / 2.2), 1.0);
}
