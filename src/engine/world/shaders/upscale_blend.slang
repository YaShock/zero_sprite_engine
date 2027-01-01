// E5: per pixel of the frame, this frame's drawn picture (Lanczos 2 over the nine drawn pixels round it) blended
// into the picture built so far, fetched from where it was; that history first held to the colours seen round the
// pixel now, unless it is known to be right (lib/upscale.slang, upscale_prepare).
#include "lib/upscale.slang"

[[vk::binding(0, 0)]] Sampler2D<float4> low;      // the eye's picture of this frame, as the display takes it (sRGB)
[[vk::binding(1, 0)]] Sampler2D<float4> info; // upscale_prepare's
[[vk::binding(2, 0)]] Sampler2D<float4> before;   // the picture built so far; w: how long a thin shape's is kept
[[vk::binding(3, 0)]] [[vk::image_format("rgba16f")]] RWTexture2D<float4> now;
[[vk::binding(4, 0)]] ConstantBuffer<Upscale> u;
[[vk::binding(5, 0)]] Sampler2D<float4> fire_filtered; // fire_march's; under it the glow in the air

// YCoCg, times 4, 2 and 4: half the sums (this pass is bound by its arithmetic); all below is per axis, so the scale cancels
float3 to_ycc(float3 c) { float h = c.r + c.b; return float3(2.0 * c.g + h, c.r - c.b, 2.0 * c.g - h); }
float3 to_rgb(float3 c) { float h = 0.25 * (c.x - c.z), k = 0.5 * c.y; return float3(h + k, 0.25 * (c.x + c.z), h - k); }

float lanczos2(float d2) { // FSR's fit, of the distance squared
    d2 = min(d2, 4.0);
    float a = 0.4 * d2 - 1.0, b = 0.25 * d2 - 1.0;
    return (1.5625 * a * a - 0.5625) * (b * b);
}

// Catmull-Rom from five filtered reads (Jimenez 2016's: the corners left out)
float4 history(float2 uv) {
    float2 n = u.sizes.zw, p = uv * n, c = floor(p - 0.5) + 0.5, f = p - c;
    float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f), w12 = w1 + w2;
    float2 t0 = (c - 1.0) / n, t3 = (c + 2.0) / n, t12 = (c + w2 / w12) / n;
    float4 s = before.SampleLevel(float2(t12.x, t0.y), 0.0) * (w12.x * w0.y) + before.SampleLevel(float2(t0.x, t12.y), 0.0) * (w0.x * w12.y)
             + before.SampleLevel(t12, 0.0) * (w12.x * w12.y) + before.SampleLevel(float2(t3.x, t12.y), 0.0) * (w3.x * w12.y)
             + before.SampleLevel(float2(t12.x, t3.y), 0.0) * (w12.x * w3.y);
    return s / (w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y);
}

// 2026-12-27: averages are taken of the light, not of the display's values (their curve taken as a square): dark and lit specks
// average too dark in those, a tiled roof far away by a tenth
float3 to_light(float3 c) { return (u.flags.z & 2u) != 0u ? c * c : c; }
float3 to_shown(float3 c) { c = max(c, 0.0); return (u.flags.z & 2u) != 0u ? sqrt(c) : c; }

[shader("compute")]
[numthreads(8, 8, 1)]
void main(uint3 id: SV_DispatchThreadID) {
    if (any(float2(id.xy) >= u.sizes.zw)) return;
    float2 uv = (float2(id.xy) + 0.5) / u.sizes.zw, at = 0.5 * u.sizes.xy + (float2(id.xy) + 0.5 - 0.5 * u.sizes.zw) * (u.sizes.y / u.sizes.w); // (the drawn picture up to a pixel wider: world/upscale.odin's view_size)
    int2 last = int2(u.sizes.xy) - 1;
    int2 c = clamp(int2(floor(at - u.jitter.xy)), int2(0, 0), last); // the drawn pixel nearest it
    float4 f = info.Load(int3(c, 0));
    float kept = floor(f.z) / 15.0, grown = 1.0 + 0.2 * (frac(f.z) - 0.5), loose = frac(f.w);
    uint marks = uint(f.w);
    bool thin = (marks & 2u) != 0u, open_sky = (marks & 4u) != 0u, edge = (marks & 8u) != 0u, needles = (marks & 16u) != 0u;
    float2 back = uv + f.xy;
    if (any(back <= 0.0) || any(back >= 1.0)) kept = 0.0;
    float speed = length(f.xy * float2(3840.0, 2160.0)); // (FSR's measure: 4K pixels a frame)

    // this frame's: the narrower the kernel the surer the history
    float bias = min(u.sizes.w / u.sizes.y, 1.99), narrow = max(1.0, (1.0 + bias) * 0.3);
    bias = lerp(narrow, bias, kept);
    bias *= bias;
    float3 sum = 0.0, mean = 0.0, sq = 0.0, lo = 1e9, hi = -1e9;
    float wsum = 0.0;
    float2 o = float2(c) + 0.5 + u.jitter.xy - at;
    float3 ox = o.x + float3(-1.0, 0.0, 1.0), oy = o.y + float3(-1.0, 0.0, 1.0);
    ox *= ox; oy *= oy;
    float3 bx = exp(-2.3 * ox), by = exp(-2.3 * oy); // (the box's weights, a product of the two ways' and 1 in sum)
    bx /= bx.x + bx.y + bx.z; by /= by.x + by.y + by.z;
    ox *= bias; oy *= bias;
    int3 qx = clamp(c.x + int3(-1, 0, 1), 0, last.x), qy = clamp(c.y + int3(-1, 0, 1), 0, last.y);
    // well inside a surface the five in a cross do (a history known to be right needs no closer hold); the corners at edges
    bool inside = kept > 0.95 && !edge && !thin && loose == 0.0;
    [unroll] for (int pass_ = 0; pass_ < 2; pass_++) { if (pass_ == 1 && inside) break;
    [unroll] for (int y = 0; y < 3; y++) [unroll] for (int x = 0; x < 3; x++) {
        if ((x != 1 && y != 1) != (pass_ == 1)) continue;
        float3 s = to_ycc(to_light(low.Load(int3(qx[x], qy[y], 0)).rgb));
        float w = lanczos2(ox[x] + oy[y]);
        float3 sb = s * (bx[x] * by[y]);
        sum += s * w; wsum += w;
        mean += sb; sq += s * sb;
        lo = min(lo, s); hi = max(hi, s);
    } }
    if (inside) { float k = 1.0 / (1.0 - (bx.x + bx.z) * (by.x + by.z)); mean *= k; sq *= k; }
    float3 dev = sqrt(abs(sq - mean * mean));
    if (kept <= 0.01) { // nothing to build on: a soft picture of this frame alone
        now[id.xy] = float4(to_shown(to_rgb(mean)), 0.0);
        return;
    }
    float3 here = wsum > 1e-3 ? clamp(sum / wsum, lo, hi) : mean;
    float weight = wsum > 1e-3 ? wsum * (0.74 / 16.0) * u.right0.w : 0.0;

    float4 h = all(f.xy == 0.0) ? before.Load(int3(id.xy, 0)) : history(back);
    h.rgb = max(h.rgb, 0.0);
    // the firelight's flicker since the last frame: on what it lights, and the glow in the air (light added: eye_apply)
    if (abs(grown - 1.0) > 0.0005) h.rgb = relit(min(h.rgb, 1.0), grown);
    if (u.up0.w > 0.0) {
        float2 half_ = floor((u.sizes.xy + 1.0) / 2.0);
        float4 g = fire_filtered.SampleLevel(float2(clamp(at.x * 0.5, 0.5, half_.x - 0.5), half_.y + clamp(at.y * 0.5, 0.5, half_.y - 0.5)) * u.fire_look.yz, 0.0);
        // (through the slope of the display's sRGB curve: a frame's change is small)
        h.rgb = max(h.rgb + g.rgb * (u.up0.w * (1.0 - g.a)) / max((0.9159 * h.rgb + 1.3643) * h.rgb, 1.0 / 12.92), 0.0);
    }
    float3 old = to_ycc(to_light(h.rgb));
    // a thin shape falls between the drawn pixels in some frames: its history outlives them; the open sky's
    // stars stay where they are on it, so its history is right as it is; an edge's, while it stands (nearly) still
    // (some frames see none of it round the pixel, and would hold its smooth step to one side's flat colour)
    bool slow = speed < 0.25;
    float lock = saturate(max(saturate(h.w) - (slow || thin ? 1.0 / 32.0 : 0.25), 0.0) + (thin || (edge && slow) ? 0.34 : 0.0)) * (1.0 - loose);
    if (u.flags.w == 2u) lock = 0.0; // the scene's light changed: every history held to this frame's
    if (needles) lock = slow ? 0.9 : 0.0; // (moving: needles and what is behind them are both among the nine, held to those; and never handed on: dotted trails on the sky)
    if (!thin) lock = min(lock, 0.9); // (and the light that comes in after it, or a lamp's, reaches the edges)
    float sure = (open_sky ? 1.0 : lock * (1.0 - saturate(speed / 20.0))) * kept;
    float strict = u.flags.w == 2u ? 1.0 : max(saturate(speed / 20.0), max(1.0 - kept, sqrt(loose)));
    float3 box = max(dev * float3(1.7, 1.0, 1.0) * lerp(3.0, 1.0, strict), 2e-6), off = (old - mean) / box;
    float len = length(off);
    if (len > 1.0) old = lerp(mean + off / len * box, old, sure);

    float trust = min(kept, lerp(kept, needles ? 0.6 : 0.15, saturate(speed / 0.5)));
    float3 c1 = lerp(old, here, saturate(weight / max(trust + weight, 1e-4)));
    now[id.xy] = float4(to_shown(to_rgb(c1)), needles ? 0.0 : lock);
}
