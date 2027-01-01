// What a frame knows of its land (src/engine/world/land.odin's Land_Block)
struct Land_Block {
    float4 wave;  // the earthquake: its place, its height (0: none), its seconds
    float share;  // of the second layer of heights
    float reach;  // m: the air lets see no further
    float haze;   // of a clear day's
    uint sea;     // the lowest ground, 0, is water
    int2 last;    // the last ring's last point + 1
    uint shaded;  // rings with any of the land's shadow in them, a bit each; 0: no sun, or none
    float most;   // the highest there is
    float dusk;   // the shaded air's part in the picture (0: scene_land_air not run)
    float flat_;  // the albedo of the sky's own ground, below the horizon (src/engine/world/shade/atmosphere.odin)
    float mist_eye; // how high the eye is over the mist's level (m)
    float mist_away; // m: nearer to the eye than this it fades, gone at half of it (0: it doesn't)
    float4 mist;  // its extinction up to its level (1/m; 0: none), 1 / the height it thins out over, what it takes of the sun's light and of the sky's (a unit of depth over a place)
};
#define LAND_EYE p.eye.xz
#define LAND_LAST land.last
#define LAND_SHARE land.share
#define LAND_WAVE land.wave
#define LAND_REACH land.reach
