// scene_resolve's part of the forest: how much of the sky's light (a) and of the sun's (b) a tree's pixel gives back, or the far layer's; and for
// the ground what the trees over it leave of both. Six halves in xyz; w: a tree's: 1: its trunk or a leaf close by; the ground's: the layer's share, how dense, the sun's
// share, the sky's, 8 bits each; a tree's also: how far it moved since the last frame, x y z, 10 bits each from bit 2 (0.1 mm)
#define FOREST_AT (LAND_AT + 3)
#define FOREST_TREES
#define FOREST_PICTURES
#define FOREST_LAYER
#define FOREST_WAYS
#define FOREST_SHADE
[[vk::binding(LAND_AT + 13, 0)]] Sampler2D<float4> shade;
[[vk::binding(LAND_AT + 4, 0)]] Sampler2D<float4> needles;
[[vk::binding(LAND_AT + 5, 0)]] Sampler2D<float4> pictures;
[[vk::binding(LAND_AT + 6, 0)]] Sampler3D<float4> mean;
[[vk::binding(LAND_AT + 7, 0)]] Texture2D<uint> canopy;
[[vk::binding(LAND_AT + 8, 0)]] StructuredBuffer<uint4> near_trees;
[[vk::binding(LAND_AT + 9, 0)]] StructuredBuffer<uint4> middle_trees;
[[vk::binding(LAND_AT + 12, 0)]] Sampler2D<float4> ways;
#include "forest.slang"
[[vk::binding(LAND_AT + 10, 0)]] StructuredBuffer<Twig> twigs;
[[vk::binding(LAND_AT + 11, 0)]] StructuredBuffer<Limb> limbs;

uint4 lit_pack(Lit l, uint w) {
    return uint4(half_write(l.a.r) | half_write(l.a.g) << 16, half_write(l.a.b) | half_write(l.b.r) << 16, half_write(l.b.g) | half_write(l.b.b) << 16, w);
}
uint went(float3 v) { int3 k = clamp(int3(round(v * 1e4)), -511, 511) + 512; return uint(k.x) << 2 | uint(k.y) << 12 | uint(k.z) << 22; }
float3 hill_at(float2 at) { // the land's form under a tree, from three points 16 m apart
    int ring = max(ring_of(plan(at)), COARSE + 1);
    float s = cell_of(ring);
    int2 i = int2(floor(at / s)) + origin_of(ring);
    float h = stored(ring, i);
    return normalize(float3(h - stored(ring, i + int2(1, 0)), s, h - stored(ring, i + int2(0, 1))));
}
uint4 blade_lit(uint2 seen, float3 o, float3 d, out float3 n) { // a blade of grass: what it is and what of the light comes to it (bit 31 of x: so); its own light: scene_shade
    float t = asfloat(seen.y), px = 2.0 * t / (p.forward.w * p.size_time.y);
    float3 x = o + d * t, L = p.sun.xyz;
    n = hill_at(x.xz);
    float dense = ring_canopy(max(ring_of(plan(x.xz)), LAYER_FIRST), x.xz).y;
    float2 through = sun_through(x, px, false, true);
    float sun = lerp(min(floor_sun(dense, L.y) * seen_lit(-dot(d, L), dense), 1.0), through.x, through.y);
    // wider than a pixel it hides what is behind, as a trunk does (its edges broke into dots as one walked); thinner: as needles, steadier so. Each blade changes at a distance of its own
    return uint4(0x80000000u | (seen.x & 0x07ffffffu) | (seen.y & 3u) << 27, half_write(max(x.y - ground(x.xz), 0.0)) | uint(sun * 255.0 + 0.5) << 16 | uint(floor_sky(dense) * 255.0 + 0.5) << 24, 0u,
        went(0.0) | (px < forest.grass.blade.x * (0.28 + 0.14 / 127.0 * float((seen.x >> 9) & 127u)) ? 1u : 0u));
}
uint4 forest_tree(uint2 seen, float3 o, float3 d, out float3 n) {
    if (is_blade(seen.x)) return blade_lit(seen, o, d, n);
    uint form = (seen.x >> 28) & 3u;
    float t = asfloat(seen.y), px = 2.0 * t / (p.forward.w * p.size_time.y);
    float3 x = o + d * t, L = p.sun.xyz;
    n = -d;
    Lit lit;
    if (form == 3u) {
        Stand s = stand_of(middle_trees[seen.x & 0xfffffffu]);
        Sight e = sight_of(s, o);
        float3 rel = x - s.foot - float3(0, 0.5 * s.scale * s.tall, 0);
        float2 xy = float2(dot(rel, e.right), dot(rel, e.up)) / e.size.xy;
        float2 uv = float2(0.5 + 0.5 * xy.x, 0.5 - 0.5 * xy.y);
        Blow now_ = blow_of(s, forest.blown.x);
        float k = leaning(saturate(uv.y), crown_low(e));
        float3 lean = float3(now_.lean.x, 0.0, now_.lean.y) * k;
        x -= lean; rel -= lean; // back to where it grew
        uv += float2(-0.5, 0.5) * float2(dot(lean, e.right), dot(lean, e.up)) / e.size.xy;
        uint moved = px > 0.15 ? went(0.0) : went(lean - k * blow_of(s, forest.blown.y).lean.xyy * float3(1, 0, 1));
        float4 way, v = picture_at(e, uv, px, way);
        float3 q = x - s.foot + e.v * ((v.g * 2.0 - 1.0) * e.size.z);
        lit = picture_lit(v, way.xyz, unturned(s.cs, q) / s.scale, unturned(s.cs, L), unturned(s.cs, -d), s.tall, s.dense, tint_of(s.tint) + float3(0.22, 0.15, 0.1) * way.w, s.kind, begins_of(s.pine), sun_through(s.foot + turned(s, unturned(s.cs, q)), px));
        float3 to = unturned(s.cs, -d), a = normalize(way.xyz + 1e-4);
        if (t > 300.0) lit.b *= hill_lit(hill_at(s.foot.xz), L, t);
        if (forest.kinds[s.kind].more.x > 0.0) {
            n = normalize(lerp(-d, turned(s, a), saturate(length(way.xyz)) * v.a) + 1e-5);
            return lit_pack(lit, moved);
        }
        n = normalize(lerp(-d, turned(s, normalize(to - a * dot(to, a) + 1e-4)), saturate(length(way.xyz)) * v.a) + 1e-5);
        return lit_pack(lit, moved);
    }
    Stand s = stand_of(near_trees[(seen.x >> 11) & 0x1ffffu]);
    // back to where it grew: a twig as a whole, a branch by its ends
    Kind K; K.needles = forest.kinds[s.kind].needles; K.through = forest.kinds[s.kind].through; K.bark_low = forest.kinds[s.kind].bark_low; K.bark_high = forest.kinds[s.kind].bark_high;
    bool leaves = forest.kinds[s.kind].more.x > 0.0;
    Blow now_ = blow_of(s, forest.blown.x), before = blow_of(s, forest.blown.y);
    float3 off0, went_;
    if (form == 0u) {
        Twig w = twigs[uint(forest.pines[s.pine].y) + (seen.x & 2047u)];
        float3 m = w.at.xyz + w.along.xyz * (0.5 * K.needles.w);
        off0 = swung(s, now_, m); went_ = off0 - swung(s, before, m);
    } else {
        Limb w = limbs[uint(forest.pines[s.pine].z) + (seen.x & 2047u)];
        float3 a = swung(s, now_, w.a.xyz), b = swung(s, now_, w.b.xyz), from = placed(s, w.a.xyz) + a, way = placed(s, w.b.xyz) + b - from;
        float k = saturate(dot(x - from, way) / dot(way, way));
        off0 = lerp(a, b, k); went_ = off0 - lerp(swung(s, before, w.a.xyz), swung(s, before, w.b.xyz), k);
    }
    x -= off0;
    uint moved = went(went_);
    float3 q = unturned(s.cs, x - s.foot) / s.scale, l = unturned(s.cs, L), v = unturned(s.cs, -d);
    float u = q.y / s.tall, sun = min(own_sun(q, l, s.tall, s.kind) * others_sun(u, s.dense, L.y, s.kind) * seen_lit(-dot(d, L), s.dense), 1.0);
    bool low_ = s.pine >= 8u; // grows under the trees: they alone stand between it and the sky
    float high_ = q.y * s.scale / 15.0; // in the wood
    if (low_) sun = min(floor_sun(s.dense, L.y) * seen_lit(-dot(d, L), s.dense), 1.0);
    float2 through = sun_through(x, px, false, low_, form == 2u);
    sun = lerp(sun, through.x, through.y);
    if (form == 0u) {
        Twig w = twigs[uint(forest.pines[s.pine].y) + (seen.x & 2047u)];
        float3 across = cross(w.face.xyz, w.along.xyz), r = q - w.at.xyz;
        float4 k = needles_at(float2(dot(r, w.along.xyz), dot(r, across)) / twig_grown((seen.x >> 11) & 0x1ffffu), uint(w.along.w), px);
        float3 way = normalize(w.along.xyz * k.x + across * k.y + w.face.xyz * k.z + w.along.xyz * 1e-3);
        float3 lp = l - way * dot(l, way), vp = v - way * dot(v, way);
        float sl = length(lp), c = dot(lp, vp) / max(sl * length(vp), 1e-4);
        float3 tint = tint_of(s.tint) + float3(0.22, 0.15, 0.1) * w.at.w;
        if (s.kind == 2u && s.tint < 2u) tint *= float3(2.0, 0.62, 0.7); // half the ferns: last year's, brown
        float open = lerp(frac(w.face.w), floor(w.face.w) / 1000.0, s.dense);
        if (low_) open = frac(w.face.w) * floor_sky(s.dense);
        float3 back = (K.needles.rgb + K.through.rgb) * tint * wood_back(open, high_, s.dense, L.y);
        if (leaves) {
            float3 f = w.along.xyz * k.x + across * k.y + w.face.xyz * k.z;
            float one = saturate(length(f) * 1.3 - 0.3);
            if (dot(f, v) < 0.0) f = -f;
            float gloss = leaf_gloss(f, v, l);
            f = normalize(f + 1e-4);
            float2 a = leaf_lit(f, one, l, dot(l, v));
            lit.a = (K.needles.rgb + 0.6 * K.through.rgb) * tint * open; // (it lets the sky through too)
            lit.b = ((K.needles.rgb * a.x + K.through.rgb * a.y) * tint + gloss) * (sun * 0.31830989) + back;
            n = turned(s, normalize(lerp(v, f, one)));
            return lit_pack(lit, moved | (px < 0.4 * K.through.w ? 1u : 0u)); // (leaves this large hide what is behind, as a trunk does: the upscaler had kept them where they had been)
        }
        lit.a = K.needles.rgb * tint * open;
        lit.b = (K.needles.rgb * round_lit(c) + K.through.rgb * round_lit(-c)) * tint * (sun * sl * 0.31830989) + back;
        n = turned(s, normalize(vp + 1e-4));
        return lit_pack(lit, moved);
    }
    Limb w = limbs[uint(forest.pines[s.pine].z) + (seen.x & 2047u)];
    float3 along = w.b.xyz - w.a.xyz;
    float at = saturate(dot(q - w.a.xyz, along) / dot(along, along)), r = lerp(w.a.w, w.b.w, at);
    float3 off_ = (q - w.a.xyz - along * at) / max(r, 1e-4), side = normalize(cross(normalize(along), -v)), front = normalize(cross(side, along));
    if (dot(front, -v) > 0.0) front = -front;
    float k = clamp(dot(off_, side), -1.0, 1.0);
    float3 m = normalize(side * k + front * sqrt(1.0 - k * k));
    // bark: grey plates running up at the foot, thin and orange higher
    float round_ = atan2(m.z, m.x), h = q.y, high = smoothstep(0.22, 0.5, u);
    float3 bark = lerp(K.bark_low.rgb, K.bark_high.rgb, high);
    if (leaves) { // a birch: white, with short dark lines across; black and torn at its foot; its thin branches brown
        float own = 17.0 * float(s.own & 255u), low = 1.0 - smoothstep(0.25, 2.2, h + 0.8 * slow(float2(round_ * 1.9 + own, h * 1.1)));
        float line_ = smoothstep(0.40, 0.56, slow(float2(round_ * r * 9.0 + own, h * 46.0))) * 0.75, scar = smoothstep(0.60, 0.72, slow(float2(round_ * r * 6.0 + own + 9.0, h * 5.0)));
        float torn = smoothstep(-0.3, 0.2, slow(float2(round_ * r * 26.0 + own, h * 5.0)));
        float3 skin = K.bark_high.rgb * (0.96 + 0.1 * slow(float2(round_ * 2.0 + own, h * 1.7)));
        skin = lerp(skin, K.bark_low.rgb, max(lerp(0.1, line_, saturate(1.5 - px / 0.012)), scar));
        skin = lerp(skin, K.bark_low.rgb * lerp(0.5, 1.1, torn), saturate(low * 1.2 - 0.35 * torn));
        bark = lerp(float3(0.085, 0.052, 0.036), skin, smoothstep(0.02, 0.05, r));
    } else if (r > 0.03) {
        float detail = saturate(1.5 - px / 0.02), own = 60.0 * float(s.own & 255u);
        float ridge = 0.5 + 0.5 * (slow(float2(round_ * r * 38.0 + own, h * 7.0)) * 0.65 + slow(float2(round_ * r * 80.0, h * 16.0)) * 0.35);
        bark *= lerp(0.92, lerp(0.45, 1.25, smoothstep(0.25, 0.6, ridge)), detail * (1.0 - 0.6 * high));
    } else bark = lerp(K.bark_low.rgb * 0.8, bark * 0.8, 0.5);
    if (s.kind == 0u) bark = in_crown(bark, K.bark_low.rgb, u, begins_of(s.pine));
    if (s.kind == 8u && r > 0.04) bark = lerp(bark, forest.moss.rgb, 0.8 * smoothstep(0.1, 0.7, m.y + 0.5 * slow(float2(q.x * 3.0 + float(s.own & 255u), q.z * 3.0)))); // moss on a fallen trunk
    float open = by_height(forest.kinds[s.kind].alone, u) * (low_ ? floor_sky(s.dense) : others_sky(u, s.dense, s.kind));
    lit.a = bark * open;
    lit.b = bark * (sun * saturate(dot(m, l)) * 0.31830989 + wood_back(open, high_, s.dense, L.y));
    n = turned(s, m);
    return lit_pack(lit, moved | (form == 2u ? 1u : 0u));
}
static const float ACROSS_IT = 0.35; // (as much as crowns differ in their own pictures; all of it: hard dark zigzags, the user, 2026-12-28)
static const float MOSS_FROM = 1.3, MOSS_TO = 4.5, MOSS_IT = 0.75; // m a pixel: a crown is 5 m wide; how much of it (twigs let light by: as strong as in the drawn trees before it)
static const float DIPS = 0.25; // (the ring two on stands for its highest: so much over the mean)
float3 wood_up(float2 at) { // which way a closed wood's top faces: smooth, the crowns don't follow each bump below them (a third to a half of land_normal's reads)
    float far_ = plan(at);
    int ring = max(ring_of(far_), COARSE);
    float w = share_of(ring, far_);
    float2 rise = ring_spline(ring, at).xy;
    if (w > 0.0) rise = lerp(rise, ring_spline(ring + 1, at).xy, w);
    return normalize(float3(-rise.x, 1.0, -rise.y));
}
uint4 forest_ground(float3 o, float3 d, float t, out float3 up) { // up: the ground's normal there
    float2 at = (o + d * t).xz;
    float4 h = canopy_at(at);
    float w = h.y <= 0.0 ? 0.0 : change(d * t, h.y) * smoothstep(0.0, 0.125, h.y), sea = h.y <= 0.0 ? 0.0 : sea_at(d * t, h.y, h.w), wall = saturate(4.0 * forest.sea.y - 2.0) * saturate(4.0 * sea), all_layer = max(max(w, sea), forest.blown.z * saturate(4.0 * sea)); // wall: from within the wood; seen from low down no ground shows where it rises
    up = w >= 1.0 ? wood_up(at) : land_normal(at);
    Lit lit;
    lit.a = 0.0; lit.b = 0.0;
    if (all_layer > 0.0) {
        float2 l = normalize(p.sun.xz + 1e-5), f = normalize(d.xz + 1e-5);
        float down = saturate(-dot(d, up));
        float3 q = float3(sqrt(down), acos(clamp(dot(f, l), -1.0, 1.0)) / 3.14159265, clamp(h.y * 8.0 - 0.5, 0.5, 7.5) / 16.0);
        float kinds = 1.0 + forest.frame.y;
        q.z /= kinds;
        float4 all_ = mean.SampleLevel(q, 0.0);
        float4 sun_ = mean.SampleLevel(q + float3(0, 0, 0.5 / kinds), 0.0);
        lit.b = sun_.rgb;
        if (h.z > 0.004) { // so many of the second kind (its mean from a wood of its own)
            all_ = lerp(all_, mean.SampleLevel(q + float3(0, 0, 0.5), 0.0), h.z);
            lit.b = lerp(lit.b, mean.SampleLevel(q + float3(0, 0, 0.75), 0.0).rgb, h.z);
        }
        lit.a = all_.rgb;
        // while its points tell one tree from the next, by their height over the mean of the ring two on: seen across, tops brighter and dips
        // darker; from above, the floor in the dips and crowns on the tops (on the whole: nothing)
        int ring = max(ring_of(plan(at)), LAYER_FIRST);
        float s = cell_of(ring) * (1.0 + share_of(ring, plan(at))), bumps = (1.0 - smoothstep(2.0, 8.0, s)) * (1.0 - w);
        if (bumps > 0.0 && ring + 2 < RINGS) {
            float rel = clamp((h.x - ring_canopy(ring + 2, at).x) / 5.0, -0.8, 0.8), above = smoothstep(0.1, 0.4, down), k = 1.0 + bumps * rel * ACROSS_IT * (1.0 - above);
            float c = clamp(all_.w, 0.05, 1.0), crowns = clamp(c + bumps * above * (rel + DIPS) * 1.2 * min(c, 1.0 - c), 0.0, 1.0), part_ = (crowns - c) / c; // (from crowns and floor to more of either: the crowns' own light from the mean and the floor's)
            float3 fa = floor_color() * floor_sky(h.y), fb = floor_color() * (0.31830989 * p.sun.y * floor_sun(h.y, p.sun.y) * seen_lit(-dot(d, p.sun.xyz), h.y));
            lit.a = max(lit.a + (lit.a - fa) * part_, 0.0) * k; lit.b = max(lit.b + (lit.b - fb) * part_, 0.0) * k;
        }
        float as_trees = lerp(0.8, 0.97, smoothstep(0.05, 0.3, down)); // (measured: the same stretch drawn as trees and as the layer, 2026-12-29: the layer 5 to 20 % brighter, most seen across: a line where the crowns end)
        lit.a *= as_trees; lit.b *= as_trees;
        lit.b *= hill_lit(up, p.sun.xyz, t);
        float px = 2.0 * t / (p.forward.w * p.size_time.y), tell = w * (1.0 - smoothstep(MOSS_FROM, MOSS_TO, px)); // crowns ever smaller in the picture: into the mean
        if (tell > 0.0) {
            float2 rise = -up.xz / up.y; // (the ground levelled, the trees upright)
            float3 way = normalize(float3(d.x, min(d.y - dot(rise, d.xz), -0.02), d.z));
            float m = moss(float3(at.x, h.x, at.y), way, p.sun.xyz, h.y) / max(sun_.w, 0.02) - 1.0;
            lit.b *= 1.0 + MOSS_IT * tell * m; lit.a *= 1.0 + 0.6 * MOSS_IT * tell * m;
        }
    }
    if (w >= 1.0) return lit_pack(lit, 0xffff00ffu | uint(saturate(h.y) * 255.0 + 0.5) << 8); // (the layer alone: no floor is seen)
    float2 through = sun_through(under_wind(o + d * t, 2.0 * t / (p.forward.w * p.size_time.y)), 2.0 * t / (p.forward.w * p.size_time.y), true);
    if (sea > w) { // between the tops: crowns too, deeper in, in the shadow of those beside them
        float k = 1.0 - w;
        lit.a *= lerp(1.0, 0.5, k); lit.b *= lerp(1.0, 0.55 * lerp(0.5, through.x, through.y), k);
    }
    if (wall > w) { // thickets, one behind the other, darker between
        float3 at3 = o + d * t;
        float2 a = float2(0.8 * at3.x + 0.6 * at3.z, at3.y), b = float2(0.8 * at3.z - 0.6 * at3.x, at3.y); // (by where they stand, not by who looks: they keep still)
        float leaf = (slow(a * float2(0.5, 0.25)) + slow(b * float2(0.5, 0.25) + 11.7)) * 0.3 + (slow(a * float2(1.7, 0.7) + 7.3) + slow(b * float2(1.7, 0.7) + 3.1)) * 0.3;
        lit.a *= lerp(1.0, saturate(0.9 + 1.5 * leaf), wall); lit.b *= lerp(1.0, clamp(0.9 + 2.2 * leaf, 0.1, 2.2), wall);
    }
    float over = h.y;
    if (through.y < 1.0 && p.sun.y > 0.12) over = max(over, canopy_at(at + p.sun.xz / p.sun.y * 9.0).y); // (the wood beside a field: the way to the sun, half a tree up)
    float sun = lerp(min(floor_sun(over, p.sun.y) * seen_lit(-dot(d, p.sun.xyz), saturate(h.y)), 1.0), through.x, through.y);
    if (h.y > 0.0) sun = min(sun + 0.13 * (1.0 - floor_sky(h.y)) * floor_sun(h.y, p.sun.y), 1.0); // (wood_back, for the floor)
    return lit_pack(lit, uint(saturate(all_layer) * 255.0 + 0.5) | uint(saturate(h.y) * 255.0 + 0.5) << 8 | uint(sun * 255.0 + 0.5) << 16 | uint(floor_sky(h.y) * 255.0 + 0.5) << 24);
}
