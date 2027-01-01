// The campfire (shared library, E4; v2 2026-12-20, the user: "reshape the flames to the picture ...
// lighter streaks which would be affected by AgX bleaching and darker streaks ... yellowish/orangish",
// the real campfire of nme/debug/fire/ref, measured there: one flame body widest at about a third of
// its height, thin rising streaks, its tips torn off as it rises, ~1.9 Hz puffing (a pool fire's 1.5/sqrt(D), D ~0.6 m; 2.6 Hz looked too fast, 2026-12-20), its small shapes new
// every ~80 ms). v1 (seven tongues round a middle one, a heat ramp's colours):
// nme/shelved/campfire_v1_2026-12-20.
//   The body: a round envelope round the axis, its radius by height (campfire.odin), carved by a
// rising 3-octave noise whose say grows with height (the tips break off into rising shreds); the
// envelope's height breathes (cf_flicker, the light follows it).
//   Its glow: soot at a temperature (fire.odin's fire_soot_glow: Planck × (550/λ)^1.39, the CIE
// observer; a table here): the streaks, a second, finer and taller noise's ridges, hotter, so brighter
// AND yellower; the body between them cooler, so dim and orange; it all cools towards the top. The
// brightness between them is physics (soot 1200 → 1420 K: ~5 stops), so the eye's AgX bleaches the
// streaks and keeps the rest coloured.
//   Marched as v1: a cylinder round the envelope (tight: fewer wasted steps, finer near the edge), 20
// steps, blue-noise jitter; the noise skipped where even its most cannot make fire.
// GLSL, after `import glsl;`; campfire.odin packs campfire.json into Campfire.
#define CF_TABLE 16 // the glow table's temperatures (temp.z to temp.z + 15 / temp.w)

struct Campfire {
    vec4 shape;   // x height (m), y radius (m, the widest), z foot (the radius at the foot, a share), w taper
    vec4 noise;   // x scale (1/m), y tall (vertical squash), z sway (m), w rise (m/s)
    vec4 carve;   // x amp at the foot, y amp at the top, z cut, w churn (noise cells a second, at any scale: a shape's life ~1/w s; 2026-12-20, was m/s:
                  //  the finer layers scrambled in a few ms, read as a low frame rate)
    vec4 body;    // x widest at (a share of the height), y dense (1/m), z edge, w opacity
    vec4 streak;  // x scale (1/m), y tall, z rise (× noise.w), w sharp
    vec4 heat;    // x the body's heat, y cool (with height), z heat noise, w the streaks' heat
    vec4 flicker; // x amp, y Hz, z second amp, w second Hz
    vec4 temp;    // x T at heat 0 (K), y T at heat 1, z the table's first T, w 1 / its step
    vec4 core;    // the hot zone (2026-12-20): x its top (a share of the height), y its soft edge, z depth (a power: deeper inside hotter), w the outer flames' heat
    vec4 spot;    // its hot spots: x scale (1/m), y tall, z threshold (0..1: higher, fewer), w churn (noise cells a second: how fast they come and go)
    vec4 scale;   // x the glow's scale (the measure's), y steps, z depth (the noise's frequency along the view, a share), w unused
    vec4 glow[CF_TABLE]; // rgb: soot's glow at the table's temperatures (the brightest 1)
};

float cf_hash(vec3 p) {
    p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float cf_noise(vec3 x) {
    vec3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(cf_hash(i), cf_hash(i + vec3(1, 0, 0)), f.x),
                   mix(cf_hash(i + vec3(0, 1, 0)), cf_hash(i + vec3(1, 1, 0)), f.x), f.y),
               mix(mix(cf_hash(i + vec3(0, 0, 1)), cf_hash(i + vec3(1, 0, 1)), f.x),
                   mix(cf_hash(i + vec3(0, 1, 1)), cf_hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

// 3 octaves, 0..1
float cf_fbm(vec3 x) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 3; i++) {
        s += a * cf_noise(x);
        x = x * 2.03 + vec3(1.7, 9.2, 3.3);
        a *= 0.5;
    }
    return s / 0.875;
}

// The flames' breathing (a share of their height, about 0) at time t (campfire.odin's copy)
float cf_flicker(float t, float seed, vec4 fl) {
    float a = 0.6 * sin(6.2831853 * fl.y * t + seed) + 0.4 * sin(6.2831853 * fl.y * 1.618 * t + 2.0 * seed + 1.3);
    float b = 0.6 * sin(6.2831853 * fl.w * t + 3.1 * seed) + 0.4 * sin(6.2831853 * fl.w * 1.37 * t + seed + 0.7);
    return fl.x * a + fl.z * b;
}

// The envelope's radius at y (a share of the height): the foot's, widening to the widest at body.x,
// then narrowing to 0 at the top
float cf_radius(Campfire f, float y) {
    if (y < 0.0 || y >= 1.0) return 0.0;
    float w = f.body.x;
    if (y < w) return f.shape.y * mix(f.shape.z, 1.0, smoothstep(0.0, w, y));
    return f.shape.y * pow((1.0 - y) / (1.0 - w), f.shape.w);
}

// What soot glows with at temperature T (rgb, before the measure's scale)
vec3 cf_glow(Campfire f, float T) {
    float x = clamp((T - f.temp.z) * f.temp.w, 0.0, float(CF_TABLE - 1) - 0.001);
    int i = int(x);
    return mix(f.glow[i].rgb, f.glow[i + 1].rgb, x - float(i));
}

// The flames' reach: a cylinder round the foot
void cf_reach(Campfire f, out float radius, out float height) {
    // (fire only where 1 - r/w + amp/2 - cut > 0: r < w (1 + amp/2 - cut); w at most shape.y, the
    // amp there that at the widest)
    radius = f.shape.y * max(1.0 + 0.5 * mix(f.carve.x, f.carve.y, f.body.x) - f.carve.z, 1.0) + f.noise.z;
    height = f.shape.x * (1.0 + f.flicker.x + f.flicker.z) * 1.15 + f.noise.z;
}

// The fire seen along ro + rd·x (local), x up to tmax: rgb its light (× scale.x), a what it lets through
vec4 cf_march(Campfire f, vec3 ro, vec3 rd, float tmax, float t, float seed, float jitter) {
    float rad, hgt;
    cf_reach(f, rad, hgt);
    float a = dot(rd.xz, rd.xz), b = dot(ro.xz, rd.xz), c = dot(ro.xz, ro.xz) - rad * rad;
    float t0 = -1e9, t1 = 1e9;
    if (a > 1e-8) {
        float disc = b * b - a * c;
        if (disc <= 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
        float s = sqrt(disc);
        t0 = (-b - s) / a;
        t1 = (-b + s) / a;
    } else if (c > 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
    float lo_y = -0.05 * f.shape.x;
    if (abs(rd.y) > 1e-8) {
        float y0 = (lo_y - ro.y) / rd.y, y1 = (hgt - ro.y) / rd.y;
        t0 = max(t0, min(y0, y1));
        t1 = min(t1, max(y0, y1));
    } else if (ro.y < lo_y || ro.y > hgt) return vec4(0.0, 0.0, 0.0, 1.0);
    t0 = max(t0, 0.0);
    t1 = min(t1, tmax);
    if (t1 <= t0) return vec4(0.0, 0.0, 0.0, 1.0);
    float H = f.shape.x * (1.0 + cf_flicker(t, seed, f.flicker));
    int n = int(f.scale.y);
    float dt = (t1 - t0) / float(n);
    float x = t0 + dt * jitter;
    vec3 light = vec3(0.0);
    float T = 1.0;
    // the sway: the upper flames pushed about by a few slow waves
    vec2 sway = f.noise.z * vec2(sin(1.3 * t + seed) + 0.5 * sin(3.1 * t + 2.0 * seed), cos(1.1 * t + 3.0 * seed) + 0.5 * sin(2.7 * t + seed));
    vec3 off = vec3(1.7, 0.0, 3.1) * seed;
    // the noise's frame: across the view (u), up, and along the view (v) at scale.z of its frequency:
    // a ray meets slow change along it, so 20-odd steps draw sharp tongues and streaks without the
    // speckle a fine 3D noise sampled that coarsely gives (v1's edges); seen from anywhere the same kind
    vec2 fw = length(rd.xz) > 1e-4 ? normalize(rd.xz) : vec2(0.0, 1.0);
    vec2 sd = vec2(-fw.y, fw.x);
    for (int i = 0; i < n; i++) {
        vec3 p = ro + rd * x;
        x += dt;
        float y = p.y / H;
        float up = clamp(y, 0.0, 1.0);
        float amp = mix(f.carve.x, f.carve.y, up);
        // the envelope (the tips may rise a little above it: the noise's shreds)
        float r = length(p.xz - sway * up * up);
        float w = cf_radius(f, min(y, 0.999));
        float s = w > 0.0 ? 1.0 - r / w : -r / max(f.shape.y * 0.2, 1e-3);
        if (y > 1.0) s -= 4.0 * (y - 1.0);
        // (the noise adds at most amp/2: skip it where even that makes no fire)
        if (s + 0.5 * amp - f.carve.z <= 0.0) continue;
        // the rising noise, changing as it rises (churn: its third axis slid with time)
        vec2 uv = vec2(dot(p.xz, sd), dot(p.xz, fw) * f.scale.z);
        vec3 q = f.noise.x * vec3(uv.x, (p.y - f.noise.w * t) * f.noise.y, uv.y) + vec3(0.0, 0.0, f.carve.w * t) + off;
        float nz = cf_fbm(q);
        float d = s + amp * (nz - 0.5) - f.carve.z;
        if (d <= 0.0) continue;
        // the streaks: a finer, taller noise's ridges, rising faster
        vec3 qs = f.streak.x * vec3(uv.x + 0.35 * (nz - 0.5) / f.noise.x * 2.0, (p.y - f.streak.z * f.noise.w * t) * f.streak.y, uv.y) - vec3(0.0, 0.0, f.carve.w * t) + off.zyx; // (bent with the body's noise: they lick, not stand)
        // the regions (2026-12-20, the user: "parts which clip to white naturally and cooler regions
        // around them which stay orange"): a hot core deep inside the lower middle, its edge bent by
        // the noise, the streaks hottest in it; the outer flames and the tips cooler
        // (2026-12-20, the user: "not one, but many and they swirl and change places and disappear
        // and reappear within different flame tongues"; the clip: ~20 a frame, 1.5-5 cm, in the lower
        // half, a quarter of them left 40 ms on): small hot spots, a fast-churning noise's peaks, inside
        // the tongues of the lower flames
        float zone = smoothstep(0.0, 0.06, up) * (1.0 - smoothstep(f.core.x - f.core.y, f.core.x, up));
        float k = 0.0;
        if (zone > 0.0) {
            vec3 qh = f.spot.x * vec3(uv.x + 0.35 * (nz - 0.5) / f.noise.x * 2.0, (p.y - 1.3 * f.noise.w * t) * f.spot.y, uv.y) + vec3(0.0, 0.0, f.spot.w * t) + off.yzx;
            k = zone * pow(clamp(s + 0.6 * (nz - 0.5), 0.0, 1.0), f.core.z) * smoothstep(f.spot.z, f.spot.z + 0.25, cf_noise(qh));
        }
        float st = pow(1.0 - abs(2.0 * cf_noise(qs) - 1.0), f.streak.w);
        k *= 0.25 + 0.75 * st; // split along the streaks: slivers in the tongues, as the clip's
        float heat = clamp(f.core.w + f.heat.x * k - f.heat.y * up + f.heat.z * (nz - 0.5) + f.heat.w * st * (0.6 + 0.4 * k), 0.0, 1.0);
        float alpha = 1.0 - exp(-f.body.y * d * dt);
        float edge = smoothstep(0.0, f.body.z, d); // (its thin edge fades in: no hard outline)
        // (Kirchhoff: soot absorbs as it glows, so thick hot fire reads solid, a thin edge clear;
        // body.w: that absorption's share, 1 the physics)
        light += T * alpha * edge * cf_glow(f, mix(f.temp.x, f.temp.y, heat));
        T *= 1.0 - f.body.w * alpha * edge;
        if (T < 0.01) break;
    }
    return vec4(light * f.scale.x, T);
}
