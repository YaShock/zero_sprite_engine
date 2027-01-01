// The near trees' trunks (TRUNK: tubes of 12 sides) and branches (strips turned to the eye; both lit as round). Never thinner than a
// pixel: rather some of their pixels left out
#include "push.slang"
#define FOREST_AT 0
#define FOREST_TREES
[[vk::binding(1, 0)]] Sampler2D<float4> needles;
#include "forest.slang"
[[vk::binding(2, 0)]] StructuredBuffer<uint4> trees;
[[vk::binding(3, 0)]] StructuredBuffer<Limb> limbs;
#include "tree_clip.slang"
struct VOut { float4 pos : SV_Position; float3 v : V; nointerpolation uint what : WHAT; nointerpolation float2 keep : KEEP; };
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
    o.pos = float4(0, 0, -1, 1); o.v = 0.0; o.what = 0u; o.keep = 1.0;
    Stand t = shown(iid);
    uint trunk = uint(forest.pines[t.pine].w);
#ifdef TRUNK
    uint k = vid / 72u;
    if (k >= trunk) return o;
#else
    uint k = vid / 6u + trunk;
    if (k >= uint(forest.has[t.pine].y)) return o;
#endif
    Limb l = limbs[uint(forest.pines[t.pine].z) + k];
    Blow blow = blow_of(t, forest.blown.x);
    if (pictured()) blow.lean = 0.0, blow.rock = 0.0;
    float3 a = placed(t, l.a.xyz) + swung(t, blow, l.a.xyz), b = placed(t, l.b.xyz) + swung(t, blow, l.b.xyz), way = normalize(b - a);
    float2 r = float2(l.a.w, l.b.w) * t.scale, q = Q[vid % 6u];
#ifdef TRUNK
    float3 x = normalize(cross(way, float3(0, 0, 1))), y = cross(way, x);
    float w = (float((vid / 6u) % 12u) + q.x) / 12.0 * TURN;
    float3 at = lerp(a, b, q.y) + (x * cos(w) + y * sin(w)) * lerp(r.x, r.y, q.y);
    o.what = TREE | 2u << 28 | (pictured() ? iid : iid + p.counts.w) << 11 | k;
#else
    float3 end = q.y > 0.5 ? b : a, view = pictured() ? p.forward.xyz : end - p.eye.xyz;
    float thick = q.y > 0.5 ? r.y : r.x, least = 0.5 * pixel_at(max(dot(view, p.forward.xyz), 0.1));
    o.keep.x = saturate(0.5 * (r.x + r.y) / least);
    float3 at = end + normalize(cross(way, view)) * (2.0 * q.x - 1.0) * max(thick, least);
    o.what = TREE | 1u << 28 | (pictured() ? iid : iid + p.counts.w) << 11 | k;
#endif
    o.keep.y = t.rest ? -t.keep : t.keep;
    o.v = at - p.eye.xyz;
    o.pos = clip_of(at);
    return o;
}
[shader("fragment")]
uint2 fs_main(VOut i) : SV_Target {
    if (i.keep.x < 1.0 && grain(i.pos.xy) >= i.keep.x) discard;
    if (abs(i.keep.y) < 1.0 && (grain(i.pos.xy + 17.0) < abs(i.keep.y)) == (i.keep.y < 0.0)) discard;
    return uint2(i.what, asuint(pictured() ? i.pos.z : length(i.v)));
}
