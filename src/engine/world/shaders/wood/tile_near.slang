// Those cells' blades, straight from the piece's list. Each leaves at its own distance between ends.x and ends.y, over the very picture of itself
#include "wood.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint4> blades;
[[vk::binding(7, 0)]] StructuredBuffer<uint4> cells;
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation uint what : WHAT; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID) {
    static const uint POINTS = 6u * PARTS - 3u;
    uint n = vid / POINTS;
    uint4 c = cells[(PARTS == 3 ? 0u : CELLS_MOST) + n / uint(TILE_BLADES)], b = blades[c.z * uint(TILE_BLADES) + n % uint(TILE_BLADES)];
    VOut o;
    o.pos = 0.0; o.at = 0.0; o.what = 0u;
    if (b.w == 0u) return o;
    float2 of = float2(int2(c.xy) - int2(int(c.z) % TILE_CELLS, int(c.z) / TILE_CELLS)) * wood.meadow.blade.z;
    float3 foot = float3(asfloat(b.x) + of.x, 0.0, asfloat(b.z) + of.y);
    if (length(foot - p.eye.xyz) > lerp(wood.meadow.ends.x, wood.meadow.ends.y, field_part(field_mix(uint2(n % uint(TILE_BLADES), c.z)).x))) return o;
    Blade_Corner k = blade_corner(wood.meadow, b.w, vid % POINTS);
    o.pos = clip_of(foot + k.at); o.at = k.on; o.what = k.what;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target { return blade_pixel(i.what, i.at); }
