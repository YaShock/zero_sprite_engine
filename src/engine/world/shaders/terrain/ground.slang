// The ground's rings (src/demos/terrain/ground.odin) and the search along a ray through them. All places here are from the
// rings' centre. LARGE_TERRAIN.md, stage 1.
struct Push {
    float4 size_time; // width, height, a pixel's angle, how many rings
    float4 eye;       // w: the highest ground
    float4 forward;   // w: focal length
    float4 right;     // w, up.w: the pixel's place moved by so much (pixels)
    float4 up;
    uint4 more;       // way C's step (points), the nearest ring's in w; the eye under the lid; first row
};
[[vk::push_constant]] ConstantBuffer<Push> p;

static const int N = 1024;
static const float FINEST = 0.25;
static const int TOP_K = 7;
static const float RIM = 0.9, BLEND = 0.2; // of a ring's half width: where the next one has taken over, over how much of it
static const float NONE_T = 1e30;

[[vk::binding(0, 0)]] Sampler2D<float> heights; // ring under ring
[[vk::binding(1, 0)]] Sampler2D<float> tops;    // ring under ring; k = 1, 2, .. side by side

float cell_of(int ring) { return FINEST * float(1u << uint(ring)); }
float half_of(int ring) { return cell_of(ring) * float(N / 2); }
int rings() { return int(p.size_time.w); }

// The four points of cell c of a ring: (0,0), (1,0), (0,1), (1,1)
float4 corners(int ring, int2 c) {
    c = clamp(c, int2(0), int2(N - 2));
    float4 g = heights.Gather((float2(c) + 1.0 + float2(0, ring * N)) / float2(N, N * 7));
    return g.wzxy;
}
float bilinear(float4 h, float2 f) { return lerp(lerp(h.x, h.y, f.x), lerp(h.z, h.w, f.x), f.y); }

float ring_height(int ring, float2 at) {
    float2 q = at / cell_of(ring) + float(N / 2);
    float2 c = clamp(floor(q), 0.0, float(N - 2));
    return bilinear(corners(ring, int2(c)), clamp(q - c, 0.0, 1.0));
}

// How far from the eye in plan, the larger of x and z: it alone says how fine the ground is read
float plan(float2 at) { float2 d = abs(at - p.eye.xz); return max(d.x, d.y); }
int ring_of(float far_) {
    int ring = 0;
    while (ring < rings() - 1 && far_ >= RIM * half_of(ring)) ring++;
    return ring;
}
float share_of(int ring, float far_) { // of the next ring
    return ring >= rings() - 1 ? 0.0 : saturate((far_ / half_of(ring) - (RIM - BLEND)) / BLEND);
}
// THE ground: the one height all ways are held to
float ground(float2 at) {
    float far_ = plan(at);
    int ring = ring_of(far_);
    float w = share_of(ring, far_), h = ring_height(ring, at);
    return w > 0.0 ? lerp(h, ring_height(ring + 1, at), w) : h;
}

float3 ray_of(float2 px) {
    float2 size = p.size_time.xy;
    float2 uv = (2.0 * (px + 0.5 + float2(p.right.w, p.up.w)) - size) / size.y;
    return normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
}

float top_of(int ring, int k, int2 c) {
    int n = N >> k;
    if (any(c < 0) || any(c >= n)) return -1e30;
    return tops.Load(int3(N - (N >> (k - 1)) + c.x, ring * (N / 2) + c.y, 0));
}

// The first ground along o + d t from t on; steps: squares looked at
float march(float3 o, float3 d, float t, int k, inout uint steps) {
    float across = max(max(abs(d.x), abs(d.z)), 1e-6);
    if (o.y + d.y * t > p.eye.w) {
        if (d.y >= 0.0) return NONE_T;
        t = max(t, (p.eye.w - o.y) / d.y);
    }
    int ring = ring_of(t * across), last = rings() - 1;
    float2 inv = 1.0 / float2(abs(d.x) < 1e-9 ? 1e-9 : d.x, abs(d.z) < 1e-9 ? 1e-9 : d.z);
    for (uint i = 0u; i < 512u; i++) {
        float rim = (ring == last ? 0.999 : RIM) * half_of(ring) / across;
        if (t >= rim) {
            if (ring == last) return NONE_T;
            ring++; k = max(k - 1, 1);
            continue;
        }
        steps++;
        float s0 = cell_of(ring), s = s0 * float(1u << uint(k));
        float2 at = o.xz + d.xz * t;
        int2 c = int2(floor(at / s)); // from the centre
        float2 edge = (float2(c) + step(0.0, d.xz)) * s;
        float2 out_ = (edge - o.xz) * inv;
        float te = min(min(out_.x, out_.y), rim);
        float nudge = s0 * 1e-3;
        if (k > 0) {
            float top = top_of(ring, k, c + (N >> (k + 1)));
            float y0 = o.y + d.y * t, y1 = o.y + d.y * te;
            if (min(y0, y1) > top) { t = max(te, t) + nudge; k = min(k + 1, TOP_K); continue; }
            if (y0 > top) t = max(t, (top - o.y) / d.y);
            k--;
            continue;
        }
        // one cell: how far over the ground at its ends and middle, then the crossing
        float2 a = at / s0 - float2(c), b = (o.xz + d.xz * te) / s0 - float2(c);
        float4 h = corners(ring, c + N / 2);
        float wa = share_of(ring, t * across), wb = share_of(ring, te * across);
        float ga = bilinear(h, a), gb = bilinear(h, b), gm = bilinear(h, 0.5 * (a + b));
        if (wb > 0.0) {
            int2 c1 = c >> 1;
            float4 h1 = corners(ring + 1, c1 + N / 2);
            float2 a1 = 0.5 * (a + float2(c - (c1 << 1))), b1 = 0.5 * (b + float2(c - (c1 << 1)));
            ga = lerp(ga, bilinear(h1, a1), wa); gb = lerp(gb, bilinear(h1, b1), wb);
            gm = lerp(gm, bilinear(h1, 0.5 * (a1 + b1)), 0.5 * (wa + wb));
        }
        float fa = o.y + d.y * t - ga, fb = o.y + d.y * te - gb, fm = o.y + d.y * 0.5 * (t + te) - gm;
        if (fa <= 0.0) return t;
        if (fm <= 0.0 || fb <= 0.0) { // the parabola through the three
            float A = 2.0 * (fa + fb - 2.0 * fm), B = 4.0 * fm - 3.0 * fa - fb;
            float D = sqrt(max(B * B - 4.0 * A * fa, 0.0));
            float x = 2.0 * fa / max(-B + D, 1e-12);
            return t + (te - t) * saturate(x);
        }
        t = max(te, t) + nudge;
        k = 1;
    }
    return t;
}
