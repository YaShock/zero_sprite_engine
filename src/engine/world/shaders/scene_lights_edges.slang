// E3: the lights' shadow rays scene_lights left (lib/lights_trace.slang), one listed pixel a thread
#include "lib/lights_trace.slang"
[[vk::binding(7, 0)]] RWStructuredBuffer<uint> light_mask;
[[vk::binding(8, 0)]] StructuredBuffer<uint> edge_list;

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= edge_list[3]) return;
    uint i = edge_list[4u + 2u * id.x], want = edge_list[5u + 2u * id.x];
    uint w = uint(p.size_time.x);
    float3 x, n;
    lights_surface(uint2(i % w, i / w), x, n);
    light_mask[i] |= lights_trace(x, n, want);
}
