// scene_faces for split field stone (2026-12-25, the user: rounder, unevener stones; one look at every distance): a program of its own,
// run over the pixels scene_faces lists. A stone is a convex shape of some 25 planes; here its edges are worn round, their line wandering,
// and its surface laid on (shared/surface/fieldstone.glsl). Writes `faces` as scene_faces does; scene_shade lights it matt.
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

[[vk::binding(6, 0)]] StructuredBuffer<uint> glass_list; // the stones' pixels, listed by scene_faces from its end back

#include "../../shared/surface/surface.glsl"
#include "../../shared/surface/solid.glsl"
#include "../../shared/surface/fieldstone.glsl"

// How far a normal looks out of the wall: along z; a corner stone (shared/gen/boulders.odin: its first plane is no back) has a
// second face along x
float stone_out(float3 n, bool corner) { return corner ? max(n.x, n.z) : n.z; }

// The shape's normal at q (its own axes) with its edges worn round: every plane weighed by how near it is, within r (the planes
// of its face less: the ridges between its facets are crisp). wander moves the line
float3 worn_normal(uint first, uint count, float3 q, float3 n, float r, float wander, bool corner) {
    float3 sum = 1e-3 * n;
    for (uint i4 = 0u; i4 < count; i4 += 4u) {
        float4 pls[4];
        [unroll] for (uint j = 0u; j < 4u; j++) pls[j] = planes[first + min(i4 + j, count - 1u)];
        [unroll] for (uint k = 0u; k < 4u; k++) {
            float out_ = stone_out(pls[k].xyz, corner);
            float reach = r * (1.7 - smoothstep(0.5, 0.8, out_));
            float d = max(pls[k].w - dot(pls[k].xyz, q), 0.0) + wander * r * dot(pls[k].xyz, float3(1.1, 1.7, 0.9));
            float w = clamp(1.0 - d / reach, 0.0, 1.4);
            sum += pls[k].xyz * (w * w);
        }
    }
    return normalize(sum);
}

uint half2(float a, float b) { return half_write(a) | (half_write(b) << 16); }

[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= glass_list[7]) return;
    float2 size = p.size_time.xy;
    uint across = uint(size.x), i = glass_list[7u + across * uint(size.y) - id.x];
    uint4 v = vis[i];
    uint mat = seen_material(v), shape_met = (v.z >> 8) & 0xffffu;
    v.y = seen_instance(v.y);
    uint so = (asuint(materials[2 * mat + 1].w) >> 16) & 0x7fffu;
    float2 uv = (2.0 * (float2(i % across, i / across) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float3 n = unpack_normal(v.w);
    if (dot(n, d) > 0.0) n = -n;
    Instance I = instance_at(v.y);
    uint b = (I.first_shape + shape_met) * 7u;
    uint4 s0 = face_shapes[b], s3 = face_shapes[b + 3u], s4 = face_shapes[b + 4u];
    float3x3 inst = float3x3(I.c0, I.c1, I.c2), turn = float3x3(asfloat(face_shapes[b + 2u].xyz), asfloat(s3.xyz), asfloat(s4.xyz)); // (their rows: the axes)
    if (s0.w == 1u || s0.w == 2u) turn = float3x3(1, 0, 0, 0, 1, 0, 0, 0, 1); // (a ball or capsule has none)
    float3x3 own = mul(turn, inst); // the world's into the stone's axes
    float3 q = mul(turn, mul(inst, p.eye.xyz + d * asfloat(v.x & 0x7fffffffu) - I.at) - asfloat(s0.xyz));
    float3 nl = mul(own, n);
    uint seed = surf_hash(face_shapes[b + 2u].w) + v.y * 4099u; // (Shape.round: the stone's number)
    FieldStone k;
    k.wear = materials[so + 2u]; k.split = materials[so + 5u];
    float ripple;
    bool corner = s0.w != 3u || planes[s3.w].z > -0.9;
    float4 w = fieldstone_wear(k, q, seed, corner, ripple);
    float3 ns = s0.w == 3u ? worn_normal(s3.w, s4.w, q, nl, k.wear.w, 2.0 * w.x - 1.0, corner) : nl;
    k.tone = materials[so + 3u]; k.rust = materials[so + 4u]; // (after the edges: held through their loop they cost registers)
    float3 nb, size3 = asfloat(face_shapes[b + 1u].xyz);
    float sun;
    // how far it is over the wall's bed, which a stone goes 3 cm into (boulders.odin); a corner stone: from its two faces back
    float over = corner ? max(q.x - size3.x, q.z - size3.z) + 0.11 : q.z + planes[s3.w].w - 0.03;
    Surface f = fieldstone_surface(k, w, ripple, nl, ns, mul(own, p.sun.xyz), over, seed, materials[2 * mat].rgb, nb, sun);
    faces[i] = uint4(half2(f.albedo.r, f.albedo.g), half2(f.albedo.b, f.roughness), pack_normal(mul(nb, own)), half_write(sun));
}
