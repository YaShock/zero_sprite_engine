// E4 (2026-12-19): the fires seen in each pixel (../shared/effect/fire.glsl's fire_march), up to the
// surface the pixel shows: their light (times FIRE_STORE) and how much of the light behind they let
// through. scene_shade puts them over the pixel's own light (p.counts.z & 64). Half resolution: a
// thread a 2x2 block, its ray through the block's top left pixel (scene_shade blends the four round
// each pixel, those at its own depth). Every block is tested against each fire's box; only those
// whose rays cross one march.
import glsl;
#include "lib/fire.slang"
#include "lib/blue_noise.slang"
#include "../../shared/effect/fog.glsl"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> fire_image;
[[vk::binding(1, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(2, 0)]] ConstantBuffer<Fire_Block> fires;
[[vk::binding(3, 0)]] ConstantBuffer<Fog> fog; // 2026-12-22: the haze and mist in front of the flames
#include "lib/lights.slang"
#include "lib/light_map.slang"
[[vk::binding(4, 0)]] ConstantBuffer<Lights> lights; // 2026-12-23: the fires' lights' glow in the air
[[vk::binding(5, 0)]] Sampler3D<float> light_map;

// The faint glow in the air close round a light (2026-12-23, lights.air: thin smoke, (1 - r² / R²)² of its
// density at r), t metres along the ray. That over r² has an exact sum: no steps. Even every way; one
// look at the light's map, where the ray passes nearest. The mist's part is off its density already (lights_pack)
float glow_sum(float3 a, float3 d, float t, float k, float size2) {
    float b = dot(a, d), h2 = dot(a, a) - b * b, far2 = 1.0 / k - h2;
    if (far2 <= 0.0) return 0.0;
    float reach = sqrt(far2), x0 = max(-reach, -b), x1 = min(reach, t - b); // (from where it passes nearest)
    if (x1 <= x0) return 0.0;
    h2 += size2;
    float h = sqrt(h2), s0 = x0 * x0, s1 = x1 * x1;
    return max(atan2((x1 - x0) * h, h2 + x0 * x1) / h - 2.0 * k * (x1 - x0) + k * k * (h2 * (x1 - x0) + (x1 * s1 - x0 * s0) / 3.0), 0.0);
}
// w: the last frame's over it (E5: upscale_blend's history follows its flicker)
float4 smoke_glow(float3 eye, float3 d, float t) {
    float3 all = 0.0, less = 0.0;
    for (uint bits = lights.count.z; bits != 0u; bits &= bits - 1u) {
        uint i = firstbitlow(bits);
        float3 a = lights.at[i].xyz - eye;
        float b = dot(a, d), k = lights.air[i].y;
        float sum = glow_sum(a, d, t, k, lights.axis[i].x);
        if (sum <= 0.0) continue;
        float reach = sqrt(1.0 / k - (dot(a, a) - b * b));
        float3 x = d * (b + clamp(0.0, max(-reach, -b), min(reach, t - b))) - a;
        float2 o = light_map_at(x) * 0.5 + 0.5;
        float wall = light_map.SampleLevel(float3((o * float(LIGHT_MAP_N - 1u) + 0.5) / float(LIGHT_MAP_N), (float(lights.map[i].w) + 0.5) / float(MAX_LIGHTS)), 0.0);
        float3 c = lights.power[i].rgb * (saturate(1.2 + 4.0 * (wall - length(x))) * lights.air[i].x * lights.air[i].z * 0.0795775); // (1 / 4 pi)
        all += c * sum;
        if (lights.glow_was.w > 0.0 && i == lights.glow_light.x) less = c * (sum - lights.glow_was.w * glow_sum(lights.glow_was.xyz - eye, d, t, k, lights.axis[i].x));
    }
    return float4(all, all.r > 0.0 ? clamp(1.0 - less.r / all.r, 0.0, 2.0) : 1.0);
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    uint2 px = id.xy * 2u;
    if (any(float2(px) >= size)) return;
    float2 uv = (2.0 * (float2(px) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    uint4 v = vis[px.y * uint(size.x) + px.x];
    float tmax = v.y == 0xffffffffu ? 1e9 : asfloat(v.x & 0x7fffffffu);
    // (each pixel starts a fraction of a step in: blue noise (lib/blue_noise.slang), fixed: no shimmer;
    // interleaved gradient noise drew diagonal hatching over the flames' thin edges)
    float jitter = blue_noise(int2(id.xy)).x;
    float3 light = 0.0;
    float T = 1.0;
    for (uint k = 0u; k < fires.count.x; k++) {
        uint i = fires.order[k >> 2][k & 3u];
        float4 r = fire_any_march(fires, i, p.eye.xyz - fires.place[i].xyz, d, tmax, p.size_time.z, jitter);
        if ((p.counts.z & 128u) != 0u) r.rgb *= fog_through(fog, p.eye.y, d.y, length(fires.place[i].xyz - p.eye.xyz));
        light += T * r.rgb;
        T *= r.a;
    }
    float gain = fires.count.y != 0u ? asfloat(fires.count.y) : 1.0; // the menu's Flame exposure (the drawn flames only)
    light *= gain;
    // the glow in the air, behind the flames: under them in the image, on its own (eye_apply adds it to the
    // finished picture: in the pixel's own light it had dimmed the sky behind it and gone grey over dark ground)
    if (lights.count.z != 0u) {
        float4 glow = smoke_glow(p.eye.xyz, d, min(tmax, 1e4));
        fire_image[uint2(id.x, id.y + (uint(size.y) + 1u) / 2u)] = float4(T * glow.rgb * FIRE_STORE, glow.w);
    }
    fire_image[id.xy] = float4(light * FIRE_STORE, T);
}
