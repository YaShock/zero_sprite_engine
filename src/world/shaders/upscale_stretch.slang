// E5 (2026-12-23): the picture drawn at a smaller size stretched over the whole frame, smoothly between its
// pixels, nothing more: what the upscaler has to beat, and the frame's cost without one.
struct Push {
    float4 size; // the frame's, the drawn picture's
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] Sampler2D<float4> low; // only its corner p.size.zw is drawn

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size.xy)) return;
    float2 n; low.GetDimensions(n.x, n.y);
    float2 at = clamp(0.5 * p.size.zw + (float2(id.xy) + 0.5 - 0.5 * p.size.xy) * (p.size.w / p.size.y), 0.5, p.size.zw - 0.5);
    frame_image[id.xy] = low.SampleLevel(at / n, 0.0);
}
