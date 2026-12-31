// The layer's points: each the height of the very trees about it, and how dense the forest is. counts.xy: the first point's numbers, z: the ring
// | points across << 8, w: points down
#include "push.slang"
#define FOREST_AT 0
#define FOREST_RULE
#include "forest.slang"
#include "land_ask.slang"
[[vk::binding(3, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> canopy_out;
float crowns(float2 w, float dense, float deep) { // the highest of the trees over a place
    int2 c = int2(floor(w / STEP));
    float m = 0.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        Tree t = tree_of(c + int2(i, j));
        if (t.rank >= dense) continue;
        Stand s = stand_of(uint4(0u, 0u, 0u, stand_pack(place_pack(c + int2(i, j), t, which_tree(c + int2(i, j), t, deep)), 1.0, false, 1.0)));
        float4 crown = forest.kinds[s.kind].crown;
        float q = length(w - t.at) / (crown.z * s.scale);
        if (q < 1.0) m = max(m, s.tall * s.scale * (crown.x + crown.y * sqrt(1.0 - q * q)));
    }
    return m;
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    int ring = int(p.counts.z & 255u);
    if (id.x >= p.counts.z >> 8 || id.y >= p.counts.w) return;
    int2 i = int2(p.counts.xy) + int2(id.xy);
    float s = cell_of(ring);
    float2 at = place(ring, i);
    float dense = dense_at(at), deep = dense > 0.0 ? deep_at(at, dense) : 0.0, h = 0.0;
    if (dense > 0.0) {
        // several looks over the point's own square; the tops count for more, as they do for who looks across them
        int k = ring < 4 ? 2 : ring == 4 ? 3 : 4;
        for (int b = 0; b < k; b++) for (int a = 0; a < k; a++) {
            float x = crowns(at + s * ((float2(a, b) + 0.5) / float(k) - 0.5), dense, deep);
            h += x * x * x * x;
        }
        h = sqrt(sqrt(h / float(k * k)));
    }
    canopy_out[int2(i.x & (N - 1), (ring - 3) * N + (i.y & (N - 1)))] = dense > 0.0 ? canopy_pack(h, dense, second_share(at, deep, smoothstep(2.0, 8.0, s)), deep) : 0u;
}
