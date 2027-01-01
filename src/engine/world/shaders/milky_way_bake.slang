// The Milky Way baked once on the sky (lib/milky_way.slang; it is fixed on the sky): eye_apply reads
// it back bilinear (lib/eye.slang's milky_way_map) instead of its noise a sky pixel (0.3-0.67 ms a
// frame at 1440p). The upper half of the sky, azimuth atan2(z, x) over MW_W columns from -pi,
// elevation over MW_H rows from the horizon (0.18 degrees a texel; its finest noise ~0.5 degrees);
// light over MW_GLOW (half floats would lose it), as halves.
#include "lib/halves.slang"
#include "lib/milky_way.slang"
#include "lib/milky_way_map.slang"
[[vk::binding(0, 0)]] RWStructuredBuffer<uint2> mw_map;

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= MW_W || id.y >= MW_H) return;
    float az = (float(id.x) + 0.5) / float(MW_W) * 6.2831853 - 3.14159265;
    float el = (float(id.y) + 0.5) / float(MW_H) * 1.5707963;
    float3 c = milky_way(float3(cos(el) * cos(az), sin(el), cos(el) * sin(az))) / MW_GLOW;
    mw_map[id.y * MW_W + id.x] = uint2(half_write(c.x) | (half_write(c.y) << 16), half_write(c.z));
}
