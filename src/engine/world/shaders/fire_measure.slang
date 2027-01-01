// E4 (2026-12-19): the light fire 0 of the block sends sideways, for world/fire.odin's measure:
// rays across the flames' reach from 4 sides at 8 moments (the sourced fire's: of one puff; the
// campfire's: 0.31 s apart), 64 x 64 each, one a thread; each ray's light times the area it stands for (its
// share of the intensity), w its luminance times its height (the light's centre). The CPU sums them.
import glsl;
#include "lib/fire.slang"

[[vk::binding(0, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(1, 0)]] ConstantBuffer<Fire_Block> fires;

static const uint GRID = 64u;

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    // id.x: 64 across x 4 sides; id.y: 64 up x 8 moments
    uint side = id.x / GRID, moment = id.y / GRID;
    if (side >= 4u || moment >= 8u) return;
    float rad, lo_y, hi_y, t;
    if (fires.kind[0].x == 1u) {
        Fire f = fires.fire[0];
        float hgt;
        fire_reach(f, rad, hgt);
        lo_y = 0.0;
        hi_y = hgt;
        t = FIRE_MEASURE_T0 + float(moment) / (8.0 * f.flow.y);
    } else {
        float hgt;
        cf_reach(fires.camp[0], rad, hgt);
        lo_y = -0.2 * fires.camp[0].shape.x;
        hi_y = hgt;
        t = FIRE_MEASURE_T0 + 0.31 * float(moment);
    }
    float a = 1.5707963 * float(side) + 0.3;
    float3 rd = float3(cos(a), 0.0, sin(a)), across = float3(-sin(a), 0.0, cos(a));
    float u = -rad + (float(id.x % GRID) + 0.5) / float(GRID) * 2.0 * rad;
    float y = lo_y + (float(id.y % GRID) + 0.5) / float(GRID) * (hi_y - lo_y);
    float3 ro = across * u + float3(0.0, y, 0.0) - rd * (2.0 * rad);
    float4 r = fire_any_march(fires, 0u, ro, rd, 1e9, t, 0.5);
    float area = (2.0 * rad / float(GRID)) * ((hi_y - lo_y) / float(GRID));
    float lum = dot(r.rgb, float3(0.2126, 0.7152, 0.0722));
    sums[id.y * GRID * 4u + id.x] = float4(r.rgb * area, lum * area * y);
}
