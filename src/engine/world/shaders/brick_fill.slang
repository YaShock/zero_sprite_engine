// S0c brick build, step 2: one group per brick. The group lists the shapes within a cell of
// the brick (their bounds), then each thread bakes one of the brick's 9³ corner samples: the
// distance, clamped to ± a cell (where the grid has them). The numbers of the shapes within a voxel of the
// brick are its list, and the cell points at it (lib/scene.slang, Grid): rays meet them exactly. Run twice: first
// only counting the lists' entries, for their room.
#define NO_TOP
#include "lib/scene.slang"

struct Push {
    uint4 counts; // bricks, grids, groups per dispatch row, the pad (float bits: the brick's list reaches a voxel + the pad)
    uint4 more;   // the bricks with distances, the cells in all, 1: count the lists' entries alone
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] StructuredBuffer<Shape> shapes;
[[vk::binding(1, 0)]] StructuredBuffer<float4> planes;
[[vk::binding(2, 0)]] StructuredBuffer<Grid> grids;
[[vk::binding(3, 0)]] StructuredBuffer<uint> brick_cell;
[[vk::binding(4, 0)]] [[vk::image_format("r16f")]] RWTexture3D<float> atlas;
[[vk::binding(5, 0)]] RWStructuredBuffer<uint2> cells;
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> lists; // the same buffer: the lists behind the cells
[[vk::binding(7, 0)]] RWStructuredBuffer<uint> counter; // [1]: bricks whose group list overflowed, [2]: the lists' end, [3]: their room's, [4]: lists cut at 255

static const uint LIST_MAX = 512;
groupshared uint list[LIST_MAX];
groupshared uint list_count;

[shader("compute")]
[numthreads(9, 9, 9)]
void main(uint3 group: SV_GroupID, uint3 tid: SV_GroupThreadID, uint li: SV_GroupIndex) {
    uint b = group.y * p.counts.z + group.x;
    if (b >= p.counts.x) return; // the whole group alike
    bool sampled = b < p.more.x;
    uint number = sampled ? b : (b - p.more.x) | UNSAMPLED;
    uint cell = brick_cell[sampled ? b : p.more.y - 1u - (b - p.more.x)];
    Grid G = grids[grid_of_cell(grids, p.counts.y, cell)];
    float3 lo = G.lo + float3(cell_coords(G, cell)) * G.cell, hi = lo + G.cell;
    float reach = G.cell;

    if (li == 0) list_count = 0;
    GroupMemoryBarrierWithGroupSync();
    for (uint i = li; i < G.shape_count; i += SAMPLES * SAMPLES * SAMPLES) {
        Shape s = shapes[G.first_shape + i];
        if (box_box_dist(s.lo, s.hi, lo, hi) <= reach) {
            uint slot;
            InterlockedAdd(list_count, 1u, slot);
            if (slot < LIST_MAX) list[slot] = i;
        }
    }
    GroupMemoryBarrierWithGroupSync();

    if (li == 0) { // the brick's own list: the shapes within a voxel of it
        uint n_near = 0;
        uint n_all = min(list_count, LIST_MAX);
        for (uint j = 0; j < n_all; j++) {
            Shape s = shapes[G.first_shape + list[j]];
            if (box_box_dist(s.lo, s.hi, lo, hi) <= G.voxel + asfloat(p.counts.w)) n_near++;
        }
        if (n_near > 255u) { n_near = 255u; InterlockedAdd(counter[4], 1u); }
        uint first;
        InterlockedAdd(counter[2], n_near, first);
        if (p.more.z == 0u) {
            if (first + n_near > counter[3]) n_near = 0; // (as counted: never)
            uint k = 0;
            for (uint j = 0; j < n_all && k < n_near; j++) {
                Shape s = shapes[G.first_shape + list[j]];
                if (box_box_dist(s.lo, s.hi, lo, hi) <= G.voxel + asfloat(p.counts.w)) lists[first + k++] = list[j];
            }
            cells[cell] = uint2(number, first | (n_near << LIST_SHIFT));
        }
    }
    if (p.more.z != 0u || !sampled) return;

    float3 x = lo + float3(tid) * G.voxel;
    float d = reach;
    uint n = list_count;
    if (n <= LIST_MAX) {
        for (uint j = 0; j < n; j++) {
            Shape s = shapes[G.first_shape + list[j]];
            d = min(d, shape_dist(s, x));
        }
    } else { // too many near: all of them
        if (li == 0) InterlockedAdd(counter[1], 1u);
        for (uint j = 0; j < G.shape_count; j++) {
            Shape s = shapes[G.first_shape + j];
            if (point_box_dist(x, s.lo, s.hi) > max(d, 0.0)) continue;
            d = min(d, shape_dist(s, x));
        }
    }
    uint3 t = brick_origin(b) + tid;
    atlas[t] = clamp(d, -reach, reach);
}
