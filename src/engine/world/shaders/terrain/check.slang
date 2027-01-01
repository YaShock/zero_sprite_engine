// A way's distances against the exact ones: right when within what the 3 x 3 pixels round it show (an outline within a pixel)
#ifdef LIVE
#include "live_ground.slang"
#define AT(n) n - 2
#else
#include "ground.slang"
#define AT(n) n
#endif
[[vk::binding(AT(2), 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> exact;
[[vk::binding(AT(3), 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(AT(4), 0)]] RWStructuredBuffer<uint> counts; // pixels, ground; wrong; holes; ground in the sky; off by over a thousandth
// (live: also where the wrong ones lie: the furthest right, down, left, up)
void off(int2 c, int2 size) {
    InterlockedAdd(counts[2], 1u);
    InterlockedMax(counts[8], uint(c.x)); InterlockedMax(counts[9], uint(c.y));
    InterlockedMax(counts[10], uint(size.x - 1 - c.x)); InterlockedMax(counts[11], uint(size.y - 1 - c.y));
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    int2 size = int2(p.size_time.xy), c = int2(id.xy);
    if (any(c >= size)) return;
    float lo = 1e30, hi = 0.0, t = found[c], e = exact[c];
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float n = exact[clamp(c + int2(x, y), int2(0), size - 1)];
        lo = min(lo, n); hi = max(hi, n);
    }
    InterlockedAdd(counts[0], 1u);
    if (e < NONE_T) InterlockedAdd(counts[1], 1u);
    if (t >= NONE_T) { if (hi < NONE_T) { off(c, size); InterlockedAdd(counts[3], 1u); } return; }
    if (lo >= NONE_T) { off(c, size); InterlockedAdd(counts[4], 1u); return; }
    if (t < lo * 0.998 || t > hi * 1.002) off(c, size);
    if (abs(t - e) > 1e-3 * e) InterlockedAdd(counts[5], 1u);
}
