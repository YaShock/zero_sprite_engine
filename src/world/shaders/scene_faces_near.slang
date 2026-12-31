// On the way to its picture (world/pictures.odin, COST_FOLLOWS_SIZE.md 3.6): a house still drawn from its shapes takes its light more
// and more from its own picture, over a doubling of the distance, so that nothing is left to change when the picture takes over.
// What is blended is the light: the shape's (one side of one tile) and the picture's (their mean over a square). Both have the same
// mean, so has any mix of them: only the pattern fades, never the brightness. Run after the surfaces' passes, while any house is there.
#include "lib/halves.slang"
[[vk::binding(13, 0)]] Buffer<float4> planes; // (lib/scene.slang's)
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

[[vk::binding(0, 0)]] RWStructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(2, 0)]] ConstantBuffer<Top> top;
[[vk::binding(3, 0)]] RWStructuredBuffer<uint4> faces;
#define PICTURE_AT 4 // (its list here: world/pictures.odin's `near`)
#define PICTURE_COLOUR
#include "lib/picture.slang"
#define MAP_AT 9
#include "lib/shape_map.slang"

float lum(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    id.xy += uint2(pic_list[2].w, pic_list[3].w); // (the part of the picture such houses are in: world/pictures.odin)
    if (any(float2(id.xy) >= size)) return;
    uint i = id.y * uint(size.x) + id.x;
    uint4 v = vis[i];
    uint shape = (v.z >> 8) & 0xffffu;
    if (v.y >= GROUND || shape >= 0xfffeu) return; // the sky, the ground, a picture's own pixel
    uint mat = seen_material(v);
    v.y = seen_instance(v.y);
    uint own = 4u * (1u + v.y); // the object's row
    float share = asfloat(pic_list[own + 1u].w);
    if (share <= 0.0) return;
    float4 m0 = materials[2 * mat], m1 = materials[2 * mat + 1];
    uint so = (asuint(m1.w) >> 16) & 0x7fffu;
    float kind = so != 0u ? materials[so].x : 0.0;
    if (asuint(m1.z) != 0u || (kind != 0.0 && kind < 10.5)) return; // (what glows, and the surfaces of no house)

    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float3 x = p.eye.xyz + d * asfloat(v.x & 0x7fffffffu), sun = p.sun.xyz;
    // the shape's own, as scene_shade would light it
    float3 n = unpack_normal(v.w), albedo = m0.rgb;
    if (dot(n, d) > 0.0) n = -n;
    float rough = m0.w, open_ = 1.0 - float(v.z >> 24) / 255.0;
    float3 nb = n;
    if (kind > 10.5) {
        uint4 fc = faces[i];
        if ((fc.w >> 16) != 0u) return; // a window: its glass is traced
        albedo = float3(half_read(fc.x), half_read(fc.x >> 16), half_read(fc.y));
        rough = abs(half_read(fc.y >> 16));
        nb = unpack_normal(fc.z);
        open_ *= half_read(fc.w) * (kind == 22.0 ? 1.0 : smoothstep(0.0, 0.05, dot(n, sun)));
    }
    // the picture's there
    Instance I = instance_at(v.y);
    float3 rel = x - I.at, pa, pl; float pr, ps;
    float3 at = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    uint4 lo = pic_list[own + 2u], hi = pic_list[own + 3u];
    float2 cut = float2(hi.w & 0xffu, hi.w >> 8); // its pieces along x and z
    float2 piece = clamp(floor((at.xz - asfloat(lo.xz)) / (asfloat(hi.xz) - asfloat(lo.xz)) * cut), 0.0, cut - 1.0);
    Far f = far_read(lo.w + uint(piece.y * cut.x + piece.x));
    picture_colour(f, at, pa, pr, pl, ps);
    float3 pn = I.c0 * pl.x + I.c1 * pl.y + I.c2 * pl.z;
    pn = normalize(pn - d * max(dot(pn, d) + 0.01, 0.0));
    float popen = 1.0;
    if ((p.counts.z & 2048u) != 0u && dot(pn, sun) > 0.0 && (dot(n, sun) <= 0.0 || (v.z >> 24) != 0u)) { // (the shape in the sun: so is the picture)
        uint panes;
        popen = shape_map_dark(x + pn * view_read(f.kind, f.k.x).step, dot(pn, sun), asfloat(v.x), panes) ? 0.0 : panes == 0u ? 1.0 : panes == 1u ? p.ground.w : p.ground.w * p.ground.w;
    }

    popen *= picture_open(ps, dot(pn, sun));

    float a = lum(albedo), b = lum(pa);
    float lit = lerp(a * max(dot(nb, sun), 0.0) * open_, b * max(dot(pn, sun), 0.0) * popen, share); // the sun they send on
    float3 mixed = lerp(albedo, pa, share), mn = normalize(lerp(a * nb, b * pn, share) + 1e-6);
    float to_sun = dot(mn, sun);
    if (lit > 0.0 && to_sun < 0.06) { mn = normalize(mn + sun * (0.06 - to_sun)); to_sun = max(dot(mn, sun), 0.05); }
    float sun_share = lit > 0.0 ? min(lit / (max(lum(mixed), 1e-4) * to_sun), 60.0) : 0.0;
    faces[i] = uint4(half_write(mixed.r) | (half_write(mixed.g) << 16), half_write(mixed.b) | (half_write(lerp(rough, pr, share)) << 16), pack_normal(mn), half_write(sun_share));
    uint2 shown = seen_pack(v.y, kind > 10.5 ? mat : f.material, shape);
    vis[i] = uint4(v.x, shown.x, shown.y | (lit > 0.0 ? 0u : 0xff000000u), pack_normal(mn));
}
