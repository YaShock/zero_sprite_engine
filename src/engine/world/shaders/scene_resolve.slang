// After the drawn outlines (raster/outline.slang): per pixel the shape seen, met again exactly
// (distance, normal, material) and against the ground plane, into the visibility buffer as
// scene_march writes it. And there the sun's or the moon's shadow from its shape map (counts.z bit 2048,
// 2026-12-23), and the lamps it sees from theirs (bit 4096: every lamp has one; scene_lights' mask): in a pass of its own the same lookup took 0.38 ms at 1440p, most of it reading and writing vis.
#include "lib/halves.slang"
#include "lib/scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;     // w, up's too: the block of 8 x 8 pixels it starts at (pictures.odin's resolve_parts)
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ground material, flags, atlas layers
    float4 ground;    // half size x, z; w: the share of light a pane lets through
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] RWStructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] ConstantBuffer<Top> top;
[[vk::binding(2, 0)]] Buffer<uint4> shapes;
[[vk::binding(3, 0)]] Buffer<float4> planes;
[[vk::binding(4, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> ids;

#include "lib/hit.slang"
#include "lib/figure.slang"
#define MAP_AT 5
#include "lib/shape_map.slang"
#include "lib/lights.slang"
[[vk::binding(9, 0)]] ConstantBuffer<Lights> lights;
[[vk::binding(10, 0)]] RWStructuredBuffer<uint> light_mask;
#define LAMP_AT 11
#include "lib/lamp_maps.slang"
[[vk::binding(14, 0)]] RWStructuredBuffer<uint> shape_seen; // unseen.slang's: per placed shape the frame it was last met in
[[vk::binding(15, 0)]] StructuredBuffer<uint> shape_bases;
#ifdef PICTURES
#define PICTURE_AT 16
#define PICTURE_COLOUR
#include "lib/picture.slang"
[[vk::binding(21, 0)]] RWStructuredBuffer<uint4> faces; // (scene_faces')
#endif

#ifdef LAND
#ifdef PICTURES
#define LAND_AT 22
#else
#define LAND_AT 16
#endif
[[vk::binding(LAND_AT, 0)]] Sampler2D<float> heights;
#include "lib/land_block.slang"
[[vk::binding(LAND_AT + 1, 0)]] ConstantBuffer<Land_Block> land;
[[vk::binding(LAND_AT + 2, 0)]] Sampler2D<float2> land_shades;
#define LAND_SHADES
#include "lib/land.slang"
#endif
#ifdef FOREST
#ifndef PICTURES
[[vk::binding(LAND_AT + 14, 0)]] RWStructuredBuffer<uint4> faces;
#endif
#include "forest/forest_resolve.slang"
#endif

// 2026-12-24: the lights that reach anything a block of 8 x 8 pixels shows, found once for the block (by its
// pixels' nearest and furthest; a thread a light): with 20 torches in the maze each pixel had tried every
// torch near by, those behind the walls too
groupshared uint block_near, block_far, block_lights;

// What pixel id shows, at o + d * t (v.x), n its normal towards the eye
// off: how far off the surface its shadow starts
uint4 resolve(uint2 id, float2 size, out float3 d, out float3 n, out float off) {
    off = 2e-3; // as scene_shadow
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float3 o = p.eye.xyz;
    uint4 out_ = uint4(asuint(1e30), NONE, 0, 0);
    float tmax = 1e30;
    n = float3(0, 1, 0);
#ifndef LAND
    if (d.y < 0.0) {
        float t = -o.y / d.y;
        float3 q = o + d * t;
        if (abs(q.x) <= p.ground.x && abs(q.z) <= p.ground.y) {
            tmax = t;
            out_ = uint4(asuint(t), GROUND, p.counts.y, pack_normal(float3(0, 1, 0)));
        }
    }
#endif
    uint2 seen = ids[id.xy];
#ifdef LAND
    if (seen.x == GROUND) {
#ifdef FOREST
        faces[id.y * uint(size.x) + id.x] = forest_ground(o, d, asfloat(seen.y), n);
#else
        n = land_normal((o + d * asfloat(seen.y)).xz);
#endif
        out_ = uint4(seen.y, GROUND, p.counts.y, pack_normal(n));
        off += 2e-5 * asfloat(seen.y);
    } else
#endif
#ifdef FOREST
    if (is_tree(seen.x)) { // (its light: scene_shade, from what is left in faces)
        faces[id.y * uint(size.x) + id.x] = forest_tree(seen, o, d, n);
        out_ = uint4(seen.y, seen_pack(TREE_OBJECT, p.counts.y, 0xffffu), pack_normal(n));
        off = 0.3;
    } else
#endif
#ifdef PICTURES
    if (seen.x != NONE && (seen.x & PIC_SEEN) != 0u) { // a far object, from its picture: its colour goes where the houses' surfaces go
        Far f = far_read(seen.x & 0xffffu);
        float t = asfloat(seen.y);
        if (t < tmax) {
            Instance I = instance_at(f.instance);
            float3 rel = o + d * t - I.at, albedo, nl; float rough, shade;
            picture_colour(f, float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2)), albedo, rough, nl, shade);
            n = I.c0 * nl.x + I.c1 * nl.y + I.c2 * nl.z;
            n = normalize(n - d * max(dot(n, d) + 0.01, 0.0)); // (a square at an edge faces between two sides: not away from the eye)
            faces[id.y * uint(size.x) + id.x] = uint4(half_write(albedo.r) | (half_write(albedo.g) << 16), half_write(albedo.b) | (half_write(rough) << 16), pack_normal(n), half_write(picture_open(shade, dot(n, p.sun.xyz))));
            out_ = uint4(asuint(t), seen_pack(f.instance, f.material, 0xfffeu), pack_normal(n));
            off = view_read(f.kind, f.k.x).step * float(1u << f.level); // a square: its depth is a square's mean
        }
    } else
#endif
    if (seen.x != NONE) {
        Instance I = instance_at(seen.x);
        float from = half_read(seen.y >> 16); // a body's or a vfx look's pixel: about how far (raster/figure.slang, raster/outline.slang)
        seen.y &= 0xffffu;
        if ((p.counts.z & 16384u) != 0u && ((id.x & 1u) | ((id.y & 1u) << 1)) == (p.counts.w & 3u)) shape_seen[shape_bases[seen.x] + seen.y] = p.counts.w; // (a pixel in four, another each frame)
        Shape s = shape_read(shapes, I.first_shape + seen.y);
        float3 rel = o - I.at;
        float3 lo_ = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
        float3 ld = float3(dot(d, I.c0), dot(d, I.c1), dot(d, I.c2));
        float t; float3 nl; bool inner = false, met;
        if (s.kind == 4u) {
            t = from + figure_dist(s, lo_ + ld * from, (1u << (s.plane_count / 2u)) - 1u, nl);
            nl -= ld * max(dot(nl, ld) + 0.01, 0.0); // (a rim's pixel, met a hair off it: square to the ray, not flipped)
            met = t < tmax;
        } else met = shape_hit(s, lo_, ld, s.kind == 5u ? max(from * 0.998 - 0.002, 0.0) : 0.0, tmax, t, nl, inner); // (a look's: from just before where the outline met it)
        if (s.kind == 3u && s.core > 0xffffu && nl.z > 0.5) // a cloth's strip (Shape.bend): its light as one bent cloth's
            nl = normalize(nl + float3(nl.z, 0.0, -nl.x) * (half_read(s.core & 0xffffu) + half_read(s.core >> 16) * (lo_.x + ld.x * t)));
        if (met) {
            n = normalize(I.c0 * nl.x + I.c1 * nl.y + I.c2 * nl.z);
            out_ = uint4(asuint(t), seen_pack(seen.x, hit_material(s, inner), min(seen.y, 0xffffu)), pack_normal(n)); // 2026-12-20: the shape (scene_shade's face surfaces)
        }
    }
    if ((p.counts.z & 2048u) != 0u && out_.y != NONE) {
        if (dot(n, d) > 0.0) n = -n;
#ifdef FOREST
        if (is_tree(seen.x) || dot(n, p.sun.xyz) > 0.0) { // (a tree lets it through)
#else
        if (dot(n, p.sun.xyz) > 0.0) { // (facing away: scene_shade knows)
#endif
            uint panes;
            float hidden = 1.0;
#ifdef LAND
            float open = 1.0; // past the hills
            float3 x = o + d * asfloat(out_.x);
            if (land_shaded_at(x.xz)) {
                open = land_sun(x.xz, out_.y == GROUND ? 0.0 : x.y - smooth_ground(x.xz));
            }
            if (open > 0.0)
#endif
            if (!shape_map_dark(o + d * asfloat(out_.x) + n * off, dot(n, p.sun.xyz), asfloat(out_.x), panes))
                hidden = panes == 0u ? 0.0 : 1.0 - (panes == 1u ? p.ground.w : p.ground.w * p.ground.w);
#ifdef LAND
            hidden = 1.0 - (1.0 - hidden) * open;
#endif
#ifdef FOREST
            if (hidden < 1.0 && !is_tree(seen.x) && out_.y != GROUND) { // a house under trees (theirs and the ground's: forest_resolve)
                float2 through = sun_through(under_wind(o + d * asfloat(out_.x), 2.0 * asfloat(out_.x) / (p.forward.w * p.size_time.y)), 2.0 * asfloat(out_.x) / (p.forward.w * p.size_time.y), true);
                hidden = 1.0 - (1.0 - hidden) * lerp(1.0, through.x, through.y);
            }
#endif
            out_.z = (out_.z & 0xffffffu) | (uint(hidden * 255.0 + 0.5) << 24);
        }
    }
    if (dot(n, d) > 0.0) n = -n;
    return out_;
}

float3 ray(float2 px, float2 size) {
    float2 uv = (2.0 * px - size) / size.y;
    return normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID, uint3 block: SV_GroupID, uint nr: SV_GroupIndex) {
    float2 size = p.size_time.xy;
    block.xy += uint2(p.right.w, p.up.w); id.xy += 8u * uint2(p.right.w, p.up.w);
    bool inside_ = all(float2(id.xy) < size), lit = (p.counts.z & 4096u) != 0u;
    if (nr == 0u) { block_near = 0x7f000000u; block_far = 0u; block_lights = 0u; }
    GroupMemoryBarrierWithGroupSync();
    uint4 out_ = uint4(asuint(1e30), NONE, 0, 0);
    float3 d = 0.0, n = 0.0; float off = 0.0;
    if (inside_) {
        out_ = resolve(id.xy, size, d, n, off);
        vis[id.y * uint(size.x) + id.x] = out_;
        if (lit && out_.y != NONE) {
            InterlockedMin(block_near, out_.x);
            InterlockedMax(block_far, out_.x);
        }
    }
    GroupMemoryBarrierWithGroupSync();
    if (lit && nr < lights.count.x && block_far != 0u) { // light nr's ball against the block's cone, between its nearest and furthest
        float2 c = float2(block.xy) * 8.0 + 4.0;
        float3 m = ray(c, size);
        float wide = 1.0 - dot(m, ray(c + 4.0, size)), wide2 = 1.0 - dot(m, ray(c - 4.0, size));
        wide = max(max(wide, wide2), max(1.0 - dot(m, ray(c + float2(4.0, -4.0), size)), 1.0 - dot(m, ray(c + float2(-4.0, 4.0), size))));
        float co = 1.0 - wide, si = sqrt(max(1.0 - co * co, 0.0));
        float3 a = lights.at[nr].xyz - p.eye.xyz;
        float l = length(a), z = dot(a, m), r = lights.at[nr].w;
        if (l + r >= asfloat(block_near) && l - r <= asfloat(block_far) && sqrt(max(l * l - z * z, 0.0)) * co - z * si <= r) InterlockedOr(block_lights, 1u << nr);
    }
    GroupMemoryBarrierWithGroupSync();
    if (inside_ && lit) {
        uint seen_by = 0u;
        if (out_.y != NONE) {
            float3 x = p.eye.xyz + d * asfloat(out_.x);
            for (uint near_ = block_lights; near_ != 0u; near_ &= near_ - 1u) {
                uint k = firstbitlow(near_);
                float3 L; float dist;
                if (dot(light_irradiance(k, x, L, dist), float3(1.0)) > 0.0 && dot(n, L) > 0.0 && (lights.map[k].z != 0u || !lamp_dark(k, x + n * off))) seen_by |= 1u << k;
            }
        }
        light_mask[id.y * uint(size.x) + id.x] = seen_by;
    }
}
