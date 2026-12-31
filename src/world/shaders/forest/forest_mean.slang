// What light a forest gives back to an eye that can't tell its trees apart: rays through the very pictures the trees are drawn from. By how
// steeply it looks down (32: the root of the sine), how far round from the sun (16, half a turn), how dense the forest is (8); the first 8
// layers Lit's a (the second kind's wood 16 further on) (w: the share of rays that met a tree, not the floor), the next 8 its b. counts: rays so far, rays to add, 1: into the picture; from the first again when the sun stands at another height
#include "push.slang"
#define FOREST_AT 0
#define FOREST_PICTURES
[[vk::binding(1, 0)]] Sampler2D<float4> pictures;
#include "forest.slang"
[[vk::binding(2, 0)]] [[vk::image_format("rgba16f")]] RWTexture3D<float4> mean;
[[vk::binding(3, 0)]] RWStructuredBuffer<float4> sums; // its a and b, one after the other (kept on the disk: forest.odin)
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) { // across: 32 a density
    if (id.x >= 256u || id.y >= 16u * (1u + uint(forest.frame.y))) return;
    uint kind = id.y / 16u;
    uint3 cell = uint3(id.x % 32u, id.y % 16u, id.x / 32u);
    float dense = float(cell.z + 1u) / 8.0, u = (float(cell.x) + 0.5) / 32.0, down = max(u * u, 0.004), flat_ = sqrt(1.0 - down * down);
    float round_ = (float(cell.y) + 0.5) / 16.0 * 3.14159265;
    float3 a = 0.0, b = 0.0;
    float met = 0.0, tops = 0.0; // tops: the moss's own mean (forest.slang), for whoever draws it to take out
    for (uint n = p.counts.x; n < p.counts.x + p.counts.y; n++) {
        uint2 h = mix2(id.xy + 1000u * n + 13u), k = mix2(h);
        float turn = part(k.x) * TURN;
        float3 d = float3(cos(turn) * flat_, -down, sin(turn) * flat_), L = float3(cos(turn + round_), 0.0, sin(turn + round_)) * sqrt(max(1.0 - p.sun.y * p.sun.y, 0.0)) + float3(0, p.sun.y, 0);
        const float FROM = 20.0;
        float3 o = float3(part(h.x) * 3000.0, FROM, part(h.y) * 3000.0);
        tops += moss(o, d, L, dense);
        float end = FROM / down, best = 1e9, step_ = STEP / max(flat_, 0.35);
        Lit lit;
        lit.a = floor_color() * floor_sky(dense); lit.b = floor_color() * (0.31830989 * p.sun.y * floor_sun(dense, p.sun.y) * seen_lit(-dot(d, L), dense));
        uint2 r = k;
        for (float t = 0.0; t < min(end, 1500.0) && best > t - step_; t += step_) {
            float3 q = o + d * (t + 0.5 * step_);
            int2 c = int2(floor(q.xz / STEP));
            for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
                Tree tr = tree_of(c + int2(i, j));
                if (tr.rank >= dense) continue;
                Stand s = stand_of(uint4(asuint(float3(tr.at.x, 0.0, tr.at.y)), stand_pack(place_pack(c + int2(i, j), tr, forest.frame.y == 0.0 ? tr.tint & 7u : (tr.tint & (kind == 1u && firs() ? 1u : 3u)) | kind << 2), 1.0, false, dense)));
                float3 middle = s.foot + float3(0, 0.5 * s.scale * s.tall, 0), rel = o - middle;
                Sight e = sight_of(s, middle - d * 1000.0);
                float2 xy = float2(dot(rel, e.right), dot(rel, e.up)) / e.size.xy;
                float at = -dot(rel, d);
                if (any(abs(xy) >= 1.0) || at >= best || at < 0.0) continue;
                float4 v = picture_at(e, float2(0.5 + 0.5 * xy.x, 0.5 - 0.5 * xy.y), 0.4);
                uint2 lot = mix2(uint2(c + int2(i, j)) + k); // (a tree is asked again from the next step: the same answer)
                if (v.r <= part(lot.x)) continue;
                best = at;
                float3 spot = middle + e.right * (xy.x * e.size.x) + e.up * (xy.y * e.size.y) - d * ((v.g * 2.0 - 1.0) * e.size.z) - s.foot;
                lit = picture_lit(v, 0.0, unturned(s.cs, spot) / s.scale, unturned(s.cs, L), unturned(s.cs, -d), s.tall, dense, 1.0, s.kind, begins_of(s.pine));
            }
        }
        a += lit.a; b += lit.b; met += best < 1e8 ? 1.0 : 0.0;
    }
    cell.z += 16u * kind;
    uint at_ = 2u * (id.y * 256u + id.x);
    float4 A = float4(a, met), B = float4(b, tops);
    if (p.counts.x > 0u) { A += sums[at_]; B += sums[at_ + 1u]; }
    sums[at_] = A; sums[at_ + 1u] = B;
    if (p.counts.z == 0u) return;
    float all_ = 1.0 / float(p.counts.x + p.counts.y);
    mean[cell] = A * all_; mean[cell + uint3(0, 0, 8)] = B * all_;
}
