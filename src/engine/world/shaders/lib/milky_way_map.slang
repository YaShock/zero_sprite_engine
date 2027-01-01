// The baked Milky Way's layout (milky_way_bake.slang writes it, eye_apply reads it: milky_way_map)
#pragma once
#include "halves.slang"
static const uint MW_W = 2048; // columns: azimuth atan2(z, x) from -pi
static const uint MW_H = 512;  // rows: elevation from the horizon up

#ifdef MW_MAP_READ
// The Milky Way along unit d (radiance, W/m²/sr), from the baked map, bilinear (the includer
// declares StructuredBuffer<uint2> mw_map)
float3 mw_texel(int x, int y) {
    uint2 t = mw_map[uint(y) * MW_W + uint(x)];
    return float3(half_read(t.x), half_read(t.x >> 16), half_read(t.y));
}
float3 milky_way_map(float3 d) {
    if (d.y <= 0.0) return 0.0;
    float u = (atan2(d.z, d.x) + 3.14159265) / 6.2831853 * float(MW_W) - 0.5;
    float v = clamp(asin(saturate(d.y)) / 1.5707963 * float(MW_H) - 0.5, 0.0, float(MW_H) - 1.0);
    float fu = floor(u), fv = floor(v);
    int x0 = int(fu), y0 = int(fv);
    int x1 = x0 + 1, y1 = min(y0 + 1, int(MW_H) - 1);
    x0 = (x0 + int(MW_W)) % int(MW_W); x1 = x1 % int(MW_W);
    float a = u - fu, b = v - fv;
    float3 c = lerp(lerp(mw_texel(x0, y0), mw_texel(x1, y0), a), lerp(mw_texel(x0, y1), mw_texel(x1, y1), a), b);
    return c * MW_GLOW;
}
#endif
