// E3h: the Milky Way (and the hash the stars share), for lib/light.slang and (E3i) eye_apply
#pragma once
#include "meteor.slang" // (star_hash)

// E3h: the Milky Way, a glow round the galactic plane (MW_POLE its pole, MW_CENTRE the galaxy's
// centre, both fixed for now: the band overhead, the centre 20° up). Its light in the night glow's
// (NIGHT_GLOW, 2e-4 cd/m²: the sky's dark background) as the real one's: ~0.7x over it at the
// anticentre to ~4x at the centre's star clouds (surface brightness ~21-20 mag/arcsec² over the
// background's ~22); 6-14° wide (widest by the centre), clumped by noise, split by a dust lane along
// the plane by the centre, dimmed by the air as the stars. Sky pixels only (sky_seen); its noise
// only within the band (1.04 ms a view all sky at 1440p with it everywhere).
static const float3 MW_POLE = float3(0.940, 0.0, -0.342);
static const float3 MW_CENTRE = float3(0.321, 0.342, 0.883);
static const float MW_GLOW = 2.0e-4 / 31830.989; // NIGHT_GLOW in radiance (W/m²/sr: 31,831 cd/m² one)

float mw_hash(int3 q) {
    return float(star_hash(uint(q.x) * 73856093u ^ uint(q.y) * 19349663u ^ uint(q.z) * 83492791u) & 0xffffffu) / 16777216.0;
}
float mw_noise(float3 p) {
    float3 i = floor(p), f = p - i;
    f = f * f * (3.0 - 2.0 * f);
    int3 q = int3(i);
    float x00 = lerp(mw_hash(q), mw_hash(q + int3(1, 0, 0)), f.x);
    float x10 = lerp(mw_hash(q + int3(0, 1, 0)), mw_hash(q + int3(1, 1, 0)), f.x);
    float x01 = lerp(mw_hash(q + int3(0, 0, 1)), mw_hash(q + int3(1, 0, 1)), f.x);
    float x11 = lerp(mw_hash(q + int3(0, 1, 1)), mw_hash(q + int3(1, 1, 1)), f.x);
    return lerp(lerp(x00, x10, f.y), lerp(x01, x11, f.y), f.z);
}
float mw_fbm(float3 p) { // 0..1, mean ~0.5
    float s = 0.0, a = 0.5, w = 0.0;
    for (int k = 0; k < 4; k++) { s += a * mw_noise(p); w += a; p = p * 2.03 + 17.1; a *= 0.5; }
    return s / w;
}
// The band's shape along d: x its glow before clouds, y the centre's side (0..1)
float2 mw_band(float3 d, out float b) {
    b = asin(clamp(dot(d, MW_POLE), -1.0, 1.0)); // galactic latitude
    float l = atan2(dot(d, cross(MW_POLE, MW_CENTRE)), dot(d, MW_CENTRE)); // longitude from the centre
    float near = exp(-l * l / (2.0 * 0.9 * 0.9));
    float width = 0.105 + 0.14 * near; // σ: 6° .. 14°
    float bulge = exp(-(l * l + 4.0 * b * b) / (2.0 * 0.22 * 0.22));
    return float2((0.7 + 2.3 * near) * exp(-b * b / (2.0 * width * width)) + 1.5 * bulge, near);
}
float3 milky_way(float3 d) {
    if (d.y <= 0.0) return 0.0;
    float b;
    float2 band = mw_band(d, b);
    if (band.x < 0.02) return 0.0;
    float clouds = lerp(0.35, 1.65, saturate(1.6 * (mw_fbm(d * 7.0) - 0.5) + 0.5));
    float rift = exp(-(b - 0.03) * (b - 0.03) / (2.0 * 0.04 * 0.04)) * band.y;
    if (rift > 0.02) rift *= smoothstep(0.35, 0.6, mw_fbm(d * 13.0 + 5.0)); else rift = 0.0;
    float3 tint = lerp(float3(0.85, 0.93, 1.12), float3(1.12, 1.0, 0.82), band.y * saturate(band.x / 3.0));
    return tint * band.x * clouds * (1.0 - 0.75 * rift) * MW_GLOW * exp(-0.18 / max(d.y, 0.035));
}
