// The meadow, cheap (2026-12-30; GRASS.md, step 2): one piece of it, MEADOW_TILE m across, that goes round, grown once and pictured from many directions with its
// light and shadows. A picture is laid on a level plane PLANE m up: a place on it holds what one sees looking through that place. So the piece's
// pictures all go round alike, and a pixel of a meadow only reads the ones whose directions are nearest its own.
#include "meadow_tile_first.slang"
static const float PLANE = 0.25; // m
static const int TILE_CELLS = 32, TILE_BLADES = 48;   // cells of 0.2 m across; places for blades in one
static const float ROW_FIRST = 4.0, ROW_STEP = 1.6;   // degrees up from the ground: 4, 6.4, 10.2, 16.4, 26.2, 41.9, 67.1 and 90
static const uint CELLS_MOST = 16384u; // a list
static const int TILE_ROWS = 7, TILE_ROUND = 16;                // that many rows of so many directions round; one more from straight above
float row_up(int r) { return r >= TILE_ROWS ? 90.0 : ROW_FIRST * pow(ROW_STEP, float(r)); }
float2 tile_way(int r, int k) { // looking that way: m level for each m down
    float up = radians(row_up(r)), a = 6.2831853 * float(k) / float(TILE_ROUND);
    return r >= TILE_ROWS ? float2(0, 0) : float2(cos(a), sin(a)) * (cos(up) / sin(up));
}
// Where the piece is moved to: areas of some 3 m with curved borders, each its own whole number of cells, so its going round doesn't show
int2 tile_moved(float2 at) {
    float2 q = at / 3.4;
    q += 0.22 * float2(sin(q.y * 4.1 + 1.3 * sin(q.x * 2.3)), sin(q.x * 3.7 + 1.1 * sin(q.y * 2.9)));
    return int2(field_mix(uint2(int2(floor(q))) + 911u) >> 11u & 31u);
}
