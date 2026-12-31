// unseen.slang's first round put together without losing its order, nearest first (else what is hidden is drawn before what hides it:
// the maze 0.64 -> 1.19 ms). Each group of 64 shapes left its kept ones at its own place in `found` and how many in `counts`:
// step 0 (one group) turns the counts into places, step 1 copies them there.
struct Push { uint groups, step; };
[[vk::push_constant]] ConstantBuffer<Push> p;
[[vk::binding(0, 0)]] RWStructuredBuffer<uint> counts; // count << 24 in, then with the place in the lower bits
[[vk::binding(1, 0)]] StructuredBuffer<uint2> found;
[[vk::binding(2, 0)]] RWStructuredBuffer<uint2> list;
[[vk::binding(3, 0)]] RWStructuredBuffer<uint> args;

groupshared uint sums[64];

[shader("compute")]
[numthreads(64, 1, 1)]
void main(uint3 group: SV_GroupID, uint nr: SV_GroupIndex) {
    if (p.step == 0u) {
        uint each = (p.groups + 63u) / 64u, from = nr * each, to = min(from + each, p.groups), n = 0u;
        for (uint i = from; i < to; i++) n += counts[i] >> 24;
        sums[nr] = n;
        GroupMemoryBarrierWithGroupSync();
        uint at = 0u;
        for (uint j = 0u; j < nr; j++) at += sums[j];
        if (nr == 63u) args[1] = at + n;
        for (uint k = from; k < to; k++) { uint c = counts[k] >> 24; counts[k] = (c << 24) | at; at += c; }
    } else {
        uint c = counts[group.x];
        if (nr < (c >> 24)) list[(c & 0xffffffu) + nr] = found[group.x * 64u + nr];
    }
}
