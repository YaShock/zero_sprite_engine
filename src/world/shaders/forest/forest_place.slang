// The rule's answer for each place about the eye, kept while it is near. counts.xy: the first place, z: places across, w: down; only the
// strip the eye has moved on by is made, or what a crater has changed
#include "push.slang"
#define FOREST_AT 0
#define FOREST_RULE
#include "forest.slang"
#include "land_ask.slang"
[[vk::binding(3, 0)]] [[vk::image_format("r32ui")]] RWTexture2D<uint> places;
[shader("compute")] [numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (id.x >= p.counts.z || id.y >= p.counts.w) return;
    int2 c = int2(p.counts.xy) + int2(id.xy);
    Tree t = tree_of(c);
    float dense = t.rank < pattern(t.at) ? dense_at(t.at) : 0.0;
    places[c & 1023] = t.rank < dense ? place_pack(c, t, which_tree(c, t, deep_at(t.at, dense))) : 0u;
}
