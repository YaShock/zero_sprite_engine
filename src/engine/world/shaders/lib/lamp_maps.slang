// The lamps' shape maps (scene/lamp_maps.odin): whether light i sees a point, no ray through the scene.
// After lib/lights.slang and its `lights`; the includer defines LAMP_AT, the first of its three bindings.
[[vk::binding(LAMP_AT, 0)]] Buffer<uint2> lamp_texels; // first entry (24 bits) and their number, closed from this distance on
[[vk::binding(LAMP_AT + 1, 0)]] Buffer<uint2> lamp_ids; // x: first row (22 bits), its planes' number (8; 255: a look's shape), a round shape; y: from what distance on (nearest first)
[[vk::binding(LAMP_AT + 2, 0)]] Buffer<float4> lamp_planes; // rows: a pair of faces (between them where |dot(xyz, p) + w| <= 1), a plane (inside where dot(xyz, p) <= w), a round shape's two (an end, w its radius; the other)
static const float LAMP_SIDE = 128.0;
static const float LAMP_MOVE_SIDE = 32.0;

// The way d as a place on the unfolded octahedron (0..1)
float2 lamp_uv(float3 d) {
    float2 p = d.xy / (abs(d.x) + abs(d.y) + abs(d.z));
    if (d.z < 0.0) p = (1.0 - abs(p.yx)) * select(p >= 0.0, float2(1.0), float2(-1.0));
    return p * 0.5 + 0.5;
}

// Whether one of a list's shapes stands between o and l (dist2: o's distance² from the map's middle)
bool lamp_list(uint list, float3 o, float3 l, float dist2) {
    uint first = list & 0xffffffu, end = first + (list >> 24);
    for (uint k = first; k < end; k++) {
        uint2 id = lamp_ids[k];
        float from = asfloat(id.y);
        if (from * from > dist2) return false; // this one and the rest are behind o
        uint e = id.x, at = e & 0x3fffffu, n = (e >> 22) & 0xffu;
        if ((e & 0x40000000u) == 0u) { // the part of the way (0 at o, 1 at l) inside each plane
            float4 r0 = lamp_planes[at], r1 = lamp_planes[at + 1u], r2 = lamp_planes[at + 2u]; // a box's pairs of faces
            float3 qo = float3(dot(r0.xyz, o) + r0.w, dot(r1.xyz, o) + r1.w, dot(r2.xyz, o) + r2.w), way = l - o;
            float3 qd = float3(dot(r0.xyz, way), dot(r1.xyz, way), dot(r2.xyz, way));
            float3 inv = 1.0 / select(abs(qd) > 1e-7, qd, float3(1e-7)), mid = -qo * inv, r = abs(inv), lo = mid - r, hi = mid + r;
            float2 span = float2(max(0.0, max(lo.x, max(lo.y, lo.z))), min(1.0, min(hi.x, min(hi.y, hi.z))));
            if (n == 255u) { // a vfx look's shape (scene/shape_map.odin's MAP_LOOK): traced along the way within its box
#ifdef VFX_SHAPES
                float4 c = lamp_planes[at + 3u], a0 = lamp_planes[at + 4u], a1 = lamp_planes[at + 5u], a2 = lamp_planes[at + 6u];
                float3 rel = o - c.xyz;
                if (span.x < span.y && look_shape_met(asint(a0.w), asuint(a1.w), c.w, lamp_planes[at + 7u].xyz, float3(dot(a0.xyz, rel), dot(a1.xyz, rel), dot(a2.xyz, rel)), float3(dot(a0.xyz, way), dot(a1.xyz, way), dot(a2.xyz, way)), span.x, span.y, span.x <= 0.0)) return true;
                continue;
#endif
                n = 0u;
            }
            for (uint i = at + 3u; i < at + 3u + n && span.x < span.y; i++) { // a convex shape's own
                float4 pl = lamp_planes[i];
                float a = dot(pl.xyz, o) - pl.w, b = dot(pl.xyz, l) - pl.w;
                if (a > 0.0) span.x = b > 0.0 ? 2.0 : max(span.x, a / (a - b));
                else if (b > 0.0) span.y = min(span.y, a / (a - b));
            }
            if (span.x < span.y) return true;
        } else { // the nearest the way comes to the shape's middle line
            float4 a = lamp_planes[at];
            float3 ba = lamp_planes[at + 1u].xyz - a.xyz, d = l - o, w = o - a.xyz;
            float dd = dot(d, d), bb = dot(ba, ba), db = dot(d, ba), dw = dot(d, w), bw = dot(ba, w), den = dd * bb - db * db;
            float s = den > 1e-9 ? saturate((db * bw - bb * dw) / den) : 0.0;
            float u = bb > 1e-9 ? saturate((db * s + bw) / bb) : 0.0;
            s = saturate((db * u - dw) / dd);
            if (length(w + d * s - ba * u) < a.w) return true;
        }
    }
    return false;
}

// Whether o is in light i's shadow
bool lamp_dark(uint i, float3 o) {
    float4 m = lights.map_at[i];
    float3 rel = o - m.xyz;
    float2 uv = lamp_uv(rel);
    uint2 c = min(uint2(uv * LAMP_SIDE), uint2(uint(LAMP_SIDE) - 1u));
    uint2 t = lamp_texels[lights.map[i].x - 1u + c.y * uint(LAMP_SIDE) + c.x];
    float far = asfloat(t.y);
    float dist2 = dot(rel, rel);
    if (dist2 > far * far) return true;
    if (lamp_list(t.x, o, lights.at[i].xyz, dist2)) return true;
    uint movers = lights.map[i].y; // the moving things that lie this way (LAMP_MOVE_SIDE)
    if (movers == 0u) return false;
    rel = o - lights.at[i].xyz; // (2026-12-25: by the way they lie from the light itself, not from where its map was made)
    c = min(uint2(lamp_uv(rel) * LAMP_MOVE_SIDE), uint2(uint(LAMP_MOVE_SIDE) - 1u));
    return lamp_list(lamp_ids[movers - 1u + c.y * uint(LAMP_MOVE_SIDE) + c.x].x, o, lights.at[i].xyz, dot(rel, rel));
}
