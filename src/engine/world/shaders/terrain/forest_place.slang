// The rule's answer for each place about the eye, kept while it is near (forest_shade's sharp layer asks it many times a pixel).
// p.more.x, y: the first place, the push's samples: places across; only the strip the eye has moved on by is made
#include "forest.slang"
[[vk::binding(1, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> place_out;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (float(id.x) >= p.samples) return;
    int2 c = p.more.xy + int2(id.xy);
    Tree t = tree_of(c);
    bool stands = t.rank < pattern(t.at) && t.rank < dense_at(t.at - float2(p.origin) * 1024.0);
    place_out[c & (PLACES - 1)] = stands ? place_pack(c, t) : 0u;
}
