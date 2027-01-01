// Every blade of the meadow in the picture (more.w: 0), or in a picture from the sun (2: the near one, 6: the far one)
#include "wood.slang"
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> blades;
groupshared uint held[3], room[3];
static const uint BEGINS[3] = { 0u, MEADOW_CLOSE, 2u * MEADOW_CLOSE }, MOST[3] = { MEADOW_CLOSE, MEADOW_CLOSE, MEADOW_ALL };
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID, uint nr : SV_GroupIndex) {
    if (nr == 0u) held[0] = held[1] = held[2] = 0u;
    GroupMemoryBarrierWithGroupSync();
    Meadow m = wood.meadow;
    int2 c = p.more.xy + int2(id.xy);
    float2 mid = (float2(c) + 0.5) * m.blade.z;
    float3 to = float3(mid.x, 0.2, mid.y) - p.eye.xyz;
    float side = wood.litter.w - max(abs(mid.x), abs(mid.y)), stands = saturate(0.7 * side - 1.6 * field_noise(mid * 1.1) + 0.6), r = 0.75;
    if (from_sun()) {
        float4 of = (p.more.w & 4) != 0 ? m.far_ : m.near_;
        float3 v = float3(mid.x, 0.2, mid.y) - of.xyz;
        if (abs(dot(v, wood.sun_right.xyz)) > of.w + r || abs(dot(v, wood.sun_up.xyz)) > of.w + r) stands = 0.0;
    } else {
        float z = dot(to, p.forward.xyz), f = p.forward.w, wide = p.size_time.x / p.size_time.y;
        if (z < -r || abs(dot(to, p.right.xyz)) * f > wide * max(z, 0.0) + r * sqrt(f * f + wide * wide) || abs(dot(to, p.up.xyz)) * f > max(z, 0.0) + r * sqrt(f * f + 1.0)) stands = 0.0;
    }
    uint2 h = field_mix(uint2(c) + 77u);
    float away = length(to), near_ = m.blade.w * (0.8 + 0.4 * field_part(h.x << 8));
    uint kind = away < near_ ? 0u : away < 2.5 * near_ ? 1u : 2u, count = stands > 0.05 && id.x < uint(p.more.z) && id.y < uint(p.size_time.z) ? uint(m.blade.y) : 0u, mine = 0u;
    if (count > 0u) InterlockedAdd(held[kind], count, mine);
    GroupMemoryBarrierWithGroupSync();
    if (nr == 0u) for (uint k = 0u; k < 3u; k++) {
        room[k] = 0xffffffffu;
        if (held[k] == 0u) continue;
        uint first;
        InterlockedAdd(args[12u + k], held[k], first);
        if (first + held[k] > MOST[k]) continue;
        room[k] = BEGINS[k] + first;
        InterlockedAdd(args[4u * k], held[k] * (k == 0u ? 15u : k == 1u ? 9u : 3u));
    }
    GroupMemoryBarrierWithGroupSync();
    if (count == 0u || room[kind] == 0xffffffffu) return;
    for (uint i = 0u; i < count; i++) {
        uint2 a = field_mix(h + i * 7919u);
        blades[room[kind] + mine + i] = meadow_blade(m, (float2(c) + field_parts(a)) * m.blade.z, a, stands);
    }
}
