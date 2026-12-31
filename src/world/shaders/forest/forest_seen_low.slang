// What grows under the trees and is in the picture (forest_seen's for them): two lists, the tall (bushes, young trees) and the low (ferns, bilberries).
// Each plant ends at a distance of its own, by how large it is there: they thin out, and the floor takes on their colour (floor_here)
#include "push.slang"
#define FOREST_AT 0
#define FOREST_LAYER
[[vk::binding(3, 0)]] Texture2D<uint> canopy;
#include "land_ask.slang"
#include "forest.slang"
[[vk::binding(4, 0)]] Texture2D<uint> low;
[[vk::binding(5, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> tiles;
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args; // after the trees' four: the tall's twigs, branches, the low's
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> near_;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    int2 c = int2(p.counts.xy) + int2(id.xy);
    uint v = low.Load(int3(c & 1023, 0));
    if (v == 0u) return;
    float2 at = low_at(c, v);
    bool tall_ = low_model(v) >= 6u;
    Stand t = stand_of(uint4(0u, 0u, 0u, low_stand(v, 1.0, 0.0)));
    float tall = t.tall * t.scale, end = 0.5 * p.forward.w * p.size_time.y * tall / (tall_ ? forest.low.y : forest.low.x) * (0.5 + 0.5 / 31.0 * float((v >> 26) & 31u));
    if (length(at - p.eye.xz) > end) return;
    float3 foot = float3(at.x, ground(at) - 0.02, at.y), to = foot + float3(0, 0.5 * tall, 0) - p.eye.xyz;
    float keep = saturate((end - length(to)) / (0.2 * end)), r = max(0.7 * tall + 0.4, forest.has[t.pine].w * t.scale + 0.2);
    if (keep <= 0.0) return;
    float2 size = p.size_time.xy;
    float x = dot(to, p.right.xyz), y = -dot(to, p.up.xyz), z = dot(to, cross(p.up.xyz, p.right.xyz));
    if (z < -r) return;
    if (z > 2.0 * r) {
        float2 a = float2(x, y) - r, b = float2(x, y) + r;
        float f = 0.5 * size.y * p.forward.w;
        float2 lo = 0.5 * size + f * min(a / (z - r), a / (z + r)) - 1.0, hi = 0.5 * size + f * max(b / (z - r), b / (z + r)) + 1.0;
        if (any(hi < 0.0) || any(lo > size)) return;
        int2 l = int2(max(lo, 0.0)) / 8, h = int2(min(hi, size - 1.0)) / 8;
        if (all(h - l < 6)) {
            float far_ = 1.0;
            for (int j = l.y; j <= h.y; j++) for (int i = l.x; i <= h.x; i++) far_ = min(far_, tiles[int2(i, j)]);
            if (NEAR / (z - r) < far_ * 0.998) return;
        }
    }
    uint n, a = tall_ ? 17u : 25u, most = tall_ ? MOST_TALL : MOST_LOW;
    InterlockedAdd(args[a], 1u, n);
    if (n < most) {
        near_[(tall_ ? FIRST_TALL : FIRST_LOW) + n] = uint4(asuint(foot), low_stand(v, keep, canopy_at(at).y));
        InterlockedAdd(args[a + 4u], 1u);
    } else InterlockedMin(args[a], most);
}
