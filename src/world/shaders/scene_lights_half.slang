// E3: scene_lights' first pass: every 2nd pixel each way (lib/lights_trace.slang)
#include "lib/lights_trace.slang"
[[vk::binding(7, 0)]] RWStructuredBuffer<uint2> samples; // lit lights, traced lights

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint2 hs = (uint2(p.size_time.xy) + 1u) / 2u;
    if (any(id.xy >= hs)) return;
    float3 x, n;
    uint2 r = 0u;
    if (lights_surface(id.xy * 2u, x, n)) {
        r.y = lights_reaching(x, n, lights_all());
        r.x = lights_trace(x, n, r.y);
    }
    samples[id.y * hs.x + id.x] = r;
}
