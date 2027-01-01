// A tree's shadow, drawn into the forest's shade as the sun sees it: its crown from its picture (r: how much of the light it keeps, each crown's
// of what the last ones left; a: the highest spot of any), or (TRUNK) its trunk (g: how much, b: how high). ground.x: the level
#include "push.slang"
#define FOREST_AT 0
#define FOREST_PICTURES
#define FOREST_TREES
[[vk::binding(1, 0)]] Sampler2D<float4> pictures;
#define needles pictures
#include "forest.slang"
#undef needles
[[vk::binding(2, 0)]] StructuredBuffer<uint4> trees;
[[vk::binding(3, 0)]] StructuredBuffer<Limb> limbs;
struct VOut { float4 pos : SV_Position; float2 uv : UV; float high : HIGH; nointerpolation uint tree : TREE; };
static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
float4 lies(float3 x) { float4 s = forest.shade[int(p.ground.x)]; return float4((shade_place(x) - s.xy) / (SHADE * s.z) * 2.0 - 1.0, 0.5, 1.0); }
float written(float y) { return saturate((y - forest.shade[int(p.ground.x)].w) / SHADE_HIGH + 0.5); }
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    Stand t = stand_of(trees[iid]);
    VOut o;
    o.uv = 0.0; o.tree = iid; o.high = 0.0; o.pos = float4(0, 0, -1, 1);
#ifdef TRUNK
    uint k = vid / 6u;
    if (k >= uint(forest.pines[t.pine].w)) return o;
    Limb l = limbs[uint(forest.pines[t.pine].z) + k];
    float3 a = placed(t, l.a.xyz), b = placed(t, l.b.xyz), side = normalize(cross(b - a, p.sun.xyz));
    float2 q = Q[vid % 6u];
    float r = lerp(l.a.w, l.b.w, q.y) * t.scale, texel = forest.shade[int(p.ground.x)].z, wide = r + 1.5 * texel;
    float3 at = lerp(a, b, q.y);
    o.uv = float2((2.0 * q.x - 1.0) * wide, r) / texel; // in texels: from its middle, half its width
    o.high = at.y;
    o.pos = lies(at + side * ((2.0 * q.x - 1.0) * wide));
#else
    Sight s = sight_of(t, t.foot + p.sun.xyz * 1000.0);
    float2 q = Q[vid % 6u];
    float3 at = t.foot + float3(0, 0.5 * t.scale * t.tall, 0) + s.right * ((2.0 * q.x - 1.0) * s.size.x) + s.up * ((1.0 - 2.0 * q.y) * s.size.y);
    o.uv = q;
    o.high = at.y;
    o.pos = lies(at);
#endif
    return o;
}
[shader("fragment")]
float4 fs_main(VOut i) : SV_Target {
#ifdef TRUNK
    float x = abs(i.uv.x), cover = saturate(0.5 * (min(x + 1.0, i.uv.y) - max(x - 1.0, -i.uv.y))); // the part it covers of two texels (of one: knobs along a slanting edge)
    if (cover <= 0.0) discard;
    return float4(0.0, cover, written(i.high), 0.0);
#else
    Stand t = stand_of(trees[i.tree]);
    Sight s = sight_of(t, t.foot + p.sun.xyz * 1000.0);
    float4 v = picture_at(s, i.uv, forest.shade[int(p.ground.x)].z);
    float cover = v.r * smoothstep(0.0, 0.7, v.a);
    if (cover < 0.02) discard;
    return float4(cover, 0.0, 0.0, written(i.high + s.v.y * (v.g * 2.0 - 1.0) * s.size.z));
#endif
}
