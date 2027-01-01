// The meadow's pixels (after scene_resolve_forest): what of the sun's light (over pi) and of the sky's they give back, into faces, where a tree's pixel has its own: a
// blade's then is shaded as a tree's; the ground's, where no layer of the forest lies over it, scene_shade takes for its share of grass. A pass of its own: in scene_shade it took twice as long
#include "../lib/halves.slang"
#include "push.slang"
#define FOREST_AT 0
#include "forest.slang"
[[vk::binding(1, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(2, 0)]] RWStructuredBuffer<uint4> faces;
[[vk::binding(3, 0)]] ConstantBuffer<Light> light;
[[vk::binding(4, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(5, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(6, 0)]] Sampler2DArray<float4> map;
[[vk::binding(7, 0)]] StructuredBuffer<float4> means;
#include "../lib/light.slang"
#include "../lib/meadow_light.slang"
#include "../lib/meadow_map.slang"
#include "../lib/meadow_field.slang"
static const uint GROUND = 0xfffffffeu; // lib/scene.slang's, and:
float3 unpack_normal(uint v) {
    float2 e = float2(v & 0xffffu, v >> 16) / 65535.0 * 2.0 - 1.0;
    float3 n = float3(e, 1.0 - abs(e.x) - abs(e.y));
    if (n.z < 0.0) n.xy = (1.0 - abs(n.yx)) * select(n.xy >= 0.0, float2(1.0), float2(-1.0));
    return normalize(n);
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    uint i = id.y * uint(size.x) + id.x;
    uint4 v = vis[i];
    bool ground = v.y == GROUND;
    if (!ground && (v.y & 0xffffu) != TREE_OBJECT) return;
    uint4 wood = faces[i];
    if (ground ? (wood.w & 255u) != 0u || meadow(float((wood.w >> 8) & 255u) / 255.0) <= 0.0 : (wood.x & 0x80000000u) == 0u) return;
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y), n = unpack_normal(v.w), L = light.sun.xyz;
    if (n.y < 0.0) n = -n;
    float t = asfloat(v.x & 0x7fffffffu), turn = grain(float2(id.xy));
    float2 at = p.eye.xz + d.xz * t, rise = -n.xz / n.y;
    Both o;
    if (ground) o = field_seen(forest.grass, map, at, d, rise, L, 2.0 * t / (p.forward.w * size.y), 1.0, turn);
    else {
        o = field_blade(forest.grass, map, wood.x & 0x1fffffffu, float3(at.x, half_read(wood.y), at.y), d, rise, L, t, turn);
        o.sun *= float((wood.y >> 16) & 255u) / 255.0; o.sky *= float(wood.y >> 24) / 255.0;
    }
    float3 a = o.sky / max(pbr_sh(n, 0), 1e-9), b = o.sun * 0.31830989; // (a: as a colour the sky's light falls on)
    faces[i].xyz = uint3(half_write(a.r) | half_write(a.g) << 16, half_write(a.b) | half_write(b.r) << 16, half_write(b.g) | half_write(b.b) << 16);
}
