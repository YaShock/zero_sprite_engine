// 2026-12-20 (the user: "Port the textures"): the face surfaces of the houses' looks (lib/faces.slang,
// shared/surface) in a pass of their own, before scene_shade: per pixel of a material with one, its
// albedo, roughness, bumped normal and the relief's sun shading into faces (the playbook's heavy
// code in its own pass: inside scene_shade the code alone cost every pixel 0.7 ms at 1440p).
//   faces: x albedo r, g (halves); y albedo b, roughness (halves); z the normal (pack_normal);
//   w the sun's share left by the relief (half). Other pixels: left as they were (scene_shade
//   reads only these).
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

#include "../../shared/surface/setts.glsl"
#include "../../shared/surface/surface.glsl"
#include "lib/faces.slang"
#include "lib/glass_note.slang"
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> glass_list; // E6: [0-2] scene_glass's groups, [3] count; 2026-12-25: [4-7] scene_faces_stone's likewise; then the glass's pixels, and from the end back the field stone's


uint half2(float a, float b) { return half_write(a) | (half_write(b) << 16); }

[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (id.x >= uint(size.x) || id.y >= uint(size.y)) return;
    uint i = id.y * uint(size.x) + id.x;
    uint4 v = vis[i];
    if (v.y == NONE) return; // the sky
    bool ground = v.y == GROUND;
    if (ground && (p.counts.z & 32u) != 0u) return; // (its setts: scene_shade's own)
    uint mat = seen_material(v), shape_met = (v.z >> 8) & 0xffffu;
    v.y = seen_instance(v.y);
    uint so = (asuint(materials[2 * mat + 1].w) >> 16) & 0x7fffu;
    if (so != 0u && materials[so].x == 22.0 && !ground && shape_met != 0xffffu) { // field stone: a pass over these pixels alone (one that looks for them itself: 0.23 ms at 1440p)
        uint k;
        InterlockedAdd(glass_list[7], 1u, k);
        glass_list[7u + uint(size.x) * uint(size.y) - k] = i;
        InterlockedMax(glass_list[4], k / 64u + 1u);
        glass_list[5] = 1u; glass_list[6] = 1u;
        return;
    }
    if (so == 0u || materials[so].x < 10.5 || materials[so].x > 19.5 /* the rock and the banners: scene_faces_rock */ || shape_met == 0xffffu || (ground && materials[so].x > 18.5)) return; // (the ground's setts: scene_shade's own)
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float t = asfloat(v.x & 0x7fffffffu);
    float3 n = unpack_normal(v.w);
    if (dot(n, d) > 0.0) n = -n;
    float3 P = p.eye.xyz + d * t;
    // the footprint stretched by the slant, as the ground's (scene_shade: the setts); 2026-12-20, the
    // user: the roofs and stones shimmered far away, the ground not
    float fp = p.size_time.w * t * 2.0 / (p.forward.w * size.y) / pow(max(abs(dot(d, n)), 0.02), 0.25);
    // in the prototype's frame (a house's: its copies alike; a box's or prop's: its own, so its surface moves with it)
    Instance I;
    float3 sc = 0.0, ss = float3(p.ground.x, 0.0, p.ground.y);
    float3x3 turn = float3x3(1, 0, 0, 0, 1, 0, 0, 0, 1);
    uint shape_kind = 0u, seed = 0u, shape_at = 0u;
    float round = 0.0;
    if (ground) {
        I.at = 0.0; I.c0 = turn[0]; I.c1 = turn[1]; I.c2 = turn[2]; I.flags = 0u;
    } else {
        I = instance_at(v.y);
        shape_at = I.first_shape + shape_met;
        uint b = shape_at * 7u;
        uint4 s0 = face_shapes[b], s2 = face_shapes[b + 2];
        sc = asfloat(s0.xyz); ss = asfloat(face_shapes[b + 1].xyz);
        turn = float3x3(asfloat(s2.xyz), asfloat(face_shapes[b + 3].xyz), asfloat(face_shapes[b + 4].xyz));
        shape_kind = s0.w; round = asfloat(s2.w);
        seed = (I.flags & INSTANCE_EXACT) != 0u ? surf_hash(shape_at + 1u) : surf_seed(sc); // (each box and prop is about its own middle)
    }
    float3 rel = P - I.at;
    float3 pl = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    float3 nl = float3(dot(n, I.c0), dot(n, I.c1), dot(n, I.c2));
    float3 sl = float3(dot(p.sun.xyz, I.c0), dot(p.sun.xyz, I.c1), dot(p.sun.xyz, I.c2));
    float3 vl = -float3(dot(d, I.c0), dot(d, I.c1), dot(d, I.c2));
    float3 right, up;
    float sun_shade;
    float3 through;
    Surface f;
    if (shape_kind == 1u || shape_kind == 2u) { // E6: a ball's or a capsule's side unrolled into one flat face: x round its axis, y along it
        float3 axis = float3(0, 1, 0), mid = sc;
        float r = ss.x, half_ = 0.0;
        if (shape_kind == 2u) { r = round; mid = 0.5 * (sc + ss); half_ = 0.5 * length(ss - sc); if (half_ > 1e-4) axis = (ss - mid) / half_; }
        float3 e1 = normalize(cross(abs(axis.y) < 0.95 ? float3(0, 1, 0) : float3(0, 0, 1), axis)), e2 = cross(axis, e1), q = pl - mid;
        float h = dot(q, axis);
        right = cross(axis, nl);
        right = dot(right, right) > 1e-6 ? normalize(right) : e1;
        up = cross(nl, right);
        float3 at = float3(atan2(dot(q, e2), dot(q, e1)) * r, sign(h) * (min(abs(h), half_) + r * asin(saturate((abs(h) - half_) / r))), 0.0);
        float3 r0, u0;
        f = face_surface(so, materials[2 * mat].rgb, at, float3(0, 0, 1), float3(0, 0, 0), float3x3(1, 0, 0, 0, 1, 0, 0, 0, 1), float3(3.1415927 * r, half_ + 1.5707963 * r, r),
            float3(dot(sl, right), dot(sl, up), dot(sl, nl)), float3(dot(vl, right), dot(vl, up), dot(vl, nl)), fp, seed, r0, u0, sun_shade, through);
    } else {
        f = face_surface(so, materials[2 * mat].rgb, pl, nl, sc, turn, ss, sl, vl, fp, seed, right, up, sun_shade, through);
    }
    float3 bl = normalize(nl - f.slope.x * right - f.slope.y * up);
    float3 nb = normalize(I.c0 * bl.x + I.c1 * bl.y + I.c2 * bl.z);
    bool glass = max(through.r, max(through.g, through.b)) > 1e-3;
    if (glass) { // E6: for scene_glass
        uint k;
        InterlockedAdd(glass_list[3], 1u, k);
        glass_list[8u + k] = i;
        InterlockedMax(glass_list[0], k / 64u + 1u);
        glass_list[1] = 1u; glass_list[2] = 1u;
    }
    faces[i] = uint4(half2(f.albedo.r, f.albedo.g), half2(f.albedo.b, f.roughness), pack_normal(nb), half_write(sun_shade) | (glass ? pack_565(through) << 16 : 0u));
}
