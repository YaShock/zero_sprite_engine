// How much of the air on the way to what is seen lies in the land's shadow (LARGE_TERRAIN.md, stage 3; src/engine/world/land.odin): a look for each block of
// 8 x 8 pixels, as far as its middle sees; with a ridge in it, in turns as its nearest pixel, its furthest and the
// furthest that isn't sky, so that round every pixel some look ends where it does.
// 12 steps, each longer than the last; within a step the shadow's soft edge is followed between its two ends, so no steps show. scene_shade's dusk_seen reads it.
// Only run while the land's shadows tower.
struct Push { float4 size_time, eye, forward, right, up, sun; uint4 counts; float4 ground; };
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] [[vk::image_format("rg16f")]] RWTexture2D<float2> dusk; // the share, and how far the look went (the sky: 65000)
[[vk::binding(1, 0)]] Sampler2D<float> heights;
#include "lib/land_block.slang"
[[vk::binding(2, 0)]] ConstantBuffer<Land_Block> land;
[[vk::binding(3, 0)]] Sampler2D<float2> land_shades;
[[vk::binding(4, 0)]] StructuredBuffer<uint4> vis;
#define LAND_SHADES
#include "lib/land.slang"
#include "lib/land_air.slang"

static const uint STEPS = 12u;
float seen_at(uint2 q, uint wide) {
    uint4 v = vis[q.y * wide + q.x];
    return v.y == 0xffffffffu ? 65000.0 : min(asfloat(v.x & 0x7fffffffu), 64000.0);
}
// The mean of saturate() between two places
float lit_to(float x) { return x < 0.0 ? 0.0 : x < 1.0 ? 0.5 * x * x : x - 0.5; }
float lit_between(float a, float b) { return abs(b - a) < 1e-3 ? saturate(a) : saturate((lit_to(b) - lit_to(a)) / (b - a)); }
float edge(uint k) { return (exp(4.0 * float(k) / float(STEPS)) - 1.0) / (exp(4.0) - 1.0); }

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint2 size = uint2(p.size_time.xy), b = uint2(dusk_block(size));
    if (any(id.xy * b >= size)) return;
    float3 ends = float3(1e9, 0.0, 0.0); // its nearest, its furthest short of the sky, its furthest
    uint2 mid_ = min(id.xy * b + b / 2u, size - 1u), pxs[3] = { mid_, mid_, mid_ };
    for (uint i = 0u; i < 5u; i++) {
        uint2 q = i == 4u ? mid_ : min(id.xy * b + uint2((i & 1u) != 0u ? b.x - 1u : 0u, (i >> 1u) != 0u ? b.y - 1u : 0u), size - 1u);
        float t = seen_at(q, size.x);
        if (t < ends.x) { ends.x = t; pxs[0] = q; }
        if (t > ends.y && t < 65000.0) { ends.y = t; pxs[1] = q; }
        if (t > ends.z) { ends.z = t; pxs[2] = q; }
    }
    if (ends.y == 0.0) pxs[1] = pxs[2];
    uint2 px = ends.z > 1.2 * ends.x ? pxs[(id.x + 2u * id.y) % 3u] : mid_; // (one slope alone: its middle)
    float end = seen_at(px, size.x);
    float2 uv = (2.0 * (float2(px) + 0.5) - float2(size)) / float(size.y);
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float across = length(d.xz), most = end >= 65000.0 ? land.reach / max(across, 0.05) : end;
    float t0 = 0.0, c0 = land_over(p.eye.xz, p.eye.y, 0.0), wide = 3.0 * float(b.x) * 2.0 / (p.forward.w * float(size.y)); // what a look stands for: 3 blocks (as they take turns)
    float2 sum = 0.0;
    for (uint k = 1u; k <= STEPS; k++) {
        float t = most * edge(k), mid = 0.5 * (t0 + t);
        float2 at = p.eye.xz + d.xz * t;
        float y = p.eye.y + d.y * t + drop_at(at);
        float c = y > land.most || across * t >= land.reach ? 1e5 : land_over(at, y, wide * t); // (over all there is: in the light)
        float ym = p.eye.y + d.y * mid + across * across * mid * mid / 14.88e6;
        float w = (13.6e-6 * exp(-ym / 8000.0) + land.haze * 8.33e-5 * exp(-ym / 1200.0)) * land_air_clear(p.eye.xyz, d, mid, land.haze).g * (t - t0);
        sum += float2(w, w * (1.0 - lit_between(c0, c)));
        t0 = t; c0 = c;
    }
    dusk[id.xy] = float2(sum.y / max(sum.x, 1e-20), end);
}
