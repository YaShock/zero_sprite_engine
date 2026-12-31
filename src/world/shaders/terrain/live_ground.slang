// The ground that follows the walker and changes (lib/land.slang). Places are from p.origin (a step of 1024 m), near the eye.
struct Push {
    float4 size_time; // width, height; what is drawn begins and ends so far from the eye in plan (the far circle)
    float4 eye;       // w: the highest ground
    float4 forward;   // w: focal length
    float4 right;     // w, up.w: the pixel's place moved by so much (pixels)
    float4 up;
    int4 more;        // exact: first row; draws: the first in the list of tiles, of bundles; light: the far circle on, which of the
                      // picture's samples; the last ring's last point + 1, x and z (16 bits each); the haze in 1/1000 of a
                      // clear day's (16 bits), how far the air lets see, in 10 m (16 bits)
    int2 origin;      // in 1024 m
    float share;      // of layer 1
    float wave_t;     // seconds
    float2 wave_at;
    float wave_amp;   // m; 0: none
    float samples;    // a pixel
};
[[vk::push_constant]] ConstantBuffer<Push> p;
bool sea() { return (p.more.w & 0x8000) != 0; } // the lowest ground, 0, is water
int2 last_of() { return int2(p.more.z << 16 >> 16, p.more.z >> 16); }
float reach() { return float(uint(p.more.w) >> 16) * 10.0; }
static const float NONE_T = 1e30;
[[vk::binding(0, 0)]] Sampler2D<float> heights; // the layers side by side, ring under ring
#define LAND_EYE p.eye.xz
#define LAND_ORIGIN p.origin
#define LAND_LAST last_of()
#define LAND_SHARE p.share
#define LAND_WAVE float4(p.wave_at, p.wave_amp, p.wave_t)
#define LAND_REACH p.size_time.w
#include "../lib/land.slang"

float3 ray_of(float2 px) {
    float2 size = p.size_time.xy;
    float2 uv = (2.0 * (px + 0.5 + float2(p.right.w, p.up.w)) - size) / size.y;
    return normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
}
bool cut_off(float3 at) { float2 v = at.xz - p.eye.xz; float r = length(v); return r < p.size_time.z || r > p.size_time.w; }
static const float NEAR = 0.05;
float4 clip_of(float3 w) {
    float3 v = w - p.eye.xyz;
    float2 size = p.size_time.xy;
    float z = dot(v, p.forward.xyz);
    return float4(dot(v, p.right.xyz) * p.forward.w * size.y / size.x - 2.0 * p.right.w / size.x * z, -dot(v, p.up.xyz) * p.forward.w - 2.0 * p.up.w / size.y * z, NEAR, z);
}
// A house on the ground: where its middle stands (from p.origin), which way is up there, its turn
struct House { float4 at; float4 up; }; // at.w: the turn
void house_axes(House h, out float3 x, out float3 y, out float3 z) {
    y = h.up.xyz;
    x = normalize(cross(y, float3(-sin(h.at.w), 0, cos(h.at.w))));
    z = cross(x, y);
}
static const float3 HOUSE = float3(4.0, 4.0, 3.0); // half its length, its walls' height, half its depth
static const float ROOF = 3.0;
