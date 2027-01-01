// A fire's sparks (shared library, E4, 2026-12-22): bits of glowing char carried up by the hot air. No
// store and no step from frame to frame: where spark k is at time t follows from k and t alone, so the
// CPU does nothing and a frame drawn late or twice is right. Each of the n takes turns of `period` s, born
// at its own moment in each turn, or not (a share). A second lot waits for the pops (the user: "when an ember
// pops inside the flames, it releases a spark stream for a fraction of a second"). Measured on the user's clip nme/debug/fire/ref2 (sparks.json).
// GLSL, after `import glsl;`; sparks.odin packs sparks.json into Sparks.
#define SP_TABLE 16 // the glow table's temperatures

struct Sparks {
    vec4 birth; // x how many, y a turn (s), z the share of them born, w unused (these the calm ones)
    vec4 pop;   // x the most sparks of a pop, y a pop every (s), z how long it pours (s), w their speed (m/s, the median)
    vec4 start; // x radius (m) and y height (m) of the wood they leave, z the shortest and w the longest life (s)
    vec4 path;  // x speed up (m/s, the median), y how long that lasts (s), z the eddies' push (m), w their turns a second
    vec4 look;  // x size (m), y shutter (s: how long a bit's streak is), z the spread outwards (m a m up), w the hot air's own rise, left when the first push is gone (m/s)
    vec4 temp;  // x its temperature at the start (K), y at the end, z the table's first, w 1 / its step
    vec4 glow[SP_TABLE]; // rgb: what char glows with (engine radiance)
};

vec4 sp_hash(uint k, uint n) { // four even numbers 0..1 (PCG4D, Jarzynski & Olano 2020)
    uvec4 v = uvec4(k, n, k ^ 0x9e3779b9u, n + 0x7f4a7c15u) * 1664525u + 1013904223u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    v ^= v >> 16u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    return vec4(v >> 8u) / 16777216.0;
}

// Spark k's life now: its age and whole life (s), its own numbers a, b, its pop's (pop.w: 1 one of a pop's,
// else 0). false: not there
bool sp_alive(Sparks f, uint k, uint seed, float t, out float age, out float life, out vec4 a, out vec4 b, out vec4 pop) {
    uint calm = uint(f.birth.x);
    pop = vec4(0.0);
    if (k < calm) {
        float turn = t / f.birth.y + (float(k) + 0.5) / f.birth.x + 16.0;
        uint n = uint(turn);
        a = sp_hash(k + 1024u * seed, 2u * n);
        b = sp_hash(k + 1024u * seed, 2u * n + 1u);
        age = fract(turn) * f.birth.y;
        life = mix(f.start.z, f.start.w, a.w * a.w); // (most go out early)
        return b.w < f.birth.z && age < life;
    }
    // a pop a turn, at its own moment and of its own size (many small, few big), its sparks pouring out
    // over a fraction of a second, thickest at its start
    float turn = t / f.pop.y + 16.0 + 0.37 * float(seed);
    uint n = uint(turn), j = k - calm;
    vec4 h = sp_hash(n, 4099u + seed);
    a = sp_hash(k + 1024u * seed, 2u * n);
    b = sp_hash(k + 1024u * seed, 2u * n + 1u);
    pop = vec4(h.xyz, 1.0);
    life = mix(0.7, 1.0, a.w) * mix(f.start.z, f.start.w, b.w * b.w);
    age = fract(turn) * f.pop.y - h.w * max(f.pop.y - f.pop.z - f.start.w, 0.0) - f.pop.z * b.x * b.x;
    return float(j) < f.pop.x * mix(0.06, 1.0, pow(h.z, 1.5)) && age > 0.0 && age < life;
}

// Where it is at an age (m from the fire's foot)
vec3 sp_at(Sparks f, float age, vec4 a, vec4 b, vec4 pop) {
    // it leaves the wood anywhere; a pop's all from one place in it, as a sheaf leaning a little one way
    float turn = 6.2831853 * a.x, r = f.start.x * sqrt(a.y), lean = 6.2831853 * pop.x;
    vec2 side = vec2(cos(turn), sin(turn)), from = side * r;
    float v = f.path.x, carry = f.path.y;
    if (pop.w > 0.0) {
        from = 0.6 * f.start.x * sqrt(pop.y) * vec2(cos(lean), sin(lean)) + 0.25 * from;
        v = f.pop.w;
        carry *= 0.5; // (shot out, then the air has them)
    }
    v *= exp2(1.8 * (a.z - 0.5)); // (0.54 to 1.9 of the median)
    float shot = v * carry * (1.0 - exp(-age / carry)), up = shot + f.look.w * age;
    vec2 out_ = f.look.z * shot * (side * (pop.w > 0.0 ? 0.9 * sqrt(a.y) : 1.0) + 0.5 * pop.w * vec2(cos(lean), sin(lean)));
    vec3 p = vec3(from.x + out_.x, f.start.y * (pop.w > 0.0 ? 0.3 : b.x) + up, from.y + out_.y);
    // the eddies: slow turns with quicker ones on them, stronger the longer it is out of the wood
    float w = 6.2831853 * f.path.w * (0.6 + 0.8 * b.y), g = f.path.z * age / (age + 0.4);
    vec4 q = 6.2831853 * vec4(b.z, fract(7.13 * b.z), fract(3.71 * b.y), fract(5.37 * a.w));
    p.x += g * (sin(w * age + q.x) + 0.45 * sin(2.3 * w * age + q.z));
    p.z += g * (sin(0.83 * w * age + q.y) + 0.45 * sin(2.1 * w * age + q.w));
    p.y += 0.5 * g * (sin(1.21 * w * age + q.z) - sin(q.z));
    return p;
}

// What it glows with: char burning in the wind stays hot, then goes out
vec3 sp_glow(Sparks f, float age, float life, vec4 b) {
    float u = age / life, T = mix(f.temp.x, f.temp.y, u * u) + 80.0 * (b.x - 0.5);
    float x = clamp((T - f.temp.z) * f.temp.w, 0.0, float(SP_TABLE - 1) - 0.001);
    int i = int(x);
    return mix(f.glow[i].rgb, f.glow[i + 1].rgb, x - float(i));
}
