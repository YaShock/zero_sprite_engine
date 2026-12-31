// The mist of the land along the view (lib/land_mist.slang): a column of distances for each of MIST_NX x MIST_NY places of the picture.
// y: how much of what is seen of the mist up to there the sun reaches past the hills, z: how much the air lets through of it (green).
// x: how much of it there is up to there (optical depth), none of it under the ground, in the first instead: 1 / (1 + how far off the way comes near the mist, m); 0: never.
struct Push { float4 size_time, eye, forward, right, up, sun; uint4 counts; float4 ground; };
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture3D<float4> mist;
[[vk::binding(1, 0)]] Sampler2D<float> heights;
#include "lib/land_block.slang"
[[vk::binding(2, 0)]] ConstantBuffer<Land_Block> land;
[[vk::binding(3, 0)]] Sampler2D<float2> land_shades;
[[vk::binding(4, 0)]] Sampler2D<float4> land_sky;
#define LAND_SHADES
#define LAND_SKY
#include "lib/land.slang"
#include "lib/land_air.slang"
#include "lib/land_mist.slang"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (any(id.xy >= uint2(MIST_NX, MIST_NY))) return;
    float2 size = p.size_time.xy, uv = (2.0 * (float2(id.xy) + 0.5) / float2(MIST_NX, MIST_NY) - 1.0) * float2(size.x / size.y, 1.0);
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float across = max(length(d.xz), 0.05), over_all = land.most + 8.0 / land.mist.y; // (no mist above)
    float t0 = 0.0, u0 = land.mist_eye, tau = 0.0, near_ = MIST_NEAR / land.mist.y, begin = u0 < near_ ? 1.0 : 0.0, lit = land.shaded == 0u ? 1.0 : saturate(land_over(p.eye.xz, p.eye.y, 0.0));
    float3 sum = 0.0;
    float2 mean = float2(lit, 1.0);
    float wide = 2.0 * size.y / float(MIST_NY) * 2.0 / (p.forward.w * size.y);
    bool above = false, met = false; // met: the ground
    float shown = 0.0, high0 = -1.0, y0 = p.eye.y; // the mist short of it; how high over it the step before was (-1: not looked), its height
    for (uint k = 1u; k < MIST_NZ; k++) {
        float t = mist_slice_far(float(k)) / across, y = p.eye.y + d.y * t + across * across * t * t * CURVE, u = u0;
        if (!above && tau < 12.0) {
            float2 at = p.eye.xz + d.xz * t;
            u = y - mist_level(at);
            if (!met && min(u0, u) < near_) {
                float high = y - ring_height(ring_of(plan(at)), at) + 0.25 * wide * t, f; // (a little below it still counts: a pixel between two of these rows)
                if (high0 < 0.0) high0 = max(high + y0 - y, 0.0);
                f = high < 0.0 ? high0 / (high0 - high) : 1.0;
                shown += land.mist.x * (t - t0) * f * mist_mean(u0, lerp(u0, u, f));
                met = high < 0.0;
                high0 = high;
            }
            if (begin == 0.0 && u < near_) begin = 1.0 / (1.0 + lerp(t0, t, (u0 - near_) / (u0 - u)));
            float part = land.mist.x * (t - t0) * mist_mean(u0, u);
            if (part > 1e-4) {
                float seen = exp(-tau) * (1.0 - exp(-part)), mid = 0.5 * (t0 + t);
                float2 on = p.eye.xz + d.xz * mid;
                if (land.shaded != 0u) lit = saturate(land_over(on, p.eye.y + d.y * mid + drop_at(on), wide * mid, 0.5 * wide * mid)); // (over sunny ground all of it is lit, however low the step lies)
                sum += seen * float3(1.0, lit, land_air_clear(p.eye.xyz, d, mid, land.haze).g);
                mean = sum.yz / sum.x;
            }
            tau += part;
            above = d.y > 0.0 && y > over_all;
        }
        mist[uint3(id.xy, k)] = float4(shown, mean, 0.0);
        t0 = t; u0 = u; y0 = y;
    }
    mist[uint3(id.xy, 0u)] = float4(begin, land.shaded == 0u ? 1.0 : saturate(land_over(p.eye.xz, p.eye.y, 0.0)), 1.0, 0.0);
}
