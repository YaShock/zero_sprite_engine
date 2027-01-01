// The picture: trees, ground under them, and the layer, all by the one light of forest.slang; sky; air
#define CANOPY
#include "forest.slang"
#include "../lib/land_air.slang"
[[vk::binding(2, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> found;
[[vk::binding(3, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(4, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(5, 0)]] [[vk::image_format("rgba32f")]] RWTexture2D<float4> mean_of;
[[vk::binding(6, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> places;
float3 sky_of(float3 d) { return lerp(float3(0.62, 0.72, 0.85), float3(0.22, 0.4, 0.75), saturate(d.y * 1.6)); } // (live_light's)

// The light of the trees' faces an eye sees looking along d, on the mean: twelve faces round a cone, each by how much of it shows
float3 faces_light(float3 d) {
    float3 sum = 0.0; float all_ = 0.0;
    for (int k = 0; k < 12; k++) {
        float a = (float(k) + 0.5) / 12.0 * TURN, seen = max(-dot(d, float3(cos(a), 0.33, sin(a))), 0.0);
        sum += seen * lit_by(normalize(float3(cos(a), 0.4, sin(a)))); all_ += seen;
    }
    return sum / max(all_, 1e-3);
}
float3 mean_light(float3 d, float3 up, float dense) { // measured (forest_mean), smoothly between its places
    float2 q = clamp(float2(sqrt(saturate(-dot(d, up))) * 64.0 - 0.5, dense * 8.0 - 1.0), 0.0, float2(62.999, 6.999));
    int2 b = int2(q); float2 f = q - float2(b);
    float3 s = lerp(lerp(mean_of[b], mean_of[b + int2(1, 0)], f.x), lerp(mean_of[b + int2(0, 1)], mean_of[b + 1], f.x), f.y).xyz;
    float3 m = (float3(0.05, 0.085, 0.03) * faces_light(d) * s.x + FLOOR * lit_by(up) * s.y) / s.z;
    return dense < 0.125 ? lerp(FLOOR * lit_by(up), m, dense * 8.0) : m;
}
// The layer: while its points tell one tree from the next, bumps lit as the trees are; further out the forest's measured mean
static const float CALM = 0.5; // the mean's share where bumps show
static const float LOW = 1.0; // m: so much lower than the trees seen the rounded points lie, on the mean
static const float FINE = 2.0, EVEN = 6.0; // m between points: up to the first bumps alone, from the second on the mean alone
float3 layer_light(float3 d, float2 at, float2 h, float3 up, float3 bare) {
    int ring = ring_of(plan(at));
    float s = cell_of(ring) * (1.0 + share_of(ring, plan(at))), even = saturate((s - FINE) / (EVEN - FINE));
    float3 mean = mean_light(d, up, h.y), col = mean;
    if (even < 1.0) {
        // (the points round the bumps off: only the way they face is taken from them, how steep they are from the trees)
        float2 g = float2(canopy_at(at - float2(s, 0)).x - canopy_at(at + float2(s, 0)).x, canopy_at(at - float2(0, s)).x - canopy_at(at + float2(0, s)).x) / (2.0 * s);
        float r = length(g);
        float3 n = normalize(float3(g.x / max(r, 1e-3), 0.4, g.y / max(r, 1e-3)));
        // (nor does a tree show sides that face away)
        float3 light = lerp(faces_light(d), lit_by(n), smoothstep(0.2, 1.2, r) * smoothstep(0.0, 0.5, -dot(n, d)));
        float3 bumps = float3(0.05, 0.085, 0.03) * light * open_at(h.x + LOW, h.y);
        col = lerp(lerp(bare, lerp(bumps, mean, CALM), smoothstep(0.0, 3.0, h.x)), mean, even);
    }
    return col;
}

// The layer sharp: the very crown this pixel looks at, by the rule. The ray goes back to where it comes down among the crowns and from
// there from row to row of places, the land about it taken as level with its slope. False: it got nowhere (along a crest)
static const float BACK = 60.0, ON = 60.0, TIPS = 6.0; // m along the ray, before and behind the layer's surface, at the most; so far over it a tip may reach
bool crown_seen(float3 d, float3 at, float above, float high, float3 up, float dense, float3 bare, out float3 col) {
    float flat_ = max(length(d.xz), 1e-3);
    float2 ahead = d.xz / flat_, rise = -up.xz / up.y;
    rise += ahead * ((smooth_ground(at.xz) - smooth_ground(at.xz - 15.0 * ahead)) / 15.0 - dot(rise, ahead)); // (along the ray over 15 m)
    float down = dot(rise, d.xz) - d.y; // how fast it comes down on the ground
    float from = -BACK, to = ON;
    if (down > 1e-3) { from = max(from, (above - min(15.0, high + TIPS)) / down); to = min(to, above / down); }
    col = bare;
    int m = abs(d.x) > abs(d.z) ? 0 : 1; // rows across the way it mostly goes
    float2 e = m == 0 ? d.xz : d.zx, w0 = world_of(at.xz), w = m == 0 ? w0 : w0.yx; // along, across
    float dm = e.x < 0.0 ? min(e.x, -1e-3) : max(e.x, 1e-3), reach_ = 5.3 / abs(dm);
    int way = dm < 0.0 ? -1 : 1, row = int(floor((w.x + dm * from - float(way) * 5.3) / STEP)), last = int(floor((w.x + dm * to + float(way) * 5.3) / STEP));
    float best = 1e9; uint seen = 0u; float2 seen_at = 0.0;
    for (int n = 0; n < 30 && (last - row) * way >= 0; n++, row += way) {
        float s = ((float(row) + 0.5) * STEP - w.x) / dm;
        if (best < s - reach_) break;
        int mid = int(floor((w.y + e.y * clamp(s, from, to)) / STEP));
        for (int i = -1; i <= 1; i++) {
            int2 c = m == 0 ? int2(row, mid + i) : int2(mid + i, row);
            uint v = places[c & (PLACES - 1)];
            if (v == 0u) continue;
            float2 to_ = place_at(c, v) - w0;
            float tall = place_tall(v);
            if (abs(to_.x * ahead.y - to_.y * ahead.x) > CROWN[0] * tall) continue;
            // from its foot to where the ray begins
            float x = cones(float3(-to_.x, above + 0.3 - dot(rise, to_), -to_.y) + d * from, d, tall, (v >> 22) & 15u) + from;
            if (x < best) { best = x; seen = v; seen_at = to_; }
        }
    }
    if (best < to) {
        uint turn = (seen >> 22) & 15u, side = side_at(d.xz * best - seen_at, turn);
        col = tree_color((seen >> 26) & 7u) * lit_by(tree_face((turn * 2u + side * 32u / 6u) & 31u)) * open_at(above - down * best, dense);
        return true;
    }
    return down > 1e-3 && above / down <= ON;
}

[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(float2(id.xy) >= p.size_time.xy)) return;
    float3 d = ray_of(float2(id.xy)), sky = sky_of(d), col = sky;
    float t = found[id.xy];
    if (t < NONE_T) {
        uint code = asuint(t) & 255u;
        bool tree = t < 0.0;
        t = abs(t);
        float3 at = p.eye.xyz + d * t;
        float2 h = canopy_at(at.xz);
        if (tree) {
            float above = at.y + drop_at(at.xz) - smooth_ground(at.xz);
            col = tree_color(code & 7u) * lit_by(tree_face(code >> 3)) * open_at(above, h.y);
        } else {
            float3 up = land_normal(at.xz);
            float3 rock = float3(0.27, 0.25, 0.22), snow = float3(0.75, 0.78, 0.82);
            float3 a = lerp(rock, FLOOR, smoothstep(0.72, 0.88, up.y));
            a = lerp(a, snow, smoothstep(420.0, 520.0, at.y + drop_at(at.xz)) * smoothstep(0.6, 0.8, up.y));
            col = a * lit_by(up) * open_at(0.0, h.y);
            float w = h.y > 0.0 ? change(at - p.eye.xyz, h.y) : 0.0;
            if (w > 0.0) {
                bool sharp = (uint(p.wave_t) & 4u) == 0u;
                float3 layer;
                if (sharp) { // out to where a crown is some four pixels wide, the mean from twice that
                    float px = t / (0.5 * p.size_time.y * p.forward.w), even = max(smoothstep(1.0, 2.0, px), smoothstep(2000.0, 2300.0, plan(at.xz))); // (no further than places are kept)
                    if (even < 1.0) {
                        float3 mean = mean_light(d, up, h.y);
                        if (!crown_seen(d, at, at.y + drop_at(at.xz) - smooth_ground(at.xz), h.x, up, h.y, col, layer)) layer = mean;
                        layer = lerp(layer, mean, even);
                    } else layer = mean_light(d, up, h.y);
                    w = 1.0; // the crowns are those of the trees that leave: nothing to blend
                } else layer = layer_light(d, at.xz, h, up, col);
                if ((uint(p.wave_t) & 2u) != 0u) layer *= float3(2.6, 0.7, 1.6);
                col = lerp(col, layer, w);
            }
        }
        col = lerp(sky, col, land_air(p.eye.xyz, d, t, float(p.more.w & 0x7fff) * 0.001, reach()));
    }
    col = saturate(col / (1.0 + 0.25 * col));
    uint i = id.y * uint(p.size_time.x) + id.x;
    float3 sum = p.more.y == 0 ? col : sums[i].rgb + col;
    sums[i] = float4(sum, 0.0);
    if (float(p.more.y) == p.samples - 1.0) frame_image[id.xy] = float4(pow(sum / p.samples, 1.0 / 2.2), 1.0);
}
