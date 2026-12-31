// A fast rotor (2026-12-30; src/world/rotors.odin): a disc over the shaded picture, before the eye's passes, as the smoke. Each point of it
// shows how much of the way its blades went lately lay over it: worked out, not summed up. Lit as the blades are, by the sun and the sky
import glsl;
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
struct Rotor { // world/rotors.odin's Rotor_Gpu
    float4 at, axis, along, look, more;
    float4 bands[4];
    float4 wear[4];
};
struct Rotor_Block { Rotor r[8]; };
[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] ConstantBuffer<Rotor_Block> block;
[[vk::binding(2, 0)]] ConstantBuffer<Fog> fog;
#include "../lib/light.slang"
[[vk::binding(3, 0)]] ConstantBuffer<Light> light;
[[vk::binding(4, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(5, 0)]] StructuredBuffer<float4> sky_map;
#include "../lib/land_air.slang"
#include "../lib/upscale.slang"
[[vk::binding(6, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_a;
[[vk::binding(7, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_b;
static const int SIDES = 64;
static const float PI = 3.14159265;
struct VOut { float4 pos : SV_Position; float3 x : PLACE; nointerpolation uint k : K; };

[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint k : SV_InstanceID) {
    VOut o;
    Rotor r = block.r[k];
    uint c = vid % 3u;
    float a = 2.0 * PI * float(vid / 3u + (c == 2u ? 1u : 0u)) / float(SIDES), R = c == 0u ? 0.0 : (r.at.w + 0.06) / cos(PI / float(SIDES));
    o.x = r.at.xyz + r.axis.xyz * (r.more.x + r.axis.w * R) + R * (cos(a) * r.along.xyz + sin(a) * cross(r.axis.xyz, r.along.xyz));
    float3 v = o.x - p.eye.xyz;
    float z = dot(v, cross(p.up.xyz, p.right.xyz)); // (p.forward is moved by the upscaler's part of a pixel: right.w, up.w)
    float2 px = float2(dot(v, p.right.xyz), -dot(v, p.up.xyz)) * p.forward.w + z * (float2(-p.right.w * p.size_time.x, -p.up.w * p.size_time.y) / p.size_time.y);
    o.pos = float4(px.x * p.size_time.y / p.size_time.x, px.y, 0.5 * z, z);
    o.k = k;
    return o;
}
// The share of the way [d, d + way] behind this point on which a blade `w` to either side of its middle, every `turn` radians, lies
float over_(float d, float way, float w, float turn) {
    float s = 0.0;
    d -= turn * round(d / turn);
    for (int n = -1; n <= 2; n++) s += max(min(d + way, float(n) * turn + w) - max(d, float(n) * turn - w), 0.0);
    return s / way;
}
// The same share for a soft smear, for fast blades: densest in its middle, fading out to both sides, as much of the blade in all (d + way: its front)
float smear(float d, float way, float w) {
    float wide = 1.6 * way + 2.0 * w, x = d + 0.5 * way; // (half as dense as its middle over about the way itself)
    x -= 2.0 * PI * round(x / (2.0 * PI));
    return abs(x) < 0.5 * wide ? 2.0 * w / wide * (1.0 + cos(2.0 * PI * x / wide)) : 0.0;
}
// The upscaler: this pixel's history held to the frame's own colours, as beside a spark
void mark(uint2 c) {
    if ((p.counts.z & 256u) != 0u) { uint2 o = note_a[c]; note_a[c] = uint2(o.x, o.y | NOTE_BY_SPARK); }
    if ((p.counts.z & 512u) != 0u) { uint2 o = note_b[c]; note_b[c] = uint2(o.x, o.y | NOTE_BY_SPARK); }
}
[shader("fragment")]
float4 fs_main(VOut i) : SV_Target {
    Rotor r = block.r[i.k];
    uint4 v = vis[uint(i.pos.y) * uint(p.size_time.x) + uint(i.pos.x)];
    float3 to = i.x - p.eye.xyz;
    float dist = length(to);
    float3 d = to / dist;
    float facing = max(abs(dot(d, r.axis.xyz)), 0.02);
    if (v.y != 0xffffffffu && asfloat(v.x & 0x7fffffffu) < dist - r.more.z * 1.5 * r.more.y / facing) discard; // (the real blades under it: hidden)
    float3 q = i.x - r.at.xyz;
    float2 e = float2(dot(q, r.along.xyz), dot(q, cross(r.axis.xyz, r.along.xyz)));
    float R = length(e), px = 2.0 * dist / (p.forward.w * p.size_time.y), soft = max(px, 0.004);
    float w = 0.0, second = 0.0, m = 0.0;
    float3 albedo = 0.0;
    for (int n = 0; n < 4 && r.wear[n].x >= 0.0; n++) { // the blade's width and colour here: a later band lies over an earlier one
        float4 b = r.bands[n];
        float on = saturate((R - b.x) / soft + 0.5) * saturate((b.y - R) / soft + 0.5);
        if (on <= 0.0) continue;
        float3 its = materials[uint(r.wear[n].x) * 2u].rgb;
        float wide = lerp(b.z, b.w, saturate((R - b.x) / (b.y - b.x))), both = saturate((r.wear[n].y - R) / soft + 0.5);
        w = m > 0.0 ? lerp(w, wide, on) : wide;
        albedo = m > 0.0 ? lerp(albedo, its, on) : its;
        second = m > 0.0 ? lerp(second, both, on) : both;
        m = saturate(m + on);
    }
    float at = atan2(e.y, e.x);
    if (r.wear[0].z > 0.0 && !(v.y != 0xffffffffu && asfloat(v.x & 0x7fffffffu) < dist + 0.1)) { // what a real blade has just left: the upscaler had kept its look there
        float half_way = min((max(w, 0.1) + 0.05) / max(R, 0.1), 1.5), gone = r.wear[0].z + 3.0 * px / max(R, 0.1);
        if (over_(at, gone, half_way, PI) > 0.0) mark(uint2(i.pos.xy));
    }
    if (m <= 0.0) return 0.0;
    float way = r.along.w + px / max(R, 0.01), half_ = min(w / max(R, w), 1.5); // from the blade, ahead of it above 0
    float a = m * over_(at, way, half_, 2.0 * PI) + second * over_(at + PI, way, half_, 2.0 * PI);
    if (r.look.z > 0.0) { // fast: each blade one soft smear where it is in this very frame, over the even haze all of them leave
        float edge_on = 1.0 + r.more.y / (2.0 * max(w, 0.01) * facing); // (seen flat on its edge a blade's thickness counts)
        float soft_ = m * smear(at, way, half_) + second * smear(at + PI, way, half_), even = (m + second) * half_ / PI;
        a = lerp(a, 1.0 - (1.0 - saturate(soft_ * edge_on * r.more.w)) * (1.0 - r.look.w * pow(saturate(even * edge_on), r.look.y)), r.look.z);
    }
    a = saturate(r.look.x * a);
    if (a < 0.004) return 0.0;
    mark(uint2(i.pos.xy)); // it moves as nothing the upscaler knows: no history under it, at any speed (2026-12-30: the disc's rim had trailed)
    float3 N = dot(d, r.axis.xyz) > 0.0 ? -r.axis.xyz : r.axis.xyz;
    float3 c = pbr_ambient(N, -d, 0, albedo, 0.95, 0.0, 0.04);
    if (dot(N, light.sun.xyz) > 0.0) c += pbr_direct(N, -d, light.sun.xyz, light.sun_light.rgb, light.sun_light.w, albedo, 0.95, 0.0, 0.04);
    float3 air = 0.0;
    if (p.air.y > 0.0) {
        float3 through = land_air(p.eye.xyz, d, dist, p.air.x, p.air.y);
        air = sky_air(normalize(float3(d.x, max(d.y, 0.0), d.z))) * (1.0 - through);
        c *= through;
    }
    if ((p.counts.z & 128u) != 0u) c *= fog_through(fog, p.eye.y, d.y, dist);
    return float4((c + air) * light.display.y * a, a);
}
