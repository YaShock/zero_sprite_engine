// The trees in the picture: every place about the eye asked. counts.xy: the first place, z: places across, w: down. Two lists: the near ones,
// drawn from their twigs, and those further off, from their pictures; in both while one goes over into the other
#include "push.slang"
#define FOREST_AT 0
#define FOREST_LAYER
[[vk::binding(3, 0)]] Texture2D<uint> canopy;
#include "land_ask.slang"
#include "forest.slang"
[[vk::binding(4, 0)]] Texture2D<uint> places;
[[vk::binding(5, 0)]] [[vk::image_format("r32f")]] RWTexture2D<float> tiles; // the furthest depth of each 8 x 8 pixels (unseen_tiles)
[[vk::binding(6, 0)]] RWStructuredBuffer<uint> args; // four draws: twigs, branches, trunks, pictures; the ninth, tenth: twigs and trunks of those under the eye
[[vk::binding(7, 0)]] RWStructuredBuffer<uint4> near_;
[[vk::binding(8, 0)]] RWStructuredBuffer<uint4> middle;
static const uint MOST_NEAR = 4096u, MOST_MIDDLE = 131072u; // (forest.odin's)
static const float FIRS_END = 82.0, FIRS_FAR = 340.0; // m: from three quarters of it on they thin out: the layer has risen before them (forest.odin's FOREST_WALL); at the wood's
// edges it has not: there they stand as far as this, and it is they who close the view into it from a meadow
float firs_end(float deep) { return lerp(FIRS_FAR, FIRS_END, smoothstep(0.1, 0.9, deep)); }
static const float UNDER_PX = 4.0; // under the eye twigs are drawn as far off as this, pixels a metre
void one(uint2 c, uint v, float2 at, bool fir) {
    float2 rough = at - p.eye.xz;
    float order = 1.0 - (float((v >> 16) & 63u) + part(mix2(uint2(c) + 77u).x)) / 64.0; // the smallest leave first
    if (fir ? length(rough) > FIRS_FAR : order >= 1.25 * still(float3(rough.x, 0.0, rough.y), 0.0)) return; // (gone wherever it stands: before anything is read for it)
    float2 size = p.size_time.xy;
    if (p.ground.x > 0.0) { // left or right of the picture whatever its height, by its corners (ground.x: forest.odin's looked_at)
        float2 f = normalize(p.forward.xz);
        if (abs(rough.x * f.y - rough.y * f.x) > (dot(rough, f) + 12.0) * p.ground.x + 12.0) return;
    }
    float4 over = canopy_at(at);
    float dense = over.y;
    if (!fir && order >= 1.25 * still(float3(rough.x, 0.0, rough.y), dense)) return; // (before asking for the ground there)
    float3 foot = float3(at.x, ground(at) - 0.05, at.y), to = foot - p.eye.xyz;
    uint2 m = mix2(mix2(mix2(uint2(c) + 77u) ^ 0x9e3779b9u) + 5u);
    float keep = fir ? stays(part(m.x), saturate(length(to) * 4.0 / firs_end(over.w) - 3.0)) : stays(order, 1.0 - still(to, dense)), near_by = fir ? 0.4 : 1.0; // (smaller: from its picture sooner)
    if (keep <= 0.0) return;
    Stand t = stand_of(uint4(asuint(foot), stand_pack(v, 1.0, false, dense)));
    float tall = t.tall * t.scale, r = 0.55 * tall + 1.0;
    // under the eye it is drawn from its twigs much further off: there its picture turns fastest as the eye flies over it (the user, 2026-12-29)
    float to_near = length(to), end = 0.5 * p.size_time.y * p.forward.w / UNDER_PX, below = forest.blown.w * max(-to.y - 0.5 * tall, 1.0), thin = 0.0;
    if (!fir && keep >= 1.0) thin = saturate((1.25 * min(4.0 * (1.0 - length(to.xz) / below), 5.0 * (1.0 - to_near / end)) - part(m.y ^ 0x5bd1e995u)) / 0.25);
    to.y += 0.5 * tall;
    float x = dot(to, p.right.xyz), y = -dot(to, p.up.xyz), z = dot(to, cross(p.up.xyz, p.right.xyz));
    if (z < -r) return;
    if (z > 2.0 * r) {
        float2 a = float2(x, y) - r, b = float2(x, y) + r;
        float f = 0.5 * size.y * p.forward.w;
        float2 lo = 0.5 * size + f * min(a / (z - r), a / (z + r)) - 1.0, hi = 0.5 * size + f * max(b / (z - r), b / (z + r)) + 1.0;
        if (any(hi < 0.0) || any(lo > size)) return;
        int2 l = int2(max(lo, 0.0)) / 8, h = int2(min(hi, size - 1.0)) / 8;
        if (all(h - l < 6)) {
            float far_ = 1.0;
            for (int j = l.y; j <= h.y; j++) for (int i = l.x; i <= h.x; i++) far_ = min(far_, tiles[int2(i, j)]);
            if (NEAR / (z - r) < far_ * 0.998) return;
        }
    }
    float full = keep < 1.0 ? 0.0 : saturate((1.25 * (forest.steps.y * near_by - to_near) / ((forest.steps.y - forest.steps.x) * near_by) - part(m.y)) / 0.25);
    uint n;
    if (thin > 0.0 && full < 1.0 && (full == 0.0 || thin > 0.5)) {
        InterlockedAdd(args[33], 1u, n);
        if (n < MOST_THIN) {
            near_[FIRST_THIN + n] = uint4(asuint(foot), stand_pack(v, full > 0.0 ? full : thin, full > 0.0, dense));
            InterlockedAdd(args[37], 1u);
            if (full > 0.0) thin = 1.0;
        } else { InterlockedMin(args[33], MOST_THIN); thin = 0.0; }
    } else thin = 0.0;
    if (full > 0.0) {
        InterlockedAdd(args[1], 1u, n);
        if (n < MOST_NEAR) {
            near_[n] = uint4(asuint(foot), stand_pack(v, full, false, dense));
            InterlockedAdd(args[5], 1u); InterlockedAdd(args[9], 1u);
        } else InterlockedMin(args[1], MOST_NEAR);
    }
    if (full < 1.0 && thin < 1.0) {
        full = max(full, thin);
        InterlockedAdd(args[13], 1u, n);
        if (n < MOST_MIDDLE) middle[n] = uint4(asuint(foot), stand_pack(v, full > 0.0 ? full : keep, full > 0.0, dense, sea_at(foot - p.eye.xyz, dense, over.w) >= 1.0));
        else InterlockedMin(args[13], MOST_MIDDLE);
    }
}
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    int2 c = int2(p.counts.xy) + int2(id.xy);
    uint v = places.Load(int3(c & 1023, 0));
    if (v != 0u) one(uint2(c), v, place_at(c, v), false);
    // the young firs of this place, up to three, by rule and only near the eye: no map of their own
    float2 middle_ = (float2(c) + 0.5) * STEP;
    if (!firs() || length(middle_ - p.eye.xz) > FIRS_FAR + STEP) return;
    float4 h_ = canopy_at(middle_);
    if (length(middle_ - p.eye.xz) > firs_end(h_.w) + STEP) return;
    float share = thicket(middle_, h_.y);
    if (share <= 0.0) return;
    for (uint k = 0u; k < 3u; k++) {
        uint2 h = mix2(uint2(c) * 3u + uint2(k * 7919u + 313u, k)), m = mix2(h ^ 0x9e3779b9u);
        if (part(m.x) >= share) continue;
        float2 at = (float2(c) + float2(part(h.x), part(h.y))) * STEP;
        if (v != 0u && length(at - place_at(c, v)) < 0.9) continue;
        one(uint2(c) + (k + 1u) * 4099u, (m.y >> 26) << 16 | ((m.y >> 8) & 15u) << 22 | (FIR + (m.y & 1u)) << 26, at, true);
    }
}
