// S0d: shades the visibility buffer with the shading model shared with ZSE (lib/light.slang:
// ../shared/shade), the sun and the open sky (no occlusion or bounced light yet). The sun's
// shadow comes from scene_shadow, run before it: how much of the sun is hidden, 0..255, in the
// top byte of the pixel's material (vis.z; S2b, for soft shadows; before, the sign bit of vis.x).
// S2c (GI, scene_shade_gi.slang): the diffuse ambient light is the probes' (gi_gather, a quarter
// of the resolution each way), read back from the texels on the pixel's own surface.
// S3: the ground's material may have a procedural surface (../shared/surface/setts.glsl, its
// parameters in ground_surface; p.counts.z & 32): per pixel its albedo, roughness and bump.
#include "lib/halves.slang"
#define NO_TOP
#include "lib/scene.slang"

struct Push {
    float4 size_time;
    float4 eye;
    float4 forward;
    float4 right;
    float4 up;
    float4 sun;
    uint4 counts;     // instances, ground material, flags (8, 16: NME_STATS views), atlas layers
    float4 ground;    // half size x, z, voxel
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> frame_image; // E3i: linear light times the exposure (the eye passes show it)
[[vk::binding(1, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(2, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(3, 0)]] ConstantBuffer<Light> light;
#ifdef GI
[[vk::binding(4, 0)]] Buffer<uint4> gather; // (texels, 2026-12-22: read through the texture cache) // GI: gi_gather's texels (light as halves, packed normal, place along its ray; 0: none)
#endif
[[vk::binding(5, 0)]] StructuredBuffer<float4> planes; // named by lib/scene.slang's shape_dist, unused here
struct Ground_Surface {
    Setts setts;
    float4 base; // the stones' albedo (linear), 1
    float4 paved; // on a land: a square of it: its middle, half its side (m), its material
};
[[vk::binding(6, 0)]] ConstantBuffer<Ground_Surface> ground_surface;
#include "lib/lights.slang"
[[vk::binding(7, 0)]] ConstantBuffer<Lights> lights; // E3: point and spot lights
[[vk::binding(8, 0)]] StructuredBuffer<uint> light_mask; // E3: the lights each pixel sees (scene_lights)
[[vk::binding(9, 0)]] StructuredBuffer<float4> sky_map; // E3f: the air's sky (lib/light.slang)
// 2026-12-15: the eye's map, written here as the light is (no second read of the frame: a pass of
// its own had cost 0.18 ms at 1440p): each 8 x 8 block's log10 mean luminance (cd/m²; eye_apply's
// colours: the light on that patch of the retina, smooth over a texture)
[[vk::binding(10, 0)]] RWStructuredBuffer<float> eye_map;
[[vk::binding(12, 0)]] StructuredBuffer<uint4> faces; // 2026-12-20: the face surfaces (houses' looks), scene_faces'
[[vk::binding(11, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> fire_image; // E4: fire_march's (p.counts.z & 64): the fires' light × 1024, what they let through
#include "../../shared/effect/fog.glsl"
[[vk::binding(13, 0)]] ConstantBuffer<Fog> fog; // 2026-12-22: haze and mist (world/fog.odin; p.counts.z & 128)
#include "lib/light_map.slang"
#include "lib/upscale.slang"
[[vk::binding(16, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_a; // E5: what each pixel shows, for the upscaler (lib/upscale.slang)
[[vk::binding(17, 0)]] [[vk::image_format("rg32ui")]] RWTexture2D<uint2> note_b;
[[vk::binding(15, 0)]] Sampler3D<float> light_map; // how far each light's light gets every way (fog_lights.slang)
[[vk::binding(14, 0)]] Sampler3D<float4> fog_volume; // the air near the eye (fog_grid.slang, fog_smooth.slang)

#ifdef LAND
#include "lib/land_block.slang"
[[vk::binding(18, 0)]] ConstantBuffer<Land_Block> land;
#ifdef FOREST
#define FOREST_AT 25
[[vk::binding(26, 0)]] StructuredBuffer<float4> means; // the meadow's mean light (lib/meadow_field.slang)
#include "forest/forest.slang"
#endif
[[vk::binding(19, 0)]] Sampler2D<float2> dusk; // the shaded air (scene_land_air)
#include "lib/land_air.slang"
// The shaded part of the air on the way to what pixel px sees, far_ off: from the four looks round it, those that went about as far
float dusk_seen(uint2 px, uint2 size, float far_, bool sky) {
    float b = float(dusk_block(size));
    float2 at = (float2(px) + 0.5) / b - 0.5;
    int2 c = int2(floor(at)), last = int2((float2(size) - 1.0) / b);
    float2 f = at - float2(c);
    float sum = 0.0, all_ = 0.0, own = log2(sky ? 1e6 : far_);
    [unroll] for (int k = 0; k < 4; k++) {
        float2 e = dusk.Load(int3(clamp(c + int2(k & 1, k >> 1), int2(0, 0), last), 0));
        float off = own - log2(e.y >= 65000.0 ? 1e6 : e.y);
        float w = (((k & 1) != 0 ? f.x : 1.0 - f.x) * ((k >> 1) != 0 ? f.y : 1.0 - f.y) + 1e-3) / (0.02 + off * off);
        sum += w * e.x; all_ += w;
    }
    return sum / all_;
}
#endif

// The glow of lights in the mist along t metres of the ray from the eye, the fires' part on its own: each
// light's 1 / d² taken by its angle (dt / d² = da / h, h how near the ray passes), 3 steps within its reach.
// Its shadows (2026-12-22, the user): the light's map read at the 4 ends of the steps along the ray, a stretch between two
// lit as far as the wall's distance and the ray's cross between them
float light_past(uint i, float3 x) { // how far past x (from the light) its light gets that way (m, within 1; below 0: x in shadow)
    if (lights.map[i].z != 0u) return 1.0; // (it casts no shadows)
    float2 o = light_map_at(x) * 0.5 + 0.5;
    float far_ = light_map.SampleLevel(float3((o * float(LIGHT_MAP_N - 1u) + 0.5) / float(LIGHT_MAP_N), (float(lights.map[i].w) + 0.5) / float(MAX_LIGHTS)), 0.0);
    return clamp(far_ + 0.05 - length(x), -1.0, 1.0);
}
float3 fog_glow(float3 eye, float3 d, float t, inout float3 fire) {
    float3 all = 0.0;
    for (uint i = 0u; i < min(lights.count.x, MAX_LIGHTS); i++) {
        float3 a = lights.at[i].xyz - eye;
        float b = dot(a, d), h2 = dot(a, a) - b * b, far2 = lights.at[i].w * lights.at[i].w - h2;
        if (far2 <= 0.0) continue;
        float reach = sqrt(far2), t0 = max(b - reach, 0.0), t1 = min(b + reach, t);
        if (t1 <= t0) continue;
        bool ball = lights.power[i].w < 0.0 && lights.axis[i].w == 0.0; // a point light (its size² softens it)
        float h = sqrt(max(h2 + (ball ? lights.axis[i].x : 0.0), 1e-4)), a0 = atan((t0 - b) / h), da = (atan((t1 - b) / h) - a0) / 3.0;
        float loss = fog.haze.w * exp(-max(lights.at[i].y, 0.0) * fog.mist.y); // what the mist takes of it on the way
        float shape = 0.0; // (cos to the light: -sin of the angle; its distance: h / cos)
        float past = light_past(i, d * t0 - a);
        for (int j = 0; j < 3; j++) {
            float next = light_past(i, d * clamp(b + h * tan(a0 + float(j + 1) * da), t0, t1) - a);
            float seen = (max(past, 0.0) + max(next, 0.0)) / max(abs(past) + abs(next), 1e-4);
            past = next;
            if (seen <= 0.0) continue;
            float si, co;
            sincos(a0 + (float(j) + 0.5) * da, si, co);
            float q = min(h * h / (co * co * lights.at[i].w * lights.at[i].w), 1.0), window = 1.0 - q * q;
            shape += seen * window * window * fog_phase(fog.mist_key.w, fog.mist_sky.w, -si) * exp(-loss * h / co);
        }
        // the mist, and what comes through it, where the ray passes nearest
        float s = clamp(b, t0, t1), dist;
        float3 sum = lights.power[i].rgb, L;
        if (!ball) { // a lamp's cone, a window's facing: as there
            sum = light_irradiance(i, eye + d * s, L, dist);
            sum *= dist * dist;
        }
        sum *= shape * fog.grid.w * da / h * fog.mist.x * exp(-max(eye.y + d.y * s, 0.0) * fog.mist.y) * fog_through(fog, eye.y, d.y, s);
        all += sum;
        if (((lights.count.y >> i) & 1u) != 0u) fire += sum;
    }
    return all;
}
groupshared float eye_parts[64];
static const float SHADE_RADIANCE_CD = 31830.989; // lib/eye.slang's RADIANCE_CD (cd/m² a W/m²/sr)

#include "lib/light.slang"
#ifdef FOREST
#include "lib/meadow_light.slang"
#include "lib/meadow_map.slang"
#include "lib/meadow_field.slang"
#endif
#include "../../shared/surface/setts.glsl"
#include "../../shared/surface/surface.glsl"
#include "../../shared/surface/solid.glsl" // 2026-12-20: the solid surfaces (the campfire's wood and stones)
#include "../../shared/surface/char.glsl"
#include "../../shared/surface/rock.glsl"
#include "../../shared/surface/portal.glsl"
#ifdef LAND
#include "../../shared/surface/land.glsl"
[[vk::binding(20, 0)]] Sampler2D<float> heights;
[[vk::binding(21, 0)]] ConstantBuffer<Land_Surface> land_look;
[[vk::binding(22, 0)]] Sampler2D<float4> land_sky;
[[vk::binding(23, 0)]] Sampler2D<float2> land_shades;
[[vk::binding(24, 0)]] Sampler3D<float4> mist_air; // scene_land_mist's
#define LAND_SKY
#define LAND_SHADES
#include "lib/land.slang"
#define MIST_DEPTH
#include "lib/land_mist.slang"
// What the land adds to the open sky's light (pbr_sh) on a surface facing n, and takes from it (src/land/sky.odin). The sky's own ground
// below the horizon, grey and in the open, gives way to the land's: albedo, under this much of the sun (open)
float3 land_ambient(float3 n, bool ground, float2 lie, float3 albedo, float open) {
    float3 up = pbr_sh(float3(0, 1, 0), 0), sun = light.sun_light.rgb * 0.31830989;
    float flat_sun = max(light.sun.y, 0.0), hidden = lie.x, hid = hidden;
    if (!ground) { // an upright wall loses more to low hills all round than level ground does: as if they stood equally high
        float s = saturate(hidden), h = asin(sqrt(s));
        hid = lerp((h + sqrt(s * (1.0 - s))) * 0.31830989, hidden, saturate(n.y));
    }
    float3 of_hills = hid * (albedo * (up * (1.0 - hidden) + sun * (lie.y / max(hidden, 1e-4))) - up);
    float below = 0.5 - 0.5 * n.y;
    return of_hills + below * (albedo * (up * (1.0 - hidden) + sun * (flat_sun * open)) - land.flat_ * (up + sun * flat_sun));
}
#endif
#include "lib/glass_note.slang"

// E3: the point and spot lights the pixel sees (scene_lights' bits), on the surface at x
// ng: the flat surface's normal (2026-12-20: a bumped n (n) gets no light from behind the surface itself)
float3 lights_direct(uint mask, float3 x, float3 n, float3 ng, float3 v, float3 albedo, float roughness, float metallic, float specular, out float3 fire) {
    float3 c = 0.0;
    fire = 0.0; // the fires' lights' part (lights.count.y; 2026-12-20: eye_apply leaves W&M off it)
    while (mask != 0u) {
        uint k = firstbitlow(mask);
        mask &= mask - 1u;
        float3 L; float dist;
        float3 e = light_irradiance(k, x, L, dist) * smoothstep(0.0, 0.05, dot(ng, L));
        if ((p.counts.z & 128u) != 0u) e *= exp(-fog_depth(float2(fog.haze.w, fog.mist.y), x.y, L.y, dist)); // what the mist takes on the way (2026-12-22)
        float3 cl = pbr_direct(n, v, L, e, 1.0, albedo, roughness, metallic, specular);
        c += cl;
        if (((lights.count.y >> k) & 1u) != 0u) fire += cl;
    }
    return c;
}

#ifdef GI
// gi_gather's texel c, if it lies on the surface through P with normal n (its normal within ~25°,
// its point within 5 cm of the plane, or 2% of the distance): its light
// a, plane: a texel's place along its pixel's ray (w) times (a.x + a.y px.x + a.z px.y) is its point
// along n from the eye, plane the surface's (2026-12-22: had rebuilt the texel's ray)
bool gi_texel(int2 c, uint2 low, float3 a, float plane, float3 n, float tol, out float3 e) {
    e = 0.0;
    if (any(c < 0) || any(c >= int2(low))) return false;
    uint4 v = gather[uint(c.y) * low.x + uint(c.x)];
    if (v.w == 0u) return false;
    float2 px = float2(min(uint2(c) * 4u + 2u, uint2(p.size_time.xy) - 1u));
    e = float3(half_read(v.x), half_read(v.x >> 16), half_read(v.y)) / light.display.y; // (gi_gather stores it in the frame's exposure)
    if (abs(asfloat(v.w) * (a.x + a.y * px.x + a.z * px.y) - plane) > tol || dot(unpack_normal(v.z), n) < 0.9) return false;
    return true;
}

// The probes' light at pixel px (the point `to` from the eye, normal n): gi_gather's four texels round it (texel i's
// sample is pixel 4i + 2), bilinear, those on the pixel's own surface only; with none such, the
// nearest of the 12 round them on it; with none, the open sky's light
static bool g_in_room = false; // E6 step 4: the pixel is in the room with an open door
float3 gi_read(uint2 px, float3 to, float3 n, float dist) {
    float plane = dot(to, n);
    float3 a = float3(dot(p.forward.xyz, n) * p.forward.w, dot(p.right.xyz, n) * 2.0 / p.size_time.y, -dot(p.up.xyz, n) * 2.0 / p.size_time.y);
    a.x += a.y * (0.5 - 0.5 * p.size_time.x) + a.z * (0.5 - 0.5 * p.size_time.y);
    uint2 low = (uint2(p.size_time.xy) + 3u) / 4u;
    float2 g = (float2(px) - 2.0) / 4.0;
    int2 b = int2(floor(g));
    float2 f = g - float2(b);
    float tol = max(0.05, 0.02 * dist);
    float3 sum = 0.0, e;
    float wsum = 0.0;
    if ((p.counts.z & 768u) != 0u) { // 2026-12-24 (the GI rework's step 3): with the upscaler one of the four, each as often as its
        // weight: the frame's part of a pixel (upscale_begin's Halton points) turned by each pixel's own noise (Jimenez's
        // interleaved gradient noise); the upscaler's frames bring the four together
        float2 r = 0.5 * float2(p.right.w * p.size_time.x, p.up.w * p.size_time.y) + 0.5;
        r = frac(r + float2(frac(52.9829189 * frac(dot(float2(px), float2(0.06711056, 0.00583715)))),
            frac(52.9829189 * frac(dot(float2(px) + float2(47.0, 17.0), float2(0.00583715, 0.06711056))))));
        uint first = (r.x < f.x ? 1u : 0u) | (r.y < f.y ? 2u : 0u);
        // that one, else the first of the others on the pixel's surface; none: a thin edge, the dimmest of them (2026-12-25: the maze's
        // narrow faces miss often, and the reads below, 20 more, had cost 0.3 ms)
        float3 least = 1e30;
        for (uint k = 0u; k < 4u; k++) {
            uint o = first ^ k;
            if (gi_texel(b + int2(o & 1u, o >> 1), low, a, plane, n, tol, e)) return e;
            if (any(e != 0.0) && dot(e, 1.0) < dot(least, 1.0)) least = e;
        }
        return least.x < 1e30 ? least : pbr_sh(n, 0);
    }
    [unroll] for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        if (!gi_texel(b + o, low, a, plane, n, tol, e)) continue;
        float w = (o.x == 0 ? 1.0 - f.x : f.x) * (o.y == 0 ? 1.0 - f.y : f.y) + 1e-4;
        sum += w * e; wsum += w;
    }
    if (wsum > 0.0) return sum / wsum;
    float best = 1e30;
    float3 near_ = pbr_sh(n, 0);
    { // a thin edge: the dimmest texel round it (2026-12-24: outdoors too; the open sky's light drew pale slits between the maze's columns)
        for (int k = 0; k < 4; k++) {
            int2 c = clamp(b + int2(k & 1, k >> 1), int2(0, 0), int2(low) - 1);
            uint4 v = gather[uint(c.y) * low.x + uint(c.x)];
            if (v.w == 0u) continue;
            e = float3(half_read(v.x), half_read(v.x >> 16), half_read(v.y)) / light.display.y;
            if (dot(e, 1.0) < dot(near_, 1.0)) near_ = e;
        }
    }
    for (int j = -1; j <= 2; j++) for (int i = -1; i <= 2; i++) {
        if (i >= 0 && i <= 1 && j >= 0 && j <= 1) continue;
        float2 dd = float2(b + int2(i, j)) - g;
        if (dot(dd, dd) < best && gi_texel(b + int2(i, j), low, a, plane, n, tol, e)) { best = dot(dd, dd); near_ = e; }
    }
    return near_;
}
#endif

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID, uint3 block: SV_GroupID, uint k: SV_GroupIndex) {
    float2 size = p.size_time.xy;
    if ((p.counts.z & 16u) != 0u) return; // NME_STATS=shadow: scene_shadow drew the frame (the whole dispatch)
    float y = all(float2(id.xy) < size) ? shade_pixel(id, size) : 0.0;
    // the eye's map: the block's mean, a wave at a time, then the group's few waves
    float w = WaveActiveSum(y);
    uint width = WaveGetLaneCount();
    if (WaveIsFirstLane()) eye_parts[k / width] = w;
    GroupMemoryBarrierWithGroupSync();
    if (k != 0u) return;
    float t = 0.0;
    for (uint i = 0u; i < 64u / width; i++) t += eye_parts[i];
    uint2 n = min(uint2(size) - block.xy * 8u, uint2(8u, 8u)); // the frame's edge: a part block
    eye_map[block.y * ((uint(size.x) + 7u) / 8u) + block.x] = log10(max(t / float(n.x * n.y), 1e-7));
}

// E4: the fires over pixel px (its visibility v), from fire_march's half-resolution blocks: the four
// round it, bilinear, those whose sample pixel lies at about the pixel's own depth (a log's edge
// in front of the flames takes none of the flames' light behind it, nor they its)
float4 fire_at(uint2 px, uint4 v) {
    uint2 size = uint2(p.size_time.xy), half_size = (size + 1u) / 2u;
    float t = v.y == NONE ? 1e9 : asfloat(v.x & 0x7fffffffu);
    float2 h = float2(px) * 0.5 - 0.25; // (sample i is pixel 2i: at half coordinates i + 0.25 of the block)
    int2 b = int2(floor(h));
    float2 fr = h - float2(b);
    float4 sum = 0.0; float wsum = 0.0;
    for (int k = 0; k < 4; k++) {
        int2 o = int2(k & 1, k >> 1);
        int2 c = clamp(b + o, int2(0, 0), int2(half_size) - 1);
        float w = (o.x == 1 ? fr.x : 1.0 - fr.x) * (o.y == 1 ? fr.y : 1.0 - fr.y) + 1e-4;
        uint4 vs = vis[uint(c.y) * 2u * size.x + uint(c.x) * 2u];
        float ts = vs.y == NONE ? 1e9 : asfloat(vs.x & 0x7fffffffu);
        if (abs(ts - t) > 0.05 * min(t, ts) + 0.02) w *= 1e-3;
        sum += w * fire_image[c];
        wsum += w;
    }
    return sum / wsum;
}

// A pixel's light (to the HDR image), its luminance (cd/m²) returned for the eye's map
float shade_pixel(uint3 id, float2 size) {
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    uint4 v = vis[id.y * uint(size.x) + id.x];
    if ((p.counts.z & 8u) != 0u) { // NME_STATS=camera: instances, cells, shape tests as red, green, blue
        frame_image[id.xy] = float4(float3(v.w & 255u, (v.w >> 8) & 255u, (v.w >> 16) & 255u) / 255.0, 1.0);
        return 0.0;
    }
    if ((p.counts.z & 768u) != 0u) {
        uint2 s = note_of(v, lights.count.x > 0u ? light_mask[id.y * uint(size.x) + id.x] : 0u);
#ifdef FOREST
        if (s.x == ((TREE_OBJECT << 16) | 0xffffu) && (faces[id.y * uint(size.x) + id.x].w & 1u) != 0u) s.x -= 1u; // (a trunk, not a crown: it hides what is behind)
        else if (v.y == GROUND && (faces[id.y * uint(size.x) + id.x].w & 255u) == 255u) s.x = (TREE_OBJECT << 16) | 0xffffu; // (the far layer alone: its moss is crowns too, for the upscaler: as steady as those drawn)
#endif
        if ((p.counts.z & 256u) != 0u) note_a[id.xy] = s; else note_b[id.xy] = s;
    }
    float3 col, fpart = 0.0; // fpart: the fires' light in it (their lights' and their flames')
    float over_mist = 0.0; // how high over the mist's level it lies
    float3 lit_room = 0.0; // a window with a fire behind it: its light is the fire's
    float3 portal = 0.0; // 2026-12-24: a portal's light, shown as the flames
    float3 glow = 0.0; // 2026-12-20: a solid surface's glow (char: the fire's hot wood and ash), the fire's: added after its lights
    if (v.y == NONE) {
#ifdef LAND
        d.y = max(d.y, 0.0); d = normalize(d); // (past the land's end: the air at the horizon)
#endif
        col = sky_seen(d, 2.0 / (p.forward.w * size.y), p.size_time.z); // the sky's pixels only (every pixel had paid for its map, stars and moon)
    } else {
        float3 n = unpack_normal(v.w);
        if (dot(n, d) > 0.0) n = -n;
        uint mat = seen_material(v); // 2026-12-20: bits 8..23 the shape met (in its prototype; 0xffff: none)
        uint shape_met = (v.z >> 8) & 0xffffu;
        float lit = 1.0 - float(v.z >> 24) / 255.0;
#ifdef LAND
        if (lit > 0.0 && lit < 1.0 && light.glass.w > 0.0 && in_room(p.eye.xyz + d * asfloat(v.x & 0x7fffffffu))) // (elsewhere a part of the sun is behind a hill)
#else
        if (lit > 0.0 && lit < 1.0 && light.glass.w > 0.0)
#endif
            g_sun_tint = light.glass.rgb / light.glass.w; // E6 step 4: the sun through a window
        float t = asfloat(v.x & 0x7fffffffu);
        if ((p.counts.z & 128u) != 0u) lit *= fog_sun(fog, p.eye.y + d.y * t); // 2026-12-22: the sun through the mist over it
#ifdef GI
        g_in_room = in_room(p.eye.xyz + d * t + n * 0.02);
        float3 ambient = (p.counts.z & 1024u) != 0u && !g_in_room ? pbr_sh(n, 0) : gi_read(id.xy, d * t, n, t); // on the flat surface (1024: the GI in the room alone)
        float room_fire = (p.counts.z & 1024u) != 0u && g_in_room ? asfloat(lights.glow_light.y) : 0.0; // the torch's bounced light breathes with it
        if (room_fire > 0.0) ambient *= room_fire;
#else
        if (in_room(p.eye.xyz + d * t + n * 0.02)) g_open_sky = 0.0; // E6 step 4: by night, away from it
#endif
#ifdef LAND
        float2 off_ = d.xz * t, place_ = p.eye.xz + off_;
        float high = p.eye.y + d.y * t + dot(off_, off_) / 14.88e6; // over the sea
        float3 lie = land_sky_at(place_), more = 0.0; // more: what the land adds to the open sky's light
        float sky_through = 1.0;
        if (land.mist.x > 0.0) { // the mist over it
            over_mist = high - lie.z;
            if (over_mist * land.mist.y < MIST_NEAR) {
                float over_ = mist_over(over_mist);
                lit *= exp(-over_ * land.mist.z);
                sky_through = 1.0 / (1.0 + over_ * land.mist.w);
            }
        }
        if (v.y != GROUND) more = land_ambient(n, false, lie.xy, 0.5 * (land_look.lush.rgb + land_look.dry.rgb), land_sun(place_, 0.0));
#define LAND_LIGHT(N) (g_open_sky * sky_through * max(pbr_sh(N, 0) + more, 0.0))
#endif
        // E3: the point and spot lights after the branch, once (in both, a wave with ground and
        // walls ran the loop twice); the surface they light: the setts' or the material's
        float3 ln = n, lalb; float lrough;
        float4 m1 = materials[2 * mat + 1];
#ifdef LAND
#ifdef FOREST
        uint4 wood = faces[id.y * uint(size.x) + id.x]; // (scene_resolve's: forest/forest_resolve.slang)
        float3 wood_sky = float3(half_read(wood.x), half_read(wood.x >> 16), half_read(wood.y)), wood_sun = float3(half_read(wood.y >> 16), half_read(wood.z), half_read(wood.z >> 16));
        float layer = v.y == GROUND ? float(wood.w & 255u) / 255.0 : 0.0; // the forest's layer over the ground
        if (v.y != GROUND && shape_met == 0xffffu && seen_instance(v.y) == TREE_OBJECT) {
            lalb = wood_sky; lrough = 1.0; g_sky_reflection = 0.0;
            col = light.sun_light.rgb * lit * wood_sun + wood_sky * LAND_LIGHT(n);
        } else if (layer >= 1.0) {
            lalb = wood_sky; lrough = 1.0; ln = -d; g_sky_reflection = 0.0;
            more = land_ambient(-d, false, lie.xy, lalb, lit);
            col = light.sun_light.rgb * lit * wood_sun + wood_sky * LAND_LIGHT(-d);
        } else
#endif
        if (v.y == GROUND) { // the land's surface (../shared/surface/land.glsl)
            float2 rise; float hollow;
            land_lie(place_, rise, hollow);
            float fp = p.size_time.w * t * 2.0 / (p.forward.w * size.y) / pow(max(abs(dot(d, n)), 0.02), 0.25);
            float3 kind; float paved = 0.0;
            Surface f = land_surface_of(land_look, float3(place_.x, high, place_.y), rise, hollow, fp, kind);
            if (ground_surface.base.w > 0.0) { // a town's paving; at its edge the meadow grows in between the stones
                float2 q = abs(place_ - ground_surface.paved.xy) - 0.55 * ground_surface.paved.z;
                float out_ = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 0.45 * ground_surface.paved.z; // (round at its corners)
                if (out_ < 0.0 && out_ > -6.0) out_ = min(out_ + 2.0 + 2.0 * surf_noise(place_ / 5.0, 3.0), 0.0);
                if (out_ < 0.0) {
                    Surface g = setts_surface(ground_surface.setts, place_, fp, ground_surface.base.rgb);
                    float k = saturate(-out_ / 1.5);
                    k = smoothstep(0.3, 0.7, k + 0.35 * (dot(g.albedo, 1.0) / dot(ground_surface.base.rgb, 1.0) - 0.8) * (1.0 - k)); // (its joints first)
                    f.albedo = lerp(f.albedo, g.albedo, k); f.roughness = lerp(f.roughness, g.roughness, k); f.slope = lerp(f.slope, g.slope, k);
                    paved = k;
                    if (k > 0.5) mat = uint(ground_surface.paved.w); // (it reflects a little of the sky)
                }
            }
            float3 up_ = float3(f.slope.x, 0.0, f.slope.y);
            ln = normalize(n - up_ + n * dot(up_, n));
            lalb = f.albedo; lrough = f.roughness;
            if (land.sea != 0u && high < 0.25 + 1e-5 * t) { lalb = float3(0.03, 0.09, 0.17); ln = float3(0, 1, 0); }
#ifdef FOREST
            float under = float((wood.w >> 8) & 255u) / 255.0; // the forest over it
            if (under > 0.0) lalb = lerp(lalb, floor_here(p.eye.xz + d.xz * t, under, t, -d.y) * (1.0 + dot(f.slope, float2(0.4, 0.3))), smoothstep(0.0, 0.6, under));
            float3 sky_here = LAND_LIGHT(-d);
            float lit_here = lit;
            lit *= float((wood.w >> 16) & 255u) / 255.0;
            sky_through *= float(wood.w >> 24) / 255.0;
#endif
#ifdef FOREST
            float grass = forest.grass.blade.y > 0.0 && !(land.sea != 0u && high < 0.4) ? kind.x * meadow(under) * (1.0 - paved) : 0.0;
            if (grass < 0.999) more = land_ambient(n, true, lie.xy, lalb, lit); else grass = 1.0; // (else nothing asks for it)
            if (grass > 0.0) { // a meadow: its light is there already (forest/grass_field.slang)
                float px = 2.0 * t / (p.forward.w * size.y);
                float3 n_ = n * sign(n.y);
                Both g; g.sun = wood_sun; g.sky = wood_sky;
                if (layer > 0.0) { // (there the layer's is: the grass's mean)
                    float3 d_ = over_slope(d, -n.xz / n.y); d_ = normalize(float3(d_.x, min(d_.y, -1e-3), d_.z));
                    g = mean_near(d_, grain(float2(id.xy)));
                    g.sun *= map_bright(d_) * (0.31830989 * slope_sun(light.sun.xyz, over_slope(light.sun.xyz, -n.xz / n.y), d_)); g.sky *= map_bright(d_) / max(pbr_sh(n_, 0), 1e-9);
                }
                float far_ = smoothstep(0.1, 1.5, px); // (its own patches are gone there: the land's instead)
                if (far_ > 0.0) { float3 c = lerp(1.0, lerp(land_look.dry.rgb, land_look.lush.rgb, kind.y) * (2.0 + 2.0 * kind.z) / (land_look.dry.rgb + land_look.lush.rgb), far_); g.sun *= c; g.sky *= c; }
                float3 whole = more;
                more = land_ambient(n, false, lie.xy, 0.5 * (land_look.lush.rgb + land_look.dry.rgb), land_sun(place_, 0.0)); // (as a blade's)
                float3 meadow_ = g.sun * light.sun_light.rgb * lit + g.sky * LAND_LIGHT(n_);
                if (grass < 1.0) more = whole;
                col = grass < 1.0 ? lerp(shade_given_lit(ln, -d, mat, lalb, lrough, lit, LAND_LIGHT(ln)), meadow_, grass) : meadow_;
                lalb = lerp(lalb, g.sky, grass); lrough = lerp(lrough, 1.0, grass); ln = normalize(lerp(ln, n_, grass));
            } else
#else
            more = land_ambient(n, true, lie.xy, lalb, lit);
#endif
            col = shade_given_lit(ln, -d, mat, lalb, lrough, lit, LAND_LIGHT(ln));
#ifdef FOREST
            if (layer > 0.0) col = lerp(col, light.sun_light.rgb * lit_here * wood_sun + wood_sky * sky_here, layer);
#endif
        } else
#endif
        if (v.y == GROUND && (p.counts.z & 32u) != 0u) {
            // the ground's surface: a pixel's footprint is its angle × distance, stretched a
            // little by the slant (as the preview, src/demos/preview)
            float3 P = p.eye.xyz + d * t;
            float fp = p.size_time.w * t * 2.0 / (p.forward.w * size.y) / pow(max(abs(d.y), 0.02), 0.25);
            Surface f = setts_surface(ground_surface.setts, P.xz, fp, ground_surface.base.rgb);
            float3 nb = normalize(float3(-f.slope.x, 1.0, -f.slope.y));
#ifdef GI
            col = shade_given_lit(nb, -d, mat, f.albedo, f.roughness, lit, ambient);
#else
            col = shade_given(nb, -d, mat, f.albedo, f.roughness, lit);
#endif
            ln = nb; lalb = f.albedo; lrough = f.roughness;
        } else if ((asuint(m1.w) & 0x7fff0000u) != 0u) {
            // 2026-12-20: a solid surface (char, rock: shared/surface), its blocks after the
            // materials (scene/gpu.odin's materials_pack); the footprint as the ground's, unslanted
            uint so = (asuint(m1.w) >> 16) & 0x7fffu;
            float3 P = p.eye.xyz + d * t;
#ifdef LAND
            if (materials[so].x < 10.5) P.y = high - ring_height(ring_of(plan(place_)), place_); // (char and rock go by the height over the ground; the hamlet's logs, 77 m under the sea's level, had all been raw wood)
#endif
            float fp = p.size_time.w * t * 2.0 / (p.forward.w * size.y);
            float3 nb;
            Surface f;
            glow = 0.0;
            float sun_shade = 1.0;
            bool matte = false; // dry stone: its light without any reflection
            float3 glass = 0.0; // E6: what comes through a pane and off it (scene_glass)
            if (materials[so].x > 10.5) { // a face surface (lib/faces.slang), in the prototype's frame
                f.albedo = materials[2 * mat].rgb; f.roughness = materials[2 * mat].w; f.slope = float2(0.0, 0.0); nb = n;
                if (shape_met != 0xffffu && (v.y < GROUND || materials[so].x < 18.5)) { // (the ground's setts: above) // scene_faces' (a pass of its own)
                    uint4 fc = faces[id.y * uint(size.x) + id.x];
                    f.albedo = float3(half_read(fc.x), half_read(fc.x >> 16), half_read(fc.y));
                    f.roughness = abs(half_read(fc.y >> 16));
                    if ((fc.w >> 16) != 0u) { f.albedo = unpack_565(fc.y & 0xffffu); glass = unpack_light(fc.x); if ((fc.y & 0x80000000u) != 0u) lit_room = glass; g_sky_reflection = 0.0; }
                    nb = unpack_normal(fc.z);
                    sun_shade = half_read(fc.w);
                    // no sun on the bumps of a face turned away from it (scene_shadow leaves such faces
                    // unshadowed: their flat normal had kept them dark; the user, 2026-12-20: the stones
                    // lit on the house's shaded side)
                    matte = materials[so].x == 22.0; // 2026-12-25: field stone (scene_faces_stone): dry, and its edges worn round:
                    if (matte) m1.y = 0.0;                                   // where it turns from the sun is that pass's
                    else sun_shade *= smoothstep(0.0, 0.05, dot(n, light.sun.xyz));
                }
            } else if (materials[so].x == 1.0) {
                Char c; c.cells = materials[so + 2]; c.tone = materials[so + 3]; c.wood = materials[so + 4]; c.rough = materials[so + 5];
                c.glow = materials[so + 6]; c.heat = materials[so + 7];
                f = char_surface(c, P, n, fp / max(-dot(n, d), 0.2), nb, glow); // (slanted: no speckle on a log's edge)
            } else if (materials[so].x == 3.0) {
                Portal o; o.veil = materials[so + 2]; o.drift = materials[so + 3];
                float2 l = portal_light(o, P, p.size_time.z);
                float3 e = material_emission(mat);
                portal = lerp(e, dot(e, float3(0.2126, 0.7152, 0.0722)), l.y) * (l.x * sqrt(lights.air[0].w));
                f.albedo = materials[2 * mat].rgb; f.roughness = materials[2 * mat].w; f.slope = float2(0.0, 0.0); nb = n;
                glass = -e; // (its emission is `portal`)
            } else {
                Rock r; r.bump = materials[so + 2]; r.tone = materials[so + 3]; r.rough = materials[so + 4];
                f = rock_surface(r, P, n, fp, materials[2 * mat].rgb, nb);
            }
#ifdef GI
            if (matte) col = shade_matte(nb, n, -d, f.albedo, f.roughness, lit * sun_shade, ambient);
            else col = shade_given_lit(nb, -d, mat, f.albedo, f.roughness, lit * sun_shade, ambient);
#elif defined(LAND)
            if (matte) col = shade_matte(nb, n, -d, f.albedo, f.roughness, lit * sun_shade, LAND_LIGHT(n));
            else col = shade_given_lit(nb, -d, mat, f.albedo, f.roughness, lit * sun_shade, LAND_LIGHT(nb));
#else
            if (matte) col = shade_matte(nb, n, -d, f.albedo, f.roughness, lit * sun_shade, g_open_sky * pbr_sh(n, 0));
            else col = shade_given(nb, -d, mat, f.albedo, f.roughness, lit * sun_shade);
#endif
            col += material_emission(mat) + glass;
            ln = nb; lalb = f.albedo; lrough = f.roughness;
        } else {
#ifdef GI
            col = shade_surface_lit(n, -d, mat, lit, ambient);
#elif defined(LAND)
            col = shade_surface_lit(n, -d, mat, lit, LAND_LIGHT(n));
#else
            col = shade_surface(n, -d, mat, lit);
#endif
            float4 m0 = materials[2 * mat];
            lalb = m0.rgb; lrough = m0.w;
            col += material_emission(mat); // E3
        }
        if (lights.count.x > 0u) col += lights_direct(light_mask[id.y * uint(size.x) + id.x], p.eye.xyz + d * t, ln, n, -d, lalb, lrough, m1.x, m1.y, fpart);
#ifdef GI
        if (room_fire > 0.0) fpart += pbr_ambient_light(ln, -d, 0, ambient, lalb, lrough, m1.x, m1.y); // (and is shown as it is)
#endif
        fpart += lit_room;
        glow *= lights.air[0].w; // (by night as faint beside the flames as approved)
        glow += portal;
        col += glow; fpart += glow; // (the fire's own exposure and look: as its flames)
    }
    // alpha (eye_apply): 0 the sky (0 to 1: the share the haze and mist hide of it, 2026-12-22), -60000 a
    // surface, -10 - its face (albedo x lit) the moon (2026-12-17; was -40000)
    float a = v.y != NONE ? -60000.0 : moon_here ? -(10.0 + moon_al) : 0.0; // 2026-12-17: the moon -10 - its face (moon_al; was -40000)
    if (moon_here && light.display.z > 0.0) col = max(col - moon_part, 0.0); // 2026-12-17: the eye mode's moon drawn by eye_apply over the sky behind it
#ifdef LAND
    float far_ = v.y != NONE ? asfloat(v.x & 0x7fffffffu) : land.reach / max(length(d.xz), 0.05);
    float shade = land.dusk > 0.0 ? land.dusk * dusk_seen(id.xy, uint2(size), far_, v.y == NONE) : 0.0; // of the air on the way: in the hills' shadow
    float3 sky_way = v.y != NONE ? sky_air(normalize(float3(d.x, max(d.y, 0.0), d.z))) : col;
    if (v.y != NONE || shade > 0.0) {
        float3 clear_ = land_air_clear(p.eye.xyz, d, far_, land.haze);
        float3 air = sky_way, dim = air;
        if (shade > 0.0) { // it has the sky's light left, the same from every side
            dim = light.sh[0].rgb * 0.282095;
            dim *= min(1.0, dot(air, float3(0.2126, 0.7152, 0.0722)) / max(dot(dim, float3(0.2126, 0.7152, 0.0722)), 1e-12));
        }
        if (v.y != NONE) {
            float3 through = clear_ * land_end(d, far_, land.reach);
            col = lerp(lerp(air, dim, shade), col, through);
            fpart *= through;
        } else if (!moon_here) col = lerp(col, dim, shade * (1.0 - clear_));
    }
    // the mist, itself seen through the air as far off as it lies; most pixels have next to none before them: a look at the coarse picture's
    // four places about, a distance further on than what they see, and no more
    float mist_at = 0.0, mist_from = 1e9; // which of its distances the way ends at, how far off it comes near the mist
    if (land.mist.x > 0.0) {
        mist_at = min(mist_slice_of(far_ * max(length(d.xz), 0.05)), float(MIST_NZ - 1u));
        int3 c = int3(int2(floor((float2(id.xy) + 0.5) / size * float2(MIST_NX, MIST_NY) - 0.5)), min(int(mist_at) + 1, int(MIST_NZ) - 1)), last = int3(MIST_NX - 1u, MIST_NY - 1u, MIST_NZ);
        float most = max(max(mist_air.Load(int4(clamp(c, 0, last), 0)).x, mist_air.Load(int4(clamp(c + int3(1, 0, 0), 0, last), 0)).x),
                         max(mist_air.Load(int4(clamp(c + int3(0, 1, 0), 0, last), 0)).x, mist_air.Load(int4(clamp(c + int3(1, 1, 0), 0, last), 0)).x));
        if (most > MIST_LEAST)
            mist_from = 1.0 / max(mist_air.SampleLevel(float3((float2(id.xy) + 0.5) / size, 0.5 / float(MIST_NZ)), 0.0).x, 1e-9) - 1.0;
    }
    if (mist_from < far_) {
        float end = far_, end_over = over_mist;
        if (v.y == NONE) {
            if (d.y > 0.0) end = clamp((land.most + 8.0 / land.mist.y - p.eye.y) / d.y, mist_from, far_); // (none above)
            end_over = p.eye.y + d.y * end + dot(d.xz, d.xz) * end * end * CURVE - mist_level(p.eye.xz + d.xz * end);
        }
        float through = exp(-mist_depth(p.eye.xyz, d, mist_from, end, end_over));
        float2 mean = mist_air.SampleLevel(float3((float2(id.xy) + 0.5) / size, (mist_at + 0.5) / float(MIST_NZ)), 0.0).yz;
        float3 own = fog.mist_sky.rgb + fog.mist_key.rgb * (mean.x * fog_phase(fog.mist_key.w, fog.mist_sky.w, dot(d, light.sun.xyz)));
        if (v.y == NONE) sky_way = sky_air(normalize(float3(d.x, max(d.y, 0.0), d.z)));
        float3 air = lerp(sky_way, own, exp(log(max(mean.y, 1e-4)) * float3(0.71, 1.0, 1.49)));
        if (moon_here && light.display.z > 0.0) col *= 1.0 - moon_edge; // (as below)
        float behind = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = lerp(air, col, through);
        fpart *= through;
        if (moon_here) a = -(10.0 + moon_al * through * (1.0 + fog.grid.z) / (through + fog.grid.z));
        else if (v.y == NONE) a = 1.0 - saturate(behind * through / max(dot(col, float3(0.2126, 0.7152, 0.0722)), 1e-30));
    }
#endif
    if ((p.counts.z & 128u) != 0u) { // 2026-12-22: the haze and the mist in front of it (fog.glsl)
        float y = p.eye.y;
        float t = v.y != NONE ? asfloat(v.x & 0x7fffffffu) : d.y < -1e-5 ? min(y / -d.y, 1e5) : 1e5; // (past the ground's edge: down to its level)
        if (moon_here && light.display.z > 0.0) col *= 1.0 - moon_edge; // the sky behind the disc: only the air before it left (eye_apply adds the disc)
        float through, behind = dot(col, float3(0.2126, 0.7152, 0.0722)), shown;
        if (fog.grid.x > 0.0) { // the closed form past the grid, then the grid's air
            float2 at = (float2(id.xy) + 0.5) / size;
            const float slices = float(FOG_NZ + 1u);
            through = 1.0;
            if (t > fog.grid.x) {
                float3 haze = fog_volume.SampleLevel(float3(at, (float(FOG_NZ) + 0.5) / slices), 0.0).rgb / fog.grid.y;
                col = fog_far(fog, col, y + d.y * fog.grid.x, d, t - fog.grid.x, haze, light.sun.xyz, through);
            }
            float z = (max(fog_slices(fog, y, d.y, min(t, fog.grid.x)), 1.0) - 0.5) / slices;
            float4 air = fog_volume.SampleLevel(float3(at, z), 0.0);
            col = col * air.a + air.rgb / fog.grid.y;
            through *= air.a;
            fpart *= through;
            shown = dot(col, float3(0.2126, 0.7152, 0.0722));
            if (fog.mist.x > 0.0) col += fog_glow(p.eye.xyz, d, min(t, 1e4), fpart);
        } else {
            float3 horizon = fog.haze.x > 0.0 ? sky_air(normalize(float3(d.x, 0.02, d.z))) : 0.0;
            col = fog_over(fog, col, y, d, t, horizon, light.sun.xyz, through);
            fpart *= through;
            shown = dot(col, float3(0.2126, 0.7152, 0.0722));
        }
        // the moon's disc is far brighter than white: what comes through is dimmed on a curve, as all bright
        // light is shown, not as a grey card (2026-12-22, the user: a dark grey disc in a brighter glow)
        if (moon_here) a = -(10.0 + moon_al * through * (1.0 + fog.grid.z) / (through + fog.grid.z));
        else if (v.y == NONE) a = 1.0 - saturate(behind * through / max(shown, 1e-30)); // the air's share of the light there
            // (eye_apply dims its Milky Way by it, and shows it as the air before the houses)
    }
    if ((p.counts.z & 64u) != 0u && all(float2(id.xy) >= lights.flames.xy) && all(float2(id.xy) <= lights.flames.zw)) { // E4: the fires in front of it (fire_march.slang, half resolution)
        float4 fr = fire_at(id.xy, v);
        col = col * fr.a + fr.rgb / 1024.0;
        fpart = fpart * fr.a + fr.rgb / 1024.0;
    }
    // 2026-12-20 (the user: W&M off for the campfire, "flame and street"): the fires' share s of the
    // pixel's light in its alpha, eye_apply's night step faded out by it: a surface -60000 + 25000 s,
    // the sky behind a flame below 0 (packed with its hidden share; its star colour then dropped); the moon's pixels as they were
    float fs = saturate(dot(max(fpart, 0.0), float3(0.2126, 0.7152, 0.0722)) / max(dot(max(col, 0.0), float3(0.2126, 0.7152, 0.0722)), 1e-30));
    if (v.y != NONE) a += 25000.0 * fs;
    else if (!moon_here && fs > 0.002) {
        // the sky: its hidden share in the octave (8 levels, dithered), the fires' in the half float's 1024 steps
        // there (2026-12-22: both in one octave had drawn circles round the fire)
        float grain = frac(52.9829189 * frac(dot(float2(id.xy), float2(0.06711056, 0.00583715))));
        a = -64.0 * exp2(floor(saturate(a) * 7.0 + 0.999 * grain)) * (1.0 + 0.998 * fs);
    }
    frame_image[id.xy] = float4(min(col * light.display.y, 60000.0), a); // half floats: the sun's disc kept under their top
    return dot(max(col, 0.0), float3(0.2126, 0.7152, 0.0722)) * SHADE_RADIANCE_CD;
}
