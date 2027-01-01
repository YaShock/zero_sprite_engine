// How much of the light comes down to what an eye sees looking down into a forest of these very trees: rays through the drawn cones.
// Across: how steeply it looks down on the ground (the root of its sine); down: 8 densities. x: the trees' part, y: the ground's, z:
// rays. No sun in it: which faces are seen, and lit how, is forest_shade's faces_light. A pass adds rays (p.more.x: which pass); done once, at the start
#include "forest.slang"
[[vk::binding(1, 0)]] [[vk::image_format("rgba32f")]] RWTexture2D<float4> mean_out;
static const int WIDE = 64, DEEP = 8, RAYS = 48;

[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (int(id.x) >= WIDE || int(id.y) >= DEEP) return;
    float dense = float(id.y + 1u) / float(DEEP), u = (float(id.x) + 0.5) / float(WIDE), down = max(u * u, 0.004), flat_ = sqrt(1.0 - down * down);
    float2 sum = 0.0;
    for (int n = 0; n < RAYS; n++) {
        uint2 h = mix2(uint2(id.xy) + 1000u * uint(n + RAYS * p.more.x) + 13u);
        float turn = part(mix2(h).x) * TURN;
        float3 d = float3(cos(turn) * flat_, -down, sin(turn) * flat_);
        float3 o = float3(part(h.x) * 3000.0, 15.0, part(h.y) * 3000.0);
        float end = 15.0 / down, best = 1e9;
        float step_ = STEP / max(flat_, 0.35);
        for (float t = 0.0; t < min(end, 2500.0) && best > t - step_; t += step_) {
            float3 q = o + d * (t + 0.5 * step_);
            int2 c = int2(floor(q.xz / STEP));
            for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
                Tree tr = tree_of(c + int2(i, j));
                if (tr.rank >= dense) continue;
                best = min(best, cones(o - float3(tr.at.x, 0, tr.at.y), d, tr.tall, tr.turn));
            }
        }
        sum += best < end ? float2(open_at(15.0 - best * down, dense), 0.0) : float2(0.0, open_at(0.0, dense));
    }
    float4 old = p.more.x == 0 ? float4(0.0) : mean_out[id.xy];
    mean_out[id.xy] = old + float4(sum, float(RAYS), 0.0);
}
