// S0c: the camera's rays through the bricks (lib/march.slang) and the exact ground plane, into
// the visibility buffer: per pixel the distance, the instance (NONE: sky, GROUND), the
// material and the normal (octahedral, 16 + 16 bits).
#include "lib/scene.slang"

struct Push {
    float4 size_time; // width, height, time, 0
    float4 eye;
    float4 forward;   // xyz, w = focal length
    float4 right;
    float4 up;
    float4 sun;       // direction to the sun
    uint4 counts;     // instances, ground material, flags (1: sun shadow, 2: samples only), atlas layers (bricks / 4096)
    float4 ground;    // half size x, z
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] RWStructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] ConstantBuffer<Top> top;
[[vk::binding(2, 0)]] Buffer<uint2> cells;
[[vk::binding(3, 0)]] Sampler3D<float> field;
[[vk::binding(4, 0)]] Buffer<uint4> list_shapes;
[[vk::binding(5, 0)]] Buffer<float4> planes;
[[vk::binding(7, 0)]] StructuredBuffer<uint> tile_lists; // instance_tiles.slang

// a group is a tile: its list is read once into shared memory (read from the buffer in the
// loop, each instance waited for its number: slower than testing all 19)
groupshared uint tile_ids[TILE_LIST];
uint tile_count(uint tile) { return tile_ids[0]; }
uint tile_instance(uint tile, uint k) { return tile_ids[1u + k]; }

#ifdef CLOCK
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> clk_out; // per section: the warps' cycles / 16; [7]: warps
#endif

// The march's way, fixed when compiling (*_samples.slang define SAMPLES_MARCH): a run-time
// switch kept both ways' state alive (96 registers, a third of the warps an SM could hold).
#ifdef SAMPLES_MARCH
static const bool EXACT = false;
#else
static const bool EXACT = true;
#endif

#include "lib/march.slang"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID, uint li: SV_GroupIndex) {
    float2 size = p.size_time.xy;
    uint tile = (id.y / 8u) * ((uint(size.x) + 7u) / 8u) + id.x / 8u;
    if (li < TILE_LIST) tile_ids[li] = tile_lists[tile * TILE_LIST + li];
    GroupMemoryBarrierWithGroupSync();
    if (any(float2(id.xy) >= size)) return;
    uint c_main = clk_now();
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float3 o = p.eye.xyz;
    float pix = 2.0 / (p.forward.w * size.y);
    float3 inv_atlas = 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES);

    uint4 out_ = uint4(asuint(1e30), NONE, 0, 0);
    float tmax = 1e30;
    if (d.y < 0.0) {
        float t = -o.y / d.y;
        float3 q = o + d * t;
        if (abs(q.x) <= p.ground.x && abs(q.z) <= p.ground.y) {
            tmax = t;
            out_ = uint4(asuint(t), GROUND, p.counts.y, pack_normal(float3(0, 1, 0)));
        }
    }
    uint c_trace = clk_now();
    float tstart = 0.0;
    Hit h = trace_instances(p.counts.x, tile, EXACT, o, d, tstart, tmax, false, pix, inv_atlas);
    uint clk_trace = clk_now() - c_trace;
    if (h.inst != NONE) {
        Instance I = instance_at(h.inst);
        float3 nl = h.n;
        uint material = h.material;
        if (h.shape == NONE) { // on the samples
            material = list_material(h.list, top.grids[I.proto].first_shape, h.x);
            nl = brick_normal(h.brick, h.u, inv_atlas);
        }
        float3 n = normalize(I.c0 * nl.x + I.c1 * nl.y + I.c2 * nl.z);
        out_ = uint4(asuint(h.t), seen_pack(h.inst, material, h.shape == NONE ? 0xffffu : min(h.shape - I.box_shape, 0xffffu)), pack_normal(n)); // 2026-12-20: the shape (in its instance, as scene_resolve's; scene_shade's face surfaces; 0xffff: on the samples)
    }
    if ((p.counts.z & 8u) != 0u) out_.w = min(stat_inst, 255u) | (min(stat_cells, 255u) << 8) | (min(stat_tests, 255u) << 16);
    vis[id.y * uint(size.x) + id.x] = out_;
#ifdef CLOCK
    uint4 w = uint4(WaveActiveMax(clk_now() - c_main), WaveActiveMax(clk_trace), WaveActiveMax(clk_march), WaveActiveMax(clk_tests));
    if (WaveIsFirstLane()) {
        InterlockedAdd(clk_out[0], w.x >> 4); InterlockedAdd(clk_out[1], w.y >> 4);
        InterlockedAdd(clk_out[2], w.z >> 4); InterlockedAdd(clk_out[3], w.w >> 4);
        InterlockedAdd(clk_out[7], 1u);
    }
#endif
}
