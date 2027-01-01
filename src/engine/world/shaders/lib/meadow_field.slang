// A pixel of the meadow, near and far, in the preview (wood/map_field.slang) and in the hills (forest/grass_field.slang): its blades' (meadow_near.slang), the rest from
// the map (meadow_map.slang, included before, with `means` bound: map_mean.slang's). rise: the ground's slope; the grass stands upright on it, so over the slope
// every way is measured from it: (x, y - rise . xz, z)
float3 over_slope(float3 v, float2 rise) { return float3(v.x, v.y - dot(rise, v.xz), v.z); }
Both mean_of(uint i) { Both o; o.sun = means[2u * i].rgb; o.sky = means[2u * i + 1u].rgb; return o; }
float2 seen_from(float3 d) { // row and round of the table
    float up = degrees(asin(-min(d.y, -1e-3)));
    return float2(up < 67.108864 ? max(log(up / ROW_FIRST) / log(ROW_STEP), 0.0) : 6.0 + (up - 67.108864) / 22.891136, frac(atan2(d.z, d.x) / 6.2831853 + 1.0) * float(TILE_ROUND));
}
Both mean_at(float r, float a) {
    int r0 = min(int(r), TILE_ROWS - 1), a0 = int(a) & (TILE_ROUND - 1), a1 = (a0 + 1) & (TILE_ROUND - 1), o = r0 * TILE_ROUND;
    float fr = r - float(r0), fa = frac(a);
    Both p = mean_of(o + a0), q = mean_of(o + a1), s = mean_of(o + TILE_ROUND + a0), t = mean_of(o + TILE_ROUND + a1), all_;
    all_.sun = lerp(lerp(p.sun, q.sun, fa), lerp(s.sun, t.sun, fa), fr); all_.sky = lerp(lerp(p.sky, q.sky, fa), lerp(s.sky, t.sky, fa), fr);
    return all_;
}
Both mean_near(float3 d, float turn) { float2 s = seen_from(d); return mean_of(min(int(s.x + turn), TILE_ROWS) * TILE_ROUND + (int(s.y + frac(turn * 7.0 + 0.3)) & (TILE_ROUND - 1))); } // one read, from pixel to pixel another
float3 map_bright(float3 d) { return MAP_BRIGHT * (1.0 + 0.22 * (1.0 - smoothstep(0.02, 0.2, -d.y))); }
// The table and the map know level ground: on a slope the sun meets more of the grass one sees, or less (as light off leaves in layers: s / (s + v))
float slope_sun(float3 L, float3 Ls, float3 d) {
    float v = max(-d.y, 0.02), s = max(Ls.y, 0.0), flat_ = max(L.y, 0.05);
    return min(s * (flat_ + v) / ((s + v) * flat_), 1.6);
}
// A blade's pixel: at, y: where, how high over the ground; ray, away: the way it is seen and from how far
Both field_blade(Meadow m, Sampler2DArray<float4> map, uint what, float3 at_, float3 ray, float2 rise, float3 L, float away, float turn) {
    Area area = map_area(at_.xz);
    Patch patch = map_patch(m, map, at_.xz);
    float2 at = (area_to(area, at_.xz) + float2(area.moved) * m.blade.z) / MEADOW_TILE;
    float3 Ls = over_slope(L, rise), d = normalize(over_slope(ray, rise)); Ls.y = max(Ls.y, 0.05);
    float y = at_.y / patch.grows;
    Both o = meadow_blade_both(m, what, -ray, L, map_sun(m, map, at, y - 0.04, float3(area_to(area, Ls.xz), Ls.y).xzy), exp(-m.light.x * max(map.SampleLevel(float3(at, 1.0), 2.0).a - y, 0.0)));
    // a blade whose neighbours have left shows its dark foot too: that is lifted to the grass's mean tone; further on all of it gets that tone, till at its last it is no other than the map
    float alone = smoothstep(0.55 * m.ends.x, 1.7 * m.ends.x, away), far_ = smoothstep(m.ends.x, 0.8 * m.ends.y, away);
    if (alone > 0.0) {
        Both mean = mean_near(d, turn); float3 b = map_bright(d);
        mean.sun *= b; mean.sky *= b;
        o.sun += mean.sun * (0.6 * alone * max(1.0 - o.sun.g / max(mean.sun.g, 1e-9), 0.0)); o.sky += mean.sky * (0.6 * alone * max(1.0 - o.sky.g / max(mean.sky.g, 1e-9), 0.0));
        o.sun = lerp(o.sun, mean.sun, 0.85 * far_); o.sky = lerp(o.sky, mean.sky, 0.85 * far_);
    }
    float3 c = patch_colour(patch, 0.0);
    o.sun *= c * slope_sun(L, Ls, d); o.sky *= c;
    return o;
}
// All the rest: ground_: where the ray meets the ground; px: m a pixel there, grows: how tall it stands there against the rest
Both field_seen(Meadow m, Sampler2DArray<float4> map, float2 ground_, float3 ray, float2 rise, float3 L, float px, float grows, float turn) {
    Patch patch = patch_of(0.0, 0.0);
    if (px < 1.5) patch = map_patch(m, map, ground_);
    float3 d = over_slope(ray, rise), Ls = over_slope(L, rise); Ls.y = max(Ls.y, 0.05);
    float2 way = d.xz / -min(d.y, -1e-4), q = ground_ - way * PLANE;
    d = normalize(d);
    float2 from = seen_from(d); float r = from.x, a = from.y;
    float level = map_level(px), far_ = smoothstep(0.1, 0.3, px);
    Both col; col.sun = 0.0; col.sky = 0.0;
    if (far_ > 0.0) { col = mean_at(r, a); col.sun *= far_; col.sky *= far_; }
    if (far_ < 1.0) {
        float2 rough = px < 0.05 ? (float2(1.1, 0.9) + 0.45 * way) * (map.SampleLevel(float3(q * (1.7 / MEADOW_TILE), 0.0), 2.0).a - 0.2) : 0.0;
        float other = frac(turn * 7.0 + 0.3);
        Area area = map_area(q + rough + 0.35 * (float2(other, frac(turn * 31.0 + 0.1)) - 0.5)); // (borders one into the other)
        float2 at = (area_to(area, q) + float2(area.moved) * m.blade.z) / MEADOW_TILE;
        Both one = map_seen(m, map, at, way, area, patch.grows * grows, level, turn, L, Ls);
        uint i = uint((min(int(level + turn), FIELD_LEVELS - 1) * (TILE_ROWS + 1) + min(int(r + other), TILE_ROWS)) * TILE_ROUND + (int(a + frac(turn * 23.0 + 0.6)) & (TILE_ROUND - 1)));
        col.sun += (1.0 - far_) * means[2u * i].w * one.sun; col.sky += (1.0 - far_) * means[2u * i + 1u].w * one.sky;
    }
    float3 c = patch_colour(patch, px) * map_bright(d);
    col.sun *= c * slope_sun(L, Ls, d); col.sky *= c;
    return col;
}
