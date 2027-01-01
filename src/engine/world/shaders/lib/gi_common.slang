// S2c: what the GI passes (gi_cells, gi_gather) share: one set of
// bindings (src/engine/world/gi.odin's gi_create), the scene's push constants, NME's exact rays
// (lib/march.slang) and the shading model (lib/light.slang). 2026-12-19: the probe grid (ZSE's
// cascades, S2c-E2) removed, the user's call: the surface probes and the world cache in its place
// (shelved/gi_grid_2026-12-19 has it).
#include "scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ground material, flags, atlas layers
    float4 ground;    // half size x, z, voxel, 0
};
[[vk::push_constant]] ConstantBuffer<Push> p;

// gi.odin's Gi_Block
struct Gi {
    float4 gains;   // x: the bounce, y: the sky's light (1; 0 to check)
    float4 ao;      // scene_ao (the day's) or sky_open (the night's, ZSE_WORLD_NIGHT_AO): radius (0: none), strength; z: ZSE_WORLD_GI_REFERENCE's rays (0: none); w: the night's gather (1)
    float4 cells;   // the surface cells (lib/gi_cells.slang): x: rays a seen cell a frame, y: rays kept at most, z: this frame's number, w: rays while young
    float4 filter;  // gi_filter: x: its radius (texels; 0: none)
    float4 wake;    // gi.odin's gi_wake: x: the spheres below, y: 1: every cell, z: 1: settled cells sleep (gc_due)
    float4 spheres[16]; // where the light or an object changed this frame: the cells in them wake
};
[[vk::binding(0, 0)]] ConstantBuffer<Gi> gi;
[[vk::binding(1, 0)]] RWStructuredBuffer<uint4> gather;   // a quarter of the screen each way: the light (rgb as halves: x, y), the surface's packed normal (z) and its place along pixel_ray_raw (w; 0: none)
[[vk::binding(2, 0)]] ConstantBuffer<Top> top;
[[vk::binding(3, 0)]] Buffer<uint2> cells;
[[vk::binding(4, 0)]] Sampler3D<float> field;
[[vk::binding(5, 0)]] Buffer<uint4> list_shapes;
[[vk::binding(6, 0)]] Buffer<float4> planes;
[[vk::binding(7, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(8, 0)]] ConstantBuffer<Light> light;
[[vk::binding(9, 0)]] StructuredBuffer<uint4> vis;
#include "lights.slang"
[[vk::binding(10, 0)]] ConstantBuffer<Lights> lights;    // E3: point and spot lights (the rays' hits are lit by them)

// the march's tile lists: none here (every instance is tested)
// E3: the sun lists (scene/sun_lists.odin, as scene_shadow): a sun ray tests only its cell's
// instances (the dusk town's 6° sun crossed whole rows of houses' groups: +1.1 ms of GI rays)
struct Sun_Grid {
    float4 u;      // xyz: the plane's first axis; w: the grid's corner along it
    float4 v;
    uint4 dims;    // cells along u, v
    float4 scale;  // x: 1 / cell size
};
[[vk::binding(11, 0)]] ConstantBuffer<Sun_Grid> sun_grid;
[[vk::binding(12, 0)]] Buffer<uint2> sun_cells; // first id, count
[[vk::binding(13, 0)]] Buffer<uint> sun_ids;
[[vk::binding(14, 0)]] StructuredBuffer<float4> sky_map; // E3f: the air's sky (lib/light.slang)
uint tile_count(uint cell) { return sun_cells[cell].y; }
uint tile_instance(uint cell, uint k) { return sun_ids[sun_cells[cell].x + k]; }
// The cell of the sun's grid a ray from o starts in, NONE outside (where it can meet nothing)
uint sun_cell(float3 o) {
    float2 c = floor(float2(dot(o, sun_grid.u.xyz) - sun_grid.u.w, dot(o, sun_grid.v.xyz) - sun_grid.v.w) * sun_grid.scale.x);
    if (any(c < 0.0) || any(c >= float2(sun_grid.dims.xy))) return NONE;
    return uint(c.y) * sun_grid.dims.x + uint(c.x);
}
// Whether x (normal n) sees the sun: through its sun cell's instances
float3 glass_tint(uint panes) { return panes == 0u ? 1.0 : panes == 1u ? light.glass.rgb : light.glass.rgb * light.glass.rgb; }
// m: how wide the room's fires count as together (a holder of candles). As a point, a ray meeting the wax 3 cm under
// a flame brought back 1000 times a wall's light: a lit square on the wall (2026-12-23)
static const float ROOM_FIRE_WIDE = 0.15;
float3 gi_sun_open(float3 x, float3 n, float3 inv_atlas) { // (rgb: through window panes, tinted)
    if (dot(n, p.sun.xyz) <= 0.0) return 0.0;
    float3 o = x + n * 2e-3;
    uint cell = sun_cell(o);
    if (cell == NONE) return 1.0;
    g_glass_t = 1e30;
    if (trace_instances(p.counts.x, cell, true, o, p.sun.xyz, 0.0, 1e30, true, 0.0, inv_atlas).inst != NONE) return 0.0;
    return glass_tint(glass_met(1e30));
}

#include "gi_cells.slang" // 2026-12-19: the light kept on the objects (the gather's and the bounce's)
#define GLASS_THROUGH
#define GRID_BASE LIT_GRIDS // the GI's and AO's rays walk the grids without relief
#include "march.slang"
#include "light.slang"

float3 inv_atlas() {
    return 1.0 / float3(ATLAS_X * SAMPLES, ATLAS_Y * SAMPLES, max(p.counts.w, 1u) * SAMPLES);
}

// Instance i's distance at x: the bricks' samples in a brick cell (clamped to ± a cell), an empty
// cell's bound elsewhere (never more than the true distance); outside its grid, the distance to its
// shapes' box (the grid reaches a voxel past them: its own box read 4 cm short, which darkened the
// light check's open wall by 13% through the AO)
float instance_dist(uint i, float3 x) {
    Instance I = instance_at(i);
    if ((I.flags & INSTANCE_BOX) != 0u) return box_signed_dist(x, I.lo, I.hi); // E0: the box is the shape
    float3 rel = x - I.at;
    float3 q = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
    if ((I.flags & INSTANCE_EXACT) != 0u) { // E0: its shapes' exact distances
        float d = 1e30;
        for (uint k = 0; k < I.shape_count; k++) d = min(d, shape_dist(list_shape(I.first_shape + k), q));
        return d;
    }
    Grid G = top.grids[LIT_GRIDS + I.proto]; // the GI's grid (the shadow's, with relief and pieces, changed the AO by under 0.3%)
    float3 hi = G.lo + float3(G.dims) * G.cell;
    float out_ = point_box_dist(q, G.lo, hi);
    if (out_ > 0.0) return max(out_, point_box_dist(x, I.lo, I.hi));
    int3 c = clamp(int3(floor((q - G.lo) / G.cell)), int3(0), int3(G.dims) - 1);
    float3 cell_lo = G.lo + float3(c) * G.cell;
    uint v = cells[G.first_cell + uint(c.x) + G.dims.x * (uint(c.y) + G.dims.y * uint(c.z))].x;
    if ((v & EMPTY) != 0u) return float(v & ~EMPTY) * 1e-3 - length(q - (cell_lo + 0.5 * G.cell));
    return brick_at(v, clamp((q - cell_lo) / G.voxel, 0.0, float(BRICK)), inv_atlas());
}

float ground_dist(float3 x) {
    return (abs(x.x) <= p.ground.x && abs(x.z) <= p.ground.y) ? x.y : 1e30;
}

// The scene's distance at x (instance_dist's, the ground's); instances whose box is further than
// `reach` are skipped (their distance only known to be more)
float scene_dist(float3 x, float reach = 1e30) {
    float d = ground_dist(x);
    for (uint at = 0u; at < top.counts.x;) {
        Node N = node_at(at);
        if (point_box_dist(x, N.lo, N.hi) > min(reach, d)) { at = N.next; continue; }
        at++;
        if (N.instance != NONE) d = min(d, instance_dist(N.instance, x));
    }
    return d;
}

static const uint AO_NEAR = 8; // scene_ao's and sky_open's instances read at most
// S2d: how much of the sky's light reaches P (normal N), 0..1 (2026-12-19: back, option 5 of the GI
// review: the darkening finer than the surface cells, in the gather): ZSE's courtyard_ao (after Unreal's
// distance-field AO) on the bricks' distances. Five cones (along N, four tilted 45° from it, ~35°
// wide at the half angle), each sampled at AO_SAMPLES distances from 5 cm to 0.9 × the radius; a sample
// t away finding geometry h off hides 1 - h / (t·tan) of its cone, fading out as 1 - (t / radius)²;
// a cone keeps its most hidden sample, the cones weighted by the cosine, the result × the strength.
// gi.ao: radius (0: none), strength. Differs from ZSE: 3 samples a cone (ZSE: 4; its fit found 3 as
// good), and only the instances whose box is within the radius are read (listed once: reading
// every instance's box at each of 20 samples cost 0.68 ms in the town of 18 houses).
static const uint AO_SAMPLES = 3;
float scene_ao(float3 P, float3 N) {
    float radius = gi.ao.x;
    if (radius <= 0.0) return 1.0;
    float3 T = normalize(cross(N, abs(N.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0)));
    float3 B = cross(N, T);
    const float TAN = 0.7, T0 = 0.05;
    float grow = pow(0.9 * radius / T0, 1.0 / float(AO_SAMPLES - 1u));
    float inv_r2 = 1.0 / (radius * radius);
    float3 from = P + N * 0.02;
    uint near_[AO_NEAR];
    uint n_near = 0;
    for (uint at = 0u; at < top.counts.x && n_near < AO_NEAR;) {
        Node N = node_at(at);
        if (point_box_dist(from, N.lo, N.hi) > radius) { at = N.next; continue; }
        at++;
        if (N.instance != NONE) near_[n_near++] = N.instance;
    }
    float hidden = 0.0, weights = 0.0;
    for (uint c = 0; c < 5u; c++) {
        float3 side = c == 1u ? T : c == 2u ? -T : c == 3u ? B : -B;
        float3 d = c == 0u ? N : (N + side) * 0.70710678;
        float w = c == 0u ? 1.0 : 0.70710678;
        float most = 0.0, t = T0;
        for (uint i = 0; i < AO_SAMPLES; i++) {
            float3 x = from + d * t;
            // E2: past TAN·t a sample hides nothing, so a shape whose box is further (or further than
            // the nearest so far) is not read (the broken wall's ~170 convex cells: AO 0.46 -> ms)
            float h = min(ground_dist(x), TAN * t);
            for (uint k = 0; k < n_near; k++) {
                Instance I = instance_at(near_[k]);
                if (point_box_dist(x, I.lo, I.hi) >= h) continue;
                h = min(h, instance_dist(near_[k], x));
            }
            most = max(most, (1.0 - clamp(h / (TAN * t), 0.0, 1.0)) * (1.0 - t * t * inv_r2));
            t *= grow;
        }
        hidden += w * most;
        weights += w;
    }
    return 1.0 - gi.ao.y * hidden / weights;
}


// E3j: how much of the sky's light reaches P (normal N) at night, without GI rays (gi.odin's night):
// five cones (S2d's AO, ZSE's courtyard_ao, after Unreal's distance-field AO), but out to the radius with SKY_SAMPLES samples and no fading (a wall 1.5 m
// across hides the sky as much as one beside), a sample's share smoothed (smoothstep: a clamp drew
// creases on plain walls), each cone weighted by its cosine and by how high it looks (the sky's
// light comes from above: a cone at the horizon 0.1, straight up 1.1).
// (Tried: 13 narrower cones, 0.63 ms more at 1440p; objects listed out to 1.7 x the radius, 0.17 ms
// more: the same error.)
static const uint SKY_SAMPLES = 5;
static const uint SKY_CONES = 5;
float sky_open(float3 P, float3 N) {
    float radius = gi.ao.x;
    if (radius <= 0.0) return 1.0;
    float3 T = normalize(cross(N, abs(N.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0)));
    float3 B = cross(N, T);
    const float TAN = 0.7, T0 = 0.1;
    float grow = pow(radius / T0, 1.0 / float(SKY_SAMPLES - 1u));
    float3 from = P + N * 0.02;
    uint near_[AO_NEAR];
    uint n_near = 0;
    for (uint at = 0u; at < top.counts.x && n_near < AO_NEAR;) {
        Node N = node_at(at);
        if (point_box_dist(from, N.lo, N.hi) > radius) { at = N.next; continue; }
        at++;
        if (N.instance != NONE) near_[n_near++] = N.instance;
    }
    float hidden = 0.0, weights = 0.0;
    for (uint c = 0; c < SKY_CONES; c++) {
        float3 side = c == 1u ? T : c == 2u ? -T : c == 3u ? B : -B;
        float3 d = c == 0u ? N : (N + side) * 0.70710678;
        float w = (c == 0u ? 1.0 : 0.70710678) * (max(d.y, 0.0) + 0.1);
        float most = 0.0, t = T0;
        for (uint i = 0; i < SKY_SAMPLES; i++) {
            float3 x = from + d * t;
            float h = min(ground_dist(x), TAN * t);
            for (uint k = 0; k < n_near; k++) {
                Instance I = instance_at(near_[k]);
                if (point_box_dist(x, I.lo, I.hi) >= h) continue;
                h = min(h, instance_dist(near_[k], x));
            }
            most = max(most, 1.0 - smoothstep(0.0, 1.0, h / (TAN * t))); // a cone keeps its most hidden sample (a product counted one wall at each)
            t *= grow;
        }
        hidden += w * most;
        weights += w;
    }
    return 1.0 - gi.ao.y * hidden / weights;
}

// The camera's ray through pixel px, not normalised (its part along the eye's forward is forward.w)
float3 pixel_ray_raw(uint2 px) {
    float2 size = p.size_time.xy;
    float2 uv = (2.0 * (float2(px) + 0.5) - size) / size.y;
    return p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y;
}

// The camera's ray through pixel px and what it met (vis): the point and its normal facing the eye
bool pixel_surface(uint2 px, out float3 P, out float3 N, out float t) {
    float2 size = p.size_time.xy;
    uint4 v = vis[px.y * uint(size.x) + px.x];
    P = 0.0; N = float3(0, 1, 0); t = 0.0;
    if (v.y == NONE) return false;
    float2 uv = (2.0 * (float2(px) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    t = asfloat(v.x & 0x7fffffffu);
    N = unpack_normal(v.w);
    if (dot(N, d) > 0.0) N = -N;
    P = p.eye.xyz + d * t;
    return true;
}

// The radiance a ray from o along d brings back (rgb) and how far it went (a, at most far_): a hit
// shaded as the picture shades it, the sun (a hard shadow ray), times the bounce the surface cells'
// light there, the point and spot lights, its glow; a miss the sky
float4 gi_trace(float3 o, float3 d, float far_) {
    g_glass_t = 1e30;
    Hit h = trace_instances(p.counts.x, NONE, true, o, d, 0.0, 1e30, false, 0.0, inv_atlas());
    float2 panes_t = g_glass_t;
    float t = h.t;
    float3 n = float3(0, 1, 0);
    uint mat = p.counts.y;
    bool met = h.inst != NONE;
    uint inst = h.inst;
    if (met) {
        Instance I = instance_at(h.inst);
        n = normalize(I.c0 * h.n.x + I.c1 * h.n.y + I.c2 * h.n.z);
        mat = h.material;
    }
    if (d.y < 0.0) { // the ground
        float tg = -o.y / d.y;
        float3 q = o + d * tg;
        if (tg < t && abs(q.x) <= p.ground.x && abs(q.z) <= p.ground.y) { t = tg; n = float3(0, 1, 0); mat = p.counts.y; met = true; inst = GROUND; }
    }
    float3 through = glass_tint((panes_t.x < t ? 1u : 0u) + (panes_t.y < t ? 1u : 0u)); // the window panes on the way
    if (!met) return float4(gi.gains.y * sky_light(d) * through, far_);
    if (dot(n, d) > 0.0) n = -n;
    float3 x = o + d * t, V = -d;
    float3 lit = 0.0;
    if (light.sun_light.r + light.sun_light.g + light.sun_light.b > 0.0 ) lit = gi_sun_open(x, n, inv_atlas());
    float4 m0 = materials[2 * mat], m1 = materials[2 * mat + 1];
    float3 c_ = pbr_direct(n, V, light.sun.xyz, light.sun_light.rgb * lit, light.sun_light.w, m0.rgb, m0.w, m1.x, m1.y);
    float3 ind = gc_light_at(inst, x, n).rgb;
    c_ += gi.gains.x * m0.rgb * (1.0 - m1.x) * pbr_diffuse_albedo(dot(n, V), m0.w) * ind;
    // E3: the point and spot lights (a shadow ray each) and the surface's own glow. (Tried: one light
    // a ray, picked by its unshadowed light: it saved 0.09 ms of the dusk town's 2.6 and made the
    // probes noisy, up to 33 levels; the dusk's GI cost is the low sun's long shadow rays)
    for (uint k = 0; k < lights.count.x; k++) {
        float3 L; float dist;
        float3 e = light_irradiance(k, x, L, dist);
        float room = lights.facing[k].w; // a fire in the room: one of them bounces for all (their mean strength over its own now), its whole light, past its radius too: what the walls get of it is what they give back
        if (room < 0.0) continue;
        if (room > 0.0) e = in_room(x + n * 0.02) ? lights.power[k].rgb * room / (dist * dist + ROOM_FIRE_WIDE * ROOM_FIRE_WIDE) : e * room;
        if (max(e.r, max(e.g, e.b)) * dot(n, L) <= 0.0) continue; // out of its radius, or behind
        g_glass_t = 1e30;
        g_skip = NONE;
        if (((lights.glow_light.w >> k) & 1u) != 0u) { // (as lights_trace)
            if (!(room_shadowless(lights.glow_light.z) && in_room(x + n * 0.02)) && instance_blocks(room_house(lights.glow_light.z), x + n * 2e-3, L, dist - light_skip(k, L), inv_atlas())) continue;
            g_skip = room_house(lights.glow_light.z);
        }
        bool open = (g_skip != NONE && (lights.glow_light.z & 0x80000000u) != 0u && in_room(x + n * 0.02)) || trace_instances(p.counts.x, NONE, true, x + n * 2e-3, L, 0.0, dist - light_skip(k, L), true, 0.0, inv_atlas()).inst == NONE;
        g_skip = NONE;
        if (open)
            c_ += pbr_direct(n, V, L, e * glass_tint(glass_met(1e30)), 1.0, m0.rgb, m0.w, m1.x, m1.y);
    }
    if ((asuint(m1.w) & 0x80000000u) == 0u) c_ += material_emission(mat); // (a glowing object with a light of its own: the light brings it)
    return float4(c_ * through, min(t, far_));
}
