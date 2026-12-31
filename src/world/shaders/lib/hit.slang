// A shape read from a texel buffer of Shape records (7 uint4 each), and the exact ray-shape test
// (the check view's): used by the march (lib/march.slang) and the drawn outlines
// (raster/outline.slang). Included after scene.slang and a global Buffer<float4> planes.

Shape shape_read(Buffer<uint4> buf, uint i) {
    uint b = i * 7;
    uint4 a0 = buf[b], a1 = buf[b + 1], a2 = buf[b + 2], a3 = buf[b + 3],
          a4 = buf[b + 4], a5 = buf[b + 5], a6 = buf[b + 6];
    Shape s;
    s.center = asfloat(a0.xyz); s.kind = a0.w;
    s.size = asfloat(a1.xyz);   s.material = a1.w;
    s.t0 = asfloat(a2.xyz);     s.round_ = asfloat(a2.w);
    s.t1 = asfloat(a3.xyz);     s.plane_first = a3.w;
    s.t2 = asfloat(a4.xyz);     s.plane_count = a4.w;
    s.lo = asfloat(a5.xyz);     s.core = a5.w;
    s.hi = asfloat(a6.xyz);     s.pad = a6.w;
    return s;
}

static float look_cone = 0.0; // (look_shape_hit's; set where there are none too)
#ifdef VFX_SHAPES
// A ray against a shape that is a vfx look (lib/scene.slang's kind 5), entering within (t0, t1): sphere
// traced inside its box, in its own frame (rd a unit vector); a ray from inside it or from its surface
// leaves it first, as the exact shapes meet only the faces a ray enters. The normal from four more
// distances (a tetrahedron), in the prototype's frame. look_cone: met that close, as a share of t (the
// drawn outline's a quarter of a pixel: raster/outline.slang); else to a tenth of a millimetre.
static const uint LOOK_STEPS = 128;
bool look_shape_hit(Shape s, float3 ro, float3 rd, float t0, float t1, out float t, out float3 n) {
    t = 0.0; n = float3(0, 1, 0);
    float3 rel = ro - s.center;
    float3 q = float3(dot(rel, s.t0), dot(rel, s.t1), dot(rel, s.t2));
    float3 qd = guard(float3(dot(rd, s.t0), dot(rd, s.t1), dot(rd, s.t2)));
    float3 inv = 1.0 / qd;
    float3 a = (-s.size - q) * inv, b = (s.size - q) * inv;
    float3 mn = min(a, b), mx = max(a, b);
    float tn = max(max(mn.x, mn.y), mn.z), tf = min(min(mx.x, mx.y), mx.z);
    float from = max(tn, max(t0, 0.0)), to = min(tf, t1);
    if (from >= to) return false;
    t = from;
    float d = look_shape_local(s, q + qd * t);
    uint i = 0u;
    for (; i < LOOK_STEPS && d < 1e-4 && t < to; i++) { // inside or on it: out first
        t += max(-d, 0.0) + 2e-3;
        d = look_shape_local(s, q + qd * t);
    }
    for (; i < LOOK_STEPS && t < to; i++) {
        float eps = max(1e-4 + 2e-5 * t, look_cone * t);
        if (d < eps) {
            float3 x = q + qd * t;
            float h = max(eps, 5e-4);
            float2 k = float2(1.0, -1.0);
            float3 nl = k.xyy * look_shape_local(s, x + k.xyy * h) + k.yyx * look_shape_local(s, x + k.yyx * h)
                      + k.yxy * look_shape_local(s, x + k.yxy * h) + k.xxx * look_shape_local(s, x + k.xxx * h);
            nl = normalize(nl + 1e-9);
            n = s.t0 * nl.x + s.t1 * nl.y + s.t2 * nl.z;
            return t > max(t0, 0.0);
        }
        t += d;
        d = look_shape_local(s, q + qd * t);
    }
    return false;
}
#endif

// A ray against one shape (the check view's test), entering within (t0, t1): t and the normal
// in the shape's prototype frame; inner: it met one of a convex shape's inner faces (E2: a
// breakable box's broken faces, drawn in its core material; round_ holds how many of its planes,
// the first, are its own faces, 0: all are).
bool shape_hit(Shape s, float3 ro, float3 rd, float t0, float t1, out float t, out float3 n, out bool inner) {
    t = 0.0; n = float3(0, 1, 0); inner = false;
#ifdef VFX_SHAPES
    if (s.kind == 5u) return look_shape_hit(s, ro, rd, t0, t1, t, n);
#endif
    if (s.kind == 1u) { // sphere
        float3 oc = ro - s.center;
        float b = dot(oc, rd), c = dot(oc, oc) - s.size.x * s.size.x, k = b * b - c;
        if (k < 0.0) return false;
        t = -b - sqrt(k);
        if (!(t > max(t0, 0.0) && t < t1)) return false; // NaN fails too (a capsule of no length: 0/0)
        n = normalize(oc + rd * t);
        return true;
    }
    if (s.kind == 2u) { // capsule from center to size, radius round_ (Quilez)
        float3 pa = s.center, pb = s.size;
        float r = s.round_;
        float3 ba = pb - pa, oa = ro - pa;
        float baba = dot(ba, ba), bard = dot(ba, rd), baoa = dot(ba, oa), rdoa = dot(rd, oa), oaoa = dot(oa, oa);
        float a = baba - bard * bard, b = baba * rdoa - baoa * bard, c = baba * oaoa - baoa * baoa - r * r * baba;
        float k = b * b - a * c;
        if (k < 0.0) return false;
        t = (-b - sqrt(k)) / a;
        float y = baoa + t * bard;
        if (y <= 0.0 || y >= baba) {
            float3 oc = y <= 0.0 ? oa : ro - pb;
            b = dot(rd, oc); c = dot(oc, oc) - r * r; k = b * b - c;
            if (k < 0.0) return false;
            t = -b - sqrt(k);
        }
        if (!(t > max(t0, 0.0) && t < t1)) return false; // NaN fails too (a capsule of no length: 0/0)
        float3 q = ro + rd * t - pa;
        n = normalize(q - ba * clamp(dot(q, ba) / baba, 0.0, 1.0));
        return true;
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
    // planes only narrow the box's span: a ray missing the box misses the shape (most tests;
    // a plane read waits its full latency, so they are not read for those)
    if (tn > tf || tf <= max(t0, 0.0) || tn >= t1) return false;
    uint face = 0xffffffffu;
    if (s.kind == 3u) {
        for (uint i = 0; i < s.plane_count; i += 4u) {
            // four reads at once (a loop reading one plane per turn waited for each)
            float4 pls[4];
            [unroll] for (uint j = 0; j < 4u; j++) pls[j] = planes[s.plane_first + min(i + j, s.plane_count - 1u)];
            [unroll] for (uint j = 0; j < 4u; j++) {
                float4 pl = pls[j];
                float denom = dot(pl.xyz, qd), num = pl.w - dot(pl.xyz, q);
                if (abs(denom) < 1e-12) {
                    if (num < 0.0) return false;
                    continue;
                }
                float tp = num / denom;
                if (denom < 0.0) {
                    if (tp > tn) { tn = tp; nl = pl.xyz; face = i + j; }
                } else {
                    tf = min(tf, tp);
                }
            }
            if (tn > tf) return false;
        }
    }
    if (!(tn <= tf && tn > max(t0, 0.0) && tn < t1)) return false;
    t = tn;
    n = s.t0 * nl.x + s.t1 * nl.y + s.t2 * nl.z;
    inner = s.kind == 3u && s.round_ > 0.5 && face != 0xffffffffu && face >= uint(s.round_ + 0.5);
    return true;
}

bool shape_hit(Shape s, float3 ro, float3 rd, float t0, float t1, out float t, out float3 n) {
    bool inner;
    return shape_hit(s, ro, rd, t0, t1, t, n, inner);
}

// The material a hit sees (inner: shape_hit's)
uint hit_material(Shape s, bool inner) { return inner ? s.core : s.material; }

