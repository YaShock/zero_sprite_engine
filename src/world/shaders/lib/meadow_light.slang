// The meadow's light (after light.slang and meadow.slang). sun: its share that arrives; open: the sky's
struct Both { float3 sun, sky; }; // the light it gives back: of a sunlight of 1 (over pi), of the sky's
Both meadow_blade_both(Meadow m, uint what, float3 v, float3 L, float sun, float open) {
    float s = float(what & 63u) / 63.0, across = float((what >> 6) & 7u) / 3.5 - 1.0, turn = (float((what >> 9) & 127u) / 127.0 - 0.5) * 6.2831853, lean = float((what >> 16) & 15u) / 15.0;
    float tint = 1.0 + m.drift.w * (float((what >> 20) & 15u) / 7.5 - 1.0), dry = float((what >> 24) & 3u) / 3.0;
    bool stalk = ((what >> 26) & 1u) != 0u;
    Species k = m.kinds[min((what >> 27) & 3u, 2u)];
    Blade_Form f = blade_form(turn, lean, s);
    float3 n = normalize(f.up + f.across * (0.35 * across));
    if (dot(n, v) < 0.0) n = -n;
    float3 a = lerp(k.green.rgb, m.dry.rgb, dry) * tint, t = lerp(k.through.rgb, m.dry.rgb * 0.5, dry) * tint;
    if (stalk) { a = m.dry.rgb * 1.25; t = m.dry.rgb * 0.5; }
    float cl = dot(n, L);
    float gloss = m.light.z * pow(saturate(dot(n, normalize(v + L))), 18.0) * step(0.0, cl) * (0.3 + 0.7 * pow(1.0 - saturate(dot(n, v)), 2.0));
    Both o;
    o.sun = sun * (a * max(cl, 0.0) + t * max(-cl, 0.0) + gloss) + (a + t) * (a + t) * (2.0 * max(L.y, 0.0) * m.light.y * open); // (then: twice or more from blade to blade, greener each time)
    o.sky = (a * pbr_sh(n, 0) + t * pbr_sh(-n, 0)) * open;
    return o;
}
float3 meadow_blade_lit(Meadow m, uint what, float3 v, float3 L, float3 sunlight, float sun, float open) { Both o = meadow_blade_both(m, what, v, L, sun, open); return o.sun * sunlight + o.sky; }
// The ground under it: low leaves, dead grass, earth; outside: beyond the meadow, there: how much of it is meadow
float3 meadow_ground_lit(Meadow m, float2 x, float3 L, float3 sunlight, float sun, float open, float3 outside, float there) {
    float leaf = smoothstep(m.earth.w - 0.25, m.earth.w + 0.25, field_at(x * float2(1.0, 1.0), 27.0, 0.0) * 0.6 + field_at(x, 4.0, 9.0) * 0.4);
    float3 a = lerp(lerp(m.earth.rgb, m.dry.rgb * 0.5, 0.4), m.kinds[0].green.rgb * 0.85, leaf) * (0.35 + 1.1 * field_at(x, 70.0, 0.0) * (0.5 + field_at(x, 160.0, 0.0)));
    a = lerp(outside, a, there);
    return a * (sunlight * (max(L.y, 0.0) * sun) + pbr_sh(float3(0, 1, 0), 0) * open + sunlight * (L.y * m.light.y * open * 0.3 * there));
}
