// The GI's light at a quarter of the screen's resolution each way: per texel the surface at pixel
// (2, 2) of its 4 × 4 (kept with it: its normal and how far along the pixel's
// unnormalised ray it lies, 2026-12-22: gi_filter and scene_shade then test a texel's point against a
// surface with three products, no ray rebuilt); scene_shade reads it back by depth
// and normal. 2026-12-19 (the user, options 1 and 5 of the GI review): the surface cells' light
// there (lib/gi_cells.slang: the 4 cells round it, blended), times scene_ao (the darkening finer
// than the cells); or the check (ZSE_WORLD_GI_REFERENCE) or the night's sky light (ZSE_WORLD_NIGHT_AO).
#include "lib/halves.slang"
#include "lib/gi_common.slang"
[[vk::binding(19, 0)]] RWStructuredBuffer<uint4> gather_raw;
#define LAMP_AT 24
#include "lib/lamp_maps.slang"

// 2026-12-24 (the user: "add it to the GI"): the direct light of the room's fires past their own radius (what
// light_irradiance's window leaves out), as the mean radiance the gather holds; each fire's shadow from its shape
// map: no ray, a step a candle, softened by gi_filter. The mean strength: scene_shade breathes it with the bounce
float3 room_fires_direct(float3 x, float3 n) {
    float3 sum = 0.0;
    float now = 0.0, mean = 0.0;
    for (uint k = 0u; k < lights.count.x; k++) {
        if (((lights.glow_light.w >> k) & 1u) == 0u || lights.facing[k].w == 0.0) continue;
        float own = lights.power[k].r;
        now += own;
        if (lights.facing[k].w > 0.0) mean = own * lights.facing[k].w;
        float3 to = lights.at[k].xyz - x;
        float d2 = max(dot(to, to), 1e-4), c = dot(n, to);
        if (c <= 0.0) continue;
        float q = d2 / (lights.at[k].w * lights.at[k].w), window = q < 1.0 ? 1.0 - q * q : 0.0;
        if (window >= 0.999 || (lights.map[k].x != 0u && lamp_dark(k, x + n * 2e-3))) continue;
        sum += lights.power[k].rgb * ((1.0 - window * window) * c / (d2 * sqrt(d2)));
    }
    return now > 0.0 ? sum * (mean / now / 3.14159265) : 0.0;
}

// E3g: the light at P as it is, to check the cells against (ZSE_WORLD_GI_REFERENCE=<rays>): n rays from the
// surface, cosine-weighted, each shaded as the cells' rays are (gi_trace: sun, the cells' bounce,
// lights, sky); their mean is the cosine-weighted mean radiance, pbr_sh's form.
float3 gi_reference(float3 P, float3 N, uint n, uint2 px) {
    float3 T = normalize(cross(N, abs(N.y) < 0.9 ? float3(0, 1, 0) : float3(1, 0, 0)));
    float3 B = cross(N, T);
    uint seed = px.x * 1973u + px.y * 9277u + 26699u;
    float3 sum = 0.0;
    for (uint i = 0; i < n; i++) {
        seed = seed * 747796405u + 2891336453u;
        uint h = ((seed >> ((seed >> 28u) + 4u)) ^ seed) * 277803737u;
        float u1 = (float(i) + float(h & 0xffffu) / 65536.0) / float(n); // stratified
        float u2 = frac(float(i) * 0.61803399 + float(h >> 16) / 65536.0);
        float r = sqrt(u1), phi = 6.2831853 * u2;
        float3 d = normalize(T * (r * cos(phi)) + B * (r * sin(phi)) + N * sqrt(max(1.0 - u1, 0.0)));
        sum += gi_trace(P + N * 2e-3, d, 1e30).rgb;
    }
    return sum / float(n);
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    uint2 size = uint2(p.size_time.xy);
    uint2 low = (size + 3u) / 4u;
    if (any(id.xy >= low)) return;
    uint2 px = min(id.xy * 4u + 2u, size - 1u);
    float3 P, N; float t;
    uint4 out_ = 0u;
#ifdef MARK
    // 2026-12-19 (gi_gather_mark, run before gi_cells): the cell holding each texel made and marked
    // seen, so a surface coming into view has its rays this frame (it had none for a frame: its
    // bounce black, then 8 rays' light: the picture's light jumped as the eye turned)
    if (gi.ao.z <= 0.0 && gi.ao.w <= 0.5 && pixel_surface(px, P, N, t) && ((p.counts.z & 1024u) == 0u || in_room(P + N * 0.02))) {
        gc_mode = 2u;
        uint inst = seen_instance(vis[px.y * size.x + px.x].y);
        Cell_Frame f = gc_frame(inst, P, N);
        uint s = gc_find(gc_key(inst, f.face, f.level, f.slab, f.c, f.room), true, inst, f);
        if (s != NONE) gc_ask(s);
    }
    return;
#endif
    if (pixel_surface(px, P, N, t) && ((p.counts.z & 1024u) == 0u || in_room(P + N * 0.02))) { // (1024: the room alone, by night)
        float3 e;
        if (gi.ao.z > 0.0) e = gi_reference(P, N, uint(gi.ao.z), id.xy); // E3g: the check (ZSE_WORLD_GI_REFERENCE)
        else if (gi.ao.w > 0.5) e = pbr_sh(N, 0) * sky_open(P, N);    // E3j: the night's: the open sky's light, occluded
        else {
            gc_mode = 2u; // (the cells seen)
            e = gc_light_smooth(seen_instance(vis[px.y * size.x + px.x].y), P, N) * scene_ao(P, N);
            if ((p.counts.z & 1024u) != 0u) e += room_fires_direct(P, N); // (by night, the room alone)
        }
        e *= light.display.y; // 2026-12-19: stored in the frame's exposure (half floats: at night the physical values, ~1e-7, fell in the halves' coarsest steps, ~20% each: bands and dots)
        out_ = uint4(half_write(e.r) | (half_write(e.g) << 16), half_write(e.b), pack_normal(N), asuint(t / length(pixel_ray_raw(px))));
    }
    gather_raw[id.y * low.x + id.x] = out_; // (gi_filter smooths it into `gather`)
}
