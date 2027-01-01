// A blade's points and the 27 bits all its light is worked out from (lib/grass.slang's grass_blade): a strip in three PARTS that bends over, in two, or
// one triangle. Turned to the eye, never thinner than about a pixel. The includer names GRASS (the numbers), clip_of, pixel_at, p.eye, p.forward
struct Blade { float3 at; float2 up_across; uint what; };
static const uint BLADE_POINTS = 6u * PARTS - 3u;
Blade blade_point(uint4 b, uint corner) { // b: grass_cell.slang's
#if PARTS == 3
    static const float2 Q[15] = { float2(-1, 0), float2(1, 0), float2(1, 0.4), float2(-1, 0), float2(1, 0.4), float2(-1, 0.4),
        float2(-1, 0.4), float2(1, 0.4), float2(1, 0.74), float2(-1, 0.4), float2(1, 0.74), float2(-1, 0.74), float2(-1, 0.74), float2(1, 0.74), float2(0, 1) };
#elif PARTS == 2
    static const float2 Q[9] = { float2(-1, 0), float2(1, 0), float2(1, 0.55), float2(-1, 0), float2(1, 0.55), float2(-1, 0.55), float2(-1, 0.55), float2(1, 0.55), float2(0, 1) };
#else
    static const float2 Q[3] = { float2(-1, 0), float2(1, 0), float2(0, 1) };
#endif
    float2 q = Q[corner];
    float turn = (float(b.w & 127u) / 127.0 - 0.5) * 6.2831853, lean = float((b.w >> 7) & 15u) / 15.0, tall = float(b.w >> 23) / 511.0, fade = float((b.w >> 18) & 31u) / 31.0, s = q.y;
    bool stalk = ((b.w >> 15) & 7u) == 7u;
#if PARTS == 1
    if (stalk) { s = q.y = 1.0 - q.y; } // its head up
#endif
    float3 way = float3(cos(turn), 0, sin(turn)), foot = asfloat(b.xyz);
    float3 at = foot + tall * (way * (lean * s * s) + float3(0, s * (1.0 - 0.45 * lean * lean * s), 0));
    float3 along = way * (2.0 * lean * s) + float3(0, 1.0 - 0.9 * lean * lean * s, 0), view = at - p.eye.xyz;
    float z = max(dot(view, p.forward.xyz), 0.05);
    float3 across = cross(along, view);
    float side = abs(dot(normalize(view), way)); // its flat side to the eye, or its edge
#if PARTS > 1
    float full = stalk ? (s > 0.5 ? 0.6 : 0.3) : (s > 0.7 ? 0.62 : s > 0.0 ? 1.0 : 0.8);
#else
    float full = stalk ? 0.5 : 1.0;
#endif
    float w = max(GRASS.blade.z * (0.45 + 0.55 * side) * full, GRASS.ends.z * pixel_at(z)) * min(2.0 * fade, 1.0);
    Blade o;
    o.at = at + across * (0.5 * w * q.x / max(length(across), 1e-5));
    o.up_across = float2(s, q.x);
    o.what = ((b.w >> 1) & 63u) << 9 | ((b.w >> 8) & 7u) << 15 | ((b.w >> 12) & 7u) << 18 | ((b.w >> 15) & 7u) << 21 | ((b.w >> 20) & 7u) << 24;
    return o;
}
uint blade_bits(uint what, float2 up_across) { return what | uint(saturate(up_across.x) * 63.0) | uint(saturate(up_across.y * 0.5 + 0.5) * 7.0) << 6; }
