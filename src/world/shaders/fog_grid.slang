// E4 (2026-12-22, the user: fog's benefit "comes mostly from the play of sunrays and projected shadows,
// scattered light around light sources (campfire)"): the haze and the mist near the eye as a grid in the
// view (as Assassin's Creed 4's, Wronski 2014, without blending frames: nothing lags). A thread a column
// of FOG_NX x FOG_NY, FOG_NZ cells out to fog.grid.x metres, closer together near the eye: each cell asks
// the sun or moon whether it reaches it (a ray, as the surfaces' shadows),
// and the light and what comes through are added up from the eye out. scene_shade reads one place of it a
// pixel (fog_near); past it the closed form (../shared/effect/fog.glsl) goes on.
// fog_volume: slice k the light met up to the cell's far side (times fog.grid.y), a: what comes through;
// the last slice the haze's colour that way (fog_far; no sky lookup a pixel).
// The fires' and lamps' glow is not in it (scene_shade's fog_glow: a pixel's own, no blocks); fog_smooth
// evens the columns out after it.
#include "lib/scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ground material, flags, atlas layers
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture3D<float4> fog_volume;
[[vk::binding(1, 0)]] ConstantBuffer<Top> top;
[[vk::binding(2, 0)]] Buffer<uint2> cells;
[[vk::binding(3, 0)]] Sampler3D<float> field;
[[vk::binding(4, 0)]] Buffer<uint4> list_shapes;
[[vk::binding(5, 0)]] Buffer<float4> planes;
struct Sun_Grid { // sun_lists.odin's
    float4 u;
    float4 v;
    uint4 dims;
    float4 scale;
};
[[vk::binding(6, 0)]] ConstantBuffer<Sun_Grid> sun_grid;
[[vk::binding(7, 0)]] Buffer<uint2> sun_cells;
[[vk::binding(8, 0)]] Buffer<uint> sun_ids;
#include "lib/lights.slang"
[[vk::binding(9, 0)]] ConstantBuffer<Lights> lights;
#include "lib/light.slang"
[[vk::binding(10, 0)]] ConstantBuffer<Light> light;
[[vk::binding(11, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(12, 0)]] StructuredBuffer<float4> materials;
#include "../../shared/effect/fog.glsl"
[[vk::binding(13, 0)]] ConstantBuffer<Fog> fog;
[[vk::binding(14, 0)]] StructuredBuffer<uint4> vis;

uint tile_count(uint cell) { return sun_cells[cell].y; }
uint tile_instance(uint cell, uint k) { return sun_ids[sun_cells[cell].x + k]; }
#include "lib/march.slang"

// (scene_shadow.slang's) the cell of the sun's grid a ray from o starts in, NONE: it can meet nothing
uint sun_cell(float3 o) {
    float2 c = floor(float2(dot(o, sun_grid.u.xyz) - sun_grid.u.w, dot(o, sun_grid.v.xyz) - sun_grid.v.w) * sun_grid.scale.x);
    if (any(c < 0.0) || any(c >= float2(sun_grid.dims.xy))) return NONE;
    return uint(c.y) * sun_grid.dims.x + uint(c.x);
}

// Whether the sun or moon reaches a place in the air
bool sun_at(float3 x, float3 to_sun, float3 inv_atlas) {
    x.y = max(x.y, 0.05); // (at the ground: the air just over it)
    uint cell = sun_cell(x);
    return cell == NONE || trace_instances(p.counts.x, cell, true, x, to_sun, 0.0, 1e30, true, 0.0, inv_atlas).inst == NONE;
}

float2 column_px(uint2 c) { return (float2(c) + 0.5) / float2(FOG_NX, FOG_NY) * p.size_time.xy; }
float3 column_way(uint2 c) {
    float2 uv = (2.0 * column_px(c) - p.size_time.xy) / p.size_time.y;
    return normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
}

// The shadow edges the 64 columns found, shared out evenly among them (a column can have none or six, and
// all wait for the one with the most: 2-3x the time)
#define STRETCHES (FOG_NZ / 2u)
groupshared uint g_found;
groupshared uint g_edges[64u * STRETCHES];  // column * STRETCHES + stretch, bit 31: its far end is in the sun
groupshared float g_edge[64u * STRETCHES]; // where it is (m)

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID, uint3 group: SV_GroupID, uint lane: SV_GroupIndex) {
    float2 size = p.size_time.xy, px = column_px(id.xy);
    float3 d = column_way(id.xy);
    float3 eye = p.eye.xyz, to_sun = light.sun.xyz;
    float3 inv_atlas = 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES);

    float3 horizon = fog.haze.x > 0.0 ? sky_air(normalize(float3(d.x, 0.02, d.z))) : 0.0;
    float sky_lum = max(dot(horizon, float3(0.2126, 0.7152, 0.0722)), 1e-30);
    float c = dot(d, to_sun);
    float haze_sun = fog.haze_air.y * fog_phase(fog.haze_air.z, fog.haze_air.w, c);
    fog_volume[uint3(id.xy, FOG_NZ)] = float4(horizon * (min(fog.haze.z, (fog.haze_air.x + haze_sun) / sky_lum) * fog.grid.y), 1.0);
    float3 mist_sun = fog.mist_open.rgb * fog_phase(fog.mist_key.w, fog.mist_sky.w, c);
    bool sun_on = to_sun.y > 0.0 && dot(light.sun_light.rgb, 1.0) > 0.0;

    // the farthest surface seen in the column and those beside it (the pixels blend them; every 8th pixel):
    // no rays for the air behind it
    float seen_to = 0.0;
    float2 block = size / float2(FOG_NX, FOG_NY);
    for (int j = 0; j < 36; j++) {
        int2 q = clamp(int2(px + (float2(j % 6, j / 6) - 2.5) * 0.8 * block), int2(0), int2(size) - 1);
        uint4 v = vis[uint(q.y) * uint(size.x) + uint(q.x)];
        seen_to = max(seen_to, v.y == NONE ? 1e9 : asfloat(v.x & 0x7fffffffu));
    }

    float3 sum = 0.0;
    float T = 1.0, t0 = 0.0, ground = fog_ground(eye.y, d.y);

    // the sun's part of the column (2026-12-22, the user: "moving circles ... facing the sun": a cell all lit
    // or all dark had drawn the houses' shadow edges as rings round the eye): a ray at every second cell's
    // far end, and between two that differ the edge itself, halving the stretch
    uint on = 0u, stretches = 0u; // bit i: the sun reaches the far end of cells 2i, 2i + 1
    bool lit_eye = sun_on && sun_at(eye, to_sun, inv_atlas);
    if (lane == 0u) g_found = 0u;
    GroupMemoryBarrierWithGroupSync();
    if (sun_on) {
        float end = min(ground, seen_to);
        while (stretches < STRETCHES && fog_slice_far(fog, float(2u * stretches)) < end) {
            if (sun_at(eye + d * min(fog_slice_far(fog, float(2u * stretches + 2u)), ground), to_sun, inv_atlas)) on |= 1u << stretches;
            stretches++;
        }
        uint turns = (on ^ ((on << 1u) | (lit_eye ? 1u : 0u))) & ((1u << stretches) - 1u);
        while (turns != 0u) {
            uint i = firstbitlow(turns), n;
            turns &= turns - 1u;
            InterlockedAdd(g_found, 1u, n);
            g_edges[n] = lane * STRETCHES + i + ((on >> i) << 31u);
        }
    }
    GroupMemoryBarrierWithGroupSync();
    for (uint n = lane; n < g_found; n += 64u) {
        uint e = g_edges[n] & 0x7fffffffu, of = e / STRETCHES, i = e % STRETCHES;
        bool far_on = (g_edges[n] >> 31u) != 0u;
        float3 way = column_way(group.xy * 8u + uint2(of % 8u, of / 8u));
        float a = fog_slice_far(fog, float(2u * i)), b = min(fog_slice_far(fog, float(2u * i + 2u)), fog_ground(eye.y, way.y));
        // as closely as it shows: the light the sun or moon adds in the stretch, as exposed (up to 2 halvings; fog_smooth hides the rest)
        float c = dot(way, to_sun), sunny = max(fog.haze_air.y * fog_phase(fog.haze_air.z, fog.haze_air.w, c), dot(fog.mist_open.rgb, float3(0.2126, 0.7152, 0.0722)) * fog_phase(fog.mist_key.w, fog.mist_sky.w, c));
        float shows = sunny * fog.grid.y * fog_through(fog, eye.y, way.y, a) * (1.0 - fog_through(fog, eye.y + way.y * a, way.y, b - a));
        for (int j = 0; j < 2 && shows > 0.002; j++, shows *= 0.5) {
            float m = 0.5 * (a + b);
            if (sun_at(eye + way * m, to_sun, inv_atlas) == far_on) b = m; else a = m;
        }
        g_edge[e] = 0.5 * (a + b);
    }
    GroupMemoryBarrierWithGroupSync();

    for (uint k = 0u; k < FOG_NZ; k++) {
        float far_ = fog_slice_far(fog, float(k + 1u)), t1 = max(min(far_, ground), t0), dt = t1 - t0;
        float y0 = eye.y + d.y * t0;
        float dh = fog_depth(fog.haze.xy, y0, d.y, dt), dm = fog_depth(fog.mist.xy, y0, d.y, dt);
        float tm = t0 + dt * (dm > dh ? fog_mist_place(fog.mist.xy, y0, d.y, dt) : 0.5); // (where its mist is)
        float3 x = eye + d * tm;
        float tau = dh + dm, met = T * (1.0 - exp(-tau));
        if (met > 1e-5) {
            x.y = max(x.y, 0.05); // (a cell part under the ground: the air just over it)
            float lit = !sun_on ? 0.0 : 0.5;
            uint i = k / 2u;
            if (i < stretches) {
                bool far_on = (on & (1u << i)) != 0u, near_on = i == 0u ? lit_eye : (on & (1u << (i - 1u))) != 0u;
                lit = far_on ? 1.0 : 0.0;
                if (near_on != far_on) {
                    float first = saturate((g_edge[lane * STRETCHES + i] - t0) / dt);
                    lit = near_on ? first : 1.0 - first;
                }
            }
            float3 of_haze = horizon * min(fog.haze.z, (fog.haze_air.x + haze_sun * lit) / sky_lum);
            float3 of_mist = fog.mist_sky.rgb + mist_sun * (lit * fog_sun(fog, x.y));
            sum += met / tau * (dh * of_haze + dm * of_mist);
            T *= exp(-tau);
        }
        fog_volume[uint3(id.xy, k)] = float4(min(sum * fog.grid.y, 6e4), T);
        t0 = far_ < ground ? far_ : t1;
    }
}
