// The picture: needles, bark and the ground under the scene's sun and sky (lib/light.slang)
#include "wood.slang"
[[vk::binding(6, 0)]] ConstantBuffer<Light> light;
[[vk::binding(7, 0)]] StructuredBuffer<float4> sky_map;
[[vk::binding(8, 0)]] StructuredBuffer<float4> materials;
[[vk::binding(9, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> what_seen;
[[vk::binding(10, 0)]] Texture2D<float> deep;
[[vk::binding(11, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> sun_deep;
[[vk::binding(12, 0)]] RWStructuredBuffer<float4> sums;
[[vk::binding(13, 0)]] [[vk::image_format("rgba8")]] RWTexture2D<float4> frame_image;
#include "../lib/light.slang"
static const float PI = 3.14159265;

float lot(int2 c) { // whole numbers: the same from every side of a corner
    uint2 v = uint2(c) * 1664525u + 1013904223u;
    v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u; v.x += v.y * 1664525u;
    return float((v.x ^ (v.x >> 16u)) >> 8) / 16777216.0;
}
float noise(float2 x) {
    int2 c = int2(floor(x)); float2 f = x - float2(c), u = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(lot(c), lot(c + int2(1, 0)), u.x), lerp(lot(c + int2(0, 1)), lot(c + 1), u.x), u.y);
}
float mottled(float2 x) { return noise(float2(0.8 * x.x - 0.6 * x.y, 0.6 * x.x + 0.8 * x.y)) * 0.6 + noise(float2(0.28 * x.x + 0.96 * x.y, 0.28 * x.y - 0.96 * x.x) * 2.13 + 5.0) * 0.4; } // turned, so no squares show
// The sun's share that arrives: 8 looks at the shadow picture round the place, so far apart as the sun's own width spreads them
float sun_at(float3 x, float off, float2 px) {
    float3 v = x - wood.sun_ahead.xyz * off - wood.middle.xyz;
    float2 q = float2(dot(v, wood.sun_right.xyz), -dot(v, wood.sun_up.xyz)) / wood.middle.w * 0.5 + 0.5;
    float z = 0.5 - 0.5 * dot(v, wood.sun_ahead.xyz) / wood.sun_ahead.w, lit = 0.0, turn = grain(px) * 2.0 * PI;
    if (any(q < 0.0) || any(q > 1.0) || z <= 0.0) return 1.0;
    float texel = 2.0 * wood.middle.w / SHADOW;
    for (int i = 0; i < 8; i++) {
        float r = sqrt((float(i) + 0.5) / 8.0), a = turn + float(i) * 2.399963;
        int2 t = int2(q * SHADOW + float2(cos(a), sin(a)) * r * max(0.035 / texel, 1.0));
        float s = asfloat(sun_deep[clamp(t, 0, int(SHADOW) - 1)]);
        lit += s > z + 0.02 / (2.0 * wood.sun_ahead.w) ? 0.0 : 1.0;
    }
    return lit / 8.0;
}
float sky_by_height(Kind K, float u, float dense) { // beside a trunk
    float q = clamp(u * 32.0 - 0.5, 0.0, 30.999);
    int i = int(q), j = i + 1;
    float f = q - float(i);
    return lerp(lerp(K.alone[i / 4][i % 4], K.alone[j / 4][j % 4], f), lerp(K.among[i / 4][i % 4], K.among[j / 4][j % 4], f), dense);
}
// A needle, thinner than a pixel: round, matte. What the eye sees of it is the mean over its visible side; c: the cosine between
// sun and eye about it
float round_lit(float c) { float a = acos(clamp(c, -1.0, 1.0)); return 0.25 * ((PI - a) * c + sin(a)); }

[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    float2 size = p.size_time.xy;
    if (any(float2(id.xy) >= size)) return;
    float2 uv = (2.0 * (float2(id.xy) + 0.5 + float2(p.right.w, p.up.w)) - size) / size.y;
    float3 ray = p.forward.xyz * p.forward.w + p.right.xyz * uv.x - p.up.xyz * uv.y, d = normalize(ray), v = -d, L = light.sun.xyz, col;
    uint what = what_seen[id.xy];
    if (what != 0u) {
        float z = NEAR / deep[id.xy];
        float3 x = p.eye.xyz + ray * (z / p.forward.w);
        float px = pixel_at(z);
        if ((what & (IS_TWIG | IS_GRASS)) == IS_GRASS) { // all it needs is in what was drawn
            Grass_Lit k = grass_blade(wood.grass, what, float3(0, 1, 0), v, L, px, grass_stands(wood.grass, z, 0.5 * p.forward.w * size.y, abs(d.y)));
            col = k.sun * light.sun_light.rgb / PI * sun_at(x, 0.02, float2(id.xy)) + k.sky * pbr_sh(float3(0, 1, 0), 0);
        } else if ((what & IS_TWIG) != 0u) {
            uint e = what & ~IS_TWIG;
            Tree t = trees[e >> 14];
            Kind K = wood.kinds[t.what.w];
            Twig w = twigs[t.what.x + (e & 16383u)];
            float3 along = turned(t, w.along.xyz), face = turned(t, w.face.xyz), across = cross(face, along), r = (x - placed(t, w.at.xyz)) / t.at.w;
            float4 n = needles_at(K, float2(dot(r, along), dot(r, across)), uint(w.along.w), px);
            float3 way = normalize(along * n.x + across * n.y + face * n.z + along * 1e-3);
            float2 open2 = float2(frac(w.face.w), floor(w.face.w) / 1000.0);
            float open = lerp(open2.x, open2.y, t.turn.z) * (K.more.y > 0.0 ? sky_by_height(wood.kinds[0], 0.03, t.turn.z) : 1.0);
            float3 lp = L - way * dot(L, way), vp = v - way * dot(v, way);
            float sl = length(lp), c = dot(lp, vp) / max(sl * length(vp), 1e-4);
            float3 tint = 1.0 + float3(0.22, 0.15, 0.1) * w.at.w + float3(0.12, 0.04, 0.0) * (float(t.what.z) / 3.5 - 1.0);
            float sun = sun_at(x, 0.06, float2(id.xy));
            if (K.more.x > 0.0) { // flat: lit on the side one sees, or shining through from the other; far off, where many lie in a pixel, as leaves every way
                float3 f = along * n.x + across * n.y + face * n.z;
                float one = saturate(length(f) * 1.3 - 0.3);
                f = normalize(f + 1e-4);
                if (dot(f, v) < 0.0) f = -f;
                float cl = dot(f, L), g = dot(v, L);
                float2 w = lerp(float2(0.32 + 0.18 * g, 0.32 - 0.18 * g), float2(max(cl, 0.0), max(-cl, 0.0)), one);
                float3 h = normalize(v + L);
                float gloss = 0.05 * one * pow(saturate(dot(f, h)), 24.0) * step(0.0, cl) * 4.0;
                col = light.sun_light.rgb / PI * sun * ((K.needles.rgb * w.x + K.through.rgb * w.y) * tint + gloss);
                col += (K.needles.rgb * pbr_sh(normalize(lerp(v, f, one)), 0) + K.through.rgb * pbr_sh(-normalize(lerp(v, f, one)), 0)) * tint * open;
            } else {
            col = light.sun_light.rgb / PI * sun * sl * (K.needles.rgb * round_lit(c) + K.through.rgb * round_lit(-c)) * tint;
            col += K.needles.rgb * tint * pbr_sh(normalize(vp + 1e-4), 0) * open;
            }
        } else {
            uint e = what - 1u;
            Tree t = trees[e >> 14];
            Kind K = wood.kinds[t.what.w];
            Limb l = limbs[t.what.y + (e & 16383u)];
            float3 a = placed(t, l.a.xyz), b = placed(t, l.b.xyz), way = b - a;
            float s = saturate(dot(x - a, way) / dot(way, way)), r = lerp(l.a.w, l.b.w, s) * t.at.w;
            float3 o = (x - a - way * s) / max(r, 1e-4);
            float3 side = normalize(cross(normalize(way), d)), front = normalize(cross(side, way));
            if (dot(front, d) > 0.0) front = -front;
            float q = clamp(dot(o, side), -1.0, 1.0);
            float3 n = normalize(side * q + front * sqrt(1.0 - q * q));
            float h = (x.y - t.at.y) / t.at.w, u = h / t.turn.w;
            // bark: grey plates running up at the foot, thin and orange higher
            float round_ = atan2(n.z, n.x), high = smoothstep(0.22, 0.5, u + 0.08 * (noise(float2(round_ * 1.3 + float(e >> 14), h * 0.6)) - 0.5));
            float3 bark = lerp(K.bark_low.rgb, K.bark_high.rgb, high);
            if (r > 0.03) {
                float detail = saturate(1.5 - px / 0.02);
                float ridge = noise(float2(round_ * r * 38.0 + 60.0 * float(e >> 14), h * 7.0)) * 0.65 + noise(float2(round_ * r * 80.0, h * 16.0)) * 0.35;
                bark *= lerp(0.92, lerp(0.45, 1.25, smoothstep(0.25, 0.6, ridge)), detail * (1.0 - 0.6 * high));
            } else bark = lerp(K.bark_low.rgb * 0.8, bark * 0.8, 0.5);
            if (K.more.x > 0.0) { // a birch: white, with short dark lines across; black and torn at its foot; its thin branches brown
                float own = float(e >> 14) * 17.0, white = smoothstep(0.02, 0.05, r), low = 1.0 - smoothstep(0.25, 2.2, h + 1.6 * (noise(float2(round_ * 1.9 + own, h * 1.1)) - 0.5));
                float near_ = saturate(1.5 - px / 0.012);
                float line_ = smoothstep(0.70, 0.78, noise(float2(round_ * r * 9.0 + own, h * 46.0))) * 0.75, scar = smoothstep(0.80, 0.86, noise(float2(round_ * r * 6.0 + own + 9.0, h * 5.0)));
                float torn = smoothstep(0.35, 0.6, noise(float2(round_ * r * 26.0 + own, h * 5.0)));
                float3 skin = K.bark_high.rgb * (0.86 + 0.2 * noise(float2(round_ * 2.0 + own, h * 1.7)));
                skin = lerp(skin, K.bark_low.rgb, max(line_ * near_ + 0.1 * (1.0 - near_), scar));
                skin = lerp(skin, K.bark_low.rgb * lerp(0.5, 1.1, torn), saturate(low * 1.2 - 0.35 * torn));
                bark = lerp(float3(0.085, 0.052, 0.036), skin, white);
            }
            float sun = sun_at(x, 0.02 + 0.5 * r, float2(id.xy));
            col = pbr_direct(n, v, L, light.sun_light.rgb * sun, 1.0, bark, 0.9, 0.0, 0.04);
            col += pbr_ambient(n, v, 0, bark, 0.9, 0.0, 0.04, sky_by_height(K, u, t.turn.z) * (K.more.y > 0.0 ? sky_by_height(wood.kinds[0], 0.03, t.turn.z) : 1.0));
        }
    } else if (d.y < 0.0 && wood.grass.green.w > 0.0) { // the ground of a meadow
        Grass g = wood.grass;
        float t = -p.eye.y / d.y, px = pixel_at(t * dot(d, p.forward.xyz));
        float3 x = p.eye.xyz + d * t;
        float wide = px / max(-d.y, 0.02);
        float side = wood.litter.w - max(abs(x.x), abs(x.z)), there = saturate(0.7 * side - 1.6 * grass_noise(x.xz * 1.1) + 0.6);
        float stands = grass_stands(g, t, 0.5 * p.forward.w * size.y, abs(d.y));
        Grass_Lit k = grass_ground(g, float3(0, 1, 0), v, L, stands, grass_patch(g, x.xz, wide), grass_fine(x.xz, wide));
        grass_tufts(g, k, x.xz, px, max(-d.y, 0.02), normalize(d.xz + 1e-4), stands, L);
        col = k.sun * light.sun_light.rgb / PI * sun_at(x, 0.02, float2(id.xy)) + k.sky * pbr_sh(float3(0, 1, 0), 0);
        if (there < 1.0) col = lerp(pbr_direct(float3(0, 1, 0), v, L, light.sun_light.rgb, 0.3, wood.litter.rgb, 0.95, 0.0, 0.04) + wood.litter.rgb * pbr_sh(float3(0, 1, 0), 0), col, there);
    } else if (d.y < 0.0) { // the ground: needles and moss
        float t = -p.eye.y / d.y;
        float3 x = p.eye.xyz + d * t;
        float px = t * 2.0 / (p.forward.w * size.y) / sqrt(max(-d.y, 0.02));
        float inside = min(wood.litter.w - abs(x.x), wood.litter.w - abs(x.z)), dense = smoothstep(-4.0, 5.0, inside);
        float patches = mottled(x.xz * 0.45) * 0.65 + mottled(x.xz * 1.7 + 7.0) * 0.35 + 0.25 * (1.0 - dense);
        float fine = lerp(0.5, mottled(x.xz * 17.0), saturate(1.5 - px / 0.03));
        float3 a = lerp(wood.litter.rgb, wood.moss.rgb, smoothstep(0.44, 0.7, patches)) * (0.72 + 0.56 * fine);
        float3 n = normalize(float3(noise(x.xz * 1.1) - noise(x.xz * 1.1 + float2(0.3, 0)), 2.2, noise(x.xz * 1.1) - noise(x.xz * 1.1 + float2(0, 0.3))));
        col = pbr_direct(n, v, L, light.sun_light.rgb * sun_at(x, 0.02, float2(id.xy)), 0.3, a, 0.95, 0.0, 0.04);
        col += pbr_ambient(n, v, 0, a, 0.95, 0.0, 0.04, lerp(1.0, sky_by_height(wood.kinds[0], 0.0, 1.0), dense));
    } else col = sky_light(d);
    uint i = id.y * uint(size.x) + id.x;
    float3 sum = p.more.z == 0 ? display_value(col) : sums[i].rgb + display_value(col);
    sums[i] = float4(sum, 0.0);
    if (float(p.more.z) == p.size_time.w - 1.0) frame_image[id.xy] = float4(sum / p.size_time.w, 1.0);
}
