// The sun's share at x of a piece's meadow (x in the piece's own place): 4 looks at the sun's picture of it, which goes round as it does
static const float TILE_SUN = 2048.0;
float tile_sun(RWTexture2D<uint> seen, float3 x, float3 L, float turn) {
    float2 q = x.xz + (-L.xz / L.y) * x.y;
    float y = x.y + 0.006 * L.y + 0.002, lit = 0.0;
    q = (q / MEADOW_TILE) * TILE_SUN;
    for (int i = 0; i < 4; i++) {
        float r = sqrt((float(i) + 0.5) / 4.0), a = turn * 6.2831853 + float(i) * 2.399963;
        int2 t = int2(floor(q + float2(cos(a), sin(a)) * r)) & (int(TILE_SUN) - 1);
        lit += asfloat(seen[t]) > y ? 0.0 : 0.25;
    }
    return lit;
}
