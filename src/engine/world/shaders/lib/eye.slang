// E3i: the eye (eye_apply; the glare, E4a, removed 2026-12-15: nme/shelved/glare): the
// frame as an adapted eye sees it, after the shading wrote its light (times the camera's exposure) to
// an HDR image: the picture's meter, the compensation curve, AgX, W&M's night step, sRGB
// (eye_apply.slang; nme/LIGHT_CURVE.md). The moving adaptation and the local adaptation are shelved
// (nme/shelved). Modes: 0 the camera, 1 the eye, 2 raw (stats).
import glsl;
vec3 pbr_sh_coef(int sh, int i) { return vec3(0.0); } // pbr.glsl asks for it; the eye uses only its display
#include "pbr.glsl"

struct EyePush {
    float4 size;  // xy: the frame's size; zw: the map's
    float4 adapt; // x: log10 of the eye's adapting luminance (cd/m²); y: the exposure; z: the night's share; w: tone (0 linear, 2 Filmic)
    float4 eye;   // x: the exposure compensation (2^EV: the curve's and EXPOSURE_COMP_EV); y: 2^-night_ev (the night step read at the anchor's light); z: 1 with haze or mist; w: mode
    float4 moon;  // the moon on the screen: x, y, its radius (pixels); w 1 when up and in front
    float4 fwd;   // the camera (eye_apply's Milky Way): forward, w its focal length
    float4 right; // w: 1 the Milky Way drawn here (the eye's stars on)
    float4 up;
};
[[vk::push_constant]] ConstantBuffer<EyePush> p;

static const float RADIANCE_CD = 31830.989; // cd/m² a W/m²/sr (as lux a W/m²: src/engine/world/shade LUX_PER_UNIT; was 10,132, π too few)

float luminance_of(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
