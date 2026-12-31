// The layer's points: each the height of the very trees about it, and how dense the forest is. p.more.x: the ring | (points across) << 8, y: the first point's numbers' place
// in the push: size_time.xy (whole numbers); only the strip a ring has moved on by is made
#include "forest.slang"
[[vk::binding(1, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> canopy_out;

float crowns(float2 w, float dense) { // the highest of the trees over a place, by their cones
    int2 c = int2(floor(w / STEP));
    float m = 0.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        Tree t = tree_of(c + int2(i, j));
        if (t.rank >= dense) continue;
        float q = length(w - t.at) / t.tall;
        for (int k = 0; k < 2; k++) { float r = 0.93 * CROWN[k]; if (q < r) m = max(m, t.tall * lerp(TOP[k], FOOT[k], q / r)); }
    }
    return m;
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    int ring = p.more.x & 255;
    if (int(id.x) >= p.more.x >> 8) return;
    int2 i = int2(p.size_time.xy) + int2(id.xy);
    float s = cell_of(ring);
    float2 at = place(ring, i);
    float dense = dense_at(at), h = 0.0;
    if (dense > 0.0) {
        // several looks over the point's own square; the tops count for more, as they do for who looks across them
        int k = ring < 2 ? 1 : ring == 2 ? 2 : ring == 3 ? 3 : 4;
        for (int b = 0; b < k; b++) for (int a = 0; a < k; a++) {
            float x = crowns(world_of(at) + s * ((float2(a, b) + 0.5) / float(k) - 0.5), dense);
            h += x * x * x * x;
        }
        h = sqrt(sqrt(h / float(k * k)));
    }
    canopy_out[int2(i.x & (N - 1), ring * N + (i.y & (N - 1)))] = uint(round(saturate(h / HIGHEST) * 65535.0)) | uint(round(saturate(dense) * 65535.0)) << 16;
}
