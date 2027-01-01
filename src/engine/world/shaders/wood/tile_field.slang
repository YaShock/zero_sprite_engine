// The meadow in the picture: near blades lit by themselves, all the rest read from the piece's pictures
#include "wood.slang"
[[vk::binding(6, 0)]] ConstantBuffer<Light> light;
[[vk::binding(7, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(8, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(9, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> what_seen;
[[vk::binding(10, 0)]] Texture2D<float> deep;
[[vk::binding(11, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> sun_seen;
[[vk::binding(12, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(13, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(14, 0)]] Sampler2DArray<float4> seen;
#include "../lib/light.slang"
#include "../lib/meadow_light.slang"
#include "../lib/meadow_sun.slang"
#include "../lib/meadow_seen.slang"
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    Meadow m = wood.meadow;
    float2 uv = (2.0 * (float2(id.xy) + 0.5 + float2(p.right.w, p.up.w)) - size) / size.y;
    float3 ray = p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y, d = normalize(ray), L = light.sun.xyz, col;
    uint what = what_seen[id.xy];
    if (what != 0u) {
        float3 x = p.eye.xyz + ray * (NEAR / deep[id.xy] / p.forward.w);
        x.xz += float2(tile_moved(x.xz)) * m.blade.z;
        float top = seen.SampleLevel(float3(x.xz / MEADOW_TILE, float(TILE_ROWS * TILE_ROUND)), 4.0).a + 0.2; // the grass about it
        col = meadow_blade_lit(m, what, -d, L, light.sun_light.rgb / 3.14159265, tile_sun(sun_seen, x, L, grain(float2(id.xy))), exp(-m.light.x * max(top - x.y, 0.0)));
    } else if (d.y < 0.0) {
        float3 g = p.eye.xyz + ray * (-p.eye.y / ray.y);
        float side = wood.litter.w - max(abs(g.x), abs(g.z)), there = saturate(0.7 * side - 1.6 * field_noise(g.xz * 1.1) + 0.6);
        col = 0.0;
        if (there > 0.0) col = meadow_seen(m, seen, p.eye.xyz, ray, p.right.xyz * (2.0 / size.y), p.up.xyz * (-2.0 / size.y), grain(float2(id.xy))) * (2.0 / light.display.y);
        if (there < 1.0) col = lerp(wood.litter.rgb * (light.sun_light.rgb / 3.14159265 * L.y + pbr_sh(float3(0, 1, 0), 0)), col, there);
    } else col = sky_light(d);
    uint i = id.y * uint(size.x) + id.x;
    float3 sum = p.more.z == 0 ? display_value(col) : sums[i].rgb + display_value(col);
    sums[i] = float4(sum, 0.0);
    if (float(p.more.z) == p.size_time.w - 1.0) frame_image[id.xy] = float4(sum / p.size_time.w, 1.0);
}
