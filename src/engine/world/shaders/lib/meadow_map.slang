// A meadow from one map of its piece (2026-12-30; GRASS.md): what stands where, seen from above: colour and height; which way it faces, how dry it is, how high the
// grass about it stands. No light in it. A ray is followed down through the heights to where it meets the grass, and what it meets is lit there and then.
static const float MAP_SHADE = 13.5; // how fast the sun is lost on its way down (1 / m)
// The includer has light.slang, meadow.slang (MEADOW_TILE), meadow_tile.slang and meadow_light.slang.
static const float FIELD_SIDE = 1024.0, MAP_TOP = 0.5, MAP_COLOUR = 3.0; // texels; m, hardly anything is higher; colours are stored times this
static const float MAP_STAND = 2.0; // how squarely blades that stand meet the sun
static const float3 MAP_BRIGHT = float3(1.32, 1.37, 1.3); // as bright as every blade drawn, measured walking, from 4 m on (from high up those are single triangles, which cover less: darker)
static const int FIELD_LEVELS = 7; // of the table of means
#include "meadow_map_patch.slang"
// (finer than a pixel: what looks at it takes several, moved, and it stays crisp)
float map_level(float px) { return clamp(log2(px * (FIELD_SIDE / MEADOW_TILE)) - 0.8, 0.0, float(FIELD_LEVELS - 1)); }
// What of the sun comes through the grass to a height y under its top where the sun's way leaves it; and of the sky
float map_sun(Meadow m, Sampler2DArray<float4> map, float2 at, float y, float3 L) {
    float over = map.SampleLevel(float3(at + L.xz / L.y * (0.04 / MEADOW_TILE), 0.0), 3.0).a + 0.035 - y;
    return 1.0 - m.ends.w * (1.0 - exp(-MAP_SHADE * max(over, 0.0) / max(L.y, 0.3)));
}
Both map_lit(Meadow m, float3 a, float3 n, float dry, float3 v, float3 L, float sun, float open) {
    float along = 1.0 - smoothstep(0.0, 0.5, v.y), gl = dot(v, L), tops = saturate(5.0 * m.light.w) * along; // from the side: more of the dry heads
    a = lerp(a, m.dry.rgb * 1.25, tops * (1.0 - dry)); dry = lerp(dry, 1.0, tops);
    float3 t = a * lerp(float3(1.38, 1.45, 0.83), 0.5, dry);
    float c = dot(n, L), side = clamp(3.0 * dot(n, v), -1.0, 1.0), much = max(abs(c), 0.62 * (1.0 - dot(n, n))); // (many blades: some face every way)
    // seen from the side it is blades that stand, not the tops the map shows: they face every way, and let the light through towards the sun
    float2 sides = lerp(0.5 * float2(much + c * side, much - c * side), MAP_STAND * float2(0.32 + 0.18 * gl, 0.32 - 0.18 * gl), along);
    float3 up = normalize(n + float3(0, 1e-3, 0)) * (side < 0.0 ? -1.0 : 1.0);
    Both o;
    o.sun = sun * (a * sides.x + t * sides.y) + (a + t) * (a + t) * (2.0 * max(L.y, 0.0) * m.light.y * open);
    o.sky = (a * pbr_sh(up, 0) + t * pbr_sh(-up, 0)) * open;
    return o;
}
// at: where the ray crosses the plane, in pieces; way: m level for each m down (in the world, over the ground's slope); area, grows: how the piece lies there, how tall it stands; Ls: L over the slope
Both map_seen(Meadow m, Sampler2DArray<float4> map, float2 at, float2 way, Area area, float grows, float level, float turn, float3 L, float3 Ls, bool calm = true) {
    float3 v = normalize(float3(-way.x, 1.0, -way.y)), Lin = float3(area_to(area, Ls.xz), Ls.y).xzy;
    way = area_to(area, way);
    float first = level + 1.4; // on the way down less fine will do
    float flat_ = length(way), n = floor(clamp(MAP_TOP * flat_ / 0.13, 4.0, 8.0 - 0.6 * level) + frac(turn * 11.0 + 0.7)), by = MAP_TOP / n, y = MAP_TOP - by * turn, was = -1.0;
    for (int i = 0; i < int(n); i++) {
        float h = map.SampleLevel(float3(at - way * ((grows * y - PLANE) / MEADOW_TILE), 0.0), first).a - y;
        if (h > 0.0) { y += by * h / max(h - was, 1e-4); break; }
        was = h; y -= by;
    }
    y = max(y, 0.0);
    float2 q = at - way * ((grows * y - PLANE) / MEADOW_TILE);
    float4 one = map.SampleLevel(float3(q, 0.0), level), two = map.SampleLevel(float3(q, 1.0), level);
    float3 nn = float3(two.r * 2.0 - 1.0, 0.0, two.g * 2.0 - 1.0);
    if (calm) y = lerp(y, max(two.a - 0.12, 0.0), 0.9 * saturate(0.2 + 0.4 * level)); // (a pixel wider than a blade holds lit tips and dark gaps: met one or the other, it was grain. Swells stay)
    float crown = 1.0 - 0.5 * smoothstep(0.31, 0.40, two.a); // the few highest clumps would shine out, and show that the piece comes again
    nn.y = sqrt(max(1.0 - dot(nn, nn), 0.05)) * exp2(-0.25 * level);
    nn.xz = area_back(area, nn.xz);
    return map_lit(m, one.rgb / MAP_COLOUR, nn, two.b, v, L, map_sun(m, map, q, y, Lin) * crown, exp(-m.light.x * max(two.a - y, 0.0)));
}
