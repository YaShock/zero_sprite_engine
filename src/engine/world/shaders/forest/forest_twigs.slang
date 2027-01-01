// The near trees' twigs, each a flat square whose holes are cut out
#include "push.slang"
#define FOREST_AT 0
#define FOREST_TREES
[[vk::binding(1, 0)]] Sampler2D<float4> needles;
#include "forest.slang"
[[vk::binding(2, 0)]] StructuredBuffer<uint4> trees;
[[vk::binding(3, 0)]] StructuredBuffer<Twig> twigs;
#include "tree_clip.slang"
struct VOut { float4 pos : SV_Position; float2 at : AT; float3 v : V; nointerpolation uint what : WHAT; nointerpolation uint2 more : MORE; };
Stand shown(uint iid) {
    if (!pictured()) return stand_of(trees[iid + p.counts.w]) /* (what grows under the trees: further down the list) */;
    Stand t;
    t.foot = 0.0; t.scale = 1.0; t.cs = float2(1, 0); t.pine = p.counts.x; t.kind = uint(forest.has[t.pine].z); t.keep = 1.0; t.rest = false; t.tall = forest.pines[t.pine].x; t.dense = 0.0; t.tint = 0u; t.own = 0u;
    return t;
}
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    VOut o;
    o.pos = float4(0, 0, -1, 1); o.at = 0.0; o.v = 0.0; o.what = 0u; o.more = 0u;
    Stand t = shown(iid);
    bool thin = !pictured() && iid + p.counts.w >= FIRST_THIN;
    uint k = thin ? vid / 6u * 2u + (t.own & 1u) : vid / 6u;
    if (float(k) >= forest.has[t.pine].x) return o;
    Blow blow = blow_of(t, forest.blown.x);
    if (pictured()) blow.lean = 0.0, blow.rock = 0.0;
    Twig w = twigs[uint(forest.pines[t.pine].y) + k];
    float3 far_ = placed(t, w.at.xyz) - p.eye.xyz;
    float2 q = twig_corner(uint(w.along.w), Q[vid % 6u], pictured() ? pixel_at(0.0) : pixel_at(length(far_) + 0.5));
    o.at = float2(q.x, q.y - 0.5) * forest.kinds[t.kind].needles.w;
    float2 far2 = o.at * (thin ? twig_grown(FIRST_THIN) : 1.0);
    float3 at = swung(t, blow, w.at.xyz + w.along.xyz * (0.5 * forest.kinds[t.kind].needles.w)) + placed(t, w.at.xyz + w.along.xyz * far2.x + cross(w.face.xyz, w.along.xyz) * far2.y);
    o.v = at - p.eye.xyz;
    o.pos = clip_of(at);
    o.what = TREE | (pictured() ? iid : iid + p.counts.w) << 11 | k;
    o.more = uint2(uint(w.along.w) | t.own << 8, asuint(t.rest ? -t.keep : t.keep));
    return o;
}
[shader("fragment")]
uint2 fs_main(VOut i) : SV_Target {
    float keep = asfloat(i.more.y), px = pixel_at(1.0 / i.pos.w); // (the card gives 1 / w)
    if (abs(keep) < 1.0 && (grain(i.pos.xy + 17.0) < abs(keep)) == (keep < 0.0)) discard; // (under 0: those the other drawing of it leaves)
    // near: a needle's own edge; where a pixel holds several, as many pixels stay as they cover of it, so the crown keeps its weight
    if (needles_at(i.at, i.more.x & 255u, px).w <= lerp(0.5, grain(i.pos.xy + own_grain((i.more.x >> 8) << 11 | (i.what & 2047u))), saturate(px / forest.kinds[(i.more.x & 255u) >> 2].through.w - 0.4))) discard;
    return uint2(i.what, asuint(pictured() ? i.pos.z : length(i.v)));
}
