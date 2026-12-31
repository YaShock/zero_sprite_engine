// E4 (2026-12-19): the fires' block (world/fire.odin's Fire_Block) and the shared formulas: the
// campfire (../shared/effect/campfire.glsl, the default) and the sourced fire kept for wider flames
// (fire.glsl); the thrown fireballs (fireball.glsl). Included after `import glsl;`.
#include "../../../shared/effect/fire.glsl"
#include "../../../shared/effect/campfire.glsl"
#include "../../../shared/effect/fireball.glsl"

static const uint MAX_FIRES = 32u, FIREBALLS = 6u; // (the balls: the last places)
static const float FIRE_STORE = 1024.0; // fire_march stores its light times this (half floats: a night's glow is ~1e-3)
static const float FIRE_MEASURE_T0 = 10.0; // fire_measure's moments start here (s): world/fire.odin's light follows them

struct Fire_Block {
    uint4 count;              // x fires drawn, y the drawn flames' gain (float bits; world/fire.odin's FIRE_FLAME_EV)
    uint4 kind[MAX_FIRES / 4];  // each fire's: 1 sourced (fire), 2 campfire (camp), 3 a fireball in flight (ball)
    uint4 order[MAX_FIRES / 4]; // those in view, the nearest first
    float4 place[MAX_FIRES];  // the flames' foot (world), w the fire's seed
    Fire fire[MAX_FIRES];
    Campfire camp[MAX_FIRES];
    Fireball ball[FIREBALLS]; // (world/fireball.odin; place: its middle)
};

// Fire i of the block seen along ro + rd·x (local to its foot)
float4 fire_any_march(Fire_Block b, uint i, float3 ro, float3 rd, float tmax, float t, float jitter) {
    uint kind = b.kind[i >> 2][i & 3u];
    if (kind == 1u) return fire_march(b.fire[i], ro, rd, tmax, t, b.place[i].w, jitter);
    if (kind == 2u) return cf_march(b.camp[i], ro, rd, tmax, t, b.place[i].w, jitter);
    if (kind == 3u) return fb_seen(b.ball[i - (MAX_FIRES - FIREBALLS)], ro, rd, tmax);
    return float4(0.0, 0.0, 0.0, 1.0);
}
