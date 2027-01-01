// The blades of the cells of the ground, as many as their distance asks for (lib/grass.slang), each into the list of its kind: in three parts, in two, one
// triangle. The includer has bound `args` (three draws of four numbers; 12 to 14: how many of each), `blades`, and says MOST_BLADES. A group of cells asks for
// its room at once (each by itself, they queued for the same three numbers: 0.3 ms): each cell grass_ask, a barrier, the first thread grass_room, a barrier, each grass_cell
groupshared uint held[3], room[3]; // (the first thread sets held to 0 before all else)
struct Grass_Cell { uint count, kind, mine; float shown, end; uint2 lot; };
// base: the middle of the cell on the ground; stands: how tall they stand (0: none); high_px: pixels a metre has at a metre; more: m further (a check)
Grass_Cell grass_ask(Grass g, int2 c, float3 base, float stands, float3 eye, float high_px, float more) {
    Grass_Cell o;
    float3 to = base + float3(0, 0.5 * g.blade.y, 0) - eye;
    float away = length(to);
    o.end = grass_end(g, high_px, abs(to.y) / max(away, 0.01));
    away += more;
    o.lot = grass_mix(uint2(c) + 77u);
    o.shown = grass_fade(away, o.end * (1.0 - g.ends.y * grass_part(o.lot.x)));
    // each blade fades slowly about a distance of its own: the cell's blades one after another
    o.count = o.shown <= 0.0 || stands <= 0.05 ? 0u : min(uint(ceil(g.place.y * grass_share(g, away / FADE_TO))), uint(g.place.y));
    float near_ = g.ends.w * (0.8 + 0.4 * grass_part(o.lot.x << 8));
    o.kind = away < near_ ? 0u : away < 2.5 * near_ ? 1u : 2u;
    o.mine = 0u;
    if (o.count > 0u) InterlockedAdd(held[o.kind], o.count, o.mine);
    return o;
}
void grass_room() {
    for (uint k = 0u; k < 3u; k++) {
        room[k] = MOST_BLADES;
        if (held[k] == 0u) continue;
        uint first;
        InterlockedAdd(args[12u + k], held[k], first);
        if (first + held[k] > MOST_BLADES) continue;
        room[k] = first;
        InterlockedAdd(args[4u * k], held[k] * (k == 0u ? 15u : k == 1u ? 9u : 3u));
    }
}
// rise: the ground's slope there; patch_: grass_patch's
void grass_cell(Grass g, Grass_Cell o, int2 c, float3 base, float2 rise, float stands, float2 patch_, float3 eye, float more) {
    if (o.count == 0u || room[o.kind] == MOST_BLADES) return;
    uint kind = o.kind, first = room[kind] + o.mine, count = o.count;
    uint2 h = o.lot;
    float all_ = o.shown;
    float2 mid = (float2(c) + 0.5) * g.place.x;
    float3 clump = grass_clump(g, mid);
    for (uint i = 0u; i < count; i++) {
        uint2 a = grass_mix(h + i * 7919u), b = grass_mix(a);
        float2 off = (1.3 * float2(grass_part(a.x), grass_part(a.y)) - 0.65) * g.place.x;
        float3 foot = base + float3(off.x, dot(rise, off), off.y);
        float turn = grass_part(b.y) * 6.2831853, own = length(foot - eye) + more;
        float fade = all_ * grass_fade(own, g.place.z * pow((float(i) + grass_part(h.y)) / g.place.y, -1.0 / g.place.w));
        uint2 d = grass_mix(b);
        float2 way = float2(cos(turn), sin(turn)) + 1.4 * g.clump.z * clump.xy;
        float tall = lerp(g.blade.x, g.blade.y, grass_part(b.x)) * (1.0 + g.clump.y * clump.z) * stands, lean = lerp(g.blade.w, g.light.w, grass_part(d.x));
        bool stalk = grass_part(d.y) < g.through.w;
        float dry = stalk ? 1.0 : saturate(patch_.y + 0.5 * (grass_part(d.x << 7) - 0.5) * patch_.y), tint = saturate(0.5 + 0.5 * (g.clump.w * patch_.x + 0.5 * (grass_part(d.y << 9) - 0.5)));
        if (stalk) { tall *= 1.35; lean *= 0.45; }
        uint w = uint((atan2(way.y, way.x) / 6.2831853 + 0.5) * 127.0 + 0.5) | uint(saturate(lean) * 15.0 + 0.5) << 7 | uint(tint * 15.0 + 0.5) << 11 | uint(dry * 7.0 + 0.5) << 15 | uint(fade * 31.0 + 0.5) << 18 | uint(saturate(tall) * 511.0) << 23;
        blades[kind * MOST_BLADES + first + i] = uint4(asuint(foot), w);
    }
}
