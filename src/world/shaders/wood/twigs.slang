// The twigs, each a flat square whose holes are cut out. Written: which twig (tree, twig); from the sun: how deep
#include "wood.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint> list; // tree << 14 | twig
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation uint what : WHAT; nointerpolation uint kind : KIND; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    uint e = list[iid];
    Tree t = trees[e >> 14];
    Twig w = twigs[t.what.x + (e & 16383u)];
    float2 q = Q[vid];
    float size = wood.kinds[t.what.w].needles.w;
    VOut o;
    o.at = float2(q.x, q.y - 0.5) * size;
    o.pos = clip_of(placed(t, w.at.xyz + w.along.xyz * o.at.x + cross(w.face.xyz, w.along.xyz) * o.at.y));
    o.what = e | IS_TWIG;
    o.kind = uint(w.along.w) | t.what.w << 8;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target {
    // near: a needle's own edge; where a pixel holds several, as many pixels stay as they cover of it, so the crown keeps its weight
    float px = pixel_at(1.0 / i.pos.w); // (the card gives 1 / w)
    Kind K = wood.kinds[i.kind >> 8];
    float c = needles_at(K, i.at, i.kind & 255u, px).w;
    if (c <= lerp(0.5, grain(i.pos.xy), saturate(px / K.through.w - 0.4))) discard;
    return from_sun() ? asuint(i.pos.z) : i.what;
}
