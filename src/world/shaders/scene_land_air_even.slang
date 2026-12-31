// scene_land_air's looks evened out: each the mean of the 5 x 5 round it that went about as far (they take turns at a ridge)
struct Push { float4 size_time, eye, forward, right, up, sun; uint4 counts; float4 ground; };
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] [[vk::image_format("rg16f")]] RWTexture2D<float2> even;
[[vk::binding(1, 0)]] Sampler2D<float2> dusk;
#include "lib/land_air.slang"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint2 size = uint2(p.size_time.xy);
    int2 last = int2((size - 1u) / dusk_block(size));
    if (any(int2(id.xy) > last)) return;
    float2 own = dusk.Load(int3(id.xy, 0));
    float sum = 0.0, all_ = 0.0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 e = dusk.Load(int3(clamp(int2(id.xy) + int2(x, y), int2(0, 0), last), 0));
        float off = log2(e.y / own.y);
        float w = exp(-0.3 * float(x * x + y * y)) / (0.02 + off * off);
        sum += w * e.x; all_ += w;
    }
    even[id.xy] = float2(sum / all_, own.y);
}
