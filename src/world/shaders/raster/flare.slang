// The sun in a camera's lens (2026-12-28): its light thrown back and forth between the glasses, seen as faint discs on the line from it
// through the picture's middle (sprites, as John Chapman and Unity advise for a light whose place is known; no search through the picture).
// Each a square of its own over the finished picture, after the upscaler (they stand on the glass, not in the scene: no trails). How much of
// the sun is free is asked here, once a corner. Any light may use it: world.odin's flare_draw gives its place, colour and strength
struct Push {
    float4 sun;    // xy: where on the picture (-1 .. 1 down it, x by its shape), z: strength, w: how wide the light is asked about (drawn pixels)
    float4 colour; // the light's, its brightest 1; w: the picture's width over its height
    float4 drawn;  // the drawn picture's size, zw: 1 / the size of the image it lies in
};
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] StructuredBuffer<uint4> vis;
[[vk::binding(1, 0)]] Sampler2D<float4> hdr; // a: the sky's share that haze and mist hide
static const int GHOSTS = 9;
// x: where (1 at the sun, 0 the middle, -1 as far on the other side), y: its radius (half heights), z: strength, w: 0 a glow, 1 a disc, 2 a ring in the rainbow's colours
static const float4 GHOST[GHOSTS] = {
    float4(1.0, 0.8, 0.18, 0), float4(0.62, 0.045, 0.11, 1), float4(0.42, 0.022, 0.16, 1), float4(0.2, 0.075, 0.07, 1), float4(-0.22, 0.035, 0.15, 1),
    float4(-0.4, 0.11, 0.07, 1), float4(-0.62, 0.05, 0.12, 1), float4(-0.95, 0.2, 0.06, 1), float4(-1.3, 0.5, 0.11, 2) };
static const float3 TINT[GHOSTS] = { // (the coatings on the glasses)
    float3(1.0, 0.86, 0.66), float3(1.0, 0.72, 0.4), float3(0.6, 1.0, 0.7), float3(0.55, 0.75, 1.0), float3(0.5, 1.0, 0.8),
    float3(1.0, 0.6, 0.45), float3(0.7, 0.65, 1.0), float3(0.45, 0.85, 1.0), float3(1, 1, 1) };
struct VOut { float4 pos : SV_Position; float2 at : AT; nointerpolation float3 light : LIGHT; nointerpolation uint form : FORM; };

float free_() { // how much of the light nothing stands before
    float2 c = 0.5 * (float2(p.sun.x / p.colour.w, p.sun.y) + 1.0) * p.drawn.xy;
    float n = 0.0;
    for (int k = 0; k < 48; k++) {
        float r = sqrt((float(k) + 0.5) / 48.0) * p.sun.w, a = 2.3999632 * float(k);
        float2 q = c + r * float2(cos(a), sin(a));
        if (any(q < 0.0) || any(q >= p.drawn.xy)) continue;
        if (vis[uint(q.y) * uint(p.drawn.x) + uint(q.x)].y != 0xffffffffu) continue;
        float h = hdr.SampleLevel((floor(q) + 0.5) * p.drawn.zw, 0.0).a;
        n += 1.0 - (h > 0.0 ? saturate(h) : 0.0);
    }
    n /= 48.0;
    float2 edge = 1.0 - abs(float2(p.sun.x / p.colour.w, p.sun.y)); // (it goes as the light nears the picture's edge, not at once)
    return n * n * smoothstep(0.0, 0.12, min(edge.x, edge.y));
}
[shader("vertex")]
VOut vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    static const float2 Q[6] = { float2(-1, -1), float2(1, -1), float2(1, 1), float2(-1, -1), float2(1, 1), float2(-1, 1) };
    VOut o;
    float4 g = GHOST[iid];
    float s = p.sun.z * free_() * g.z;
    o.at = Q[vid];
    float2 at = p.sun.xy * g.x + o.at * g.y;
    o.pos = s < 0.002 ? float4(0, 0, -1, 1) : float4(at.x / p.colour.w, at.y, 0.5, 1.0);
    o.light = s * TINT[iid] * p.colour.rgb;
    o.form = uint(g.w);
    return o;
}
[shader("fragment")]
float4 fs_main(VOut i) : SV_Target {
    float r = length(i.at), v;
    float3 c = i.light;
    if (i.form == 0u) { // round the light: a glow, with the faint rays of the iris' blades
        float a = atan2(i.at.y, i.at.x);
        v = pow(saturate(1.0 - r), 3.0) * (0.75 + 0.25 * cos(a * 14.0 + 0.6) * smoothstep(0.02, 0.2, r));
    } else if (i.form == 1u) { // the iris itself: seven blades, nearly round, a little brighter at its rim
        float a = atan2(i.at.y, i.at.x) + 0.3, step_ = 0.8975979, k = r * lerp(1.0, cos(a - step_ * round(a / step_)) / 0.95, 0.7);
        v = (1.0 - smoothstep(0.86, 0.98, k)) * lerp(0.55, 1.0, k * k);
    } else {
        float k = (r - 0.8) / 0.16;
        v = saturate(1.0 - k * k) * smoothstep(0.1, 0.9, 0.5 - 0.5 * dot(normalize(i.at + 1e-4), normalize(-p.sun.xy + 1e-4))); // (only its half towards the light)
        c *= saturate(1.0 - abs(k - float3(0.55, 0.0, -0.55)) * 1.3);
    }
    float grain = frac(52.9829189 * frac(dot(i.pos.xy, float2(0.06711056, 0.00583715)))) - 0.5;
    return float4(max(c * v + grain / 255.0 * step(0.001, v), 0.0), 0.0);
}
