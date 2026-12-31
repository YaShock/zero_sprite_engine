// scene_faces for the maze's rock and banners (2026-12-24; a program of its own since 2026-12-25, run only where
// a scene has them: inside scene_faces the houses' code, never run there, had cost every pixel 0.6 ms at 1440p,
// the GPU keeping registers for the longest way through a program). Writes `faces` as scene_faces does.
#include "lib/halves.slang"
import glsl;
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
[[vk::binding(1, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(2, 0)]] ConstantBuffer<Top> top;
[[vk::binding(3, 0)]] Buffer<uint4> face_shapes;
[[vk::binding(4, 0)]] RWStructuredBuffer<uint4> faces;
[[vk::binding(5, 0)]] Buffer<float4> planes; // (texels: through the texture cache)
[[vk::binding(6, 0)]] Sampler3D<float4> signs; // the banners' (banner_paint.slang)

#include "../../shared/surface/surface.glsl"
#include "../../shared/surface/solid.glsl"
#include "../../shared/surface/basalt.glsl"

// How far ql (the shape's own axes) is from the nearest edge of its face with normal nl there, the way
// to it, and half the angle between the two faces; 1e9 if none is within `within`. Four planes read at once, as shape_hit
float face_edge(uint first, uint count, float3 ql, float3 nl, float within, out float3 way, out float half_angle) {
    float best = within * within;
    float4 at = 0.0;
    way = 0.0; half_angle = 0.0;
    for (uint i4 = 0u; i4 < count; i4 += 4u) {
        float4 pls[4];
        [unroll] for (uint j = 0u; j < 4u; j++) pls[j] = planes[first + min(i4 + j, count - 1u)];
        [unroll] for (uint k = 0u; k < 4u; k++) {
            float c = dot(pls[k].xyz, nl), e = max(pls[k].w - dot(pls[k].xyz, ql), 0.0), s2 = 1.0 - c * c;
            if (c < 0.999 && e * e < best * s2) { best = e * e / s2; at = float4(pls[k].xyz, c); }
        }
    }
    if (dot(at.xyz, at.xyz) == 0.0) return 1e9;
    way = (at.xyz - nl * at.w) / sqrt(1.0 - at.w * at.w);
    half_angle = 0.5 * acos(clamp(at.w, -1.0, 1.0));
    return sqrt(best);
}

uint half2(float a, float b) { return half_write(a) | (half_write(b) << 16); }

[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (id.x >= uint(size.x) || id.y >= uint(size.y)) return;
    uint i = id.y * uint(size.x) + id.x;
    uint4 v = vis[i];
    if (v.y == NONE || v.y == GROUND) return;
    uint mat = seen_material(v), shape_met = (v.z >> 8) & 0xffffu;
    v.y = seen_instance(v.y);
    uint so = (asuint(materials[2 * mat + 1].w) >> 16) & 0x7fffu;
    if (so == 0u || materials[so].x < 19.5 || materials[so].x > 21.5 /* scene_faces_stone */ || shape_met == 0xffffu) return;
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float t = asfloat(v.x & 0x7fffffffu);
    float3 n = unpack_normal(v.w);
    if (dot(n, d) > 0.0) n = -n;
    // the footprint stretched by the slant, as scene_faces'
    float fp = p.size_time.w * t * 2.0 / (p.forward.w * size.y) / pow(max(abs(dot(d, n)), 0.02), 0.25);
    Instance I = instance_at(v.y);
    float3 rel = p.eye.xyz + d * t - I.at;
    float3 pl = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    float3 nl = float3(dot(n, I.c0), dot(n, I.c1), dot(n, I.c2));
    float3 right, up;
    Surface f;
    if (materials[so].x > 20.5) { // a banner: its painted cloth, one read
        float4 b0 = materials[so + 2u], b1 = materials[so + 3u];
        float2 q = float2(clamp(pl.x / b1.x * 0.5 + 0.5, 0.004, 0.996), -pl.y / b1.y); // (none of the next sign)
        float4 s = signs.SampleLevel(float3((b0.x + q.x) / 5.0, q.y, (0.5 + clamp(0.5 * log2(max(fp * 100.0, 1.0)), 0.0, 2.0)) / 3.0), 0.0); // (its texels: 1 cm)
        f.albedo = s.rgb * s.rgb * b0.y; f.roughness = b0.w; f.slope = float2((s.a - 0.5 + 0.16 * q.y * sin(pl.x * 3.2 + pl.y * 0.9 - p.size_time.z * 1.3 + I.at.x)) * b0.z,
                          half_read(I.box_material >> 16) * (1.0 - smoothstep(0.0, 0.4, half_read(I.box_material & 0xffffu) - pl.y))); // (a slow ripple: sway.odin; a loose end bends over 40 cm, no crease)
        up = float3(0, 1, 0); right = float3(nl.z, 0.0, -nl.x);
    } else {
        uint shape_at = I.first_shape + shape_met, b = shape_at * 7u;
        uint4 s0 = face_shapes[b];
        float3 sc = asfloat(s0.xyz);
        uint seed = (I.flags & INSTANCE_EXACT) != 0u ? surf_hash(shape_at + 1u) : surf_seed(sc);
        uint k = so + 2u;
        // the edge first, the material's numbers after it (held through the search they cost it registers)
        float3 dq = pl - sc, way = 0.0;
        float half_angle = 0.0, away = 1e9, worn = materials[k + 2u].w;
        if (s0.w == 3u && fp < worn) {
            uint4 s3 = face_shapes[b + 3u], s4 = face_shapes[b + 4u];
            float3x3 turn = float3x3(asfloat(face_shapes[b + 2u].xyz), asfloat(s3.xyz), asfloat(s4.xyz)); // (its rows: the shape's axes)
            away = face_edge(s3.w, s4.w, mul(turn, dq), mul(turn, nl), 1.08 * worn, way, half_angle); // (basalt_surface's widest)
            way = mul(way, turn);
        }
        right = normalize(cross(abs(nl.y) < 0.95 ? float3(0, 1, 0) : float3(0, 0, -1), nl)); // (surf_face_frame's)
        up = cross(nl, right);
        Basalt g;
        g.tone = materials[k]; g.grain = materials[k + 1u]; g.bump = materials[k + 2u]; g.crack = materials[k + 3u]; g.foot = materials[k + 4u]; g.marks = materials[k + 5u];
        f = basalt_surface(g, materials[2 * mat].rgb, pl, nl, right, up, sc, seed, away, float2(dot(way, right), dot(way, up)), half_angle, fp);
    }
    float3 bl = normalize(nl - f.slope.x * right - f.slope.y * up);
    faces[i] = uint4(half2(f.albedo.r, f.albedo.g), half2(f.albedo.b, f.roughness), pack_normal(normalize(I.c0 * bl.x + I.c1 * bl.y + I.c2 * bl.z)), half_write(1.0));
}
