// The meadow's light: the sun as far as its two pictures say it arrives, the sky less the deeper in it, what the blades pass on to one another
#include "wood.slang"
[[vk::binding(6, 0)]] ConstantBuffer<Light> light;
[[vk::binding(7, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(8, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(9, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> what_seen;
[[vk::binding(10, 0)]] Texture2D<float> deep;
[[vk::binding(11, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> sun_near;
[[vk::binding(12, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(13, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(14, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> sun_far;
#include "../lib/light.slang"
#include "../lib/meadow_light.slang"
static const float PI = 3.14159265, SUN_SIDE = 8192.0;
float sun_at(float3 x, float2 px) {
    float turn = grain(px) * 2.0 * PI, lit = 0.0;
    for (int k = 0; k < 2; k++) {
        float4 of = k == 0 ? wood.meadow.near_ : wood.meadow.far_;
        float texel = 2.0 * of.w / SUN_SIDE;
        float3 v = x - wood.sun_ahead.xyz * (0.004 + 0.7 * texel) - of.xyz;
        float2 q = float2(dot(v, wood.sun_right.xyz), -dot(v, wood.sun_up.xyz)) / of.w * 0.5 + 0.5;
        if (any(q < 0.002) || any(q > 0.998)) continue;
        float z = 0.5 - 0.5 * dot(v, wood.sun_ahead.xyz) / wood.sun_ahead.w;
        for (int i = 0; i < 4; i++) {
            float r = sqrt((float(i) + 0.5) / 4.0), a = turn + float(i) * 2.399963;
            int2 t = clamp(int2(q * SUN_SIDE + float2(cos(a), sin(a)) * r * max((0.003 + wood.meadow.ends.z) / texel, 0.8)), 0, int(SUN_SIDE) - 1);
            uint s = k == 0 ? sun_near[t] : sun_far[t];
            lit += asfloat(s) > z ? 0.0 : 0.25;
        }
        return lerp(1.0, lit, wood.meadow.ends.w);
    }
    return 1.0;
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    Meadow m = wood.meadow;
    float2 uv = (2.0 * (float2(id.xy) + 0.5 + float2(p.right.w, p.up.w)) - size) / size.y;
    float3 ray = p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y, d = normalize(ray), v = -d, L = light.sun.xyz, col, sunlight = light.sun_light.rgb / PI;
    uint what = what_seen[id.xy];
    if (what != 0u) {
        float3 x = p.eye.xyz + ray * (NEAR / deep[id.xy] / p.forward.w);
        Meadow_Shape at = meadow_shape(m, x.xz);
        col = meadow_blade_lit(m, what, v, L, sunlight, sun_at(x, float2(id.xy)), exp(-m.light.x * max(at.high - x.y, 0.0)));
    } else if (d.y < 0.0) {
        float3 x = p.eye.xyz + d * (-p.eye.y / d.y);
        float side = wood.litter.w - max(abs(x.x), abs(x.z)), there = saturate(0.7 * side - 1.6 * field_noise(x.xz * 1.1) + 0.6);
        float high = there > 0.0 ? meadow_shape(m, x.xz).high * there : 0.0, open = exp(-m.light.x * high);
        col = meadow_ground_lit(m, x.xz, L, sunlight, sun_at(x, float2(id.xy)), open, wood.litter.rgb, there);
    } else col = sky_light(d);
    uint i = id.y * uint(size.x) + id.x;
    float3 sum = p.more.z == 0 ? display_value(col) : sums[i].rgb + display_value(col);
    sums[i] = float4(sum, 0.0);
    if (float(p.more.z) == p.size_time.w - 1.0) frame_image[id.xy] = float4(sum / p.size_time.w, 1.0);
}
