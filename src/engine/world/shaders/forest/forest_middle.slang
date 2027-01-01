// Trees further off: each turned to the eye, with the pine's picture from that side: its crown one square, below it a narrow one for the trunk (empty
// pixels cost as much as full ones)
#include "push.slang"
#define FOREST_AT 0
#define FOREST_PICTURES
[[vk::binding(1, 0)]] Sampler2D<float4> pictures;
#include "forest.slang"
[[vk::binding(2, 0)]] StructuredBuffer<uint4> trees;
#include "tree_clip.slang"
struct VOut { float4 pos : SV_Position; float2 uv : UV; float3 v : V; nointerpolation uint what : WHAT; nointerpolation float4 more : MORE; float4 to0 : TO0; float4 to1 : TO1; nointerpolation float2 out_ : OUT; nointerpolation float4 at0 : AT0; nointerpolation float4 at1 : AT1; nointerpolation float2 wide : WIDE; };
// more: how much is kept (under 0: of a tree also drawn from twigs, the rest), its own number, the next height's and side's share; to0, to1: where in the pictures from the lower height, this side and the next, and
// from the next height (way_to), out_: their t; at0, at1: where in
// the image its picture begins, from the lower height, the next one, this side and the next. All of a tree at one level: worked out here once, not in every pixel
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(0, 0), float2(1, 0), float2(1, 1), float2(0, 0), float2(1, 1), float2(0, 1) };
    Stand t = stand_of(trees[iid]);
    Sight s = sight_of(t, p.eye.xyz);
    float2 q = Q[vid % 6u];
    float low = crown_low(s), thin = min(1.6 / s.size.x, 1.0);
    bool sunk = t.sunk;
    float cut = sunk ? min(low, crown_low(s, 13.0 * forest.sea.y / (t.tall * t.scale))) : low; // (the layer lies over its lower part, 15 m and more times sea.y high)
    if (vid >= 6u && sunk) { // its trunk lies under the other crowns
        VOut none; none.pos = float4(0, 0, -1, 1); none.uv = 0.0; none.v = 0.0; none.what = 0u; none.more = 0.0; none.to0 = 0.0; none.to1 = 0.0; none.out_ = 0.0; none.at0 = 0.0; none.at1 = 0.0; none.wide = 0.0;
        return none;
    }
    if (vid < 6u) q = float2(0.5 + (q.x - 0.5) * 0.01 * floor(forest.has[t.pine].w), q.y * cut); // its own width, not its kind's widest
    else q = float2(0.5 + (q.x - 0.5) * thin, lerp(low, 1.0, q.y));
    float3 at = t.foot + float3(0, 0.5 * t.scale * t.tall, 0) + s.right * ((2.0 * q.x - 1.0) * s.size.x) + s.up * ((1.0 - 2.0 * q.y) * s.size.y);
    at.xz += blow_of(t, forest.blown.x).lean * leaning(q.y, low);
    VOut o;
    o.uv = q;
    o.v = at - p.eye.xyz;
    // from above one sees its top, not its middle: that much nearer for the depth alone (the layer cut straight through crowns on a slope; the user, 2026-12-29)
    float3 mid = t.foot + float3(0, 0.5 * t.scale * t.tall, 0) - p.eye.xyz;
    o.pos = clip_of(p.eye.xyz + o.v * (1.0 - min(0.4 * t.scale * t.tall * s.e.x * s.e.x / length(mid), 0.5)));
    o.what = TREE | 3u << 28 | iid;
    o.more = float4(t.rest ? -t.keep : t.keep, float(t.own), s.high, s.over);
    Way a = way_to(s, false, false), b = way_to(s, true, false), c = way_to(s, false, true), d = way_to(s, true, true);
    o.to0 = float4(a.c + a.x * q.x + a.y * q.y, b.c + b.x * q.x + b.y * q.y);
    o.to1 = float4(c.c + c.x * q.x + c.y * q.y, d.c + d.x * q.x + d.y * q.y);
    o.out_ = float2(a.t, c.t);
    int l = level_of(s, pixel_at(max(dot(t.foot - p.eye.xyz, p.forward.xyz), 1.0)));
    float2 wide = float2(CELL >> l), first = float2(level_at(l));
    o.at0 = float4(first + float2(cell_at(t.pine, s.turn, s.up_)) * wide, first + float2(cell_at(t.pine, s.next, s.up_)) * wide);
    o.at1 = float4(first + float2(cell_at(t.pine, s.turn, s.up_ + 1)) * wide, first + float2(cell_at(t.pine, s.next, s.up_ + 1)) * wide);
    o.wide = wide;
    return o;
}
[shader("fragment")]
uint2 fs_main(VOut i) : SV_Target {
    float keep = abs(i.more.x);
    if (keep < 1.0 && (grain(i.pos.xy + 17.0) < keep) == (i.more.x < 0.0)) discard;
    // while it goes over from one picture to the next: each pixel from one of them, as often as its share
    bool high = i.more.z > 0.0 && (i.more.z >= 1.0 || grain(i.pos.xy + 37.0) < i.more.z), over = i.more.w > 0.0 && (i.more.w >= 1.0 || grain(i.pos.xy + float2(59.0, 11.0)) < i.more.w);
    float4 to = high ? i.to1 : i.to0;
    float4 at = high ? i.at1 : i.at0;
    float2 uv = (over ? to.zw : to.xy) + float2(0.0, (high ? i.out_.y : i.out_.x) * saturate(4.0 * i.uv.y));
    if (any(uv <= 0.0) || any(uv >= 1.0)) discard;
    if (pictures.SampleLevel(((over ? at.zw : at.xy) + clamp(uv * i.wide, 0.5, i.wide - 0.5)) / float2(3840.0, 2080.0), 0.0).r <= grain(i.pos.xy + own_grain(uint(i.more.y)))) discard;
    return uint2(i.what, asuint(length(i.v)));
}
