// The meadow's blades in the preview (lib/grass_blade.slang)
#include "wood.slang"
#define GRASS wood.grass
#include "../lib/grass_blade.slang"
[[vk::binding(6, 0)]] StructuredBuffer<uint4> blades;
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation uint what : WHAT; };
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID) {
    Blade b = blade_point(blades[(3u - PARTS) * MOST_BLADES + vid / BLADE_POINTS], vid % BLADE_POINTS);
    VOut o;
    o.pos = clip_of(b.at); o.at = b.up_across; o.what = IS_GRASS | b.what;
    return o;
}
[shader("fragment")]
uint fs_main(VOut i) : SV_Target { return blade_bits(i.what, i.at); }
