// What a ray down onto a meadow sees, from the piece's pictures. Where single clumps can be told it first looks into the grass: down along the ray through the
// heights seen from above, to where it meets them; then the pictures taken nearest its direction say what is seen there.
// right, down: how the ray changes to the next pixel; turn: a chance of the pixel's own. The colour as the pictures hold it.
static const float GRASS_TOP = 0.52; // m, hardly anything is higher
float3 meadow_seen(Meadow m, Sampler2DArray<float4> seen, float3 eye, float3 ray, float3 right, float3 down, float turn) {
    float over = PLANE - eye.y;
    float2 way = ray.xz / -ray.y, q = eye.xz - way * over;
    float3 rx = ray + right, ry = ray + down;
    rx.y = min(rx.y, 0.02 * ray.y); ry.y = min(ry.y, 0.02 * ray.y);
    float2 gx = (rx.xz / -rx.y - way) * -over / MEADOW_TILE, gy = (ry.xz / -ry.y - way) * -over / MEADOW_TILE;
    float level = length(way), up = degrees(atan2(1.0, level)), px = length(right) * -over / -ray.y; // m a pixel
    float r = up < 67.108864 ? max(log(up / ROW_FIRST) / log(ROW_STEP), 0.0) : 6.0 + (up - 67.108864) / 22.891136, a = frac(atan2(way.y, way.x) / 6.2831853 + 1.0) * float(TILE_ROUND);
    float2 rough = px < 0.12 ? (float2(1.1, 0.9) + 0.45 * way) * (seen.SampleLevel(float3(q * (1.7 / MEADOW_TILE), float(TILE_ROWS * TILE_ROUND)), 1.0).a - 0.2) : 0.0; // the areas' borders run between the blades
    float2 at = (q + float2(tile_moved(q + rough)) * m.blade.z) / MEADOW_TILE;
    float high = 0.05, look = float(TILE_ROWS * TILE_ROUND);
    if (px < 0.12) {
        float lod = max(log2(px * 512.0 / MEADOW_TILE), 0.0), n = clamp(ceil(GRASS_TOP * level / 0.13), 4.0, 14.0), y = GRASS_TOP, was = -1.0, by = GRASS_TOP / n;
        y -= by * turn;
        for (int i = 0; i < int(n); i++) {
            float h = seen.SampleLevel(float3(at - way * (y - PLANE) / MEADOW_TILE, look), lod).a - y; // under what stands there: met
            if (h > 0.0) { y += by * h / max(h - was, 1e-4); break; }
            was = h; y -= by;
        }
        high = max(y, 0.0) - PLANE;
    } else if (up < ROW_FIRST) way *= 14.300666 / level; // too far to tell: as the flattest picture has it
    // seen flat, a picture taken as flat needs to know the height to a millimetre; one taken from 16 degrees up doesn't, and its tone is put right
    float near_ = saturate(1.5 - px / 0.08), own = r;
    r = lerp(r, max(r, 3.0), near_);
    int r0 = min(int(r), TILE_ROWS - 1), a0 = int(a), o0 = min(int(own), TILE_ROWS - 1);
    float fr = smoothstep(0.15, 0.85, saturate(r - float(r0))), fa = smoothstep(0.15, 0.85, a - float(a0)), fo = smoothstep(0.15, 0.85, saturate(own - float(o0))), even = 0.0;
    float3 col = 0.0, tone = 0.0, asked = 0.0;
    gx *= 0.75; gy *= 0.75;
    for (int i = 0; i < 4; i++) {
        int row = r0 + (i >> 1), k = (a0 + (i & 1)) & (TILE_ROUND - 1);
        float w = ((i >> 1) != 0 ? fr : 1.0 - fr) * ((i & 1) != 0 ? fa : 1.0 - fa);
        if (w < 0.004) continue;
        col += w * seen.SampleGrad(float3(at + (tile_way(row, k) - way) * high / MEADOW_TILE, float(row >= TILE_ROWS ? TILE_ROWS * TILE_ROUND : row * TILE_ROUND + k)), gx, gy).rgb;
        tone += w * seen.SampleLevel(float3(at, float(row >= TILE_ROWS ? TILE_ROWS * TILE_ROUND : row * TILE_ROUND + k)), 9.0).rgb;
        even += w * w;
    }
    if (o0 == r0) asked = tone;
    else for (int i = 0; i < 4; i++) {
        int row = o0 + (i >> 1), k = (a0 + (i & 1)) & (TILE_ROUND - 1);
        asked += ((i >> 1) != 0 ? fo : 1.0 - fo) * ((i & 1) != 0 ? fa : 1.0 - fa) * seen.SampleLevel(float3(at, float(row >= TILE_ROWS ? TILE_ROWS * TILE_ROUND : row * TILE_ROUND + k)), 9.0).rgb;
    }
    // several pictures laid over each other are paler than one, where they miss each other by a pixel or more: their contrast given back
    float miss = saturate(0.04 * (0.4 * min(level, 3.4) + 0.2) / px);
    return max(asked * (1.0 + (col / tone - 1.0) * lerp(1.0, 1.0 / sqrt(even), miss)), 0.15 * asked);
}
