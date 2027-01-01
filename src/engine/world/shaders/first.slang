// S0a test pass: sphere-traces a small scene (ground, box, ball) with a sun,
// soft shadow and sky, and writes display-encoded colour to the frame image.

struct Push {
    float4 size_time; // width, height, time, 0
    float4 eye;
    float4 forward;   // xyz, w = focal length
    float4 right;
    float4 up;
};
[[vk::push_constant]] ConstantBuffer<Push> p;

[[vk::binding(0, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;

static const float3 SUN = normalize(float3(0.5, 0.7, 0.3));

float sd_box(float3 q, float3 b) {
    float3 d = abs(q) - b;
    return length(max(d, 0.0)) + min(max(d.x, max(d.y, d.z)), 0.0);
}

float objects(float3 q) {
    return min(sd_box(q - float3(0, 1, 0), float3(1, 1, 1)) - 0.05,
               length(q - float3(2.4, 0.7, 0.6)) - 0.7);
}

float scene(float3 q) {
    return min(q.y, objects(q));
}

float3 normal_at(float3 q) {
    const float e = 1e-3;
    const float2 k = float2(1, -1);
    return normalize(k.xyy * scene(q + k.xyy * e) + k.yyx * scene(q + k.yyx * e) +
                     k.yxy * scene(q + k.yxy * e) + k.xxx * scene(q + k.xxx * e));
}

float soft_shadow(float3 o, float3 d) {
    float s = 1.0, t = 0.02;
    for (int i = 0; i < 48 && t < 20.0; i++) {
        float h = scene(o + d * t);
        s = min(s, 16.0 * h / t);
        if (s < 0.001) break;
        t += clamp(h, 0.02, 0.5);
    }
    return saturate(s);
}

float3 sky(float3 d) {
    return lerp(float3(0.55, 0.65, 0.8), float3(0.2, 0.35, 0.7), saturate(d.y));
}

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    float2 uv = (2.0 * (float2(id.xy) + 0.5) - size) / size.y;
    float3 d = normalize(p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y);
    float3 o = p.eye.xyz;

    // The ground is an exact plane hit, so it reaches the true horizon; a march
    // with a distance cap would end the ground on a circle (seen as a bent horizon).
    float t_ground = d.y < 0.0 ? -o.y / d.y : 1e30;
    float t_hit = -1.0;
    float t = 0.0;
    for (int i = 0; i < 160 && t < min(t_ground, 80.0); i++) {
        float h = objects(o + d * t);
        if (h < 1e-4 * max(t, 1.0)) { t_hit = t; break; }
        t += h;
    }
    bool ground = t_hit < 0.0 && t_ground < 1e30;
    if (ground) t_hit = t_ground;

    float3 col = sky(d);
    if (t_hit >= 0.0) {
        float3 q = o + d * t_hit;
        float3 n = ground ? float3(0, 1, 0) : normal_at(q);
        float3 albedo = ground ? float3(0.45, 0.42, 0.38) : float3(0.7, 0.55, 0.4);
        float sun = max(dot(n, SUN), 0.0) * soft_shadow(q + n * 1e-3, SUN);
        float3 light = 3.0 * sun * float3(1.0, 0.95, 0.85) + 0.6 * sky(n) * (0.6 + 0.4 * n.y);
        col = albedo * light;
        col = lerp(col, sky(d), 1.0 - exp(-0.004 * t_hit));
    }
    col = col / (1.0 + col);           // simple tone curve (placeholder for the shared one)
    col = pow(col, float3(1.0 / 2.2)); // display encoding
    frame_image[id.xy] = float4(col, 1.0);
}
