// Way C: the ground as triangles, a vertex every p.more.x points (the nearest ring: p.more.w); near a ring's rim its vertices go
// over to the next ring's own triangles, so the two meet without a gap
#include "ground.slang"
[[vk::binding(2, 0)]] Buffer<uint4> tiles; // ring, x, z (in tiles of TILE x TILE squares), 0 or 1 + a side: a low wall there, where the ring begins (behind the pinholes
// that rounding leaves between a fine edge and a coarse one)
static const uint TILE = 32;
struct VOut { float4 pos : SV_Position; float3 at : AT; };
static const float NEAR = 0.05;
static const uint2 QUAD[6] = { uint2(0, 0), uint2(1, 0), uint2(1, 1), uint2(0, 0), uint2(1, 1), uint2(0, 1) };
float4 clip_of(float3 w) {
    float3 v = w - p.eye.xyz;
    float2 size = p.size_time.xy;
    float z = dot(v, p.forward.xyz);
    return float4(dot(v, p.right.xyz) * p.forward.w * size.y / size.x - 2.0 * p.right.w / size.x * z, -dot(v, p.up.xyz) * p.forward.w - 2.0 * p.up.w / size.y * z, NEAR, z);
}
float point_at(int ring, int2 i) { i = min(i, N - 1); return heights.Load(int3(i.x, ring * N + i.y, 0)); }
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    uint4 T = tiles[iid];
    uint quad = vid / 6u;
    int ring = int(T.x), q = int(ring == 0 ? p.more.w : p.more.x);
    int2 v = int2(T.yz * TILE + uint2(quad % TILE, quad / TILE) + QUAD[vid % 6u]);
    VOut o;
    float drop = 0.0;
    if (T.w > 0u) {
        if (quad >= TILE) { o.pos = float4(0, 0, -1, 1); o.at = 0.0; return o; }
        uint2 c = QUAD[vid % 6u];
        uint along = quad + c.x;
        v = int2(T.yz * TILE + (T.w == 1u ? uint2(0, along) : T.w == 2u ? uint2(TILE, along) : T.w == 3u ? uint2(along, 0) : uint2(along, TILE)));
        drop = float(c.y) * cell_of(ring);
    }
    int2 i = v * q;
    float s = cell_of(ring);
    float2 at = float2(i - N / 2) * s;
    float h = point_at(ring, i), w = share_of(ring, plan(at));
    if (w > 0.0) {
        int wide = 2 * int(p.more.x); // the next ring's square, in this ring's points
        int2 a = i / wide * wide, r = i - a, b = (a - N / 2) / 2 + N / 2;
        float u = float(r.x) / float(wide), k = float(r.y) / float(wide);
        int one = int(p.more.x);
        float h00 = point_at(ring + 1, b), h11 = point_at(ring + 1, b + one);
        float side = u >= k ? point_at(ring + 1, b + int2(one, 0)) : point_at(ring + 1, b + int2(0, one));
        h = lerp(h, u >= k ? h00 + u * (side - h00) + k * (h11 - side) : h00 + k * (side - h00) + u * (h11 - side), w);
    }
    o.at = float3(at.x, h - drop, at.y);
    o.pos = clip_of(o.at);
    return o;
}
[shader("fragment")]
float fs_main(VOut i) : SV_Target { return length(i.at - p.eye.xyz); }
