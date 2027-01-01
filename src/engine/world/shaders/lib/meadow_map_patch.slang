// What differs from place to place in a meadow made of one piece (after meadow_tile.slang): how the piece lies there, and how its grass grows. Costs no memory: all read from its map
static const uint BUNCH = 4u, MAP_LIST = 4096u, MAP_LIST_ALL = 49152u; // bunches in three parts; the rest of the list: in two
struct Area { int2 moved; uint turned; }; // some 3 m across: so many cells, quarter turns
Area map_area(float2 at) { // (borders as tile_moved's)
    float2 q = at / 3.4;
    q += 0.22 * float2(sin(q.y * 4.1 + 1.3 * sin(q.x * 2.3)), sin(q.x * 3.7 + 1.1 * sin(q.y * 2.9)));
    uint2 h = field_mix(uint2(int2(floor(q))) + 911u);
    Area a; a.moved = int2(h >> 11u & 31u); a.turned = h.x >> 27u & 3u;
    return a;
}
float2 area_to(Area a, float2 x) { return a.turned == 0u ? x : a.turned == 1u ? float2(-x.y, x.x) : a.turned == 2u ? -x : float2(x.y, -x.x); } // from the world into the piece
float2 area_back(Area a, float2 x) { return a.turned == 0u ? x : a.turned == 1u ? float2(x.y, -x.x) : a.turned == 2u ? -x : float2(-x.y, x.x); }
int2 area_cell(Area a, int2 c) { return a.turned == 0u ? c : a.turned == 1u ? int2(-c.y - 1, c.x) : a.turned == 2u ? -c - 1 : int2(c.y, -c.x - 1); }

struct Patch { float grows, lush, heads; }; // how tall against the rest; -1 dry .. 1 lush; 0 .. 1 seed heads
Patch patch_of(float lush, float heads) { Patch o; o.lush = lush; o.heads = heads; o.grows = 1.0 + 0.3 * lush; return o; }
Patch map_patch(Meadow m, Sampler2DArray<float4> map, float2 x) { // the piece's own swells, some 12 times as wide, read thrice: what they differ by is nought on average
    float2 q = float2(0.8 * x.x - 0.6 * x.y, 0.6 * x.x + 0.8 * x.y) * (0.6 / (m.drift.x * MEADOW_TILE));
    float a = map.SampleLevel(float3(q, 1.0), 3.0).a, b = map.SampleLevel(float3(q.y * 1.13 + 0.37, 0.61 - q.x * 1.13, 1.0), 3.0).a, c = map.SampleLevel(float3(0.71 * q + float2(0.13, 0.83), 1.0), 3.0).a;
    return patch_of(clamp(5.0 * (a - b), -1.0, 1.0), smoothstep(0.1, 0.8, 3.2 * (a + b - 2.0 * c)));
}
// px: m a pixel: from high up patches as strong would look like camouflage; nought on average, so it gets no brighter or darker
float3 patch_colour(Patch o, float px) { return px >= 1.5 ? 1.0 : 1.0 + (o.lush * float3(-0.23, -0.14, -0.18) + (o.heads - 0.25) * float3(0.34, 0.2, 0.22)) * (lerp(1.0, 0.35, smoothstep(0.01, 0.1, px)) * (1.0 - smoothstep(0.3, 1.5, px))); }
uint map_packed(uint turned, Patch o) { return turned | uint((o.lush * 0.5 + 0.5) * 255.0 + 0.5) << 6 | uint(o.heads * 255.0 + 0.5) << 14; }
Patch map_unpacked(uint v) { return patch_of(float((v >> 6) & 255u) / 127.5 - 1.0, float((v >> 14) & 255u) / 255.0); }
// How much of the blades is still drawn so far off: all up to ends.x, then as many as keep the picture as full, none at ends.y; looked down on, the map does sooner
float map_least(Meadow m, float away, float up) {
    float end = lerp(m.ends.y, min(m.ends.y, 10.0), smoothstep(0.15, 0.4, up / away));
    return m.ends.x * m.ends.x / (end * end);
}
float map_left(Meadow m, float away, float up) {
    float least = map_least(m, away, up);
    return saturate((m.ends.x * m.ends.x / (away * away) - least) / (1.0 - least));
}
// How much of one blade is there (1: all): it comes over the last third of the way to where it leaves; which: 0 .. 1, its place among a cell's
float map_there(Meadow m, float which, float away, float up, float most) {
    float least = map_least(m, away, up), leaves = min(m.ends.x / sqrt(least + (1.0 - least) * which), most);
    return smoothstep(0.0, 1.0, (leaves - away) / (0.35 * leaves));
}
