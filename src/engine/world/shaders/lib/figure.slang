// 2026-12-24: a body (scene/gpu.odin's kind 4; the maze's goblins): bones, each a capsule that may taper and be
// pressed flat, melted into one another or cut out: met by sphere tracing, by the camera's pixels alone (shadows
// and the rest take the plain capsule inside). Its bones are in `planes`, two float4 each (scene/gpu.odin's bone_pack): the first end and
// both radii (halves; < 0: cut out), the way to the other (in the pressed space), the melt and the press (halves, its axis in their signs).
// After scene.slang and a global Buffer<float4> planes.

#include "halves.slang"
struct Bone {
    float3 a, b;
    float ra, rb, melt;
    float3 press; // what the space round it is stretched by
};
Bone bone_read(Shape s, uint k) {
    float4 a = planes[s.plane_first + 2u * k], b = planes[s.plane_first + 2u * k + 1u];
    uint r = asuint(a.w), m = asuint(b.w), axis = (m >> 31) | ((m >> 14) & 2u);
    Bone o;
    o.a = a.xyz; o.b = b.xyz; o.ra = half_read(r >> 16); o.rb = half_read(r & 0xffffu);
    o.melt = half_read((m >> 16) & 0x7fffu);
    o.press = 1.0 + half_read(m & 0x7fffu) * select(uint3(axis) == uint3(0u, 1u, 2u), float3(1.0), float3(0.0));
    return o;
}

// About how far q is from it, and which way out; bones: which count (bits)
float figure_dist(Shape s, float3 q, uint bones, out float3 n) {
    float d = 1e3;
    n = 0.0;
    for (; bones != 0u; bones &= bones - 1u) {
        Bone c = bone_read(s, firstbitlow(bones));
        float3 r = (q - c.a) * c.press;
        float h = saturate(dot(r, c.b) / max(dot(c.b, c.b), 1e-9));
        float3 e = r - c.b * h;
        float l = max(length(e), 1e-6), cut = c.ra < 0.0 ? -1.0 : 1.0;
        e *= c.press / l; // (its slope in the space before the press)
        float g = length(e), o = (l - lerp(abs(c.ra), abs(c.rb), h)) / g;
        float was = d * cut;
        h = saturate(0.5 + 0.5 * (was - o) / c.melt);
        d = cut * (lerp(was, o, h) - c.melt * h * (1.0 - h));
        n = cut * lerp(n * cut, e / g, h);
    }
    return d;
}

// Where a ray passes through a bone alone, its radii `grow` more (in the pressed space, where it is a cone between two
// balls and the ray still straight): in, out; none: in > out. No marching (2026-12-25)
float2 bone_span(Bone c, float3 o, float3 d, float grow) {
    float3 q = (o - c.a) * c.press, w = d * c.press;
    float ra = abs(c.ra) + grow, dr = abs(c.rb) + grow - ra, bb = max(dot(c.b, c.b), 1e-9);
    float h0 = dot(q, c.b) / bb, h1 = dot(w, c.b) / bb, r0 = ra + dr * h0, ww = dot(w, w), qw = dot(q, w), qq = dot(q, q);
    float2 s = float2(1e30, -1e30);
    // the cone: |q|² - (its part along b)² = radius²
    float a = ww - (bb + dr * dr) * h1 * h1, b = qw - bb * h0 * h1 - dr * h1 * r0, k = b * b - a * (qq - bb * h0 * h0 - r0 * r0);
    if (k >= 0.0 && abs(a) > 1e-9) {
        float2 t = (-b + float2(-1.0, 1.0) * sqrt(k)) / a, h = h0 + h1 * t;
        [unroll] for (uint i = 0u; i < 2u; i++) if (h[i] >= 0.0 && h[i] <= 1.0) s = float2(min(s.x, t[i]), max(s.y, t[i]));
    }
    // the balls at its ends, each past its end
    k = qw * qw - ww * (qq - ra * ra);
    if (k >= 0.0) {
        float2 t = (-qw + float2(-1.0, 1.0) * sqrt(k)) / ww, h = h0 + h1 * t;
        [unroll] for (uint i = 0u; i < 2u; i++) if (h[i] <= 0.0) s = float2(min(s.x, t[i]), max(s.y, t[i]));
    }
    float3 e = q - c.b;
    float ew = dot(e, w), rb = ra + dr;
    k = ew * ew - ww * (dot(e, e) - rb * rb);
    if (k >= 0.0) {
        float2 t = (-ew + float2(-1.0, 1.0) * sqrt(k)) / ww, h = h0 + h1 * t;
        [unroll] for (uint i = 0u; i < 2u; i++) if (h[i] >= 1.0) s = float2(min(s.x, t[i]), max(s.y, t[i]));
    }
    return s;
}

// Where a ray (its frame) meets it: pixel: a pixel's width a metre off
bool figure_hit(Shape s, float3 o, float3 d, float pixel, out float t) {
    float2 span = box_span(o, 1.0 / guard(d), s.lo, s.hi), met = float2(1e30, -1e30);
    t = 0.0;
    uint bones = 0u;
    float melt = half_read(s.core); // (the most of any of its bones': a neighbour's may reach further than its own)
    if (s.plane_count > 2u) for (uint k = 0; k * 2u < s.plane_count; k++) { // only those it comes near, and only there
        Bone c = bone_read(s, k);
        float3 w = c.a + 0.5 * c.b - o; // (first the ball round it: most are far off)
        float r = 0.5 * length(c.b) + max(abs(c.ra), abs(c.rb)) + melt, m = dot(w, d);
        if (dot(w, w) - m * m >= r * r) continue;
        float press = max(c.press.x, max(c.press.y, c.press.z));
        float2 way = bone_span(c, o, d, melt * press);
        if (way.x > way.y) continue;
        bones |= 1u << k;
        if (c.ra < 0.0) continue;
        way = bone_span(c, o, d, 0.5 * melt * press); // (melting, the skin swells a quarter of it where two bones meet, a little more where three: a ray further off meets nothing)
        if (way.x <= way.y) met = float2(min(met.x, way.x), max(met.y, way.y));
    } else bones = 1u;
    if (bones == 0u) return false;
    if ((bones & (bones - 1u)) == 0u) { // one alone (most limbs, and most rays that meet the rest near one): where it is met
        Bone c = bone_read(s, firstbitlow(bones));
        if (c.ra < 0.0) return false;
        float near_ = max(0.4 * pixel * length(c.a - o), 3e-4); // (as near as the steps below stop: thin ends stay seen)
        float2 way = bone_span(c, o, d, near_);
        t = clamp(way.x + near_, 0.0, max(way.y, 0.0));
        return way.x <= way.y && way.y > 0.0;
    }
    t = max(max(span.x, met.x), 0.0);
    span.y = min(span.y, met.y);
    float3 n;
    for (uint i = 0; i < 32u && t < span.y; i++) {
        float r = figure_dist(s, o + d * t, bones, n);
        if (r < max(0.4 * pixel * t, 3e-4)) return true;
        t += r; // (tried: further where the surface slants, 0.1 ms less: it tore the noses where they melt into the brow)
    }
    return false;
}
