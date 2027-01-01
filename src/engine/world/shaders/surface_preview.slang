// The surface preview (src/tools/surface_preview): a flat ground of one shared-library surface
// (src/engine/surface, here setts.glsl) under the scene file's sun and open sky, through the
// shared shading model (lib/light.slang). The frame is 2×2 panels, each its own camera (the
// views buffer), or one panel filling the frame (p.mode.x = 1..4).

struct Push {
    float4 size_time; // width, height, time, 0
    uint4 mode;       // x: 0 the 2×2 panels, 1..4 that panel alone
};
[[vk::push_constant]] ConstantBuffer<Push> p;

struct View {
    float4 eye;     // xyz, w: relief scale for this panel
    float4 forward; // xyz, w: focal length (1 / tan(fov/2))
    float4 right;
    float4 up;
};

[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
[[vk::binding(1, 0)]] StructuredBuffer<float4> materials; // material 0: the surface's base
[[vk::binding(2, 0)]] ConstantBuffer<Light> light;
[[vk::binding(3, 0)]] ConstantBuffer<Setts> setts;
[[vk::binding(4, 0)]] StructuredBuffer<View> views;
[[vk::binding(5, 0)]] StructuredBuffer<float4> sky_map; // E3f

#include "lib/light.slang"
#include "../../surface/setts.glsl"

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;

    // the panel and the pixel's place in it
    uint panel = p.mode.x - 1;
    float2 cell = size;
    float2 px = float2(id.xy) + 0.5;
    if (p.mode.x == 0) {
        cell = floor(size / 2.0);
        uint2 c = min(uint2(px / cell), uint2(1, 1));
        panel = c.y * 2 + c.x;
        px -= float2(c) * cell;
        if (any(px < 1.0)) { frame_image[id.xy] = float4(0, 0, 0, 1); return; } // a dark line between panels
    }
    View w = views[panel];
    float2 uv = (2.0 * px - cell) / cell.y;
    float3 d = normalize(w.forward.xyz * w.forward.w + w.right.xyz * uv.x - w.up.xyz * uv.y);
    float3 o = w.eye.xyz;

    float3 col;
    if (d.y < 0.0) {
        float t = -o.y / d.y;
        float3 P = o + d * t;
        // a pixel's footprint on the ground: its angle × distance, stretched a little by the slant
        // (its long side, 1/slant, faded the setts by 10 m: the ground went flat like fog; the 4th
        // root keeps them to ~20 m without visible aliasing in a still, 2026-12-11)
        float angle = 2.0 / (w.forward.w * cell.y);
        float fp = t * angle / pow(max(-d.y, 0.02), 0.25);
        float4 m0 = materials[0];
        float4 m1 = materials[1];
        Setts s = setts;
        s.shape.z *= w.eye.w;
        Surface f = setts_surface(s, P.xz, fp, m0.rgb);
        float3 n = normalize(float3(-f.slope.x, 1.0, -f.slope.y));
        float3 v = -d;
        col = pbr_direct(n, v, light.sun.xyz, light.sun_light.rgb, light.sun_light.w, f.albedo, f.roughness, m1.x, m1.y);
        col += pbr_ambient(n, v, 0, f.albedo, f.roughness, m1.x, m1.y);
    } else {
        col = sky_seen(d, 2.0 / (w.forward.w * cell.y));
    }
    frame_image[id.xy] = float4(display_value(col), 1.0);
}
