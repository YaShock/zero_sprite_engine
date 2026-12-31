// Which trees and houses of the bundles in view are in the picture and not behind the ground drawn already: two lists, trees far
// enough and level enough for their near sides alone (live_things: LIST), and the rest whole
#include "live_things.slang"
[[vk::binding(3, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> hides;
[[vk::binding(4, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(5, 0)]] RWStructuredBuffer<uint> list;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= BUNDLE || id.y >= uint(p.more.x)) return;
    uint n = bundles[id.y] * BUNDLE + id.x;
    Thing th = things[n];
    if (th.what == 0u) return;
    float tall = float(th.what & 4095u) / 8.0;
    bool tree = ((th.what >> 12) & 1u) == 0u;
    float3 v = foot_of(th) + float3(0, 0.5 * tall, 0) - p.eye.xyz;
    float r = tree ? 0.6 * tall + 0.6 : 1.1 * tall + 1.0, across = length(v.xz);
    if (across - r > p.size_time.w || across + r < p.size_time.z) return;
    float x = dot(v, p.right.xyz), y = -dot(v, p.up.xyz), z = dot(v, p.forward.xyz);
    if (z < -r) return;
    if (z > 4.0 * r) {
        float2 size = p.size_time.xy, a = float2(x, y) - r, b = float2(x, y) + r;
        float f = 0.5 * size.y * p.forward.w;
        float2 lo = 0.5 * size + f * min(a / (z - r), a / (z + r)) - 1.0, hi = 0.5 * size + f * max(b / (z - r), b / (z + r)) + 1.0;
        if (any(hi < 0.0) || any(lo > size)) return;
        int2 l = int2(max(lo, 0.0)) / 8, h = int2(min(hi, size - 1.0)) / 8;
        if (all(h - l < 4)) {
            float far_ = 0.0;
            for (int j = l.y; j <= h.y; j++) for (int i = l.x; i <= h.x; i++) far_ = max(far_, hides[int2(i, j)]);
            if (length(v) - r > 1.002 * far_) return;
        }
    }
    float slope = -(v.y - 0.5 * tall) / across;
    uint which = tree && across > 300.0 && slope < 1.1 && slope > -0.05 ? 0u : 1u, at;
    InterlockedAdd(args[which * 4u + 1u], 1u, at);
    list[which * HALF + at] = n;
}
