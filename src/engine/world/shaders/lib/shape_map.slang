// The shape map (scene/shape_map.odin): a light's shadow from lists of whole shapes, a texel of the grid
// across it at a time; no ray. Its tiles lie round the viewer, in levels of twice the size each. The includer
// defines MAP_AT, the first of its four bindings: the last three are one buffer, the pool, read three ways.
struct Shape_Map_Head {
    float4 u, v, h; // the axes: across the light, and towards it; u.w: how far level 0 reaches (m)
    float4 move;    // the moving things' grid: x cells a metre, zw its corner
    uint4 dims;     // x: whether anything moves
};
[[vk::binding(MAP_AT, 0)]] ConstantBuffer<Shape_Map_Head> map_head;
[[vk::binding(MAP_AT + 1, 0)]] Buffer<uint2> map_texels; // the table: a tile's first unit (16 bytes), its lists' first; a tile's texels: first entry (24 bits) and their number, closed below this height
[[vk::binding(MAP_AT + 2, 0)]] Buffer<uint> map_ids;     // first row (22 bits), its planes' number (8; 255: a look's shape), a round shape, a pane
[[vk::binding(MAP_AT + 3, 0)]] Buffer<float4> map_planes; // rows: a pair of faces (h = x u + y v + z, w up and down), a plane (w 1 from above, -1 from below), a round shape's two (an end, w its radius; the other)

static const uint MAP_TILE = 64u, MAP_AROUND = 64u, MAP_LEVELS = 8u, MAP_TEXELS = 2048u, MOVE_PLANES = 32768u;
static const float MAP_SIDE = 6.4; // m: a tile's of level 0
static const uint MOVE_AT = MAP_LEVELS * MAP_AROUND * MAP_AROUND / 2u;

// Whether one of a list's shapes (first entry, their number << 24, in the tile's) stands over q (u, v from its corner, h); panes: the panes among them
bool shape_map_list(uint list, uint ids, uint rows, float3 q, inout uint panes) {
    uint first = ids + (list & 0xffffffu), end = first + (list >> 24);
    for (uint k = first; k < end; k++) {
        uint e = map_ids[k], at = rows + (e & 0x3fffffu), n = (e >> 22) & 0xffu;
        bool met;
        if ((e & 0x40000000u) == 0u) { // planes: the ray up from x leaves through the lowest of those above
            float4 a = map_planes[at], b = map_planes[at + 1u], c = map_planes[at + 2u]; // a box's pairs of faces
            float3 mid = float3(dot(a.xyz, float3(q.xy, 1.0)), dot(b.xyz, float3(q.xy, 1.0)), dot(c.xyz, float3(q.xy, 1.0))), r = float3(a.w, b.w, c.w), lo = mid - r, hi = mid + r;
            float2 span = float2(max(q.z, max(lo.x, max(lo.y, lo.z))), min(hi.x, min(hi.y, hi.z)));
            if (n == 255u) { // a vfx look's shape (scene/shape_map.odin's MAP_LOOK): traced up h within its box
                met = span.x < span.y;
#ifdef VFX_SHAPES
                float4 o = map_planes[at + 3u], a0 = map_planes[at + 4u], a1 = map_planes[at + 5u], a2 = map_planes[at + 6u];
                float3 rel = q - o.xyz;
                met = met && look_shape_met(asint(a0.w), asuint(a1.w), o.w, map_planes[at + 7u].xyz, float3(dot(a0.xyz, rel), dot(a1.xyz, rel), dot(a2.xyz, rel)), float3(a0.z, a1.z, a2.z), span.x - q.z, span.y - q.z, span.x <= q.z);
#endif
            } else {
                for (uint i = at + 3u; i < at + 3u + n; i++) { // a convex shape's own
                    float4 pl = map_planes[i];
                    float z = pl.x * q.x + pl.y * q.y + pl.z;
                    if (pl.w > 0.0) span.y = min(span.y, z);
                    else span.x = max(span.x, z);
                }
                met = span.x < span.y;
            }
        } else { // a sphere or a capsule: the ray's nearest way past its middle line
            float4 a = map_planes[at];
            float3 ba = map_planes[at + 1u].xyz - a.xyz, w = q - a.xyz;
            float cc = dot(ba, ba), ee = dot(ba, w), den = cc - ba.z * ba.z;
            float s = den > 1e-12 ? max((ba.z * ee - cc * w.z) / den, 0.0) : max(-w.z, 0.0);
            float u = cc > 1e-12 ? clamp((ba.z * s + ee) / cc, 0.0, 1.0) : 0.0;
            s = max(a.z + ba.z * u - q.z, 0.0);
            float3 off = q + float3(0.0, 0.0, s) - (a.xyz + ba * u);
            met = dot(off, off) < a.w * a.w;
        }
        if (!met) continue;
        if ((e & 0x80000000u) == 0u) return true;
        panes++;
    }
    return false;
}

// Whether x, on a surface whose normal is facing (its cosine) to the light, is in its shadow, seen from dist (m) off; panes: the window panes met on the way
bool shape_map_dark(float3 x, float facing, float dist, out uint panes) {
    panes = 0u;
    float3 q = float3(dot(x, map_head.u.xyz), dot(x, map_head.v.xyz), dot(x, map_head.h.xyz));
    float far = dist / map_head.u.w;
    uint level = far <= 1.0 ? 0u : uint(ceil(log2(far)));
    for (uint turn = 0u; turn < MAP_LEVELS && level < MAP_LEVELS; turn++) {
        float side = MAP_SIDE * float(1u << level);
        float2 t = floor(q.xy / side), at = q.xy - t * side;
        uint2 slot = uint2(int2(t)) & (MAP_AROUND - 1u);
        uint2 tile = map_texels[(level * MAP_AROUND + slot.y) * MAP_AROUND + slot.x];
        if (tile.x == 0xffffffffu) { level++; continue; } // not made yet: the next level's
        if (tile.x == 0xfffffffeu) { level--; continue; } // near the viewer across the light, though far along it: the finer level's (never at 0)
        if (tile.x == 0u) break; // nothing stands there
        uint2 k = min(uint2(max(at, 0.0) * (float(MAP_TILE) / side)), MAP_TILE - 1u);
        uint2 e = map_texels[tile.x * 2u + k.y * MAP_TILE + k.x];
        if (q.z < asfloat(e.y) || shape_map_list(e.x, tile.y, tile.x + MAP_TEXELS, float3(at, q.z), panes)) return true;
        if (level > 0u && (e.x >> 24) != 0u) { // between the four points a small shape is in no list: as at the nearest of them, but for how much the surface itself falls on the way there
            float step = side / float(2u * MAP_TILE);
            float2 near = (floor(at / step) + 0.5) * step;
            if (shape_map_list(e.x, tile.y, tile.x + MAP_TEXELS, float3(near, q.z + step * (0.5 + 0.71 * min(sqrt(1.0 - facing * facing) / max(facing, 0.01), 20.0))), panes)) return true;
        }
        break;
    }
    if (map_head.dims.x == 0u) return false;
    float2 m = q.xy - map_head.move.zw, g = m * map_head.move.x; // the moving things
    if (any(g < 0.0) || any(g >= float(MAP_TILE))) return false;
    uint2 e = map_texels[MOVE_AT * 2u + uint(g.y) * MAP_TILE + uint(g.x)];
    return q.z < asfloat(e.y) && shape_map_list(e.x, (MOVE_AT + MAP_TEXELS + MOVE_PLANES) * 4u, MOVE_AT + MAP_TEXELS, float3(m, q.z), panes); // (e.y: their highest)
}
