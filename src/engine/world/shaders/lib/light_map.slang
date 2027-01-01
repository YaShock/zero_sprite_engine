// How far each light's own light gets every way (2026-12-22, the user: the campfire's glow in the fog
// must cast shadows as well): a small map a light, fog_lights.slang writes it (when the light or something near it has moved), scene_shade's
// fog_glow reads it in place of rays a pixel. Octahedral, its edge texels on the folds: read bilinear with
// no seam.
static const uint LIGHT_MAP_N = 64u; // (world/fog.odin's FOG_LIGHT_N)
float2 light_map_at(float3 d) { // the way d (any length) to -1..1
    d /= abs(d.x) + abs(d.y) + abs(d.z);
    float2 s = float2(d.x >= 0.0 ? 1.0 : -1.0, d.z >= 0.0 ? 1.0 : -1.0);
    return d.y >= 0.0 ? d.xz : (1.0 - abs(d.zx)) * s;
}
float3 light_map_way(float2 o) {
    float y = 1.0 - abs(o.x) - abs(o.y);
    float2 s = float2(o.x >= 0.0 ? 1.0 : -1.0, o.y >= 0.0 ? 1.0 : -1.0);
    return normalize(float3(y >= 0.0 ? o.x : (1.0 - abs(o.y)) * s.x, y, y >= 0.0 ? o.y : (1.0 - abs(o.x)) * s.y));
}
