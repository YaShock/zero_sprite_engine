// A forest in the engine (FOREST.md, stage 3; src/engine/world/forest.odin): what its programs share. Three ways to draw the same trees, by how
// large they are in the picture: near from the pine's own twigs and branches (src/engine/world/gen/pine.odin), then a picture the engine
// takes of that very pine, then as a raised layer of the land. Where a tree stands: lib/forest_rule.slang.
// The includer has bound FOREST_AT and on: the block, and what of the rest it names (FOREST_TREES, FOREST_PICTURES, FOREST_LAYER).
#include "../lib/forest_rule.slang"
#include "../lib/meadow_tile_first.slang"
#include "../lib/meadow.slang"
#include "../lib/meadow_tile.slang"
struct Kind { // of tree
    float4 needles;   // w: a twig's size (m)
    float4 through;   // w: a needle's width (of leaves: less than theirs)
    float4 bark_low, bark_high; // low.w: how far twigs rise over the trunk's end (share of the tree's height), high.w: how far trunk and branches reach out (m)
    float4 crown;     // the crown as a ball: its middle, half its height (shares of the tree's), its radius (m), what a metre of it takes of light (1/m)
    float4 more;      // x: 1: leaves, not needles, y: how high the lowest twigs are (share of the height), zw: where its twigs' picture lies in their image
    float4 holds[4];  // of each twig picture the part that holds anything: from, to along (0..1), from, to across
    float4 alone[8], among[8]; // the sky seen beside a trunk by height (32 steps), the tree by itself and in a wood
    float4 phase[32]; // a tuft's light by the angle between sun and eye, 0 to 180 degrees: x: off the needles, y: through them
};
struct Bare { float4 at, way; }; // what stands on the ground: its middle, half its sides (m); how it is turned (cosine, sine)
struct Forest_Block {
    float4 litter, moss;
    float4 green;     // what grows under the trees, seen from afar: its colour, w: how much of the floor it covers on the whole (0: nothing grows there)
    float4 low;       // of it: the low and the tall end where they are so many pixels tall; z: m, where about half of the low ones are gone; w: how many texels the twigs' image is high
    Kind kinds[9];    // the trees', then: fern, bilberry, hazel, young trees of both kinds, young fir, dead wood
    float4 steps;     // m: near trees go over into their pictures from x to y, trees into the layer from z to w
    float4 frame;     // x: the pattern's number this frame, y: 1: two kinds of tree, the second in groups among the first, z: clearings, w: the wood's twigs most
    float4 sea;       // the layer under the tops: x: 1: the eye is over the trees, y: how high it lies (share of the layer's height), it begins from z to w (m)
    float4 pines[24]; // (from the 8th on: what grows under them) height, first twig, first limb, of these its trunk's
    float4 has[24];   // twigs, limbs, z: its kind, w: a tree's: where its crown begins (share of its height) + how far out it reaches (whole hundredths of its kind's furthest); of what lies on the ground: how far aside it reaches (m)
    float4 clear[128]; // no trees: x, z, within so far; as dense as elsewhere from so far on
    float4 shade[5];   // the shade's levels: where each begins (m), how wide a texel is, the height its heights are counted from
    float4 shaded;     // xy: how far the sun's way leads aside for a metre up, z: its height's sine, w: 0: no shade
    float4 wind;       // xy: where it blows, z: how far a tree's top leans in a gust (m; 0: no wind), w: how far a branch rocks, a metre out (m)
    float4 blown;      // x: the time, y: the last frame's (s), z: 1: the eye is low, 0: over the trees, w: under the eye trees are drawn from their twigs as far round as so many times its height over them
    Meadow grass;      // on open ground (blade.y 0: none)
    Bare bare[64];     // no blades in these, the nearest to the eye
    float4 bare_n;     // x: how many, yz: the middle of a town's paving, w: half its side (m; 0: none)
};
[[vk::binding(FOREST_AT, 0)]] ConstantBuffer<Forest_Block> forest;
static const float TURN = 6.2831853, HIGHEST = 20.0; // m: what 16 bits of height reach
static const uint TREE = 0x40000000u;  // in the ids' x: and then 28: 0 twig, 1 branch, 2 trunk (tree << 11 | piece), 3 a picture (tree)
static const uint TREE_OBJECT = 16383u; // the object number of all of them in vis: the last, whose motion is none
bool is_tree(uint x) { return (x & 0xc0000000u) == TREE; }
static const uint BLADE = 0x08000000u;   // with TREE and form 0: a blade of grass, what lib/meadow.slang says of it in the 27 bits below, its species in the distance's lowest two
bool is_blade(uint x) { return (x & 0xf8000000u) == (TREE | BLADE); }
float meadow(float dense) { return 1.0 - smoothstep(0.3, 0.65, dense); } // how much grass grows under a wood so dense
// ---------------------------------------------------------------- a tree in the lists: its foot; its place's numbers and how it is drawn
struct Stand { float3 foot; float scale, tall, dense, keep; float2 cs; uint pine, kind, tint, own; bool rest, sunk; }; // own: a number of its own, the same in every frame (its slot in the list is another each frame); rest: those pixels that the near tree leaves; sunk: the layer lies over its lower part
// The second kind's share of the trees about a place: in groups, and most of them at the forest's edges and round its clearings (birches: they want light). deep: how far
// inside the wood, 0: at its edge, 1: 45 m or more from any (land_ask.slang's deep_at)
float second_share(float2 w, float deep, float even = 0.0) { // even: 1: the groups' mean (points too far apart to tell one from the next: far hills showed them as large patches, a camouflage)
    if (forest.frame.y == 0.0) return 0.0;
    return min(0.17 + 0.2 * lerp(smoothstep(-0.1, 0.6, slow(w / 60.0 + 53.0)), 0.31, even) + 0.3 * (1.0 - deep), 0.5);
}
static const uint FIR = 6u; // two of the eight are young firs, where there are any
bool firs() { return forest.has[FIR].z == 7.0; }
// How many of the places for young firs hold one: they fill the room between the trunks, with room to walk between, and close the view at 15 to 25 m
float thicket(float2 w, float dense) { return smoothstep(0.03, 0.4, dense) * lerp(0.07, 0.5, smoothstep(-0.4, 0.3, slow(w / 13.0 + 17.7))); }
uint which_tree(int2 c, Tree t, float deep) { // of the eight: with two kinds four each
    if (forest.frame.y == 0.0) return t.tint & 7u;
    return part(mix2(uint2(c) + 991u).x) < second_share(t.at, deep) ? 4u | (t.tint & (firs() ? 1u : 3u)) : t.tint & 3u;
}
uint place_pack(int2 c, Tree t, uint which) { // a place of the map: bit 31: a tree stands
    uint2 j = uint2(saturate((t.at / STEP - float2(c) - 0.1) / 0.8) * 255.0 + 0.5);
    return 1u << 31 | j.x | j.y << 8 | uint((t.tall - 9.0) / 6.0 * 63.0 + 0.5) << 16 | t.turn << 22 | which << 26 | (t.leaves > 0.5 ? 1u : 0u) << 29;
}
float2 place_at(int2 c, uint v) { return (float2(c) + 0.1 + 0.8 / 255.0 * float2(v & 255u, (v >> 8) & 255u)) * STEP; }
uint stand_pack(uint v, float keep, bool rest, float dense, bool sunk = false) { return ((v >> 16) & 0x3fffu) | uint(keep * 255.0 + 0.5) << 14 | (rest ? 1u << 22 : 0u) | uint(dense * 127.0 + 0.5) << 23 | (sunk ? 1u << 30 : 0u); }
Stand stand_of(uint4 e) {
    Stand t;
    t.foot = asfloat(e.xyz);
    bool low_ = (e.w >> 31) != 0u; // grows under the trees
    t.scale = low_ ? 0.75 + 0.45 / 63.0 * float(e.w & 63u) : 0.6 + 0.52 * sqrt(float(e.w & 63u) / 63.0); // (most are tall; the low ones fill the room between)
    sincos(float((e.w >> 6) & 15u) / 16.0 * TURN, t.cs.y, t.cs.x);
    t.pine = low_ ? 8u + ((e.w >> 10) & 15u) : (e.w >> 10) & 7u;
    t.kind = uint(forest.has[t.pine].z);
    t.tint = (e.w ^ (e.w >> 6)) & 3u;
    t.own = e.w & 0x3fffu;
    t.keep = float((e.w >> 14) & 255u) / 255.0;
    t.rest = (e.w & (1u << 22)) != 0u;
    t.sunk = (e.w & (1u << 30)) != 0u;
    t.dense = float((e.w >> 23) & 127u) / 127.0;
    t.tall = forest.pines[t.pine].x;
    return t;
}
// What grows under the trees (forest_low.slang): a place of its map: bit 31: a plant stands
static const float LOW_STEP = 0.8; // m
static const uint MOST_TALL = 4096u, MOST_LOW = 16384u, FIRST_TALL = 4096u, FIRST_LOW = 8192u; // in the list of near trees, after those (forest.odin's)
// and after those the trees under a high eye, further off than the near ones: every other twig, that much larger, and no branches (thinner than a third of a pixel there)
static const uint MOST_THIN = 4096u, FIRST_THIN = 24576u;
float twig_grown(uint i) { return i >= FIRST_THIN ? 1.4142136 : 1.0; }
uint low_model(uint v) { return (v >> 22) & 15u; }
float2 low_at(int2 c, uint v) { return (float2(c) + float2(v & 63u, (v >> 6) & 63u) / 63.0) * LOW_STEP; }
uint low_stand(uint v, float keep, float dense) { return ((v >> 12) & 0x3ffu) | low_model(v) << 10 | uint(keep * 255.0 + 0.5) << 14 | uint(dense * 127.0 + 0.5) << 23 | 1u << 31; }
float2 patches(float2 w, float dense) { // how thick ferns and bilberries stand there
    return smoothstep(float2(0.04, -0.16), float2(0.4, 0.2), float2(slow(w / 7.0 + 21.3), slow(w / 9.0 + 83.7)) * float2(0.75, 0.7) + float2(slow(w / 2.1 + 5.9), slow(w / 2.4 + 47.1)) * float2(0.25, 0.3)) * smoothstep(float2(0.05, 0.2), float2(0.3, 0.6), float2(dense, dense));
}
float3 turned(Stand t, float3 v) { return float3(v.x * t.cs.x - v.z * t.cs.y, v.y, v.x * t.cs.y + v.z * t.cs.x); }
float3 unturned(float2 cs, float3 v) { return float3(v.x * cs.x + v.z * cs.y, v.y, v.z * cs.x - v.x * cs.y); }
float3 placed(Stand t, float3 v) { return t.foot + t.scale * turned(t, v); }
float2 own_grain(uint k) { return float2(k * 73u % 251u, k * 151u % 241u); } // added to the pixel: with one number for all that lies there, two half covers would still be a half
float grain(float2 px) { return frac(52.9829189 * frac(dot(px + 5.588238 * forest.frame.x, float2(0.06711056, 0.00583715)))); }

// ---------------------------------------------------------------- wind (stage 5): one for all trees, from where a tree stands and the time alone, so that
// whoever draws, lights or follows a tree finds it leaning alike. Gusts pass over the wood; in them a tree swings at its own moment
struct Blow { float2 lean; float rock, turn; }; // its top's way aside (m), its branches' up and down, where in that they are
Blow blow_at(float2 foot, float own, float time) {
    Blow b;
    b.lean = 0.0; b.rock = 0.0; b.turn = 0.0;
    if (forest.wind.z == 0.0) return b;
    float2 to = forest.wind.xy, side = float2(-to.y, to.x);
    float along = dot(foot, to), gust = 0.55 + 0.3 * sin(0.07 * along - 0.5 * time) + 0.15 * sin(0.12 * dot(foot, side) + 0.04 * along - 0.83 * time), a = own * TURN;
    b.lean = forest.wind.z * gust * (to * (0.6 + 0.4 * sin(1.7 * time + a)) + side * (0.35 * sin(1.37 * time + 2.3 * a)));
    b.rock = forest.wind.w * gust;
    b.turn = 3.1 * time + 2.0 * a;
    return b;
}
Blow blow_of(Stand t, float time) { return blow_at(t.foot.xz, float((t.own * 45u + 7u) & 255u) / 255.0, time); }
float3 swung(Stand t, Blow b, float3 v) { // how far a spot of it is from where it grew (the pine's metres)
    float u = v.y / t.tall;
    if (t.pine >= 8u) { b.lean *= 0.25 * t.tall; b.rock *= 3.0; }
    return float3(b.lean.x, 0.0, b.lean.y) * (u * u) + float3(0, b.rock * dot(v.xz, v.xz) * sin(b.turn + 1.1 * v.y + 0.6 * v.x), 0);
}
// A picture leans by its height in it, uv.y (0: the top), straight from its top to `low`, where the crown's square ends, and from there to its foot
float leaning(float y, float low) { float k = (1.0 - low) * (1.0 - low); return y < low ? lerp(1.0, k, y / low) : k * (1.0 - y) / max(1.0 - low, 0.01); }

// ---------------------------------------------------------------- the change from trees to layer

float change(float3 v, float dense) { // v: from the eye. 0: trees, 1: the layer alone; at a forest's edge trees stay twice as long
    float k = lerp(2.0, 1.0, smoothstep(0.25, 0.6, dense));
    return saturate((length(v) - k * forest.steps.z) / (k * max(forest.steps.w - forest.steps.z, 1.0)));
}
// How many of the trees are still drawn: they go as the layer comes, the tallest last, and in it the moss has a crown at each one's place. Beyond LAST the maps end
static const float LAST = 1980.0;
float still(float3 v, float dense) { float w = change(v, dense); return (1.0 - w * w) * smoothstep(LAST, 0.8 * LAST, length(v)); }
// What the land's form does to a wood's light: a slope towards the sun shows more of the lit crowns, one away from it their shaded sides (the mean light, forest_mean.slang, is
// a level wood's); the same for trees and for the layer; not close by. far_: m
float hill_lit(float3 up, float3 L, float far_) { return lerp(1.0, clamp(lerp(1.0, dot(up, L) / max(L.y, 0.15), 0.8), 0.35, 1.7), smoothstep(300.0, 800.0, far_)); }
// How far the layer has come up under the tops. From above: 20 m behind the forest's edge; from low down only deep inside, where the trees before it have closed the view
// (at 20 m it was a dark wall behind the first trees: the user, 2026-12-29, twice)
float sea_at(float3 v, float dense, float deep) { return forest.sea.x * smoothstep(forest.sea.z, forest.sea.w, length(v)) * lerp(smoothstep(0.6, 0.78, dense), smoothstep(0.55, 0.95, deep), forest.blown.z); }
float stays(float leaves, float w) { return saturate((1.25 * (1.0 - w) - leaves) / 0.25); } // a tree's share still drawn

// ---------------------------------------------------------------- light

float by_height(float4 t[8], float u) {
    float q = clamp(u * 32.0 - 0.5, 0.0, 30.999);
    int i = int(q), j = i + 1;
    return lerp(t[i / 4][i % 4], t[j / 4][j % 4], q - float(i));
}
float others_sky(float u, float dense, uint k) { return lerp(1.0, by_height(forest.kinds[k].among, u) / max(by_height(forest.kinds[k].alone, u), 0.05), dense); } // what the trees round it leave of the sky
// The sun's share that comes down to height u (of a tree's) between them; longer ways for a lower sun. The numbers here, in floor_sun and in
// crown.w (forest.odin) from the true shadows of the wood that was approved (demos/wood, sun 40 degrees up: needles 0.51 to 0.61, floor 0.39)
float others_sun(float u, float dense, float up, uint k) { return pow(others_sky(u, 1.0, k), dense * 0.21 / max(up, 0.08)); }
// and through the tree's own crown, from q (in the pine's metres) towards L (turned with it)
float own_sun(float3 q, float3 L, float tall, uint k) {
    float4 crown = forest.kinds[k].crown;
    float3 r = float3(crown.z, crown.y * tall, crown.z), a = (q - float3(0, crown.x * tall, 0)) / r, l = L / r;
    float ll = dot(l, l), al = dot(a, l), root = al * al - ll * (dot(a, a) - 1.0);
    if (root <= 0.0) return 1.0;
    root = sqrt(root);
    return exp(-crown.w * (max((root - al) / ll, 0.0) - max((-root - al) / ll, 0.0)));
}
float floor_sky(float dense) { return lerp(1.0, by_height(forest.kinds[0].among, 0.0), dense); }
static const float CROWNS_TAKE = 0.7; // of the sun, on the ground, on houses and what grows low: leaves and thin branches let the rest pass or scatter it; trunks take all (the user, 2026-12-28)
float floor_sun(float dense, float up) { return 1.0 - CROWNS_TAKE * (1.0 - pow(by_height(forest.kinds[0].among, 0.0), dense * 0.285 / max(up, 0.08))); }
// Whoever looks the sun's way sees what it lights, whoever looks towards it the shaded sides; c: the cosine between the ways to sun and eye
// (measured against the trees' own shadows, forest.slang's sun_through, from five sides: 0.95 to 1.24)
float seen_lit(float c, float dense) { return 1.0 + dense * (0.3 * smoothstep(-0.3, 1.0, c) - 0.03); }
float3 floor_color() { return lerp(lerp(forest.litter.rgb, forest.moss.rgb, 0.4), forest.green.rgb, forest.green.w); }
float3 floor_here(float2 at, float dense, float far_, float down) { // down: how steeply it is looked at (plants hide more of it from the side); // the floor itself near the eye, where each plant is drawn; as they thin out, their colour in patches, then all over
    float3 bare = lerp(forest.litter.rgb, forest.moss.rgb, far_ > 60.0 ? 0.4 : 0.85 * smoothstep(-0.45, 0.65, 0.6 * slow(at / 2.3 + 9.1) + 0.4 * slow(at / 0.55 + 33.0)));
    float gone = saturate(2.0 * far_ / (1.333 * forest.low.z) - 1.0);
    if (forest.green.w == 0.0 || gone <= 0.0) return bare;
    float all_ = saturate(far_ / forest.low.z - 3.0), cover = 0.6 * smoothstep(0.1, 0.5, dense); // (far off: on the whole)
    if (all_ < 1.0) {
        float2 k = patches(at, dense);
        cover = lerp(0.6 * k.x + 0.75 * k.y, cover, all_);
    }
    return lerp(bare, forest.green.rgb, gone * (1.0 - exp(-0.38 * cover / max(down, 0.05))));
}
float3 tint_of(uint tint) { return 1.0 + float3(0.12, 0.04, 0.0) * (float(tint) / 1.5 - 1.0); }
// A needle, thinner than a pixel: round, matte: the mean over its visible side; c: the cosine between sun and eye about it
float round_lit(float c) { float a = acos(clamp(c, -1.0, 1.0)); return 0.25 * ((3.14159265 - a) * c + sin(a)); }
float2 phase_of(float c, uint k) { // needles every way
    float q = clamp(acos(clamp(c, -1.0, 1.0)) / 3.14159265 * 31.0, 0.0, 30.999);
    int i = int(q);
    return lerp(forest.kinds[k].phase[i].xy, forest.kinds[k].phase[i + 1].xy, q - float(i));
}
float3 in_crown(float3 bark, float3 low_, float u, float begins) { float k = smoothstep(begins, begins + 0.12, u); return lerp(bark, 0.5 * lerp(bark, low_, 0.75), k); } // a pine's trunk and branches among its own needles: so much of the light (orange lines all over the treetops from above: the user's taiga video shows none)
float3 bark_at(float u, uint k) { return lerp(forest.kinds[k].bark_low.rgb, forest.kinds[k].bark_high.rgb, forest.kinds[k].more.x > 0.0 ? smoothstep(0.01, 0.13, u) : smoothstep(0.22, 0.5, u)); }
// A leaf: flat, seen from the side it faces (f, one: how far those in the pixel face one way), lit on that side or shining through from the other;
// g: the cosine between the ways to sun and eye. x: off it, y: through
float2 leaf_lit(float3 f, float one, float3 L, float g) { float c = dot(f, L); return lerp(float2(0.32 + 0.18 * g, 0.32 - 0.18 * g), float2(max(c, 0.0), max(-c, 0.0)), one); }

// Their gloss, by the mean way f of the leaves in the pixel: the less they agree the wider and weaker (Toksvig), so it is the same from twigs and from pictures
float leaf_gloss(float3 f, float3 to_eye, float3 L) {
    float l = min(length(f), 1.0), n = 24.0 * l / (l + 24.0 * (1.0 - l));
    return 0.2 * l * (1.0 + n) / 25.0 * pow(saturate(dot(f, normalize(to_eye + L)) / max(l, 1e-3)), max(n, 0.01)) * step(0.0, dot(f, L));
}

// ---------------------------------------------------------------- the moss: between trees one can tell apart and a hill of one tone, lit crowns with the dark
// between them (the user, 2026-12-29, with a frame of the taiga video: "mostly formed by the average crown green and very dark green shadow patterns"; patches of lighter and
// darker green laid on the ground had smeared: seen across they are streaks, and crowns stand up). The way of a pixel's look is followed into the treetops, each place's own
// tree a pointed crown: the very trees that are drawn nearer by. How much of the sun's light comes back from what it meets; no colours, those are the mean's
static const int MOSS_STEPS = 10;   // places asked at most
float moss(float3 o, float3 d, float3 L, float dense) { // o: y: over the ground; d: down along it (level ground)
    float down = max(-d.y, 0.01), above = lerp(14.5, 17.0, smoothstep(0.04, 0.3, down)); // m over the ground: from there on (seen across, no way through the few tops higher up: many places for nothing)
    o += d * ((o.y - above) / down);
    float2 e = d.xz + float2(abs(d.x) < 1e-5 ? 1e-5 : 0.0, abs(d.z) < 1e-5 ? 1e-5 : 0.0), a = STEP / abs(e);
    int2 c = int2(floor(o.xz / STEP)), way = int2(sign(e));
    float2 next = ((float2(c) + max(float2(way), 0.0)) * STEP - o.xz) / e;
    for (int k = 0; k < MOSS_STEPS; k++) {
        Tree t = tree_of(c);
        if (t.rank < dense) {
            float tall = 15.5 * (0.6 + 0.52 * sqrt((t.tall - 9.0) / 6.0)), wide = 2.7 / (0.62 * tall); // (stand_of's height; its radius a metre down from the top)
            float3 r = o - float3(t.at.x, tall, t.at.y); // a cone, its point at the top
            float w2 = wide * wide, qa = dot(d.xz, d.xz) - w2 * d.y * d.y, qb = dot(r.xz, d.xz) - w2 * r.y * d.y, qc = dot(r.xz, r.xz) - w2 * r.y * r.y, root = qb * qb - qa * qc;
            if (root > 0.0 && qa > 1e-5) {
                float3 x = r + d * ((-qb - sqrt(root)) / qa);
                if (x.y < 0.0 && x.y > -0.62 * tall) {
                    float3 n = normalize(float3(x.x, -w2 * x.y, x.z));
                    float u = saturate((x.y + tall) / 14.0); // how high among the tops: the lower, the less sun gets there
                    return (0.12 + 0.88 * saturate(0.75 * dot(n, L) + 0.25)) * u * u;
                }
            }
        }
        if (next.x < next.y) { next.x += a.x; c.x += way.x; } else { next.y += a.y; c.y += way.y; }
    }
    // none met: between them, at the floor; seen across it may still be among the tops: as they are there on the whole
    float u = saturate((above - down * min(next.x, next.y)) / 14.0);
    return 0.03 + 0.45 * u * u;
}

// ---------------------------------------------------------------- a pine's pictures: 8 pines from 8 sides and 5 heights, each level of half
// the last one's size (forest_picture.slang). r: how much of the texel it covers, g: how near, b: the sky its needles see (the tree by itself),
// a: how much is needles, not bark. A second one beside it: xyz: which way these needles go (the pine's frame; shorter: they differ), w: their
// twigs' colour against the others'
static const int2 CELL = int2(80, 208);
static const int TURNS = 8, UPS = 5, LEVELS = 5, ACROSS = 32;
static const float UP_AT[UPS] = { 0.0, 0.25, 0.6, 1.05, 1.5707963 }; // radians; the last from straight above: there all its sides are one picture, turned
int2 cell_at(uint pine, int turn, int up) { int i = int(pine) * TURNS * UPS + turn * UPS + up; return int2(i % ACROSS, i / ACROSS); }
int2 level_at(int l) { return l == 0 ? int2(0, 0) : int2(ACROSS * CELL.x, 10 * CELL.y - (10 * CELL.y >> (l - 1))); } // (the smaller ones one under another beside the first)
static const float UP_SIN[UPS] = { 0.0, 0.247404, 0.564642, 0.867423, 1.0 }, UP_COS[UPS] = { 1.0, 0.968912, 0.825336, 0.497571, 0.0 };
float3 half_sizes(float tall, float s, float c, uint k) { float r = forest.kinds[k].bark_high.w; return float3(r, (0.5 + forest.kinds[k].bark_low.w) * tall * c + r * s, r * c + 0.5 * tall * s); } // across, up, deep, from so high (sine, cosine)
// Which of its pictures: each tree goes over to the next height and side at another moment, for a short while both (all at the same one: circles
// about the eye that moved with it, the user, 2026-12-28)
struct Sight { float3 v, right, up, size; int pine, turn, next, up_; uint kind; float high, over; float2 e, aside; float tall; }; // v: towards the eye; high, over: the next height's and side's share; e: its height's sine and cosine; aside: how far (radians) those two sides' pictures were taken to a side of the eye
// Where a spot of the crown seen at uv lies in the picture taken from another height and side: c + x uv.x + y uv.y, and up by t saturate(4 uv.y). What
// is seen y higher than the crown's middle is partly higher up and partly further back, as much of each as is likely in a crown (from the side: higher;
// from straight above: further back, and the picture just turns. Without it the crowns below a flying eye turned with it and jerked back: the user,
// 2026-12-29); all of it stands out towards the eye by half the crown's reach (less at its top)
struct Way { float2 c, x, y; float t; };
Way way_to(Sight s, bool next, bool high) {
    int from = s.up_ + int(high);
    float4 crown = forest.kinds[s.kind].crown;
    float reach = forest.kinds[s.kind].bark_high.w, si = UP_SIN[from], ci = UP_COS[from], sa, ca;
    sincos(next ? s.aside.y : s.aside.x, sa, ca);
    float mine = half_sizes(s.tall, s.e.x, s.e.y, s.kind).y, h = half_sizes(s.tall, si, ci, s.kind).y, middle = (crown.x - 0.5) * s.tall;
    float up2 = 0.25 * crown.y * crown.y * s.tall * s.tall, back2 = 0.2 * crown.z * crown.z, sum = up2 * s.e.y * s.e.y + back2 * s.e.x * s.e.x;
    float higher = up2 * s.e.y / sum, back = back2 * s.e.x / sum;
    // of a spot x to the right and y up: (x', y') = (xx x + xy (y - y0), yx x + yy (y - y0) + middle ci)
    float xx = lerp(1.0, ca, s.e.x * s.e.x), xy = -back * sa, yx = si * sa, yy = higher * ci + back * si * ca, y0 = middle * s.e.y;
    Way w;
    w.x = float2(xx, -yx * reach / h);
    w.y = float2(-xy * mine / reach, yy * mine / h);
    float2 at0 = float2(-xx * reach + xy * (mine - y0), -yx * reach + yy * (mine - y0) + middle * ci); // (at uv 0, 0)
    w.c = float2(0.5 + 0.5 * at0.x / reach, 0.5 - 0.5 * at0.y / h);
    w.t = -0.25 * reach * (s.e.x * ci - s.e.y * si) / h;
    return w;
}
Sight sight_of(Stand t, float3 eye) {
    Sight s;
    float3 v = eye - (t.foot + float3(0, 0.5 * t.scale * t.tall, 0));
    v.y = max(v.y, 0.0);
    s.v = v = normalize(v);
    s.right = normalize(float3(v.z + 1e-5, 0.0, -v.x));
    s.up = cross(v, s.right);
    float e = asin(v.y), a = (atan2(v.z, v.x) - atan2(t.cs.y, t.cs.x)) / TURN * float(TURNS) + 2.0 * float(TURNS);
    s.up_ = e < UP_AT[1] ? 0 : e < UP_AT[2] ? 1 : e < UP_AT[3] ? 2 : 3;
    e = clamp(e, 0.0, UP_AT[UPS - 1]);
    float first = 0.12 + 0.76 * float((t.own * 29u + 11u) & 63u) / 63.0, middle = 0.3 + 0.4 * float((t.own * 37u) & 63u) / 63.0;
    s.high = smoothstep(first - 0.12, first + 0.12, (e - UP_AT[s.up_]) / (UP_AT[s.up_ + 1] - UP_AT[s.up_]));
    s.over = smoothstep(middle - 0.2, middle + 0.2, frac(a));
    s.turn = int(floor(a)) % TURNS; s.next = (s.turn + 1) % TURNS; s.pine = int(t.pine); s.kind = t.kind;
    s.e = float2(v.y, sqrt(max(1.0 - v.y * v.y, 0.0))); s.tall = t.tall;
    s.aside = float2(-frac(a), 1.0 - frac(a)) * (TURN / float(TURNS));
    s.size = half_sizes(t.tall, s.e.x, s.e.y, t.kind) * t.scale;
    return s;
}
float begins_of(uint pine) { return frac(forest.has[pine].w); }
float crown_low(Sight s, float over = 0.0) { // over: what lies lower (share of its height) is not wanted
    // where its crown's square ends; dead branches below reach 1.1 m
    float half_ = 0.5 - min(max(forest.kinds[s.kind].more.y, over), 0.5); // (its lowest twigs, under the middle)
    return min(0.5 + 0.5 * (0.01 * floor(forest.has[s.pine].w) * s.size.x * s.v.y + 0.7 + 2.0 * half_ * s.size.y) / s.size.y, 1.0);
}
#ifdef FOREST_PICTURES
int level_of(Sight s, float px) { return int(clamp(floor(log2(px * float(CELL.x) / (2.0 * s.size.x))), 0.0, float(LEVELS - 1))); } // px: m a pixel there
bool spot_in(Sight s, int k, int l, float2 uv, out float2 at, out float w) { // of its four pictures the k-th: its share, where in it
    w = ((k & 1) != 0 ? s.high : 1.0 - s.high) * ((k & 2) != 0 ? s.over : 1.0 - s.over);
    at = 0.0;
    if (w <= 0.0) return false;
    float2 wide = float2(CELL >> l);
    Way to = way_to(s, (k & 2) != 0, (k & 1) != 0);
    uv = to.c + to.x * uv.x + to.y * uv.y + float2(0.0, to.t * saturate(4.0 * uv.y));
    if (any(uv <= 0.0) || any(uv >= 1.0)) return false;
    at = (float2(level_at(l)) + float2(cell_at(uint(s.pine), (k & 2) != 0 ? s.next : s.turn, s.up_ + (k & 1))) * wide + clamp(uv * wide, 0.5, wide - 0.5)) / float2(3840.0, 2080.0);
    return true;
}
#ifdef FOREST_WAYS
float4 picture_at(Sight s, float2 uv, float px, out float4 way) { // way: the second picture's
    way = 0.0;
#else
float4 picture_at(Sight s, float2 uv, float px) {
#endif
    int l = level_of(s, px);
    float w;
    float2 at;
    float4 sum = 0.0;
    for (int k = 0; k < 4; k++) {
        if (!spot_in(s, k, l, uv, at, w)) continue;
        float4 v = pictures.SampleLevel(at, 0.0);
        sum += float4(1.0, v.yzw) * (v.x * w);
#ifdef FOREST_WAYS
        if (((k & 2) != 0) == (s.over > 0.5)) way += (ways.SampleLevel(at, 0.0) * 2.0 - 1.0) * (v.x * v.w * ((k & 1) != 0 ? s.high : 1.0 - s.high)); // (of the likelier side: a mean of two has no way at all)
#endif
    }
#ifdef FOREST_WAYS
    way /= max(sum.w, 1e-3);
    way /= max(length(way.xyz), 1.0);
#endif
    return float4(sum.x, sum.yzw / max(sum.x, 1e-3));
}
#endif

// What light a spot of a tree gives back: a: of the sky's (pbr_sh towards the eye), b: of the sun's on a surface facing it
struct Lit { float3 a, b; };
// Where a spot does not see the sky it sees the wood round it, needles and floor, in the sun here and there: what light of the sun comes back to it from
// there (to be taken by its colour, as b; the crowns' own colours hold most of theirs, tuned from above), by how much of the sky it sees, at height u. Without it whatever stood in the shade was black
float3 wood_back(float open, float u, float dense, float up) {
    float3 wood = lerp(floor_color(), forest.kinds[0].needles.rgb + forest.kinds[0].through.rgb, 0.4 + 0.5 * saturate(u)) * 1.3; // (1.3: it goes on from leaf to leaf)
    return wood * (lerp(1.0, 0.2, smoothstep(0.35, 0.75, u)) * (1.0 - saturate(open)) * max(up, 0.0) * others_sun(saturate(u), dense, up, 0u) * 0.31830989);
}
Lit picture_lit(float4 v, float3 way, float3 q, float3 L, float3 eye, float tall, float dense, float3 tint, uint k, float begins, float2 through = float2(1.0, 0.0)) { // way: the needles', q: the spot, L, eye: the ways to sun and eye, in the pine's frame; through: sun_through's
    float u = q.y / tall, c0 = dot(L, eye), sun = lerp(min(own_sun(q, L, tall, k) * others_sun(u, dense, L.y, k) * seen_lit(c0, dense), 1.0), through.x, through.y);
    float2 w = phase_of(c0, k);
    float one = saturate(length(way)); // (as far as they go one way: lit as such, as a twig is)
    if (forest.kinds[k].more.x > 0.0) w = leaf_lit(way / max(one, 0.02), saturate(one * 1.3 - 0.3), L, c0); // (way: what its leaves face)
    else if (one > 0.02) {
        float3 a = way / one, lp = L - a * dot(L, a), vp = eye - a * dot(eye, a);
        float sl = length(lp), c = dot(lp, vp) / max(sl * length(vp), 1e-4);
        w = lerp(w, float2(round_lit(c), round_lit(-c)) * sl, one);
    }
    float3 needles = forest.kinds[k].needles.rgb * tint, bark = 0.92 * bark_at(u, k);
    if (k == 0u) bark = in_crown(bark, forest.kinds[0].bark_low.rgb, u, begins);
    Lit o;
    o.a = lerp(bark, needles + (forest.kinds[k].more.x > 0.0 ? 0.6 * forest.kinds[k].through.rgb * tint : 0.0), v.a) * (v.b * others_sky(u, dense, k)); // (a leaf lets the sky through too)
    float gloss = forest.kinds[k].more.x > 0.0 ? leaf_gloss(way, eye, L) : 0.0;
    o.b = lerp(bark * (round_lit(dot(normalize(L.xz + 1e-4), normalize(eye.xz + 1e-4))) * sqrt(max(1.0 - L.y * L.y, 0.0))), needles * w.x + forest.kinds[k].through.rgb * tint * w.y + gloss, v.a) * (sun * 0.31830989) + lerp(bark, needles + forest.kinds[k].through.rgb * tint, v.a) * wood_back(v.b * others_sky(u, dense, k), k == 7u ? 0.3 * u : u, dense, L.y);
    return o;
}

// ---------------------------------------------------------------- the trees' shadows (stage 4)
// What stands between a place and the sun, drawn as the sun sees it onto a level plane, each place where its way to the sun meets the height 0: five
// levels round the eye, each twice as wide and coarse. r: how much of the light crowns keep, g: that times how high they begin, b, a: so for trunks
static const float SHADE = 1024.0, SHADE_HIGH = 256.0; // texels; m that the heights reach
static const int SHADE_LEVELS = 5;
static const float2 SHADE_ENDS = float2(0.7, 0.86), SHADE_LAST = float2(0.4, 0.86); // of its half width: a level goes over into the next, the last, slowly, into the mean by height and density
float2 shade_place(float3 x) { return x.xz - forest.shaded.xy * x.y; }
#ifdef FOREST_SHADE
static const float SHADE_THICK = 0.5; // what a metre of crown takes, till no more than the whole does
float shade_at(int l, float2 q, float y, bool close, float take) { // close: its texels are larger than a pixel, on the ground or a house
    float4 a = forest.shade[l];
    float4 s;
    if (!close) s = shade.SampleLevel((clamp((q - a.xy) / a.z, 0.5, SHADE - 0.5) + float2(0.0, float(l) * SHADE)) / float2(SHADE, float(SHADE_LEVELS) * SHADE), 0.0);
    else { // through a smooth curve (a cubic B-spline by four looks), not straight from texel to texel: close up a thin slanting shadow would be a chain
    float2 uv = clamp((q - a.xy) / a.z, 2.0, SHADE - 2.0) - 0.5, f = frac(uv), g = 1.0 - f, i = floor(uv) + float2(0.5, 0.5 + float(l) * SHADE);
    float2 w0 = g * g * g / 6.0, w1 = 2.0 / 3.0 - 0.5 * f * f * (2.0 - f), w3 = f * f * f / 6.0, w2 = 1.0 - w0 - w1 - w3;
    float2 lo = (i - 1.0 + w1 / (w0 + w1)) / float2(SHADE, float(SHADE_LEVELS) * SHADE), hi = (i + 1.0 + w3 / (w2 + w3)) / float2(SHADE, float(SHADE_LEVELS) * SHADE), k = w0 + w1;
    s = lerp(lerp(shade.SampleLevel(hi, 0.0), shade.SampleLevel(float2(lo.x, hi.y), 0.0), k.x), lerp(shade.SampleLevel(float2(hi.x, lo.y), 0.0), shade.SampleLevel(lo, 0.0), k.x), k.y);
    }
    float2 over = (float2(s.y, s.w) / max(float2(s.x, s.z), 1e-4) - 0.5) * SHADE_HIGH + a.w - y; // how far under the crowns' top, under a trunk
    return (1.0 - take * s.x * (1.0 - exp(-SHADE_THICK * max(over.x, 0.0) / forest.shaded.z))) * (1.0 - s.z * smoothstep(0.05, 0.25, over.y));
}
float2 sun_through(float3 x, float px, bool still = false, bool low_ = false, bool trunk = false) { // the sun's share that comes down to x; how much of that is known (else: the mean's)
    if (forest.shaded.w == 0.0) return float2(1.0, 0.0);
    float2 q = shade_place(x);
    float take = still || low_ ? CROWNS_TAKE : 1.0;
    for (int l = clamp(int(log2(px / (1.4 * forest.shade[0].z)) + 1.0), 0, SHADE_LEVELS - 1); l < SHADE_LEVELS; l++) {
        float half_ = 0.5 * SHADE * forest.shade[l].z;
        float2 d = abs(q - forest.shade[l].xy - half_) / half_;
        float2 ends = l == SHADE_LEVELS - 1 ? SHADE_LAST : SHADE_ENDS;
        float w = smoothstep(ends.x, ends.y, l == SHADE_LEVELS - 1 ? length(d) : max(d.x, d.y));
        if (w >= 1.0) continue;
        bool close = (still || trunk) && px < forest.shade[l].z;
        float s = shade_at(l, q, x.y, close, take);
        if (l == SHADE_LEVELS - 1) return float2(s, 1.0 - w);
        return float2(w > 0.0 ? lerp(s, shade_at(l + 1, q, x.y, close, take), w) : s, 1.0);
    }
    return float2(1.0, 0.0);
}
// On what stands still (a tree asks where its spot grew: its own needles' shadows go with it) the shadows move with the trees: what lies in this
// one's way, how high, how far that leans now. As cheap as a look at a coarse level; the shade itself is not drawn again
float3 under_wind(float3 x, float px) {
    if (forest.wind.z == 0.0 || forest.shaded.w == 0.0 || px > 0.1) return x;
    const int l = 2;
    float4 a = forest.shade[l];
    float2 uv = (shade_place(x) - a.xy) / a.z;
    if (any(uv < 1.0) || any(uv > SHADE - 1.0)) return x;
    float4 s = shade.SampleLevel((uv + float2(0.0, float(l) * SHADE)) / float2(SHADE, float(SHADE_LEVELS) * SHADE), 0.0);
    float cover = s.x + s.z;
    if (cover < 0.004) return x;
    float high = max(((s.y + s.w) / cover - 0.5) * SHADE_HIGH + a.w - x.y, 0.0), u = min(high / 15.0, 1.0);
    float2 foot = x.xz + forest.shaded.xy * high;
    x.xz -= blow_at(foot, 0.3 * sin(0.9 * foot.x) + 0.3 * sin(0.8 * foot.y), forest.blown.x).lean * (0.7 * u * u); // (0.7: a crown's top is what the shade knows)
    return x;
}
#endif

#ifdef FOREST_TREES
struct Twig { float4 at; float4 along; float4 face; }; // at.w: colour against the others'; along.w: kind; face.w: the sky seen: alone + 1000 * among (thousandths)
struct Limb { float4 a, b; };                          // w: radius
float2 twig_corner(uint kind, float2 q, float px) { // of the square a twig is drawn on: only as much as its picture fills (px: m a pixel there: smaller pictures spread by a texel or two)
    float4 h = forest.kinds[kind >> 2].holds[kind & 3u];
    float2 pad = 2.0 * px / forest.kinds[kind >> 2].needles.w + 0.004;
    return clamp(lerp(h.xz - pad, h.yw + pad, q), 0.0, 1.0);
}
float4 needles_at(float2 at, uint kind, float px) { // at a spot of a twig's plane (m along, across): which way its needles go, how much of the spot they cover
    float SHOWN = (kind >> 2) < 2u ? 512.0 : 256.0;
    float size = forest.kinds[kind >> 2].needles.w; // (kind: a twig's, four of each kind of tree)
    float2 q = float2(at.x / size, at.y / size + 0.5);
    if (any(q <= 0.0) || any(q >= 1.0)) return 0.0;
    float level = clamp(floor(log2(px / (size / SHOWN)) + 0.5), 0.0, 6.0), wide = SHOWN * exp2(-level);
    float2 t = clamp(q * wide, 0.5, wide - 0.5) + float2(float(kind & 3u) * wide, 2.0 * SHOWN - 2.0 * wide) + forest.kinds[kind >> 2].more.zw;
    float4 v = needles.SampleLevel(t / float2(2048.0, forest.low.w), 0.0);
    return float4(v.xyz * 2.0 - 1.0, v.w);
}
#endif

uint canopy_pack(float high, float dense, float second, float deep) {
    uint4 k = uint4(round(saturate(float4(high / HIGHEST, dense, second, deep)) * float4(1023.0, 255.0, 63.0, 255.0)));
    return k.x | k.y << 10 | k.z << 18 | k.w << 24;
}
#ifdef FOREST_LAYER
// Kept a point of the land's rings (from the third on, 2 m apart): how high the trees stand over the ground, how dense, how many of them the second kind, how deep inside the wood
static const int LAYER_FIRST = 3;
float4 canopy_stored(int ring, int2 i) {
    uint v = canopy.Load(int3(i.x & (N - 1), (ring - LAYER_FIRST) * N + (i.y & (N - 1)), 0));
    return float4(float(v & 1023u) / 1023.0 * HIGHEST, float((v >> 10) & 255u) / 255.0, float((v >> 18) & 63u) / 63.0, float(v >> 24) / 255.0);
}
float4 ring_canopy(int ring, float2 at) {
    float2 f = at / cell_of(ring);
    int2 c = int2(floor(f)), i = c + origin_of(ring);
    f -= float2(c);
    return lerp(lerp(canopy_stored(ring, i), canopy_stored(ring, i + int2(1, 0)), f.x), lerp(canopy_stored(ring, i + int2(0, 1)), canopy_stored(ring, i + 1), f.x), f.y);
}
float4 canopy_at(float2 at) {
    float far_ = plan(at);
    int ring = max(ring_of(far_), LAYER_FIRST);
    float w = share_of(ring, far_);
    float4 h = ring_canopy(ring, at);
    if (w > 0.0) h = lerp(h, ring_canopy(ring + 1, at), w);
    return h;
}
#endif
