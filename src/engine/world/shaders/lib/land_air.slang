// What the air lets through of what is t off, by colour: a clear day's air and haze (src/engine/world/shade/atmosphere.odin's), both thinning
// with height (8 and 1.2 km). Towards where only 2% is left (the reach) the rest goes too: the land's end
float mean_exp(float a, float b, float h) { float x = (b - a) / h; return exp(-a / h) * (abs(x) < 1e-3 ? 1.0 - 0.5 * x : (1.0 - exp(-x)) / x); }
float3 land_air_clear(float3 eye, float3 d, float t, float haze) {
    float across = t * length(d.xz), y = eye.y + d.y * t + across * across / 14.88e6; // (its height above the sea)
    float3 thick = float3(5.8e-6, 13.6e-6, 33.1e-6) * mean_exp(eye.y, y, 8000.0) + haze * float3(6.3e-5, 8.33e-5, 11.1e-5) * mean_exp(eye.y, y, 1200.0);
    return exp(-thick * t);
}
float land_end(float3 d, float t, float reach) { return smoothstep(0.0, 1.0, (reach - t * length(d.xz)) / (0.1 * reach)); }
float3 land_air(float3 eye, float3 d, float t, float haze, float reach) { return land_air_clear(eye, d, t, haze) * land_end(d, t, reach); }

// scene_land_air's blocks: pixels a side (its image: src/engine/world/land.odin's DUSK)
uint dusk_block(uint2 size) { return max(8u, max((size.x + 479u) / 480u, (size.y + 271u) / 272u)); }
