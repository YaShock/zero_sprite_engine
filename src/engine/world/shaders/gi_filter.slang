// 2026-12-19: the gather's smoothing (after the screen probes' filter): each texel's light averaged
// with its neighbours' within gi.filter.x texels that lie on its own surface
// (normal within ~25°, point within 5 cm of its plane or 2% of the distance: gi_read's test), by a
// Gaussian over the distance. It keeps nothing between frames: the cells' light it smooths stays
// put as the eye moves, so the smoothing does too (the cells' own noise, a few % a cell, goes)
#include "lib/halves.slang"
#include "lib/gi_common.slang"

[[vk::binding(23, 0)]] Buffer<uint4> gather_raw; // gi_gather's texels, before smoothing

float3 halves(uint4 v) { return float3(half_read(v.x), half_read(v.x >> 16), half_read(v.y)); }

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint2 size = uint2(p.size_time.xy);
    uint2 low = (size + 3u) / 4u;
    if (any(id.xy >= low)) return;
    uint i = id.y * low.x + id.x;
    uint4 c0 = gather_raw[i];
    if (c0.w == 0u) { gather[i] = 0u; return; }
    // a texel's point against the plane through this one's: its place along its ray (w) times the
    // ray's part along N, linear over the screen (a.x + a.y c.x + a.z c.y; the last texels' pixels
    // are held inside the frame, gi_gather's px)
    float3 N = unpack_normal(c0.z), ray = pixel_ray_raw(min(id.xy * 4u + 2u, size - 1u));
    float k0 = asfloat(c0.w), plane = k0 * dot(ray, N);
    float tol = max(0.05, 0.02 * k0 * length(ray));
    float3 a = float3(dot(p.forward.xyz, N) * p.forward.w, dot(p.right.xyz, N) * 2.0 / p.size_time.y, -dot(p.up.xyz, N) * 2.0 / p.size_time.y);
    a.x += a.y * (0.5 - 0.5 * p.size_time.x) + a.z * (0.5 - 0.5 * p.size_time.y);
    int R = int(gi.filter.x);
    float s2 = 1.0 / (0.5 * float(R * R) + 1e-3);
    float3 sum = 0.0; float wsum = 0.0;
    for (int y = -R; y <= R; y++) for (int x = -R; x <= R; x++) {
        int2 c = int2(id.xy) + int2(x, y);
        if (any(c < 0) || any(c >= int2(low))) continue;
        uint4 s = gather_raw[uint(c.y) * low.x + uint(c.x)];
        if (s.w == 0u) continue;
        float2 px = float2(min(uint2(c) * 4u + 2u, size - 1u));
        if (abs(asfloat(s.w) * (a.x + a.y * px.x + a.z * px.y) - plane) > tol || dot(unpack_normal(s.z), N) < 0.9) continue;
        float w = exp(-float(x * x + y * y) * s2);
        sum += w * halves(s); wsum += w;
    }
    float3 e = sum / wsum;
    gather[i] = uint4(half_write(e.r) | (half_write(e.g) << 16), half_write(e.b), c0.z, c0.w);
}
