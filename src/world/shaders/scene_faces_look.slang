// 2026-12-31 (step 5 of "Merging NME", docs/3D_TRANSITION.md): the materials whose surface is a vfx
// look (shared/surface's LOOK_KIND; a scene material's "look", src/world/scene/looks.odin), in a pass
// of their own after scene_faces, written into faces as it writes the face surfaces, for scene_shade:
//   faces: x albedo r, g (halves); y albedo b, roughness (halves); z the normal (pack_normal); w 1,
//   the sun's share (half). Other pixels: left as they were.
// The looks are vfx's, compiled by the program into looks.slang (vfx.world_source), which it writes
// into a folder of the cache of its own (gpu's generated_folder) given to Slang as an include path:
// look_color(index, p) is the colour of the look number index at p in look units, y down. A look is
// drawn on a face as the face surfaces are (shared/surface/surface.glsl's frame: x along the face,
// y up it, in the prototype's frame; a ball's or a capsule's side unrolled into one face), scaled
// by the material's look units a metre, its pixel the footprint's.
#include "lib/halves.slang"
import glsl;
[[vk::binding(5, 0)]] Buffer<float4> planes; // (texels: through the texture cache)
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

#include "../../shared/surface/surface.glsl"

// the material's slots, for the looks' u_p (vfx's world.glsl)
static uint look_base = 0u;
#define LOOK_BLOCK(i) materials[look_base + uint(i)]
#include "looks.slang"

uint half2(float a, float b) { return half_write(a) | (half_write(b) << 16); }

float3 linear_of(float3 c) { // sRGB, as the looks' colours are, to linear
    c = saturate(c);
    return select(c <= 0.04045, c / 12.92, pow((c + 0.055) / 1.055, 2.4));
}

[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (id.x >= uint(size.x) || id.y >= uint(size.y)) return;
    uint i = id.y * uint(size.x) + id.x;
    uint4 v = vis[i];
    if (v.y == NONE || v.y == GROUND) return; // (the sky; the ground's material: scene_shade's own)
    uint mat = seen_material(v), shape_met = (v.z >> 8) & 0xffffu;
    v.y = seen_instance(v.y);
    uint so = (asuint(materials[2 * mat + 1].w) >> 16) & 0x7fffu;
    if (so == 0u || materials[so].x != 30.0 || shape_met == 0xffffu) return;
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float t = asfloat(v.x & 0x7fffffffu);
    float3 n = unpack_normal(v.w);
    if (dot(n, d) > 0.0) n = -n;
    float3 P = p.eye.xyz + d * t;
    float fp = p.size_time.w * t * 2.0 / (p.forward.w * size.y) / pow(max(abs(dot(d, n)), 0.02), 0.25); // (scene_faces')
    // in the prototype's frame (scene_faces')
    Instance I = instance_at(v.y);
    uint shape_at = I.first_shape + shape_met;
    uint b = shape_at * 7u;
    uint4 s0 = face_shapes[b], s2 = face_shapes[b + 2];
    float3 sc = asfloat(s0.xyz), ss = asfloat(face_shapes[b + 1].xyz);
    uint shape_kind = s0.w;
    float round = asfloat(s2.w);
    float3 rel = P - I.at;
    float3 pl = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    float3 nl = float3(dot(n, I.c0), dot(n, I.c1), dot(n, I.c2));
    float2 q;
    if (shape_kind == 1u || shape_kind == 2u) { // a ball's or a capsule's side unrolled into one flat face (scene_faces')
        float3 axis = float3(0, 1, 0), mid = sc;
        float r = ss.x, half_ = 0.0;
        if (shape_kind == 2u) { r = round; mid = 0.5 * (sc + ss); half_ = 0.5 * length(ss - sc); if (half_ > 1e-4) axis = (ss - mid) / half_; }
        float3 e1 = normalize(cross(abs(axis.y) < 0.95 ? float3(0, 1, 0) : float3(0, 0, 1), axis)), e2 = cross(axis, e1), m = pl - mid;
        float h = dot(m, axis);
        q = float2(atan2(dot(m, e2), dot(m, e1)) * r, sign(h) * (min(abs(h), half_) + r * asin(saturate((abs(h) - half_) / r))));
    } else {
        float3 right, up;
        float2 hs, local;
        surf_face_frame(pl, nl, sc, float3x3(1, 0, 0, 0, 1, 0, 0, 0, 1), ss, local, hs, right, up);
        q = float2(dot(pl, right), dot(pl, up)); // (as limewash and the setts: continuous round a house's walls at one height)
    }
    float4 h0 = materials[so];
    float scale = h0.z;
    look_base = so + 2u;
    u_time = p.size_time.z;
    u_px = fp * scale;
    float4 c = look_color(int(h0.y + 0.5), float2(q.x, -q.y) * scale);
    float3 albedo = lerp(materials[so + 1].rgb, linear_of(c.rgb), saturate(c.a));
    faces[i] = uint4(half2(albedo.r, albedo.g), half2(albedo.b, materials[2 * mat].w), pack_normal(n), half_write(1.0));
}
