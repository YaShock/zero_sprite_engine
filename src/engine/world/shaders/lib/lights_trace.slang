// E3: the point and spot lights' hard shadows: per visible pixel, a ray to each light that reaches
// it (lib/lights.slang), exact through every shape (the instances' groups first, as the GI's rays);
// the lights it sees as bits (light i: bit i) in light_mask, which scene_shade reads.
// Two passes (E3 speed-up): scene_lights_half traces every 2nd pixel each way (its lit lights and
// the ones it traced: `half`); scene_lights then takes a pixel's light from the samples round it
// where they agree and lie on its surface, and traces it only where they don't (shadow edges,
// the rim of a shape, a light's reach or cone): the same mask as tracing every pixel, but for
// shadows thinner than 2 pixels.
#include "scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ground material, flags, atlas layers
    float4 ground;    // half size x, z, voxel
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] ConstantBuffer<Top> top;
[[vk::binding(2, 0)]] Buffer<uint2> cells;
[[vk::binding(3, 0)]] Sampler3D<float> field;
[[vk::binding(4, 0)]] Buffer<uint4> list_shapes;
[[vk::binding(5, 0)]] Buffer<float4> planes;
#include "lights.slang"
[[vk::binding(6, 0)]] ConstantBuffer<Lights> lights;

uint tile_count(uint tile) { return 0u; } // no camera tiles: every ray goes through the groups
uint tile_instance(uint tile, uint k) { return NONE; }
static uint g_grids = 0u; // LIT_GRIDS: the walls, the roofs and what stands in the room alone
#define GRID_BASE g_grids
#include "march.slang"

// The visible point at pixel q and its normal (towards the eye); false: the sky
bool lights_surface(uint2 q, out float3 x, out float3 n) {
    float2 size = p.size_time.xy;
    uint4 v = vis[q.y * uint(size.x) + q.x];
    x = 0.0; n = 0.0;
    if (v.y == NONE) return false;
    float2 uv = (2.0 * (float2(q) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    n = unpack_normal(v.w);
    if (dot(n, d) > 0.0) n = -n;
    x = p.eye.xyz + d * asfloat(v.x & 0x7fffffffu);
    return true;
}

// Every light, as bits
uint lights_all() { return lights.count.x >= 32u ? 0xffffffffu : (1u << lights.count.x) - 1u; }

// Of the lights in `tile`, the ones that reach x (facing n), as bits
uint lights_reaching(float3 x, float3 n, uint tile) {
    uint m = 0u;
    while (tile != 0u) {
        uint k = firstbitlow(tile);
        tile &= tile - 1u;
        float3 L; float dist;
        float3 e = light_irradiance(k, x, L, dist);
        if (max(e.r, max(e.g, e.b)) * dot(n, L) > 0.0) m |= 1u << k; // within its radius, facing it
    }
    return m;
}

// Of the lights in `want`, the ones x sees (a shadow ray each)
uint lights_trace(float3 x, float3 n, uint want) {
    float3 o = x + n * 2e-3; // off the surface (exact hits: as the sun's shadow)
    float3 inv_atlas = 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES);
    uint m = 0u;
    float3 q = float3(dot(lights.room[0].xyz, o) + lights.room[0].w, dot(lights.room[1].xyz, o) + lights.room[1].w, dot(lights.room[2].xyz, o) + lights.room[2].w);
    bool inside = lights.room[1].y != 0.0 && all(abs(q) <= 1.0), here = inside && (lights.glow_light.z & 0x80000000u) != 0u;
    g_lights_pass = true; // (the fire's own wood casts none of its light's shadows: lib/scene.slang's INSTANCE_LIGHTS_PASS)
    while (want != 0u) {
        uint k = firstbitlow(want);
        want &= want - 1u;
        float3 L; float dist;
        light_irradiance(k, x, L, dist);
        g_skip = NONE;
        if (((lights.glow_light.w >> k) & 1u) != 0u) { // E6 step 4: in the room: its own house first, on its few shapes, then the rest without it
            if (inside && room_shadowless(lights.glow_light.z)) { m |= 1u << k; continue; }
            g_grids = LIT_GRIDS;
            bool blocked = instance_blocks(room_house(lights.glow_light.z), o, L, dist - light_skip(k, L), inv_atlas);
            g_grids = 0u;
            if (blocked) continue;
            if (here) { m |= 1u << k; continue; } // nothing else is in there
            g_skip = room_house(lights.glow_light.z);
        }
        if (trace_instances(p.counts.x, NONE, true, o, L, 0.0, dist - light_skip(k, L), true, 0.0, inv_atlas).inst == NONE) m |= 1u << k;
    }
    return m;
}
