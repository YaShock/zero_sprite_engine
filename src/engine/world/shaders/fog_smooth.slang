// The near grid's columns evened out (2026-12-22, the user: a "blocky aura", blocky godrays): each slice with
// its neighbours, 1 2 1 both ways (four reads between the cells), so a pixel's blend of four columns shows
// no blocks. The last slice (the sky's colour) too.
[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture3D<float4> fog_even;
[[vk::binding(1, 0)]] Sampler3D<float4> fog_volume;

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint3 n;
    fog_even.GetDimensions(n.x, n.y, n.z);
    float3 cell = 1.0 / float3(n);
    for (uint k = 0u; k < n.z; k++) {
        float3 at = (float3(id.xy, k) + 0.5) * cell;
        float4 sum = 0.0;
        for (int j = 0; j < 4; j++) sum += fog_volume.SampleLevel(at + float3((float2(j & 1, j >> 1) - 0.5) * cell.xy, 0.0), 0.0);
        fog_even[uint3(id.xy, k)] = 0.25 * sum;
    }
}
