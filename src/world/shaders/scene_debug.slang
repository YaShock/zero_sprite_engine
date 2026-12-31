// S0b check view: each ray meets the scene's shapes exactly, by brute force over the instances
// (world bounds) and their prototype's shapes (bounds in the prototype's frame), with a hard sun
// shadow. Slow by design: it shows that the scene arrived on the GPU as the file says, and it is
// the picture the brick march (S0c) has to reproduce. Not the renderer, not benchmarked. Shaded
// as scene_shade is (lib/light.slang, since S0d).

struct Shape {
    float3 center; uint kind;        // 0 box, 1 sphere, 2 capsule, 3 convex
    float3 size;   uint material;
    float3 t0;     float round_;
    float3 t1;     uint plane_first;
    float3 t2;     uint plane_count;
    float3 lo;     uint core;
    float3 hi;     uint pad;
};

struct Instance {
    float3 at; uint first_shape;
    float3 c0; uint shape_count;
    float3 c1; uint proto;
    float3 c2; uint pad0;
    float3 lo; uint pad1;
    float3 hi; uint pad2;
};

struct Push {
    float4 size_time; // width, height, time, 0
    float4 eye;
    float4 forward;   // xyz, w = focal length
    float4 right;
    float4 up;
    float4 sun;       // direction to the sun
    uint4 counts;     // instances, ground material
    float4 ground;    // half size x, z
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] StructuredBuffer<Shape> shapes;
[[vk::binding(2, 0)]] StructuredBuffer<float4> planes;
[[vk::binding(3, 0)]] StructuredBuffer<Instance> instances;
[[vk::binding(4, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(5, 0)]] ConstantBuffer<Light> light;
[[vk::binding(6, 0)]] StructuredBuffer<float4> sky_map; // E3f

static const uint NONE = 0xffffffffu;

struct Hit {
    float t;
    float3 n;
    uint material;
};

float3 guard(float3 d) {
    return float3(abs(d.x) < 1e-12 ? 1e-12 : d.x, abs(d.y) < 1e-12 ? 1e-12 : d.y, abs(d.z) < 1e-12 ? 1e-12 : d.z);
}

float2 box_span(float3 o, float3 inv, float3 lo, float3 hi) {
    float3 a = (lo - o) * inv, b = (hi - o) * inv;
    float3 mn = min(a, b), mx = max(a, b);
    return float2(max(max(mn.x, mn.y), mn.z), min(min(mx.x, mx.y), mx.z));
}

// A ray (ro, rd in the prototype's frame) against one shape; n comes back in that frame.
void hit_shape(Shape s, float3 ro, float3 rd, inout Hit h) {
    if (s.kind == 1u) { // sphere
        float3 oc = ro - s.center;
        float b = dot(oc, rd), c = dot(oc, oc) - s.size.x * s.size.x, k = b * b - c;
        if (k < 0.0) return;
        float t = -b - sqrt(k);
        if (t > 0.0 && t < h.t) { h.t = t; h.n = normalize(oc + rd * t); h.material = s.material; }
        return;
    }
    if (s.kind == 2u) { // capsule from center to size, radius round_ (Quilez)
        float3 pa = s.center, pb = s.size;
        float r = s.round_;
        float3 ba = pb - pa, oa = ro - pa;
        float baba = dot(ba, ba), bard = dot(ba, rd), baoa = dot(ba, oa), rdoa = dot(rd, oa), oaoa = dot(oa, oa);
        float a = baba - bard * bard, b = baba * rdoa - baoa * bard, c = baba * oaoa - baoa * baoa - r * r * baba;
        float k = b * b - a * c;
        if (k < 0.0) return;
        float t = (-b - sqrt(k)) / a;
        float y = baoa + t * bard;
        if (y <= 0.0 || y >= baba) {
            float3 oc = y <= 0.0 ? oa : ro - pb;
            b = dot(rd, oc); c = dot(oc, oc) - r * r; k = b * b - c;
            if (k < 0.0) return;
            t = -b - sqrt(k);
        }
        if (t > 0.0 && t < h.t) {
            float3 q = ro + rd * t - pa;
            float along = clamp(dot(q, ba) / baba, 0.0, 1.0);
            h.t = t; h.n = normalize(q - ba * along); h.material = s.material;
        }
        return;
    }
    // box or convex: in the shape's own axes
    float3 rel = ro - s.center;
    float3 q = float3(dot(rel, s.t0), dot(rel, s.t1), dot(rel, s.t2));
    float3 qd = guard(float3(dot(rd, s.t0), dot(rd, s.t1), dot(rd, s.t2)));
    float3 inv = 1.0 / qd;
    float3 a = (-s.size - q) * inv, b = (s.size - q) * inv;
    float3 mn = min(a, b), mx = max(a, b);
    float tn = max(max(mn.x, mn.y), mn.z), tf = min(min(mx.x, mx.y), mx.z);
    float3 nl = tn == mn.x ? float3(-sign(qd.x), 0, 0) : tn == mn.y ? float3(0, -sign(qd.y), 0) : float3(0, 0, -sign(qd.z));
    uint material = s.material;
    if (s.kind == 3u) {
        for (uint i = 0; i < s.plane_count; i++) {
            float4 pl = planes[s.plane_first + i];
            float denom = dot(pl.xyz, qd), num = pl.w - dot(pl.xyz, q);
            if (abs(denom) < 1e-12) {
                if (num < 0.0) return;
                continue;
            }
            float t = num / denom;
            if (denom < 0.0) {
                if (t > tn) { tn = t; nl = pl.xyz; }
            } else {
                tf = min(tf, t);
            }
        }
    }
    if (tn > tf || tn <= 0.0 || tn >= h.t) return;
    h.t = tn;
    h.n = s.t0 * nl.x + s.t1 * nl.y + s.t2 * nl.z;
    h.material = material;
}

Hit trace(float3 o, float3 d, float tmax, bool any_hit) {
    Hit h;
    h.t = tmax; h.n = float3(0, 1, 0); h.material = NONE;
    if (d.y < 0.0) {
        float t = -o.y / d.y;
        float3 q = o + d * t;
        if (t < h.t && abs(q.x) <= p.ground.x && abs(q.z) <= p.ground.y) {
            h.t = t; h.n = float3(0, 1, 0); h.material = p.counts.y;
            if (any_hit) return h;
        }
    }
    float3 inv = 1.0 / guard(d);
    for (uint i = 0; i < p.counts.x; i++) {
        Instance I = instances[i];
        float2 span = box_span(o, inv, I.lo, I.hi);
        if (span.x > span.y || span.y < 0.0 || span.x > h.t) continue;
        float3 rel = o - I.at;
        float3 lo_ = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
        float3 ld = float3(dot(d, I.c0), dot(d, I.c1), dot(d, I.c2));
        float3 linv = 1.0 / guard(ld);
        Hit local = h;
        local.material = NONE;
        for (uint k = 0; k < I.shape_count; k++) {
            Shape s = shapes[I.first_shape + k];
            float2 sp = box_span(lo_, linv, s.lo, s.hi);
            if (sp.x > sp.y || sp.y < 0.0 || sp.x > local.t) continue;
            hit_shape(s, lo_, ld, local);
            if (any_hit && local.material != NONE) break;
        }
        if (local.material != NONE) {
            h.t = local.t;
            h.n = normalize(I.c0 * local.n.x + I.c1 * local.n.y + I.c2 * local.n.z);
            h.material = local.material;
            if (any_hit) return h;
        }
    }
    return h;
}

#include "lib/light.slang"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float3 o = p.eye.xyz;

    Hit h = trace(o, d, 1e30, false);
    float3 col = sky_seen(d, 2.0 / (p.forward.w * size.y), p.size_time.z);
    if (h.material != NONE) {
        float3 q = o + d * h.t;
        float3 n = dot(h.n, d) > 0.0 ? -h.n : h.n;
        float lit = 1.0;
        if (dot(n, light.sun.xyz) > 0.0 && (p.counts.z & 1u) != 0u && trace(q + n * 2e-3, light.sun.xyz, 1e30, true).material != NONE) lit = 0.0;
        col = shade_surface(n, -d, h.material, lit);
    }
    frame_image[id.xy] = float4(display_value(col), 1.0);
}
