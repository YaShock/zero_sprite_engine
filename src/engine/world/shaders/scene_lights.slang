// E3: the lights' shadows, a bit a light a pixel (lib/lights_trace.slang), a thread a 2x2 block
// whose top left pixel is scene_lights_half's sample: the other three from the samples round
// them where they settle it (on the pixel's surface, and so are its four neighbours: the thin
// shadows along a shape's rim fall between samples); the rest (pixel, lights) listed for
// scene_lights_edges, which traces them packed (traced here, a few such pixels held up whole
// waves: the town's timber puts rims everywhere). A thread a block reads each pixel's surface
// about 3 times, not 9.
#include "lib/lights_trace.slang"
[[vk::binding(7, 0)]] RWStructuredBuffer<uint> light_mask;
[[vk::binding(8, 0)]] StructuredBuffer<uint2> samples;
[[vk::binding(9, 0)]] RWStructuredBuffer<uint> edge_list; // [0-2] scene_lights_edges' groups, [3] count, then (pixel, lights) pairs

struct Surf { float3 x; float3 n; bool ok; };

Surf surf_at(int2 q) {
    Surf s;
    q = clamp(q, int2(0, 0), int2(p.size_time.xy) - 1);
    s.ok = lights_surface(uint2(q), s.x, s.n);
    return s;
}

bool on(Surf a, Surf b) { // b on a's surface
    return b.ok && dot(a.n, b.n) >= 0.9 && abs(dot(b.x - a.x, a.n)) <= 0.01 + 0.004 * length(a.x - p.eye.xyz);
}

// Pixel q (surface c): settles what its samples (s, on: theirs on c's surface) and neighbours allow,
// writes it and gives the lights left to trace
uint settle(uint2 q, Surf c, uint2 s[4], uint ns, bool same) {
    uint2 size = uint2(p.size_time.xy);
    if (any(q >= size)) return 0u;
    uint i = q.y * size.x + q.x;
    if (!c.ok) { light_mask[i] = 0u; return 0u; }
    uint lit_all = 0xffffffffu, lit_any = 0u, traced = 0xffffffffu, traced_any = 0u;
    for (uint k = 0; k < ns; k++) { lit_all &= s[k].x; lit_any |= s[k].x; traced &= s[k].y; traced_any |= s[k].y; }
    // the lights to test here: those its samples traced (all of them off its samples' surface)
    uint want = lights_reaching(c.x, c.n, same ? lit_any | (traced_any & ~traced) : lights_all());
    uint settled = same ? traced & (lit_all | ~lit_any) : 0u;
    light_mask[i] = lit_all & settled & want;
    return want & ~settled;
}

void append(uint2 q, uint rest) {
    bool add = rest != 0u;
    uint n_add = WaveActiveCountBits(add), base = 0u;
    if (WaveIsFirstLane() && n_add > 0u) {
        InterlockedAdd(edge_list[3], n_add, base);
        InterlockedMax(edge_list[0], (base + n_add + 63u) / 64u);
        edge_list[1] = 1u; edge_list[2] = 1u;
    }
    base = WaveReadLaneFirst(base);
    if (add) {
        uint slot = base + WavePrefixCountBits(add);
        edge_list[4u + 2u * slot] = q.y * uint(p.size_time.x) + q.x;
        edge_list[5u + 2u * slot] = rest;
    }
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint2 hs = (uint2(p.size_time.xy) + 1u) / 2u;
    if (any(id.xy >= hs)) return;
    int2 o = int2(id.xy) * 2;
    uint2 h1 = min(id.xy + 1u, hs - 1u);
    uint2 a00 = samples[id.y * hs.x + id.x], a10 = samples[id.y * hs.x + h1.x], a01 = samples[h1.y * hs.x + id.x], a11 = samples[h1.y * hs.x + h1.x];
    uint2 size = uint2(p.size_time.xy);
    uint i00 = uint(o.y) * size.x + uint(o.x);
    light_mask[i00] = a00.x; // the sample itself
    Surf p10 = surf_at(o + int2(1, 0)), p01 = surf_at(o + int2(0, 1)), p11 = surf_at(o + int2(1, 1));
    // no light reached its samples nor reaches its pixels (the sky, a dark side, past the lights' reach):
    // all unlit, its neighbours not read (as settle would find; 11 surfaces read a block had cost
    // 0.5-0.9 ms at 1440p in views tracing almost nothing)
    if ((a00.y | a10.y | a01.y | a11.y) == 0u) {
        uint w10 = p10.ok ? lights_reaching(p10.x, p10.n, lights_all()) : 0u;
        uint w01 = p01.ok ? lights_reaching(p01.x, p01.n, lights_all()) : 0u;
        uint w11 = p11.ok ? lights_reaching(p11.x, p11.n, lights_all()) : 0u;
        if ((w10 | w01 | w11) == 0u) {
            uint2 q10 = uint2(o + int2(1, 0)), q01 = uint2(o + int2(0, 1)), q11 = uint2(o + int2(1, 1));
            if (all(q10 < size)) light_mask[q10.y * size.x + q10.x] = 0u;
            if (all(q01 < size)) light_mask[q01.y * size.x + q01.x] = 0u;
            if (all(q11 < size)) light_mask[q11.y * size.x + q11.x] = 0u;
            return;
        }
    }
    // the block's pixels, the samples right, below and diagonal, the block's neighbours outside it
    Surf p00 = surf_at(o);
    Surf s10 = surf_at(int2(h1.x, id.y) * 2), s01 = surf_at(int2(id.x, h1.y) * 2), s11 = surf_at(int2(h1) * 2);
    Surf up = surf_at(o + int2(1, -1)), left = surf_at(o + int2(-1, 1)), right = surf_at(o + int2(2, 1)), down = surf_at(o + int2(1, 2));
    uint2 s[4];
    s[0] = a00; s[1] = a10;
    uint r10 = settle(uint2(o + int2(1, 0)), p10, s, 2u, on(p10, p00) && on(p10, s10) && on(p10, up) && on(p10, p11));
    s[1] = a01;
    uint r01 = settle(uint2(o + int2(0, 1)), p01, s, 2u, on(p01, p00) && on(p01, s01) && on(p01, left) && on(p01, p11));
    s[1] = a10; s[2] = a01; s[3] = a11;
    uint r11 = settle(uint2(o + int2(1, 1)), p11, s, 4u, on(p11, p00) && on(p11, s10) && on(p11, s01) && on(p11, s11) &&
                      on(p11, p10) && on(p11, p01) && on(p11, right) && on(p11, down));
    append(uint2(o + int2(1, 0)), r10);
    append(uint2(o + int2(0, 1)), r01);
    append(uint2(o + int2(1, 1)), r11);
}
