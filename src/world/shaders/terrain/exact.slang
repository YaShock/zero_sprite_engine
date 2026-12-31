// The slow, sure search all ways are held to: a quarter of a cell at a time, then halved
#ifdef LIVE
#include "live_ground.slang"
[[vk::binding(1, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
#else
#include "ground.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
#endif
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
#ifdef LIVE
    id.y += uint(p.more.x);
#else
    id.y += p.more.z;
#endif
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    float3 o = p.eye.xyz, d = ray_of(float2(id.xy));
    float across = max(max(abs(d.x), abs(d.z)), 0.05), t = 0.0, t0 = 0.0;
    int last = rings() - 1, ring = 0;
#ifdef LIVE
    static const float END = 1.3; // (the last ring is not round the eye: ground() ends it)
#else
    static const float END = 0.999;
#endif
    float end = END * half_of(last) / max(max(abs(d.x), abs(d.z)), 1e-6);
    if (o.y > p.eye.w) { if (d.y >= 0.0) { found[id.xy] = NONE_T; return; } t = t0 = (p.eye.w - o.y) / d.y; }
    bool met = false;
    for (uint i = 0u; i < 40000u && t < end; i++) {
        float y = o.y + d.y * t;
        if (d.y >= 0.0 && y > p.eye.w) break;
        if (y <= ground(o.xz + d.xz * t)) { met = true; break; }
        while (ring < last && t * max(abs(d.x), abs(d.z)) >= RIM * half_of(ring)) ring++;
        t0 = t; t += 0.25 * cell_of(ring) / across;
    }
    if (met) for (uint i = 0u; i < 20u; i++) {
        float m = 0.5 * (t0 + t);
        if (o.y + d.y * m <= ground(o.xz + d.xz * m)) t = m; else t0 = m;
    }
    found[id.xy] = met ? t : NONE_T;
}
