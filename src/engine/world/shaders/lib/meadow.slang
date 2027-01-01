// A meadow, for any angle and height (2026-12-30; numbers: assets/objects/meadow.json, read by src/engine/world/gen/meadow.odin). First its shape: clumps of
// their own size, height and kind, lower grass between them, all of it lying over this way and that; then every blade grows out of that shape.
struct Species { float4 green, through; }; // albedo, w: its blades' width against the rest; what shines through, w: its height against the rest
struct Meadow {
    float4 clump;  // m from one to the next, least, most half across (m), share of places that have one
    float4 tall;   // a clump's least, most (m), of the grass between them (m), how much blades differ
    float4 blade;  // m wide, how many in a cell, m a cell, on up to so far (m) in three parts, to 2.5 times that in two
    float4 lay;    // m across, how strongly it lies over that way; how much the clumps open outwards, every blade's own
    float4 drift;  // m across, how much height differs so; the kinds': m across; one clump's colour against the next
    float4 light;  // of the sky lost a metre down in it, of the sun's light scattered on inside, gloss, share of stalks
    float4 dry;    // w: how much of it is dry
    float4 earth;  // w: how much of the ground is dead grass and earth, not low leaves
    Species kinds[3];
    float4 near_, far_; // the two pictures from the sun: middle, half their width (m)
    float4 ends;   // its own blades leave from so far on (m), all gone at; its shadows blurred so far (m), how dark they are
};
static const uint MEADOW_CLOSE = 1u << 20, MEADOW_ALL = 3u << 24; // blades: in three parts, the same in two; of one

uint2 field_mix(uint2 v) {
    v = v * 1664525u + 1013904223u;
    v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u; v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u;
    return v;
}
float field_part(uint v) { return float(v >> 8) / 16777216.0; }
float2 field_parts(uint2 v) { return float2(field_part(v.x), field_part(v.y)); }
float field_noise(float2 x) {
    int2 c = int2(floor(x)); float2 f = x - float2(c), u = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(field_part(field_mix(uint2(c)).x), field_part(field_mix(uint2(c + int2(1, 0))).x), u.x), lerp(field_part(field_mix(uint2(c + int2(0, 1))).x), field_part(field_mix(uint2(c + 1)).x), u.x), u.y);
}
#ifdef TILED // a piece of it that goes round: every lattice a whole number of times in it
int2 field_round(int2 c, int n) { return c - n * int2(floor(float2(c) / float(n))); }
float field_at(float2 at, float often, float off) {
    int n = max(int(round(often * MEADOW_TILE)), 2);
    float2 x = at * (float(n) / MEADOW_TILE);
    int2 c = int2(floor(x)); float2 f = x - float2(c), u = f * f * (3.0 - 2.0 * f);
    int2 a = field_round(c, n), b = field_round(c + 1, n); uint s = uint(off * 16.0);
    return lerp(lerp(field_part(field_mix(uint2(a) + s).x), field_part(field_mix(uint2(b.x, a.y) + s).x), u.x), lerp(field_part(field_mix(uint2(a.x, b.y) + s).x), field_part(field_mix(uint2(b) + s).x), u.x), u.y);
}
float field_slow_at(float2 at, float across, float off) { return 0.65 * field_at(at, 1.0 / across, off) + 0.35 * field_at(at, 2.3 / across, off + 7.0); }
float field_step(float often) { return MEADOW_TILE / max(round(MEADOW_TILE / often), 1.0); }
#else
int2 field_round(int2 c, int n) { return c; }
float field_at(float2 at, float often, float off) { return field_noise(at * often + off); }
float field_slow(float2 x);
float field_slow_at(float2 at, float across, float off) { return field_slow(at / across + off); }
float field_step(float often) { return often; }
#endif
float field_slow(float2 x) { return 0.65 * field_noise(float2(0.8 * x.x - 0.6 * x.y, 0.6 * x.x + 0.8 * x.y)) + 0.35 * field_noise(float2(0.28 * x.x + 0.96 * x.y, 0.28 * x.y - 0.96 * x.x) * 2.3 + 7.0); }

struct Meadow_Shape {
    float high;      // m, the top of the grass here
    float2 out_;     // from its clump's middle, in its half widths (0: between clumps)
    float2 middle;   // that
    float wide;      // its half width (m); 0: between clumps
    uint2 lot;       // its own chances
    float vigour;    // -1 .. 1: how well it grows about here
};
Meadow_Shape meadow_shape(Meadow m, float2 at) {
    Meadow_Shape o;
    o.vigour = 2.0 * field_slow_at(at, m.drift.x, 0.0) - 1.0;
#ifdef TILED
    o.vigour *= 0.5;
#endif
    float grows = 1.0 + m.drift.y * o.vigour;
    o.high = m.tall.z * grows * (0.55 + 0.9 * field_at(at, 3.7, 11.0));
    o.out_ = 0.0; o.middle = at; o.wide = 0.0;
    float few = field_step(0.17), apart = field_step(m.clump.x);
    int fews = 1 << 20, aparts = 1 << 20;
#ifdef TILED
    fews = int(round(MEADOW_TILE / few)); aparts = int(round(MEADOW_TILE / apart));
#endif
    o.lot = field_mix(uint2(field_round(int2(floor(at / few)), fews)) + 31u);
    float2 x = at + 0.35 * m.clump.y * (float2(field_at(at, 6.0, 0.0), field_at(at, 6.0, 40.0)) * 2.0 - 1.0); // (no clump is round)
    int2 c = int2(floor(x / apart));
    for (int k = 0; k < 9; k++) {
        int2 q = c + int2(k % 3 - 1, k / 3 - 1);
        uint2 a = field_mix(uint2(field_round(q, aparts)) + 501u), b = field_mix(a);
        float2 mid = (float2(q) + 0.5 + 0.9 * (field_parts(a) - 0.5)) * apart;
        float2 s = field_parts(b);
        if (field_part(b.x << 9) > m.clump.w * (1.0 + 0.5 * o.vigour)) continue;
        float size = pow(s.x, 1.3), r = lerp(m.clump.y, m.clump.z, size), l = dot(x - mid, x - mid) / (r * r);
        if (l >= 1.0) continue;
        float high = lerp(m.tall.x, m.tall.y, 0.5 * size + 0.5 * s.y) * grows * pow(1.0 - l, 0.6);
        if (high > o.high) { o.high = high; o.middle = mid; o.wide = r; o.out_ = (x - mid) / r; o.lot = b; }
    }
    return o;
}
uint meadow_kind(Meadow m, Meadow_Shape s) { // its species: drifts of one, others among them
#ifdef TILED // evenly mixed: what a piece has of its own is seen again wherever it goes round
    float e = field_part(s.lot.y << 5);
    return e < 0.36 ? 0u : e < 0.7 ? 1u : 2u;
#else
    float v = 0.5 * field_slow_at(s.middle, m.drift.z, 60.0) + 0.5 * field_part(s.lot.y << 5);
    return v < 0.42 ? 0u : v < 0.6 ? 1u : 2u;
#endif
}
float2 meadow_lay(Meadow m, float2 at) { // which way it lies over, how far: swirls
    float a = 6.2831853 * 1.6 * field_slow_at(at, m.lay.x, 20.0), l = field_slow_at(at, 0.7 * m.lay.x, 90.0);
    return float2(cos(a), sin(a)) * m.lay.y * smoothstep(0.3, 0.75, l);
}
// ---- a blade: foot, and w: 7 bits which way it bends, 4 how far, 8 how tall, 3 how wide, 4 its tint, 3 how dry, 1 a stalk, 2 its species
uint4 meadow_blade(Meadow m, float2 at, uint2 h, float stands) {
    Meadow_Shape s = meadow_shape(m, at);
    uint2 a = field_mix(h), b = field_mix(a), c = field_mix(b);
    float turn = field_part(a.x) * 6.2831853, r = length(s.out_);
    uint kind = meadow_kind(m, s);
    float2 way = float2(cos(turn), sin(turn)) * m.lay.w + meadow_lay(m, at), foot = at;
    if (s.wide > 0.0) { // it springs from nearer the middle and arches outwards
        way += s.out_ * m.lay.z;
        foot = lerp(at, s.middle, 0.4 * saturate(m.lay.z / 0.6));
    }
    float tall = s.high * m.kinds[kind].through.w * (1.0 + m.tall.w * (2.0 * field_part(a.y) - 1.35)) * stands, lean = min(length(way) * (0.7 + 0.6 * field_part(b.x)), 0.98);
#ifdef TILED
    bool stalk = field_part(b.y) < m.light.w * 0.7;
#else
    bool stalk = field_part(b.y) < m.light.w * smoothstep(0.45, 0.75, field_slow_at(at, 5.0, 130.0)) * 2.5;
#endif
    float dry = saturate(m.dry.w * (0.5 - 0.3 * s.vigour) + 0.6 * pow(field_part(c.x), 4.0)), tint = 0.6 * field_part(s.lot.x << 3) + 0.4 * field_part(c.y), wide = m.kinds[kind].green.w * (0.7 + 0.6 * field_part(c.x << 8));
    if (stalk) { tall = tall * 1.3 + 0.12; lean *= 0.45; dry = 1.0; wide = 0.45; }
    if (tall < 0.02) return 0u;
    uint w = uint((atan2(way.y, way.x) / 6.2831853 + 0.5) * 127.0 + 0.5) | uint(lean * 15.0 + 0.5) << 7 | uint(saturate(tall / 0.8) * 255.0 + 0.5) << 11 | uint(saturate(wide / 1.75) * 7.0 + 0.5) << 19
        | uint(tint * 15.0 + 0.5) << 22 | uint(dry * 7.0 + 0.5) << 26 | (stalk ? 1u : 0u) << 29 | kind << 30;
    return uint4(asuint(foot.x), 0u, asuint(foot.y), w);
}
struct Blade_Form { float3 way, along, across, up; }; // up: its upper face
Blade_Form blade_form(float turn, float lean, float s) {
    Blade_Form o;
    o.way = float3(cos(turn), 0, sin(turn)); o.across = float3(-o.way.z, 0, o.way.x);
    o.along = normalize(o.way * (2.0 * lean * s + 0.04) + float3(0, 1.0 - 0.9 * lean * lean * s, 0));
    o.up = cross(o.across, o.along); // (from the side it bends away from)
    if (o.up.y < 0.0) o.up = -o.up;
    return o;
}

#ifdef PARTS // ---- a blade's triangles; corner: which of its 6 * PARTS - 3
#if PARTS == 3
static const float2 BLADE_AT[15] = { float2(-1, 0), float2(1, 0), float2(1, 0.4), float2(-1, 0), float2(1, 0.4), float2(-1, 0.4),
    float2(-1, 0.4), float2(1, 0.4), float2(1, 0.74), float2(-1, 0.4), float2(1, 0.74), float2(-1, 0.74), float2(-1, 0.74), float2(1, 0.74), float2(0, 1) };
#elif PARTS == 2
static const float2 BLADE_AT[9] = { float2(-1, 0), float2(1, 0), float2(1, 0.55), float2(-1, 0), float2(1, 0.55), float2(-1, 0.55), float2(-1, 0.55), float2(1, 0.55), float2(0, 1) };
#else
static const float2 BLADE_AT[3] = { float2(-1, 0), float2(1, 0), float2(0, 1) };
#endif
struct Blade_Corner { float3 at; float2 on; uint what; }; // at: from its foot; on: up it, across; what: for the picture (up it and across still to add)
Blade_Corner blade_corner(Meadow m, uint w, uint corner) {
    float2 q = BLADE_AT[corner];
    float turn = (float(w & 127u) / 127.0 - 0.5) * 6.2831853, lean = float((w >> 7) & 15u) / 15.0, tall = float((w >> 11) & 255u) / 255.0 * 0.8, wide = float((w >> 19) & 7u) / 7.0 * 1.75;
    bool stalk = ((w >> 29) & 1u) != 0u;
#if PARTS == 1
    if (stalk) q.y = 1.0 - q.y; // its head up
#endif
    float s = q.y;
    Blade_Form f = blade_form(turn, lean, s);
#if PARTS > 1
    float full = stalk ? (s > 0.5 ? 1.0 : 0.4) : (s > 0.7 ? 0.62 : s > 0.0 ? 1.0 : 0.8);
#else
    float full = 1.0;
#endif
    Blade_Corner o;
    o.at = tall * (f.way * (lean * s * s) + float3(0, s * (1.0 - 0.45 * lean * lean * s), 0)) + f.across * (0.5 * m.blade.x * wide * full * q.x);
    o.on = float2(s, q.x);
    // up it 6 bits, across 3, which way 7, how far 4, tint 4, dry 2, stalk 1, species 2; + 1 so none is 0
    o.what = 0x40000000u | (w & 2047u) << 9 | ((w >> 22) & 15u) << 20 | ((w >> 27) & 3u) << 24 | ((w >> 29) & 1u) << 26 | (w >> 30) << 27;
    return o;
}
uint blade_pixel(uint what, float2 on) { return what | uint(saturate(on.x) * 63.0) | uint(saturate(on.y * 0.5 + 0.5) * 7.0) << 6; }
#endif
