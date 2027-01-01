// 2026-12-19: each surface cell's light (lib/gi_cells.slang) averaged with its 8 neighbours on its
// face, level and slab, those made on its plane, by a tent (1 2 1) times the rays each holds: a
// cell's own 128 rays leave ~10% noise a cell at a low sun (sunlit and shaded hits), seen as
// cell-sized blotches; this keeps nothing between frames (the cells keep it), so it can't lag
#include "lib/gi_common.slang"

[[vk::binding(27, 0)]] StructuredBuffer<uint> gc_list; // gi_cells_due's

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= gc_list[3]) return;
    uint s = gc_list[4u + id.x];
    uint4 m = gc_meta[s];
    float4 pt = gc_point[s];
    float3 nq = unpack_normal(asuint(pt.w));
    Cell_Frame f = gc_frame_at(pt.xyz, nq, float(m.y & 255u), m.y > 255u);
    float tol = 0.03 + 0.1 * f.size;
    float3 sum = 0.0; float wsum = 0.0, rays = 0.0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        uint o = (x == 0 && y == 0) ? s : gc_find(gc_key(m.x, m.z, float(m.y & 255u), int(m.w), f.c + int2(x, y), m.y > 255u), false, m.x, f);
        if (o == NONE) continue;
        float4 l = gc_light[o];
        if (l.w <= 0.0) continue;
        if (o != s && abs(dot(gc_point[o].xyz - pt.xyz, nq)) > tol) continue;
        float w = float((2 - abs(x)) * (2 - abs(y))) * l.w;
        sum += w * l.rgb; wsum += w; rays += l.w;
    }
    gc_smooth[s] = wsum > 0.0 ? float4(sum / wsum, rays) : 0.0;
}
