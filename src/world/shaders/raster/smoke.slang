// The fires' smoke (2026-12-29; ../../shared/effect/smoke.glsl): each a strip along its stream, turned to the eye, over the shaded picture before the
// eye's passes. Only the pixels it covers cost anything. Its light: the sun's and the sky's, worked out at the strip's corners. The upscaler treats it as it does
// the flames and sparks: its pixels are marked, their history held to the frame's own colours
import glsl;
#include "../../../shared/effect/campfire.glsl"
#include "../../../shared/effect/smoke.glsl"
#include "../../../shared/effect/fog.glsl"
struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 air;    // over a land: x its haze, y its reach (m; 0: no land)
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;
struct Smoke_Block { // world/fire.odin's
    float4 place[32]; // the fire's foot, w: its own number (-1: no smoke)
    Smoke smoke[32];
};
[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] ConstantBuffer<Smoke_Block> block;
[[vk::binding(2, 0)]] ConstantBuffer<Fog> fog;
#include "../lib/light.slang"
[[vk::binding(3, 0)]] ConstantBuffer<Light> light;
[[vk::binding(4, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(5, 0)]] StructuredBuffer<float4> sky_map;
#include "../lib/land_air.slang"
#include "../lib/upscale.slang"
[[vk::binding(6, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_a;
[[vk::binding(7, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_b;
static const int PIECES = 48;
struct VOut { float4 pos : SV_Position; float2 at : AT; float3 x : PLACE; float3 light : LIGHT; float3 air : AIR; float sunny : SUNNY; float along : ALONG; nointerpolation uint k : K; };

[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint k : SV_InstanceID) {
    static const float2 Q[6] = { float2(-1, 0), float2(1, 0), float2(1, 1), float2(-1, 0), float2(1, 1), float2(-1, 1) };
    VOut o;
    o.pos = float4(0, 0, -1, 1); o.at = 0.0; o.x = 0.0; o.light = 0.0; o.air = 0.0; o.sunny = 0.0; o.along = 0.0; o.k = k;
    float4 foot = block.place[k];
    if (foot.w < 0.0) return o;
    Smoke s = block.smoke[k];
    float2 q = Q[vid % 6u];
    float u = (float(vid / 6u) + q.y) / float(PIECES), h = s.form.w * u * sqrt(u), t = p.size_time.z; // (shorter pieces low down)
    float3 base = foot.xyz + float3(0, s.form.x, 0), a = base + smoke_axis(s, h, t, foot.w);
    float r = 1.5 * smoke_radius(s, h) + 0.2; // (its way over some length: across a sharp bend its pieces had lain over one another)
    float3 way = normalize(smoke_axis(s, h + r, t, foot.w) - smoke_axis(s, max(h - r, 0.0), t, foot.w));
    float3 to = a - p.eye.xyz, side = cross(way, to);
    o.along = smoothstep(0.3, 0.75, length(side) / max(length(to), 1e-3)); // seen along itself it folds back over itself
    side = normalize(side + p.right.xyz * 1e-4 * length(to));
    o.at = float2(q.x, h);
    o.sunny = 0.4 * q.x * SMOKE_WIDE * dot(side, light.sun.xyz); // its side towards the sun is the brighter one
    o.x = a + side * (q.x * SMOKE_WIDE * smoke_radius(s, h));
    float3 v = o.x - p.eye.xyz;
    float z = dot(v, cross(p.up.xyz, p.right.xyz)); // (p.forward is moved by the upscaler's part of a pixel: right.w, up.w)
    float2 px = float2(dot(v, p.right.xyz), -dot(v, p.up.xyz)) * p.forward.w + z * (float2(-p.right.w * p.size_time.x, -p.up.w * p.size_time.y) / p.size_time.y);
    o.pos = float4(px.x * p.size_time.y / p.size_time.x, px.y, 0.5 * z, z);
    // small drops: most of the sun's light goes on past them, the more the smoke scatters it again the more evenly
    float dist = length(to);
    float3 d = to / dist;
    float g = 0.55, c = dot(d, light.sun.xyz), on = (1.0 - g * g) / (12.566371 * pow(1.0 + g * g - 2.0 * g * c, 1.5));
    float3 own = s.albedo.rgb * (light.sun_light.rgb * (0.6 * on + 0.09) + light.sh[0].rgb * 0.282095);
    if (p.air.y > 0.0) {
        float3 through = land_air(p.eye.xyz, d, dist, p.air.x, p.air.y);
        o.air = sky_air(normalize(float3(d.x, max(d.y, 0.0), d.z))) * (1.0 - through);
        own *= through;
    }
    if ((p.counts.z & 128u) != 0u) own *= fog_through(fog, p.eye.y, d.y, dist);
    o.light = own * light.display.y;
    o.air *= light.display.y;
    return o;
}
[shader("fragment")]
float4 fs_main(VOut i) : SV_Target {
    uint4 v = vis[uint(i.pos.y) * uint(p.size_time.x) + uint(i.pos.x)];
    float3 to = i.x - p.eye.xyz;
    float dist = length(to);
    if (v.y != 0xffffffffu && asfloat(v.x & 0x7fffffffu) < dist) discard;
    Smoke s = block.smoke[i.k];
    float r = smoke_radius(s, i.at.y), px = 2.0 * dist / (p.forward.w * p.size_time.y);
    float depth = smoke_depth(s, i.at.x * SMOKE_WIDE, i.at.y, p.size_time.z, block.place[i.k].w, px);
    depth *= i.along * saturate(length(to.xz) / (2.0 * r)) / max(length(to.xz) / dist, 0.3); // (nothing pops when the eye goes through it; seen from below or above the way through it is longer)
    float a = 1.0 - exp(-depth);
    if (a > 0.04) {
        uint2 q = uint2(i.pos.xy);
        if ((p.counts.z & 256u) != 0u) { uint2 m = note_a[q]; note_a[q] = uint2(m.x, m.y | NOTE_BY_SPARK); }
        if ((p.counts.z & 512u) != 0u) { uint2 m = note_b[q]; note_b[q] = uint2(m.x, m.y | NOTE_BY_SPARK); }
    }
    return float4((i.light * (1.0 + i.sunny) + i.air) * a, a);
}
