// What grows under the trees, a place every 0.8 m about the eye, by rule, kept while it is near (as forest_place). counts.xy: the first place, z: places
// across, w: down. Ferns and bilberries in patches of their own; bushes and young trees at the wood's edge and in its gaps
#include "push.slang"
#define FOREST_AT 0
#define FOREST_RULE
#include "forest.slang"
#include "land_ask.slang"
[[vk::binding(3, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> low;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    int2 c = int2(p.counts.xy) + int2(id.xy);
    low[c & 1023] = 0u;
    uint2 h = mix2(uint2(c) + 5077u), k = mix2(h ^ 0x9e3779b9u), m = mix2(k + 5u);
    float2 at = (float2(c) + float2(part(h.x), part(h.y))) * LOW_STEP;
    float dense = dense_at(at);
    if (dense <= 0.01) return;
    float2 patch_ = patches(at, dense);
    float lot = part(k.x), away = 99.0; // from the next trunk
    int2 t0 = int2(floor(at / STEP));
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        Tree t = tree_of(t0 + int2(i, j));
        if (t.rank < pattern(t.at) && t.rank < dense) away = min(away, length(t.at - at));
    }
    if (away < 0.35) return;
    float edge = smoothstep(0.01, 0.1, dense) * (1.0 - smoothstep(0.35, 0.75, dense)), gap = smoothstep(2.0, 3.2, away) * smoothstep(0.3, 0.6, dense);
    uint one = m.x >> 8, model; // fern 3, bilberry 3, hazel 3, young pine 2, young birch 2, dead wood 3 (forest.odin's UNDER)
    float fell = part(m.y ^ 0x5bd1e995u) / max(smoothstep(0.1, 0.5, dense), 0.01); // of dead wood: a trunk every 90 square metres, a heap every 30
    if (fell < 0.007) model = 13u;
    else if (fell < 0.028) model = 14u + one % 2u;
    else if (lot < 0.012 * gap + 0.05 * edge) model = 6u + one % 3u;
    else if (lot < 0.03 * gap + 0.07 * edge) model = (part(k.y) < 0.5 ? 9u : 11u) + one % 2u;
    else if (lot < 0.16 + 0.6 * patch_.x) model = one % 3u;
    else if (lot > 1.0 - 0.15 - 0.8 * patch_.y) model = 3u + one % 3u;
    else return;
    uint2 f = uint2(saturate(at / LOW_STEP - float2(c)) * 63.0 + 0.5);
    low[c & 1023] = 1u << 31 | f.x | f.y << 6 | (m.y >> 26) << 12 | ((m.y >> 20) & 15u) << 18 | model << 22 | ((m.y >> 12) & 31u) << 26;
}
