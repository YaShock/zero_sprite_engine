// A campfire's smoke (shared library, 2026-12-29): its flames' own torn tips, further up: the same rising, churning noise (campfire.glsl's cf_noise)
// carves the same kind of round body into shreds, here a widening stream; grey, and lit from outside. No store and no step from frame to frame: all of it from the height
// and the time alone. Its eddies are as large as it is wide there: small ones by the fire, ever larger ones further up, all rising at its own speed.
// GLSL, after campfire.glsl; smoke.odin packs smoke.json into Smoke.
struct Smoke {
    vec4 form;   // x where it starts (m over the fire's foot), y its radius there, z how much wider a m up, w its height (m)
    vec4 path;   // xy its lean at the top (m aside a m up, in x and z), z how far it wanders (m aside a m up), w how fast it climbs (m/s)
    vec4 look;   // x optical depth through its middle at the start, y the power it thins with, z the noise's say (campfire.json's amp), w its cut
    vec4 albedo; // w: churn (as campfire.json's: how fast an eddy becomes another)
};
#define SMOKE_WIDE 1.6 // of its radius: half of what is drawn (its eddies push it aside)
float smoke_radius(Smoke s, float h) { return s.form.y + s.form.z * h; } // h: m over its start
vec3 smoke_axis(Smoke s, float h, float t, float own) {
    float up = h - s.path.w * t;
    vec2 to = vec2(0.0);
    for (int k = 0; k < 2; k++) {
        float len = k == 0 ? 85.0 : 28.0, much = k == 0 ? 1.0 : 0.4;
        to += much * (vec2(cf_noise(vec3(up / len, 3.7 + 9.0 * own, 0.03 * t)), cf_noise(vec3(up / len, 41.3 + 9.0 * own, 0.03 * t))) - 0.5);
    }
    vec2 off = h * (s.path.xy * sqrt(h / s.form.w) + 2.0 * s.path.z * to * smoothstep(0.0, 20.0, h));
    return vec3(off.x, h, off.y);
}
// How deep it is at x (across it, in its radius) and h m over its start; px: m a pixel (eddies smaller than that are not drawn)
float smoke_depth(Smoke s, float x, float h, float t, float own, float px) {
    float r = smoke_radius(s, h), up = h - s.path.w * t, u = h / s.form.w, size = log2(1.1 * r), first = floor(size) - 2.0, n = 0.0, all = 0.0;
    for (int k = 0; k < 4; k++) {
        float z = first + float(k) - size, len = exp2(first + float(k)); // z: -3 to 1: each comes in and goes as the stream widens
        float w = exp2(0.7 * z) * smoothstep(-3.0, -2.0, z) * (1.0 - smoothstep(0.0, 1.0, z));
        all += w * w;
        w *= smoothstep(1.5, 3.5, len / px);
        if (w > 0.0) n += w * (cf_noise(vec3(x * r / len + 17.0 * own, 0.6 * up / len, 7.3 * (first + float(k)) + s.albedo.w * t / len)) - 0.5);
    }
    float in_ = max(1.0 - x * x / (SMOKE_WIDE * SMOKE_WIDE), 0.0), d = 1.0 - x * x + s.look.z * in_ * n / sqrt(all) - s.look.w - 0.5 * u * u; // (nothing at the edge of what is drawn)
    d = min(max(d, 0.0), 1.3) * in_;
    return s.look.x * pow(s.form.y / r, s.look.y) * d * smoothstep(0.0, 1.2, h) * (1.0 - smoothstep(0.3, 0.95, u));
}
