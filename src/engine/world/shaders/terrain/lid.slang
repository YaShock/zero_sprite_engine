// Way A: the lid, drawn; out: how far off it is. Its walls: where a ring begins, down from its lid, so a ray that passes over the
// finer ring's lid and under this one's is met there
#include "ground.slang"
[[vk::binding(2, 0)]] Buffer<float> lid;
[[vk::binding(3, 0)]] Buffer<uint4> tiles; // ring, x, z (in tiles of 8 x 8 squares), 0 or 1 + the wall's side
struct VOut { float4 pos : SV_Position; float3 at : AT; };
static const float NEAR = 0.05;
static const uint2 QUAD[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };
float4 clip_of(float3 w) {
    float3 v = w - p.eye.xyz;
    float2 size = p.size_time.xy;
    float z = dot(v, p.forward.xyz);
    return float4(dot(v, p.right.xyz) * p.forward.w * size.y / size.x - 2.0 * p.right.w / size.x * z, -dot(v, p.up.xyz) * p.forward.w - 2.0 * p.up.w / size.y * z, NEAR, z);
}
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint4 T = tiles[iid];
    uint quad = vid / 6u;
    uint2 c = QUAD[vid % 6u], v = T.yz * 8u + uint2(quad % 8u, quad / 8u) + c;
    float drop = 0.0;
    VOut o;
    if (T.w > 0u) { // a wall along one side of the tile
        if (quad >= 8u) { o.pos = float4(0, 0, -1, 1); o.at = 0.0; return o; }
        uint along = quad + c.x;
        v = T.yz * 8u + (T.w == 1u ? uint2(0, along) : T.w == 2u ? uint2(8, along) : T.w == 3u ? uint2(along, 0) : uint2(along, 8));
        drop = c.y == 1u ? 4000.0 : 0.0;
    }
    float s = cell_of(int(T.x));
    o.at = float3((float(v.x) * 8.0 - 512.0) * s, lid[T.x * 129u * 129u + v.y * 129u + v.x] - drop, (float(v.y) * 8.0 - 512.0) * s);
    o.pos = clip_of(o.at);
    return o;
}
[shader("fragment")]
float fs_main(VOut i) : SV_Target { return length(i.at - p.eye.xyz); }
