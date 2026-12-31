// The meadow's blades near the eye (GRASS.md), which cells have them and how many. PLACES (grass_place): the places of 8 x 8 cells round the eye, a thread each: those in
// view, not hidden and near enough go into a list with what of the ground changes only over metres. Then (grass_pick) a group a place of the list: of each cell where the
// land grows grass and the wood over it is thin, its bunches (wood/map_cells.slang's, on the hills). counts: the first place, places across, down
#include "../lib/halves.slang"
#include "push.slang"
#define FOREST_AT 0
#define FOREST_LAYER
[[vk::binding(3, 0)]] Texture2D<uint> canopy;
#include "land_ask.slang"
#include "forest.slang"
[[vk::binding(5, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> tiles;
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args;
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> bunches; // place in the piece, cell from the eye's (10 bits each); the ground's height, its slope; map_packed, how tall it stands (8 bits)
struct Place { int2 at; uint beside, spare; uint4 kinds; }; // beside: something stands on it; kinds: the land's surface at its corners
[[vk::binding(8, 0)]] RWStructuredBuffer<Place> places_;
static const uint MOST_PLACES = 1u << 14;
[[vk::binding(9, 0)]] Sampler2DArray<float4> map;
#include "../lib/meadow_map_patch.slang"
static const float GRASS_HIGH = 0.6; // m: hardly a blade is higher
import glsl;
#include "../../../shared/surface/surface.glsl"
#include "../../../shared/surface/land.glsl"
[[vk::binding(4, 0)]] ConstantBuffer<Land_Surface> look;
uint kind_pack(float3 k) { return uint(saturate(k.x) * 1023.0 + 0.5) | uint(saturate(k.y) * 1023.0 + 0.5) << 10 | uint(saturate(0.25 * k.z + 0.5) * 4095.0 + 0.5) << 20; }
float3 kind_of(uint k) { return float3(float(k & 1023u) / 1023.0, float((k >> 10) & 1023u) / 1023.0, 4.0 * (float(k >> 20) / 4095.0 - 0.5)); }
bool in_view(float3 to, float r) {
    float z = dot(to, cross(p.up.xyz, p.right.xyz)), f = p.forward.w, wide = p.size_time.x / p.size_time.y;
    return z > -r && abs(dot(to, p.right.xyz)) * f < wide * max(z, 0.0) + r * sqrt(f * f + wide * wide) && abs(dot(to, p.up.xyz)) * f < max(z, 0.0) + r * sqrt(f * f + 1.0);
}
bool hidden(float3 to, float r) { // behind what is drawn already (forest_seen_low's)
    float2 size = p.size_time.xy;
    float x = dot(to, p.right.xyz), y = -dot(to, p.up.xyz), z = dot(to, cross(p.up.xyz, p.right.xyz)), f = 0.5 * size.y * p.forward.w;
    if (z < 2.0 * r) return false;
    float2 a = float2(x, y) - r, b = float2(x, y) + r, lo = 0.5 * size + f * min(a / (z - r), a / (z + r)) - 1.0, hi = 0.5 * size + f * max(b / (z - r), b / (z + r)) + 1.0;
    int2 l = int2(clamp(lo, 0.0, size - 1.0)) / 8, h = int2(clamp(hi, 0.0, size - 1.0)) / 8;
    if (any(h - l > 7)) return false;
    float far_ = 1.0;
    for (int j = l.y; j <= h.y; j++) for (int i = l.x; i <= h.x; i++) far_ = min(far_, tiles[int2(i, j)]);
    return NEAR / (z - r) < far_ * 0.998;
}
float bare_at(float2 at, float more) { // m from the nearest thing that stands there
    float d = 9.0;
    for (int k = 0; k < int(forest.bare_n.x); k++) {
        float2 q = at - forest.bare[k].at.xy;
        q = abs(float2(q.x * forest.bare[k].way.x + q.y * forest.bare[k].way.y, q.y * forest.bare[k].way.x - q.x * forest.bare[k].way.y)) - forest.bare[k].at.zw;
        d = min(d, length(max(q, 0.0)) + min(max(q.x, q.y), 0.0));
    }
    return d - more;
}
#ifdef PLACES
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    Meadow g = forest.grass;
    Place o;
    o.at = int2(p.counts.xy) + int2(id.xy);
    float side = 8.0 * g.blade.z, r = 0.75 * side + GRASS_HIGH;
    float2 mid = (float2(o.at) + 0.5) * side;
    // first what costs least: out of reach, or deep in the wood (the points of its map lie 2 m apart: 0.85, not meadow's 0.65)
    if (length(mid - p.eye.xz) > g.ends.y + side || canopy_at(mid).y > 0.85) return;
    float3 to = float3(mid.x, ground(mid) + 0.5 * GRASS_HIGH, mid.y) - p.eye.xyz;
    float away = length(to);
    if (away - side > g.ends.y || !in_view(to, r) || hidden(to, r)) return;
    float2 rise; float hollow, grows = 0.0;
    land_lie(mid, rise, hollow);
    for (uint k = 0u; k < 4u; k++) {
        float2 at = (float2(o.at) + float2(k & 1u, k >> 1u)) * side;
        float3 kind;
        land_surface_of(look, float3(at.x, ground(at), at.y), rise, hollow, 0.0, kind);
        grows = max(grows, kind.x);
        o.kinds[k] = kind_pack(kind);
    }
    if (grows <= 0.02) return;
    o.beside = bare_at(mid, side) < 0.0 ? 1u : 0u; o.spare = 0u;
    uint i;
    InterlockedAdd(args[16], 1u, i);
    if (i < MOST_PLACES) places_[i] = o;
}
#else
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 group : SV_GroupID, uint3 in_ : SV_GroupThreadID) {
    Meadow g = forest.grass;
    if (group.x >= MOST_PLACES) return;
    Place o = places_[group.x];
    int2 c = o.at * 8 + int2(in_.xy);
    float2 mid = (float2(c) + 0.5) * g.blade.z;
    float h = ground(mid);
    float3 to = float3(mid.x, h + 0.2, mid.y) - p.eye.xyz;
    if (!in_view(to, 0.6) || land.sea != 0u && h < 0.4) return;
    float2 q = abs(mid - forest.bare_n.yz) - 0.55 * forest.bare_n.w; // a town's paving (scene_shade's)
    if (forest.bare_n.w > 0.0 && length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.45 * forest.bare_n.w < -1.0) return;
    float grows = meadow(canopy_at(mid).y);
    if (o.beside != 0u) grows *= smoothstep(0.0, 0.12, bare_at(mid, 0.05));
    if (grows <= 0.0) return;
    float2 in2 = (float2(in_.xy) + 0.5) / 8.0;
    grows *= lerp(lerp(kind_of(o.kinds.x).x, kind_of(o.kinds.y).x, in2.x), lerp(kind_of(o.kinds.z).x, kind_of(o.kinds.w).x, in2.x), in2.y);
    float stands = saturate(1.6 * grows - 0.6 * field_noise(mid * 1.1)); // ragged where it ends
    if (stands < 0.15) return;
    float2 rise = float2(ground(mid + float2(0.12, 0)) - h, ground(mid + float2(0, 0.12)) - h) / 0.12; // the ground's own slope there: its blades stand on it
    float away = length(to), left = map_left(g, max(away - 0.3, 0.1), max(dot(rise, to.xz) - to.y, 0.0));
    if (left <= 0.0) return;
    uint k = away < 0.5 * g.ends.x ? 0u : 1u, n = min((uint(ceil(left * g.blade.y)) + BUNCH - 1u) / BUNCH, uint(TILE_BLADES) / BUNCH), at;
    InterlockedAdd(args[12u + k], n, at);
    if (at + n > (k == 0u ? MAP_LIST : MAP_LIST_ALL - MAP_LIST)) return;
    InterlockedAdd(args[4u * k], n * BUNCH * (k == 0u ? 15u : 9u));
    Area area = map_area(mid);
    int2 piece = (area_cell(area, c) + area.moved) & (TILE_CELLS - 1), from = c - int2(floor(p.eye.xz / g.blade.z)) + 512;
    uint4 e = uint4(uint(piece.y * TILE_CELLS + piece.x) | uint(from.x) << 10 | uint(from.y) << 20, asuint(h - 0.01), half_write(rise.x) | half_write(rise.y) << 16, map_packed(area.turned, map_patch(g, map, mid)) | uint(stands * 255.0 + 0.5) << 24);
    for (uint i = 0u; i < n; i++) bunches[(k == 0u ? 0u : MAP_LIST) + at + i] = uint4(e.xyz, e.w | i << 2);
}
#endif
