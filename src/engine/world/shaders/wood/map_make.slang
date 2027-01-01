// The map of the piece (lib/meadow_map.slang), from what is seen of it from straight above: layer 0, layer 1
#define TILED
#include "meadow_host.slang"
[[vk::binding(6, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> what_seen;
[[vk::binding(7, 0)]] Texture2D<float> deep;
[[vk::binding(8, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(9, 0)]] [[vk::image_format("rgba8")]] RWTexture2DArray<float4> made;
float3 kept(float3 c) { c = saturate(c); return select(c <= 0.0031308, 12.92 * c, 1.055 * pow(c, 1.0 / 2.4) - 0.055); } // it is read as sRGB
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    uint size = uint(p.eye.w);
    if (any(id.xy >= size)) return;
    Meadow m = wood.meadow;
    float2 x = (float2(id.xy) + 0.5 - float2(p.right.w, p.up.w)) * MEADOW_TILE / p.eye.w;
    uint what = what_seen[id.xy];
    float4 one, two;
    float high = meadow_shape(m, x).high;
    if (what != 0u) {
        float s = float(what & 63u) / 63.0, across = float((what >> 6) & 7u) / 3.5 - 1.0, turn = (float((what >> 9) & 127u) / 127.0 - 0.5) * 6.2831853, lean = float((what >> 16) & 15u) / 15.0;
        float tint = 1.0 + m.drift.w * (float((what >> 20) & 15u) / 7.5 - 1.0), dry = float((what >> 24) & 3u) / 3.0;
        bool stalk = ((what >> 26) & 1u) != 0u;
        Blade_Form f = blade_form(turn, lean, s);
        float3 n = normalize(f.up + f.across * (0.35 * across));
        one = float4(stalk ? m.dry.rgb * 1.25 : lerp(m.kinds[min((what >> 27) & 3u, 2u)].green.rgb, m.dry.rgb, dry) * tint, deep[id.xy]);
        two = float4(n.x * 0.5 + 0.5, n.z * 0.5 + 0.5, stalk ? 1.0 : dry, high);
    } else {
        float leaf = smoothstep(m.earth.w - 0.25, m.earth.w + 0.25, field_at(x, 27.0, 0.0) * 0.6 + field_at(x, 4.0, 9.0) * 0.4); // (as meadow_ground_lit)
        one = float4(lerp(lerp(m.earth.rgb, m.dry.rgb * 0.5, 0.4), m.kinds[0].green.rgb * 0.85, leaf) * (0.35 + 1.1 * field_at(x, 70.0, 0.0) * (0.5 + field_at(x, 160.0, 0.0))), 0.0);
        two = float4(0.5, 0.5, 1.0, high);
    }
    uint i = 2u * (id.y * size + id.x);
    if (p.more.z != 0) { one += sums[i]; two += sums[i + 1u]; }
    sums[i] = one; sums[i + 1u] = two;
    if (float(p.more.z) < p.size_time.w - 1.0) return;
    one /= p.size_time.w; two /= p.size_time.w;
    made[uint3(id.xy, 0u)] = float4(kept(one.rgb * 3.0), one.a);
    made[uint3(id.xy, 1u)] = float4(kept(two.rgb), two.a);
}
