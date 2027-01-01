// which grids the rays walk: 0 the shadow's and the camera's, LIT_GRIDS the GI's and AO's (lib/gi_common.slang)
#ifndef GRID_BASE
#define GRID_BASE 0u
#endif
// The march (S0c): a ray through the instances' bounds, then through their prototype's grid
// in its frame. An empty cell is left at once, or further: it keeps its middle's distance to
// the nearest surface, so the ray jumps that less its way from the middle. In a cell with a
// brick the ray meets the brick's own shapes (those within a voxel of it, 1-2 on average)
// exactly, as the check view meets all of them: exact hits, edges, normals and materials, thin
// shapes (glass) kept. exact = false sphere-traces the brick's filtered samples instead
// (ZSE_WORLD_EXACT_SHAPES=off: what the samples alone show; later the soft effects' path).
// Included after these globals:
//   ConstantBuffer<Top> top; Buffer<uint2> cells; Sampler3D<float> field;
//   uint tile_count(uint tile), tile_instance(uint tile, uint k): the camera's tile lists
//   (instance_tiles.slang; tile NONE: every instance, as shadow rays do)
//   Buffer<uint4> list_shapes (every shape, 7 texels each); Buffer<float4> planes
// (texel buffers: read through the texture cache, which Pascal keeps in L1; storage buffers
// went to L2 for each read)
#include "hit.slang"

Shape list_shape(uint i) { return shape_read(list_shapes, i); }
uint list_number(uint i) { return cells[i >> 1u][i & 1u]; } // the i-th entry of the cells' lists: a shape's number in its prototype

// ZSE_WORLD_STATS=clock (scene_march_clock.slang defines CLOCK): cycles per section, the warp's clock
#ifdef CLOCK
uint clk_now() { return clock2x32ARB().x; }
#else
uint clk_now() { return 0u; }
#endif
static uint clk_march = 0, clk_tests = 0;

// E6 step 4: with GLASS_THROUGH defined (the sun's shadow, the GI) a pane stops no ray: the two nearest met
// are kept, and glass_met counts those before the hit (the includer resets g_glass_t before each ray)
static const uint GLASS_CORE = 0xffffffffu; // scene/gpu.odin's: a pane's `core`
static float2 g_glass_t = 1e30;
uint glass_met(float t) { return (g_glass_t.x < t ? 1u : 0u) + (g_glass_t.y < t ? 1u : 0u); }

// per-thread counts for ZSE_WORLD_STATS (flags 8: the camera's rays, 16: the shadow rays)
static uint stat_inst = 0, stat_cells = 0, stat_tests = 0;

struct Hit {
    float t;
    uint inst;   // NONE: missed
    uint shape;  // exact hits: the shape met (in the prototype); NONE on the samples
    uint material;
    float3 n;    // exact hits: the normal in the prototype's frame
    uint brick;
    uint list;   // the hit cell's shapes (Grid's y)
    float3 u;    // in the brick, voxels from its low corner
    float3 x;    // in the prototype's frame
};

float brick_at(uint b, float3 u, float3 inv_atlas) {
    return field.SampleLevel((float3(brick_origin(b)) + u + 0.5) * inv_atlas, 0);
}

// The material of the surface at x (hits on the samples), among the cell's shapes: the least
// |d| (inside overlapping shapes the least d would be the deepest, a wall round its door);
// shapes within 0.2 mm of that count as one face, the first in the prototype wins.
uint list_material(uint list, uint first_shape, float3 x) {
    uint first = list & LIST_FIRST, n = list >> LIST_SHIFT;
    float nearest = 1e30;
    for (uint k = 0; k < n; k++) nearest = min(nearest, abs(shape_dist(list_shape(first_shape + list_number(first + k)), x)));
    uint best = NONE, material = 0;
    for (uint k = 0; k < n; k++) {
        Shape s = list_shape(first_shape + list_number(first + k));
        if (s.pad < best && abs(shape_dist(s, x)) <= nearest + 2e-4) { best = s.pad; material = s.material; }
    }
    return material;
}

// The field's gradient at u, from the brick's own samples (one-sided at its faces).
float3 brick_normal(uint b, float3 u, float3 inv_atlas) {
    float3 lo = max(u - 0.5, 0.0), hi = min(u + 0.5, float(BRICK));
    float3 n;
    n.x = (brick_at(b, float3(hi.x, u.y, u.z), inv_atlas) - brick_at(b, float3(lo.x, u.y, u.z), inv_atlas)) / (hi.x - lo.x);
    n.y = (brick_at(b, float3(u.x, hi.y, u.z), inv_atlas) - brick_at(b, float3(u.x, lo.y, u.z), inv_atlas)) / (hi.y - lo.y);
    n.z = (brick_at(b, float3(u.x, u.y, hi.z), inv_atlas) - brick_at(b, float3(u.x, u.y, lo.z), inv_atlas)) / (hi.z - lo.z);
    return normalize(n + 1e-9);
}

// pix: the size of a pixel per metre along the ray (the samples' hit tolerance).
bool march_grid(Grid G, bool exact, bool any_hit, float3 o, float3 d, float t0, float t1,
                float pix, float3 inv_atlas, inout uint budget, inout Hit h) {
    float3 inv = 1.0 / guard(d);
    float3 hi = G.lo + float3(G.dims) * G.cell;
    float2 span = box_span(o, inv, G.lo, hi);
    t0 = max(t0, span.x);
    t1 = min(t1, span.y);
    if (t0 > t1) return false;
    int3 dims = int3(G.dims);
    float3 far_side = select(d > 0.0, float3(1.0), float3(0.0));
    float inv_voxel = 1.0 / G.voxel;
    float nudge = 1e-4 * G.cell;
    float t = t0;
    bool found = false;
    uint4 seen = uint4(NONE);
    for (uint visits = 0; visits < 2048 && t <= t1; visits++) {
        float3 x = o + d * t;
        int3 c = clamp(int3(floor((x - G.lo) / G.cell)), int3(0), dims - 1);
        float3 cell_lo = G.lo + float3(c) * G.cell;
        float3 te = (cell_lo + far_side * G.cell - o) * inv;
        float t_exit = min(min(min(te.x, te.y), te.z), t1);
        stat_cells++;
        uint2 cv = cells[G.first_cell + uint(c.x) + G.dims.x * (uint(c.y) + G.dims.y * uint(c.z))];
        uint v = cv.x;
        if ((v & EMPTY) != 0u) {
            float jump = float(v & ~EMPTY) * 1e-3 - length(x - (cell_lo + 0.5 * G.cell));
            t = max(t_exit, t + jump) + nudge;
            continue;
        }
        if (exact) {
            // each shape is met over the rest of the ray at once (a hit past this cell is as
            // good: nearer ones lie in cells before it), so a shape met already is skipped (the
            // last four, in registers: a wall or beam spans many cells); the march ends at the
            // first cell past the nearest hit
            uint first = cv.y & LIST_FIRST, n_list = cv.y >> LIST_SHIFT;
            for (uint k = 0; k < n_list; k++) {
                uint si = list_number(first + k);
                if (any(seen == si)) continue;
                Shape s = list_shape(G.first_shape + si);
                seen = uint4(si, seen.xyz);
                stat_tests++;
                float th; float3 n; bool inner;
                uint c_test = clk_now();
                bool met = shape_hit(s, o, d, t - nudge, h.t, th, n, inner);
                clk_tests += clk_now() - c_test;
#ifdef GLASS_THROUGH
                if (met && s.core == GLASS_CORE && s.kind == 0u) {
                    if (th < g_glass_t.x) g_glass_t = float2(th, g_glass_t.x);
                    else if (th > g_glass_t.x) g_glass_t.y = min(g_glass_t.y, th);
                    continue;
                }
#endif
                if (met
                    && (th < h.t || (th == h.t && si < h.shape))) {
                    h.t = th; h.shape = si; h.material = hit_material(s, inner); h.n = n; h.brick = v; h.list = cv.y; h.x = o + d * th;
                    found = true;
                    t1 = min(t1, th);
                    if (any_hit) return true;
                }
            }
            if (budget-- == 0u) return found;
        } else {
            float tt = t;
            while (budget > 0) {
                budget--;
                float3 u = clamp((o + d * tt - cell_lo) * inv_voxel, 0.0, float(BRICK));
                float dist = brick_at(v, u, inv_atlas);
                if (dist < max(1e-3, 0.5 * pix * tt)) {
                    for (int r = 0; r < 2; r++) { // two more steps toward the zero crossing
                        tt += dist;
                        u = clamp((o + d * tt - cell_lo) * inv_voxel, 0.0, float(BRICK));
                        dist = brick_at(v, u, inv_atlas);
                    }
                    if (tt < h.t) { h.t = tt; h.shape = NONE; h.brick = v; h.list = cv.y; h.u = u; h.x = o + d * tt; return true; }
                    return false;
                }
                tt += dist;
                if (tt > t_exit) break;
            }
            if (budget == 0u) return false;
        }
        t = t_exit + nudge;
    }
    return found;
}

// One instance against the ray (h: the nearest so far, updated); true: any_hit and it met
static uint g_skip = NONE; // E6 step 4: an instance passed (tested already: instance_blocks)
static bool g_lights_pass = false; // 2026-12-20: set by lights_trace: INSTANCE_LIGHTS_PASS instances are passed

bool trace_instance(uint i, bool exact, float3 o, float3 d, float3 inv, float tstart, bool any_hit, float pix, float3 inv_atlas, inout uint budget, inout Hit h) {
    if (i == g_skip) return false;
    Instance I = instance_at(i);
    if (g_lights_pass && (I.flags & INSTANCE_LIGHTS_PASS) != 0u) return false;
    float2 span = box_span(o, inv, I.lo, I.hi);
    if (span.x > span.y || span.y < tstart || span.x > h.t) return false;
    stat_inst++;
    float3 rel = o - I.at;
    float3 lo_ = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    float3 ld = float3(dot(d, I.c0), dot(d, I.c1), dot(d, I.c2));
    if ((I.flags & INSTANCE_BOX) != 0u) { // E0: the box is the shape (world frame, upright)
        float th = span.x;
        if (th > max(tstart, 0.0) && th < h.t) {
            float3 a = (I.lo - o) * inv, b = (I.hi - o) * inv, mn = min(a, b);
            h.t = th; h.inst = i; h.shape = I.box_shape; h.material = I.box_material; h.brick = NONE; h.list = 0; h.x = o + d * th;
            h.n = th == mn.x ? float3(-sign(d.x), 0, 0) : th == mn.y ? float3(0, -sign(d.y), 0) : float3(0, 0, -sign(d.z));
            if (any_hit) return true;
        }
        return false;
    }
    if ((I.flags & INSTANCE_EXACT) != 0u) { // E0: a few shapes, met exactly (no grid)
        bool met_exact = false;
        for (uint k = 0; k < I.shape_count; k++) {
            Shape s = list_shape(I.first_shape + k);
            stat_tests++;
            float th; float3 n; bool inner;
            if (shape_hit(s, lo_, ld, tstart, h.t, th, n, inner)) {
                h.t = th; h.shape = s.pad; h.material = hit_material(s, inner); h.n = n; h.brick = NONE; h.list = 0; h.x = lo_ + ld * th;
                met_exact = true;
                if (any_hit) break;
            }
        }
        if (met_exact) {
            h.inst = i;
            if (any_hit) return true;
        }
        return false;
    }
    uint c_march = clk_now();
    bool met = march_grid(top.grids[GRID_BASE + I.proto], exact, any_hit, lo_, ld, max(span.x, tstart), min(span.y, h.t), pix, inv_atlas, budget, h);
    clk_march += clk_now() - c_march;
    if (met) {
        h.inst = i;
        if (any_hit) return true;
    }
    return false;
}

// The nearest instance hit before tmax (any: the first found, for shadows).
// tstart: no surface nearer (a coarse pass's depth; 0 without one). Without a tile's list, the
// tree of their boxes (src/engine/world/scene/objects.odin).
Hit trace_instances(uint n_instances, uint tile, bool exact, float3 o, float3 d, float tstart, float tmax, bool any_hit, float pix, float3 inv_atlas) {
    Hit h;
    h.t = tmax; h.inst = NONE; h.shape = NONE; h.material = 0; h.n = float3(0, 1, 0); h.brick = NONE; h.list = 0; h.u = 0.0; h.x = 0.0;
    float3 inv = 1.0 / guard(d);
    uint budget = 512;
    uint n = tile == NONE ? ALL : tile_count(tile);
    if (n != ALL) { // the camera's tile's list
        for (uint k = 0; k < n; k++) {
            if (trace_instance(tile_instance(tile, k), exact, o, d, inv, tstart, any_hit, pix, inv_atlas, budget, h)) return h;
        }
        return h;
    }
    for (uint at = 0u; at < top.counts.x;) {
        Node N = node_at(at);
        float2 span = box_span(o, inv, N.lo, N.hi);
        if (span.x > span.y || span.y < tstart || span.x > h.t) { at = N.next; continue; }
        at++;
        if (N.instance != NONE && trace_instance(N.instance, exact, o, d, inv, tstart, any_hit, pix, inv_atlas, budget, h)) return h;
    }
    return h;
}

// Whether instance i alone stops the ray before tmax (E6 step 4: in a room, its own house nearly always does)
bool instance_blocks(uint i, float3 o, float3 d, float tmax, float3 inv_atlas) {
    Hit h;
    h.t = tmax; h.inst = NONE; h.shape = NONE; h.material = 0; h.n = float3(0, 1, 0); h.brick = NONE; h.list = 0; h.u = 0.0; h.x = 0.0;
    uint budget = 512;
    return trace_instance(i, true, o, d, 1.0 / guard(d), 0.0, true, 0.0, inv_atlas, budget, h);
}
