// 2026-12-19: the surface cells' update (lib/gi_cells.slang): a thread a cell. A cell seen (by the
// gather) in the last 2 frames traces gi.cells.x cosine-weighted rays from where it was made
// (gi.cells.w while it holds fewer than 8), their hits shaded by gi_trace (the sun, the lights, the
// sky, the bounce from the cells there, made and asked for); one only asked for (a seen cell's ray
// met it) traces one, its hits only reading (the bounce stops there); a cell's rays follow its own
// stratified sequence (64 strata in u1, a golden step in u2), unbroken as the eye moves. The mean
// is kept over up to gi.cells.y rays; a settled cell sleeps (gc_due); one unasked for GC_KEEP frames is freed.
#include "lib/gi_common.slang"
#include "lib/blue_noise.slang"

static const float GC_YOUNG = 8.0; // young (gi.cells.w rays a frame) until it holds this many (64 tried 2026-12-19: walking 0.68 vs 0.81 levels from the settled picture, but more flicker frame to frame, 0.71 vs 0.58, and +0.6 ms walking)
static const float GC_CHANGE = 0.5; // the short mean this far (a share of the larger) from the long one: a change

[[vk::binding(27, 0)]] StructuredBuffer<uint> gc_list; // gi_cells_due's

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= gc_list[3]) return;
    uint s = gc_list[4u + id.x];
    uint frame = uint(gi.cells.z), asked = gc_asked[s], age = frame - (asked >> 1);
    float4 l = gc_light[s];
    bool seen = (asked & 1u) != 0u && age <= 2u;
    gc_mode = seen ? 1u : 0u;
    float4 pt = gc_point[s];
    uint inst = gc_meta[s].x; // (its point and normal in its instance's frame: it moves with it)
    float3 P = gc_world(inst, pt.xyz), N = gc_world_dir(inst, unpack_normal(asuint(pt.w)));
    float3 T = normalize(cross(N, abs(N.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0)));
    float3 B = cross(N, T);
    uint rays = seen ? uint(l.w < GC_YOUNG ? gi.cells.w : gi.cells.x) : 1u; // (rays must divide 64 for the strata)
    // 2026-12-19 (the user, option 1 of the denoising review): each cell's sequence offset (its
    // Cranley-Patterson rotation) read from a blue-noise mask at its place on its face (Georgiev &
    // Fajardo 2016, Heitz & Belcour 2019), not a hash: neighbouring cells then sample the hemisphere's
    // other parts on the same frame, their errors opposite, so the 3 x 3 smoothing cancels them
    // instead of leaving cell-sized patches. The mask shifted (toroidally) per face, level and slab
    uint4 m = gc_meta[s];
    Cell_Frame cf = gc_frame_at(pt.xyz, unpack_normal(asuint(pt.w)), float(m.y & 255u), m.y > 255u);
    uint sh = gc_hash(m.x * 7u + m.z * 131u + m.y * 1031u + m.w * 8191u);
    float2 bn = blue_noise(cf.c + int2(sh & 63u, (sh >> 6) & 63u));
    float3 sum = 0.0;
    uint turn = frame / gc_period(l.w, (asked & 1u) != 0u); // (all of a frame's cells on the same step of the sequence: their rays alike, half the time)
    for (uint r = 0u; r < rays; r++) {
        uint k = turn * rays + r;
        float u1 = frac((float(k % 64u) + 0.5) / 64.0 + bn.x);
        float u2 = frac(float(k) * 0.61803399 + bn.y);
        float rr = sqrt(u1), phi = 6.2831853 * u2;
        float3 d = normalize(T * (rr * cos(phi)) + B * (rr * sin(phi)) + N * sqrt(max(1.0 - u1, 0.0)));
        sum += gi_trace(P + N * 2e-3, d, 1e30).rgb;
    }
    // 2026-12-19: the long mean (up to gi.cells.y rays: a settled cell barely moves, so the picture
    // doesn't shimmer, as it did with 128 rays: ~1.5% a frame) and the short one beside it; when the
    // short leaves the long by more than its own noise the light has changed: the long starts again
    // from the short (a real change shows within ~GC_FAST rays, not gi.cells.y)
    float3 smp = sum / float(rays);
    float4 fa = gc_fast[s];
    float fk = min(fa.w + float(rays), GC_FAST);
    fa = float4(lerp(fa.rgb, smp, float(rays) / fk), fk);
    float kept = min(l.w + float(rays), gi.cells.y);
    float3 mean = lerp(l.rgb, smp, float(rays) / kept);
    float ls = dot(mean, float3(0.2126, 0.7152, 0.0722)), lf = dot(fa.rgb, float3(0.2126, 0.7152, 0.0722));
    if (fa.w >= GC_FAST && kept > GC_FAST && abs(lf - ls) > GC_CHANGE * max(ls, lf) + 1e-30) { mean = fa.rgb; kept = fa.w; }
    gc_fast[s] = fa;
    gc_light[s] = float4(mean, kept);
}
