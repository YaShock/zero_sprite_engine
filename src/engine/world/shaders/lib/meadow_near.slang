// A corner of a blade of the meadow near the eye (map_cells.slang's or grass_pick.slang's bunches), straight from the piece's list, turned and grown as its place
// has it. Towards where it leaves ever fewer of its pixels are drawn (there): it fades, it does not grow. The includer has p.eye, pixel_at, meadow_map_patch.slang
struct Near_Corner { float3 at; float2 on; uint what; float there; }; // there 0: none
Near_Corner near_corner(Meadow m, uint4 b, uint n, uint in_piece, uint packed_, float3 base, float2 rise, float stands, uint corner) { // base: the middle of its cell on the ground, that slopes so
    Near_Corner o;
    o.at = 0.0; o.on = 0.0; o.what = 0u; o.there = 0.0;
    if (b.w == 0u) return o;
    Area area; area.turned = packed_ & 3u; area.moved = 0;
    Patch patch = map_unpacked(packed_);
    float2 lot = field_parts(field_mix(uint2(n, in_piece))), in_ = float2(asfloat(b.x), asfloat(b.z)) - (float2(int(in_piece) % TILE_CELLS, int(in_piece) / TILE_CELLS) + 0.5) * m.blade.z;
    float2 off = area_back(area, in_);
    float3 foot = base + float3(off.x, dot(rise, off), off.y), to = foot - p.eye.xyz;
    float away = length(to), up = max(dot(rise, to.xz) - to.y, 0.0);
    uint w = b.w;
    bool stalk = ((w >> 29) & 1u) != 0u;
    if (stalk && lot.y > 2.5 * patch.heads + 0.1) return o;
    float tall = patch.grows * stands;
    if (!stalk && lot.y < 0.09 * patch.heads) { w = (w & ~((15u << 7) | (7u << 19) | (7u << 26))) | ((w >> 8) & 7u) << 7 | 2u << 19 | 7u << 26 | 1u << 29; tall *= 1.55; } // more heads where they stand together
    o.there = map_there(m, (float(n) + lot.x) / m.blade.y, away, up, (w >> 29 & 1u) != 0u ? 14.0 : 1e3); // (heads stand out: sooner)
    if (o.there <= 0.0) return o;
    Blade_Corner k = blade_corner(m, w, corner);
    // as wide as most of a pixel, else it is there in one picture and gone in the next
    float width = 0.5 * m.blade.x * float((w >> 19) & 7u) / 7.0 * 1.75, wide = max(1.0, 0.45 * pixel_at(away) / width);
    float turn = (float(w & 127u) / 127.0 - 0.5) * 6.2831853; float2 across = float2(-sin(turn), cos(turn));
    k.at.xz += across * dot(k.at.xz, across) * (wide - 1.0);
    o.at = foot + float3(area_back(area, k.at.xz), k.at.y * tall).xzy;
    o.on = k.on; o.what = (k.what & ~(127u << 9)) | ((((k.what >> 9) & 127u) + 127u - uint(float(area.turned) * 31.75 + 0.5)) % 127u) << 9;
    return o;
}
