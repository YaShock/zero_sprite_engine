// The land's heights for the forest's compute programs, and how dense the forest is at a place
[[vk::binding(1, 0)]] Sampler2D<float> heights;
#include "../lib/land_block.slang"
[[vk::binding(2, 0)]] ConstantBuffer<Land_Block> land;
#include "../lib/land.slang"
#ifdef FOREST_RULE
float dense_at(float2 at) { // by the pattern, by the land, by what stands or fell there
    float d = pattern(at);
    if (d <= 0.0) return 0.0;
    for (int k = 0; k < int(forest.frame.z); k++) {
        float4 c = forest.clear[k];
        float2 off = abs(at - c.xy);
        if (max(off.x, off.y) < c.w) d *= smoothstep(c.z, c.w, length(off) + 0.3 * (c.w - c.z) * slow(at / 21.0 + 5.3)); // (no circle)
    }
    if (d <= 0.0) return 0.0;
    float2 rise; float hollow;
    land_lie(at, rise, hollow);
    float h = ring_height(max(ring_of(plan(at)), COARSE), at);
    return d * (1.0 - smoothstep(0.7, 0.9, length(rise))) * (1.0 - smoothstep(400.0, 460.0, h));
}
float deep_at(float2 at, float dense) { // how far inside the wood: 0: at its edge, 1: 45 m or more from any
    float d = dense;
    for (int k = 0; k < 8 && d > 0.0; k++) {
        float a = 0.785398 * float(k);
        d = min(d, dense_at(at + (k % 2 == 0 ? 42.0 : 24.0) * float2(cos(a), sin(a))));
    }
    return smoothstep(0.15, 0.75, d);
}
#endif
