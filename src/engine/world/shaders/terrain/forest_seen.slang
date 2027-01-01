// The trees in the picture, straight from the rule: every place about the eye asked. p.more.x, y: the first place; the push's
// samples: places across. Two lists, as live_seen's: far and level enough for their near sides alone, and the rest whole
#include "forest.slang"
[[vk::binding(1, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> hides;
[[vk::binding(2, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(3, 0)]] RWStructuredBuffer<uint4> list;
static const uint HALF = 1u << 19;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (float(id.x) >= p.samples) return;
    int2 c = p.more.xy + int2(id.xy);
    float2 rough = (float2(c) + 0.5) * STEP - float2(p.origin) * 1024.0 - p.eye.xz;
    float most = p.wave_at.y * ((uint(p.wave_t) & 1u) != 0u ? 2.0 : 1.0);
    if (length(rough) > most + STEP) return;
    float2 size = p.size_time.xy;
    { // left or right of the picture whatever its height (not when looking steeply)
        float2 side = p.right.xz;
        float x = dot(rough, side), z = dot(rough, normalize(p.forward.xz));
        if (abs(p.forward.y) < 0.4 && abs(x) * p.forward.w > (z + 12.0) * 1.15 * size.x / size.y + 12.0) return;
    }
    Tree t = tree_of(c);
    float2 at = t.at - float2(p.origin) * 1024.0;
    if (t.rank >= pattern(t.at)) return;
    float dense = dense_at(at);
    if (t.rank >= dense) return;
    float3 foot = float3(at.x, ground(at) - 0.3, at.y), v = foot - p.eye.xyz;
    float keep = stays(t, change(v, dense));
    if (keep <= 0.0) return;
    v.y += 0.5 * t.tall;
    float r = 0.6 * t.tall + 0.6, across = length(v.xz);
    float x = dot(v, p.right.xyz), y = -dot(v, p.up.xyz), z = dot(v, p.forward.xyz);
    if (z < -r) return;
    if (z > 4.0 * r) {
        float2 a = float2(x, y) - r, b = float2(x, y) + r;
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
    float slope = -(v.y - 0.5 * t.tall) / across;
    uint which = across > 150.0 && slope < 1.1 && slope > -0.05 ? 0u : 1u, n;
    InterlockedAdd(args[which * 4u + 1u], 1u, n);
    if (n >= HALF) { InterlockedMin(args[which * 4u + 1u], HALF); return; }
    list[which * HALF + n] = uint4(asuint(foot), uint(t.tall * 64.0) | t.turn << 12 | t.tint << 16 | uint(keep * 255.0) << 20);
}
