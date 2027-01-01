// One of the piece's pictures, lit: colour times the exposure, half of it (sRGB), and how high what is seen there stands (m)
#define TILED
#include "wood.slang"
[[vk::binding(6, 0)]] ConstantBuffer<Light> light;
[[vk::binding(7, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(8, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(9, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> what_seen;
[[vk::binding(10, 0)]] Texture2D<float> deep;
[[vk::binding(11, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> sun_seen;
[[vk::binding(12, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(13, 0)]] [[vk::image_format("rgba8")]] RWTexture2DArray<float4> made;
#include "../lib/light.slang"
#include "../lib/meadow_light.slang"
#include "../lib/meadow_sun.slang"
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    uint size = uint(p.eye.w);
    if (any(id.xy >= size)) return;
    Meadow m = wood.meadow;
    float3 L = light.sun.xyz, v = -p.forward.xyz, sunlight = light.sun_light.rgb / 3.14159265, col;
    float2 q = (float2(id.xy) + 0.5 - float2(p.right.w, p.up.w)) * MEADOW_TILE / p.eye.w;
    uint what = what_seen[id.xy];
    float y = what != 0u ? deep[id.xy] : 0.0;
    float3 x = float3(q.x - p.eye.x * (y - p.eye.z), y, q.y - p.eye.y * (y - p.eye.z));
    float sun = tile_sun(sun_seen, x, L, grain(float2(id.xy))), open = exp(-m.light.x * max(meadow_shape(m, x.xz).high - y, 0.0));
    if (what != 0u) col = meadow_blade_lit(m, what, v, L, sunlight, sun, open);
    else col = meadow_ground_lit(m, x.xz, L, sunlight, sun, open, 0.0, 1.0);
    uint i = id.y * size + id.x;
    float4 sum = float4(col, y) + (p.more.z == 0 ? 0.0 : sums[i]);
    sums[i] = sum;
    if (float(p.more.z) < p.size_time.w - 1.0) return;
    sum /= p.size_time.w;
    float3 c = saturate(sum.rgb * light.display.y * 0.5);
    made[uint3(id.xy, uint(p.size_time.x))] = float4(select(c <= 0.0031308, 12.92 * c, 1.055 * pow(c, 1.0 / 2.4) - 0.055), sum.a);
}
