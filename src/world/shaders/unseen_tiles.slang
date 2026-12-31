// The furthest depth (reversed: the least) of each 8 x 8 pixels drawn so far, and of each 32 x 32 (unseen.slang)
[[vk::binding(0, 0)]] Sampler2D<float> depth;
[[vk::binding(1, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> tiles;
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> tiles4;
struct Push { float4 size; }; // the drawn picture's; zw: 1 / the image's
[[vk::push_constant]] ConstantBuffer<Push> p;

groupshared float least[16];

[shader("compute")]
[numthreads(4, 4, 1)]
void main(uint3 id: SV_DispatchThreadID, uint3 group: SV_GroupID, uint nr: SV_GroupIndex) {
    float m = 1.0;
    float2 last = p.size.xy - 1.0;
    [unroll] for (uint y = 0u; y < 4u; y++) [unroll] for (uint x = 0u; x < 4u; x++) {
        float4 g = depth.Gather(min(float2(id.xy * 8u + 2u * uint2(x, y)) + 1.0, last) * p.size.zw);
        m = min(m, min(min(g.x, g.y), min(g.z, g.w)));
    }
    tiles[id.xy] = m;
    least[nr] = m;
    GroupMemoryBarrierWithGroupSync();
    if (nr == 0u) {
        for (uint i = 1u; i < 16u; i++) m = min(m, least[i]);
        tiles4[group.xy] = m;
    }
}
