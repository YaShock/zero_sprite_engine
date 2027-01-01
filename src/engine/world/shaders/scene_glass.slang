// E6 (2026-12-23): see-through glass. One listed pixel a thread (scene_faces lists the panes' pixels,
// their leads and bars left out), so the pass costs by the glass in view:
//   through  straight on, past the pane: the room behind it, lit by the daylight its pane lets in
//            (room_light), or the outside again where the ray leaves by another pane; × the
//            glass's transmittance, the haze's share of it spread evenly
//   off it   the way the quarry reflects (its own tilt and ripples): the sky, the street, or the
//            houses opposite as plain boxes (outdoors); × Fresnel, of both faces
// The light goes back into `faces` (lib/glass_note.slang); scene_shade adds it to the glass's own
// (its haze, the sun's glint, the lamps), in place of the sky's rough reflection.
#include "lib/halves.slang"
#include "lib/scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] ConstantBuffer<Top> top;
[[vk::binding(2, 0)]] Buffer<uint2> cells;
[[vk::binding(3, 0)]] Sampler3D<float> field;
[[vk::binding(4, 0)]] Buffer<uint4> list_shapes;
[[vk::binding(5, 0)]] Buffer<float4> planes;
[[vk::binding(6, 0)]] StructuredBuffer<float4> materials;
#include "lib/light.slang"
[[vk::binding(7, 0)]] ConstantBuffer<Light> light;
[[vk::binding(8, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(9, 0)]] RWStructuredBuffer<uint4> faces;
[[vk::binding(10, 0)]] StructuredBuffer<uint> glass_list;
[[vk::binding(11, 0)]] Buffer<uint4> face_shapes;
#include "lib/lights.slang"
[[vk::binding(12, 0)]] ConstantBuffer<Lights> lights;
#include "lib/glass_note.slang"

uint tile_count(uint tile) { return 0u; } // no camera tiles: every ray goes through the groups
uint tile_instance(uint tile, uint k) { return NONE; }
#include "lib/march.slang"

static const float LEAD = 0.87;     // a pane's light past its leads
static const float GROUND_ALBEDO = 0.2; // the sun's light off the street, into the window
static const float ROOM_BOUNCE = 0.08; // 1/m2: a torch's bounced light on the room's walls, by its W/sr: 4 pi x 0.5 / (150 m2 x 0.5)
static const float BOUNCED = 0.08;  // the room's light off its own walls, by its window's: flux π L A, 3 m² of panes, 80 m² of walls that keep 60%

// The outdoors seen along d from o, but for the object `own`: the sky, the street, or the nearest object's
// box in its own first material (a house: its wall). The boxes alone, not the shapes: the glass throws back 4%
// of it, broken up by the quarries (exact rays had cost 0.53 ms on the day street, the boxes ~0)
float3 outdoors(float3 o, float3 d, uint own) {
    float3 inv = 1.0 / guard(d), n = float3(0, 1, 0);
    float foot = (p.counts.z & 32768u) != 0u ? instance_at(own).lo.y : 0.0; // on a land: level with the house's own
    float t = d.y < -1e-3 ? (o.y - foot) / -d.y : 1e30;
    uint met = NONE;
    for (uint at = 0u; at < top.counts.x;) {
        Node N = node_at(at);
        float2 span = box_span(o, inv, N.lo, N.hi);
        if (span.x > span.y || span.y < 0.0 || span.x >= t) { at = N.next; continue; }
        at++;
        if (N.instance != NONE && N.instance != own && span.x > 0.0) { t = span.x; met = N.instance; }
    }
    if (met == NONE && t > 1e29) return sky_light(d);
    float3 alb = materials[2u * p.counts.y].rgb;
    if (met != NONE) {
        Instance I = instance_at(met);
        float3 a = (I.lo - o) * inv, b = (I.hi - o) * inv, m = min(a, b);
        n = m.x >= m.y && m.x >= m.z ? float3(-sign(d.x), 0, 0) : m.y >= m.z ? float3(0, -sign(d.y), 0) : float3(0, 0, -sign(d.z));
        alb = materials[2u * I.box_material].rgb;
    }
    return alb * (pbr_sh(n, 0) + light.sun_light.rgb * (max(dot(n, light.sun.xyz), 0.0) * 0.31830989));
}

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= glass_list[3]) return;
    uint i = glass_list[8u + id.x], w = uint(p.size_time.x);
    float2 size = p.size_time.xy;
    float2 uv = (2.0 * (float2(i % w, i / w) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    uint4 v = vis[i], f = faces[i];
    float3 n = unpack_normal(v.w), nb = unpack_normal(f.z);
    if (dot(n, d) > 0.0) n = -n;
    float3 x = p.eye.xyz + d * asfloat(v.x & 0x7fffffffu);
    float3 through = unpack_565(f.w >> 16);
    float rough = half_read(f.y >> 16);
    // the glass's own numbers (lib/faces.slang's blocks): under bars after theirs
    uint so = (asuint(materials[2u * seen_material(v) + 1u].w) >> 16) & 0x7fffu;
    v.y = seen_instance(v.y);
    uint k = so + (materials[so].x > 13.5 && materials[so].x < 14.5 ? 4u : 2u);
    float3 tint = materials[k].rgb * LEAD;
    float4 look = materials[k + 3u];
    float clear = 1.0 - saturate((rough - look.x) / max(look.z - look.x, 1e-3)); // the glass's share of the pixel

    // through it: from inside the pane (a ray meets no shape it starts in)
    // its own house alone (an object in the room will need the others: E6's step 3)
    Instance I = instance_at(v.y);
    Hit h;
    h.t = 1e30; h.inst = NONE; h.shape = NONE; h.material = 0; h.n = float3(0, 1, 0); h.brick = NONE; h.list = 0; h.u = 0.0; h.x = 0.0;
    uint budget = 512;
    trace_instance(v.y, true, x + d * 1e-3, d, 1.0 / guard(d), 0.0, false, 0.0, 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES), budget, h);
    float3 y = x + d * h.t, seen, torch = 0.0; // torch: what a fire in the room sends all round it
    float3 in_ = tint * (pbr_sh(n, 0) + light.sun_light.rgb * (max(light.sun.y, 0.0) * 0.31830989 * 0.5 * GROUND_ALBEDO)); // the daylight a pane lets in
    float3 room = in_ * materials[2u * I.box_material].rgb;
    uint so2 = h.inst != NONE ? (asuint(materials[2u * h.material + 1u].w) >> 16) & 0x7fffu : 0u;
    bool pane = so2 != 0u && (abs(materials[so2].x - 15.0) < 0.5 || (abs(materials[so2].x - 14.0) < 0.5 && abs(materials[so2].y - 15.0) < 0.5));
    if (h.inst == NONE) seen = outdoors(x, d, v.y);
    else if (pane) { // out by another window: the bright sky or the street past it
        seen = tint * (d.y > 0.0 ? sky_light(d) : materials[2u * p.counts.y].rgb * (pbr_sh(float3(0, 1, 0), 0) + light.sun_light.rgb * (max(light.sun.y, 0.0) * 0.31830989)));
    } else {
        float3 m = normalize(I.c0 * h.n.x + I.c1 * h.n.y + I.c2 * h.n.z);
        if (dot(m, d) > 0.0) m = -m;
        // the pane as an area light: its middle, its size
        uint b = (I.first_shape + ((v.z >> 8) & 0xffffu)) * 7u;
        float3 c = asfloat(face_shapes[b].xyz), s = asfloat(face_shapes[b + 1u].xyz);
        c = I.at + I.c0 * c.x + I.c1 * c.y + I.c2 * c.z;
        float area = 4.0 * max(s.x * s.y, max(s.y * s.z, s.x * s.z));
        float3 to = c - y;
        float r2 = dot(to, to);
        to /= sqrt(r2);
        float e = area * saturate(dot(to, n)) * saturate(dot(to, m)) / (r2 + area * 0.31830989) + BOUNCED;
        seen = materials[2u * h.material].rgb * in_ * (e * 0.31830989);
        if (lights.count.y != 0u && in_room(y + m * 0.02)) { // a fire in it (no shadows: seen through old glass)
            for (uint bits = lights.count.y; bits != 0u; bits &= bits - 1u) {
                uint l = firstbitlow(bits);
                if (!in_room(lights.at[l].xyz)) continue;
                float3 L; float dist;
                float3 el = light_irradiance(l, y, L, dist);
                float3 all = lights.power[l].rgb * ROOM_BOUNCE;
                seen += materials[2u * h.material].rgb * (el * saturate(dot(m, L)) + all) * 0.31830989;
                torch += materials[2u * I.box_material].rgb * all * (2.0 * 0.31830989);
            }
        }
    }
    // the haze's share spread evenly: the room as a whole (its walls in the light off its walls and near its pane)
    float haze = materials[so + 1u].w;
    float3 sum = through * lerp(seen, room * (2.0 * BOUNCED * 0.31830989) + torch, haze);

    // off it
    if (clear > 0.0) {
        float3 r = reflect(d, nb);
        float out_ = dot(r, n);
        if (out_ < 0.02) r = normalize(r + n * (0.02 - out_));
        float fr = 0.04 + 0.96 * pbr_schlick(saturate(-dot(d, nb)));
        float3 o = x + n * 2e-3;
        sum += (fr * clear + (1.0 - fr) * (1.0 - fr) * fr * through * through) * outdoors(o, r, v.y); // the front face, and the back one through the glass twice
    }
    faces[i] = uint4(pack_light(sum), pack_565(float3(half_read(f.x), half_read(f.x >> 16), half_read(f.y))) | (f.y & 0xffff0000u) | (torch.r > 0.0 ? 0x80000000u : 0u), f.z, f.w);
}
