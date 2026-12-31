// Which of the placed shapes are drawn (world/unseen.odin; COST_FOLLOWS_SIZE.md 3.5): none outside the view, none behind what stands
// before it. Two rounds a frame: first those seen in the last frames, drawn at once; then the rest against the depth these left
// (unseen_tiles), and what may show after all is drawn in the same frame. A shape is left out only when nothing of its box can show.
#include "lib/scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts; // here: the placed shapes, the round, 0, the frame's number
    float4 ground;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] ConstantBuffer<Top> top;
[[vk::binding(1, 0)]] Buffer<uint4> shapes;
[[vk::binding(2, 0)]] Buffer<float4> planes; // (lib/scene.slang names them)
[[vk::binding(3, 0)]] Buffer<uint2> placed;
[[vk::binding(4, 0)]] RWStructuredBuffer<uint2> found; // the first round's, 64 places a group (unseen_order.slang puts them together)
[[vk::binding(5, 0)]] RWStructuredBuffer<uint2> second_list;
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args; // two draws, 4 numbers each; then the second round's own size: groups x, 1, 1, its shapes
[[vk::binding(7, 0)]] StructuredBuffer<uint> seen;   // per placed shape: the frame it was last met in (scene_resolve)
[[vk::binding(8, 0)]] StructuredBuffer<uint> bases;  // per object: its first in `seen`
[[vk::binding(9, 0)]] Sampler2D<float> tiles;        // the furthest depth of 8 x 8 pixels
[[vk::binding(10, 0)]] Sampler2D<float> tiles4;      // and of 32 x 32
[[vk::binding(11, 0)]] Sampler2D<float> depth;       // each pixel's
[[vk::binding(12, 0)]] RWStructuredBuffer<uint2> rest; // in view and not met lately: the second round's
[[vk::binding(13, 0)]] RWStructuredBuffer<uint> counts; // each group's in `found`

static const float NEAR = 0.05; // raster/outline.slang's, as all the rest of the box's making
static const uint KEPT = 4u;    // frames: every pixel is asked once in so many

groupshared uint2 kept[64], later[64];
groupshared uint n_kept, first, n_later, first_later;
groupshared uint mask[2]; // the first round's kept lanes

static const uint NO = 0u, YES = 1u, LATER = 2u;

uint drawn(uint2 pl) {
    Instance I = instance_at(pl.x);
    uint b = 7u * (I.first_shape + pl.y); // (lib/hit.slang's shape_read: what is needed of it)
    uint4 s0 = shapes[b];
    float3 c, h, A[3];
    if (s0.w == 0u || s0.w == 3u) {
        c = asfloat(s0.xyz); h = asfloat(shapes[b + 1u].xyz); A[0] = asfloat(shapes[b + 2u].xyz); A[1] = asfloat(shapes[b + 3u].xyz); A[2] = asfloat(shapes[b + 4u].xyz);
    } else {
        float3 lo_ = asfloat(shapes[b + 5u].xyz), hi_ = asfloat(shapes[b + 6u].xyz);
        c = 0.5 * (lo_ + hi_); h = 0.5 * (hi_ - lo_); A[0] = float3(1, 0, 0); A[1] = float3(0, 1, 0); A[2] = float3(0, 0, 1);
    }
    float3 v = I.at + I.c0 * c.x + I.c1 * c.y + I.c2 * c.z - p.eye.xyz, H[3], f = cross(p.up.xyz, p.right.xyz);
    float2 size = p.size_time.xy;
    float zc = dot(v, f), focal = p.forward.w;
    h += max(1e-3, max(zc, NEAR) / (focal * size.y)); // (twice outline.slang's margin)
    [unroll] for (uint k = 0u; k < 3u; k++) H[k] = (I.c0 * A[k].x + I.c1 * A[k].y + I.c2 * A[k].z) * h[k];
    // in the camera's own frame, x and y scaled to the screen's sides at the depth z
    float3 X = p.right.xyz * (focal * size.y / size.x) - f * p.right.w, Y = -p.up.xyz * focal - f * p.up.w;
    float3 m = float3(dot(v, X), dot(v, Y), zc), a[3];
    [unroll] for (uint j = 0u; j < 3u; j++) a[j] = float3(dot(H[j], X), dot(H[j], Y), dot(H[j], f));
    float3 r = abs(a[0]) + abs(a[1]) + abs(a[2]);
    if (p.counts.y == 0u) {
    if (m.z + r.z <= 0.0) return NO; // behind the eye
    // each side of the view: x <= z, -x <= z, and so y
    float4 out_ = float4(m.x - m.z, -m.x - m.z, m.y - m.z, -m.y - m.z);
    float4 reach = abs(float4(a[0].x - a[0].z, a[0].x + a[0].z, a[0].y - a[0].z, a[0].y + a[0].z))
                 + abs(float4(a[1].x - a[1].z, a[1].x + a[1].z, a[1].y - a[1].z, a[1].y + a[1].z))
                 + abs(float4(a[2].x - a[2].z, a[2].x + a[2].z, a[2].y - a[2].z, a[2].y + a[2].z));
    if (any(out_ > reach + NEAR)) return NO; // (NEAR: a box about the eye itself)
    return p.counts.w - seen[bases[pl.x] + pl.y] <= KEPT ? YES : LATER;
    }
    float near_ = m.z - r.z;
    if (near_ < 2.0 * NEAR) return YES;
    float2 lo = 1e9, hi = -1e9;
    [unroll] for (uint i = 0u; i < 8u; i++) {
        float3 q = m + ((i & 1u) != 0u ? a[0] : -a[0]) + ((i & 2u) != 0u ? a[1] : -a[1]) + ((i & 4u) != 0u ? a[2] : -a[2]);
        lo = min(lo, q.xy / q.z); hi = max(hi, q.xy / q.z);
    }
    // the pixels whose middles it can cover
    int2 p0 = max(int2(ceil((lo * 0.5 + 0.5) * size - 0.5)), int2(0, 0)), p1 = min(int2(floor((hi * 0.5 + 0.5) * size - 0.5)), int2(size) - 1);
    if (any(p1 < p0)) return NO; // between them
    float furthest = 1.0;
    if (all(p1 - p0 <= 3)) { // small: its pixels themselves
        for (int y = p0.y; y <= p1.y; y++) for (int x = p0.x; x <= p1.x; x++) furthest = min(furthest, depth.Load(int3(x, y, 0)));
        return NEAR / near_ >= furthest ? YES : NO;
    }
    p0 >>= 3; p1 >>= 3;
    bool wide = any(p1 - p0 > 3);
    if (wide) { p0 >>= 2; p1 >>= 2; if (any(p1 - p0 > 31)) return YES; } // (over 1000 pixels wide: drawn)
    for (int y = p0.y; y <= p1.y; y++) for (int x = p0.x; x <= p1.x; x++)
        if (NEAR / near_ >= (wide ? tiles4.Load(int3(x, y, 0)) : tiles.Load(int3(x, y, 0)))) return YES;
    return NO;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID, uint nr: SV_GroupIndex) {
    if (nr == 0u) { n_kept = 0u; n_later = 0u; mask[0] = 0u; mask[1] = 0u; }
    GroupMemoryBarrierWithGroupSync();
    if (id.x < (p.counts.y == 0u ? p.counts.x : args[11])) {
        uint2 pl = p.counts.y == 0u ? placed[id.x] : rest[id.x];
        uint what = drawn(pl), k;
        if (what == YES) {
            InterlockedAdd(n_kept, 1u, k);
            if (p.counts.y == 0u) { kept[nr] = pl; InterlockedOr(mask[nr >> 5], 1u << (nr & 31u)); }
            else kept[k] = pl;
        } else if (what == LATER) {
            InterlockedAdd(n_later, 1u, k);
            later[k] = pl;
        }
    }
    GroupMemoryBarrierWithGroupSync();
    if (nr == 0u && p.counts.y == 0u) counts[id.x / 64u] = n_kept << 24;
    if (nr == 0u && p.counts.y == 1u && n_kept > 0u) InterlockedAdd(args[5], n_kept, first);
    if (nr == 0u && n_later > 0u) {
        InterlockedAdd(args[11], n_later, first_later);
        InterlockedMax(args[8], (first_later + n_later + 63u) / 64u);
    }
    GroupMemoryBarrierWithGroupSync();
    if (p.counts.y == 0u) {
        uint bit = 1u << (nr & 31u);
        if ((mask[nr >> 5] & bit) != 0u) found[id.x - nr + countbits(mask[nr >> 5] & (bit - 1u)) + (nr >= 32u ? countbits(mask[0]) : 0u)] = kept[nr];
    } else if (nr < n_kept) second_list[first + nr] = kept[nr];
    if (nr < n_later) rest[first_later + nr] = later[nr];
}
