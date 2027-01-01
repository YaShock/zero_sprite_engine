// S0d: the hard sun shadow, a ray to the sun per visible pixel marched through the bricks; how
// much of the sun is hidden goes into the top byte of the pixel's material (vis.z, 0..255),
// which scene_shade reads (S0d: the sign bit of vis.x). S2b (SOFT, scene_shadow_soft.slang):
// a sun of angular radius atan(w) (ground.w), the penumbra from the ray's nearest miss. A pass
// of its own so each is timed by itself; inside scene_shade it cost the same (walk at 1440p:
// 1.82 ms together, 1.37 + 0.48 apart; S0c's stand-in shade with this march was 1.38).
// Each ray tests only the instances listed for where it starts on a grid across the sun
// (src/engine/world/scene/sun_lists.odin; while nothing moves scene_resolve does it without rays); without the lists the loop over every instance's box cost 0.53 ms.
// counts.z bit 16 (ZSE_WORLD_STATS=shadow): the march's counts into the frame instead.
#include "lib/scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ground material, flags (1: sun shadow, 2: samples only), atlas layers
    float4 ground;    // half size x, z, voxel, w: tan of the sun's angular radius (soft), else the share of light a pane lets through
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] RWStructuredBuffer<uint4> vis;
[[vk::binding(2, 0)]] ConstantBuffer<Top> top;
[[vk::binding(3, 0)]] Buffer<uint2> cells;
[[vk::binding(4, 0)]] Sampler3D<float> field;
[[vk::binding(5, 0)]] Buffer<uint4> list_shapes;
[[vk::binding(6, 0)]] Buffer<float4> planes;

// sun_lists.odin's Sun_Grid
struct Sun_Grid {
    float4 u;      // xyz: the plane's first axis; w: the grid's corner along it
    float4 v;
    uint4 dims;    // cells along u, v
    float4 scale;  // x: 1 / cell size
};
[[vk::binding(7, 0)]] ConstantBuffer<Sun_Grid> sun_grid;
[[vk::binding(8, 0)]] Buffer<uint2> sun_cells; // first id, count
[[vk::binding(9, 0)]] Buffer<uint> sun_ids;

uint tile_count(uint cell) { return sun_cells[cell].y; }
uint tile_instance(uint cell, uint k) { return sun_ids[sun_cells[cell].x + k]; }

// The cell of the sun's grid a ray from o starts in, NONE outside (where it can meet nothing)
uint sun_cell(float3 o) {
    float2 c = floor(float2(dot(o, sun_grid.u.xyz) - sun_grid.u.w, dot(o, sun_grid.v.xyz) - sun_grid.v.w) * sun_grid.scale.x);
    if (any(c < 0.0) || any(c >= float2(sun_grid.dims.xy))) return NONE;
    return uint(c.y) * sun_grid.dims.x + uint(c.x);
}

// The march's way, fixed when compiling (*_samples.slang define SAMPLES_MARCH): a run-time
// switch kept both ways' state alive (96 registers, a third of the warps an SM could hold).
#ifdef SAMPLES_MARCH
static const bool EXACT = false;
#else
static const bool EXACT = true;
#endif

#ifndef SOFT
#define GLASS_THROUGH
#include "lib/lights.slang"
[[vk::binding(10, 0)]] ConstantBuffer<Lights> lights; // (the room alone)
static uint g_grids = 0u;
#define GRID_BASE g_grids
#endif
#include "lib/march.slang"
#ifndef SOFT
// E6 step 4: in the room with an open door its own house stops the sun's ray nearly always: tested first, on its few shapes
bool room_blocks(float3 o, float3 d, float3 inv_atlas) {
    float3 q = float3(dot(lights.room[0].xyz, o) + lights.room[0].w, dot(lights.room[1].xyz, o) + lights.room[1].w, dot(lights.room[2].xyz, o) + lights.room[2].w);
    if (lights.room[1].y == 0.0 || any(abs(q) > 1.0)) return false;
    g_grids = LIT_GRIDS;
    bool blocked = instance_blocks(room_house(lights.glow_light.z), o, d, 1e30, inv_atlas);
    g_grids = 0u;
    g_glass_t = 1e30;
    return blocked;
}
#endif

#ifdef SOFT
// S2b, PARKED (2026-12-11, ZSE_WORLD_SOFT_SHADOW=on): right against Cycles (penumbra widths within 0.3 px on the
// light check) but on the 1440p walk the sort 2.0 ms and the disc rays 2.9 for about 0.4% of the
// pixels, against the hard ray's 0.9: not worth its frame time at a 0.5° sun (the user: a feature's
// cost should follow what it shows on screen). Left as a start for a larger sun or a cheaper way.
// The soft shadow: a sun of angular radius atan(w). From a point t along the ray the sun's
// disc is a cone round the ray, w·t wide there. Each pixel is sorted first, every shape in the
// brick cells the ray crosses tested once against the whole cone (the hard march's way):
//   - the cone wholly inside a shape (the ray meets the shape shrunk by w·t): dark. A shell's
//     20 cm wall holds it too, where Quilez's nearest miss (ZSE's field_soft) needs solid
//     blockers: tried first, a 5° sun left the house's shadow pale; and stepping through the
//     brick cells cost 7.3 ms against the hard ray's 0.9;
//   - the cone touching a shape (the ray meets it grown by w·t): the penumbra; such pixels go
//     into a list, and scene_shadow_disc counts their light with exact rays over the sun's
//     disc (as Cycles samples it), one thread a pixel (in this pass a warp waited 16 rays for
//     one such lane: 4.5 ms for about 1% of the pixels);
//   - neither: lit.
// A box or convex shape grown by r has its planes moved out by r, so with r = w·t each plane's
// test stays linear in t: the slab test with w added to (shrunk: taken from) the slope. That
// grows a corner into a corner, not a rounded one: more pixels counted, none lost. Spheres and
// capsules: the ray's closest approach against the radius ± w·t there. The cone can only meet
// shapes listed in the cells it crosses within the pad (bricks.odin): past pad / w (37 m) a
// penumbra may be cut on its lit side.
static const float SOFT_PAD = 0.5; // of a cell (bricks.odin's pad, from main.odin)

// Whether the ray o + d·t (t >= 0) meets shape s grown by w·t (k = 1) or shrunk by it (k = -1)
bool cone_meets(Shape s, float3 o, float3 d, float wk) {
    if (s.kind == 1u || s.kind == 2u) {
        float3 a = s.center, ba = s.kind == 2u ? s.size - s.center : float3(0.0);
        float r = s.kind == 2u ? s.round_ : s.size.x;
        // closest points of the ray and the axis a + ba·u (u in 0..1)
        float3 w0 = o - a;
        float bb = dot(d, ba), cc = dot(ba, ba), dd = dot(d, w0), ee = dot(ba, w0);
        float den = cc - bb * bb;
        float t = den > 1e-12 ? max((bb * ee - cc * dd) / den, 0.0) : max(-dd, 0.0);
        float u = cc > 1e-12 ? clamp((bb * t + ee) / cc, 0.0, 1.0) : 0.0;
        t = max(dot(a + ba * u - o, d), 0.0);
        return length(o + d * t - (a + ba * u)) < r + wk * t;
    }
    float3 rel = o - s.center;
    float3 q = float3(dot(rel, s.t0), dot(rel, s.t1), dot(rel, s.t2));
    float3 qd = float3(dot(d, s.t0), dot(d, s.t1), dot(d, s.t2));
    float tn = 0.0, tf = 1e30;
    // |q + qd·t| <= size + wk·t, per axis: two planes each, a·t <= b
    [unroll] for (uint i = 0; i < 3u; i++) {
        float sz = s.size[i];
        float a0 = qd[i] - wk, b0 = sz - q[i];    //  (q + qd t) <= sz + wk t
        float a1 = -qd[i] - wk, b1 = sz + q[i];   // -(q + qd t) <= sz + wk t
        if (abs(a0) < 1e-12) { if (b0 < 0.0) return false; } else if (a0 > 0.0) tf = min(tf, b0 / a0); else tn = max(tn, b0 / a0);
        if (abs(a1) < 1e-12) { if (b1 < 0.0) return false; } else if (a1 > 0.0) tf = min(tf, b1 / a1); else tn = max(tn, b1 / a1);
    }
    if (tn > tf) return false;
    if (s.kind != 3u) return true;
    for (uint i = 0; i < s.plane_count; i += 4u) {
        float4 pls[4];
        [unroll] for (uint j = 0; j < 4u; j++) pls[j] = planes[s.plane_first + min(i + j, s.plane_count - 1u)];
        [unroll] for (uint j = 0; j < 4u; j++) {
            float4 pl = pls[j];
            float a = dot(pl.xyz, qd) - wk, b = pl.w - dot(pl.xyz, q);
            if (abs(a) < 1e-12) { if (b < 0.0) return false; continue; }
            if (a > 0.0) tf = min(tf, b / a); else tn = max(tn, b / a);
        }
        if (tn > tf) return false;
    }
    return true;
}

static const uint SOFT_LIT = 0, SOFT_EDGE = 1, SOFT_DARK = 2;

// One instance's grid (the prototype's frame; t as in the world), from what was found before
uint soft_grid(Grid G, float3 o, float3 d, float t0, float t1, float w, uint found) {
    float3 inv = 1.0 / guard(d);
    float3 hi = G.lo + float3(G.dims) * G.cell;
    float2 span = box_span(o, inv, G.lo, hi);
    t0 = max(t0, span.x);
    t1 = min(t1, span.y);
    if (t0 > t1) return found;
    int3 dims = int3(G.dims);
    float3 far_side = select(d > 0.0, float3(1.0), float3(0.0));
    float nudge = 1e-4 * G.cell;
    float t = t0;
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
        uint first = cv.y & LIST_FIRST, n_list = cv.y >> LIST_SHIFT;
        for (uint k = 0; k < n_list; k++) {
            uint si = list_number(first + k);
            if (any(seen == si)) continue;
            Shape s = list_shape(G.first_shape + si);
            seen = uint4(si, seen.xyz);
            stat_tests++;
            if (!cone_meets(s, o, d, w)) continue;
            if (cone_meets(s, o, d, -w)) return SOFT_DARK;
            found = SOFT_EDGE;
        }
        t = t_exit + nudge;
    }
    return found;
}

// Lit, edge or dark, over every instance listed for o's sun cell, boxes grown by the pad
uint soft_sort(uint cell, float3 o, float3 d, float w) {
    uint found = SOFT_LIT;
    float3 inv = 1.0 / guard(d);
    uint n = tile_count(cell);
    for (uint k = 0; k < n; k++) {
        Instance I = instance_at(tile_instance(cell, k));
        if ((I.flags & INSTANCE_EXACT) != 0u) continue; // E0's exact instances: not in the parked soft shadow
        Grid G = top.grids[I.proto];
        float pad = SOFT_PAD * G.cell * 1.7320508; // the prototype frame's pad, in any turn
        float2 span = box_span(o, inv, I.lo - pad, I.hi + pad);
        if (span.x > span.y || span.y < 0.0) continue;
        stat_inst++;
        float3 rel = o - I.at;
        float3 lo_ = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
        float3 ld = float3(dot(d, I.c0), dot(d, I.c1), dot(d, I.c2));
        found = soft_grid(G, lo_, ld, max(span.x, 0.0), span.y, w, found);
        if (found == SOFT_DARK) break;
    }
    return found;
}

// The penumbra's light: rays over the sun's disc, a fixed Vogel spiral (stable as the camera
// moves), each through o's sun cell's instances (their boxes grown by the pad: a ray turned off
// the sun by w stays within them for 64 m)
static const uint DISC_RAYS = 16;
float disc_light(uint cell, float3 o, float3 d, float w, float3 inv_atlas) {
    float3 a = normalize(cross(abs(d.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0), d));
    float3 b = cross(d, a);
    uint open = 0;
    for (uint k = 0; k < DISC_RAYS; k++) {
        float r = sqrt((float(k) + 0.5) / float(DISC_RAYS)) * w;
        float phi = float(k) * 2.39996323;
        float3 dk = normalize(d + a * (r * cos(phi)) + b * (r * sin(phi)));
        if (trace_instances(p.counts.x, cell, true, o, dk, 0.0, 1e30, true, 0.0, inv_atlas).inst == NONE) open++;
    }
    return float(open) / float(DISC_RAYS);
}

// the penumbra's list: [0..2] the disc pass's groups (indirect), [3] how many, then pixels
[[vk::binding(10, 0)]] RWStructuredBuffer<uint> edge_list;
static const uint EDGE_FIRST = 4;
#endif

// The pixel's shadow ray: its origin and sun cell; false where none is traced (sky, facing away)
bool shadow_ray(uint2 px, uint4 v, out float3 o, out uint cell) {
    float2 size = p.size_time.xy;
    o = 0.0; cell = NONE;
    if (v.y == NONE) return false;
    float2 uv = (2.0 * (float2(px) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float t = asfloat(v.x);
    float3 n = unpack_normal(v.w);
    if (dot(n, d) > 0.0) n = -n;
    if (dot(n, p.sun.xyz) <= 0.0) return false;
    float3 q = p.eye.xyz + d * t;
    float pix = 2.0 / (p.forward.w * size.y);
    // off the surface: exact hits need 2 mm (as the check view); hits on the samples alone may
    // lie up to a voxel off, and starting closer leaves acne
    float off = EXACT ? 2e-3 : 2.0 * p.ground.z + pix * t;
#ifdef SOFT
    off = 3e-3; // the surface itself, grown by w·t, must not reach the start: w·0.5 m is 2.2 mm
#endif
    o = q + n * off;
    cell = sun_cell(o);
    return true;
}

float3 inv_atlas_size() {
    return 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES);
}

void hide(uint i, uint4 v, float hidden) {
    uint amount = uint(hidden * 255.0 + 0.5);
    if (amount != 0u) vis[i].z = (v.z & 0xffffffu) | (amount << 24);
}

#ifdef DISC
// scene_shadow_disc: the listed penumbra pixels, one thread each (dispatched indirectly)
[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (id.x >= edge_list[3]) return;
    uint i = edge_list[EDGE_FIRST + id.x];
    uint w_ = uint(p.size_time.x);
    uint4 v = vis[i];
    float3 o; uint cell;
    shadow_ray(uint2(i % w_, i / w_), v, o, cell);
    hide(i, v, 1.0 - disc_light(cell, o, p.sun.xyz, p.ground.w, inv_atlas_size()));
}
#else
[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    uint i = id.y * uint(size.x) + id.x;
    uint4 v = vis[i];
    float3 o; uint cell;
    if (shadow_ray(id.xy, v, o, cell) && cell != NONE) {
#ifdef SOFT
        uint sorted = soft_sort(cell, o, p.sun.xyz, p.ground.w);
        if (sorted == SOFT_DARK) hide(i, v, 1.0);
        if (sorted == SOFT_EDGE) {
            uint slot;
            InterlockedAdd(edge_list[3], 1u, slot);
            edge_list[EDGE_FIRST + slot] = i;
            InterlockedMax(edge_list[0], slot / 64u + 1u);
            edge_list[1] = 1u; edge_list[2] = 1u;
        }
#else
        if (room_blocks(o, p.sun.xyz, inv_atlas_size()) || trace_instances(p.counts.x, cell, EXACT, o, p.sun.xyz, 0.0, 1e30, true, 0.0, inv_atlas_size()).inst != NONE)
            hide(i, v, 1.0);
        else if (g_glass_t.x < 1e30) hide(i, v, 1.0 - pow(p.ground.w, float(glass_met(1e30)))); // E6 step 4: through a window (scene_shade tints it)
#endif
    }
    if ((p.counts.z & 16u) != 0u)
        frame_image[id.xy] = float4(float3(min(stat_inst, 255u), min(stat_cells, 255u), min(stat_tests, 255u)) / 255.0, 1.0);
}
#endif
