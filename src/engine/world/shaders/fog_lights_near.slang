// The lights' maps for their glow in the mist (lib/light_map.slang), for the lights that have a shape map
// (lib/lamp_maps.slang; 2026-12-24): what stands each way from the light is on that map's lists, few and
// known, so how far its light gets is their nearest, with no ray through the scene (fog_lights.slang's rays,
// for the other lights, had cost 0.25 ms a map: all wait for the slowest).
#include "lib/lights.slang"
[[vk::binding(0, 0)]] ConstantBuffer<Lights> lights;
#define LAMP_AT 1
#include "lib/lamp_maps.slang"
#include "lib/light_map.slang"
[[vk::binding(4, 0)]] [[vk::image_format("r32f")]] RWTexture3D<float> light_map;

// How far from l along d (unit) the first shape of a list is, at most `most`
float list_far(uint list, float3 l, float3 d, float most) {
    uint first = list & 0xffffffu, end = first + (list >> 24);
    for (uint k = first; k < end; k++) {
        uint2 id = lamp_ids[k];
        if (asfloat(id.y) > most) break; // this one and the rest are further
        uint e = id.x, at = e & 0x3fffffu, n = (e >> 22) & 0xffu;
        if ((e & 0x40000000u) == 0u) {
            float4 r0 = lamp_planes[at], r1 = lamp_planes[at + 1u], r2 = lamp_planes[at + 2u]; // a box's pairs of faces
            float3 qo = float3(dot(r0.xyz, l) + r0.w, dot(r1.xyz, l) + r1.w, dot(r2.xyz, l) + r2.w);
            float3 qd = float3(dot(r0.xyz, d), dot(r1.xyz, d), dot(r2.xyz, d));
            float3 inv = 1.0 / select(abs(qd) > 1e-7, qd, float3(1e-7)), mid = -qo * inv, r = abs(inv), lo = mid - r, hi = mid + r;
            float2 span = float2(max(0.0, max(lo.x, max(lo.y, lo.z))), min(most, min(hi.x, min(hi.y, hi.z))));
            for (uint i = at + 3u; i < at + 3u + n && span.x < span.y; i++) { // a convex shape's own
                float4 pl = lamp_planes[i];
                float a = pl.w - dot(pl.xyz, l), b = dot(pl.xyz, d);
                if (abs(b) < 1e-7) { if (a < 0.0) span.x = most; }
                else if (b < 0.0) span.x = max(span.x, a / b);
                else span.y = min(span.y, a / b);
            }
            if (span.x < span.y) most = span.x;
        } else { // where the way comes nearest to the shape's middle line, less the round before it
            float4 a = lamp_planes[at];
            float3 ba = lamp_planes[at + 1u].xyz - a.xyz, w = l - a.xyz;
            float bb = dot(ba, ba), db = dot(d, ba), dw = dot(d, w), bw = dot(ba, w), den = bb - db * db;
            float s = den > 1e-9 ? max((db * bw - bb * dw) / den, 0.0) : 0.0;
            float u = bb > 1e-9 ? saturate((db * s + bw) / bb) : 0.0;
            s = max(db * u - dw, 0.0);
            float3 q = w + d * s - ba * u;
            float in2 = a.w * a.w - dot(q, q);
            if (in2 > 0.0) most = min(most, max(s - sqrt(in2), 0.0));
        }
    }
    return most;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint i = uint(lights.map_at[id.y / LIGHT_MAP_N].w); // (world/fog.odin's glow_maps: those that changed)
    uint2 c = uint2(id.x, id.y % LIGHT_MAP_N);
    float3 d = light_map_way(float2(c) / float(LIGHT_MAP_N - 1u) * 2.0 - 1.0), l = lights.at[i].xyz;
    float2 uv = lamp_uv(d);
    uint2 t = min(uint2(uv * LAMP_SIDE), uint2(uint(LAMP_SIDE) - 1u));
    uint2 here = lamp_texels[lights.map[i].x - 1u + t.y * uint(LAMP_SIDE) + t.x];
    float far_ = list_far(here.x, l, d, min(lights.at[i].w, asfloat(here.y)));
    uint movers = lights.map[i].y;
    if (movers != 0u) {
        t = min(uint2(uv * LAMP_MOVE_SIDE), uint2(uint(LAMP_MOVE_SIDE) - 1u));
        far_ = list_far(lamp_ids[movers - 1u + t.y * uint(LAMP_MOVE_SIDE) + t.x].x, l, d, far_);
    }
    light_map[uint3(c, lights.map[i].w)] = far_;
}
