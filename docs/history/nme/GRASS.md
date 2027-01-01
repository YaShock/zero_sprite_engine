# Grass and what else grows underfoot

> NME's design document, kept as written, with its measurements and history; paths are NME's ([`README.md`](README.md), "Now"). How the world renderer works now: section 6 of [`docs/ARCHITECTURE.md`](../../ARCHITECTURE.md).

Status (2026-12-30): **the combined grass, drawn from one map, is approved** ("Put it into the hills") **and stands in the hills** (`run_town.bat hills forest`), in place of the first grass and its tufts; approved there too. Preview: `run_wood.bat soft`.
The user's aims: cover rare-wood patches ("dents") and larger openings; be extra careful with cost, **cheaper than trees on the same patch**; perhaps later stand in for some of the forest's undergrowth.

| Step | What | State |
|---|---|---|
| 1 | A patch of meadow grass in the preview | built, approved |
| 2 | Flowers, clover | not begun |
| 3 | Into the hills: rare-wood patches and openings | built, before step 2 (the user: "Grass into the hills") |
| 4 | Whether the ferns and bilberries should take the same light | open |

**2026-12-30, the user: the technique must change.** It was made for a walker's angle only; from 10 m up it can look worse than what stands in for it. Grass from scratch, universal: any angle and height, top-down games too. "Every blade" below is therefore no reference for the look from above.

## Second search: grass for any angle (2026-12-30)

Why ours fails from above: its blades stand at random, evenly lit, casting no shadow on one another. From the side they overlap and that hides it; from above they average out to flat colour. No form between a blade and the 5 m colour patches.

- **Outerra** (a whole planet, ground to space): first a height map of the grass's own top (30 cm), then blades grown from it; past the blades (45 m) the same map is drawn as a low cover on the land. https://outerra.blogspot.com/2012/05/procedural-grass-rendering.html
- **SmartImposter** (a renderer on GitHub): 0.42 m of real blades pictured from 192 directions (height, colour, normal, sky seen; 85 MB), each pixel marched through the nearest picture; the picture from the sun is its shadow; real blades only to 4 to 30 m. 1.5 to 1.9 ms of ray tracing on an RTX 5080, 1080p: as it stands too dear for a GTX 1070. No outline against the sky. https://github.com/SamG-Coder/SmartImposter/pull/7
- **Habel 2007**: grass as upright slices traced in the pixel: cost by pixels, not by blades; its grid shows from straight above unless a level slice is added; no outline. https://www.cg.tuwien.ac.at/research/publications/2007/Habel_2007_IAG/Habel_2007_IAG-Preprint.pdf
- **Godot series, part 4**: far grass as one plane with a normal map taken from above, the light in it by angle. https://hexaquo.at/pages/grass-rendering-series-part-4-level-of-detail-tricks-for-infinite-plains-of-grass-in-godot/
- Forum practice for high cameras: clumps, blades laid over towards a steep look, ground in the grass's colour. https://forums.polycount.com/discussion/218138/good-looking-grass-viewed-from-above
- Unreal 5.7's voxels for far foliage: still experimental. https://dev.epicgames.com/documentation/en-us/unreal-engine/nanite-foliage
- Not to be had: Boulanger's grass thesis, Bruneton and Neyret's forests (both refused automatic readers); nothing found on the grass of Manor Lords, Anno, Diablo IV.

## The combined grass, cheap: one map instead of pictures (2026-12-30, approved in the preview, now in the hills)

- **One map** of the 6.4 m piece seen from straight above, 1024 x 1024, two layers, no light in it: colour and height; facing, dryness and how high the grass about it stands (`shaders/wood/map_make.slang`). Made again only when the recipe changes, not when the sun moves.
- **A pixel** (`shaders/lib/meadow_map.slang`) follows its ray down through the heights, 4 to 8 steps, and lights what it meets there and then: sun lost by depth, sky, light passed on. No directions, so nothing is laid over each other and no line shows between them.
- **A small table of mean colours** (`map_mean.slang`; again when the sun moves) keeps the brightness the same however coarsely the map is read, and is the plain tone far off.
- **Real blades** (`map_cells`, `map_near`): all within 4.5 m, then ever fewer to 22 m, as many as keep the picture as full; each at least most of a pixel wide. Over the last third of the way to where it leaves a blade fades (ever fewer of its pixels drawn; it neither grows nor thins), seed heads by 14 m. A blade whose neighbours have left shows its dark foot: that is lifted towards the grass's mean tone, and further on all of it takes that tone, so the last ones are no other than the map. In bunches of four, so cells far off cost little. Looked down on, they end at 10 m. (First they ended at 10 m everywhere: a line that went along with the walker.)
- **No pattern** (`lib/meadow_map_patch.slang`): every area of some 3 m has the piece moved and turned by quarters, borders dithered over 0.35 m. **Patches** some metres across: lush, taller, darker; dry, lower, paler; seed heads together. Read from the piece's own swells, some 12 times as wide, at three places whose differences are nought on average: no memory, the mean stays. From a pixel of 1 to 10 cm on they fade to a third, else they look like camouflage from high up.
- **Set by hand against every blade:** `MAP_BRIGHT` and a lift at flat angles, `MAP_SHADE`, `MAP_STAND`; the crowns of the few highest clumps get half the sun, else a pale speck shows that the piece comes again.

GTX 1070, 2176 x 1224, one sample, whole frame of the preview (an empty one: 0.27 ms):

| View | Every blade | 113 pictures (the clumped meadow) | One map |
|---|---|---|---|
| Walking | 47 to 54 ms | 1.4 | 1.3 |
| 10 m up | 47 to 54 | 1.0 | 0.7 |
| 25 m up | 47 to 54 | 0.8 | 0.6 |
| 100 m up | 47 to 54 | 0.5 | 0.5 |

- Memory, worked out: some 11 MB instead of 176 (the preview still holds the old buffers too).
- **Brightness from the feet to the horizon** (linear, by distance, over 24 places; the user saw a step near to far: from 4 m on it was 10 to 25 % too dark): now within 8 % of every blade from 2 to 40 m under the scene's sun, within 12 % with the sun behind; with a sun 12 degrees up within 10 % from 4 to 32 m, 19 % too bright at 2 m. From high up it is some 15 to 20 % brighter than every blade, whose far blades are single triangles and cover less.
- Mean colour otherwise within some 12 % of every blade; fine contrast 90 to 100 % of it walking, 70 to 90 % at 10 m, 60 to 90 % at 25 m, 35 to 60 % at 100 m: smoother than the real thing there.
- Motion (walk, sideways, climb, flight): walking and sideways about like every blade, climbing and flying clearly calmer. Filmed again with the patches and the thinning blades: the same.
- Also looked at: a sun 12 degrees up, the sun behind, straight down.
- Still to do, in the hills: slopes, trees' and houses' shadows, night, crests' outline; free what only the making needs (some 40 MB).

### In the hills (2026-12-30)

The preview and the engine run the same files (`lib/meadow_field.slang`: the ground's pixels; `lib/meadow_near.slang`: the blades near the eye); `world/grass.odin` makes the map at the start and frees what only the making needs (40 MB).

- **Slopes:** the look is sheared to the ground's slope, so the map stays the flat piece's; the sun's share by how it falls on that slope.
- **Light:** the grass gives what it sends back of the sun and of the sky apart; the engine puts its own shadows (houses, trees, hills) on the sun's, its own sky on the other. The campfire lights it by night as it lights the ground. N works the means out anew.
- **Grain at middle distance:** where a pixel is wider than a blade, how deep it lies in the others' shade jumps from pixel to pixel: there it is taken from the grass's top nearly evenly, the table of means corrects the brightness.
- **A pass of its own** (`forest/grass_field.slang`): inside scene_shade the same work took 1.45 ms, here 0.97; inside scene_resolve 1.2.
- **Beyond a pixel of 0.1 to 1.5 m** its own patches give way to the land's.

| View (GTX 1070, 2176 x 1224) | Without grass | With | | The first grass had |
|---|---|---|---|---|
| Walking, meadow of the hamlet | 9.1 ms | 10.8 | +1.7 | +1.5 |
| 12 m up | 10.8 | 11.6 | +0.8 | +1.3 |
| Over the forest, a clearing below | 8.5 | 9.1 | +0.6 | |

Of the 1.7: the map 0.97, the near blades 0.28 to draw and some 0.4 to light. 13 MB on the card.

Known: moving fast, fine blades within 2 to 3 m break into dots for a frame at a time under the upscaler, as twigs do; neither their width nor how the upscaler takes them changed it. The outline of a hilltop far off is the ground's: no blades stand on it beyond 22 m.

## The combined grass (2026-12-30, every blade drawn; look approved the same day: "the best and most universal approach with least issues")

The user: the first grass "still has the best grass quality and soft, pleasant looking feel", but only at the walking angle; combine the two. And: doubts about drawing distance from pictures at all; to be examined again after this. So nothing here was pictured from many sides.

- **Why the first grass is good only from the side:** its beauty runs up the blade: light tips over a dark foot, seen through many layers. From above one sees tips only, all as bright, which average out to flat colour.
- **Recipe** `../shared/object/meadow_soft.json`, the same rule as the clumped meadow (`lib/meadow.slang`): the first grass's thin blades and one green, on wide low swells (0.6 m apart, 0.30 to 0.42 m high, 0.24 between), leaning together in swirls of 2.2 m; hardly any tufts.
- **Soft shadows** (`soft` in the recipe): the sun's picture read over 7 cm, 0.9 as dark; a blade darkens with depth, no blade draws a line on another. Recipes without it stay sharp.
- `run_wood.bat soft`, G; pictures: `NME_W=rise NME_W_TREE=soft NME_W_WAY=Meadow build/wood.exe`. 47 to 54 ms, 32 to 38 M blades: a reference for the look, no way to draw it.

**What the marked line in the cheap meadow was:** the pictures' directions are up to 25 degrees apart seen steeply; where several are laid over each other the contrast given back is too much (clumps stand out 30 to 40 % more), where one is read alone it is right. Less given back, more steep rows, fewer flat ones; not done.

## The new grass, steps 2 and 3: cheap (2026-12-30, in the preview, waiting for the user's eye in motion)

The user on step 1: the look is "completely realistic", the cost "absurdly high" for a side-dish: "Cost must be in proportion to it."

- **One piece, 6.4 m across, that goes round** (`shaders/lib/meadow_tile.slang`): its 48,000 blades grown once, pictured from 113 directions (seven rows of 16 from 4 to 67 degrees up, one from straight above) with their light and shadows; 512 x 512 each, with smaller copies. Again when the sun or the recipe changes.
- **A pixel** (`lib/meadow_seen.slang`) looks down through the heights seen from above to where its ray meets the grass, in 4 to 14 steps, only where clumps can be told; then reads the pictures nearest its direction there. The number of blades no longer matters.
- **Real blades** only within 5 to 11 m, straight from the piece's list, each leaving over its own picture; their shadow from one picture of the piece from the sun. None from some 12 m up.
- **Repeating** is hidden by moving the piece every 3 m or so, with borders that run between the blades, and by an even mix in it.
- **Learnt:** pictures laid over each other lose contrast; it is given back only where they miss each other by a pixel or more, else patches travel with the camera. Seen flat, pictures as flat need the height to a millimetre: those from 16 degrees up are read there and their tone put right.

GTX 1070, 2176 x 1224, one sample, whole frame of the preview (an empty one: 0.27 ms):

| View | Every blade | New | The first grass, as in the hills |
|---|---|---|---|
| Walking | 49 ms | 1.4 | 1.6 |
| 10 m up | 49 | 1.0 | 1.5 |
| 25 m up | 49 | 0.8 | 1.3 |
| 100 m up | 56 | 0.5 | 1.5 |

- Fine contrast as with every blade at 1.6 to 25 m, two thirds of it at 100. 7 to 17 % brighter from above than step 1 (its far blades were single triangles, which cover less).
- Motion (walk, sideways, climb, flight; what is left after the picture's shift): calmer than every blade nearly everywhere, much calmer from above; close to the walker about the same.
- Also looked at: straight down from 15 m, a sun 12 degrees up.
- Memory: some 160 MB of pictures, worked out, not measured. Too much for a side-dish: the flat rows could be half as large, or packed.
- Still to do: slopes, trees' and houses' shadows on it, night, an outline on crests (step 4, the hills).

## The new grass, step 1: the look (2026-12-30, approved the same day)

`run_wood.bat field`; pictures and costs: `NME_W=rise NME_W_TREE=field build/wood.exe` (1.6, 10, 25, 100 m up). Recipe `../shared/object/meadow.json`, rule `shaders/lib/meadow.slang`, passes `shaders/wood/meadow*.slang`. Only in the preview; the hills keep the first grass until this one is ready.

- **Shape first:** clumps 0.4 m apart, 0.18 to 0.42 m half across, 0.22 to 0.48 m high, lower grass between them; it lies over in swirls of 2.6 m; three kinds of grass.
- **Every blade grows out of it:** up to 1,175 a square metre, 36 to 42 million in the picture, true width, nothing thinned.
- **Shadow:** two pictures from the sun (8192 across: one near the eye, one of all). The deeper in the grass, the less sky; light passes on from blade to blade.
- **Learnt:** the ground in the gaps decides the look from above: too bright, and the low places turn into pale patches. Height that differs by more than a fifth over 7 m does the same.
- **Cost, not the point here (GTX 1070, 2176 x 1224, one sample, the sun's pictures not counted):** 49 ms at 1.6, 10 and 25 m, 56 at 100. Two thirds of it is the search. Step 2, the layer, has to give this look for about 1.4.
- Not looked at: motion, straight down, other suns.

## What others do (searched 2026-12-29)

- **Ghost of Tsushima** (write-ups of the GDC talk, not the talk itself): blades worked out on the card each frame, 15 points near, 7 far, about 83,000 of 1 million drawn, 2.5 ms on a PS4; clumps; blades seen on edge widened; no true blade shadows; a painted texture afar. https://gamedevsuperpowers.com/case-studies/procedural-grass-in-ghost-of-tsushima/
- **Call of Duty: Black Ops 4**: solid blades, shaded as the ground when far; the pass was faster with grass than without, as blades hide costly ground. https://c0de517e.com/017_vegetation_part2.htm
- **AMD's sample**: 32 blades a patch near, 2 far, the rest wider. https://gpuopen.com/learn/mesh_shaders/mesh_shaders-procedural_grass_rendering/
- **Flight Simulator** (papers/, slide 84): grass by surface type, coloured by the aerial photo under it. No more than that.
- Nothing found on Kingdom Come 2's own grass; nothing good on moss and fallen leaves.

## How step 1 works

Rule: `shaders/lib/grass.slang` (colour, light), `grass_cell.slang` (a cell's blades), `grass_blade.slang` (a blade's points): the preview and the hills use the same. Numbers: `../shared/object/grass.json` (`../shared/gen/grass.odin` reads it). Preview: `shaders/wood/grass_pick.slang`, `grass.slang`, `shade.slang`.

- **Nothing kept:** each frame the card goes over 20 cm cells round the eye, leaves out those not in the picture, and writes the blades of the others into a list (16 bytes each).
- **Solid triangles, no pictures:** to about 7 m a strip in three parts that bends (15 points), to 17 m in two (9), then one triangle (3): each change where it moves a blade by a pixel or two, spread by chance.
- **Fewer and wider with distance:** all blades to about 3.5 m, then fewer (distance to the power 1.25), never thinner than 1.2 pixels; the last ones end about where the grass is 5 pixels high (some 70 m; 9 pixels before 2026-12-30), looked at from above much sooner (`grass_end`).
- **No blade ever grows (2026-12-29, the user: walking, "more grass blades sprung up from the ground"):** before, each went from nothing to its full height within some 25 cm of walking. Now each has a distance of its own and fades over 0.5 to 1.4 times that, metres long, in width and into the ground's colour (`grass_fade`); its height stays.
- **Nothing flips as one passes sideways:** a blade's two sides are lit differently; about its edge one now sees some of both.
- **All a blade's light needs is in the 27 bits that are drawn** (height up it, across, facing, lean, colour): nothing is looked up again.
- **The ground's light:** the sun and sky at the blade's foot, less of both the deeper in the grass. No shadow of single blades.
- **The ground** shows the thick low part between the blades, and takes over what the blades would show as they end (`grass_ground`), a formula of the same light.
- 5 % stalks, taller and dry; clumps that lean together; patches brighter, darker and drier.

## Measured (GTX 1070, 2176 x 1224, a 60 m patch, the whole frame of the preview)

| View | Trees and undergrowth there | Meadow there | of it the blades |
|---|---|---|---|
| Standing in it | 2.48 ms | **1.19 ms** | 0.31 |
| At its edge | 2.81 | **0.91** | 0.22 |
| Low in it | 2.31 | **1.04** | 0.39 |
| From 27 m above | 2.93 | **0.84** | 0.07 |

- The preview draws every twig at any distance, so its trees cost more than the engine's do from afar. The fair test comes with step 3.
- In motion: the camera still, only the grass's distance moved by 10 cm (`NME_W_FURTHER=0.1`): 0.03 % of the ground's pixels change by over 25 of 255 levels, 0.43 % when blades grew; by 1 m 1.1 %, before 3.7. A film of steps: `NME_W_FILM=<cm right>,<cm ahead>`.
- 12 MB on the card (the list's room), nothing on the disk.
- Against every blade drawn to the end: brightness within 3.5 % at every distance, from the side and from above.

## Step 3: in the hills

A scene's `ground.grass` names the recipe; it needs a forest on the land (`ground.forest`). `shaders/forest/grass_pick.slang`, `grass.slang`; `src/world/forest.odin` (`grass_draw`). `NME_GRASS=off`: none.

- **Where:** where the land's own surface is grass (not earth, rock, snow, water, paving), as far as the wood over it is thin: all of it to a density of 0.3, none from 0.65 (some 7 to 13 % of the wood, and every opening). Not into what stands on the ground (its form from above, the 64 nearest).
- **Places of 1.6 m first:** out of reach, under dense wood, out of the picture or hidden behind what is drawn: left out as a whole. From high up the pass doesn't run.
- **The ground takes the grass's colours at every distance**, damp and dry by the land's own patches: no second colour further off, so no line where one would take over.
- **Light:** the trees' and houses' shadows as on all else; a slope's own angle to the sun.
- **Upscaler:** blades wider than a pixel (to about 6.5 m) count as solid, as trunks do (as needles their edges broke into dots as one walked); thinner ones as needles, steadier so.

Whole frame, GTX 1070, 2560 x 1440 at 85 %, midday, before the tufts below:

| View | Without | With | the blades' own passes |
|---|---|---|---|
| Meadow of the hamlet | 9.2 ms | 10.0 | 0.39 |
| A rare-wood patch | 11.6 | 12.1 | 0.31 |
| Dense wood | 12.0 | 12.0 | 0.06 |
| From 60 m above | 10.7 | 11.0 | 0.05 |

The trees' own passes in the dense wood: 2.6 ms. Standing still under the upscaler a pixel changes by 0.3 to 0.45 of 255 levels a frame. 12.6 MB on the card.

### From the air: tufts (2026-12-30)

The user: grass ends too soon near by, and "from above in motion it is completely absent showing bare flat ground". Aim: a field from a low flight, https://ya.ru/video/preview/584035068789067844, 4:00 to 4:20: a dense grain of light tops and dark gaps near, finer with height, one smooth tone afar.

- **`grass_tufts` (lib/grass.slang), the forest's "moss" for grass:** no blades, only on the ground's own pixels: tufts of four sizes (0.13, 0.35, 0.9, 2.5 m), light tops, sunny sides, dark gaps. Each size fades out once smaller than a pixel, so afar one tone is left. The mean light of the ground near by stays within 2 %, walking and from 8, 25 and 60 m up.
- **They stand up:** five steps along the look through the 0.35 m tufts; without it they looked painted on.
- **The pattern is a tile** made at the start (`gen.grass_tile`, 0.26 MB); the preview works it out by formula.
- **The blades' search in two passes:** `grass_place` lists the 1.6 m places worth it, `grass_pick` runs on those alone.
- Tried and dropped: large tufts strong (camouflage); the finest as strands (combed fur, wavy lines at 10 to 15 m).
- In motion, flying sideways: what changes between frames beyond the shift itself is 0.09 to 0.12 of the contrast, the approved trees 0.12.

| View | Without grass | With | |
|---|---|---|---|
| Walking, meadow of the hamlet | 8.8 ms | 10.1 | +1.4 |
| 12 m up | 10.8 | 12.0 | +1.3 |
| 25 m up | 11.4 | 12.1 | +0.7 |
| 130 m up | 11.5 | 11.9 | +0.4 |

13.4 MB on the card. Walking costs more than before (+0.8), for blades to 70 m and the tufts behind them.

### The reference: every blade (2026-12-30)

The user, only half convinced by the above: the approved grass alone, on a patch as large as the hamlet's open ground, nothing saved, walking and then rising: the look to match, and what it costs. `run_wood.bat whole` (G: against the hills' way); `NME_W=rise NME_W_TREE=whole build/wood.exe`: pictures and costs by height. 200 x 200 m, 26 million blades as wide as they are, none left out, nothing in their stead. GTX 1070, 2176 x 1224, one sample a pixel, the whole frame of the preview (plain ground alone: 1.0 to 1.4 ms):

| View | Blades drawn | Every blade | As the hills draw it |
|---|---|---|---|
| Walking, in the middle | 7.4 M | 7.5 ms | 1.7 |
| Walking, from the edge | 20 M | 16.7 | 1.6 |
| 10 m up | 20 M | 16.7 | 1.5 |
| 25 m up | 20 M | 17.0 | 1.3 |
| 50 m up | 21 M | 17.7 | 1.3 |
| 100 m up | 23 M | 19.7 | 1.5 |
| 200 m up | 26 M | 21.3 | 1.5 |

- **It does not get cheaper with height:** the patch shrinks in the picture, its blades are as many; the search and the triangles are nearly all of the cost, the pixels hardly any.
- **Look:** walking, single blades can be told to some 40 to 60 m, then a soft even cover. From 10 m up on: soft and even, no lumps. **The tufts are wrong:** two to three times its fine contrast from 25 to 100 m up (8 to 10 levels against 3 to 4). Plain ground is nearer to it, but blurred close by, and beyond some 60 m 5 to 13 % too bright.
- Blades never thinner than a pixel, all of them drawn: far too pale (the dry tops hide the rest). Far blades in three parts instead of one: 53 ms, nearly the same picture.
- The blades cast no shadow on one another, here as in the hills.

By night (N) the campfire lights it as it lights the ground.

Not yet: wind (off everywhere), grass on a land without a forest.
