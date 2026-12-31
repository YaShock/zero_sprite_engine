// E4 (2026-12-22): the fires' sparks (../shared/effect/sparks.glsl) over the shaded frame: a group a
// spark, which works out where it was a shutter's time ago and is now, and adds its streak to the pixels
// it crosses; nothing is done for the others. Its light is shared out over the pixels it covers, however
// thin it is (a bit of 1 mm is under a pixel past ~1 m), so it dims with the distance as it should. It
// sends no light to the scene (one light a fire: the user). (Two streaks on one pixel in one frame: one of
// them can be lost there, not seen.)
import glsl;
#include "../../shared/effect/sparks.glsl"
#include "../../shared/effect/fog.glsl"

struct Push {
    float4 size_time; // w: the frame's exposure (world.odin)
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

struct Spark_Block { // world/fire.odin's
    uint4 count;      // x fires, y the most sparks of one, z the drawn flames' gain (float bits)
    float4 place[32]; // the flames' foot, w: 1 with sparks
    Sparks sparks[32];
};
[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] StructuredBuffer<uint4> vis;
#include "lib/upscale.slang"
[[vk::binding(4, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_a; // E5: marked where a spark is, for the upscaler (scene_shade's)
[[vk::binding(5, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_b;
[[vk::binding(2, 0)]] ConstantBuffer<Spark_Block> block;
[[vk::binding(3, 0)]] ConstantBuffer<Fog> fog;

static const float3 LUM = float3(0.2126, 0.7152, 0.0722);

bool on_screen(float3 x, out float2 px, out float z) {
    float3 v = x - p.eye.xyz;
    z = dot(v, cross(p.up.xyz, p.right.xyz)); // (p.forward is moved by the upscaler's part of a pixel: right.w, up.w)
    px = 0.0;
    if (z < 0.2) return false;
    px = 0.5 * (float2(dot(v, p.right.xyz), -dot(v, p.up.xyz)) * (p.forward.w / z) * p.size_time.y + (1.0 - float2(p.right.w, p.up.w)) * p.size_time.xy);
    return true;
}

// scene_shade's alpha with the fires' share grown by a spark's light (l of the pixel's l0 + l): eye_apply
// leaves the fires' part out of the night's exposure and look
float with_fire(float a, float l0, float l) {
    float s = 0.0, oct = 0.0;
    bool surface = a <= -30000.0;
    if (surface) s = saturate((a + 60000.0) / 25000.0);
    else if (a <= -5.0 && a > -32.0) return a; // the moon
    else if (a < -32.0) { oct = floor(log2(-a / 64.0) + 1e-4); s = saturate((-a / 64.0 * exp2(-oct) - 1.0) / 0.998); }
    else oct = floor(saturate(a) * 7.0 + 0.5);
    s = saturate((s * l0 + l) / max(l0 + l, 1e-30));
    return surface ? -60000.0 + 25000.0 * s : -64.0 * exp2(oct) * (1.0 + 0.998 * s);
}

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 group: SV_GroupID, uint lane: SV_GroupIndex) {
    uint i = group.x / block.count.y, k = group.x % block.count.y;
    if (i >= block.count.x || block.place[i].w == 0.0 || float(k) >= block.sparks[i].birth.x + block.sparks[i].pop.x) return;
    Sparks f = block.sparks[i];
    float age, life; float4 a, b, pop;
    if (!sp_alive(f, k, i, p.size_time.z, age, life, a, b, pop)) return;
    float3 x1 = block.place[i].xyz + sp_at(f, age, a, b, pop), x0 = block.place[i].xyz + sp_at(f, max(age - f.look.y, 0.0), a, b, pop);
    float2 p0, p1; float z0, z1;
    if (!on_screen(x0, p0, z0) || !on_screen(x1, p1, z1)) return;
    float r = 0.5 * f.look.x * 0.5 * p.forward.w * p.size_time.y / z1, w = max(r, 0.7); // (pixels: its own radius, the drawn one)
    bool marked = (p.counts.z & 768u) != 0u; // (E5: the upscaler told of the pixels round it too)
    float rim = marked ? 3.0 : 1.0;
    float2 lo = max(floor(min(p0, p1) - w - rim), 0.0), hi = min(ceil(max(p0, p1) + w + rim), p.size_time.xy);
    if (any(hi <= lo)) return;
    uint2 at = uint2(lo), box = min(uint2(hi - lo), 256u);
    float2 along = p1 - p0;
    float len = length(along);
    float3 d = x1 - p.eye.xyz;
    float dist = length(d);
    float3 light = sp_glow(f, age, life, b) * (3.1415927 * r * r / (3.1415927 * w * w + 2.0 * w * len)) * asfloat(block.count.z);
    if ((p.counts.z & 128u) != 0u) light *= fog_through(fog, p.eye.y, d.y / dist, dist);
    light *= p.size_time.w;
    for (uint n = lane; n < box.x * box.y; n += 64u) {
        uint2 q = at + uint2(n % box.x, n / box.x);
        float2 v = float2(q) + 0.5 - p0;
        float cover = w + 0.5 - length(v - along * saturate(dot(v, along) / max(len * len, 1e-6)));
        if (cover <= -2.0 || (cover <= 0.0 && !marked)) continue;
        uint4 s = vis[q.y * uint(p.size_time.x) + q.x];
        if (s.y != 0xffffffffu && asfloat(s.x & 0x7fffffffu) < dist) continue; // behind something
        uint mark = cover > 0.0 ? NOTE_SPARK : NOTE_BY_SPARK;
        if ((p.counts.z & 256u) != 0u) { uint2 m = note_a[q]; note_a[q] = uint2(m.x, m.y | mark); }
        if ((p.counts.z & 512u) != 0u) { uint2 m = note_b[q]; note_b[q] = uint2(m.x, m.y | mark); }
        if (cover <= 0.0) continue;
        cover = min(cover, 1.0);
        float4 h = frame_image[q];
        float3 add = light * cover;
        frame_image[q] = float4(min(h.rgb + add, 60000.0), with_fire(h.a, dot(max(h.rgb, 0.0), LUM), dot(add, LUM)));
    }
}
