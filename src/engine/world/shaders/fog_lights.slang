// The lights' maps for their glow in the mist (lib/light_map.slang): from each light a ray a texel to the
// first thing its light meets, at most its range, by the surfaces' own shadow rays (lib/lights_trace.slang:
// the same shapes, starting as far off the light as those stop short of it).
#include "lib/lights_trace.slang"
#include "lib/light_map.slang"
[[vk::binding(7, 0)]] [[vk::image_format("r32f")]] RWTexture3D<float> light_map;

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint i = uint(lights.map_at[MAX_LIGHTS - 1u - id.y / LIGHT_MAP_N].w); // (world/fog.odin's glow_maps: those that changed and have no shape map)
    uint2 c = uint2(id.x, id.y % LIGHT_MAP_N);
    float3 d = light_map_way(float2(c) / float(LIGHT_MAP_N - 1u) * 2.0 - 1.0);
    float3 inv_atlas = 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES);
    g_lights_pass = true;
    float from = light_skip(i, -d), range = lights.at[i].w;
    light_map[uint3(c, lights.map[i].w)] = from >= range ? range : from + trace_instances(p.counts.x, NONE, true, lights.at[i].xyz + d * from, d, 0.0, range - from, false, 0.0, inv_atlas).t;
}
