// Far objects as the engine's own pictures of them (scene/pictures.odin, world/pictures.odin; COST_FOLLOWS_SIZE.md): a pixel's
// ray is followed through the depths of the picture taken from nearest its own direction. The includer defines PICTURE_AT, the first
// binding, and PICTURE_COLOUR to read what a square shows.
[[vk::binding(PICTURE_AT, 0)]] Buffer<uint4> pic_list;       // 4 a far object
[[vk::binding(PICTURE_AT + 1, 0)]] Buffer<float4> pic_views; // 4 a picture (Picture.views)
[[vk::binding(PICTURE_AT + 2, 0)]] Buffer<float> pic_depths;
[[vk::binding(PICTURE_AT + 3, 0)]] Buffer<uint> pic_tiles; // per 8 x 8 squares where they are in the two (world/pictures.odin's picture_store)
#ifdef PICTURE_COLOUR
[[vk::binding(PICTURE_AT + 4, 0)]] Buffer<uint2> pic_squares;
#endif

static const uint PIC_SEEN = 0x10000u; // in the ids' x: a far object's number in pic_list; y then its distance
static const uint PIC_TILES = 21760u; // a kind's
static const uint PIC_LEVEL[4] = { 0u, 16384u, 20480u, 21504u };
static const float PIC_BAND = 0.15; // how near two directions must be to be blended

// A picture's first tile, and where its square q is
uint pic_first(uint kind, uint k, uint level) { uint across = 16u >> level; return PIC_TILES * kind + PIC_LEVEL[level] + k * across * across; }
uint pic_square(uint first, uint level, uint2 q) {
    return 64u * pic_tiles[first + (q.y >> 3) * (16u >> level) + (q.x >> 3)] + ((q.y & 7u) << 3) + (q.x & 7u);
}

struct Far {
    uint instance, kind, level, material;
    uint3 k;   // the three pictures round the eye's direction, the nearest first
    float3 w;  // how much of each
    float share; // of the pixels that show it (its shapes the rest: raster/fade.slang)
    float fade; // from this level's squares to the next coarser
    float3 lo, hi;
};
Far far_read(uint i) {
    uint4 a = pic_list[4u * i];
    Far f;
    f.instance = a.x; f.kind = a.y & 0xffu; f.level = (a.y >> 8) & 0xffu; f.material = a.y >> 16;
    f.k = uint3(a.z & 0xffu, (a.z >> 8) & 0xffu, (a.z >> 16) & 0xffu);
    f.fade = asfloat(a.w);
    float4 w = asfloat(pic_list[4u * i + 1u]);
    f.w = w.xyz; f.share = w.w;
    f.lo = asfloat(pic_list[4u * i + 2u].xyz); f.hi = asfloat(pic_list[4u * i + 3u].xyz);
    return f;
}

struct View { float3 d; float step; float3 u; float cu; float3 v; float cv; float low, high; };
View view_read(uint kind, uint k) {
    uint b = 4u * (64u * kind + k);
    float4 a = pic_views[b], r = pic_views[b + 1u], s = pic_views[b + 2u], h = pic_views[b + 3u];
    View o; o.d = a.xyz; o.step = a.w; o.u = r.xyz; o.cu = r.w; o.v = s.xyz; o.cv = s.w; o.low = h.x; o.high = h.y;
    return o;
}

static const uint PIC_SKY = 0u, PIC_HIDDEN = 1u, PIC_MET = 2u; // hidden: it went behind something this picture was taken over: it can't tell

// The ray o + d t (the object's own frame) through picture k
uint picture_ray(uint kind, uint k, uint level, float3 o, float3 d, out float t) {
    View V = view_read(kind, k);
    uint side = 128u >> level, first = pic_first(kind, k, level);
    float st = V.step * float(1u << level), down = max(-dot(d, V.d), 0.05), from = dot(o, V.d);
    // where it is in the picture at the height h: a + b (from - h)
    float2 a = float2(dot(o, V.u) - V.cu, dot(o, V.v) - V.cv) / st, b = float2(dot(d, V.u), dot(d, V.v)) / (down * st);
    float top = V.high + 0.01, range = V.high - V.low + 0.02;
    float2 away = abs(b) * range;
    uint n = uint(clamp(ceil(max(away.x, away.y)), 1.0, 40.0)); // a square a step
    float gap = range / float(n), scale = (V.high - V.low) * 65535.0 / 65534.0, base = V.low - scale / 65535.0;
    uint state = PIC_SKY;
    bool above = true;
    t = 0.0;
    for (uint i = 0u; i <= n; i++) {
        float h = top - gap * float(i);
        float2 q = a + b * (from - h);
        bool under = false;
        float s = 0.0;
        if (all(q >= 0.0) && all(q < float(side))) {
            s = pic_depths[pic_square(first, level, uint2(q))];
            s = s > 0.0 ? base + scale * s : -1e30;
            under = s >= h;
        }
        if (under && above) {
            float hi = i > 0u ? h + gap : h, lo = h; // over it at hi, under it at lo
            for (uint j = 0u; j < 4u && i > 0u; j++) {
                float m = 0.5 * (hi + lo);
                float2 p = a + b * (from - m);
                float z = -1e30;
                if (all(p >= 0.0) && all(p < float(side))) { z = pic_depths[pic_square(first, level, uint2(p))]; z = z > 0.0 ? base + scale * z : -1e30; }
                if (z >= m) { lo = m; s = z; } else hi = m;
            }
            if (s - hi <= 0.3 + 0.5 * st) { t = (from - clamp(s, lo, hi)) / down; return PIC_MET; }
            state = PIC_HIDDEN; // it came out from behind an edge: further on it may meet a surface
        }
        above = !under;
    }
    return state;
}

#ifdef PICTURE_COLOUR
// The sun's share that a square's own small detail lets through (scene/picture_shade.odin); to_sun: the cosine between its facing and the sun
float picture_open(float shade, float to_sun) {
    float c = max(to_sun, 0.02);
    return 1.0 / (1.0 + shade * sqrt(max(1.0 - c * c, 0.0)) / c);
}

// What the far object shows at P (its own frame): blended between the pictures only where they change over
// shade: scene/picture_shade.odin's k
void picture_colour(Far f, float3 P, out float3 albedo, out float rough, out float3 n, out float shade) {
    float3 near_ = max(f.w - f.w.x + PIC_BAND, 0.0), c = 0.0; // (w.x: the most)
    float sum = 0.0;
    n = 0.0; rough = 0.0; shade = 0.0;
    for (uint turn = 0u; turn < 2u && sum <= 0.0; turn++) for (uint i = 0u; i < 3u; i++) {
        float w = turn == 0u ? near_[i] : near_[i] > 0.0 ? 0.0 : f.w[i];
        if (w <= 0.0) continue;
        View V = view_read(f.kind, f.k[i]);
        float h = dot(P, V.d);
        float2 q = float2(dot(P, V.u) - V.cu, dot(P, V.v) - V.cv) / V.step;
        for (uint l = f.level; l <= min(f.level + 1u, 3u); l++) {
            float share = w * (l == f.level ? 1.0 - f.fade : f.fade);
            if (share <= 0.0) continue;
            uint side = 128u >> l, first = pic_first(f.kind, f.k[i], l);
            float2 p = q / float(1u << l) - 0.5, p0 = floor(p), fr = p - p0;
            float near_enough = 0.5 + V.step * float(1u << l);
            for (uint j = 0u; j < 4u; j++) {
                int2 s = int2(p0) + int2(j & 1u, j >> 1);
                if (any(s < 0) || any(s >= int(side))) continue;
                uint2 e = pic_squares[pic_square(first, l, uint2(s))];
                if (e.x == 0u || abs(V.low + (V.high - V.low) * float(e.y & 1023u) / 1023.0 - h) > near_enough) continue; // (another surface, nearer or further)
                float g = share * ((j & 1u) != 0u ? fr.x : 1.0 - fr.x) * ((j >> 1) != 0u ? fr.y : 1.0 - fr.y) * float(e.x >> 28);
                float3 r = float3(e.x & 0xffu, (e.x >> 8) & 0xffu, (e.x >> 16) & 0xffu) / 255.0;
                float2 o = float2((e.y >> 16) & 0xffu, e.y >> 24) / 255.0 * 2.0 - 1.0;
                float3 m = float3(o, 1.0 - abs(o.x) - abs(o.y));
                if (m.z < 0.0) m.xy = oct_wrap(m.xy);
                c += r * r * g; n += normalize(m) * g; rough += float((e.x >> 24) & 15u) / 15.0 * g; shade += float((e.y >> 10) & 63u) * (2.0 / 63.0) * g; sum += g;
            }
        }
    }
    if (sum <= 0.0) { albedo = 0.3; rough = 0.8; n = view_read(f.kind, f.k.x).d; return; } // (none of them knows: a pixel at a far corner)
    albedo = c / sum; rough /= sum; shade /= sum; n = normalize(n + 1e-6);
}
#endif
