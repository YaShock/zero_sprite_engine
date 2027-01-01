// The frame as the eye sees it (nme/LIGHT_CURVE.md, the design case, 2026-12-15): one adapting
// luminance a frame (world.odin's meter_apply: the picture's log-average; at night held at the
// anchor's; no easing over time), then:
// - exposure: the adapting luminance at 0.18 (the photographic 18% grey card);
// - AgX Base, Blender's own (its LUT): the scene's range onto a display, its shoulder, bright colours
//   to white;
// - Wanat & Mantiuk 2014's night step (world/display.odin, the user's option 1): their curve for the
//   scene's real light against the same scene at a photopic 200 cd/m², the difference applied to
//   AgX's picture on the display (ZSE_WORLD_DISPLAY_NITS, 100), and their measured saturation s(Y) =
//   Y / (Y + 0.108) (eq. 25-26) by each pixel's real luminance; identity by day. (Their rods' hue shift, Cao et al. 2008, not yet: it needs the display primaries'
//   spectra.)
// - sRGB (IEC 61966-2-1), dithered.
// Gone 2026-12-15: Krawczyk's key, the ACES curve, the fade to white of my own, Wuerger's colour
// fading by the local 8 x 8 map (W&M's saturation replaces it), the glare, the white balance (the
// user: the light's own colour shown, as Cycles; shelved/white_balance).
#include "lib/eye.slang"
#include "lib/milky_way.slang"
[[vk::binding(0, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> hdr;
[[vk::binding(1, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
// world.odin's Eye_Params: [0] x the moon's disc's mean share of white, y the night's share, z unused,
// w the stars' and the Milky Way's gain; [1] unused; [2] xyz the moon disc's colour
// (luminance 1); [3] the curve's range, [4] its scale, [5-11] its nodes (display.odin's Display_Curve)
[[vk::binding(2, 0)]] StructuredBuffer<float4> prm;
[[vk::binding(3, 0)]] StructuredBuffer<uint2> mw_map; // the Milky Way baked at load (milky_way_bake.slang)
[[vk::binding(4, 0)]] StructuredBuffer<float4> agx_lut; // Blender's AgX Base LUT, 57^3 nodes (r, g, b, unused), red fastest (world/display.odin; a float4 a node since 2026-12-19)
[[vk::binding(5, 0)]] Sampler2D<float4> fire_image; // fire_march's: its lower half the glow in the air (x 1024)
// The glow in the air close round a light (2026-12-23): its light at its own exposure (1 white), added to the
// finished picture, the same over the sky, dark ground and lit ground
float3 air_glow(uint2 px) {
    float2 n = floor((p.size.xy + 1.0) / 2.0), at = float2(px) * 0.5 + 0.25;
    float2 whole; fire_image.GetDimensions(whole.x, whole.y); // (only its corner drawn when the scene is drawn smaller: E5)
    return fire_image.SampleLevel(float2(clamp(at.x, 0.5, n.x - 0.5), n.y + clamp(at.y, 0.5, n.y - 0.5)) / whole, 0.0).rgb / 1024.0;
}
#define MW_MAP_READ
#include "lib/milky_way_map.slang"

// W&M's night step (world/display.odin): prm[3] x its first log10 scene luminance, y its step, z the
// display's black, w its white (cd/m²); prm[4] x the photopic reference over the scene's level;
// prm[5-11] its 25 nodes (log10 of the factor on AgX's picture). Returns the factor at scene
// luminance lum (cd/m²)
float curve_node(int i) { return prm[5 + i / 4][i % 4]; }
float night_step(float lum) {
    float4 r = prm[3];
    float x = clamp((log10(max(lum, 1e-30)) - r.x) / r.y, 0.0, 24.0);
    int i = min(int(x), 23);
    return pow(10.0, lerp(curve_node(i), curve_node(i + 1), x - float(i)));
}

// Blender's AgX Base (world/display.odin's agx, tools/bake_agx.py): scene-referred linear Rec.709
// (mid grey 0.18) to E-Gamut, log2 over -12.47393 to +12.5260688, the 57^3 LUT (tetrahedral), its
// Rec.1886 code values to display-linear (^2.4)
static const float3x3 AGX_IN = float3x3(0.559371130, 0.304783259, 0.135845563,
    0.076220705, 0.787971829, 0.135807478, 0.065526697, 0.164546750, 0.769926534); // rows
float3 agx_node(int3 p) {
    return agx_lut[(p.z * 57 + p.y) * 57 + p.x].xyz;
}
float3 agx(float3 c) {
    float3 e = mul(AGX_IN, c);
    float3 t = saturate((log2(max(e, 1e-30)) + 12.47393) / 25.0) * 56.0;
    int3 i0 = min(int3(t), int3(55, 55, 55));
    float3 f = t - float3(i0);
    // tetrahedral: the axes in order of their fractions
    int3 a = int3(1, 0, 0), b = int3(0, 1, 0), d = int3(0, 0, 1);
    float fa = f.x, fb = f.y, fd = f.z;
    if (fa < fb) { int3 q = a; a = b; b = q; float r = fa; fa = fb; fb = r; }
    if (fb < fd) { int3 q = b; b = d; d = q; float r = fb; fb = fd; fd = r; }
    if (fa < fb) { int3 q = a; a = b; b = q; float r = fa; fa = fb; fb = r; }
    float3 v = agx_node(i0) * (1.0 - fa) + agx_node(i0 + a) * (fa - fb)
             + agx_node(i0 + a + b) * (fb - fd) + agx_node(i0 + 1) * fd;
    return pow(saturate(v), 2.4);
}

// W&M's matching saturation (eq. 26, their experiment against a 200 cd/m² reference): s(Y), Y cd/m²
float wm_saturation(float y) { return y / (y + 0.108); }

// Dithering before the 8-bit frame (2026-12-15; as Playdead's INSIDE, Gjøl & Svendsen GDC 2016, and
// most engines' last step): triangular noise of +-1 level (the sum of two uniform ones) added in sRGB,
// so a smooth gradient rounds as fine noise, not bands (the night sky, a light's fading edge on a flat
// wall). Fixed per pixel (no shimmer standing still; two shots of the same view diff cleanly), each
// channel its own; narrowed near 0 and 1 so black stays black and white white.
uint dither_hash(uint x) { // Wellons' lowbias32
    x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16;
    return x;
}
float3 dither(float3 v, uint2 px) {
    uint h1 = dither_hash(px.x + 65536u * px.y), h2 = dither_hash(h1), h3 = dither_hash(h2);
    uint3 u = uint3(h1, h2, h3); // six 16-bit uniforms: each channel the sum of two (triangular, -1..1)
    float3 n = (float3(u & 0xffffu) + float3(u.yzx >> 16)) / 65536.0 - 1.0;
    float3 room = min(1.0, min(v, 1.0 - v) * 255.0);
    return v + n * room / 255.0;
}
[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID, uint3 group: SV_GroupID, uint gi: SV_GroupIndex) {
    if (any(float2(id.xy) >= p.size.xy)) return;
    float4 h = hdr[id.xy];
    float3 c = h.rgb; { float t = max(c.r, max(c.g, c.b)); if (!(t <= 65504.0)) c = t > 0.0 && t < 1e30 ? c * (65504.0 / t) : min(c, 65504.0); } // the hue kept past half floats' top (2026-12-16; was min per channel: an orange turned yellow) // linear light times the exposure (the moon's disc can be inf in the half floats: inf times the white balance's negative terms had made NaN, a black moon)
    if (p.eye.w > 1.5) { frame_image[id.xy] = float4(c, 1.0); return; } // raw (ZSE_WORLD_STATS)
    if (p.eye.w > 0.5) {
        float4 k = prm[0];
        bool moon = h.a <= -5.0 && h.a > -32.0, sky = h.a > -30000.0 && !moon; // 2026-12-17: the moon's pixels -10 - its face
        // the sky's hidden share (haze and mist), and the fires' on it: 0 to 1 alone, below 0 both (scene_shade)
        float packed = sky && h.a < -32.0 ? -h.a / 64.0 : 0.0, octave = packed > 0.0 ? floor(log2(packed) + 1e-4) : 0.0;
        float hidden = !sky ? 0.0 : packed > 0.0 ? octave / 7.0 : saturate(h.a);
        // the Milky Way (lib/milky_way.slang, baked: left out of the HDR in the eye mode), as light
        if (sky && p.right.w > 0.0) {
            float2 uv = (2.0 * (float2(id.xy) + 0.5) - p.size.xy) / p.size.y;
            float3 d = normalize(p.fwd.xyz * p.fwd.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
            c += milky_way_map(d) * p.adapt.y * k.w * (1.0 - hidden); // (what the haze and mist hide, 2026-12-22)
            // // its own colour (2026-12-18, the user: the night light's tint removed)
        }
        // exposure: the scene's adapting luminance at 0.18 (scene-referred, AgX's centre), then AgX
        // times the exposure compensation (p.eye.x, 2^EV: world.odin's EXPOSURE_COMP_EV)
        float comp = p.eye.x > 0.0 ? p.eye.x : 1.0;
        float3 x = c * (RADIANCE_CD / p.adapt.y) * (0.18 / pow(10.0, p.adapt.x)) * comp;
        // the fires' share of the pixel's light (scene_shade's alpha: a surface -60000 + 25000 s, the sky
        // behind a flame packed with its hidden share); W&M faded out by it below. (AgX off there 2026-12-20, back the same day: the user)
        float fs = h.a <= -30000.0 ? saturate((h.a + 60000.0) / 25000.0) : packed > 0.0 ? saturate((packed * exp2(-octave) - 1.0) / 0.998) : 0.0;
        // 2026-12-20 (the user: the campfire exempt from the night's exposure): the fires' part exposed
        // for their own light (k.z, world/fire.odin's fire_meter_la), never brighter than the scene's
        float3 x0 = x, real = c * (RADIANCE_CD / p.adapt.y) * (1.0 - fs + fs * prm[1].w); // (cd/m², the fires' own weight taken back out)
        // the room by night (2026-12-23, world.odin's ROOM_EV): its light as calculated, on the display as it is, times
        // the menu's exposure, then AgX at the fires' strength on their part; in by where the eye stands, alone past the doorway
        float3 room = 0.0;
        if (prm[1].y > 0.0) {
            float3 y = real * prm[1].z;
            room = lerp(agx(y), saturate(y), fs * (1.0 - prm[1].x));
            if (prm[1].y >= 1.0) { frame_image[id.xy] = float4(dither(linear_to_srgb(saturate(room)), id.xy), 1.0); return; }
        }
        if (fs > 0.0 && k.z > 0.0) x *= 1.0 - fs + fs * min(1.0, pow(10.0, p.adapt.x) / comp / k.z);
        float3 a = agx(x);
        // 2026-12-20 (the user: "AgX at half or third strength, when applied to fire"): on the fires'
        // part AgX's picture mixed with the light shown as it is at prm[1].x, AgX's strength there
        // (world/fire.odin's FIRE_AGX)
        if (fs > 0.0 && prm[1].x < 1.0) a = lerp(a, saturate(x), fs * (1.0 - prm[1].x)); // (2026-12-20: the plain display, each channel clipped: bright orange goes yellow, then white, as a camera's; was its hue kept past white, which never whitened)
        // W&M's night step: AgX's picture times what the eye loses at the scene's light against
        // daylight (1 by day), by the pixel's real luminance; then the saturation (eq. 25): each
        // channel's ratio to the luminance to the power s(Y) / s(Y at the photopic reference)
        float ys = luminance_of(x0) * pow(10.0, p.adapt.x) / (0.18 * comp) * (p.eye.y > 0.0 ? p.eye.y : 1.0); // the pixel's real luminance (cd/m²); at night the anchor's (world.odin: the held sky undimmed)
        // 2026-12-20 (the user: W&M off for the campfire, flame and street): faded out by fs as well
        float ns = pow(night_step(ys), 1.0 - fs);
        float ya = luminance_of(a);
        float yrel = ya * ns;
        c = a * ns;
        float e = wm_saturation(ys) / wm_saturation(ys * prm[4].x);
        float es = lerp(sky ? lerp(1.0, e, hidden) : e, 1.0, fs); // (the haze and mist before the sky fade as those before the houses, 2026-12-22)
        // // 2026-12-18 (the user: "keep colour out of fade"): the sky (and the Milky Way on it) keeps its colour; the stars' paint below still fades
        if (yrel > 0.0) c = yrel * (1.0 + (max(c / yrel, 0.0) - 1.0) * es); // 2026-12-16: Mantiuk et al. 2009's linear colour correction (straight to grey, the hue kept), was the power form (c / yrel)^e: a fading orange turned yellow, its blue near 0 staying low
        float top = max(c.r, max(c.g, c.b));
        if (top > 1.0) c /= top; // (only if the night's brightening lifts a strong colour past white)
        // (2026-12-18, the user: the brightest stars' colour paint removed: the stars carry their own colour in their light)
        // 2026-12-17 (the user: the disc not clipped to white): the moon's disc shown under white, its
        // mean at k.x of white (world.odin MOON_DISC_MEAN; 0.25 for a while, 13 Dec's), its face's
        // albedo on it, in its light's colour (prm[2].xyz, luminance 1)
        if (moon && k.x > 0.0) {
            float cov = 1.0; // its rim's share of the pixel: by angle, as light.slang draws it (a circle on the screen is not, off the view's centre)
            if (p.moon.w > 0.0) {
                float2 um = (2.0 * p.moon.xy - p.size.xy) / p.size.y, up = (2.0 * (float2(id.xy) + 0.5) - p.size.xy) / p.size.y;
                float3 dm = normalize(p.fwd.xyz * p.fwd.w + p.right.xyz * um.x - p.up.xyz * um.y);
                float3 dp = normalize(p.fwd.xyz * p.fwd.w + p.right.xyz * up.x - p.up.xyz * up.y);
                float rm = atan(2.0 * p.moon.z / (p.size.y * p.fwd.w)), px = 2.0 / (p.fwd.w * p.size.y);
                cov = saturate((rm - acos(min(dot(dm, dp), 1.0))) / px + 0.5);
            }
            float3 disc = k.x * (-h.a - 10.0) * prm[2].xyz;
            if (p.eye.z > 0.0) disc = max(disc, c); // in fog: under its brightness without, never under the air's before it
            c = lerp(c, disc, cov); // over the sky behind it (scene_shade: the disc's light out of the HDR)
            float tm = max(c.r, max(c.g, c.b));
            if (tm > 1.0) c /= tm;
        }
        if (p.up.w > 0.0) c += air_glow(id.xy) * (RADIANCE_CD * 0.18 / pow(10.0, p.adapt.x) * comp);
        if (prm[1].y > 0.0) c = lerp(saturate(c), room, prm[1].y);
        frame_image[id.xy] = float4(dither(linear_to_srgb(saturate(c)), id.xy), 1.0);
        return;
    }
    if (p.up.w > 0.0) c += air_glow(id.xy) * p.adapt.y;
    frame_image[id.xy] = float4(pbr_display(c, 1.0, p.adapt.w), 1.0);
}
