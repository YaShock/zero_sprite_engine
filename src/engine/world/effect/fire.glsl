// Fire (shared library, E4, 2026-12-19; rebuilt the same day from published fire science, the first
// version in nme/shelved/fire_lab_f_2026-12-19): a wood fire's flames as a volume of glowing soot,
// ray-marched. GLSL, included by NME's shaders after `import glsl;`; fire.odin packs fire.json into Fire.
//
// Everything follows from the hearth's diameter D (m) and its flames' height L (m, measured), through
// the fire's heat release Q (kW):
//   flame height  L = 0.235 Q^0.4 - 1.02 D (Heskestad 1983), solved for Q: the height where flame is
//                 present half the time (50% intermittency, Zukoski et al. 1985)
//   presence      the share of time flame is at a point: Φ((1 - ζ) / σ), ζ = z/L + r/(D/2): 1/2 on a cone
//                 from the hearth's rim to L (Φ: the normal curve, as 1 / (1 + e^-1.702x)). σ (`spread`)
//                 is ours: its published curves not found
//   puffing       f = 1.5 D^-0.5 Hz (Cetegen & Ahmed 1993): rings of flame swell up the fire, `puff_spacing` D apart (ours)
//   rise          u = 1.93 Q^0.2 m/s, the plume's speed in the intermittent flame (McCaffrey 1979)
//   temperature   McCaffrey 1979's centreline: ΔT = 2.91 T_air in the continuous flame (z/Q^0.4 < 0.08
//                 m/kW^0.4), 0.227 T_air (z/Q^0.4)^-1 in the intermittent one (to 0.2), 0.0762 T_air (z/Q^0.4)^-5/3 above:
//                 a mean over time, the flame there only its presence P of it: the flame's own ΔT the
//                 mean's / P (the air between ~cold; ours), never above the continuous flame's
//   light         soot: emits κ_λ B_λ(T) a metre (Planck), κ_λ = κ (550 nm / λ)^1.39 (Hottel & Broughton
//                 1932), absorbs κ; seen through the CIE 1931 observer (Wyman, Sloan & Shirley 2013's
//                 fit): fire.odin's table by temperature. κ is fitted (fire.odin): the fire's light its
//                 measured intensity (`intensity_cd`, Medina-Alcaide et al. 2021's hearth)
//   at an instant which of those times it is: rising turbulence, eddies from `eddy` D down, each octave
//                 2^-1/3 weaker (Kolmogorov's k^-5/3), taken as a normal deviate g (its mean 1/2, its
//                 spread FIRE_TURB_SD, measured); flame where ζ + σ g < 1: there Φ((1 - ζ)/σ) of the time
#define FIRE_TABLE 24
#define FIRE_TURB_SD 0.109 // fire_turb's spread (40000 samples)

struct Fire {
    vec4 size;  // x L (m), y D/2 (m), z spread σ, w steps
    vec4 flow;  // x rise u (m/s), y puffing f (Hz), z puff amplitude (in ζ), w puff spacing (m)
    vec4 eddy;  // x 1 / the largest eddy (1/m), y their stretch up, z edge (in ζ), w soot κ (1/m)
    vec4 heat;  // x Q^0.4 (kW^0.4), y T_air (K), z the table's first temperature (K), w 1 / its step (1/K)
    vec4 glow[FIRE_TABLE]; // rgb: the radiance soot glows with at each table temperature (κ_λ/κ B_λ, engine units)
    vec4 scale; // x glow scale (1: the physics), yzw unused
};

float fire_hash(vec3 p) {
    p = fract(p * 0.3183099 + 0.1);
    p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float fire_noise(vec3 x) {
    vec3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(fire_hash(i), fire_hash(i + vec3(1, 0, 0)), f.x),
                   mix(fire_hash(i + vec3(0, 1, 0)), fire_hash(i + vec3(1, 1, 0)), f.x), f.y),
               mix(mix(fire_hash(i + vec3(0, 0, 1)), fire_hash(i + vec3(1, 0, 1)), f.x),
                   mix(fire_hash(i + vec3(0, 1, 1)), fire_hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

// The turbulence: 3 octaves, each half the size and 2^-1/3 as strong; 0..1, median ~1/2
float fire_turb(vec3 x) {
    float s = 0.0, a = 1.0, n = 0.0;
    for (int o = 0; o < 3; o++) {
        s += a * fire_noise(x);
        n += a;
        x = x * 2.03 + vec3(1.7, 9.2, 4.1);
        a *= 0.7937;
    }
    return s / n;
}

// The flame's temperature (K) at height z (m): McCaffrey 1979's centreline mean over the time flame
// is there (its presence on the axis)
float fire_temperature(Fire f, float z) {
    float zs = max(z, 1e-3) / f.heat.x;
    float d = zs < 0.08 ? 2.91 : zs < 0.2 ? 0.227 / zs : 0.0762 * pow(zs, -5.0 / 3.0);
    float pres = 1.0 / (1.0 + exp(1.702 * (z / f.size.x - 1.0) / f.size.z));
    return f.heat.y * (1.0 + min(d / max(pres, 1e-3), 2.91));
}

// ζ at p (local, the foot at 0) at time t: the mean flame's cone, the puffing's rings passing up
float fire_zeta(Fire f, vec3 p, float t, float seed) {
    float zeta = p.y / f.size.x + length(p.xz) / f.size.y;
    return zeta - f.flow.z * sin(6.2831853 * (f.flow.y * t - p.y / f.flow.w) + seed);
}

// Whether flame is at p now (zeta: fire_zeta's): soft 0..1 (the edge: antialiasing)
float fire_flame(Fire f, vec3 p, float t, float seed, float zeta) {
    vec3 q = vec3(p.x, (p.y - f.flow.x * t) / f.eddy.y, p.z) * f.eddy.x + seed * vec3(3.1, 0.0, 7.7);
    float g = (fire_turb(q) - 0.5) / FIRE_TURB_SD;
    return smoothstep(-f.eddy.z, f.eddy.z, 1.0 - zeta - f.size.z * g);
}

// What soot glows with at temperature T (rgb, engine radiance)
vec3 fire_glow(Fire f, float T) {
    float x = clamp((T - f.heat.z) * f.heat.w, 0.0, float(FIRE_TABLE - 1) - 0.001);
    int i = int(x);
    return mix(f.glow[i].rgb, f.glow[i + 1].rgb, x - float(i));
}

// The flames' reach: a cylinder round the foot (g over 3.5, under 0.02% of the time, outside it)
void fire_reach(Fire f, out float radius, out float height) {
    float m = 1.0 + 3.5 * f.size.z + f.flow.z;
    radius = f.size.y * m;
    height = f.size.x * m;
}

// The fire seen along ro + rd·x (local), x up to tmax: rgb its light (× scale.x), a what it lets through.
// Only the ray's stretch in the flames' reach is stepped (size.w steps)
vec4 fire_march(Fire f, vec3 ro, vec3 rd, float tmax, float t, float seed, float jitter) {
    float rad, hgt;
    fire_reach(f, rad, hgt);
    float a = dot(rd.xz, rd.xz), b = dot(ro.xz, rd.xz), c = dot(ro.xz, ro.xz) - rad * rad;
    float t0 = -1e9, t1 = 1e9;
    if (a > 1e-8) {
        float disc = b * b - a * c;
        if (disc <= 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
        float s = sqrt(disc);
        t0 = (-b - s) / a;
        t1 = (-b + s) / a;
    } else if (c > 0.0) return vec4(0.0, 0.0, 0.0, 1.0);
    if (abs(rd.y) > 1e-8) {
        float y0 = -ro.y / rd.y, y1 = (hgt - ro.y) / rd.y;
        t0 = max(t0, min(y0, y1));
        t1 = min(t1, max(y0, y1));
    } else if (ro.y < 0.0 || ro.y > hgt) return vec4(0.0, 0.0, 0.0, 1.0);
    t0 = max(t0, 0.0);
    t1 = min(t1, tmax);
    if (t1 <= t0) return vec4(0.0, 0.0, 0.0, 1.0);
    int n = int(f.size.w);
    float dt = (t1 - t0) / float(n);
    float x = t0 + dt * jitter;
    vec3 light = vec3(0.0);
    float T = 1.0;
    for (int i = 0; i < n; i++) {
        vec3 p = ro + rd * x;
        x += dt;
        float zeta = fire_zeta(f, p, t, seed);
        if (zeta - 1.0 > 3.5 * f.size.z) continue;
        float m = fire_flame(f, p, t, seed, zeta);
        if (m <= 0.0) continue;
        // a step of soot: lets through e^-κ m dt, glows with the rest (Kirchhoff)
        float alpha = 1.0 - exp(-f.eddy.w * m * dt);
        light += T * alpha * fire_glow(f, fire_temperature(f, p.y));
        T *= 1.0 - alpha;
    }
    return vec4(light * f.scale.x, T);
}
