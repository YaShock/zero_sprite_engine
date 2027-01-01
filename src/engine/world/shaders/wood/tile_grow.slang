// The piece's blades: a cell's in its places of the list
#define TILED
#include "meadow_host.slang"
[[vk::binding(6, 0)]] RWStructuredBuffer<uint4> blades;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    Meadow m = wood.meadow;
    int2 c = int2(id.xy);
    uint2 h = field_mix(uint2(c) + 77u);
    for (uint i = 0u; i < uint(TILE_BLADES); i++) {
        uint2 a = field_mix(h + i * 7919u);
        blades[uint(c.y * TILE_CELLS + c.x) * uint(TILE_BLADES) + i] = i < uint(m.blade.y) ? meadow_blade(m, (float2(c) + field_parts(a)) * m.blade.z, a, 1.0) : 0u;
    }
}
