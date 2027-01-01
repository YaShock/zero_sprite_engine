// 2026-12-19 (the user: "store the light on the objects", option 1 of the GI review): the light
// a surface receives (the cosine-weighted mean radiance, pbr_sh's form) kept in cells fixed to the
// objects, not to the screen: a cell is a square of one face of an instance in its own frame (the
// face the surface turns to, of the 6 of its box: a box projection, which every shape has, whatever
// its formula), GC_BASE m a side near the eye, twice as big at each doubling of the distance past
// GC_NEAR, and a slab of the depth along that face's axis (two surfaces facing alike at different
// depths get their own cells). The ground's cells are in the world's frame. Cells live in a hash
// table (no atlas to lay out: instances may come, go and move; a cell keeps its point in its
// instance's frame, so it moves with it). gi_cells traces each cell seen lately a few rays a frame
// (more while young), their hits reading the cells there (the bounce: more over the frames);
// gi_cells_smooth averages each cell with its 8 neighbours on its plane (a cell's own rays are too
// few: cell-sized blotches); the gather (gi_gather) reads the 4 smoothed cells round each texel,
// blended, young cells faded in over the level before (the levels change as the eye moves). A cell stays put as the eye moves: its rays' stratified sequence carries on and nothing
// is reprojected. Included by gi_common after its bindings.
static const uint GC_CAP = 262144;  // cells (gi.odin's GI_CELLS)
static const uint GC_PROBE = 8;     // slots tried
static const float GC_BASE = 0.25;  // metres: a cell's side near the eye
static const float GC_NEAR = 8.0;   // metres: past this, a cell doubles at each doubling of the distance
static const float GC_MAX_LEVEL = 7.0;
static const float GC_SLAB = 2.0;   // a slab of depth: this many cells' sides
static const uint GC_KEEP = 1024;   // frames a cell stays unasked for (120 until the cells sleep: a sleeping cell's rays ask seldom)
static const uint GC_LIVE = 8;      // frames after a ray last asked for it that a cell still traces (one out of view: 2, as all until then)
// 2026-12-24 (the GI rework's step 1): a cell traces every frame until it holds GC_FULL rays, every 4th
// (2026-12-25: 8th) until its mean is full (gi.cells.y), then every 16th, a watch for what gi_wake (gi.odin) didn't tell;
// woken it holds GC_WOKEN: every frame again, the new light soon half its mean and more
static const float GC_FULL = 256.0;
static const float GC_WOKEN = 128.0;

[[vk::binding(15, 0)]] RWStructuredBuffer<uint> gc_keys;     // 0: free, else the cell's check
[[vk::binding(16, 0)]] RWStructuredBuffer<float4> gc_light;  // its rays' mean (rgb), w: the rays it has kept (as a float)
[[vk::binding(17, 0)]] RWStructuredBuffer<float4> gc_point;  // where it was made, in its instance's frame (xyz), the normal there (w: packed)
[[vk::binding(18, 0)]] RWStructuredBuffer<uint> gc_asked;    // the frame it was last asked for × 2, + 1 if seen (by the gather)
[[vk::binding(20, 0)]] RWStructuredBuffer<uint4> gc_meta;    // its instance, level, face, slab (as int)
[[vk::binding(21, 0)]] RWStructuredBuffer<float4> gc_smooth; // gi_cells_smooth's: rgb, w: the rays behind it
[[vk::binding(22, 0)]] RWStructuredBuffer<float4> gc_fast;   // its last GC_FAST rays' mean (rgb), w: the rays in it (gi_cells' change test)
static const float GC_FAST = 32.0;
static const float GC_GROWN = 128.0; // rays a cell holds to count as grown (gc_bilinear)

// how a lookup treats the cells: 2 makes and marks them seen (the gather), 1 makes and marks them
// asked (a seen cell's rays), 0 only reads (an only-asked cell's rays: the bounce goes no further)
static uint gc_mode = 1u;

// (2026-12-25: a cell only the seen ones' rays meet, half of those tracing in the maze, brings a second bounce: every frame for its
// first GC_FAST rays, every 4th to GC_FULL, then every 16th; with the 8th above the camp's rays 1.0 -> 0.6 ms, walking 1.4 -> 0.9)
uint gc_period(float kept, bool seen) {
    if (gi.wake.z < 0.5) return 1u;
    if (!seen) return kept < GC_FAST ? 1u : kept < GC_FULL ? 4u : 16u;
    return kept < min(GC_FULL, gi.cells.y) ? 1u : kept < gi.cells.y ? 8u : 16u;
}
// whether slot s traces (and is smoothed) this frame: the cells of one period spread over its frames
bool gc_due(uint s, float kept, bool seen) { return (uint(gi.cells.z) + s) % gc_period(kept, seen) == 0u; }

uint gc_hash(uint v) {
    uint s = v * 747796405u + 2891336453u;
    uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
    return (w >> 22u) ^ w;
}

// Where a point lies among the cells: in its instance's frame (q, normal nq), the face's axes (u, v
// in the face, a along its normal), the face (0-5), the level and size, the slab, its cell (c)
struct Cell_Frame {
    float3 q, nq;
    uint u, v, a, face;
    float level, size;
    int slab;
    int2 c;
    bool room; // E6 step 4: in the room with an open door: its cells are its own (one across its wall had brought the street's light in)
};
Cell_Frame gc_frame_at(float3 q, float3 nq, float level, bool room) {
    Cell_Frame f;
    f.room = room;
    f.q = q; f.nq = nq;
    float3 m = abs(nq) * float3(1.0, 0.99, 0.98); // (a face at just 45 degrees keeps to one axis: on a turning object rounding had thrown it from one to the other, its light flickering; 2026-12-30)
    f.a = m.x >= m.y && m.x >= m.z ? 0u : m.y >= m.z ? 1u : 2u;
    f.u = f.a == 0u ? 1u : 0u;
    f.v = f.a == 2u ? 1u : 2u;
    f.face = f.a * 2u + (nq[f.a] > 0.0 ? 0u : 1u);
    f.level = level;
    f.size = GC_BASE * exp2(level);
    f.slab = int(floor(q[f.a] / (f.size * GC_SLAB) + 0.37)); // (offset: a face on a whole number of metres sits mid-slab)
    f.c = int2(floor(float2(q[f.u], q[f.v]) / f.size));
    return f;
}
// x (normal n, world) on instance inst (GROUND: the ground, in the world's frame)
Cell_Frame gc_frame(uint inst, float3 x, float3 n) {
    float3 q = x, nq = n;
    if (inst != GROUND && inst != NONE) {
        Instance I = instance_at(inst);
        float3 rel = x - I.at;
        q = float3(dot(rel, I.c0), dot(rel, I.c1), dot(rel, I.c2));
        nq = float3(dot(n, I.c0), dot(n, I.c1), dot(n, I.c2));
    }
    float level = min(floor(log2(max(length(x - p.eye.xyz) / GC_NEAR, 1.0))), GC_MAX_LEVEL);
    return gc_frame_at(q, nq, level, in_room_walls(x + n * 0.02));
}
// a point of inst's frame in the world's
float3 gc_world(uint inst, float3 q) {
    if (inst == GROUND || inst == NONE) return q;
    Instance I = instance_at(inst);
    return I.at + I.c0 * q.x + I.c1 * q.y + I.c2 * q.z;
}
float3 gc_world_dir(uint inst, float3 d) {
    if (inst == GROUND || inst == NONE) return d;
    Instance I = instance_at(inst);
    return normalize(I.c0 * d.x + I.c1 * d.y + I.c2 * d.z);
}

uint gc_key(uint inst, uint face, float level, int slab, int2 c, bool room) {
    return gc_hash(inst ^ (room ? 0x40000000u : 0u) ^ gc_hash(uint(level) * 8u + face + gc_hash(uint(c.x) ^ gc_hash(uint(c.y) + 0x68e31da4u * uint(slab)))));
}

// The slot of the cell with hash h; made (for f, at its point) if none and `make`; NONE if none
uint gc_find(uint h, bool make, uint inst, Cell_Frame f) {
    uint check = gc_hash(h ^ 0x9e3779b9u) | 1u;
    for (uint k = 0u; k < GC_PROBE; k++) {
        uint s = (h + k * k) % GC_CAP;
        uint key = gc_keys[s];
        if (key == check) return s;
        if (key == 0u) {
            if (!make) return NONE;
            uint was;
            InterlockedCompareExchange(gc_keys[s], 0u, check, was);
            if (was == 0u) { // made here
                gc_point[s] = float4(f.q, asfloat(pack_normal(normalize(f.nq))));
                gc_meta[s] = uint4(inst, uint(f.level) | (f.room ? 256u : 0u), f.face, asuint(f.slab));
                gc_light[s] = 0.0;
                gc_smooth[s] = 0.0;
                gc_fast[s] = 0.0;
                gc_asked[s] = 0u;
                return s;
            }
            if (was == check) return s;
        }
    }
    return NONE; // (the table full here)
}

void gc_ask(uint s) {
    if (gc_mode == 0u) return;
    uint frame = uint(gi.cells.z);
    InterlockedMax(gc_asked[s], frame * 2u + (gc_mode == 2u ? 1u : 0u));
}

// The cell holding x (normal n, on inst), made and asked for as gc_mode says: its smoothed light
// (rgb) and rays behind it (a; 0: none yet). (The bounce's read: one cell)
float4 gc_light_at(uint inst, float3 x, float3 n) {
    Cell_Frame f = gc_frame(inst, x, n);
    uint s = gc_find(gc_key(inst, f.face, f.level, f.slab, f.c, f.room), gc_mode != 0u, inst, f);
    if (s == NONE) return 0.0;
    gc_ask(s);
    float4 l = gc_smooth[s];
    return l.w > 0.0 ? l : gc_light[s];
}

// The light at f's point blended from the 4 smoothed cells round it on its face at f's level (those
// with light, made on its plane), and how grown they are (a: their rays kept over the most kept,
// 0..1, blended alike); the one holding it made and marked seen if `make`
float4 gc_bilinear(uint inst, Cell_Frame f, bool make) {
    float2 g = float2(f.q[f.u], f.q[f.v]) / f.size - 0.5;
    int2 b = int2(floor(g));
    float2 w = g - float2(b);
    float3 nq = normalize(f.nq);
    float3 sum = 0.0; float wsum = 0.0, grown = 0.0, gsum = 0.0;
    [unroll] for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1), c = b + o;
        bool mine = all(c == f.c);
        uint s = gc_find(gc_key(inst, f.face, f.level, f.slab, c, f.room), make && mine, inst, f);
        if (s == NONE) continue;
        if (make && mine) gc_ask(s);
        // only a cell made on this surface's plane (a wall under an overhang is not the wall above it)
        if (!mine && abs(dot(gc_point[s].xyz - f.q, nq)) > 0.03 + 0.1 * f.size) continue;
        float wk = (o.x == 0 ? 1.0 - w.x : w.x) * (o.y == 0 ? 1.0 - w.y : w.y) + 1e-4;
        float4 own = gc_light[s];
        grown += wk * min(own.w / GC_GROWN, 1.0); gsum += wk;
        float4 l = gc_smooth[s];
        if (l.w <= 0.0) l = own;
        if (l.w <= 0.0) continue;
        sum += wk * l.rgb; wsum += wk;
    }
    return float4(wsum > 0.0 ? sum / wsum : 0.0, gsum > 0.0 ? grown / gsum : 0.0);
}

// The light at x (normal n, on inst): the gather's read. Its level's cells (made and seen); while
// they are young (a level comes in as the eye's distance crosses a step: new cells, few rays) faded
// in over the next coarser or finer level's light there, where that level still has cells
float3 gc_light_smooth(uint inst, float3 x, float3 n) {
    Cell_Frame f = gc_frame(inst, x, n);
    float4 here = gc_bilinear(inst, f, true);
    if (here.w >= 1.0) return here.rgb;
    for (int dl = 1; dl >= -1; dl -= 2) {
        float level = f.level + float(dl);
        if (level < 0.0 || level > GC_MAX_LEVEL) continue;
        float4 there = gc_bilinear(inst, gc_frame_at(f.q, f.nq, level, f.room), false);
        if (there.w <= 0.0) continue;
        return lerp(there.rgb, here.rgb, here.w);
    }
    return here.rgb;
}
