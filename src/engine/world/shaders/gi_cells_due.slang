// 2026-12-24 (the GI rework's step 1): the cells that trace this frame (gc_due), gathered in a list for
// gi_cells and gi_cells_smooth, so their threads run full: in the table a cell in thirty is seen, one
// or none among the GPU's 32 threads at a time. Frees the cells long unasked for, wakes those gi_wake tells
#include "lib/gi_common.slang"
[[vk::binding(27, 0)]] RWStructuredBuffer<uint> gc_list; // [0-2] their passes' groups, [3] count, then the cells' slots

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint s = id.y * 512u + id.x;
    if (s >= GC_CAP) return;
    if (gc_keys[s] == 0u) return;
    uint frame = uint(gi.cells.z);
    uint asked = gc_asked[s];
    if (asked == 0u) return; // (made this frame, not asked yet)
    uint age = frame - (asked >> 1);
    if (age > GC_KEEP) { gc_keys[s] = 0u; gc_light[s] = 0.0; gc_smooth[s] = 0.0; gc_fast[s] = 0.0; return; }
    float4 l = gc_light[s];
    if (gi.wake.x + gi.wake.y > 0.0 && l.w > GC_WOKEN) { // (also out of view: awake when seen again)
        bool woken = gi.wake.y > 0.5;
        float3 at = gc_world(gc_meta[s].x, gc_point[s].xyz);
        for (uint i = 0u; i < uint(gi.wake.x) && !woken; i++) {
            float3 to = at - gi.spheres[i].xyz;
            woken = dot(to, to) < gi.spheres[i].w * gi.spheres[i].w;
        }
        if (woken) { l.w = GC_WOKEN; gc_light[s] = l; }
    }
    if (age > (gi.wake.z > 0.5 && (asked & 1u) == 0u ? GC_LIVE : 2u)) return;
    if (!gc_due(s, l.w, (asked & 1u) != 0u)) return;
    uint n;
    InterlockedAdd(gc_list[3], 1u, n);
    gc_list[4u + n] = s;
    InterlockedMax(gc_list[0], n / 64u + 1u);
    gc_list[1] = 1u; gc_list[2] = 1u;
}
