// The goblin banners' five signs painted once, at the start (../shared/surface/banner.glsl), side by side
// (scene_faces reads them). z: 0 the texel's own size, 1 and 2 its mean over 4 and 16 texels, for afar.
import glsl;
#include "../../shared/surface/banner.glsl"
[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture3D<float4> signs;

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint3 size;
    signs.GetDimensions(size.x, size.y, size.z);
    if (id.x >= size.x || id.y >= size.y) return;
    uint wide = size.x / 5u;
    float2 cell = float2(id.x % wide, id.y) + 0.5, one = 1.0 / float2(wide, size.y);
    int n = id.z == 0u ? 2 : id.z == 1u ? 4 : 6;
    float reach = id.z == 0u ? 1.0 : id.z == 1u ? 4.0 : 16.0;
    float4 sum = 0.0;
    for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        float2 q = saturate((cell + ((float2(x, y) + 0.5) / float(n) - 0.5) * reach) * one);
        sum += banner_paint(int(id.x / wide), float2(q.x * 2.0 - 1.0, q.y));
    }
    signs[id] = sum / float(n * n) + float4(0, 0, 0, 0.5);
}
