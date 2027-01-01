// S0c brick build, step 1: for every cell of every prototype's grid, the shapes' distance at
// its middle; where a surface may cross the cell (|d| within half its diagonal) it gets the
// next brick number, else EMPTY and |d| in millimetres. One thread a cell.
#define NO_TOP
#include "lib/scene.slang"

struct Push {
    uint4 counts; // cells in all, grids, threads per dispatch row, the pad (float bits; bricks.odin)
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] StructuredBuffer<Shape> shapes;
[[vk::binding(1, 0)]] StructuredBuffer<float4> planes;
[[vk::binding(2, 0)]] StructuredBuffer<Grid> grids;
[[vk::binding(3, 0)]] RWStructuredBuffer<uint2> cells; // y: written by brick_fill
[[vk::binding(4, 0)]] RWStructuredBuffer<uint> brick_cell; // per brick: its cell; those without distances from the end
[[vk::binding(5, 0)]] RWStructuredBuffer<uint> counter;    // [0]: bricks with distances handed out, [5]: without

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint cell = id.y * p.counts.z + id.x;
    if (cell >= p.counts.x) return;
    uint k = grid_of_cell(grids, p.counts.y, cell);
    if (k == NONE) return;
    Grid G = grids[k];
    float3 mid = G.lo + (float3(cell_coords(G, cell)) + 0.5) * G.cell;
    float d = 1e30;
    for (uint i = 0; i < G.shape_count; i++) {
        Shape s = shapes[G.first_shape + i];
        if (point_box_dist(mid, s.lo, s.hi) > max(d, 0.0)) continue;
        d = min(d, shape_dist(s, mid));
    }
    // a convex shape's bound and a union's are never above the true distance: this keeps
    // every cell a surface crosses (and some it does not)
    if (abs(d) <= 0.8660254 * G.cell + 0.5 * G.voxel + asfloat(p.counts.w)) {
        uint b;
        InterlockedAdd(counter[G.distances != 0u ? 0u : 5u], 1u, b);
        cells[cell] = uint2(G.distances != 0u ? b : b | UNSAMPLED, 0);
        brick_cell[G.distances != 0u ? b : p.counts.x - 1u - b] = cell;
    } else { // empty: how far its middle is from any surface (mm), for skipping open space
        cells[cell] = uint2(EMPTY | uint(min(abs(d) * 1000.0, 2e9)), 0);
    }
}
