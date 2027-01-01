// E3: point and spot lights (src/engine/world/lights.odin's Lights_Block), as Cycles has them: a point
// light of power P (W) sends P / 4π W/sr every way (checked against a Cycles render: 0.5066 at
// 2 m from 100 W on albedo 0.8), the irradiance falling as 1/d²; a spot is a point light masked by
// its cone (Cycles' spot_attenuation: a smoothstep over the blend). Each light ends at its radius
// (lights.odin's light_radius: its own, 10 m unless given, no further than its 0.01 lux),
// smoothly ((1 - (d/r)^4)², Karis 2013's window, as Unreal's and Unity's); nothing else cuts it.
// The includer declares: ConstantBuffer<Lights> lights;
static const uint MAX_LIGHTS = 32;

struct Lights {
    uint4 count;                 // x: lights; y: the fires' among them (bits; scene_shade: their share of a pixel); z: those with a glow in the air round them (bits; air); w: 1 with mist
    float4 at[MAX_LIGHTS];       // xyz: place; w: range
    float4 power[MAX_LIGHTS];    // rgb: W/sr (linear colour × power / 4π); w: below 0 a point light, else the spot's smoothing (1 - cos half angle) × blend
    float4 axis[MAX_LIGHTS];     // a spot: its axis (xyz), the cosine of its half angle (w); a point
                                 // light: x its size² (the irradiance I / (d² + x): a glowing object's
                                 // light no brighter than its surface), y how far short of it shadow
                                 // rays stop (the object itself); a panel (a thin glowing box, w > 0):
                                 // y its half thickness, z unused, w its half diagonal
                                 // (below 0: it shines along its facing only)
    float4 facing[MAX_LIGHTS];   // a panel's facing (xyz, unit; w: a fire's in the room, for the GI: all their mean strength over its own now, -1 where another stands for it; 0: none; E3b: unpacked, it had been decoded a light a pixel)
    float4 glow_was;             // E5: the light with the strongest glow the last frame: its place, w: its strength then over now (0: none); glow_light.x its number; .y (float bits) the room's bounced light's gain (its fire's flicker; 0: no fire in it), .z the room's house + 1 (its instance; 0: no room; room_house) and at the top whether nothing else is in it, .w the lights in the room (bits)
    uint4 glow_light;
    float4 room[3];              // the room with an open door (lib/light.slang's in_room)
    float4 air[MAX_LIGHTS];      // the thin smoke round it (2026-12-23, src/engine/world/effect/glow.odin): x its density now (1/m; 0: none), y 1 / its radius², z how its glow is exposed against the scene (a fire's own exposure); [0].w: a burning log's glow by night (1 by day; lights_pack)
    uint4 map[MAX_LIGHTS];       // its shape map (lib/lamp_maps.slang): x 1 + its first texel (0: none), y the moving shapes near it, z 1: it flies and casts no shadows, w its layer in light_map
    float4 map_at[MAX_LIGHTS];   // xyz: the place it was made for; w: not its own: the k-th light fog_lights traces this frame
    float4 flames;               // the part of the picture with flames in it (pixels: x0, y0, x1, y1)
};

uint room_house(uint z) { return (z & 0x3fffffffu) - 1u; }
bool room_shadowless(uint z) { return (z & 0x40000000u) != 0u; } // its lights too faint for a shadow to show in it

// A panel's cos towards L (L: to the light; 1 for other lights): |cos| both ways, one way 0 behind it
float light_facing(uint i, float3 L) {
    float4 ax = lights.axis[i];
    if (lights.power[i].w >= 0.0 || ax.w == 0.0) return 1.0;
    float c = -dot(L, lights.facing[i].xyz);
    return ax.w > 0.0 ? abs(c) : max(c, 0.0);
}

// How far short of light i its shadow rays (along L, towards it) stop. A panel's (a lit window's):
// short of its face by PANEL_CLEAR too, a brick and a half (the bricks' 4 cm voxels): its house's
// pane and frame, drawn in bricks, stand up to a brick proud of the glowing box, and rays ending at
// its face went in and out of them with the distance (rings of light and shadow on a wall it lit
// 19 m away, the night town)
static const float PANEL_CLEAR = 0.06;
float light_skip(uint i, float3 L) {
    float4 ax = lights.axis[i];
    if (lights.power[i].w >= 0.0) return 2e-3;
    if (ax.w != 0.0) return min((ax.y + PANEL_CLEAR) / max(light_facing(i, L), 1e-3), abs(ax.w)) + 2e-3;
    return max(ax.y, 2e-3);
}

// Light i's irradiance (facing it) at x, and the way to it (L, unit) and how far; 0 out of reach
float3 light_irradiance(uint i, float3 x, out float3 L, out float dist) {
    float4 a = lights.at[i], pw = lights.power[i];
    float3 to = a.xyz - x;
    float d2 = dot(to, to);
    dist = sqrt(d2);
    L = to / max(dist, 1e-6);
    float q = d2 / (a.w * a.w);
    if (q >= 1.0) return 0.0;
    float window = 1.0 - q * q;
    window *= window;
    float e = window / max(d2 + (pw.w < 0.0 ? lights.axis[i].x : 0.0), 1e-8);
    if (pw.w < 0.0) e *= light_facing(i, L);
    if (pw.w >= 0.0) {
        float4 ax = lights.axis[i];
        float cosine = dot(-L, ax.xyz);
        e *= pw.w > 0.0 ? smoothstep(0.0, 1.0, (cosine - ax.w) / pw.w) : (cosine > ax.w ? 1.0 : 0.0);
    }
    return pw.rgb * e;
}
