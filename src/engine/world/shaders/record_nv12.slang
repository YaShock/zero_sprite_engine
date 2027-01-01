// 2026-12-31: the finished picture as video wants it (src/engine/world/gpu/record.odin): NV12, a byte of light a pixel, then two of colour for each
// 2 x 2 of them; BT.709, 16 to 235. A thread does 4 x 2 pixels, so every word it writes is its own
struct Push { uint2 size; }; // a multiple of 4 wide, even high
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] RWStructuredBuffer<uint> bytes;

[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    uint2 at = id.xy * uint2(4, 2);
    if (any(at >= p.size)) return;
    uint light[2] = { 0u, 0u }, colour = 0u, row = p.size.x / 4u;
    for (uint half_ = 0u; half_ < 2u; half_++) {
        float3 sum = 0.0;
        for (uint k = 0u; k < 4u; k++) {
            uint2 q = uint2(half_ * 2u + (k & 1u), k >> 1u);
            float3 c = saturate(frame_image[at + q].rgb);
            sum += c;
            light[q.y] |= uint(16.5 + 219.0 * dot(c, float3(0.2126, 0.7152, 0.0722))) << (8u * q.x);
        }
        sum *= 0.25;
        float y = dot(sum, float3(0.2126, 0.7152, 0.0722));
        colour |= (uint(128.5 + 224.0 * (sum.b - y) / 1.8556) | uint(128.5 + 224.0 * (sum.r - y) / 1.5748) << 8u) << (16u * half_);
    }
    bytes[at.y * row + id.x] = light[0];
    bytes[(at.y + 1u) * row + id.x] = light[1];
    bytes[(p.size.y + id.y) * row + id.x] = colour;
}
