// What grows under the trees and throws a shadow onto one level of the forest's shade (shade_seen's for them). ground.x: the level; the low
// ones on the finest only, the tall on three
#include "push.slang"
#define FOREST_AT 0
#include "land_ask.slang"
#include "forest.slang"
[[vk::binding(3, 0)]] Texture2D<uint> low;
[[vk::binding(4, 0)]] RWStructuredBuffer<uint> args; // two draws: the tall, the low
[[vk::binding(5, 0)]] RWStructuredBuffer<uint4> list;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    int2 c = int2(p.counts.xy) + int2(id.xy);
    uint v = low.Load(int3(c & 1023, 0));
    if (v == 0u) return;
    bool tall_ = low_model(v) >= 6u;
    if (!tall_ && p.ground.x > 0.0) return;
    float2 at = low_at(c, v);
    float3 foot = float3(at.x, ground(at) - 0.02, at.y);
    float4 s = forest.shade[int(p.ground.x)];
    float2 a = shade_place(foot) - s.xy;
    if (any(a < -6.0) || any(a > SHADE * s.z + 6.0)) return;
    uint n, k = tall_ ? 1u : 5u, most = tall_ ? MOST_TALL : MOST_LOW;
    InterlockedAdd(args[k], 1u, n);
    if (n < most) list[(tall_ ? FIRST_TALL : FIRST_LOW) + n] = uint4(asuint(foot), low_stand(v, 1.0, 0.0));
    else InterlockedMin(args[k], most);
}
