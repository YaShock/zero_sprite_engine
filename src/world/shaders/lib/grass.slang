// Meadow grass by rule (2026-12-29; numbers: ../shared/object/grass.json): blades in cells of a grid, worked out anew each frame, nothing kept.
// Near: every blade. Further: fewer, never thinner than about a pixel; what the missing ones would show, the ground shows (grass_ground), by the
// same light, so nothing changes where they end. A blade's pixel takes the ground's light: the sun and the sky at its foot, less of both the deeper
struct Grass {
    float4 green;   // albedo; w: how much of a view its blades hide, straight across its height (0: there is no grass)
    float4 through; // what shines through; w: share of stalks: taller, thin, dry, a head of seed at the top
    float4 dry;     // w: how dry the driest patches are
    float4 earth;   // w: how high the thick low part of it stands (0 .. 1): not drawn, the ground shows it
    float4 blade;   // least, most tall (m), wide (m), least lean
    float4 place;   // m a cell, blades in it, all of them so far (m), then fewer by distance to this power
    float4 clump;   // m across, differing in height, leaning together, differing in colour
    float4 ends;    // pixels high where cells end, some earlier by this share, a blade's least width (pixels), in three parts up to (m), in two to 2.5 times that
    float4 tufts;   // the finest tufts (m across), light against dark of them, how much their sunny sides stand out, the same of the ruffles
    float4 light;   // lost over the grass's height straight down: sun, sight, sky (e to the -x); w: most lean
};
static const uint IS_GRASS = 0x40000000u;

uint2 grass_mix(uint2 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u; v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u;
    return v;
}
float grass_part(uint v) { return float(v >> 8) / 16777216.0; }
float grass_noise(float2 x) {
    int2 c = int2(floor(x)); float2 f = x - float2(c), u = f * f * (3.0 - 2.0 * f);
    uint2 a = grass_mix(uint2(c)), b = grass_mix(uint2(c + int2(0, 1))), d = grass_mix(uint2(c + int2(1, 0))), e = grass_mix(uint2(c + 1));
    return lerp(lerp(grass_part(a.x), grass_part(d.x), u.x), lerp(grass_part(b.x), grass_part(e.x), u.x), u.y);
}
// Its colour from place to place: x: brighter, darker (-1 .. 1), y: dryness (0 .. 1). wide: a pixel's width on the ground (m): what is smaller fades
float2 grass_patch(Grass g, float2 at, float wide) {
    float2 t = float2(0.8 * at.x - 0.6 * at.y, 0.6 * at.x + 0.8 * at.y);
    float small = (grass_noise(t / g.clump.x) - 0.5) * saturate(1.5 - wide / g.clump.x), large = grass_noise(t.yx / (9.0 * g.clump.x) + 3.0);
    return float2(1.2 * small + 0.8 * (large - 0.5), smoothstep(0.2, 1.0, large + 0.6 * small) * g.dry.w);
}
// The clump a spot belongs to (the nearest of four): xy: which way it leans, z: its height (-1 .. 1)
float3 grass_clump(Grass g, float2 at) {
    float2 q = at / g.clump.x - 0.5;
    int2 c = int2(floor(q));
    float best = 1e9;
    uint2 of = 0u;
    for (int k = 0; k < 4; k++) {
        int2 o = c + int2(k & 1, k >> 1);
        uint2 h = grass_mix(uint2(o) + 9001u);
        float2 r = float2(o) + 0.15 + 0.7 * float2(grass_part(h.x), grass_part(h.y)) - q - 0.5;
        float d = dot(r, r);
        if (d < best) { best = d; of = h; }
    }
    of = grass_mix(of);
    float a = grass_part(of.x) * 6.2831853;
    return float3(cos(a), sin(a), 2.0 * grass_part(of.y) - 1.0);
}
float grass_share(Grass g, float away) { return pow(min(g.place.z / max(away, 0.01), 1.0), g.place.w); } // of its blades drawn
static const float FADE_FROM = 0.5, FADE_TO = 1.4;
// A blade that is there up to a distance about `end`: 1 .. 0, slowly, so none is seen to come or go. It turns thin and into what lies behind it; it
// never grows
float grass_fade(float away, float end) { return 1.0 - smoothstep(FADE_FROM, FADE_TO, away / end); }
// What of the sun (x) and the sky (y) comes down to a height (0 .. 1) in it; up: how squarely the sun stands on the ground
float2 grass_deep(Grass g, float high, float up) { return exp(-(1.0 - high) * float2(g.light.x / max(up, 0.12), g.light.z)); }
float3 grass_colour(float3 a, float3 dry, float dryness, float tint) { return lerp(a, dry, dryness) * (1.0 + tint); }
// What of the light above the grass it gives back: of the sun's (what arrives square to it, over pi), of the sky's
struct Grass_Lit { float3 sun, sky; };
Grass_Lit grass_lit(float3 a, float3 through, float2 sides, float2 deep) { // sides: how the sun stands on the side one sees, on the other
    Grass_Lit o;
    o.sun = (a * sides.x + through * sides.y) * deep.x;
    o.sky = (a + through) * (0.5 * deep.y);
    return o;
}
// How much of what all the blades would hide those drawn at a distance do (0 .. 1): fewer but wider, and the cells end one after another
float grass_end(Grass g, float focal, float down) { return focal * g.blade.y / g.ends.x * (1.0 - 0.7 * smoothstep(0.2, 0.75, down)); } // m: how far blades go; down: how steeply one looks at them: from above they show less, and the ground's tufts more
float grass_stands(Grass g, float away, float focal, float down) {
    float wide = max(g.ends.z * away / (focal * 0.6 * g.blade.z), 1.0);
    return min(0.95 * grass_share(g, away) * wide, 1.0) * (1.0 - smoothstep(0.3, 1.1, away / grass_end(g, focal, down)));
}
// The ground in it: the thick low part between the blades; and as blades end (stands), what they would show (from the side more of the stalks). n: the ground's
// normal, v, L: the ways to eye and sun; tint, dryness: grass_patch's; fine: small light and dark
Grass_Lit grass_ground(Grass g, float3 n, float3 v, float3 L, float stands, float2 patch_, float fine) {
    float up = dot(n, L), down = clamp(dot(n, v), 0.02, 1.0), seen = g.light.y / down, hidden = 1.0 - exp(-seen), gl = dot(v, L);
    float gone = (1.0 - stands) * g.green.w * sqrt(1.0 - down * down) / down;
    float2 lost = float2(g.light.x / max(up, 0.12), g.light.z), over = lost * (1.0 - g.earth.w), past = exp(-gone - over);
    float2 mean = gone / (gone + over) * (1.0 - past) + past * seen / (seen + lost);
    float dry = lerp(patch_.y, 1.0, g.through.w * (0.5 + 2.5 * (1.0 - exp(-0.3 * gone)))), tint = g.clump.w * patch_.x + fine;
    float3 a = grass_colour(g.green.rgb, g.dry.rgb, dry, tint), t = grass_colour(g.through.rgb, g.dry.rgb * 0.6, dry, tint);
    Grass_Lit o = grass_lit(a, t, float2(0.32 + 0.18 * gl, 0.32 - 0.18 * gl), mean);
    o.sun = lerp(g.earth.rgb * (max(up, 0.0) * exp(-lost.x)), o.sun, hidden);
    o.sky = lerp(g.earth.rgb * exp(-lost.y), o.sky, hidden);
    return o;
}
// A field of tufts, one a cell: its height (0 .. 1), and how that rises a cell on
float grass_lot(uint h) { h ^= h >> 15u; h *= 0x2C1B3C6Du; h ^= h >> 12u; return grass_part(h); }
// GRASS_TILE: looked up in a picture of the same (gen.grass_tile, made at the start: 64 x 64 cells, four points a cell), the includer has bound it
#ifdef GRASS_TILE
float3 grass_form(float2 x) { float3 v = grass_tile.SampleLevel((frac(x / 64.0) * 256.0 + 0.5) / 257.0, 0.0).xyz; return float3(v.x, 3.0 * v.yz - 1.5); }
#else
float3 grass_form(float2 x) {
    int2 c = int2(floor(x)); float2 f = x - float2(c), u = f * f * (3.0 - 2.0 * f), du = 6.0 * f * (1.0 - f);
    uint2 a = (uint2(c) & 63u) * uint2(0x9E3779B1u, 0x85EBCA77u), b = (uint2(c + 1) & 63u) * uint2(0x9E3779B1u, 0x85EBCA77u);
    float p = grass_lot(a.x ^ a.y), q = grass_lot(b.x ^ a.y) - p, r = grass_lot(a.x ^ b.y) - p, s = grass_lot(b.x ^ b.y) - p - q - r;
    return float3(p + q * u.x + r * u.y + s * u.x * u.y, du * float2(q + s * u.y, r + s * u.x));
}
#endif
// The meadow's top as blades end, from a few metres to where it is one tone: tufts, light tops and sunny sides, dark gaps between, and here and there a
// ruffle; what is smaller than a pixel is gone, so afar less and less is worked out. The mean light stays as it was.
// The larger tufts stand up: a few steps along the look through them, the nearer hide the gaps behind (flat, they smeared as one looks across).
// px: a pixel's width there (m), down: how steeply one looks at the ground (0 .. 1), ahead: which way
void grass_tufts(Grass g, inout Grass_Lit o, float2 at, float px, float down, float2 ahead, float stands, float3 L) {
    static const float2x2 T1 = float2x2(0.17, 0.985, -0.985, 0.17), T2 = float2x2(0.8, -0.6, 0.6, 0.8), T3 = float2x2(0.42, 0.91, -0.91, 0.42), T4 = float2x2(0.94, -0.34, 0.34, 0.94);
    float k = 1.0 / g.tufts.x, wide = px / down * k, tall = px / max(0.9 * min(3.5 * down, 1.0), down) * k; // (what stands up is not foreshortened)
    float4 keep = saturate(1.6 - 1.1 * float4(tall, tall, wide, wide) / float4(0.8, 2.7, 7.0, 19.0));
    keep *= keep;
    if (keep.w <= 0.0) return;
    float2 to = -L.xz / max(length(L.xz), 0.1) * g.tufts.z;
    float fine = 1.0 - 0.4 * stands, high, side = 0.0;
    high = -keep.w * g.tufts.w * (smoothstep(0.62, 0.85, grass_form(mul(T4, at) * (k / 19.0)).x) - 0.1);
    if (keep.z > 0.0) {
        float3 h = grass_form(mul(T3, at) * (k / 7.0) + 17.0);
        high += keep.z * 0.3 * (2.0 * h.x - 1.0); side += keep.z * 0.3 * dot(h.yz, mul(T3, to));
    }
    if (keep.y > 0.0) {
        float far_ = min(0.65 * sqrt(1.0 - down * down) / down, 3.0), s = 0.0, was = 1.0; // cells passed from the tops down to the ground
        float2 x = mul(T2, at) * (k / 2.7) + 31.0, way = mul(T2, ahead) * far_;
        float3 h = grass_form(x);
        if (far_ > 0.25) {
            was = 1.0 - h.x;
            for (int i = 1; i <= 5; i++) {
                float y = 0.2 * float(i);
                h = grass_form(x + way * y);
                float over = 1.0 - y - h.x;
                if (over <= 0.0) { s = y - 0.2 * over / min(over - was, -1e-4); break; }
                was = over;
            }
            h = grass_form(x + way * s);
        }
        float2 mean = float2(clamp(0.03 * (far_ - 1.4), 0.0, 0.05), 0.28 * (1.0 - exp(-0.75 * far_))); // (what one sees of them so is higher and turned this way: that is in the ground's light already)
        high += keep.y * fine * 0.8 * (2.0 * h.x - 1.0 - mean.x); side += keep.y * fine * 0.8 * dot(h.yz - mean.y * mul(T2, ahead), mul(T2, to));
        at += ahead * (far_ * s * 2.7 * g.tufts.x);
    }
    if (keep.x > 0.0) {
        float3 h = grass_form(mul(T1, at) * (1.2 * k) + 53.0);
        high += keep.x * fine * (2.0 * h.x - 1.0); side += keep.x * fine * dot(h.yz, mul(T1, to));
    }
    o.sun *= max(1.0 + g.tufts.y * (high + side), 0.12);
    o.sky *= max(1.0 + 0.6 * g.tufts.y * high, 0.3);
}
float grass_fine(float2 at, float wide) { // that small light and dark: stems, close by
    if (wide >= 0.03) return 0.0;
    return 0.75 * (grass_noise(float2(0.94 * at.x - 0.34 * at.y, 0.34 * at.x + 0.94 * at.y) * float2(120.0, 37.0)) + grass_noise(float2(0.42 * at.x + 0.91 * at.y, 0.42 * at.y - 0.91 * at.x) * float2(80.0, 29.0)) - 1.0) * saturate(1.5 - wide / 0.02);
}
// A blade's pixel from its 27 bits (grass_blade.slang). n: the ground's normal, px: a pixel's width there (m), stands: grass_stands there
Grass_Lit grass_blade(Grass g, uint what, float3 n, float3 v, float3 L, float px, float stands) {
    float s = float(what & 63u) / 63.0, across = float((what >> 6) & 7u) / 3.5 - 1.0, turn = ((float((what >> 9) & 63u) + 0.25) / 63.5 - 0.5) * 6.2831853, lean = (float((what >> 15) & 7u) + 0.25) / 7.5;
    float tint = ((float((what >> 18) & 7u) + 0.25) / 7.5 - 0.5) * 2.0, dry = float((what >> 21) & 7u) / 7.0, fade = float((what >> 24) & 7u) / 7.0;
    float3 way = float3(cos(turn), 0, sin(turn)), up = float3(0, 1, 0);
    float3 flat_ = up * (2.0 * lean * s) - way * (1.0 - 0.9 * lean * lean * s), along = way * (2.0 * lean * s) + up * (1.0 - 0.9 * lean * lean * s), rim = normalize(cross(along, v) + 1e-4);
    float turned = dot(normalize(flat_), v), over = smoothstep(-0.35, 0.35, turned); // which side one sees; about its edge, some of both: nothing flips as one passes
    float3 m = normalize(flat_ - rim * (0.4 * across));
    float one = saturate(1.6 - px / 0.007), cl = dot(m, L), gl = dot(v, L);
    float2 sides = lerp(float2(0.32 + 0.18 * gl, 0.32 - 0.18 * gl), lerp(float2(max(-cl, 0.0), max(cl, 0.0)), float2(max(cl, 0.0), max(-cl, 0.0)), over), one);
    float3 a = grass_colour(g.green.rgb, g.dry.rgb, dry, tint), t = grass_colour(g.through.rgb, g.dry.rgb * 0.6, dry, tint);
    float2 deep = grass_deep(g, lerp(g.earth.w, 1.0, s), dot(n, L));
    Grass_Lit o = grass_lit(a, t, sides, deep);
    o.sun += deep.x * (0.12 * one * pow(saturate(dot(m, normalize(v + L)) * (2.0 * over - 1.0)), 20.0));
    if (fade < 1.0) {
        Grass_Lit under = grass_ground(g, n, v, L, stands, float2(tint / max(g.clump.w, 0.01), dry), 0.0);
        o.sun = lerp(under.sun, o.sun, fade); o.sky = lerp(under.sky, o.sky, fade);
    }
    return o;
}
