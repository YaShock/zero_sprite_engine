// Way C1 on the ground that follows and changes: tiles of 32 x 32 squares, ring and place in world numbers
#ifdef FOREST // the ground raised into the forest's layer (forest.slang)
#define LAND_RAISED
#define CANOPY
#include "forest.slang"
float raised(int ring, int2 i, float2 at, float h) {
    float2 c = canopy_stored(ring, i);
    return c.x > 0.0 ? c.x * change(float3(at.x, h, at.y) - p.eye.xyz, c.y) : 0.0;
}
[[vk::binding(2, 0)]]
#else
#include "live_ground.slang"
[[vk::binding(1, 0)]]
#endif
Buffer<int4> tiles; // ring, x, z (tiles), 0 or 1 + a side: a low wall where the ring begins
static const int TILE = 32;
struct VOut { float4 pos : SV_Position; float3 at : AT; };
static const int2 QUAD[6] = { int2(0, 0), int2(1, 0), int2(1, 1), int2(0, 0), int2(1, 1), int2(0, 1) };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    int4 T = tiles[iid + uint(p.more.x)];
    int quad = int(vid / 6u), ring = T.x;
    int2 v = T.yz * TILE + int2(quad % TILE, quad / TILE) + QUAD[vid % 6u];
    VOut o;
    float drop = 0.0;
    if (T.w > 0) {
        if (quad >= TILE) { o.pos = float4(0, 0, -1, 1); o.at = 0.0; return o; }
        int2 c = QUAD[vid % 6u];
        int along = quad + c.x;
        v = T.yz * TILE + (T.w == 1 ? int2(0, along) : T.w == 2 ? int2(TILE, along) : T.w == 3 ? int2(along, 0) : int2(along, TILE));
        drop = float(c.y) * cell_of(ring);
    }
    int2 i = v * step_of(ring);
    float2 at = place(ring, i);
    o.at = float3(at.x, vertex(ring, i) - drop, at.y);
    o.pos = clip_of(o.at);
    return o;
}
[shader("fragment")]
float fs_main(VOut i) : SV_Target { if (cut_off(i.at)) discard; return length(i.at - p.eye.xyz); }
