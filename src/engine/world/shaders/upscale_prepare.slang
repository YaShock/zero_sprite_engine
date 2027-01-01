// E5: per drawn pixel, for upscale_blend: how far what it shows has moved, how much of the last frames' picture
// of it can be kept, and how closely that must follow this frame's. All from the exact shapes (lib/upscale.slang).
//
// What a pixel shows is met again in the last frame: the four pixels round its place then. A straight edge or
// shadow border leaves at least one of the four on the pixel's own side, so an edge crossed only by the camera's
// part-pixel move is not taken for a change.
#include "lib/halves.slang"
import glsl;
#include "lib/upscale.slang"
#include "lib/meteor.slang"

[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;       // t, instance, shape and sun, normal (read by a fire only: `note` has the rest)
[[vk::binding(1, 0)]] StructuredBuffer<uint> light_mask; // the lamps and fires lighting it
[[vk::binding(2, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> fire_image; // fire_march's, half size
[[vk::binding(3, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> hdr;
[[vk::binding(4, 0)]] ConstantBuffer<Upscale> u;
[[vk::binding(5, 0)]] Buffer<float4> motions; // three rows an instance: where its points were, from where they are
[[vk::binding(6, 0)]] Sampler2D<uint2> note;  // what each pixel shows (lib/upscale.slang's note_of)
[[vk::binding(7, 0)]] Sampler2D<uint2> note0; // the last frame's
[[vk::binding(8, 0)]] Sampler2D<uint> state0; // the last frame's: share kept (5 bits, from bit 3), fire (3), frames of open sky (4, from bit 8)
[[vk::binding(9, 0)]] [[vk::image_format("r16ui")]] RWTexture2D<uint> state;
// xy: the way back to its place in the last frame (shares of the frame), z: the share of a full history it has
// (fifteenths) + 0.5 + 5 x the firelight's growth since then, in the half float's own steps (lib/upscale.slang's relit; 0: as it was),
// w: 0..1 how strictly the history is held to this frame, + 2 on a shape about a pixel thin, + 4 in open sky, + 8 beside an edge,
// + 16 among needles
[[vk::binding(10, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> info;

[[vk::binding(11, 0)]] StructuredBuffer<uint4> faces; // a tree's pixel: how far it moved (forest/forest_resolve.slang's went)

static const uint NONE = 0xffffffffu, GROUND = 0xfffffffeu;
static const uint SEEN_THROUGH = 0x3fffffffu; // needles: a pixel shows them or what is behind by chance, another each frame (forest/forest.slang): they hide nothing for good
static const float FAR = 1e30;
static const float KEPT_A_FRAME = 1.0 / 3.0; // (theirs: a history trusted after 3 frames)
static const uint FIRE_FRAMES = 6u; // (7 at most: kept in the lowest bits of the share)

float dist_of(uint2 s) { return s.x == NONE ? FAR : half_read(s.y >> 16); }

// (lib/scene.slang's)
float2 oct_wrap(float2 v) {
    return (1.0 - abs(v.yx)) * select(v >= 0.0, float2(1.0), float2(-1.0));
}
float3 unpack_normal(uint v) {
    float2 e = float2(v & 0xffffu, v >> 16) / 65535.0 * 2.0 - 1.0;
    float3 n = float3(e, 1.0 - abs(e.x) - abs(e.y));
    if (n.z < 0.0) n.xy = oct_wrap(n.xy);
    return normalize(n);
}

// How much more light than the last frame reaches P (normal n) where the fires with bits in mask light it and share
// is theirs of what the display shows there: their strength and place are known, both frames'
float lit_by_fire(float3 P, float3 n, uint mask, float share) {
    float now_ = 0.0, before = 0.0;
    for (int i = 0; i < 32; i++) {
        float4 a = u.fire_now[i], b = u.fire_before[i];
        if (a.w < 0.0) break;
        if ((mask >> uint(a.w) & 1u) == 0u) continue;
        float3 A = a.xyz - P, B = b.xyz - P;
        float ra = max(dot(A, A), 0.01), rb = max(dot(B, B), 0.01);
        now_ += max(dot(A, n), 0.05 * sqrt(ra)) / (ra * sqrt(ra));
        before += b.w * max(dot(B, n), 0.05 * sqrt(rb)) / (rb * sqrt(rb));
    }
    return now_ > 0.0 ? 1.0 / (1.0 - share + share * before / now_) : 1.0;
}

float3 ray(float2 px) {
    float2 uv = (2.0 * (px + 0.5) - u.sizes.xy) / u.sizes.y;
    return normalize(u.forward.xyz * u.forward.w + u.right.xyz * uv.x - u.up.xyz * uv.y);
}

// Where the last frame's camera saw what pixel px shows (drawn pixels, their middles at + 0.5); dist: how far off
bool place_before(int2 px, uint2 v, out float2 at, out float dist) {
    float3 d = ray(float2(px)), to = d;
    dist = FAR;
    if (v.x != NONE) {
        float3 P = u.eye.xyz + d * dist_of(v);
        if ((v.x >> 16) == (SEEN_THROUGH >> 16)) { // the wind's
            if ((u.flags.x & 2u) != 0u) {
                uint k = faces[uint(px.y) * uint(u.sizes.x) + uint(px.x)].w;
                if ((k & 2u) == 0u) P -= (float3(uint3(k >> 2, k >> 12, k >> 22) & 1023u) - 512.0) * 1e-4; // (bit 1: the far layer, which keeps still)
            }
        } else if ((u.flags.x & 1u) != 0u && v.x != GROUND) {
            uint m = 3u * (v.x >> 16);
            float4 q = float4(P, 1.0);
            P = float3(dot(motions[m], q), dot(motions[m + 1u], q), dot(motions[m + 2u], q));
        }
        to = P - u.eye0.xyz;
        dist = length(to);
    }
    float z = dot(to, u.forward0.xyz);
    at = 0.0;
    if (z <= 1e-4) return false;
    at = 0.5 * (float2(dot(to, u.right0.xyz), -dot(to, u.up0.xyz)) * (u.forward0.w / z) * u.sizes.y + u.sizes.xy);
    return all(at > 0.0) && all(at < u.sizes.xy);
}

// Whether what a pixel shows moved since the last frame
bool moves(uint key) {
    if (key >= GROUND || (key >> 16) == (SEEN_THROUGH >> 16)) return false;
    uint m = 3u * (key >> 16);
    return any(motions[m] != float4(1, 0, 0, 0)) || any(motions[m + 1u] != float4(0, 1, 0, 0)) || any(motions[m + 2u] != float4(0, 0, 1, 0));
}

// Pixel id's `info` (its place in `state` written)
float4 prepared(uint2 id) {
    int2 size = int2(u.sizes.xy), px = int2(id);
    uint2 v = note.Load(int3(px, 0));
    uint key = v.x;
    // the four beside it: the nearest one's move is used (an edge moves with the shape in front); a shape with
    // another on both sides of it is about a pixel thin
    uint2 l = note.Load(int3(max(px.x - 1, 0), px.y, 0)), r = note.Load(int3(min(px.x + 1, size.x - 1), px.y, 0));
    uint2 a = note.Load(int3(px.x, max(px.y - 1, 0), 0)), b = note.Load(int3(px.x, min(px.y + 1, size.y - 1), 0));
    uint kl = l.x, kr = r.x, ka = a.x, kb = b.x;
    bool thin = (key != kl && key != kr) || (key != ka && key != kb);
    // an edge between two shapes or of the sun's shadow beside it
    bool edge = key != kl || key != kr || key != ka || key != kb || (((v.y ^ l.y) | (v.y ^ r.y) | (v.y ^ a.y) | (v.y ^ b.y)) & NOTE_DARK) != 0u;
    bool needles = key == SEEN_THROUGH || kl == SEEN_THROUGH || kr == SEEN_THROUGH || ka == SEEN_THROUGH || kb == SEEN_THROUGH;
    bool open_sky = key == NONE && kl == NONE && kr == NONE && ka == NONE && kb == NONE;
    float t = dist_of(v), near_ = t;
    int2 q = px; uint2 vq = v;
    if (dist_of(l) < near_) { near_ = dist_of(l); q = px + int2(-1, 0); vq = l; }
    if (dist_of(r) < near_) { near_ = dist_of(r); q = px + int2(1, 0); vq = r; }
    if (dist_of(a) < near_) { near_ = dist_of(a); q = px + int2(0, -1); vq = a; }
    if (dist_of(b) < near_) { near_ = dist_of(b); q = px + int2(0, 1); vq = b; }

    uint lit = v.y & 0xffu; // what lights it
    float grown = 1.0;
    if (u.fire_now[0].w >= 0.0 && key != NONE && lit != 0u) {
        float h = hdr[id].a; // (scene_shade: -60000 + 25000 × the fires' share of the light)
        float s = saturate((h + 60000.0) / 25000.0) * u.fire_look.x;
        uint i = id.y * uint(size.x) + id.x;
        if (s > 0.0) grown = lit_by_fire(u.eye.xyz + ray(float2(px)) * t, unpack_normal(vis[i].w), light_mask[i], s / (1.0 - s / u.fire_look.x + s));
    }

    float2 at = 0.0; float dist = 0.0;
    float kept = 0.0;
    bool met = u.flags.w != 1u && place_before(px, v, at, dist);
    uint fire_for = 0u; // frames it is still held to the frame's after a flame or spark over it
    uint clear_for = open_sky ? 15u : 0u; // frames the sky has been open here (beside a roof the history holds some of its edge)
    if (met) {
        float2 c = at - u.jitter.zw - 0.5; // (the last frame's pixels lay at its own part-pixel move)
        int2 c0 = int2(floor(c));
        float2 fr = c - float2(c0);
        float sum = 0.0, wsum = 0.0; bool same_light = false;
        int count = 4;
        if (!edge) { // inside a surface: the nearest of the four alone, if it shows the same in the same light
            int2 g = clamp(c0 + int2(step(0.5, fr)), int2(0, 0), size - 1);
            uint2 s = note0.Load(int3(g, 0));
            uint st = state0.Load(int3(g, 0));
            if (s.x == key && (s.y & 0xffu) == lit && (st & 7u) == 0u) {
                sum = float((st >> 3) & 31u) / 30.0; wsum = 1.0; same_light = true; count = 0; clear_for = min(clear_for, st >> 8);
            }
        }
        for (int k = 0; k < count; k++) {
            int2 o = int2(k & 1, k >> 1), g = clamp(c0 + o, int2(0, 0), size - 1);
            uint2 s = note0.Load(int3(g, 0));
            uint st = state0.Load(int3(g, 0));
            fire_for = max(fire_for, max(st & 7u, 1u) - 1u);
            clear_for = min(clear_for, st >> 8);
            // it was seen there unless something nearer was in its way
            if (s.x != key && !(needles && s.x == SEEN_THROUGH) && !(half_read(s.y >> 16) >= dist * 0.99 - 0.01)) continue;
            float wk = (o.x == 1 ? fr.x : 1.0 - fr.x) * (o.y == 1 ? fr.y : 1.0 - fr.y) + 1e-3;
            sum += wk * float((st >> 3) & 31u) / 30.0; wsum += wk;
            same_light = same_light || (s.y & 0xffu) == lit || key == NONE || needles;
        }
        if (wsum > 0.0 && same_light) kept = sum / wsum;
    } else clear_for = 0u;
    if (u.flags.w != 0u) clear_for = 0u; // (the scene's light changed: its history held to this frame's too)
    uint cleared = open_sky ? min(clear_for + 1u, 15u) : 0u;

    // the glow in the air close to a fire flickers with it, over the sky too: there the sky is held to the frame's as
    // all else (from 2 levels of the display on; 2026-12-23: the sky had kept old moments of it, in patches)
    if (clear_for > 0u && u.up0.w > 0.0) {
        float3 g = fire_image[uint2(id.x / 2u, (uint(size.y) + 1u) / 2u + id.y / 2u)].rgb;
        if (max(g.r, max(g.g, g.b)) * u.up0.w > 0.0006) clear_for = 0u;
    }

    // flames and sparks: they move in ways nothing here follows: their share of the pixel's light
    float loose = 0.0;
    // 2026-12-24 (the user: a fireball's trail on the night sky, "a systematic approach"): one rule for every light that
    // moves: what it can touch (its flames and the rim the half-size image spreads them over, a spark and the pixels
    // beside it, the surfaces and the mist a flying light lights) is `by_light`, and held to the frame's own colours from then until
    // FIRE_FRAMES after it has gone. Whatever draws a new one only has to be among these.
    bool by_light = ((v.y | l.y | r.y | a.y | b.y) & (NOTE_SPARK | NOTE_BY_SPARK)) != 0u
                 || (u.flags.y != 0u && key != NONE && (light_mask[id.y * uint(size.x) + id.x] & u.flags.y) != 0u);
    // 2026-12-30: beside what stood still and now moves away (the gyrocopter's pilot, steering): its edge had been kept there, a dotted line
    if ((u.flags.z & 4u) != 0u && !by_light && all(float2(id) >= u.left.xy) && all(float2(id) <= u.left.zw) && !moves(key)) {
        int2 c0 = int2(floor(met ? at - u.jitter.zw : float2(px) + 0.5));
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            uint was = note0.Load(int3(clamp(c0 + int2(x, y), int2(0, 0), size - 1), 0)).x;
            if (was != key && moves(was)) by_light = true;
        }
    }
    if (u.flying[0].w > 0.0 && !by_light) { // (the edges in the mist had kept the ball's glow from before: outlines round every rock)
        float3 d = ray(float2(px));
        for (int i = 0; i < 6 && u.flying[i].w > 0.0; i++) {
            float3 to = u.flying[i].xyz - u.eye.xyz;
            float3 off = to - d * clamp(dot(to, d), 0.0, t);
            if (dot(off, off) < u.flying[i].w * u.flying[i].w) by_light = true;
        }
    }
    if ((u.flags.z & 1u) != 0u && all(float2(id) >= u.flames.xy - 4.0) && all(float2(id) <= u.flames.zw + 4.0)) {
        const float3 LUM = float3(0.2126, 0.7152, 0.0722);
        float4 f = fire_image[id / 2u];
        float fl = dot(f.rgb, LUM), most = fl, gone = 1.0 - f.a;
        loose = gone;
        int2 last = (size + 1) / 2 - 1;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { // (scene_shade's fire_at and upscale_blend's kernel reach that far)
            float4 g = fire_image[clamp(int2(id / 2u) + int2(x, y), int2(0, 0), last)];
            most = max(most, dot(g.rgb, LUM)); gone = max(gone, 1.0 - g.a);
        }
        if (most > 0.0) { // (the light read only where there is one)
            float share = 1.5 / 1024.0 * u.eye0.w / max(dot(max(hdr[id].rgb, 0.0), LUM), 1e-6);
            loose = saturate(max(loose, fl * share)); gone = max(gone, most * share);
        }
        if (loose < 0.02) loose = 0.0;
        if (gone >= 0.02) by_light = true;
    }
    bool spark = (v.y & NOTE_SPARK) != 0u;
    // a shooting star passes over the sky (a star stays): drawn as it is
    if (key == NONE && u.eye.w >= 0.0) {
        Meteor m;
        if (meteor_at(ray(float2(px)), 1.0 / (u.forward.w * u.sizes.y), u.eye.w, m)) spark = true;
    }
    if (spark) loose = 1.0;
    kept *= 1.0 - 0.8 * loose;
    if (spark) kept = 0.0;
    // (no edge or open sky keeps its light: 2026-12-23, the flames' and sparks' ghosts on the sky)
    if (loose > 0.0 || by_light) fire_for = FIRE_FRAMES;
    if (fire_for > 0u) loose = 1.0;
    state[id] = (cleared << 8) | (uint(min(kept + KEPT_A_FRAME, 1.0) * 30.0 + 0.5) << 3) | fire_for;

    float2 move = 0.0;
    if (u.flags.w != 1u) {
        float2 at_q = at; float dq;
        bool ok = met;
        if (any(q != px)) ok = place_before(q, vq, at_q, dq);
        if (ok || all(at_q != 0.0)) move = (at_q - (float2(q) + 0.5 + u.jitter.xy)) * (u.sizes.w / u.sizes.y) / u.sizes.zw;
        if (all(abs(move * u.sizes.zw) < 0.004)) move = 0.0; // (standing still: the history read as it is)
    }
    return float4(move, round(kept * 15.0) + 0.5 + clamp(round(640.0 * (pow(grown, FLICKER_SLOPE) - 1.0)), -62.0, 62.0) / 128.0, min(loose, 0.999) + (thin && loose == 0.0 ? 2.0 : 0.0) + (clear_for >= 4u && loose == 0.0 ? 4.0 : 0.0) + (edge && loose == 0.0 ? 8.0 : 0.0)
        + (needles && loose == 0.0 ? 16.0 : 0.0));
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (all(float2(id.xy) < u.sizes.xy)) info[id.xy] = prepared(id.xy);
}
