// The frame's distances for the engine's looks over the world (src/engine/world/depth.odin): per pixel of
// the frame, the distance along the camera's ray to what scene_resolve (or scene_march) found in
// the view's pixel under it, 1e30 where nothing; the engine writes them as the picture's depth.
// The view may be smaller than the frame (the upscaler), and under the temporal upscaler moved by
// its jitter, which this leaves out: the depth is off by up to a view pixel at edges.
struct Push {
    uint4 size; // x, y: the view's (vis); z, w: the frame's
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> distance;

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (any(id.xy >= p.size.zw)) return;
    uint2 v = min(uint2((float2(id.xy) + 0.5) * float2(p.size.xy) / float2(p.size.zw)), p.size.xy - 1u);
    uint4 hit = vis[v.y * p.size.x + v.x];
    distance[id.xy] = hit.y == 0xffffffffu ? 1e30 : asfloat(hit.x & 0x7fffffffu);
}
