// Way B: for each block of 8 x 8 pixels how far all its rays are free of the ground
#include "ground.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> starts;
float top4(int ring, int k, float2 at, float s) {
    int2 c = int2(floor(at / s - 0.5)) + (N >> (k + 1));
    return max(max(top_of(ring, k, c), top_of(ring, k, c + int2(1, 0))), max(top_of(ring, k, c + int2(0, 1)), top_of(ring, k, c + int2(1, 1))));
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    float3 o = p.eye.xyz, d = ray_of(float2(id.xy) * 8.0 + 3.5);
    float wide = p.size_time.z * 8.0 * 0.7072; // the block's half diagonal, a unit of distance
    float across = max(max(abs(d.x), abs(d.z)), 1e-6), t = 0.0;
    int k = 1, ring = 0, last = rings() - 1;
    for (uint i = 0u; i < 256u; i++) {
        while (ring < last && t * across >= RIM * half_of(ring)) ring++;
        if (t * across >= half_of(last)) { t = NONE_T; break; }
        float r = wide * t, s = cell_of(ring) * float(1u << uint(k)), y = o.y + d.y * t - r;
        if (d.y - wide >= 0.0 && y > p.eye.w) { t = NONE_T; break; }
        float room = 0.5 * s - r;
        float gap = room > 0.1 * s ? y - top4(ring, k, o.xz + d.xz * t, s) : -1.0;
        if (gap > 0.0) {
            float dt = min(room / (across + wide), gap / max(wide - d.y, 1e-6));
            if (dt > 0.02 * r + 0.01) { t += dt; k = min(k + 1, TOP_K); continue; }
        }
        if (k == 1 || 0.5 * cell_of(ring) * float(1u << uint(k - 1)) - r <= 0.05 * s) {
            if (gap > 0.0 || room > 0.1 * s || k == TOP_K) break;
            k++; continue; // (squares smaller than the block's rays are wide: larger ones)
        }
        k--;
    }
    starts[id.xy] = t;
}
