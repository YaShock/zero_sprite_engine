// FOREST.md, stage 2: a small pine wood close up: what its passes share (src/demos/wood/main.odin; the pine: src/engine/world/gen/pine.odin)
#include "../lib/grass.slang"
#include "../lib/meadow_tile_first.slang"
#include "../lib/meadow.slang"
#include "../lib/meadow_tile.slang"
struct Push {
    float4 size_time; // width, height, grass as from so many m further (a check), samples a pixel
    float4 eye;
    float4 forward;   // w: focal length
    float4 right;     // w, up.w: the pixel's place moved by so much (pixels)
    float4 up;
    int4 more;        // where in the list the branches begin, where the trunks; which sample; 1: twigs from their picture, 2: seen from the sun
};
[[vk::push_constant]] ConstantBuffer<Push> p;
struct Kind { // of plant
    float4 needles;   // w: a twig's size (m)
    float4 through;   // w: a needle's width (m); of leaves: from how wide a pixel on they thin out
    float4 bark_low;  // w: needles on a metre of shoot
    float4 bark_high; // w: a needle's length (m)
    float4 more;      // x: 1: leaves, not needles, y: 1: grows under the trees, z: its twigs' first shoot
    float4 sheet;     // its twigs' picture: where in the image, texels a twig
    float4 alone[8];  // the sky seen beside a trunk by height (32 steps), the tree by itself and in a wood
    float4 among[8];
};
struct Wood {
    float4 sun_right, sun_up, sun_ahead, middle; // sun_right.w: MOST_BLADES; the shadow picture's axes (sun_ahead: from the sun); half its width (middle.w), sun_ahead.w: half its depth
    float4 litter;    // w: half the wood's side (m)
    float4 moss;
    Kind kinds[8];    // the first: the trees whose wood it is
    Grass grass;      // a meadow in the trees' stead (green.w)
    Meadow meadow;    // the one for any angle
};
struct Tree { float4 at; float4 turn; uint4 what; }; // at.w: scale; turn: cos, sin, how much of a wood is round it, its height; what: first twig, first limb, its tint, its kind
struct Twig { float4 at; float4 along; float4 face; }; // at.w: colour against the others'; along.w: kind; face.w: the sky seen: alone + 1000 * among (thousandths)
struct Limb { float4 a, b; };                          // w: radius
struct Shoot { float4 ab; };                           // m in the twig's plane
[[vk::binding(0, 0)]] ConstantBuffer<Wood> wood;
[[vk::binding(1, 0)]] StructuredBuffer<Tree> trees;
[[vk::binding(2, 0)]] StructuredBuffer<Twig> twigs;
[[vk::binding(3, 0)]] StructuredBuffer<Limb> limbs;
[[vk::binding(4, 0)]] StructuredBuffer<Shoot> shoots; // 8 a kind of twig, four of those a kind of plant
[[vk::binding(5, 0)]] Sampler2D<float4> picture;       // 4 kinds side by side, each half as large again below (main.odin)
static const uint SHOOTS = 8, IS_TWIG = 0x80000000u;
static const float NEAR = 0.05, SHOWN = 512.0; // texels a pine's twig
static const float SHADOW = 2048.0;
#define MOST_BLADES uint(wood.sun_right.w) // of either kind (main.odin)

bool from_picture(Kind k) { return (p.more.w & 1) != 0 || k.more.x > 0.0; }
bool from_sun() { return (p.more.w & 2) != 0; }
float3 turned(Tree t, float3 v) { return float3(v.x * t.turn.x - v.z * t.turn.y, v.y, v.x * t.turn.y + v.z * t.turn.x); }
float3 placed(Tree t, float3 v) { return t.at.xyz + t.at.w * turned(t, v); }
float4 clip_of(float3 w) {
    if (from_sun()) {
        float3 v = w - wood.middle.xyz;
        return float4(dot(v, wood.sun_right.xyz) / wood.middle.w, -dot(v, wood.sun_up.xyz) / wood.middle.w, 0.5 - 0.5 * dot(v, wood.sun_ahead.xyz) / wood.sun_ahead.w, 1.0);
    }
    float3 v = w - p.eye.xyz;
    float2 size = p.size_time.xy;
    float z = dot(v, p.forward.xyz);
    return float4(dot(v, p.right.xyz) * p.forward.w * size.y / size.x - 2.0 * p.right.w / size.x * z, -dot(v, p.up.xyz) * p.forward.w - 2.0 * p.up.w / size.y * z, NEAR, z);
}
float pixel_at(float z) { return from_sun() ? 2.0 * wood.middle.w / SHADOW : 2.0 * z / (p.forward.w * p.size_time.y); } // m
float grain(float2 px) { return frac(52.9829189 * frac(dot(px + 5.588238 * float(p.more.z), float2(0.06711056, 0.00583715)))); }

// ---------------------------------------------------------------- a twig at a spot of its plane (m along, across): xyz: which way its needles go
// there (along, across, out of the plane), w: how much of the spot they cover

float2 chance(float2 v) { return frac(sin(float2(dot(v, float2(127.1, 311.7)), dot(v, float2(269.5, 183.3)))) * 43758.5453); }
// 1. by formula: needles leave each shoot on both sides, in two rows that lean differently
float4 needles_formula(Kind K, float2 at, uint kind, float px) {
    float long_ = K.bark_high.w, wide = K.through.w, pitch = 4.0 / K.bark_low.w, bare = 1.0, best = 0.0;
    float3 way = float3(1, 0, 0);
    for (uint k = 0; k < SHOOTS; k++) {
        float4 s = shoots[uint(K.more.z) + kind * SHOOTS + k].ab;
        float2 u = s.zw - s.xy, r = at - s.xy;
        float l = length(u);
        if (l <= 0.0) break;
        u /= l;
        float along = dot(r, u), across = r.y * u.x - r.x * u.y, off = abs(across), side = across < 0.0 ? -1.0 : 1.0;
        if (off > long_ || along < 0.0 || along > l + long_) continue;
        [unroll] for (int row = 0; row < 2; row++) {
            float2 lean = row == 0 ? float2(0.8480, 0.5299) : float2(0.5150, 0.8572); // cos, sin of 32 and 59 degrees
            float from = along - off * lean.x / lean.y, n = floor(from / pitch);
            if (from < 0.0 || from > l) continue;
            float2 h = chance(float2(n + side * 71.0, float(k * 2u + uint(row)) + float(kind) * 17.0));
            if (off > long_ * lean.y * (0.7 + 0.3 * h.x)) continue;
            float away = abs(from / pitch - n - 0.3 - 0.4 * h.y) * pitch * lean.y;
            float c = lerp(saturate((0.5 * wide - away) / px + 0.5) * min(wide / px, 1.0), saturate(wide / (pitch * lean.y)), saturate(px / pitch - 0.5));
            if (c > best) { best = c; way = float3(u * lean.x + float2(-u.y, u.x) * side * lean.y, 0.35 * (h.x - 0.5)); }
            bare *= 1.0 - c;
        }
    }
    return float4(way, 1.0 - bare);
}
// 2. from the engine's picture of the same twig with every needle drawn
float4 needles_picture(Kind K, float2 at, uint kind, float px) {
    float size = K.needles.w, shown = K.sheet.z;
    float2 q = float2(at.x / size, at.y / size + 0.5);
    if (any(q <= 0.0) || any(q >= 1.0)) return 0.0;
    float level = clamp(floor(log2(px / (size / shown)) + 0.5), 0.0, 6.0), wide = shown * exp2(-level);
    float2 t = clamp(q * wide, 0.5, wide - 0.5) + float2(float(kind) * wide, 2.0 * shown - 2.0 * wide) + K.sheet.xy;
    uint2 all_; picture.GetDimensions(all_.x, all_.y);
    float4 v = picture.SampleLevel(t / float2(all_), 0.0);
    return float4(v.xyz * 2.0 - 1.0, v.w);
}
float4 needles_at(Kind K, float2 at, uint kind, float px) { return from_picture(K) ? needles_picture(K, at, kind, px) : needles_formula(K, at, kind, px); }
