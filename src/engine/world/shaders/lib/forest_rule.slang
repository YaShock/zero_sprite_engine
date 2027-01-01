// Where each tree of a forest stands (FOREST.md, 4.2): the same answer from everyone who asks, on the card and off it (the terrain
// test; the engine: ../forest/forest.slang)
static const float STEP = 4.0; // m: a place's side (5 until 2026-12-28: each tree by itself, "a planted wood"; the user's taiga video: crowns touch)
uint2 mix2(uint2 v) { // pcg2d
    v = v * 1664525u + 1013904223u;
    v.x += v.y * 1664525u; v.y += v.x * 1664525u;
    v ^= v >> 16u;
    v.x += v.y * 1664525u; v.y += v.x * 1664525u;
    return v ^ (v >> 16u);
}
float part(uint h) { return float(h >> 8) / 16777216.0; }
float slow(float2 x) { // smooth noise, -1 .. 1
    int2 c = int2(floor(x));
    float2 f = x - float2(c), u = f * f * (3.0 - 2.0 * f);
    float4 v = float4(part(mix2(uint2(c)).x), part(mix2(uint2(c + int2(1, 0))).x), part(mix2(uint2(c + int2(0, 1))).x), part(mix2(uint2(c + 1)).x));
    return lerp(lerp(v.x, v.y, u.x), lerp(v.z, v.w, u.x), u.y) * 2.0 - 1.0;
}
// The tree of a place (world numbers)
struct Tree { float2 at; float tall, rank, leaves; uint tint, turn; }; // at: world; rank: stands where the forest is denser than that; leaves: its turn to go
Tree tree_of(int2 c) {
    uint2 h = mix2(uint2(c) + 77u), k = mix2(h ^ 0x9e3779b9u);
    Tree t;
    t.at = (float2(c) + 0.5 + 0.8 * (float2(part(h.x), part(h.y)) - 0.5)) * STEP;
    t.tall = 9.0 + 6.0 * part(k.x);
    t.rank = part(k.y);
    uint2 m = mix2(k + 5u);
    t.leaves = part(m.x);
    t.tint = (m.y >> 9) & 7u;
    t.turn = (m.y >> 20) & 15u;
    return t;
}
// Patches of rarer wood (the user's taiga video, 2026-12-29; "more irregular in all these aspects ... rarer wood patches"): by noise bent by noise, so no two are
// alike in size, outline or thinness; some stretches have many, others none; a few trees stand in the thinnest too
float thinned(float2 w) {
    float2 q = w + 26.0 * float2(slow(w / 61.0 + 3.1), slow(w / 61.0 + 47.7));
    float n = slow(q / 88.0 + 71.3) + 0.55 * slow(q / 33.0 + 19.9) + 0.25 * slow(w / 13.0 + 5.7), from = 0.46 - 0.4 * slow(w / 430.0 + 8.8);
    return 1.0 - 0.85 * smoothstep(from, from + 0.5, n);
}
// How dense the forest is, by the pattern alone
float pattern(float2 w) {
    float n = slow(w / 700.0) + 0.35 * slow(w / 110.0 + 31.7);
    return smoothstep(-0.9, -0.5, n) * thinned(w) * lerp(0.88, 1.0, smoothstep(-0.7, -0.2, slow(w / 40.0 + 11.3)));
}
