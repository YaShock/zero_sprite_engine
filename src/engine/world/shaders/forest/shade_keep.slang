// A level of the forest's shade as it is read: heights weighed by how much stands there, so that a mean of four is one too. ground.x: the level
#include "push.slang"
[[vk::binding(0, 0)]] Texture2D<float4> drawn;
[[vk::binding(1, 0)]] [[vk::image_format("rgba16")]] RWTexture2D<float4> shade;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy >= 1024u)) return;
    float4 v = drawn.Load(int3(id.xy, 0));
    uint l = uint(p.ground.x);
    shade[id.xy + uint2(0u, l * 1024u)] = float4(v.r, v.r * v.a, v.g, v.g * v.b);
}
