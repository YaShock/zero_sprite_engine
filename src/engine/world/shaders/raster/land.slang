// The large ground's triangles (lib/land.slang; src/engine/world/land.odin): squares of 32 x 32 of a ring's own, into the ids as (GROUND, its distance)
static const uint GROUND = 0xfffffffeu; // lib/scene.slang's
struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] Sampler2D<float> heights;
[[vk::binding(1, 0)]] Buffer<int4> tiles; // ring, x, z (tiles), 0 or 1 + a side: a low wall where the ring begins
#include "../lib/land_block.slang"
[[vk::binding(2, 0)]] ConstantBuffer<Land_Block> land;
#ifdef LAND_FOREST
#define LAND_RAISED
#endif
#include "../lib/land.slang"
#ifdef LAND_FOREST
#define FOREST_AT 3
#define FOREST_LAYER
[[vk::binding(4, 0)]] Texture2D<uint> canopy;
#include "../forest/forest.slang"
float raised(int ring, int2 i, float2 at, float h) {
    float3 v = float3(at.x, h, at.y) - p.eye.xyz;
    bool far_ = ring >= LAYER_FIRST && length(v) >= forest.steps.z;
    if (!far_ && (forest.sea.x == 0.0 || length(v) < forest.sea.z)) return 0.0;
    // the canopy, not its crowns: these points stand further apart than trees do (each its own height: crumpled, with teeth along
    // the edges; the user, 2026-12-28). The crowns are in its colour (forest_resolve.slang). Lower towards an edge, where trees stay longer
    float4 c = ring_canopy(min(max(ring, LAYER_FIRST) + 2, RINGS - 1), at);
    return c.y > 0.0 ? c.x * max(far_ ? smoothstep(0.1, 0.6, c.y) * change(v, c.y) : 0.0, forest.sea.y * sea_at(v, c.y, c.w)) : 0.0;
}
#endif

static const float NEAR = 0.05;
static const int TILE = 32;
struct VOut { float4 pos : SV_Position; float3 v : AT; }; // v: from the eye
static const int2 QUAD[6] = { int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1) };

[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    int4 T = tiles[iid];
    int quad = int(vid / 6u), ring = T.x;
    int2 v = T.yz * TILE + int2(quad % TILE, quad / TILE) + QUAD[vid % 6u];
    VOut o;
    float drop = 0.0;
    if (T.w > 0) {
        if (quad >= TILE) { o.pos = float4(0, 0, -1, 1); o.v = 0.0; return o; }
        int2 c = QUAD[vid % 6u];
        int along = quad + c.x;
        v = T.yz * TILE + (T.w == 1 ? int2(0, along) : T.w == 2 ? int2(TILE, along) : T.w == 3 ? int2(along, 0) : int2(along, TILE));
        drop = float(c.y) * cell_of(ring);
    }
    int2 i = v * step_of(ring);
    float2 at = place(ring, i);
    o.v = float3(at.x, vertex(ring, i) - drop, at.y) - p.eye.xyz;
    float z = dot(o.v, cross(p.up.xyz, p.right.xyz)); // (raster/outline.slang's clip_of)
    float2 size = p.size_time.xy;
    o.pos = float4(dot(o.v, p.right.xyz) * p.forward.w * size.y / size.x - p.right.w * z, -dot(o.v, p.up.xyz) * p.forward.w - p.up.w * z, NEAR, z);
    return o;
}
[shader("fragment")]
uint2 fs_main(VOut i) : SV_Target {
    if (length(i.v.xz) > land.reach) discard;
    return uint2(GROUND, asuint(length(i.v)));
}
