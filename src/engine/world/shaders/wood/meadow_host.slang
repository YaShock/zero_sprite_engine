// What the programs that make the meadow's map stand in: the preview (wood.slang) or, HILLS, the engine (src/engine/world/grass.odin), which has only the meadow in its block
#ifdef HILLS
#include "../lib/meadow_tile_first.slang"
#include "../lib/meadow.slang"
#include "../lib/meadow_tile.slang"
struct Push { float4 size_time, eye, forward, right, up; int4 more; }; // (wood.slang's)
[[vk::push_constant]] ConstantBuffer<Push> p;
struct Wood { Meadow meadow; };
[[vk::binding(0, 0)]] ConstantBuffer<Wood> wood;
#else
#include "wood.slang"
#endif
