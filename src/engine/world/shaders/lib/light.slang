// NME's shading model (lib/pbr.glsl: GLSL, read through Slang's glsl module): Cycles-fitted PBR
// (pbr_direct, pbr_ambient), the sky's light as 9 SH coefficients, the display (pbr_display); and
// the sky (E3f: the air's, src/engine/world/shade/atmosphere.odin, computed on the CPU when the sun or
// the weather changes: a sky-view map read here).
//
// The includer declares, before including this:
//   ConstantBuffer<Light> light;           (the values below, src/engine/world: Light_Block)
//   StructuredBuffer<float4> materials;    (2 per material: linear albedo, roughness; metallic, f0)
//   StructuredBuffer<float4> sky_map;      (atmosphere.odin's Sky_Map texels: SKY_EL × SKY_AZ)
#include "halves.slang"
import glsl;

struct Light {
    float4 sun;       // the key light (the sun, or by night the moon: E3h): xyz towards it; w: the sky map's azimuth 0
    float4 sh[9];     // the sky's light in pbr_sh's form (rgb)
    float4 sun_light; // rgb: the key light's irradiance on a surface facing it (W/m²); w: its specular amount
    float4 display;   // x: tone mapper (0 linear, 2 Filmic); y: exposure; z: the stars (1; 0 none; 2 the eye's, E3i); w: the sky reflection's scale (1; checks)
    float4 sun_disc;  // E3h: towards the sun; w: its disc's cos(radius)
    float4 sun_seen;  // its irradiance at the ground (rgb; 0 under the horizon); w: the stars' gain (the eye's night look; 1)
    float4 moon_disc; // towards the moon; w: its drawn disc's cos(radius)
    float4 moon_seen; // its lit disc's radiance (rgb; 0: none); w: the faintest star the eye sees (E3i: magnitude; display.z 2)
    float4 night_sky; // 2026-12-16: the drawn night sky: rgb its zenith's radiance, w its share (0 by day; world.odin, NIGHT_SKY_DEG)
    float4 glass;     // E6 step 4: what a window pane lets through (rgb), w its luminance (0: no glass)
    float4 room[3];   // the room with an open door: inside where |dot(room[i].xyz, x) + room[i].w| <= 1 (all 0: none)
    float4 night_look; // x: the stars' spread overhead (pixels; 0: 0.45); y: the stars' twinkle (0 none, 1 world.odin's NIGHT_TWINKLE); z: the moon's sky kept on the drawn sky (world.odin's night_moon_even; 0 no moon)
};

vec3 pbr_sh_coef(int sh, int k) { return light.sh[k].rgb; }

static float3 g_sun_tint = 1.0; // E6 step 4: the sun's colour through a pane (its strength in `lit`)
// Whether x (a surface's point, a little off it) is in the room with an open door
bool in_room(float3 x) {
    float3 q = float3(dot(light.room[0].xyz, x) + light.room[0].w, dot(light.room[1].xyz, x) + light.room[1].w, dot(light.room[2].xyz, x) + light.room[2].w);
    return light.room[1].y != 0.0 && all(abs(q) <= 1.0);
}
// The same inside its walls' inner faces (not in a window's or the door's reveal): the GI's cells, so a
// bright window frame shares none with the wall beside it
static const float ROOM_WALL = 0.2; // m: the houses' walls (src/engine/world/gen's House_Params.wall)
bool in_room_walls(float3 x) {
    float4 a = light.room[0], b = light.room[2];
    return in_room(x) && abs(dot(a.xyz, x) + a.w) <= 1.0 - ROOM_WALL * length(a.xyz) + 1e-3 && abs(dot(b.xyz, x) + b.w) <= 1.0 - ROOM_WALL * length(b.xyz) + 1e-3;
}
static float g_open_sky = 1.0; // the open sky's light where there is no GI: 0 in the room
static float g_sky_reflection = 1.0; // E6: 0 on glass (scene_glass's rays have its reflection)
float ambient_spec() { return light.display.w * g_sky_reflection; } // E3g: checks (ZSE_WORLD_AMBIENT_SPEC=off: 0)
#define PBR_AMBIENT_SPEC ambient_spec()
#include "pbr.glsl"

// The sky along unit d (radiance, W/m²/sr): the sky map (azimuth φ from the key light's, u = 0.5 +
// 0.5 sign(φ) sqrt(|φ|/π); elevation e as v = 0.5 + 0.5 sign(e) sqrt(|e| / (π/2))), bilinear
#define SKY_AZ 192
#define SKY_EL 96
float3 sky_light(float3 d) {
    const float PI_ = 3.14159265;
    float s = asin(clamp(d.y, -1.0, 1.0)) / (PI_ / 2.0);
    float v = 0.5 + 0.5 * sign(s) * sqrt(abs(s));
    float phi = fmod(atan2(d.z, d.x) - light.sun.w + 3.0 * PI_, 2.0 * PI_) - PI_;
    float u = 0.5 + 0.5 * sign(phi) * sqrt(abs(phi) / PI_);
    float fx = clamp(u * SKY_AZ - 0.5, 0.0, SKY_AZ - 1.0), fy = clamp(v * SKY_EL - 0.5, 0.0, SKY_EL - 1.0);
    int x0 = int(fx), y0 = int(fy);
    int x1 = min(x0 + 1, SKY_AZ - 1), y1 = min(y0 + 1, SKY_EL - 1);
    float a = fx - x0, b = fy - y0;
    float3 t0 = lerp(sky_map[y0 * SKY_AZ + x0].rgb, sky_map[y0 * SKY_AZ + x1].rgb, a);
    float3 t1 = lerp(sky_map[y1 * SKY_AZ + x0].rgb, sky_map[y1 * SKY_AZ + x1].rgb, a);
    return lerp(t0, t1, b);
}

#include "milky_way.slang"


// E3h: the stars down to magnitude 7.5: at most one a cell of a cube's 64 x 64 a face, kept by the
// Milky Way's band (35% of cells away from it, all in it: the sky's stars crowd its plane; ~11,000
// over the sphere, ~5,000 to magnitude 6.5, the naked eye's), its magnitude 7.5 + 2 log10(u) (u
// uniform: the count grows ~0.5 dex a magnitude, as the sky's), its light (the sun's 128,000 lux at
// -26.74) dimmed by the air (0.18 nepers an air mass) and spread over a gaussian of the pixel's size
// (`pixel`, radians; its edge steeper, softened by the air: see sigma), so a star smaller than a pixel
// keeps its light.
// E3i, the eye: only the stars it sees (its limit, world.odin's star_limit: gone over half a magnitude
// past it), as light (2026-12-14: no longer a display's threshold multiples), times the look's gain
float3 stars(float3 d, float pixel, float time = 0.0) {
    if (d.y <= 0.0) return 0.0;
    float3 a = abs(d);
    uint face; float2 uv;
    if (a.x >= a.y && a.x >= a.z) { face = d.x > 0.0 ? 0u : 1u; uv = d.yz / a.x; }
    else if (a.y >= a.z) { face = d.y > 0.0 ? 2u : 3u; uv = d.xz / a.y; }
    else { face = d.z > 0.0 ? 4u : 5u; uv = d.xy / a.z; }
    const float N = 64.0;
    float2 g = (uv * 0.5 + 0.5) * N;
    uint2 cell = uint2(min(floor(g), N - 1.0));
    uint h = star_hash(cell.x + 128u * (cell.y + 128u * face) + 1u);
    uint h2 = star_hash(h);
    uint h3 = star_hash(h2);
    float2 at = 0.15 + 0.7 * float2(float(h & 0xffffu), float(h >> 16)) / 65536.0; // kept off the cell's edges
    float2 suv = (float2(cell) + at) / N * 2.0 - 1.0;
    float3 sd = face < 2u ? float3(face == 0u ? 1.0 : -1.0, suv.x, suv.y)
              : face < 4u ? float3(suv.x, face == 2u ? 1.0 : -1.0, suv.y)
                          : float3(suv.x, suv.y, face == 4u ? 1.0 : -1.0);
    sd = normalize(sd);
    float b;
    float crowd = 0.35 + 0.65 * saturate(mw_band(sd, b).x);
    if (float(h3 & 0xffffu) / 65536.0 > crowd) return 0.0;
    float mag = 7.5 + 2.0 * log10(max(float(h2 & 0xffffu) / 65536.0, 1e-5));
    // sharp: under a pixel (2026-12-16, the user: "make the stars sharper"; was 0.75, ~2 pixels
    // across; a Gaussian this narrow still sums to its light over the pixels, wherever it falls),
    // softened by the air (2026-12-17, the user: "somewhat softer ... atmospheric effect"): 0.45 px
    // overhead, growing with the airmass (^0.3, to ~1 px at the horizon; seeing grows with the air;
    // the real blur, arcseconds, is far under a pixel: a stand-in)
    float am0 = 1.0 / (max(sd.y, 0.0) + 0.025 * exp(-11.0 * max(sd.y, 0.0)));
    float sigma = (light.night_look.x > 0.0 ? light.night_look.x : 0.45) * min(pow(am0, 0.3), 1.8) * pixel; // 2026-12-18: the overhead spread world.odin's NIGHT_STAR_SIGMA (the menu's star softness; 0.45 by day) // 2026-12-17: 0.45 overhead again (the user; 0.55 earlier today) // 2026-12-17: the bright stars' x1.4 widening dropped (the user; their brightness alone widens what is seen)
    float3 off = d - sd * dot(d, sd);
    // 2026-12-17: a steeper edge than the Gaussian (the user: smaller stars, "b"): exp(-(r^2/2s^2)^1.5),
    // its light kept (the area 2 pi s^2 Gamma(2/3) / 3 * 2 = 2 pi s^2 * 0.9027): the core as before,
    // the edge where a bright star's glow stayed visible gone sooner (at 2 sigma 0.059 of the peak, was 0.135)
    float q2 = dot(off, off) / (2.0 * sigma * sigma);
    float spread = exp(-q2 * sqrt(q2)) / (6.2831853 * 0.9027 * sigma * sigma);
    if (spread < 1e-3) return 0.0;
    float e = 128000.0 / 31830.989 * pow(10.0, -0.4 * (mag + 26.74)) * exp(-0.18 / max(sd.y, 0.035));
    float t = float(h2 >> 16) / 65536.0; // its colour: blue-white to orange
    if (light.display.z > 1.5) {
        float m = mag + 2.5 * 0.18 / max(sd.y, 0.035) / 2.302585; // through the air
        e *= saturate(light.moon_seen.w - m + 0.5) * light.sun_seen.w;
        if (e <= 0.0) return 0.0;
        if (light.night_look.y > 0.0) { // 2026-12-16, twinkle (scintillation): each star's light flickers, more the more air it is seen through (Dravins et al. 1997: the scintillation index grows ~ airmass^1.5; ~10% at the zenith for the eye, to ~70% low down), slowed to a few Hz to read at 60 fps (the real flicker is tens of Hz)
            float am = 1.0 / (max(sd.y, 0.0) + 0.025 * exp(-11.0 * max(sd.y, 0.0)));
            float a = light.night_look.y * min(0.1 * pow(am, 1.5), 0.7);
            float ph = float(h3 >> 16) / 65536.0 * 6.2831853;
            float n = 0.5 * (sin(time * (4.5 + 3.0 * frac(ph * 1.7)) + ph) + sin(time * (8.5 + 4.0 * frac(ph * 2.9)) + 2.3 * ph)); // 0.7-2 Hz (the user: slower; was 1.4-4 Hz)
            e *= max(1.0 + 1.4 * a * n, 0.0);
        }
    }
    // 2026-12-18 (the user: "the stars natural colors"): its own colour in its light, a blackbody's
    // (Mitchell Charity's sRGB, linear: 30,000 K #9BB0FF, 6,000 K #FFF3EF, 3,500 K #FFC489), luminance
    // 1; no night tint, no paint after AgX, no colour fade (was faint tints 0.92-1.08, the brightest
    // painted on at 60%)
    float3 bb = t < 0.5 ? lerp(float3(0.328, 0.434, 1.0), float3(1.0, 0.896, 0.863), t * 2.0) : lerp(float3(1.0, 0.896, 0.863), float3(1.0, 0.552, 0.251), t * 2.0 - 1.0);
    return bb / dot(bb, float3(0.2126, 0.7152, 0.0722)) * e * spread;
}

// 2026-12-20 (the user: "some shooting stars ... from time to time ... thin lines, appearing for less
// than a second"): sporadic meteors, one at a time: the clock in METEOR_SLOT s slots, a meteor in a
// share METEOR_SHARE of them (one every ~METEOR_SLOT / METEOR_SHARE s: livelier than the real sky's
// ~5-10 an hour seen by the eye), starting at a random moment, 0.15-0.45 s long (the real ones' 0.1-1
// s, most short); its path a great circle's arc 18-60 deg long, starting 25-75 deg up, heading anywhere but upward
// (sporadics come from all over the sky: no radiant); magnitude 1 to 4.5 (the bright ones rarer),
// greenish white (the reference photo's; metal lines, Mg/Fe/Na). Drawn as the stars are: across, a
// sharp profile of the stars' width; along, the head's light rising and fading, each point of its
// path glowing on for 0.35 of its time (the eye's persistence and the train: seen as a short line).
// Its light: a star's of its magnitude, spread along the path it crosses in METEOR_HOLD s. One
// test of the slot (the same for every pixel) and one of the distance off its circle: next to free.
float3 meteors(float3 d, float pixel, float time) {
    float sigma = 0.7 * (light.night_look.x > 0.0 ? light.night_look.x : 0.45) * pixel; // (x0.7: the user, "too thick")
    Meteor path;
    if (!meteor_at(d, sigma, time, path)) return 0.0;
    float x = path.x, dur = path.dur, across = path.across, L = path.L, along = path.along;
    uint h4 = path.h4;
    float age = x - along; // since the head passed (in its flight's times)
    float bright = smoothstep(0.0, 0.15, along) * (1.0 - smoothstep(0.65, 1.0, along)); // its light curve
    float glow = saturate(1.0 - age / 0.35) * saturate((min(x, 1.0) - along) * L / sigma + 1.0); // the afterglow; the head's edge
    if (bright * glow <= 0.0) return 0.0;
    float mag = 4.5 - 3.5 * meteor_v(h4) * meteor_v(h4); // (the user: "too thick": fainter, most of the eye's meteors 2-4; was -0.5..3.5)
    float e = 128000.0 / 31830.989 * pow(10.0, -0.4 * (mag + 26.74)) * exp(-0.18 / max(d.y, 0.035));
    if (light.display.z > 1.5) {
        float m = mag + 2.5 * 0.18 / max(d.y, 0.035) / 2.302585;
        e *= saturate(light.moon_seen.w - m + 0.5) * light.sun_seen.w;
    }
    float per = e / (L / dur * METEOR_HOLD); // its light a radian of path
    float q2 = across * across / (2.0 * sigma * sigma);
    float3 c = float3(0.85, 1.0, 0.85);
    return c / dot(c, float3(0.2126, 0.7152, 0.0722)) * per * bright * glow * exp(-q2 * sqrt(q2)) / (2.5257 * sigma); // the stars' steeper edge, exp(-(x^2/2s^2)^1.5), its light kept
}

// The sky seen along d (a pixel `pixel` radians across): sky_light and the Milky Way, plus the sun's
// and the moon's discs (the sun's light over its solid angle; the moon's lit radiance on its lit
// part, the sphere lit from the sun's way, its edge smoothed over a pixel) and the stars, as light
// (E3i: the eye passes show it as seen). The GI's rays leave these out.
// The moon's face as seen from the north: its albedo at (u, v) on the disc (u right, v up,
// |(u, v)| <= 1), mean ~1; fw: a pixel's size on the disc (detail finer than ~2 pixels fades).
// 2026-12-17 (the user: "prettier, realistic"; was ten ellipses, a sketch): the near side's maria
// and craters at their real places (selenographic latitude, longitude; east right), on the sphere
// (foreshortened to the limb): the maria as overlapping caps (angular radius from their size,
// albedo against the highlands ~0.5-0.75), ragged; the highlands mottled and cratered; the young
// craters' bright spots and ray systems (Tycho, Copernicus, Kepler, Aristarchus, Proclus...)
static const float MOON_ALBEDO_MEAN = 0.885; // the face's mean (measured: debug/moon10)
float3 moon_sel(float lat, float lon) { // a point on the moon from its latitude, longitude (degrees)
    float a = radians(lat), o = radians(lon);
    return float3(cos(a) * sin(o), sin(a), cos(a) * cos(o));
}
float moon_rays(float3 p, float lat, float lon, float rc, float spot, float len, float ray, float seed) {
    float3 c = moon_sel(lat, lon);
    float ang = degrees(acos(clamp(dot(p, c), -1.0, 1.0)));
    float a = spot * exp(-(ang / rc) * (ang / rc)); // its bright floor and rim
    if (ray > 0.0 && ang > 0.5 * rc) {
        float3 e = normalize(cross(float3(0.0, 1.0, 0.0), c)), n = cross(c, e);
        float3 t = p - c * dot(p, c);
        float b = atan2(dot(t, n), dot(t, e)); // the bearing from the crater
        float k = mw_noise(float3(cos(b) * 7.0, sin(b) * 7.0, seed)) * 0.6 + mw_noise(float3(cos(b) * 17.0, sin(b) * 17.0, seed + 3.1)) * 0.4;
        float streak = saturate((k - 0.48) * 3.0);
        a += ray * streak * exp(-ang / len) * smoothstep(0.5 * rc, 1.5 * rc, ang);
    }
    return a;
}
float moon_albedo(float2 q, float fw = 0.02) {
    float3 p = float3(q, sqrt(max(1.0 - dot(q, q), 0.0)));
    // the maria: lat, lon, angular radius (degrees), albedo share
    const float4 M[40] = {
        float4(33, -16, 18, 0.62), float4(45, -31, 5, 0.66),                              // Imbrium, Sinus Iridum
        float4(28, 17.5, 10.5, 0.69), float4(18, 24, 5, 0.62),                            // Serenitatis, its join with
        float4(9, 31, 11, 0.55), float4(3, 23, 8, 0.56), float4(14, 37, 6, 0.57),         // Tranquillitatis
        float4(17, 59, 8, 0.58),                                                          // Crisium
        float4(-3, 49, 8, 0.63), float4(-12, 50, 7.5, 0.63),                              // Fecunditatis
        float4(-15, 35, 5.5, 0.65),                                                       // Nectaris
        float4(-21, -15, 10, 0.66), float4(-12, -22, 8, 0.67),                            // Nubium, Cognitum
        float4(-24, -39, 6, 0.62),                                                        // Humorum
        float4(8, -26, 9, 0.67),                                                          // Insularum
        float4(13, 4, 5, 0.66), float4(4, -2, 5, 0.69), float4(11, -10, 5, 0.65),         // Vaporum, Sinus Medii, Aestuum
        float4(40, -50, 11, 0.64), float4(28, -56, 13, 0.62), float4(15, -57, 13, 0.62),  // Oceanus Procellarum (joined
        float4(3, -50, 12, 0.63), float4(-6, -42, 9, 0.65), float4(18, -40, 9, 0.63),     // to Imbrium, Insularum, Nubium)
        float4(30, -42, 9, 0.63), float4(50, -40, 6, 0.66),
        float4(57, -35, 5, 0.72), float4(56, -15, 5, 0.72), float4(57, 5, 5, 0.72),       // Frigoris
        float4(58, 25, 5, 0.74), float4(57, 40, 4, 0.75),
        float4(-5, -68, 3, 0.47), float4(52, -9, 1.7, 0.55),                              // Grimaldi, Plato
        float4(13, 86, 4, 0.68), float4(-2, 87, 5, 0.68), float4(-20, 62, 3, 0.7),        // Marginis, Smythii, Spumans
        float4(-45, 85, 5, 0.74), float4(-33, -48, 3, 0.7), float4(-38, -36, 3, 0.68),    // Australe, Palus Epidemiarum, Mare Humorum's south
        float4(43, 28, 4, 0.66)                                                           // Lacus Somniorum / Posidonius
    };
    float3 w = p * 5.0;
    float rag = (mw_noise(w + 1.7) - 0.5) + 0.5 * (mw_noise(w * 2.3 + 5.2) - 0.5) + 0.25 * (mw_noise(w * 5.1 + 9.4) - 0.5);
    float sea = 1.0;
    for (int i = 0; i < 40; i++) {
        float ang = degrees(acos(clamp(dot(p, moon_sel(M[i].x, M[i].y)), -1.0, 1.0)));
        float e = ang / M[i].z + 0.5 * rag;
        sea = min(sea, lerp(1.0, M[i].w, 1.0 - smoothstep(0.7, 1.15, e)));
    }
    float maria = saturate((1.0 - sea) / 0.3); // 0 highlands .. 1 a mare
    // the highlands mottled and cratered (finer than ~2 pixels fades), the maria smoother
    float d1 = saturate(0.5 / (fw * 6.0) - 0.5), d2 = saturate(0.5 / (fw * 14.0) - 0.5), d3 = saturate(0.5 / (fw * 30.0) - 0.5);
    float mott = (mw_noise(p * 6.0 + 3.3) - 0.5) * d1 + 0.6 * (mw_noise(p * 14.0 + 7.7) - 0.5) * d2 + 0.4 * (mw_noise(p * 30.0 + 1.9) - 0.5) * d3;
    float a = sea * (1.0 + lerp(0.28, 0.16, maria) * mott) * (1.0 - 0.1 * maria * (mw_noise(p * 9.0 + 4.4) - 0.5) * 2.0); // the maria's own darker and lighter flows
    // small young craters: bright specks, more in the highlands
    float3 cp = p * 16.0, ci = floor(cp);
    float sp = 0.0;
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int3 c = int3(ci) + int3(x, y, z);
        float h = mw_hash(c);
        if (h > 0.82) {
            float3 o = float3(mw_hash(c + 101), mw_hash(c + 202), mw_hash(c + 303));
            float r = 0.12 + 0.18 * mw_hash(c + 404);
            float3 dd = cp - (float3(c) + o);
            sp += (h - 0.82) * 4.0 * exp(-dot(dd, dd) / (r * r));
        }
    }
    a += sp * lerp(0.5, 0.3, maria) * d2;
    // the ray craters: lat, lon, crater radius (deg), spot, ray length (deg), ray strength
    // (the bright nimbus a few degrees: a pixel on the drawn disc is ~2-3 degrees)
    a += moon_rays(p, -43.3, -11.4, 3.0, 0.9, 22.0, 0.6, 1.0);   // Tycho
    a += moon_rays(p, 9.6, -20.1, 2.6, 0.55, 10.0, 0.45, 2.0);   // Copernicus
    a += moon_rays(p, 8.1, -38.0, 2.0, 0.55, 7.0, 0.4, 3.0);     // Kepler
    a += moon_rays(p, 23.7, -47.4, 1.6, 1.1, 5.0, 0.3, 4.0);     // Aristarchus, the brightest
    a += moon_rays(p, 16.1, 46.8, 1.5, 0.55, 7.0, 0.35, 5.0);    // Proclus
    a += moon_rays(p, -8.9, 61.0, 2.2, 0.3, 0.0, 0.0, 6.0);      // Langrenus
    a += moon_rays(p, 73.4, -10.1, 2.0, 0.35, 9.0, 0.3, 7.0);    // Anaxagoras
    a += moon_rays(p, -32.5, 54.2, 1.5, 0.45, 6.0, 0.25, 8.0);   // Stevinus
    a += moon_rays(p, -19.4, 33.9, 1.8, 0.35, 0.0, 0.0, 9.0);    // Theophilus
    return a / MOON_ALBEDO_MEAN;
}

static bool moon_here = false; // E3i: this pixel shows the moon (scene_shade: not the sky's)
static float3 moon_part = 0.0; // 2026-12-17: the disc's light on this pixel (scene_shade takes it out in the eye mode: eye_apply draws the disc over the sky behind)
static float moon_edge = 0.0; // 2026-12-22: the disc's cover of this pixel (scene_shade, in fog)
static float moon_al = 0.0; // 2026-12-17: the moon's face on this pixel (its albedo x lit; eye_apply shows the disc from it, under white)
// 2026-12-17: a sky pixel the brightest stars' (over half its light): 1 + their colour (0 blue-white
// to 1 orange), else 0; scene_shade passes it to eye_apply in the alpha, which paints the colour on
// after AgX (the user: the brightest stars in their own colour, as light sources)
// 2026-12-22: the drawn sky's air alone (no discs, stars or Milky Way), split from sky_seen for the haze
float3 sky_air(float3 d) {
    float3 col = sky_light(d);
    // the drawn night sky in the night light's colour (night_sky.rgb is that colour times the zenith's
    // level: nt, luminance 1); the Milky Way and the stars in their own (2026-12-18, the user)
    if (light.night_sky.w > 0.0) { // the night's sky: the airglow's van Rhijn brightening towards the horizon (a shell 90 km up), through the air (0.2 a unit airmass)
        float3 nt = light.night_sky.rgb / max(dot(light.night_sky.rgb, float3(0.2126, 0.7152, 0.0722)), 1e-30);
        float sy = max(d.y, 0.0), r = 6371.0 / 6461.0;
        float vr = 1.0 / sqrt(1.0 - r * r * (1.0 - sy * sy));
        float am = 1.0 / (sy + 0.025 * exp(-11.0 * sy));
        float pr = vr * exp(-0.2 * (am - 1.0));
        // 2026-12-17: the moon's sky (the light map's part over its airglow part, night_look.z; 0: no
        // moon) kept on the drawn sky
        float3 ms = 0.0;
        if (light.night_look.z > 0.0 && d.y > 0.0) {
            // 2026-12-19: the map read above its horizon row: in the pixel row at the horizon (under
            // 0.01° up) the lookup blended in the row below, the even light from under the horizon
            // (sky_build), and its excess showed as a thin bright blue line
            float3 cu = d.y < 2e-4 ? sky_light(normalize(float3(d.x, 2e-4, d.z))) : col;
            ms = max(cu - light.night_look.z * nt * pr, 0.0);
        }
        col = lerp(col, light.night_sky.rgb * pr, light.night_sky.w) + light.night_sky.w * ms;
    }
    return col;
}

float3 sky_seen(float3 d, float pixel, float time = 0.0) {
    const float TAU = 6.2831853;
    float3 col = sky_air(d);
    if (light.display.z > 0.0 && light.display.z < 1.5) col += milky_way(d); // E3i, the eye: eye_apply adds it
    float c = light.sun_disc.w;
    if (dot(d, light.sun_disc.xyz) > c) col += light.sun_seen.rgb / (TAU * (1.0 - c));
    float cm = light.moon_disc.w, dm = dot(d, light.moon_disc.xyz);
    float rm = acos(cm), sr = sin(rm);
    if (light.moon_seen.r + light.moon_seen.g + light.moon_seen.b > 0.0 && dm > cos(rm + pixel)) {
        float edge = saturate((rm - acos(min(dm, 1.0))) / pixel + 0.5);
        float3 q = (d - light.moon_disc.xyz * dm) / sr; // on the disc, |q| <= 1
        float3 n = q - light.moon_disc.xyz * sqrt(max(1.0 - dot(q, q), 0.0)); // the sphere's normal, the earth's side
        float lit = saturate(dot(n, light.sun_disc.xyz) * 12.0 + 0.5);
        float3 mu = abs(light.moon_disc.y) < 0.99 ? normalize(float3(0.0, 1.0, 0.0) - light.moon_disc.xyz * light.moon_disc.y) : float3(1.0, 0.0, 0.0);
        float3 mr = cross(light.moon_disc.xyz, mu); // right as seen
        float al = moon_albedo(float2(dot(q, mr), dot(q, mu)), pixel / sr);
        moon_part = edge * lit * light.moon_seen.rgb * al;
        col += moon_part;
        moon_here = edge * lit > 0.0; // 2026-12-17: its rim too (eye_apply blends it; was the sky's past half, a clipped ring once the disc is shown under white)
        moon_edge = edge;
        moon_al = lit * al; // (its rim's coverage eye_apply's, from the disc on the screen)
    }
    if (light.display.z > 0.0) {
        col += stars(d, pixel, time);
        col += meteors(d, pixel, time);
    }
    return col;
}

// Material mat at a point with normal n seen along v (to the eye), the sun reaching it by `lit`
// (0..1) and the open sky's light (no occlusion or bounced light yet: S2), linear; as ZSE's
// courtyard_shade with GI and AO off
float3 shade_surface(float3 n, float3 v, uint mat, float lit) {
    float4 m0 = materials[2 * mat];
    float4 m1 = materials[2 * mat + 1];
    float3 c = pbr_direct(n, v, light.sun.xyz, light.sun_light.rgb * g_sun_tint * lit, light.sun_light.w, m0.rgb, m0.w, m1.x, m1.y);
    return c + g_open_sky * pbr_ambient(n, v, 0, m0.rgb, m0.w, m1.x, m1.y);
}

// The same with the diffuse ambient light given (S2c: the probes' light, in pbr_sh's form, instead
// of the open sky's), as ZSE's courtyard_shade with GI (pbr_ambient_light)
float3 shade_surface_lit(float3 n, float3 v, uint mat, float lit, float3 ambient) {
    float4 m0 = materials[2 * mat];
    float4 m1 = materials[2 * mat + 1];
    float3 c = pbr_direct(n, v, light.sun.xyz, light.sun_light.rgb * g_sun_tint * lit, light.sun_light.w, m0.rgb, m0.w, m1.x, m1.y);
    return c + pbr_ambient_light(n, v, 0, ambient, m0.rgb, m0.w, m1.x, m1.y);
}

// The same for a surface whose albedo and roughness are given (a procedural surface, S3), with
// material mat's metallic and specular
float3 shade_given(float3 n, float3 v, uint mat, float3 albedo, float roughness, float lit) {
    float4 m1 = materials[2 * mat + 1];
    float3 c = pbr_direct(n, v, light.sun.xyz, light.sun_light.rgb * g_sun_tint * lit, light.sun_light.w, albedo, roughness, m1.x, m1.y);
    return c + g_open_sky * pbr_ambient(n, v, 0, albedo, roughness, m1.x, m1.y);
}

float3 shade_given_lit(float3 n, float3 v, uint mat, float3 albedo, float roughness, float lit, float3 ambient) {
    float4 m1 = materials[2 * mat + 1];
    float3 c = pbr_direct(n, v, light.sun.xyz, light.sun_light.rgb * g_sun_tint * lit, light.sun_light.w, albedo, roughness, m1.x, m1.y);
    return c + pbr_ambient_light(n, v, 0, ambient, albedo, roughness, m1.x, m1.y);
}

// 2026-12-25: a dry, matt surface (fieldstone): the sun and the sky's light, no reflection. nb its bumped normal, n the flat one `ambient`
// was gathered on: the bumps turn it as they would the open sky's (seen flat, they showed only in a sheen: stones looked wet)
float3 shade_matte(float3 nb, float3 n, float3 v, float3 albedo, float roughness, float lit, float3 ambient) {
    const float3 lum = float3(0.2126, 0.7152, 0.0722);
    float turned = clamp(dot(pbr_sh(nb, 0), lum) / max(dot(pbr_sh(n, 0), lum), 1e-4), 0.35, 1.8);
    float3 sun = light.sun_light.rgb * g_sun_tint * (lit * 0.31830989 * max(dot(nb, light.sun.xyz), 0.0));
    return albedo * pbr_diffuse_albedo(max(dot(nb, v), 0.05), roughness) * (sun + ambient * turned);
}

// E3: material mat's emission (linear radiance; materials[2 mat + 1].zw as halves: r g, b)
float3 material_emission(uint mat) {
    float4 m1 = materials[2 * mat + 1];
    uint e0 = asuint(m1.z), e1 = asuint(m1.w);
    return float3(half_read(e0), half_read(e0 >> 16), half_read(e1));
}

// The value shown (sRGB, 0..1)
float3 display_value(float3 c) {
    return pbr_display(c, light.display.y, light.display.x);
}
