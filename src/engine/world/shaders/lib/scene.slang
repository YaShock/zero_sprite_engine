// The scene's GPU layouts (mirrored in src/engine/world/scene/gpu.odin and bricks.odin) and the shapes'
// distance (as ZSE's field_shape_dist, field.odin). Included by the shaders in ../.

struct Shape {
    float3 center; uint kind;        // 0 box, 1 sphere, 2 capsule, 3 convex
    float3 size;   uint material;
    float3 t0;     float round_;
    float3 t1;     uint plane_first;
    float3 t2;     uint plane_count;
    float3 lo;     uint core;
    float3 hi;     uint pad;
};

struct Instance {
    float3 at; uint first_shape;
    float3 c0; uint shape_count;
    float3 c1; uint proto;
    float3 c2; uint flags;   // INSTANCE_EXACT
    float3 lo; uint box_material; // INSTANCE_BOX: its shape's material
    float3 hi; uint box_shape;    // and its number in the prototype
};

// A prototype's grid of cells in its own frame, each cell BRICK voxels a side. A cell is a
// uint2: x a brick's number where a surface may cross it, else EMPTY | the distance from its
// middle to the nearest surface in millimetres (a bound: never more than the true distance);
// y the brick's shapes (those within a voxel of it): first | count << 24, counted in uints in this same buffer, behind
// the cells: their numbers in the prototype. A brick without distances (Grid.distances) has UNSAMPLED in its number.
struct Grid {
    float3 lo;   float cell;
    uint3 dims;  uint first_cell;
    uint first_shape; uint shape_count; float voxel; uint distances;
};

// The march's uniform block (src/engine/world/scene/bricks.odin, Top_Block).
static const uint MAX_INSTANCES = 16384;
static const uint TOP_INSTANCES = 512; // the first ones, in the uniform block as well
static const uint MAX_GRIDS = 256;
static const uint LIT_GRIDS = MAX_GRIDS / 2; // grids[LIT_GRIDS + proto]: the GI's and AO's (fewer shapes: no relief), src/engine/world/scene/bricks.odin
struct Top {
    Instance instances[TOP_INSTANCES]; // instance_at's
    Grid grids[MAX_GRIDS];
    uint4 counts; // x: the tree's nodes
};
static const uint NONE = 0xffffffffu;
// The instances, then the tree of boxes over them (src/engine/world/scene/objects.odin); a texel buffer, bound with `top`
// (engine/resources.odin's Table). Only the rows used are read: an instance's box is two of six.
[[vk::binding(60, 0)]] Buffer<uint4> object_rows;
// The first TOP_INSTANCES from the uniform block: the constant cache is the faster by far on Pascal (drawing the maze's shapes
// 0.63 ms, 0.81 from the rows alone)
#ifndef NO_TOP // (a program without `top` that includes this)
Instance instance_at(uint i) {
    if (i < TOP_INSTANCES) return top.instances[i];
    uint4 a = object_rows[6u * i], b = object_rows[6u * i + 1u], c = object_rows[6u * i + 2u], d = object_rows[6u * i + 3u], e = object_rows[6u * i + 4u], f = object_rows[6u * i + 5u];
    Instance I;
    I.at = asfloat(a.xyz); I.first_shape = a.w;
    I.c0 = asfloat(b.xyz); I.shape_count = b.w;
    I.c1 = asfloat(c.xyz); I.proto = c.w;
    I.c2 = asfloat(d.xyz); I.flags = d.w;
    I.lo = asfloat(e.xyz); I.box_material = e.w;
    I.hi = asfloat(f.xyz); I.box_shape = f.w;
    return I;
}
#endif
// for (uint n = 0u; n < top.counts.x;) { Node N = node_at(n); if (its box is missed) { n = N.next; continue; } n++; if (N.instance != NONE) ... }
struct Node {
    float3 lo; uint instance; // NONE: its two halves follow
    float3 hi; uint next;     // the node after all of its own
};
Node node_at(uint n) {
    uint4 a = object_rows[6u * MAX_INSTANCES + 2u * n], b = object_rows[6u * MAX_INSTANCES + 2u * n + 1u];
    Node N;
    N.lo = asfloat(a.xyz); N.instance = a.w;
    N.hi = asfloat(b.xyz); N.next = b.w;
    return N;
}

// E0: an instance without a grid: its shape_count shapes, at first_shape in the scene's shapes and
// in list_shapes, are met exactly
static const uint INSTANCE_EXACT = 1u;
// and its one shape is an upright, unrounded box: its world bounds lo, hi (rays and distances read no shape)
static const uint INSTANCE_BOX = 2u;
// 2026-12-20: the point lights' shadow rays pass it (lights_trace sets g_lights_pass): a fire's own
// wood, its flame's light coming from all round it, not from the light's one point
static const uint INSTANCE_LIGHTS_PASS = 4u;

// Signed distance to a box given by its corners (negative inside).
float box_signed_dist(float3 x, float3 lo, float3 hi) {
    float3 e = max(lo - x, x - hi);
    return length(max(e, 0.0)) + min(max(e.x, max(e.y, e.z)), 0.0);
}
static const uint ALL = 0xfffffffdu;   // a tile list too long: test every instance
static const uint TILE_LIST = 32;     // uints a tile in tile_lists (instance_tiles.slang)
static const uint GROUND = 0xfffffffeu;
// What a pixel shows (vis; scene/gpu.odin's seen_pack): x its distance; y its object's number (16 bits), and above it its
// material's number from 256 on (GROUND, NONE: whole; the ground's material is under 256); z the material's lower 8 bits, the
// shape (16), how much of the sun is hidden (8); w its normal
uint seen_instance(uint y) { return y < ALL ? y & 0xffffu : y; }
uint seen_material(uint4 v) { return (v.z & 0xffu) | (v.y < ALL ? (v.y >> 16) << 8 : 0u); }
uint2 seen_pack(uint instance, uint material, uint shape) { return uint2(instance | ((material >> 8) << 16), (material & 0xffu) | (shape << 8)); }
static const uint EMPTY = 0x80000000u, UNSAMPLED = 0x40000000u;
static const uint LIST_SHIFT = 24;
static const uint LIST_FIRST = 0xffffffu;
static const uint BRICK = 8;          // voxels per cell side; a brick stores BRICK + 1 samples a side (the corners)
static const uint SAMPLES = BRICK + 1;
static const uint ATLAS_X = 64;       // bricks along x and y of the atlas; z grows
static const uint ATLAS_Y = 64;

uint3 brick_origin(uint b) {
    return uint3(b % ATLAS_X, (b / ATLAS_X) % ATLAS_Y, b / (ATLAS_X * ATLAS_Y)) * SAMPLES;
}

float3 guard(float3 d) {
    return float3(abs(d.x) < 1e-12 ? 1e-12 : d.x, abs(d.y) < 1e-12 ? 1e-12 : d.y, abs(d.z) < 1e-12 ? 1e-12 : d.z);
}

float2 box_span(float3 o, float3 inv, float3 lo, float3 hi) {
    float3 a = (lo - o) * inv, b = (hi - o) * inv;
    float3 mn = min(a, b), mx = max(a, b);
    return float2(max(max(mn.x, mn.y), mn.z), min(min(mx.x, mx.y), mx.z));
}

float point_box_dist(float3 p, float3 lo, float3 hi) {
    return length(max(max(lo - p, p - hi), 0.0));
}

float box_box_dist(float3 alo, float3 ahi, float3 blo, float3 bhi) {
    return length(max(max(alo - bhi, blo - ahi), 0.0));
}

// 2026-12-31 (step 5 of "Merging NME"): the scene's shapes that are vfx looks, kind 5 (scene/gpu.odin's
// shape_pack): a box (center, size, t0..t2) holding the look's shape, round_ its look units a metre, its
// look's number in plane_count and its slots at plane_first in `planes`. The scene's file defines
// VFX_SHAPES and look_shape_dist (vfx.world_source); the stand-in (shaders/shapes/shapes.slang) nothing.
#include "shapes.slang"
#ifdef VFX_SHAPES
// The distance at q (the shape's own frame: from its centre along its axes, metres) to look number index
// (its slots at base in planes, scale look units a metre), cut to its box of half sizes size
float look_shape_at(int index, uint base, float scale, float3 size, float3 q) {
    float3 e = abs(q) - size;
    float box = length(max(e, 0.0)) + min(max(e.x, max(e.y, e.z)), 0.0);
    return max(box, look_shape_dist(index, base, q * scale) / scale);
}
float look_shape_local(Shape s, float3 q) { return look_shape_at(int(s.plane_count), s.plane_first, s.round_, s.size, q); }

// Whether such a shape lies on the way o + d t, t0 < t < t1 (its own frame; d of any length): the shape
// maps' shadows (lib/shape_map.slang, lib/lamp_maps.slang). leave: the way starts on a surface, maybe its
// own: out of the shape first, so that it doesn't shadow itself.
static const uint LOOK_SHADOW_STEPS = 64;
bool look_shape_met(int index, uint base, float scale, float3 size, float3 o, float3 d, float t0, float t1, bool leave) {
    float len = length(d);
    if (len < 1e-9 || t0 >= t1) return false;
    float3 u = d / len;
    float t = t0 * len, to = t1 * len;
    float k = look_shape_at(index, base, scale, size, o + u * t);
    uint i = 0u;
    if (leave) for (; i < LOOK_SHADOW_STEPS && k < 1e-3 && t < to; i++) {
        t += max(-k, 0.0) + 5e-3;
        k = look_shape_at(index, base, scale, size, o + u * t);
    }
    for (; i < LOOK_SHADOW_STEPS && t < to; i++) {
        if (k < 1e-3) return true;
        t += k;
        k = look_shape_at(index, base, scale, size, o + u * t);
    }
    return false;
}
#endif

// Signed distance from p (the prototype's frame) to a shape; outside a convex shape a bound.
// Reads the includer's `planes` (a StructuredBuffer or a texel Buffer of float4).
float shape_dist(Shape s, float3 p) {
    if (s.kind == 1u) return length(p - s.center) - s.size.x;
    if (s.kind == 2u) {
        float3 ba = s.size - s.center, pa = p - s.center;
        float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-12), 0.0, 1.0);
        return length(pa - ba * h) - s.round_;
    }
    float3 rel = p - s.center;
    float3 q = float3(dot(rel, s.t0), dot(rel, s.t1), dot(rel, s.t2));
#ifdef VFX_SHAPES
    if (s.kind == 5u) return look_shape_local(s, q);
#endif
    if (s.kind == 0u) {
        float3 e = abs(q) - (s.size - s.round_);
        return length(max(e, 0.0)) + min(max(e.x, max(e.y, e.z)), 0.0) - s.round_;
    }
    float3 e = abs(q) - s.size;
    float d = length(max(e, 0.0)) + min(max(e.x, max(e.y, e.z)), 0.0);
    for (uint i = 0; i < s.plane_count; i++) {
        float4 pl = planes[s.plane_first + i];
        d = max(d, dot(pl.xyz, q) - pl.w);
    }
    return d;
}

// The grid holding a global cell number (few prototypes: a plain search).
uint grid_of_cell(StructuredBuffer<Grid> grids, uint n_grids, uint cell) {
    for (uint k = 0; k < n_grids; k++) {
        Grid G = grids[k];
        if (cell >= G.first_cell && cell < G.first_cell + G.dims.x * G.dims.y * G.dims.z) return k;
    }
    return NONE;
}

uint3 cell_coords(Grid G, uint cell) {
    uint i = cell - G.first_cell;
    return uint3(i % G.dims.x, (i / G.dims.x) % G.dims.y, i / (G.dims.x * G.dims.y));
}

float2 oct_wrap(float2 v) {
    return (1.0 - abs(v.yx)) * select(v >= 0.0, float2(1.0), float2(-1.0));
}

uint pack_normal(float3 n) {
    n /= abs(n.x) + abs(n.y) + abs(n.z);
    float2 e = n.z >= 0.0 ? n.xy : oct_wrap(n.xy);
    uint2 u = uint2(round(saturate(e * 0.5 + 0.5) * 65535.0));
    return u.x | (u.y << 16);
}

float3 unpack_normal(uint v) {
    float2 e = float2(v & 0xffffu, v >> 16) / 65535.0 * 2.0 - 1.0;
    float3 n = float3(e, 1.0 - abs(e.x) - abs(e.y));
    if (n.z < 0.0) n.xy = oct_wrap(n.xy);
    return normalize(n);
}
