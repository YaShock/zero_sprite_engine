# NME — No Mesh Engine (concept)

> NME's design document, kept as written, with its measurements and history; paths are NME's ([`README.md`](README.md), "Now"). How the world renderer works now: section 6 of [`docs/ARCHITECTURE.md`](../../ARCHITECTURE.md).

*Pronounced "enemy": the enemy of mesh, raster and polygon engines.*

Status: **concept only, nothing built.** Written 2026-12-11 after the ZSE courtyard/town work. This document describes a direction, not decisions; every technical choice in it is meant to be checked by measurement once work starts.

---

## 1. Why a sister engine

ZSE (Zero Sprite Engine) began as a 2D engine. Its basic unit is a screen quad that one object owns and paints. That model is ideal for 2D and 2.5D. ZSE carried 3D a long way (courtyard, town, 18 generated houses at 4.28 GPU ms against Godot's 5.35), but its 3D work kept running into three things:

- **Object-ordered drawing.** Each shape paints its own screen region, so overlap is paid for repeatedly. The shape-map work (early depth, turned boxes, 6-point outlines) amounted to rebuilding a small rasterizer for bounding shapes.
- **Two copies of the scene.** Quads cover what the camera sees; a world-space field covers everything else (shadows, GI, collisions). Building and keeping the field is where the big costs went: a 12.4 s sun-map start (cut to 2.2 s), and a 16M-voxel cap forcing 25 cm voxels in the town.
- **Platform.** OpenGL 3.3 with fragment shaders only: no compute shaders, no storage buffers, no indirect dispatch, so scene data is packed into textures and list building happens on the CPU.

The quad itself is not the problem. The decision is: **ZSE stays as it is and leans toward 2D/2.5D; NME is a separate, 3D-native engine beside it.**

## 2. Goals

1. **Blender model → procedural code → endless variety** is a cornerstone. A triangle model is converted into a parametric program whose instances can be varied without limit.
2. **Use modern hardware:** RT cores and neural (tensor) acceleration. The current workstation (GTX 1070) has neither, so this must be designed in without being required.
3. **Very complex scenes:** as many objects and characters as current hardware allows, competing with the best raster engines.
4. **Fully procedural real-time scenes** at the visual level of the best-looking raster engines.

## 3. The central idea

**A procedural object is a program, not a picture.**

The engine almost never evaluates the program per pixel at scale. It compiles it into whatever form the hardware runs fastest, at the detail the current view needs, and caches the result. The exact program is evaluated only where it is worth it: surfaces close to the camera, and places where the cache is not accurate enough.

Evaluating full programs per pixel does not scale to large scenes. Every system that reached high scene density did it by caching a compact source into a GPU-friendly form, a little at a time (Nanite, Lumen, Dreams, Claybook). A procedural program is the most compact source there is; that is NME's advantage, not its burden.

## 4. Architecture: five layers

```
AUTHORING   Blender mesh → analysis → part fitting → parametric program → judged by Cycles → library
COMPILER    program → exact distance · bounds · feature sizes · brick kernel · material kernel ·
                      collision proxy · export back to Blender
DATA        instances (top level) → variants (bottom level) → sparse brick pages, generated on demand
            surface/material pages · world-space lighting caches
FRAME       update → visibility → materials → lighting → reconstruction
BACK-ENDS   compute (always) · RT cores · tensor cores · raster as a tool
```

### 4.1 Authoring and the procedural program

- **A small typed language or graph, not a shape list.** Parameters come in kinds:
  - **shape:** changes geometry, so the variant needs its own cache;
  - **surface:** changes the material only, so geometry is shared;
  - **rules:** structure such as framing rules, never mutated at random;
  - **mutation ranges.**

  The split makes variety affordable: many material variants share one geometry. Shape variants can be rounded to steps so near-identical ones share caches.
- **Hierarchical, with local frames:** object → parts → primitives. ZSE's House2 generator already gives parts gable, roof and anchor frames.
- **Differentiable (candidate).** If programs are written in a language with automatic derivatives (Slang has them), fitting a program to a Blender mesh or a Cycles render can become gradient descent instead of a hand-written fitter per object type.
- **Round trip.** The compiler can export an object back to Blender, so Cycles judges the procedural object itself, not only the model it came from.
- **One source, several targets:** GPU shader code, CPU code for tools and collision.

### 4.2 Future direction: recombining parts across objects

Not a first step, but the architecture should keep it possible. Converted objects are split into building blocks that can be recombined into new objects: the houses of one downloaded pack become a kit from which endless new houses are assembled. This needs:

- **Shared frames and connectors:** where a wall meets a roof, a gable, a corner post or a window opening, with a size range for each.
- **Meaning tags:** wall, roof, gable, opening, trim, plus a style.
- **Assembly rules:** what may attach to what, and what keeps a building standing and believable (shape grammars in city generators are one model).

At runtime it is cheap: new objects made of existing parts reuse their cached geometry. The hard part is in the conversion pipeline, which must fit parts from different sources with consistent frames and tags.

### 4.3 Runtime data: "virtual procedural geometry"

- **Two levels, matching RT hardware's layout:**
  - **top level:** instances (transform + parameter block), refit every frame;
  - **bottom level:** one box hierarchy (BVH) per variant, whose leaves are small bricks of distance samples.
- **Bricks are generated from the program on demand**, at a detail level chosen by screen footprint, into a large atlas that evicts the least recently used. Like virtual texturing, except pages are generated, not loaded:
  - a missing page shows a coarser one this frame and goes into a request queue;
  - generation gets a fixed time budget per frame.

  No global bake at start-up.
- **Moving things keep their cache in their own space** (object or bone space); rays are transformed into it. Only the top level changes per frame. Characters start as rigid parts cached in bone space, with exact blending at the joints.
- **The static world** may also get a coarse, camera-centred distance volume in nested levels for cheap long rays (GI, AO).
- **Edits and destruction** append an operation to the instance's program; only the affected bricks are regenerated.

### 4.4 The frame

1. **Update.** Game logic (free of engine calls) and animation produce the instance list; the top level is refit; brick requests are served within budget.
2. **Visibility.** Rays find the first surface and write: instance, part, local hit point, distance.
   - Traversal on RT cores where present, otherwise a compute path.
   - The last steps can run against the exact program near the camera for crisp edges.
   - Rasterizing bounding outlines to give rays a starting depth stays allowed: raster as a scheduling tool, not as content.
3. **Materials.** Sorted by material, evaluated once per visible pixel, with detail cut by footprint. Expensive materials may be cached into surface pages and reused across frames.
4. **Lighting.**
   - **Shadows:** rays through the same structure.
   - **Many lights:** resampling-based sampling (ReSTIR-style).
   - **GI:** a world-space radiance cache (probes first, surface cache later).
   - Results accumulate over frames.
5. **Reconstruction.** Temporal accumulation, upscaling, denoising; neural versions where the hardware has them.

### 4.5 Hardware tiers

- **Tier 0, compute only (GTX 1070 now).** Everything must work here; it is the development and correctness path.
- **Tier 1, RT cores.** They speed up walking the box hierarchy, not the march inside a procedural leaf, so leaves should be small (bricks), not whole objects. Triangles get full hardware speed; one escape hatch is to emit a brick as *generated* micro-triangles if measurements favour it. Content stays procedural; triangles would be only an output format.
- **Tier 2, tensor cores.** Roughly by proven value:
  1. denoising and upscaling (fewer rays traced);
  2. a neural radiance cache for GI;
  3. compressing heavy procedural materials into small networks;
  4. neural distance fields for very complex parts.

  Offline, they can help the conversion pipeline (segmentation, fitting).
- **Every accelerator sits behind an interface with a compute fallback**, so new hardware flips switches rather than changing the architecture.

### 4.6 Platform (suggested, to be confirmed)

- **Odin**, for continuity with ZSE.
- **Vulkan 1.3**: Odin ships bindings; ray queries, cooperative-vector/matrix extensions, mesh shaders, bindless resources, async compute. D3D12 sometimes gets new NVIDIA features first but ties the engine to Windows.
- **Slang** for shaders: automatic derivatives, generics, output for Vulkan, D3D12 and Metal.

## 5. What carries over from ZSE

### 5.1 Method: these are rules

- **Measure the parts before optimising.** Switch pieces off, draw per-pixel work maps; never optimise from a guess.
- **Judge against a reference.** Blender/Cycles is the judge; test energy with trivial cases (sky-only rays reproduce the sky light).
- **Diff every change against reference pictures; revert what doesn't pay.**
- **Keep alternatives swappable**, so measurements can decide.
- **Game logic free of engine calls; shader maths in standalone files.**
- **Short, minimal benchmarks** (2 s warm-up + 10 s), same-session comparisons.

### 5.2 Observations: not rules

These were measured in small demos on one GPU. Each is a hypothesis to measure again in NME, not a design law.

| Observation | Context it came from | Re-check in NME |
|---|---|---|
| Exact hits were ~17× cheaper than marching the field (0.69 vs 11.7 ms) | Courtyard, a few boxes, GTX 1070 | Dense scenes and RT cores may change the balance |
| Tight bounds gave speed and correctness (turned boxes removed ghost-shadow wedges; outlines cut the map 1.75 → 0.72 ms) | Town with 18 generated houses | How much bound tightness pays for small bricks |
| Screen-anchored low-res shadow samples shimmered; a sun-anchored map had 8–25× fewer errors | Courtyard, one static sun | Whether world-space caches hold up with moving lights and objects |
| Baking everything at start scaled badly (12.4 s; 25 cm voxels from a 16M cap) | Town, dense single-resolution volume | Whether on-demand bricks keep start and memory low |
| Heavy code in full-screen shaders cost 0.5–0.75 ms through register pressure | Courtyard shadow fallbacks, GL 3.3 | Separate passes vs one shader on newer GPUs |
| Shadows, AO and GI were good at ¼ resolution; storing smooth quantities kept edges sharp | Courtyard, static sun | Right resolution per effect with temporal accumulation |
| Expensive local detail fitted fine local bricks (Voronoi holes 0.55 → 0.09 ms) | Courtyard broken wall | Multi-resolution bricks in general |
| Per-step arithmetic dominated marches; a noise-texture fetch beat hashing | Basalt wall, Visual Lab | Again on newer GPUs |
| Detail cut by pixel footprint saved far-view cost | Basalt wall | LOD as a compiler property |
| The cleaner cliff looked better than the busier one; shimmer and strobing were very disturbing | One basalt wall; Rooms game | Look questions are decided case by case, by eye |
| Camera-following probe cascades tied Godot's SDFGI on GI cost | Town, 1440p | A radiance cache's cost and quality |

### 5.3 Shared between ZSE and NME

- the object library and generators (ZSE's `src/engine/gen` should stay free of ZSE renderer types);
- the Blender conversion pipeline and Cycles judge;
- the PBR shading model;
- the benchmark harness and scene JSON (courtyard, town), so NME's first benchmark is the same town against ZSE (4.28 ms, 18 houses) and Godot (5.35 ms).

## 6. Risks

- **Characters at top-tier quality** (skin, cloth, hair) are the hardest problem for any distance-field engine. Rigid-part characters first.
- **Memory:** brick atlases are large (ZSE's sun map alone was 557 MB); paging is the mitigation.
- **Variant explosion:** shape parameters rounded to steps, sharing by hash.
- **Foundation time:** Vulkan plus a compiler is months of work before NME beats ZSE at anything.
- **Unmeasurable accelerators:** RT and neural paths can't be measured on the current GPU, so the design must be fallback-first.

## 7. A possible ladder

| Step | Content | Done when |
|---|---|---|
| S0 | Skeleton: Vulkan + Slang; visibility through a compute brick march of the house generator; the same town scene | Judged by Cycles; timed against ZSE and Godot |
| S1 | On-demand bricks and the two-level hierarchy | Shelved 2026-12-11 (the user): scalability, not a feature; nothing at the current scale needs it. Revisit when a real scene outgrows the start-up build |
| S2 | Lighting: sun plus radiance cache | Done 2026-12-11: probe GI (ZSE's cascades, DDGI visibility) and distance-field AO, hard sun shadow (soft parked); light check within ±3% of Cycles, house views ±1%, nearer Cycles than ZSE; 4.63 ms vs ZSE 4.26, Godot 5.30 (README "S2e") |
| S3 | Materials as shared procedural formulas | Started 2026-12-11. S3a (setts on the ground) closed 2026-12-12: one formula in NME, ZSE, Godot and Cycles (OSL port), live-reload preview; +0.67 ms NME, +0.84 ZSE, +1.99 Godot; NME and ZSE within ±0.8% of Cycles' brightness (README "S3a") |
| S4 | Rigid-part characters | |
| S5 | Accelerators (RT, neural) | Once new hardware arrives |
| Later | Recombining parts across converted objects (4.2) | |

### 7.1 Engine roadmap (2026-12-12)

The user split the work on 2026-12-12. Conversion of triangle models (the house) became its own
project (`../converter/README.md`). Engine work goes back to minimal box scenes (`../courtyard/town.json`:
26 boxes and 4 props; `courtyard.json`, `light_check.json`), unless a step needs something else to test.

Baseline on `town.json` (walk, 1440p, 2 s + 10 s, one session):
- NME 3.69 GPU ms (shadow 0.97, GI rays 0.72, shade 0.85); ZSE 3.45.
- 30 boxes take 246,347 bricks (359 MB) at 4 cm: plain boxes don't need bricks.

| Step | Content | Gives |
|---|---|---|
| E0 | Plain shapes without bricks: the scene file's boxes and props as exact instances; bricks only for generated objects | **done 2026-12-12**: `town.json` 3.87 -> 2.65 GPU ms (ZSE 3.46), bricks 359 MB -> 0 (README "E0") |
| E1 | Runtime: a game-facing API (add, move, remove instances; materials by name), free camera and input, per-frame top level (instances re-uploaded, sun lists rebuilt on the GPU), on-screen stats text | **done 2026-12-12**: `src/world` (open, box, place, find, move, remove, draw), input, own 5x7 font stats, 24 moving boxes; `town.json` 2.72 static GPU ms after the GI leak fix (ZSE 3.46) (README "E1", "E1b") |
| E2 | Moving things: shadows and GI with moving boxes (the probes already update), spawn and despawn; CPU queries on the shared shapes (ray, overlap, distance) for game logic; debris (ZSE's breakable courtyard wall, rung 6b) | **done 2026-12-12**: shared fracture (`shared/gen/fracture.odin`, = `fracture.py`), breakable wall as exact boxes + convex cells, CPU queries (`distance`, `ray`, `overlap`), debris solver; instance groups for the GI; courtyard 6b 3.87 GPU ms (ZSE 3.68), holes within 1 level of Cycles (README "E2") |
| E3 | Lights: point and spot lights with traced shadows, emissive surfaces; many lights by resampling later; the soft sun shadow reconsidered (parked in S2b) | **done 2026-12-12**: point and spot lights in Blender's units with traced hard shadows, emission, glowing objects' own lights, lights in the GI's rays; `courtyard_dusk.json` within 0.8-1.2 levels of Cycles; 1440p 5.67 GPU ms vs Godot 9.81 after E3b's speed-up (README "E3"); soft sun stays parked; E3b: dusk town with a lit window a house (panel lights), 9.03 vs Godot 8.18; E3c: core-only GI rays by default, the 32-light cap a frame's (36 windows: 9.06 vs Godot 8.63), exposure from the file's sun and sky once at load; E3d: the same exposure in NME, Godot and Cycles' PNGs (courtyard/photometry.py), windows as 800 lm (60 W bulb) sources: 7.91 vs Godot 8.37; E3e: blue-hour town (20 lux, x789), dusk setts fixed (exposure-aware specular occlusion), Godot's low-sun shadows and x789 fixed, lights cut at 5% of the sky's light per pixel: blue 5.67 vs Godot 9.92, dusk 6.67 vs 7.20; E3f: NME's own sky (a physical atmosphere on the CPU, once per sun or weather change: sky, sun colour and lux, ambient, exposure; shared with Cycles and Godot as an .hdr), Godot's specular occlusion and `specular`/f90 gone (IOR), AO strength 1 by Cycles: nearer Cycles than Godot in all 6 views, day 4.95 vs 7.33; E3h night (moon as key light, airglow, stars, lamps in the exposure and light cut; lit windows were 2x): night town 9.2 ms vs Godot 19.3, |diff| vs Cycles 5.9 vs 15.0; E3i the eye model (local adaptation, rods, CIECAM02 brightness, star limit by sky; camera mode kept): eye passes 0.60 ms; windows 500 lm, glass drawn at 20 cd/m2 |
| E4 | Effects: GPU particles colliding with the scene, glow and bloom (as the eye's glare: one point-spread function from the CIE disability-glare equation, applied in cd/m² before the display curve; it gives the lit windows and lanterns their halos and replaces the hand-made moon halo, `look.moon_halo`), haze and fog, fire (ZSE's Visual Lab ideas through the shared-formula workflow). **closed 2026-12-23** (the user): the campfire, shooting stars, haze and low mist (sun rays, shadows and fire glow in it, by the physical model alone), the campfire's sparks with ember pops, the faint glow in the air close to a fire (in place of a bloom); glare shelved; colliding particles wait for an effect that needs them (rain, leaves, debris). The campfire's flames by day: done 2026-12-23 | **ZSE's full feature set** (Light Room, Visual Lab, AlgoGame-style effects) |
| E5 | Picture quality: temporal accumulation and anti-aliasing, rendering below screen size with upscaling (auto exposure: done early, E3k's moving adaptation). The user, 2026-12-23: the temporal upscaler first (FSR 3.1 made to fit NME), as it alone makes frames cheaper and covers most of the rest; built the same day, the town's default at 85% since the user approved it (README "E5"); exact edge coverage and smooth shadow edges tried the same day and removed (the user: too much shimmer left in motion). **closed 2026-12-23** (the user) | stable, cheaper frames |
| E6 | Materials on any shape: one shared parametric material model per shape (setts' way), glass and other see-through surfaces; with them interiors and indoor lighting. Then the GI's night switch (E3j: off when the eye is adapted under 0.1 cd/m², decided at load) is keyed to impact, not darkness: the sky's GI off at night, the lamps' bounce kept where lamps light a room (30-50% of its light). **Steps 1 (one material entry on any shape), 2 (see-through glass) 3 (one real room) and 4 (indoor light: daylight through the glass, dark by night, a torch and its bounce) and 5 (the eye indoors: a level of the room's own, by where the eye stands) built 2026-12-23** (README "E6"); then the shadows and the GI reworked for cost (shape maps, a list of the cells that trace). **closed 2026-12-24** (the user), to return to later: light bubbles that shrink by day, the test scene of untuned lights, one bounced-light rule for any light and room, shape maps at the GI's hits (README "The GI rework") | the Converter's objects drawn as designed |
| E7 | Bigger scenes, in progress since 2026-12-27, steps in §7.2: far things from pictures and unseen shapes skipped (**done**, COST_FOLLOWS_SIZE.md), thousands of objects (**done 2026-12-27**, README "E7"), then only what moved updated, **large terrain** (the user, 2026-12-27), the sun's shadow map in tiles, the world loaded in pieces | hills, mountains, sea, roads and forests at a steady frame time |
| E8 | Tools and proof: live-reload scene file (**built 2026-12-24**, README "The live scene"), a walking player (**built 2026-12-24**), ZSE's basalt maze (**its rock by moonlight 2026-12-24**, README "The basalt maze"), the preview for any formula, a small sample game on NME | "a more or less finished engine" |
| E9 | Polish, once the engine is complete: settings that tune quality against speed by themselves, per scene and per view (the first case, the GI's cascade count, built in E2: README "E2"); candidates: render scale, AO samples, probe density, shadow detail, each held to the judge's pictures | the same picture at the least cost, without hand tuning |
| E10 | RTS mode (the user, 2026-12-21; its place in the order not set): a top-down / isometric strategy, MOBA or RTS view, with a steady map overview and many small objects and effects. Most serious first: (1) past the 512-instance cap: a top level over the instances (S1's scale work); (2) hundreds of units moving every frame: update only what moved (instance upload, groups, sun lists; measured so far only with 24 boxes, +0.19 ms); (3) many cheap effects and lights: unshadowed lights, small sprite-like effects, cost by screen share, past the 32-lights-a-frame cap; (4) an orthographic camera (parallel rays through the march, shadows, GI and the footprint); (5) edge coverage (E5) a must, as units a few pixels tall shimmer most; (6) GI vs AO only from above, by measured impact. Strengths kept: the steady per-pixel cost of a fixed view, cheap shapes (0.017 ms per 1,000), procedural unit variants, short sun shadows | NME for strategy games |

Characters (S4) and accelerators (S5) stay after these. Each step is judged against Cycles where
light changes, and timed against ZSE and Godot on the same box scene.


### 7.2 E7: bigger scenes, the steps

| # | Step | State |
|---|---|---|
| 1 | Cost follows size: far houses from pictures, unseen shapes skipped | done 2026-12-27 |
| 2 | Thousands of objects: past the 512 | done 2026-12-27: 16,384; 3,900 loose ones cost 0.19 ms |
| 3 | Only what moved is updated | done 2026-12-27 (WORLD_IN_PIECES.md, stage 2): one moving thing had rewritten every object's record (0.8 ms of CPU with 4,000) |
| 4 | **Large terrain** (the user, 2026-12-27: the capability and its cost first, the landscapes on it after) | designed 2026-12-27: LARGE_TERRAIN.md; **its stage 1 done**: 16 km of ground found in 0.28 to 0.65 ms, as triangles made from stored heights; **stage 1b done**: it follows the walker and changes (craters, volcano, earthquake) at the same cost; **stage 1c done**: the land ends where the air does (to 61 km), the earth's curve; 1.3 million trees and houses 3.0 -> 1.4 ms by leaving out what is hidden; the far circle (all from 2 km on as pictures) 1.2 to 1.6 ms, calmer, waits for real forests; **stage 2 done**: in the engine (`run_town.bat hills`, 4.2 to 5.1 ms), one ground for picture, walker and objects; **stage 3 done**: the hills' shadow on ground, houses and air (`hills low`; +0.04 ms, +0.2 under a low sun); **its stage 4 done**: grass, earth, rock, snow by slope, height and hollows (shared/surface/land.glsl; +0.5 ms, 1.0 with the screen full of ground), look approved; **its stage 5 built**: light by hidden sky and sunlit hills (+0.15 to 0.3 ms), mist in the valleys (`hills mist`, only the far, deep ones; +0.24 to 0.5), look to be judged; next 6, roads and holes. Trees: a topic of their own, later (the user) |
| 5 | The sun's shadow map in tiles | **done 2026-12-27** (README, "IN TILES"): tiles round the viewer in 8 levels, exact near, a pixel's detail far; 112 houses over 6 km take 19.5 MB (one map over 400 m x 400 m took 205) |
| 6 | The world loaded in pieces as one walks; with it the card's limits and memory read and kept to (§7.3, 1 and 2) | designed 2026-12-27: WORLD_IN_PIECES.md (takes in step 3); its stage 1 built the same day: the bricks take a fraction of what they did (maze 2,080 -> 940 MB of the card, town 1,220 -> 940), pictures and time the same; stage 2 too: 1,000 houses cost what 112 do (699 MB of the card against 684, before 1,058; the same frame); stage 3: finished pictures kept on the disk (the town starts in 3.7 s, before 4.9), RAM and disk in every timing report (the town's RAM 1,100 -> 374 MB); of stage 4 the first three steps: finished houses kept on the disk, the lamps' maps on many cores, far shadows by the shapes that stand out (1,000 houses of 20 kinds start in 2.7 s, the town in 2.15; no long frames in flight), and the fourth: each house its own materials, 4,096 a scene (256 before); stage 5 (2026-12-28): the card asked for its limits, features and free memory, the memory fitted to it |
| 7 | Landscapes on it: hills, mountains, the sea, roads, forests | each a step of its own; **forests designed 2026-12-28: FOREST.md**; its stage 1, where trees may turn into a raised layer of the land, built as a test (`run_terrain.bat forest`); its stage 2, a pine wood close up (`run_wood.bat`), look approved; its stage 3, near, middle and far trees in the engine (`run_town.bat hills forest`, 0.8 to 1.65 ms for the trees, +82 MB), built |

What large terrain asks of NME (answered in LARGE_TERRAIN.md):
- **The ground is flat today**: an exact plane at y = 0, assumed in 12 shader files and in the CPU's queries, the walker, the GI's wake-ups and the fog.
  It becomes a height at each place, the same for the camera, the shadows, the bounced light, the walker and what stands on it.
- **Cost follows size here too**: a hill 5 km off may cost only its pixels; no separate models by distance, no seams, no popping.
- **Shadows** over kilometres: mountains onto valleys, with the sun low.
- **Bounced light** in the open: mostly the sky's; the cells near the eye alone.
- **Number precision** a few kilometres from the origin (32-bit positions: 0.25 mm at 4 km, 1 mm at 16 km).
- **Surfaces** that hold from a metre to a kilometre (rock, grass, earth, snow), by the one-operation-count-per-pixel rule, no visible repeat.
- **Shapes meeting it**: houses and roads flatten or cut it; caves and overhangs a height can't hold stay objects, as the basalt is.
- **Forests**: thousands of trees, of a few kinds: near from shapes, far as a raised layer of the land, placed by one rule (FOREST.md).
- **The sea**: a moving surface of its own, reflections and depth; the shore where it meets the terrain.

### 7.3 To-do: any graphics card (the user, 2026-12-27: "we are building a universal engine")

So far run and tuned on one card, a GTX 1070 (8 GB). Needed: Vulkan 1.3; no ray tracing hardware, nothing of one maker's.

| # | What | When |
|---|---|---|
| 1 | **Check the card at the start**: its limits (the uniform block: ours is 60 KB, Vulkan guarantees 16), features and memory; a clear message if something is missing | **done 2026-12-28** (WORLD_IN_PIECES.md 4.11; 64 KB stays a must) |
| 2 | **Fit the card**: the tables' sizes, the shadow map and the far pictures' memory from what it has | **done 2026-12-28**: the memory; the tables' sizes are fixed and checked |
| 3 | **Tune by measuring**: where cards differ (the first 512 objects in the uniform block, texel or storage buffers), a short test at the first start picks the faster way; the picture stays the same | E9 |
| 4 | **Test on other cards**: at least one AMD, one Intel, one newer NVIDIA. The most important one: drivers' differences show on real hardware only | as soon as one is at hand |

**The rule** (the user, 2026-12-27): the base runs everywhere, complete on its own; what one maker's hardware can add comes on top, as a switch, on only where
the card has it: for speed or for more advanced features. A choice made for Pascal's speed says so where it stands. Consoles and phones: ports of their own.

Candidates on top (none started; each needs its card to build and test on):
- **DLSS** (RTX cards), and later FSR's machine-learned versions on the AMD cards that have them, in the upscaler's place; ours stays the default elsewhere.
- **Ray tracing cores** (NVIDIA, AMD, Intel): they take boxes with the program's own shape test inside, so no meshes are needed; the tree of boxes
  (`scene/objects.odin`) walked by hardware. For the bounced light and lamps' shadows first; then what is too dear today (reflections, soft shadows).
- **NPUs**: no use in sight yet; small and apart from the graphics card, so rather for a game's logic or sound than for pictures.

## 8. Open decisions

- Graphics API (Vulkan suggested) and shader language (Slang suggested).
- The program language: a graph, a text DSL, or Odin/Slang code with conventions.
- Brick size and the detail-level scheme.
- Where NME lives (this folder, `nme/`, is a placeholder) and when work starts.
