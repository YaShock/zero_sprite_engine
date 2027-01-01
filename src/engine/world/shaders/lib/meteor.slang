// Where the shooting stars are (lib/light.slang's meteors draws them; upscale_prepare tells them from the stars).
#ifndef METEOR_SLANG
#define METEOR_SLANG
uint star_hash(uint x) {
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return x;
}

#define METEOR_SLOT 6.0
#define METEOR_SHARE 0.5
#define METEOR_HOLD 0.0167 // (÷3 with the length x3: the line as bright as before)
float meteor_u(uint h) { return float(h & 0xffffu) / 65536.0; }
float meteor_v(uint h) { return float(h >> 16) / 65536.0; }
struct Meteor {
    float x;             // 0..1 the head's flight, then its path's afterglow
    float dur, L;        // the flight's time (s), the path's length (radians)
    float across, along; // d off the path (radians), 0..1 along it
    uint h4;
};
// Whether d is within 4 sigma (radians) of a path now to be seen
bool meteor_at(float3 d, float sigma, float time, out Meteor m) {
    m = {};
    if (d.y <= 0.0) return false;
    float slot = floor(time / METEOR_SLOT);
    uint h = star_hash(uint(int(slot) + 0x40000) * 0x9e3779b9u + 0x5bd1e995u);
    if (meteor_u(h) > METEOR_SHARE) return false;
    uint h2 = star_hash(h), h3 = star_hash(h2);
    m.h4 = star_hash(h3);
    m.dur = 0.15 + 0.3 * meteor_v(h); // (2026-12-20, the user: "slow"; was 0.25-0.75 s)
    float t0 = slot * METEOR_SLOT + (METEOR_SLOT - 1.5) * meteor_u(h2);
    m.x = (time - t0) / m.dur;
    if (m.x <= 0.0 || m.x >= 1.35) return false;
    float az = 6.2831853 * meteor_v(h2), el = radians(25.0 + 50.0 * meteor_u(h3));
    float3 a = float3(cos(el) * cos(az), sin(el), cos(el) * sin(az)); // where it starts
    float3 e1 = normalize(cross(float3(0.0, 1.0, 0.0), a)), e2 = cross(a, e1); // across the sky, and up it
    float ang = 6.2831853 * meteor_v(h3);
    float3 dir = normalize(e1 * cos(ang) - e2 * (0.25 + 0.75 * abs(sin(ang)))); // level to straight down
    m.across = dot(d, cross(a, dir)); // (its circle's pole)
    if (abs(m.across) > 4.0 * sigma) return false;
    m.L = radians(18.0 + 42.0 * meteor_u(m.h4)); // 2026-12-20: x3 (the user, vs the reference photo; was 6-20, then x5)
    m.along = atan2(dot(d, dir), dot(d, a)) / m.L;
    return m.along >= 0.0 && m.along <= min(m.x, 1.0) + sigma / m.L;
}
#endif
