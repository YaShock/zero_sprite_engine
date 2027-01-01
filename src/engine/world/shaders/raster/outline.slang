// The camera's visibility drawn, not marched (ZSE_WORLD_PRIMARY=raster): every placed shape draws the
// front faces of its box (a turned box for boxes, convex shapes and looks' shapes, the prototype-frame bounds
// for spheres and capsules; a quarter of a pixel out), and each fragment meets the shape exactly
// along its pixel's ray. Depth is reversed (near / view depth, test GREATER); a fragment writes
// its hit's depth, never above the box face's (conservative depth, so the GPU still rejects
// hidden fragments before running them), a miss writes 0 and loses. Out: (instance, shape in
// its prototype) per pixel, read by scene_resolve. A box touching the visible part of the near
// plane draws one triangle over the whole screen instead (its fragments test the ray alike).
#include "../lib/halves.slang"
#include "../lib/scene.slang"

struct Push {
    float4 size_time; // width, height, time, 0
    float4 eye;
    float4 forward;   // xyz, w = focal length
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] ConstantBuffer<Top> top;
#ifdef PICTURE
#define PICTURE_AT 1
#include "../lib/picture.slang"
[[vk::binding(5, 0)]] Buffer<float4> planes; // (lib/scene.slang names them; not read)
#else
[[vk::binding(1, 0)]] Buffer<uint4> shapes;  // the prototypes' shapes (Shape records)
[[vk::binding(2, 0)]] Buffer<float4> planes;
[[vk::binding(3, 0)]] Buffer<uint2> placed;  // per drawn instance: (instance, shape in its prototype)

#include "../lib/hit.slang"
#endif
#ifdef FADE
[[vk::binding(4, 0)]] Buffer<uint4> pic_list; // (lib/picture.slang's: a row's share)
#endif
#ifdef FIGURE
#include "../lib/figure.slang"
#endif

static const float NEAR = 0.05;

struct VOut {
    float4 pos : SV_Position;
    nointerpolation uint2 id : ID;
};

// The way the camera looks; p.forward's is moved by the upscaler's part of a pixel (world/upscale.odin), the move
// itself in right.w and up.w (shares of the screen)
float3 looks() { return cross(p.up.xyz, p.right.xyz); }
float4 clip_of(float3 w) {
    float3 v = w - p.eye.xyz;
    float z = dot(v, looks());
    float2 size = p.size_time.xy;
    return float4(dot(v, p.right.xyz) * p.forward.w * size.y / size.x - p.right.w * z, -dot(v, p.up.xyz) * p.forward.w - p.up.w * z, NEAR, z);
}

#if defined(PICTURE) || defined(FADE)
// Whether pixel px shows a far object's picture, not its shapes, share of all pixels doing so: another pattern each frame (the
// upscaler's part of a pixel turned by the pixel's own noise, as scene_shade's gi_read), so its frames blend the two
bool pictured(float2 px, float share) {
    float r = frac(0.5 * p.right.w * p.size_time.x + 0.5 + frac(52.9829189 * frac(dot(floor(px), float2(0.06711056, 0.00583715)))));
    return r < share;
}
#endif

[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    VOut o;
    o.pos = float4(0, 0, -1, 1); // outside: the triangle is dropped
    float3 c, h, A[3];
#ifdef PICTURE
    Far far_ = far_read(iid); // a far object: its whole box
    o.id = uint2(iid, 0u);
    Instance I = instance_at(far_.instance);
    c = 0.5 * (far_.lo + far_.hi); h = 0.5 * (far_.hi - far_.lo); A[0] = float3(1, 0, 0); A[1] = float3(0, 1, 0); A[2] = float3(0, 0, 1);
#else
    uint2 pl = placed[iid];
    o.id = pl;
    Instance I = instance_at(pl.x);
    Shape s = shape_read(shapes, I.first_shape + (pl.y & 0xffffu)); // (above: raster/fade.slang's)
    if (s.kind == 0u || s.kind == 3u || s.kind == 5u) { // (5: a look's shape, inside its turned box)
        c = s.center; h = s.size; A[0] = s.t0; A[1] = s.t1; A[2] = s.t2;
    } else {
        c = 0.5 * (s.lo + s.hi); h = 0.5 * (s.hi - s.lo); A[0] = float3(1, 0, 0); A[1] = float3(0, 1, 0); A[2] = float3(0, 0, 1);
    }
#endif
    float3 wc = I.at + I.c0 * c.x + I.c1 * c.y + I.c2 * c.z;
    float3 W[3];
    [unroll] for (uint k = 0; k < 3u; k++) W[k] = I.c0 * A[k].x + I.c1 * A[k].y + I.c2 * A[k].z;
    float3 f = looks();
    float zc = dot(wc - p.eye.xyz, f);
    // a quarter of a pixel out, at the box's middle depth: for rounding alone (a pixel is drawn where its middle is
    // inside, which is where its ray runs). 2026-12-26: 1.5 until then, so a far stone was met on 16 pixels, not 1;
    // the same picture to the last bit, 90 houses 100 m off 2.55 -> 1.41 ms (0.05: two pixels in 2 million differ)
    // (a body's bones melt a little past its box: it keeps the 1.5)
#ifdef FIGURE
    const float OUT = 3.0;
#else
    const float OUT = 0.5;
#endif
    h += max(1e-3, OUT * max(zc, NEAR) / (p.forward.w * p.size_time.y));
    // A box touching the visible part of the near plane (all of it lies within r_near of the eye)
    // may be entered by a ray before the near plane, where its front faces are clipped away: it
    // draws one triangle over the screen at the nearest depth instead. Any other box: its faces,
    // clipped by the GPU (a box wholly behind the eye draws nothing).
    float2 size = p.size_time.xy;
    float r_near = NEAR * sqrt(1.0 + ((size.x / size.y) * (size.x / size.y) + 1.0) / (p.forward.w * p.forward.w));
    float3 e = p.eye.xyz - wc;
    float3 eq = abs(float3(dot(e, W[0]), dot(e, W[1]), dot(e, W[2]))) - h;
    if (length(max(eq, 0.0)) < r_near) {
        if (vid < 3u) o.pos = float4(vid == 1u ? 3.0 : -1.0, vid == 2u ? 3.0 : -1.0, 1.0, 1.0);
        return o;
    }
    uint face = vid / 6u, a = face >> 1;
    float sgn = (face & 1u) != 0u ? 1.0 : -1.0;
    float3 fc = wc + W[a] * (sgn * h[a]);
    if (dot(W[a] * sgn, p.eye.xyz - fc) <= 0.0) return o; // a back face
    static const uint QUAD[6] = { 0, 1, 2, 0, 2, 3 };
    uint q = QUAD[vid % 6u];
    float u = (q == 1u || q == 2u) ? 1.0 : -1.0, v = q >= 2u ? 1.0 : -1.0;
    uint a1 = (a + 1u) % 3u, a2 = (a + 2u) % 3u;
    o.pos = clip_of(fc + W[a1] * (u * h[a1]) + W[a2] * (v * h[a2]));
    return o;
}

struct FOut {
    uint2 id : SV_Target0;
    float depth : SV_DepthLessEqual;
};

[shader("fragment")]
FOut fs_main(VOut i) {
    FOut o;
    o.id = i.id;
    o.depth = 0.0;
#ifdef FADE
    if (pictured(i.pos.xy, asfloat(pic_list[4u * (i.id.y >> 16) + 1u].w))) return o;
    o.id.y = i.id.y & 0xffffu;
#endif
    float2 size = p.size_time.xy;
    float2 uv = (2.0 * i.pos.xy - size) / size.y; // pos.xy: the pixel's middle
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
#ifdef PICTURE
    Far f = far_read(i.id.x);
    if (f.share < 1.0 && !pictured(i.pos.xy, f.share)) return o;
    Instance I = instance_at(f.instance);
#else
    Instance I = instance_at(i.id.x);
    Shape s = shape_read(shapes, I.first_shape + o.id.y);
#endif
    float3 rel = p.eye.xyz - I.at;
    float3 lo_ = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    float3 ld = float3(dot(d, I.c0), dot(d, I.c1), dot(d, I.c2));
    float t; float3 n;
#ifdef PICTURE
    for (uint k = 0u; k < 3u; k++) { // the next picture where the nearest can't see behind an edge
        uint met = picture_ray(f.kind, f.k[k], f.level, lo_, ld, t);
        if (met == PIC_HIDDEN) continue;
        if (met == PIC_MET) { o.depth = NEAR / max(t * dot(d, looks()), NEAR); o.id = uint2(i.id.x | PIC_SEEN, asuint(t)); }
        break;
    }
    return o;
#else
#ifdef FIGURE
    if (figure_hit(s, lo_, ld, 2.0 / (p.forward.w * size.y), t)) {
        o.depth = NEAR / max(t * dot(d, looks()), NEAR);
        o.id.y |= half_write(t) << 16; // (scene_resolve starts there)
    }
    return o;
#endif
    // two shapes that share a face: the lower number shows, whatever order they are drawn in (2026-12-27: that order had decided, and
    // changed while one walked). A few millionths of the distance, further away: never above the box's
    // A vfx look's shape (lib/hit.slang's look_shape_hit): met to a quarter of a pixel, and scene_resolve starts there
    look_cone = 0.5 / (p.forward.w * size.y);
    if (shape_hit(s, lo_, ld, 0.0, 1e30, t, n)) {
        o.depth = NEAR / max(t * dot(d, looks()), NEAR) * (1.0 - float((o.id.y + 7u * o.id.x) & 63u) * 1.1920929e-7);
        if (s.kind == 5u) o.id.y |= half_write(t) << 16;
    }
    return o;
#endif
}
