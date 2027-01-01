// The shadows of what grows under the trees, twig by twig, drawn into the forest's shade as the sun sees them; with the trunks' (g: how much, b: how
// high): a hand's breadth over the ground they are dark already. ground.x: the level, counts.w: where in the list they begin
#include "push.slang"
#define FOREST_AT 0
#define FOREST_TREES
[[vk::binding(1, 0)]] Sampler2D<float4> needles;
#include "forest.slang"
[[vk::binding(2, 0)]] StructuredBuffer<uint4> trees;
[[vk::binding(3, 0)]] StructuredBuffer<Twig> twigs;
struct VOut { float4 pos : SV_Position; float2 at : AT; float high : HIGH; nointerpolation uint kind : KIND; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    VOut o;
    o.pos = float4(0, 0, -1, 1); o.at = 0.0; o.high = 0.0; o.kind = 0u;
    Stand t = stand_of(trees[iid + p.counts.w]);
    uint k = vid / 6u;
    if (float(k) >= forest.has[t.pine].x) return o;
    Twig w = twigs[uint(forest.pines[t.pine].y) + k];
    float2 q = twig_corner(uint(w.along.w), Q[vid % 6u], forest.shade[int(p.ground.x)].z);
    o.at = float2(q.x, q.y - 0.5) * forest.kinds[t.kind].needles.w;
    float3 x = placed(t, w.at.xyz + w.along.xyz * o.at.x + cross(w.face.xyz, w.along.xyz) * o.at.y);
    float4 s = forest.shade[int(p.ground.x)];
    o.pos = float4((shade_place(x) - s.xy) / (SHADE * s.z) * 2.0 - 1.0, 0.5, 1.0);
    o.high = x.y;
    o.kind = uint(w.along.w);
    return o;
}
[shader("fragment")]
float4 fs_main(VOut i) : SV_Target {
    float4 s = forest.shade[int(p.ground.x)];
    float cover = needles_at(i.at, i.kind, s.z).w;
    if (cover < 0.04) discard;
    return float4(0.0, saturate(cover * 1.3) * CROWNS_TAKE, saturate((i.high - s.w) / SHADE_HIGH + 0.5), 0.0);
}
