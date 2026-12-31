# NME — No Mesh Engine

The 3D-native, fully procedural sister of ZSE. Concept: [CONCEPT.md](CONCEPT.md).

## Layout

| Path | What |
|---|---|
| `src/engine/gpu.odin` | Vulkan 1.3 base: GLFW window, device, swapchain, frames in flight, timestamp queries |
| `src/engine/resources.odin` | images, buffers (device addresses), compute programs (one descriptor set + push constants), barriers |
| `src/engine/raster.odin` | raster programs (vertex + fragment, dynamic rendering, reversed depth): only for drawing shapes' box faces as the places to meet them exactly |
| `src/engine/frame.odin` | frame loop (compute → blit → present), pass timers, benchmark report, fixed clock, PNG shots |
| `src/demos/first` | S0a test: one compute pass sphere-traces a test scene |
| `src/scene/sun_lists.odin` | which instances a shadow ray can meet, by the cell of a grid across the sun it starts in (built on the CPU at the start; `scene_shadow`) |
| `src/world/lights.odin`, `shaders/scene_lights*.slang`, `shaders/lib/lights.slang`, `shaders/lib/lights_trace.slang` | E3: point and spot lights (Blender's units), glowing objects' own lights (panels for thin ones), their shadow rays: half-resolution samples, 2x2 blocks settled from them, the rest traced from a list |
| `src/scene/groups.odin` | E2: the instances in at most 64 groups (a box round each), which the GI's rays, probe placement and AO test first |
| `src/world` | E1/E2: the world a program drives (`world.odin`), CPU queries (`query.odin`), breakable boxes (`breakable.odin`), debris (`debris.odin`), the GI (`gi.odin`) |
| `src/scene/bricks.odin` | S0c: each prototype's grid of cells and distance bricks, built on the GPU at the start (`shaders/brick_mark.slang`, `brick_fill.slang`) |
| `shaders/lib/*.slang` | shared shader code: `scene.slang` (layouts, shape distances), `hit.slang` (the exact ray–shape test), `march.slang` (the march), `light.slang` (S0d: the shading model shared with ZSE, `../shared/shade/shade.glsl`, through Slang's `import glsl`); included, not compiled alone |
| `shaders/raster/*.slang` | raster programs, entries `vs_main` and `fs_main`, compiled to `build/shaders/<name>.vert.spv` / `.frag.spv` |
| `src/scene` | the benchmark scene file (`../courtyard/*.json`) as prototypes (shapes in their own frame) and instances; `gpu.odin` packs them into storage buffers (layouts mirrored in the shaders) |
| `src/demos/town` | S0b: the scene on the GPU, drawn by the check view; `NME_SCENE`, `NME_VIEW`, `NME_SHOTS=<dir>`, `NME_SIZE=1600x900` |
| `../shared` | packages shared with ZSE: `shape` (the scene shape type), `gen` (the house generator; E2: `fracture.odin`, the breakable wall's cells as `fracture.py` cuts them), `shade` (the shading model: `shade.glsl` for the shaders, `sky.odin` for the sky's parameters and SH light); collection `shared:` |
| `shaders/*.slang` | compute shaders, compiled to `build/shaders/*.spv` by `build.bat` |
| `tools/slang` | the Slang compiler, pinned at v2026.23.1 (official Windows x86_64 zip from GitHub shader-slang/slang, sha256 88957ecb…2eca43); upgrade only on purpose, with a picture check |

The frame is compute only: passes write storage images, and `frame_end` blits the last one to the swapchain (scaled if sizes differ). Each `compute_run` writes a GPU timestamp named after its program.

## Repository (2026-12-19)

Git since 2026-12-19; GitHub: HanayakaGames/nme (private). The repository's root is the folder
above this one (`zero_sprite_engine-main`), which also holds other projects: only `nme/`,
`../shared` (packages shared with ZSE) and `../courtyard`'s scene files with the house parameters
they load (`house/fit/house2*.json`) are in it (the root's `.gitignore` lists them). Not in it, to
set up after a clone:
- `tools/slang`: the Slang compiler, unpacked there (pinned version below);
- the Odin compiler at the path in `build.bat`.
Left out as made by runs: `build/`, `debug/`, `profiles/`, `data/sky/` (the sky tables' cache, baked
again on the first run). `shelved/` stays as the older backup copies; from now on git's history
keeps the versions.

## Build and run

```
build.bat [demo]     (builds shaders + a demo: first (default), town)
build\first.exe
```

Environment switches:

| Variable | Meaning |
|---|---|
| `NME_VSYNC=on`, `late` | Vsync; `late` (2026-12-31, `run_town.bat tv`, `engine/pace.odin`): 60 frames a second, each begun as late as can be to be ready for the next refresh. At a real 60 Hz (GTX 1070, 1440p, flying over the forest): 14.5 ms from the input to the screen, 3 refreshes missed in 16 s |
| `NME_FULLSCREEN=on` | full screen at the monitor's resolution (benchmarks) |
| `NME_VSYNC=on` | FIFO present; default is IMMEDIATE (uncapped) |
| `NME_PROFILE_SECONDS=10`, `NME_PROFILE_WARMUP=2` | benchmark; report printed and saved in `profiles/`, with the card's memory the engine takes, the RAM and the disk (`src/engine/usage.odin`) |
| `NME_CARD="memory=1000 uniform=16384 texels=65536"` | a smaller card than the one there, for tests: megabytes, bytes in a uniform block, entries in a table (`src/engine/card.odin`) |
| `NME_STORE=off` or `=<MB>` | the store of finished things on the disk (`data/store`, `src/engine/store.odin`): not used, or how much it may hold (512) |
| `NME_FIXED_DT=0.016667` | fixed clock, repeatable frames |
| `NME_SHOT=file.png`, `NME_SHOT_FRAMES=30` | save that frame and quit |
| `NME_VALIDATE=on` | Khronos validation layer, if installed |
| `NME_SHADER_STATS=on` | print the driver's statistics of each compute program (register count etc.; `VK_KHR_pipeline_executable_properties`) |

The town demo's own switches are listed at the top of `src/demos/town/main.odin` (`NME_RENDER=exact`, `NME_VOXEL`, `NME_SHADOW=off`, `NME_EXACT=off`, `NME_PRIMARY=march`, `NME_STATS=camera|shadow`, `NME_TONEMAP=linear`, `NME_SUN=off`, `NME_SKY=off`, ...).

## Hardware notes (GTX 1070, driver 581.80)

- Vulkan 1.4 driver; NME asks for 1.3 with synchronization2, buffer device address, scalar layout, maintenance4.
- No `shaderFloat16` on Pascal.
- `VK_KHR_ray_tracing_pipeline` and `VK_KHR_acceleration_structure` are exposed (driver emulation, no RT cores), so the RT path can be tested for correctness here, not for speed. `VK_KHR_ray_query` is not.
- No cooperative-vector extensions (no tensor cores).

## S0 steps

| Step | Content | Status |
|---|---|---|
| S0a | Vulkan base + Slang build + first compute pass, timed | done 2026-12-11: 2560×1440 test scene 3.32 ms, blit to screen 0.22 ms (`profiles/first-20261211-001815.txt`) |
| S0b | Town scene: read the town JSON, generate House2 with the shared generator, shapes in a GPU buffer | done 2026-12-11: `src/scene` (prototypes + instances; `town_same.json`: 2 prototypes, 19 instances, 1,037 shapes stored for 18,462 placed), `src/demos/town` with the check view `shaders/scene_debug.slang` (brute force, exact shapes, hard sun; not a renderer); shots `../courtyard/shots/town_same/` (93–98% of edges within 1 px of ZSE's) |
| S0c | Bricks: generate distance bricks from shapes on the GPU, coarse grid of brick pointers, compute march → visibility buffer | done 2026-12-11, see below: pictures identical to the exact view. Camera visibility marched 3.7 ms, drawn as box faces 0.80 ms (the default since 2026-12-11; `NME_PRIMARY=march` for the march); frame without shadow 1.41 GPU ms (ZSE on the same work 2.16), with a hard sun shadow 2.45 (ZSE 10.75) |
| S0d | Shading: the shared PBR model + sky + sun (no shadows/GI yet); compare with ZSE (`COURTYARD_TRACE=noshadow`, `COURTYARD_GI=off`) and Godot (`--shadows=off --gi=off`); Cycles judge | done 2026-12-11, see below: ZSE's own shading code, shared; pictures within 0.05% of pixels of ZSE's; Cycles: sky −0.1%, sunlit ground +0.9%. Walk at 1440p, GI and AO off everywhere: no shadow NME 1.50, ZSE 1.60, Godot 1.60 GPU ms; hard sun shadow NME 2.41 (with sun lists for the shadow rays), Godot 2.41 (shadow map), ZSE 10.03 (exact). S0 is done |

The generator NME uses is ZSE's, moved on 2026-12-11 to `../shared/gen` with its shape type in `../shared/shape` (ZSE keeps its old names as aliases; the moved generator writes byte-identical houses).

## S0c: bricks and the march (2026-12-11)

(Since 2026-12-27 a brick's list holds the shapes' numbers, not copies, behind the cells in the same buffer, and its
distances are baked only where something reads them: WORLD_IN_PIECES.md, 4.8. What follows is as first built.)

**Build** (at the start, on the GPU, 30–80 ms for `town_same.json`): each prototype gets a grid in its own frame,
cells of 8 voxels (4 cm voxels: 32 cm cells; `NME_VOXEL`). `brick_mark` gives a cell a brick where the shapes'
distance at its middle is within half its diagonal (a surface may cross it), else stores that distance (mm) for
skipping; `brick_fill` bakes the brick's 9³ corner samples (R16F atlas, read filtered) and lists the shapes within a
voxel of the brick (1.4 a brick). Town: 414,179 cells, 53,476 bricks (12.9%), 78 MB of samples; the 18 houses
share their prototype's bricks.

**March** (`scene_march`, `shaders/lib/march.slang`): first `instance_tiles` lists per 8×8 tile of the screen the
instances whose bounds' outline may cover it (0.13 ms); a group of the march is a tile and reads its list into shared
memory once. Per pixel the exact ground plane, then each listed instance whose bounds the ray meets, its prototype's
grid walked in the prototype's frame: an empty cell is left at once or further (its stored distance less the way from
its middle), in a brick cell the ray meets the cell's shapes exactly (copies of them stored with the cell's list; the
check view's tests; each shape once over the rest of the ray, the last four remembered; a ray missing a convex shape's
box reads none of its planes, and the planes are read four at a time). Out: the visibility buffer (distance,
instance, material, octahedral normal; 16 bytes a pixel). `scene_shade` is stand-in shading (the check view's) with a
hard sun shadow traced the same way (every instance: no tile lists for the sun yet). Pictures: 0.00% of pixels differ
from the exact check view, edges 100% (`../courtyard/shots/town_same/nme_bricks/`).

How the data is read matters most on this GPU (GTX 1070, Pascal): the instances and grids are a uniform buffer
(`Top_Block`, `eng.Uniform`), the cells, shape copies and planes texel buffers (`eng.Texels`, read through the texture
cache; storage buffers are not kept in L1 on Pascal); the exact and the samples-only march are separate programs
(`*_samples.slang`): a run-time switch kept both ways' state alive (96 registers instead of 80).

**Tried on the way** (each picture-checked against the exact view; 1440p walk, GPU ms):

| Way | Picture | March | Frame |
|---|---|---|---|
| sphere tracing the 4 cm samples alone (`NME_EXACT=off`) | thin shapes (glass) lost, edges rounded, materials in voxel steps | 5.2–6.3 | 8.2 |
| samples, then exact distances within 3 voxels of a surface, iterated | as exact once the hit tolerance stayed under the exact distances' cap (else bands far off) | 23.9 | 36.6 |
| exact ray–shape tests in brick cells, empty-space jumps (kept) | as exact | 8.9 | 13.0 |
| + each shape tested once over the rest of the ray; shapes copied into the cells' lists | as exact | 9.1–9.3 | 12.9 |
| + instances and grids in a uniform buffer, cells/shapes/planes as texel buffers | as exact | 6.2 | 8.4 |
| + tile lists read from the buffer in the loop | as exact | 6.4 | 8.7 |
| + tile lists in shared memory | as exact | 5.9 | 8.2 |
| + a missed box reads no planes; planes four at a time | as exact | 3.8 | 5.6 |
| + exact and samples march as separate programs (kept) | as exact | 3.6–4.0 | 5.4–5.8 |

Street view, no shadow: 6.8 → 2.6 ms.

**Same work, same session** (2026-12-11, after a review of the pipeline): the headline numbers above compare
different frames. ZSE's 4.21 ms is GI, AO, PBR and a sun's shadow read from a map built in the first 24 frames;
NME's frame is visibility, stand-in shading and a sun's shadow traced every frame. Run on matching work (the walk,
1440p, 2 s + 10 s, back to back):

| GPU ms/frame | ZSE | NME |
|---|---|---|
| exact hard sun shadow traced per frame (ZSE `COURTYARD_TRACE=exact`) | 10.67 (map 0.69, picture 9.98) | 5.40 (tiles 0.13, march 3.61, shade 1.45, blit 0.21) |
| no shadow (ZSE `COURTYARD_TRACE=noshadow`, NME `NME_SHADOW=off`) | 2.16 (map 0.70, picture 1.45) | 4.30 (tiles 0.11, march 3.62, shade 0.37, blit 0.22) |

So NME's per-frame ray tracing through bricks is about twice as fast as ZSE's through its field, and NME's
camera visibility (3.7 ms) about 2.5 times as slow as ZSE's drawn shape outlines (0.70 ms plus the exact hit inside
its picture's 1.45). The pipeline itself checked out: one driver for both (581.80, the last branch for Pascal;
Vulkan 1.4.312, NME asks for 1.3), only NVIDIA's own layers load (Steam's are inactive), validation off, Slang's
optimization level changes nothing the driver compiles (`-O3` tried: same registers, same times), timestamps from
the frame's start to after the blit (NME counts its 0.21 ms blit; ZSE sums its looks' draws and counts no blit).
Real differences between the two: ZSE draws fragment shaders that read through textures and uniforms, NME's
compute shaders read storage buffers, which on Pascal skip L1 (now texel and uniform buffers where it mattered);
and the driver gives NME's passes shared memory they do not declare (march 8 KB a group, shade 4 KB, `brick_mark`
1.3 KB; partly the march's `pls[4]`, which Slang leaves indexed at run time), at no cost in occupancy beyond what
the registers already allow.

**Coarse depth, then drawn outlines** (2026-12-11, the user: try both, in that order). The most a coarse-depth start
could give, measured first: the march started 2 cm before each pixel's own hit (known from a march just before)
took 2.39 ms instead of 3.75, so a real coarse pass (per tile, with its own cost) would leave about 3 ms; not built.
The drawn way (the default since the user chose it, 2026-12-11; `NME_PRIMARY=march` brings back the march; `raster/outline.slang`, `scene_resolve.slang`): one instanced draw, 36 vertices
for each of the 18,462 placed shapes; the vertex program puts out the front faces of the shape's box (turned boxes
for boxes and convex shapes, prototype-frame bounds for spheres and capsules, 1.5 px out), drops back faces itself,
and gives one triangle over the screen only to a box touching the visible part of the near plane (the first try gave
it to every box behind the eye too: 1.5 s a frame). Each fragment meets its shape exactly along its pixel's ray
(`lib/hit.slang`, the march's test) and writes the hit's depth (reversed, `SV_DepthLessEqual`: never above the face's,
so the GPU still rejects hidden fragments first; a miss writes 0 and loses); out per pixel (instance, shape).
`scene_resolve` meets that shape again and the ground plane, into the same visibility buffer, so `scene_shade` is
unchanged. Pictures: 0.00% of pixels off the exact view in all three views, edges 100%. Found on the way: a capsule of
no length gave NaN distances that passed `shape_hit`'s range checks (the march never took them; the drawn way made them
the nearest); the checks now fail NaN.

| GPU ms/frame, the walk, 1440p, one session | NME drawn | NME marched | ZSE |
|---|---|---|---|
| no shadow | 1.41 (outlines 0.43, resolve 0.36, shade 0.39, blit 0.22) | 4.31 (tiles 0.10, march 3.59) | 2.16 (map 0.71, picture 1.45 with PBR) |
| hard sun shadow traced per frame | 2.45 (shade 1.42) | 5.40 | 10.75 |

ZSE's map draws each shape's 2D outline polygon (hull of the projected corners, computed on the CPU) at the box's
nearest depth; NME draws the box's own faces at their true depth, computed on the GPU, so the depth test is tighter.
The march stays for shadow rays and with `NME_PRIMARY=march`; `instance_tiles` serves it alone.

**Where the time goes**: `NME_STATS=clock` (with `NME_SHOTS`; `VK_KHR_shader_clock`, the `scene_march_clock`
program) prints the march's cycles per warp by section: walking the cells is now about half, the shape tests a fifth
to a third. Cycles compare only within one build (more warps in flight stretch each one's time). `NME_STATS=camera|
shadow` shows per pixel the instances entered, cells visited and shapes tested; `NME_SHADER_STATS=on` prints
register counts (march 80, shade 56; since S0d shadow 56, shade 40). Since S0d the sun's rays have lists of their own (`sun_lists.odin`). Left open: shorter
read chains in the cell walk, starting rays from a coarse pass's depth.

## S0d: shading (2026-12-11)

NME shades with ZSE's own code, not a copy. ZSE's shading model (the Cycles-fitted `pbr_*` functions from its
prelude, `godot_sky` from its courtyard) moved to `../shared/shade/shade.glsl`; ZSE appends it to its prelude, NME's
`shaders/lib/light.slang` includes it after Slang's `import glsl;` (Slang compiles the GLSL unchanged). The CPU side
(Godot's sky parameters, the sky's light as 9 SH coefficients, `linear`) moved to `../shared/shade/sky.odin`, read by
both. ZSE's pictures after the move are byte-identical (town and light check). The only seam: the shared code reads
the sky's coefficients through `pbr_sh_coef(sh, k)`, which each engine defines (ZSE from its parameter slots, NME from
a uniform block).

In NME: materials are packed as ZSE packs them (linear albedo, roughness; metallic, specular), the light block
(`Light_Block` in the town demo: the sky, its SH light, the sun's radiance, the tone mapper) is a uniform buffer.
`scene_shadow` marks shadowed pixels (the sign bit of the hit distance in the visibility buffer), `scene_shade` shades:
the sun (`pbr_direct`) and the open sky (`pbr_ambient`, no occlusion), then `pbr_display` (the file's tone mapper,
`NME_TONEMAP=linear` to compare in linear light). The check view (`NME_RENDER=exact`) shades the same way, so it stays
the picture reference.

Pictures (1600×900, linear tone mapper, ZSE with `COURTYARD_TRACE=exact COURTYARD_GI=off COURTYARD_AO=off`):

| | brightness | mean \|diff\| | pixels off > 16 levels |
|---|---|---|---|
| NME vs ZSE, town views | +0.01 to +0.03% | 0.01–0.04 levels | 0.012–0.049% (edges) |
| NME vs ZSE, light check | +0.00% | 0.00 | 0.002% |
| NME drawn vs NME exact view | 0 | 0 | 0 (max 1 level) |
| NME marched vs drawn | 0 | 0 | ≤ 0.002% |

Cycles (the light check, `../courtyard/light_check.json`, against the Cycles render made for the ZSE fit,
`../courtyard/house/reference/light_check/cycles_principled`; luminance per patch):

| | sky | ground sunlit | wall in shade | ground in shade |
|---|---|---|---|---|
| Cycles | 0.2324 | 0.1644 | 0.0746 | 0.0328 |
| NME S0d | −0.1% | +0.9% | −15.3% | +13.9% |
| ZSE, same work (no GI, no AO) | −0.1% | +1.0% | −15.3% | +13.9% |

Where NME has all the light (the sky, sunlit ground) it matches Cycles. The two shade patches miss what S2 brings: the
wall in shade lacks the sun bounced off the ground, the ground in shade gets the open sky where the wall hides some
(ZSE with its GI and AO: within 0.2–2.8% there). No new Cycles render was needed: the shading code is the one already
fitted to Cycles, and NME draws ZSE's picture.

Timing, the walk of `town_same.json`, 2560×1440 full screen, 2 s + 10 s, one session, GI and AO off in all three
(ZSE `COURTYARD_GI=off COURTYARD_AO=off`; Godot `--gi=off --ao=off`; reports `../courtyard/reports/*_s0d_*`):

| GPU ms/frame | NME | ZSE | Godot |
|---|---|---|---|
| no shadow | **1.50** (outlines 0.43, resolve 0.36, shade 0.48, blit 0.22) | 1.60 (map ~0.70, picture 0.90) | 1.60 |
| hard sun shadow, first | 2.87 (shadow 1.37, shade 0.48) | 10.09 (exact, per pixel) | 2.42 (shadow map) |
| hard sun shadow, with sun lists (below) | **2.41** (shadow 0.91, shade 0.48) | 10.03 | **2.41** |

- The shading costs 0.1 ms more than S0c's stand-in (shade 0.39 → 0.49); the rest of a shade pass is reading the
  visibility buffer and writing the frame.
- S0c's "same work" ZSE numbers (2.16 and 10.75) still had ZSE's ambient occlusion in its picture (0.55 ms); without
  it ZSE is 1.60, so without shadow the three engines are level.
- With the shadow NME was first 0.45 ms behind Godot: its exact sun ray through the bricks cost 1.37 ms against
  Godot's shadow map's ~0.83. Not S0d's shading: S0c's stand-in shade with the same ray was 1.38 (A/B in one build).
  Probes of the shadow pass (one build): the pass without rays 0.13 ms, the loop over all 19 instances' boxes 0.53,
  marching the instances a ray enters 0.71 (rays enter 0.2–0.3 instances and test about one shape on average).
- **Sun lists** (the user: build them, 2026-12-11; `src/scene/sun_lists.odin`): seen along the sun, each instance's
  world box covers a rectangle on a plane across the sun; a grid there (at most 256 cells a side; the town 256 × 178
  of 0.51 m, 28,654 entries) lists per cell the instances covering it. A shadow ray tests only its starting cell's
  (a ray starting outside the grid meets nothing). Built on the CPU at the start: the instances and the sun don't
  move yet (a GPU pass when they do). Shadow 1.37 → 0.91 ms, the frame 2.87 → 2.41, level with Godot's 2.41; pictures
  unchanged (town, light check, courtyard against the exact view: max 1 level). Godot's map draws the houses' beams
  blocky (`../courtyard/README.md`, M3), NME's shadow is exact. What is left of the shadow is the march inside
  entered instances.
- NME's shots now take the walk's camera for views given as a `walk_time` (the courtyard's walk views had no camera).
- Shadow in its own pass or inside the shade pass cost the same (1.85 vs 1.82 ms); kept apart, so each is timed.

## S2: lighting (2026-12-11, closed)

Plan (the user's go, 2026-12-11; S1, on-demand bricks for 1,000 houses, shelved as scalability rather than a feature):
S2a the Cycles judge for NME; S2b soft sun shadow (parked, below); S2c GI from
ZSE's camera-following probe cascades, rays traced exactly (done, below); S2d AO only if S2c leaves error near corners (done, below); S2e
benchmark against ZSE and Godot at full lighting (below). Agreed error (proposed): ZSE's own, light check patches within ±3%
of Cycles, whole house views within ±1%.

### S2a: the judge (2026-12-11)

NME loads `../courtyard/town_rebuild.json` (the town with the generated house, M3) as it is: 2 prototypes (world 29
shapes, house 1,025), bricks built in 107 ms (362 MB of distances, most of it the world's large boxes at 4 cm).
`../courtyard/house/fit/judge_engines.py` now takes more engines as `name=dir` after its five arguments.

    NME_SCENE=../courtyard/town_rebuild.json NME_SIZE=1600x900 NME_TONEMAP=linear NME_SHOTS=<dir> build/town.exe
    D:/Python314/python.exe -I judge_engines.py ../reference/rebuild_flat <zse> ../reference/godot <zse without the house> <out> NME=<nme dir> zse_same=<zse, GI and AO off, exact shadow>

Baseline, 1600×900, linear tone mappers, against Cycles (`../courtyard/reports/judge_s2a_baseline.txt`, sheets
`../courtyard/house/reference/nme_judge/`; Godot's shots are M3's, its build unchanged since). The house's region:
brightness / mean |levels| / blocks off by more than 16:

| view | ZSE, full lighting | NME today (= ZSE with GI and AO off, hard shadow) | Godot |
|---|---|---|---|
| house_front | +1.0% / 2.60 / 2.1% | +0.5% / 4.29 / 3.4% | +9.4% / 6.59 / 8.6% |
| house_corner | +0.4% / 3.07 / 1.8% | +0.0% / 4.60 / 3.5% | +24.1% / 10.93 / 31.2% |
| house_detail | +4.4% / 4.15 / 4.7% | +4.2% / 5.86 / 7.6% | +10.9% / 7.07 / 9.0% |
| house_high | +1.3% / 2.08 / 0.5% | −2.1% / 4.97 / 2.0% | +6.8% / 5.64 / 7.3% |

Whole pictures: ZSE −0.1 to +1.2%, NME −1.1 to +0.5%, Godot +4.5 to +8.3%.
- NME's mean brightness is already close only because two errors cancel: too bright where walls meet the ground and
  under the eaves (no AO, the sky not blocked), too dark on walls in shade (no bounce). The levels show it: NME is
  1.5–2.9 levels further from Cycles than ZSE with its GI and AO, so the levels and the >16 share are S2's measure,
  not brightness.
- NME and ZSE with the same features agree to 0.2% and 0.1 levels: the shared shading holds on this scene.
- Light check (S0d): NME wall in shade −15.3%, ground in shade +13.9% against ZSE's +0.2% and +2.8%.

### S2b: soft sun shadow, parked (2026-12-11)

The user's rule since: a feature's frame time should follow what it shows on screen; what costs far more than it
shows waits. At the scene's 0.5° sun the penumbra is 3-6 pixels wide at 1440p, about 0.4% of the walk's pixels, and
moved the Cycles house views by at most 0.04 levels. The soft shadow is kept as `NME_SOFT=on` (`scene_shadow.slang`
SOFT, `scene_shadow_disc.slang`); the hard shadow is the default, its pictures and time as before.

What was learnt (walk, 1440p, GPU ms of the shadow; the hard ray 0.89):
- Quilez's nearest miss (ZSE's `field_soft`), stepped through the bricks' samples with exact distances near surfaces:
  7.9 ms, and wrong for shells: it needs a ray w·t deep inside a blocker, the house's 20 cm walls never are (a 5° test
  sun left the house's shadow pale; the real sun past about 23 m).
- Sorting each pixel instead (dark, lit or penumbra) by exact tests of the cone round the ray: a convex shape grown or
  shrunk by w·t keeps its planes' tests linear in t, so one slab test with ±w on the slope, once a shape; penumbra
  pixels get 16 exact rays over the sun's disc (as Cycles samples it). Penumbra widths matched Cycles' within 0.3 px
  on the light check's wall (Cycles 5.3 → 2.9 px along the edge, NME 5.7 → 3.0, hard under 1.5). Cost: sort 2.0 ms
  (of it 0.39 the bricks a pad of 16 cm needs: hard ray on them 1.28), disc rays 2.9 ms in a pass of their own over a
  list of the penumbra pixels (inside the sort pass a warp waited 16 rays for one lane: 4.5). A penumbra ray costs
  about 15 ns against the hard ray's 0.24 on average: it passes right by the geometry.
- Ways left untried if it comes back: test the disc rays only against the shapes the sort found touching the cone;
  fewer rays; screen-space filtering of the hard shadow (PCSS-like); a wider sun.
- Kept in the engine: `buffer_fill` and `compute_run_indirect` (`src/engine/resources.odin`); the sun's hidden part as
  0..255 in the top byte of the visibility buffer's material (was the sign bit of the distance).

### S2c: global illumination (2026-12-11)

> 2026-12-19: the probe grid below (S2c, E2's cascade count, S2d's AO with it) was removed. GI is now
> surface cells: the light kept on the objects (src/world/gi.odin, shaders/lib/gi_cells.slang; the
> screen probes and world cache tried before them: shelved/gi_screen_probes_2026-12-19; LIGHT_CURVE.md
> has the numbers). Levers: NME_GI_CELL_RAYS, NME_GI_CELL_KEPT, NME_GI_FILTER, NME_AO=<m> (off by default).
> `NME_GI_CASCADES`, `NME_GI_AUTO`, `NME_GI_LOG`, `NME_GI_SURFACE`, `NME_GI_CHECKER` are gone.
> The old code is in shelved/gi_grid_2026-12-19.

ZSE's camera-following probe cascades (`courtyard.glsl`'s GI, after DDGI), ported to Slang with NME's exact rays:
3 grids of 16 × 4 × 16 probes, 2, 4 and 8 m apart, scrolled without copying, coarser ones taking turns; a ray's hit
brings back the sun (a hard shadow ray) and the probes' light there from the frame before (bounce 1, physical);
9 SH coefficients a probe, blended 95%; read per surface at a quarter of the resolution each way. On whenever the
scene file's `global_illumination` has `cascades` (`NME_GI=off`, `NME_GI_BOUNCE=<x>`); shots draw 150 frames a view
first (`NME_SHOT_FRAMES`). Files: `shaders/lib/gi.slang` (the probe maths), `lib/gi_common.slang` (bindings),
passes `gi_place`, `gi_rays`, `gi_depth`, `gi_update`, `gi_gather`, read back by `scene_shade_gi` (`lib/light.slang`'s
`shade_surface_lit`); `src/demos/town/gi.odin`; `buffer_update` in `src/engine/resources.odin`.

What differs from ZSE, each measured (walk of `town_same.json`, 1440p, GPU ms):
- First port, ZSE's choices with exact rays: GI +5.2 ms (rays 1.79, gather 1.27, read-back in the shade +1.82).
- Read-back: the gather's texels carry their own surface (normal, distance), bilinear on the 4 texels round a pixel on
  its surface, the 12 round them only when none is: shade +1.82 → +0.40.
- Visibility: 8 exact rays per texel to its probes were 1.10 of the gather's 1.25. Replaced by DDGI's own test
  (each probe keeps its rays' distances, mean and mean², in 8 × 8 octahedral texels; Chebyshev's bound): gather 0.20,
  depth maps 0.06; the judge as good or better (house_detail levels 4.10 → 3.96).
- Rays: the bare ray about 0.8, the sun ray at the hit 0.64, the bounce look-up 0.41 (64 rays the finest grid). 32
  rays for every grid: 1.86 → 1.28; frame-to-frame noise (two runs' shots) 0.2-0.33 → 0.33-0.44 levels mean, the
  share off by more than 2 lower.
- Probes inside shapes step out to the most open of 26 directions at 0.15, 0.3, 0.45 spacing, by the bricks'
  distances (ZSE follows its volume's gradient): 0.12 ms.

Timing, one session (reports `../courtyard/reports/*_s2c_*`), GPU ms:

| | GI off | GI on | GI's cost |
|---|---|---|---|
| NME (no AO) | 2.41 | 4.46 | +2.06 (rays 1.28, read-back +0.40, gather 0.20, place 0.12, depth 0.06, update 0.02) |
| ZSE, AO off / on | (2.53, S2b) | 4.27 / 4.31 | about +1.7 |
| Godot SDFGI, SSAO off / on | (2.35, S2b) | 4.88 / 5.33 | about +2.5 |

Judge (`../courtyard/reports/judge_s2c.txt`, sheets `../courtyard/house/reference/nme_judge_s2c/`), house region
brightness / levels / >16%:

| view | NME S2c | NME S2a | ZSE, full lighting |
|---|---|---|---|
| house_front | +0.7% / 2.64 / 2.7% | +0.5% / 4.29 / 3.4% | +1.0% / 2.60 / 2.1% |
| house_corner | +0.8% / 3.07 / 2.4% | +0.0% / 4.60 / 3.5% | +0.4% / 3.07 / 1.8% |
| house_detail | +4.9% / 4.02 / 6.0% | +4.2% / 5.86 / 7.6% | +4.4% / 4.15 / 4.7% |
| house_high | +2.4% / 1.94 / 0.6% | −2.1% / 4.97 / 2.0% | +1.3% / 2.08 / 0.5% |

Whole pictures −0.1 to +1.2%. Light check against Cycles: wall in shade −15.3% → −0.6%, ground in shade +13.9% →
+2.8%, sunlit ground −0.3%: within the agreed ±3%. NME now draws as close to Cycles as ZSE with its GI and AO in
levels; ZSE keeps a lower >16% share near the house (its AO darkens wall feet and eaves: S2d's question).

### S2d: the houses on the ground, and ambient occlusion (2026-12-11)

The user saw the houses hover. They did, 27 cm, in every engine and in Cycles: the scene files placed House2 by its
lowest point, two stair posts reaching 27 cm below its walls (copied faithfully from the original model). Fixed in the
scene files, their scripts and Blender's placement; Cycles' house views rendered again (`../courtyard/house/fit/README.md`,
"The house on the ground").

AO: ZSE's `courtyard_ao` (Unreal's distance-field AO: 5 cones, radius from the file's `ambient_occlusion`, strength 0.3)
on the bricks' distances, in `gi_gather` at a quarter of the resolution, multiplied into the probes' light
(`lib/gi_common.slang`'s `scene_ao`; `NME_AO=off|<metres>`). Measured on the way:
- First port: +0.68 ms (every instance's box read at each of 20 samples, 19 instances in the town of 18 houses).
  Listing the instances within the radius once per texel and 3 samples a cone (ZSE's fit found 3 as good as 4):
  +0.11.
- It darkened the light check's open wall by 13%: outside an instance's grid the distance was the grid box's, a
  voxel (4 cm) short. Now the larger of that and the distance to the shapes' own box (`instance_dist`).

Judge, house on the ground, against the new Cycles views (`../courtyard/reports/judge_s2d.txt`), house region
brightness / levels / >16%:

| view | NME, GI + AO | NME, GI | ZSE, full lighting | Godot |
|---|---|---|---|---|
| house_front | −0.3% / 2.30 / 1.1% | +0.7% / 2.42 / 2.3% | +0.4% / 2.34 / 1.3% | +9.2% / 6.54 / 8.7% |
| house_corner | −0.5% / 2.76 / 0.8% | +0.9% / 3.14 / 2.4% | +0.8% / 2.99 / 1.0% | +22.8% / 11.03 / 32.1% |
| house_detail | +2.1% / 2.99 / 2.0% | +4.2% / 3.75 / 5.5% | +2.9% / 3.37 / 2.5% | +9.9% / 7.07 / 8.7% |
| house_high | +1.0% / 1.85 / 0.2% | +1.7% / 2.15 / 0.7% | +0.4% / 2.15 / 0.7% | +6.3% / 6.09 / 8.7% |

Whole pictures −0.7 to +0.3%. Light check: wall in shade −1.6%, sunlit ground −0.1%, ground in shade +2.8%. NME is
now nearer Cycles than ZSE on every house view.

Timing, one session, the walk of `town_same.json` (houses on the ground), 1440p, GPU ms (reports
`../courtyard/reports/*_s2d_*`): NME GI off 2.38, GI 4.52, GI + AO 4.63 (gather 0.20 → 0.31); ZSE GI 4.23, GI + AO 4.26;
Godot SDFGI 4.85, + SSAO 5.30.

### S2e: S2 closed (2026-12-11)

Agreed error met: the light check's patches within ±3% of Cycles (wall in shade −1.6%, sunlit ground −0.1%, ground in
shade +2.8%; S0d had −15.3% and +13.9%), whole house views within ±1% (−0.7 to +0.3%). Near the house NME is nearer
Cycles than ZSE with its full lighting on every view (levels 1.85-2.99 against 2.15-3.37; S2a's NME 4.29-5.86), and
far nearer than Godot (6.09-11.03).

Full lighting, the walk of `town_same.json`, 1440p, one session (S2d's runs), GPU ms:

| | frame | its lighting |
|---|---|---|
| NME: hard sun shadow, probe GI, AO | 4.63 | shadow 0.87, GI rays 1.37, gather + AO 0.31, read-back +0.41, the rest 0.17 |
| ZSE: soft shadow from its sun map, probe GI, AO | 4.26 | GI rays 0.85, GI + AO pass 0.68, picture 1.67 |
| Godot: PCSS shadow map, SDFGI, SSAO | 5.30 | |

NME is 0.37 ms behind ZSE, nearly all of it the probes' rays (exact through the bricks: 1.37 against ZSE's 0.85 marched
through its baked volume), and 0.67 ms ahead of Godot. What S2 left:
- The soft sun shadow is parked (S2b: 0.4% of the pixels for 2-5 ms); NME's shadow is hard, ZSE's and Godot's soft.
- The probes' rays are the one pass where NME costs clearly more than ZSE; cheaper rays (the bricks' samples instead
  of exact shapes, or a shorter reach for the finest grid) would be the first thing to try if it matters.
- Cycles' views of the house on the ground are `../courtyard/house/reference/rebuild_flat_s2d`, the judge's reference
  from now on.

## S3: procedural surfaces (2026-12-11, started)

The first piece of the shared procedural library (objects, surfaces, effects): every piece is a
formula in ../shared written once for ZSE (GLSL) and NME (Slang), its numbers a JSON block in the
form a scene material takes, tuned in a preview program before it goes into a scene.

### S3a: setts on the ground

- The formula: ../shared/surface/setts.glsl (setts in wandering rows, each turned, chipped and
  pitted, domed and tilted; dirt filling the joints and climbing the edges, with lumps, pebbles and
  gravel; bump only, the ground stays flat). CPU side setts.odin (parsing, packing, the mean albedo
  and roughness seen from afar); the tuned numbers setts.json, after Jeremy Estrellado's Substance
  cobblestones (the user chose the version with the dirt in the stones' colour).
- Every layer fades by the pixel's footprint (t × pixel angle / slant^0.25) into the mean, skipped
  once faded; past half a sett the formula returns the mean at once. GI's rays and the flat fallback
  (NME_SURFACE=off) use the same mean (scene/gpu.odin).
- The preview: `build.bat preview`, `build\preview.exe` (2×2 views, keys 1-4/0, F12 saves; redraws
  when the JSON is saved). The town: town_same.json's paving has `"surface": "../shared/surface/setts.json"`;
  scene_shade draws it on ground pixels.
- Cost, the walk at 1440p with GI + AO, one session (surface off / on / off): first port +1.48 ms;
  faded layers skipped and an early exit far away +0.76; one hash per sett, small-angle turn, one
  dirt octave: shade 0.88-0.90 -> 1.56 ms, total 4.59-4.63 -> 5.24 (+0.65). The base layers (cells,
  edges, dirt cover) are +0.45 of it, the small details +0.25. Godot's flat-ground frame was 5.30.
- ZSE and Godot (later that day) run the same setts.glsl: pictures alike in all three
  (`../courtyard/shots/setts_three_engines.png`). One session, 1440p, GPU ms, surface off -> on:
  NME 4.60 -> 5.27 (+0.67), ZSE 4.27 -> 5.11 (+0.84), Godot 5.29 -> 7.28 (+1.99, probably its
  fragment run twice: depth prepass and colour pass). Details in ../courtyard/README.md, "Setts on
  the ground".
- The judge (2026-12-12): Cycles draws them through ../shared/surface/setts.osl (an OSL port, full
  detail); ../courtyard/house/reference/rebuild_flat_s3a, town_rebuild.json's paving has the surface.
  Whole house views, brightness against Cycles / levels: NME -0.8..+0.1% / 1.45-1.89, ZSE
  -0.5..+0.6% / 1.46-2.10, Godot -0.1..+3.4% / 2.54-3.53 (../courtyard/reports/judge_s3a.txt,
  ../courtyard/README.md, "Setts on the ground").
- S3a closed 2026-12-12 (the user). Left: the setts' motion shimmer not checked; the engines'
  levels against Cycles are 0.4-1 higher than on the flat ground (detail drawn once a pixel).

### Traced-pass versions of objects (2026-12-12)

The rule since (the user): coarse shape as geometry, sub-centimetre detail as material, simpler versions for
the traced passes, geometry only where an outline or a visible shadow changes. First piece, the traced
versions: `shared/shape`'s `Shape.fine` (camera only: no ray meets it) and `Shape.relief` (shadow rays meet
it, GI and AO rays don't), marked by `gen.house_generate` (`House_Params.trace`: relief 8 cm, small 5 cm).
NME orders a prototype's shapes lit, shadow-only, camera-only (`Prototype.traced`, `.lit`); the bricks build
a second grid for the GI's and AO's rays where the sets differ (`top.grids[LIT_GRIDS + proto]`,
`GRID_BASE` in `lib/march.slang`, set by `lib/gi_common.slang`). `NME_TRACE=all` traces everything,
`NME_TRACE_GI=all|pieces` gives GI every shadow shape, or the pieces but not relief (the default until
E3c, now walls, roofs and panes only).

House2 (1,206 shapes): 127 fine, 259 relief. The walk of `town_same.json`, 1440p, one session, GPU ms:
everything traced 5.69 (GI rays 1.62); the default (shadows without fine, GI without fine and relief) 5.45
(1.38); GI on walls, roofs and panes only 4.71 (0.77). Pictures: shadows without the fine pieces unchanged;
without the relief they lose the beams' thin shadow lines (kept). Walls-only GI against Cycles (corrected
house, `../courtyard/house/reference/rebuild_flat_s3b`): shaded walls too bright, house regions 0.5-1 level
further off, so it is not the default; GI needs merged stand-ins of the stair, balcony and roof frame. That
work, and the house's shape count (1,206 shapes from a 12,760-triangle, 487-part model), moved to the
Converter project (`../converter/README.md`) the same day; engine work goes back to box scenes.

## E0: plain shapes without bricks (2026-12-12)

The first step of the engine roadmap (`CONCEPT.md` §7.1; the user: back to minimal box scenes). The scene
file's boxes and props (prototype 0, the world) are no longer bricked: each is an instance of its own
(`Instance.first`, `.count`: a range of its prototype's shapes) flagged `INSTANCE_EXACT`, with its shape's
own bounds, so the sun lists, the camera's tile lists and the AO's near lists pick it alone. Rays meet its
shape exactly (`trace_instances`), distances (AO, probe placement) are the shape's exact distance
(`instance_dist`). An upright, unrounded box is also `INSTANCE_BOX`: its world bounds are the shape, so
rays and distances read no shape at all (material and number in the instance). The exact prototypes'
shapes head `list_shapes` with the same numbers as in the scene's shapes, so the march's bindings are
unchanged. Houses keep their bricks. `NME_WORLD=bricks` brings back the bricked world.

- Memory and start: `town.json` 246,347 bricks (359 MB) built in 95 ms -> none, 4 ms; `town_same.json`
  94 -> 33 MB.
- Pictures (1600x900, against the bricked world): the light check unchanged; `town.json` differs at
  0.2-0.9% of pixels: the bricked AO's faint 4 cm grid on large walls is gone and inside corners darken
  as the exact distance says. Box fast path against the exact shape path, and the marched camera against
  the drawn one: no pixel off by more than 16.
- The walk, 1440p, 2 s + 10 s, one session, GPU ms:

| | bricked world | E0 | ZSE |
|---|---|---|---|
| `town.json` | 3.87 (shadow 1.04, GI rays 0.71, gather 0.43, place 0.04) | **2.64-2.66** (shadow 0.35, GI rays 0.19, gather 0.31, place 0.23) | 3.46 |
| `town_same.json` | 5.54 | 5.40 | |

- Left: probe placement went 0.04 -> 0.23 ms (each placement walks 30 instances, 79 times for a probe near a
  surface; a probe deep inside a box now skips the rings it cannot leave). A near list per probe, as the AO
  has, would be the fix if it matters. The parked soft shadow (`NME_SOFT=on`) ignores exact instances.

## E1: the runtime (2026-12-12)

NME is now a library a program drives. `src/world` (package `world`) holds what the town demo built at its
start: `open(&w, &gpu, "scene.json")` reads a scene file and builds every pass; between frames a program
calls

- `box(w, center, size, "material", yaw) -> Id`: a new box in one of the file's materials (by name),
- `place(w, "house2#0", at, yaw) -> Id`: another placement of one of the file's objects (shares its bricks),
- `find(w, "ball") -> Id`: one of the file's own boxes and props, by name,
- `move(w, id, at, yaw)`, `position(w, id)`, `remove(w, id)`, `count(w)`,

and `draw(&w, eye, forward, t)` inside the frame. Changes are written at the next draw, inside its frame
(`eng.writes_begin`, `buffer_write`, `writes_end`: a 16 MB staging buffer per frame in flight): the
instance table (`Top_Block`'s head and the check view's copy), the list of drawn shapes when objects come
or go, new shapes into the world prototype's reserved room (`scene.WORLD_ROOM`, 4096; the houses' shapes
start after it) and into `list_shapes`, new materials, and the sun lists (rebuilt on the CPU when anything
moved: well under a ms for 54 instances; the roadmap's "on the GPU" is not needed yet). Every object
moves about its own middle: the file's boxes and props are now kept about their middles with the instance
there (pictures unchanged). Boxes a program adds are exact (`INSTANCE_BOX` when unturned); up to 512
objects (`MAX_INSTANCES`).

The engine gained input (`src/engine/input.odin`: `key_down`, `key_pressed`, `mouse_down`, `mouse_moved`,
`mouse_capture`, read once a frame in `frame_begin`) and on-screen text (`text.odin` + `shaders/text.slang`:
NME's own 5x7 pixel font, ASCII 32-126 with lower case, drawn over the frame; no third-party font). The town demo
(`src/demos/town`) is now a program on the world: W A S D / Q E and the right mouse button leave the
walk for a free camera (Shift faster, F1 back), F2 stats (FPS, frame and GPU ms, objects, shapes drawn,
camera), F3 (or `NME_DEMO=boxes`) 24 boxes added on the street, circling and bobbing every frame, and
the file's ball rolled. Benchmarks and shots run as before, without the text. F12 saves a debug shot (`debug/town-<UTC time>.png` and a `.txt` with the camera, the held time and a PowerShell line that draws the view again: `NME_CAMERA`, `NME_TIME`, `NME_SHOT`). `run_town.bat` starts it with one click.

- Pictures (1600x900, against E0's): no pixel off by more than 16 on the light check and `town.json`;
  0.004-0.010% on two `town_same.json` views (GI's random rays, as between two runs). The moving boxes
  cast and take shadows and GI.
- Probe placement had grown with every object (0.23 -> 0.50 ms with the 24 boxes: each probe near a
  surface read every instance's box at 79 places). Each probe now lists, once, the instances that can be
  nearest within its search (exact: one further than the ground's distance + twice the search radius never
  is): 0.50 -> 0.12 ms.
- The walk, 1440p, 2 s + 10 s, one session, GPU ms:

| | E0 | E1 static | E1, 24 boxes moving |
|---|---|---|---|
| `town.json` | 2.65 | **2.56** | 2.75 (drawn +0.05, GI rays +0.06, AO +0.08) |
| `town_same.json` | 5.40 | 5.32 | 5.50 |

  ZSE `town.json` 3.46 in the same session.
- Left: the AO's near list still reads every instance's box per pixel (0.003 ms per object at 1440p); with
  hundreds of objects a grid of instances (as the sun lists, from above) would serve AO, probe placement
  and the march's tile lists alike. The parked soft shadow ignores exact instances.

### E1b: light leaking into narrow gaps between boxes (2026-12-12)

Found with F12 (`debug/`): the shaded faces of the courtyard's 0.5 m walls showed warm, blotchy patches
where they face the 1.5 m alleys beside the inner blocks; the houses were fine. Cycles (`courtyard/reference/
blender_reference.py`, the same view in `town.json`) has those faces dark: 48 and 64 display levels against
78 on the open wall; NME drew 83 and 90. The cause, found by reading the probes back (`eng.buffer_read`)
and redoing the gather for one pixel in Python: the finest cascade ends there, so the next coarser (4 m)
took over, and every one of its probes round the alley was behind a wall or inside a block. With none
visible, `gi_cascade_light` fell back to their mean without visibility: the courtyard's sunlit light came
through the wall. The bricked world (S0-S3) hid it: probes inside its blocks counted as open and visible.

- When no probe of a cascade sees the point, the next coarser takes it (the coarsest keeps the mean).
- Probes are also used only if none of the exact shapes (boxes and props) in the cell's reach stands
  between them and the point: the probes' depths alone let light through the 0.5 m walls. Listed once a
  cell (1-3 instances), tested exactly; the houses keep the depths alone (a ray through their bricks for
  each probe cost 1.4 ms in `town_same`).
- The alleys: 56 and 70 against Cycles' 48 and 64 (were 83 and 90); the open wall unchanged. The standard
  views: 0.04-0.11% of pixels moved by more than 16 levels, all in such gaps.
- Cost: GI gather 0.31 -> 0.46 ms; the walk (1440p) `town.json` 2.56 -> 2.72 GPU ms (ZSE 3.46),
  `town_same.json` 5.32 -> 5.42.

## E2: moving things, queries, debris (2026-12-12)

ZSE's 3D courtyard state (rung 6b, `../courtyard/courtyard.json`): its east wall breaks under three hits at
2.5, 5.0 and 7.0 s of the walk's 12 s loop, every removed cell flies off as a piece, and the loop starting
over mends the wall. Shadows, GI and AO see the holes and the pieces; moving objects already worked (E1).

**The fracture is shared.** `../shared/gen/fracture.odin` (package `gen`) is ZSE's `field_fracture`,
`field_break`, `field_cell` and its debris's piece cutting, ported: `fracture_make`, `fracture_break`,
`fracture_planes`, `convex_cut` (corners, faces with the box's own first, centre of mass, volume). Against
`fracture.py`: 2 x 13 x 44 cells, 86 removed, checksum 43399 as there; all 86 pieces' centres within 5 µm.

**The broken wall is made of what NME already draws** (`src/world/breakable.odin`; `breakable`, `hit`,
`mend`, `cell_piece`). Whole, it stays its one box. Once broken: round each hole a region (the box of its
removed cells, merged where they meet, through the thickness); outside the regions a few plain boxes (the
regions' edges cut the wall into rectangles, merged into runs); inside, every cell left that reaches into a
region, a convex shape of its own. A cell may stick out of its region into a box: both are solid, nothing
shows. The courtyard after three hits: 9 boxes and 159 cells. All 1144 cells are cut at load (54 ms), so
a hit costs about 0.1 ms. Convex shapes gained inner faces: their planes ordered own faces first, how many
in the shape's (otherwise unused) `round`, and `shape_hit` reports an inner face, drawn in the shape's
`core` material (`rubble`) by the resolve and the march (`hit_material`). New world calls: `convex(w, at,
turn, planes, outer, lo, hi, material, core)` (planes into a block of 32 per world shape slot,
`scene.WORLD_PLANES`), `move_turned`, `solid`.

**CPU queries** (`src/world/query.odin`; since 2026-12-27 a tree of the objects and one grid a kind, not one over the world: WORLD_IN_PIECES.md, 4.4): `distance(w, p) -> (d, id)` (never more than the true one nor
than 1 m), `distance_normal`, `ray(w, o, dir, t_max) -> Ray_Hit{t, normal, id}` (exact, the ground too) and
`overlap(w, lo, hi, &ids)` (shapes' boxes), over the renderer's own shapes of any prototype, binned into a
grid of 1 m cells (rebuilt at the first query after a solid object moved, came or went). Objects are solid
unless a program says otherwise (`solid`: debris in flight would meet itself). Checked on the courtyard: the
wall at 10 m with its normal, nothing through a hole, the ball's top at 1.8 m. `find` now returns a file
object only while it exists (a broken wall's slot is reused by its parts).

**Debris** (`src/world/debris.odin`): ZSE's solver on those queries: 4 substeps a frame, gravity, each
corner against `distance` (impulses with restitution and Coulomb friction, pushed out by the deepest),
pieces in flight against each other's planes, a piece slow for 0.3 s freezes and becomes solid. Each piece
is a convex object, moved every frame; every pass sees it exactly. The start velocity and spin are the
file's debris note (`src/demos/town/destruction.odin`, the same hash chain as ZSE and Godot). The same run
gives the same pile every loop: all 86 at rest, 5 left lodged in the holes (ZSE 2, Godot 7). CPU a frame:
solver 0.27-0.30 ms, the world's writes (instances, groups, sun lists) 0.09-0.10 ms; ZSE's debris +0.37,
Godot's physics +2.74.

The town demo takes the file's `destruction` (`NME_DESTRUCTION=off|static`: none, or all hits at the start
as rung 6a; `NME_DEBRIS=off`: holes without pieces) and `NME_FIXED_DT=<s>` (the clock a fixed step a frame,
as ZSE's `ZSE_FIXED_DT` and Godot's `--fixed-fps 60`; the bench scripts had set it with no effect until
now). `courtyard.json` names no GI cascades (ZSE's fixed grid); NME takes 3, as its probes always follow
the camera. `NME_GI_CASCADES=<n>` overrides any file's count. Measured on the courtyard (rung 6a against
Cycles; 1440p live + debris): 1 cascade 3.41 ms, 2 3.79-4.02, 3 3.87 (wall whole 2.61 / 2.78 / 2.87). 2 and 3
draw the same picture here. With 1, GI ends 16 m from the eye: in `high` the far walls and the ground
outside come out 5 levels brighter (7.3 levels off Cycles there, against 2.2 with 3). In `walk_9s` the
far wall's shaded face is closer to Cycles with 1 (1.8 against 4.2): the 4 m cascade lights it a
little too much, a milder case of E1b's leak.

**The count follows the view** (`src/world/gi.odin`'s `gi_choose`; the file's count is now the most). The
gather counts its texels by how many cascades each wants (`gi_irradiance`'s `need`: up to the first
that gives at least half its light, inside its grid with old probes that see the point; a cascade not
read, by its grid alone) and a tiny pass (`shaders/gi_need.slang`) copies the counts to a host-visible
buffer the CPU reads 3 frames later. The count is the fewest that leave at most 1 texel in 10,000
wanting more. A cascade coming in is first updated alone for 36 frames (its probes start afresh), then
fades in over 30; one going waits for 60 frames of fewer being enough, then fades out over 30. Memory
is the most's; only the updated ones are dispatched. `NME_GI_CASCADES=<n>` or `NME_GI_AUTO=off` pins
the count, `NME_GI_LOG=on` prints each change and the counts every 120 frames; F2's stats show it.

- The rule's first form (all of a point's light from one cascade) kept 3 on the courtyard's walk: the
  upper halves of its 6 m walls lie in the finest cascades' blend band at their top, where the third's
  share changed no pixel. At half: the walk 2 (10-20% of texels want the second, none the third),
  `high` 3, the town's walk 3 (its far street). 1 is never enough here: the walls' tops need the second.
- Pictures against the count pinned at 3: no pixel off by more than 16, max 7, as between two runs, on
  the courtyard's three views and the town's four.
- 1440p GPU ms, auto against pinned 3: courtyard wall whole 2.81 / 2.89; live + debris 3.78 and 3.85 /
  4.18 and 3.87 (the gather varies by up to 0.3 ms between runs); `town.json` 2.71 (2.69 pinned,
  earlier): the measure costs nothing visible. A small win; 1 cascade's 0.45 ms would need a taller
  finest cascade (4 layers of 2 m now).

**Against Cycles** (rung 6a, the holes standing; fresh renders by `courtyard/reference/blender_reference.py`
at 1024 spp: the EXRs in `reference/xcheck/cycles_principled/` have a rolled camera from before the script's
camera fix; the ones beside them are Mitsuba's). Display levels, over the pixels the holes change in NME
(patches, broken faces, the view through) and the whole frame:

| view | holes: NME | Cycles | whole: NME | Cycles |
|---|---|---|---|---|
| walk_9s | 105.7 | 104.7 | 90.6 | 89.4 |
| high | 89.6 | 89.1 | 79.9 | 79.9 |

`../courtyard/shots/nme_e2/holes_nme_vs_cycles.png` (NME left, Cycles right); live frames
`debris_high_460.png`, `debris_high_700.png` (the `high` view at 7.7 and 11.7 s).

**Cost, and what it took** (1440p, 2 s + 10 s, fixed 1/60 s a frame, one session, GPU ms):

| courtyard.json | first | + groups | + AO cull | + probe search (now) |
|---|---|---|---|---|
| wall whole | 2.84 | 2.89 | 2.88 | 2.87 |
| holes standing (6a) | 4.69 | 3.95 | 3.77 | **3.67** |
| live, no debris | 4.15 | 3.66 | | |
| live + debris (6b) | 5.18 | 4.37 | 4.10 | **3.87** |

ZSE in the same session: live, no debris 3.30; live + debris **3.68**. `town.json` 2.69 (E1b 2.72).

- First version: the camera (drawn outlines) and the shadow (sun lists) hardly noticed the ~170 cells and 86
  pieces, but the GI's rays, probe placement, the gather's near list and AO each looped over every
  instance's box: +2.3 ms.
- **Groups** (`src/scene/groups.odin`): the instances in at most 64 groups, a box round each: big ones
  (over 4 m: walls, houses) alone, the rest along a Morton curve of their middles in equal runs; in
  `Top_Block` after the grids (`groups`, `members`; 56 KB of the 64). Those loops test the groups first.
  Rebuilt with the instance table. 5.18 -> 4.37.
- **AO**: a sample hides nothing past `TAN·t`, so shapes whose box is further (or further than the nearest so
  far) are not read: exact, 4.37 -> 4.10.
- **Probe placement**: the open test reads only shapes within `GI_CLEAR`; the search round a probe caps each
  place's distance at the ring's radius r (more is as open as can be chosen), so only shapes within 2r of the
  probe are listed: probes on the wall's face had listed over 16 and searched the whole scene at each of 26
  places. 4.10 -> 3.87. Pictures unchanged (GI noise) on both scenes.
- Left: probe placement 0.27 ms with the debris (0.02 whole), the GI rays and gather +0.2 and +0.4 ms: the
  cells and pieces seen exactly. The gather's exact test lists 8 instances at most, so in a pile some may be
  missed (light through a gap between pieces). Piece-to-piece contacts are corner against plane (pieces
  stand on edges now and then, as in ZSE).

## E3: lights (2026-12-12)

Point and spot lights with hard traced shadows, and glowing surfaces. The test scene is
`../courtyard/courtyard_dusk.json`: `courtyard.json` without the destruction, the sun 6° up, warm
and dim (energy 0.5), the sky at 0.12 of its energy (`sky.energy`: Godot's sky `energy_multiplier`),
four coloured point lights circling at 1.2-3.5 m (150-250 W), a spot from the north-west corner
on the crate (3000 W, 35°, blend 0.3), and a glowing lantern on the west wall (radiance 25).

**Units are Blender's, so Cycles judges them as they are.** A point light of P watts sends P / 4π
W/sr every way; checked with one Cycles render: 0.5066 at 2 m from 100 W on albedo 0.8, as the
formula gives (Blender 5's default world adds a grey 0.05 sky; it has to be black for this). A spot
is a point light masked by its cone (Cycles' `spot_attenuation`: a smoothstep over `(1 - cos half
angle) × blend`). Emission is radiance: colour (sRGB) × `emission_strength`, as Blender's Emission
Strength (strength 1 shows as 1.0). Every light ends at a range, smoothly (`(1 - (d/r)^4)²`, as
Godot's window): by default where its irradiance falls to 0.002 W/m².

- **Scene file:** `lights: [{name, kind: point|spot, at, color, power, range, aim, size, blend,
  orbit: {center, radius, seconds, phase}}]`; materials gain `emission`, `emission_strength`,
  `emission_unlit`; views gain `time` (the clock held there while shooting: moving lights at known
  places; `courtyard.json`'s `high` already had one, for the destruction).
- **World:** `light_point(w, at, color, power, range)`, `light_spot(w, at, axis, size, blend, color,
  power, range) -> Light_Id`, `light_move`, `light_set` (power, colour; 0 switches it off),
  `light_remove`; at most 32 (`MAX_LIGHTS`: a pixel's lights are the bits of one u32). The file's
  orbiting lights move with `draw`'s clock.
- **Shadows** (`scene_lights.slang`): after the sun's, a ray per visible pixel to each light that
  reaches it, exact through every shape (the instances' groups first, as the GI's rays); the lit
  ones as bits in `light_mask`. `scene_shade` adds each lit light's `pbr_direct` with the pixel's own
  albedo, roughness and normal (the setts' bump too), and the material's emission.
- **GI:** the probes' rays add the lights (a shadow ray each) and the glow at what they hit, so the
  lights bounce.
- **Glowing objects get a light of their own** (`lights_from_glow`): a file box or prop in a glowing
  material gets a point light at its middle sending what its surface sends, π × radiance × area W.
  Up close it is capped at the surface's brightness (`I / (d² + area/4π)`), and its shadow rays stop
  half the object's diagonal short of the middle. The probes' rays then leave that glow to the light,
  so it is not counted twice. Without it the lantern's glow reached the scene only through the
  probes, 2 m apart, and the patch Cycles shows on the wall round it was missing: 2.9 levels off on
  `walk_3s`, 5.2% of 8x8 blocks off by more than 8 (`../courtyard/shots/nme_e3/dusk_before_glow_light.png`).
  `emission_unlit: true` leaves an object to the GI alone. The light follows its object and goes when
  the object does.

**Against Cycles** (1024 spp, `blender_reference.py` now places the file's lights at each view's time
and sets emission and sky energy). Display levels, linear tone, 1600x900:

| view | NME | Cycles | mean abs diff | 8x8 blocks off by > 8 levels |
|---|---|---|---|---|
| walk_3s | 59.6 | 60.6 | 1.22 | 0.4% |
| walk_9s | 57.3 | 58.3 | 1.11 | 0.0% |
| high | 32.7 | 33.2 | 0.76 | 0.1% |

`../courtyard/shots/nme_e3/dusk_nme_cycles_diff.png` shows NME, Cycles and the difference (mid grey: equal; 4× gain).

**Godot** (`../courtyard/godot/main.gd`): `OmniLight3D` and `SpotLight3D` per light, energy P / 4π²
(Godot's energy × π is the irradiance facing it at 1 m, as for its sun), attenuation 2 and NME's range,
all on the lights themselves, default cube-map shadows; emission and sky energy on the material and
sky; glowing objects get the same light, the object casting no shadow. The pools match NME's (`dusk_nme_vs_godot.png`).
Godot's spot fades across its whole cone (its own model), so it looks dimmer than Cycles' and NME's.
Its SDFGI also spreads the lantern's emission, on top of the light.

**Cost.** Full screen at 2560x1440, 2 s + 10 s, GPU ms (after the speed-up below; first build in brackets):

| | NME | Godot |
|---|---|---|
| `courtyard_dusk.json` (6 lights with shadows: 4 points, the spot, the lantern's) | **5.67** (7.08) | 9.81 |
| the same, light shadows off | | 6.79 |
| `courtyard.json`, day, no lights | 2.83 | |

NME's lights' shadows: 1.87 ms (3.38 at first: 0.56 ms a light, every pixel within reach of all six);
shading +0.85, GI rays +0.07. Godot's 6 shadow cube maps cost 3.0 ms.

**The soft sun (S2b), reconsidered:** `NME_SOFT=on` now measures 0.23 ms against the hard shadow's
0.25, but only because the parked path never learned E0's exact shapes. It ignores them, so the
courtyard casts no sun shadow with it. Making it real means porting its cone test to exact shapes,
at a cost not known yet. For a 0.5° sun the penumbra is a few pixels wide, so it stays parked (cost
follows impact).

## E3b: the dusk town, and the lights' shadows faster (2026-12-12)

`../courtyard/town_dusk.json`, written by `../courtyard/make_town_dusk.py` from `town_same.json`: the
same 18 houses, sun and sky as `courtyard_dusk.json`, and in each house the window pane facing the
street most (its outward normal towards the town's middle, the larger first: here the ground floor's
0.97 x 2.28 m one) lit: a glowing box 2 mm round the pane (prop `window_<house>_<k>`, material
`window_lit`: radiance 6, warm, `light_range` 12 m), and `facing` (its outward normal, for Godot).
`--per-house n` lights more (past 32 lights in all it needs the per-tile lists below), `--strength`,
`--range`. The house's files are only read.

- **Panels.** A glowing box thinner than a tenth of its next side gets a panel light: radiance ×
  face area × |cos| W/sr (both faces; a Lambertian rectangle), capped close by as a disc is on its axis
  (`I / (d² + A/π)`), its shadow rays stopping at its face. A point light there (E3's glow light) would
  have sent the window's light sideways into the wall and been 4x too dim straight out.
- **`light_range`** (material, m): where a glowing object's light ends. The windows' default range
  (down to 0.002 W/m²) was 80 m: every pixel of the town in reach of every window.
- **Godot:** a panel is a `SpotLight3D` along `facing`, 90° half angle, angle attenuation 1 (its
  falloff `1 - (1 - cos)^1` is the panel's cos), energy radiance × area / π.
- **Cycles:** `blender_reference.py` now places the file's `houses` (their OBJ, the generator's shapes,
  as Godot draws them).

**Against Cycles** (512 spp, linear tone, 8x8 blocks): NME 22.0 / 23.5 against 26.2 / 27.5 on
`houses_street` / `dusk_street`, mean |diff| 4.4 / 4.3. NME is about 4 levels darker all over, walls and
ground alike, with or without the windows (the courtyard at dusk is within 1): the town's sky light and
GI at dusk, not the lights; open. The pools under the windows are brighter in NME right by the wall (a
2.2 m² window as one panel point; up to ~16 levels in 0.3-0.7% of blocks). Cycles agrees with NME that
the 6° sun leaves the streets in the houses' shadow; Godot lights them (its sun's shadow map loses the
long shadows). `../courtyard/shots/nme_e3/town_dusk_nme_cycles_diff.png`, `town_dusk_nme_vs_godot.png`.

**The lights' shadows, faster.** E3 traced a ray a light at every pixel. Now three passes:

1. `scene_lights_half`: every 2nd pixel each way, its lights in reach and the ones it sees.
2. `scene_lights`, a thread a 2x2 block (each pixel's surface read ~3 times, not 9): a pixel takes a
   light from the samples round it when they all saw it or all didn't, lie on its surface (normal within
   25°, on its plane), and so do its 4 neighbours (thin shadows along a shape's rim fall between samples:
   without this, 0.1% of pixels were lit in 1-pixel slivers where the wall meets the ground); it tests
   only the lights its samples had in reach. The rest goes to a list.
3. `scene_lights_edges`: the listed (pixel, lights), one a thread (traced in pass 2, the few rim pixels
   held up whole waves: the town's timber puts rims everywhere).

The masks equal tracing every pixel (the pictures within GI noise; 8 pixels off on one view) but for
shadows under 2 pixels wide away from a rim. 1440p, GPU ms:

| | before | half | blocks | list | total |
|---|---|---|---|---|---|
| `courtyard_dusk.json` (6 lights over the whole screen) | 3.38 | 0.93 | 0.89 | 0.05 | **1.87** |
| `town_dusk.json` (18 windows, 12 m) | 2.03 | 0.55 | 0.71 | 0.30 | **1.56** |

Tried and dropped: a group's lights culled in the pass itself (two barriers a group: slower, 2.4 ms);
the GI's rays taking one light at random, weighted (0.09 ms saved, the probes noisy by up to 33
levels). Kept besides: the shading's light loop once after the ground/material branch (−0.05 ms), and
the GI's sun rays through the sun lists as the shadow pass's (−0.18 ms in the dusk town).

**Cost, the town** (1440p, GPU ms):

| | NME | Godot |
|---|---|---|
| `town_same.json`, day | **5.56** | 6.61 |
| `town_dusk.json`, 18 lit windows | 9.03 | **8.18** |
| the same, Godot's light shadows off | | 6.64 |

NME's dusk costs +3.5 ms over its day: the windows' shadows 1.56 (Godot's 1.54), and the low sun 1.6
(GI rays +1.0, sun shadow +0.6): its rays cross whole houses sideways, through their 1,121 fitted
pieces. With the GI's rays meeting only the houses' walls, roofs and panes (`NME_TRACE_GI=core`):
gi_rays 2.49 -> 1.45, the dusk town **7.88**, the day 4.89, and the dusk no further from Cycles (4.3
vs 4.4); the day town's look moves by 0.4-1.4 levels on average, up to 15-19 in a few blocks (under
eaves and balconies). The default since E3c.

## E3c: core GI by default, a frame's lights, exposure (2026-12-12)

**Core GI rays by default.** The GI's and AO's rays meet only the walls, roofs and panes
(`scene.trace_order`; `NME_TRACE_GI=pieces` is the old default, `all` everything). The day town 5.56 ->
**4.89**.

**The light cap is a frame's.** The world keeps any number of lights (`LIGHTS_MOST` 4096); each draw
`lights_pack` sends the 32 that matter most to the shaders: those whose reach meets the view (a cone
round its diagonal) or comes within 24 m of the eye (the GI's probes see past the screen; a quarter the
weight), ranked by intensity over distance². Past 32 the faintest drop out, their glow staying. The
town demo's stats line shows "lights n of m". `town_dusk.json` now lights both ground-floor street
windows a house (`make_town_dusk.py --per-house 2`): 36 lights, 32 at most a frame.

**One-way windows.** A prop's `facing` (a lit window's) makes its panel light shine outward only: the
inside face had lit the house's inside, rays nobody sees. Lights 2.69 -> 2.33 ms, gi_rays 1.86 -> 1.72;
pictures 0.15-0.9% of pixels > 8 levels (inside the window frames). The facing goes to the shaders
unpacked (`Lights.facing`). Tried and dropped: window rays on the core shapes too (-0.7 ms, but the
beams' and posts' shadows on the street go: a visible loss).

**Exposure, known before the first frame.** No metering: `world.exposure` runs once at load, from the
file's sun and sky. Their light on open ground (the sun's on a level surface, the sky's from its SH
over the upper hemisphere; sun energy 1 = 100,000 lux, Frostbite's) as a light meter's EV100 for mid
grey; the exposure brings that to the day courtyard's (exposure 1: its pictures and Cycles' as before)
less what the eye leaves of the difference, the engines' "exposure compensation curve",
`EXPOSURE_CURVE`: 12-16 EV 0; 10 -0.75; 8 -1.5; 0 -3; -4 -3.5 stops. A file can add `exposure.stops`,
replace `exposure.curve` or set `exposure.fixed`; `NME_EXPOSURE=off` gives 1 (radiance compared with
Cycles). Godot gets the same number as `--exposure=<x>` (`Environment.tonemap_exposure`), so the
side-by-side shots agree. A program changing the sun or sky would call it again and ease on the CPU
(2-3 stops/s brightening, ~1 darkening): nothing a frame on the GPU.

| scene | EV100 | compensation | exposure |
|---|---|---|---|
| `courtyard.json`, `town_same.json` (sun 40° up) | 15.2 (a sunny day's 15) | 0 | 1 |
| `town_dusk.json` (sun 6° up, 0.5; sky 0.12) | 11.1 | -0.35 | 14.0 |
| `courtyard_dusk.json` (+ `exposure.stops` -2: lit by its lamps) | 11.1 | -0.35 | 3.5 |
| a test night (no sun, sky 0.004) | 5.1 | -2.04 | 270 |

The limit: the meter sees the sun and the sky, not the lamps. A lamp-lit scene gets its `stops` (as a
game's exposure volume); at night the window pools burn out, and the procedural sky keeps its day
colours (a night sky is the scene's business, not the exposure's).

1440p GPU ms, one session (Godot with `--fixed-fps 60`; its 36 spots cast shadows):

| scene | NME | Godot |
|---|---|---|
| `town_same.json`, day | **4.89** | 6.61 |
| `town_dusk.json`, 36 lit windows | 9.06 | **8.63** |
| the same, Godot's light shadows off | | 6.90 |
| `courtyard_dusk.json` | **5.82** | 9.81 |

Twice the windows cost NME +0.03 ms (one-way panels, core GI) and Godot +0.45. NME's dusk parts:
lights 2.33 (half 1.03, blocks 0.74, edges 0.56), gi_rays 1.72, shade 1.76, sun shadow 1.44 (the
day's 0.86): the 0.4 behind Godot is the low sun's shadow rays through the fitted pieces.

**Next:** the sun's shadow rays on simpler houses (the converter's rule 3), or lights listed per screen
tile.

## E3d: one exposure for all three, real light values (2026-12-12)

**One exposure formula, three copies changed together:** `shared/shade/exposure.odin` (NME),
`courtyard/photometry.py` (Cycles' pictures, the scene generators) and `courtyard/godot/main.gd`
(`exposure_for`). The sky's light is now a direct 64 × 128 sum over its upper hemisphere (was NME's
SH), so all three give the same number to the third decimal: day 1.000, `town_dusk.json` 14.011,
`courtyard_dusk.json` 3.503. Godot sets it itself (`--exposure=<x>` overrides). Blender's view gets
log2 of it (its window and a saved .blend); the EXRs stay radiance, and
`python -I courtyard/photometry.py <scene> --exr DIR [--out DIR]` turns them into PNGs exposed and
tone mapped as the engines show them.

**Real light values.** `photometry.py`: a W/m² of the engines' is 100,000/π = 31,831 lux, so a light's
file watts = lumens / 31,831 (`watts`), a sun's energy = lux / 100,000 (`sun_energy`), and a glowing
panel's emission strength for its flux out = lumens / (31,831 × π × area × luminance of its colour)
(`panel_strength`); `SOURCES` lists measured ones (noon sun, overcast, full moon, candle, 60 W and
100 W bulbs). A light's default reach (`LIGHT_CUT`) is now taken after the exposure: what is seen.

**The windows as 60 W bulbs** (fires inside as bright as one, ~800 lm out of each window):
`make_town_dusk.py --lumens 800` (the default) writes a material a window size, e.g.
`window_lit_22221cm2`, emission strength 0.0064 for the 2.22 m² ground-floor windows (was 6 by hand:
~940x too bright).

What it shows (`courtyard/shots/nme_e3/town_dusk_800lm_nme_godot_cycles.png`: NME, Godot, Cycles at
x14.011): a 60 W window is near nothing at sunset in all three, its pane a dim grey and no pool on
the street; Cycles agrees. A window's 800 lm out of 2.2 m² is ~115 cd/m², about EV100 9.8, below the
dusk street's 11.1: such windows tell at blue hour and night, not in the sun's last light. Picture
level means NME 107.6 / 103.7, Godot 117.4 / 120.6, Cycles 114.2 / 109.7; |NME - Cycles| 8.8 / 8.0,
|Godot - Cycles| 15.1 / 23.2 (Godot lights the shaded street). NME's shaded setts are darker and
browner than Cycles' sky-blue grey: the open dusk gap, plainer at x14.

1440p GPU ms: `town_dusk.json` NME **7.91** (lights 1.51: the windows' reach from their real light
is ~10 m, was 12 by hand), Godot 8.37; `courtyard_dusk.json` NME 5.67.

**Next:** a blue-hour town for the windows to tell (E3e); the dusk gap on the shaded setts (E3e: found).

## E3e: the blue hour, and three fixes it found (2026-12-12)

**The blue-hour town.** `make_town_dusk.py --per-house 2 --blue-hour 20` writes `town_blue.json`: the
sun 4° under the horizon (energy 0), the sky's light on open ground 20 lux (sky energy 0.0011, from
`photometry.scene_ev`; sunset ~400 lux, the end of civil twilight ~3.4), the same 36 windows of 800 lm.
EV100 3.2, compensation -2.4 stops, exposure x789. The windows glow and pool warm light on the setts
under a cool sky (`courtyard/shots/nme_e3/town_blue_nme_godot_cycles.png`: NME, Godot, Cycles).
|NME - Cycles| 3.3 / 5.0 / 1.6 levels, |Godot - Cycles| 4.3 / 6.5 / 4.1.

**1. Godot's dusk street was sunlit.** Godot's directional shadows by default reach 100 m with a 20 m
"pancake"; a 6° sun's shadows are ~85 m long, and the shadow maps left out the houses whose shadows
fall on the street. Both are the light's own properties: when a 20 m tall caster's shadow is longer
than 100 m, `main.gd` sets both to it (190 m at dusk; day scenes keep the defaults).

**2. The dusk's shaded setts: darker and browner than Cycles'.** The ambient reflection kept Godot's
"specular occlusion", which dims the sky's reflection where the ambient light is under a fixed level
(`min(lum × 8, 1)`). By day the sky is bright enough for it to do nothing; at dusk (sky x0.12) it took
3/4 of the shaded setts' grazing sky reflection, the cool grey Cycles shows. Its threshold now counts
the exposure (`PBR_EXPOSURE` in `shared/shade/shade.glsl`, NME's `camera_exposure()`; default 1, so
the day's pictures are bit for bit the same and ZSE is untouched). The shaded street 0.57-0.63 ->
1.0-1.2 of Cycles' light; at the display |NME - Cycles| 8.8 / 8.0 / 3.9 -> 5.1 / 5.9 / 3.0 levels.
No cost.

**3. Godot at x789.** Its sky's debanding noise (a fixed ~1/255, added before the exposure) came out a
flat noisy grey, and SDFGI lost the dim sky light (black shade, red and green tints). Godot now gets
its exposure in the light values (sun, sky, lights, emission x the exposure, `tonemap_exposure` 1):
the same picture at the brightness its renderer is made for (`--exposure-in-lights=off`: the old way).
It also brought Godot's dusk nearer Cycles (|Godot - Cycles| 10-11 -> 6-8).

**Lights' reach after the exposure.** At x789 a window's reach (to 0.002 W/m² over the exposure) was
~75 m: every pixel traced all 32 lights, the blue hour 43.6 ms (Godot 23.3). Now:
- a light ends where it adds 5% of the sky's light on open ground (`LIGHT_CUT_SKY`, world.light_cut;
  Godot the same): 3% 15.0 ms, 5% 11.3, 10% 8.9, the pictures within 0.5-0.9 levels of the uncut;
- a sun sending no light (under the horizon) casts no shadow and the GI's rays don't test it: -0.66 ms;
- a pixel traces a light only if its light there (aslant: times N·L and a window's cos) is over the cut,
  fading out over its last doubling (`light_cut_fade`, so no edge): lights 5.0 -> 1.3 ms, GI rays
  1.6 -> 0.9. Pictures 0.2-0.9 levels on average off tracing every light in reach (`NME_LIGHT_REACH=range`).

1440p GPU ms, one session:

| scene | NME | Godot |
|---|---|---|
| `town_same.json`, day | **4.87** | 6.61 |
| `town_dusk.json`, 36 windows of 800 lm | **6.67** | 7.20 |
| `town_blue.json`, the blue hour | **5.67** | 9.92 |
| `courtyard_dusk.json` | **5.80** | 9.89 |

**Next:** a night sky of its own (done by day in E3f: the air's sky; the night's moon and stars next).

## E3f: NME's own sky, and the last parts taken from Godot gone (2026-12-13)

NME is built from scratch; an audit found five things still borrowed from Godot. Four are gone (the
fifth, the Filmic display curve, waits for NME's own display design, E9):

**1. The sky: the air's** (`../shared/shade/atmosphere.odin`, Odin, CPU). A physical atmosphere, our
implementation of the published model: Rayleigh scattering (air), Mie scattering and absorption
(haze), ozone absorption, single scattering marched along each view ray with the sun's light
reaching each point through the air (the earth's shadow included: twilight is lit from the sunlit
air above), and many-times scattering by Hillaire's approximation (2020). Coefficients: Bruneton's
air and ozone; haze as aerosols of optical depth 0.1 at 550 nm (a clear day), Ångström 1.3.
- Computed **once when the sun or the weather changes**, never a frame: ~90 ms on one CPU core (for
  live weather or a moving sun: a worker thread and easing, later). It gives the sky's light every way
  (a 128 x 96 sky-view map, dense near the horizon and the sun, read by `lib/light.slang`'s `sky_light`
  from a storage buffer), the sun's light at the ground (its colour and lux: the file's sun colour and
  energy are no longer used by NME), the ambient SH, and the light on open ground (the exposure meter).
- **Weather**: `"atmosphere": {"haze": 1, "ground_albedo": 0.2}` in the scene file (haze 0.3: very
  clear, 3+: hazy). Clouds come later as a layer on the same pipeline; the night sky (moon, stars) too.
- Measured values it gives: sun 40° up: 91,500 lux facing it, 13,800 lux from the sky on level ground
  (clear-day measurements: ~90-100k and 10-20k); sun 6° up: 20,600 lux, orange; sun 4° below the
  horizon (blue hour): 64 lux, all from the sky (measured: ~30-80).
- **One sky for all three engines**: on opening a scene NME writes `<scene folder>/sky/<scene>.hdr`
  (equirectangular) and `.json` (the sun's irradiance, the exposure, where lights end). Cycles
  (`blender_reference.py`) uses them as its world image, sun lamp and view exposure; Godot
  (`main.gd`) as a PanoramaSkyMaterial (columns rolled a quarter turn: Godot's panorama starts its
  azimuth elsewhere), its sun and exposure. Without the files both fall back to the procedural sky.
- The visible sun: a disc of the file's angular size (at least the real 0.53°) drawn on the sky.

**2. Godot's specular occlusion gone** (the sky reflection cut under a fixed light level). Kept: our
"seen" factor. Against Cycles on the day corner: the ground 0.97x Cycles with the reflection, 0.87x
without it; the walls +5-8%.

**3. Real units**: the sun's light is its irradiance (W/m², from the air), not colour x energy x π; a
material's reflectance comes from its refractive index (`"ior"`, default 1.5: 4%), not Godot's
`specular` 0.5; f90 = 1 (Fresnel's), not Godot's clamp. NME's shading is now its own file
(`shaders/lib/pbr.glsl`); `../shared/shade/shade.glsl` stays as it was, for ZSE.

**4. AO strength 1** (the hidden fraction itself; was 0.3, fitted to Godot's SSAO). Against Cycles,
sum of mean display errors over day/dusk x street/corner: 0.3: 25.4, 0.5: 25.2, 0.7: 24.7, 1: 24.5.

**Against Cycles** (mean |difference| in display levels, 0-255; NME / Godot):

| view | NME | Godot |
|---|---|---|
| day, street / corner | **5.97** / **5.40** | 8.43 / 6.58 |
| dusk, street / corner | **7.86** / **9.41** | 13.36 / 9.62 |
| blue hour, street / corner | **4.66** / **5.72** | 7.34 / 6.28 |

Pictures: `courtyard/shots/nme_e3/town_air_sky_nme_godot_cycles.png` (NME, Godot, Cycles).
**Open, parked (2026-12-13):** walls in shade in narrow streets are 15-50% brighter than Cycles.
Checked (E3g): not the probes (rays traced from each point, `NME_GI_REF=<rays>`, give the same), not the
SH, the ground's bounce, the materials or the sky (with sky light only and no bounce the plaster is
within 0-2%); it comes with the sun's light: the GI rays trace the houses' core shapes only (E3c), so
eaves and overhangs neither hide sky from them nor shade what they meet (Cycles: a darker band under
the eaves). Parked until the objects' shapes are redone (no hack for shapes about to change). Also
seen: by sky light alone the timbers' sky reflection is several times Cycles'. Check switches kept:
`NME_GI_REF`, `NME_AMBIENT_SPEC=off`, Cycles' `--sun-off` and `--bounces N`.

1440p GPU ms, one session (Godot's panorama sky is slower than its procedural one by day):

| scene | NME | Godot |
|---|---|---|
| `town_same.json`, day | **4.95** | 7.33 |
| `town_dusk.json` | **6.71** | 7.38 |
| `town_blue.json` | **5.27** | 8.97 |

## E3h: the night sky (2026-12-13)

The night on the same CPU sky (`../shared/shade/atmosphere.odin`), computed once when the sun, moon or
weather change; nothing more a frame than a few sky pixels' work:
- **The moon**: a second light through the same air (`"moon": {"to_moon": [...]}` in the scene file).
  Its light above the air from its phase, the angle at the moon between the sun and the earth, by its
  magnitude -12.73 + 0.026 α + 4e-9 α⁴ (Allen's; full: ~0.3 lux), a little redder than the sun's.
  The town's nearly full moon 25° up: 0.135 lux facing it (measured: ~0.1-0.15).
- **The key light**: the light casting shadows and lighting surfaces is the sun when it is up, else the
  moon when it is up, else none (`Scene.to_key`; the sun lists, shadows and GI rays follow it). The
  sky map's azimuth now runs all round from the key light's (192 x 96).
- **The night glow**: airglow and the stars too faint to draw, 2e-4 cd/m² at the zenith (a dark site),
  brighter towards the horizon by the airglow layer's slant (van Rhijn, 90 km), through the air.
- **Drawn on the sky** (`lib/light.slang`'s `sky_seen`, sky pixels only): the sun's disc, the moon's
  disc lit on its sun side (its phase), and ~9,600 stars to magnitude 6.5 (one a cell of a cube's
  40 x 40 a face, the sky's count by magnitude, dimmed by the air, each spread over a pixel's
  gaussian so its light is kept). `NME_STARS=off`.
- **Exposure**: the meter now adds the lamps' mean light on the scene's ground (half their light over
  its area): an eye adapts to a lamp-lit street. Night town: 0.08 lux of moon and sky, 2.55 of
  windows: x4923 (without the lamps x64,823: the whole street white-orange). Dusk and blue hour
  move < 0.1 stop; `courtyard_dusk.json` keeps its hand-set -2 stops (its lamps hardly move the meter).
- **Lit windows were twice as bright**: a one-way panel (a window glowing outwards) sent both faces'
  light; now one face's (`lights.odin`). The town's windows: night 2.3x Cycles' before (direct light
  only, both); blue hour |diff| 4.66 / 5.72 -> 4.39 / 5.25.
- **Where lights end**: the E3d cut (5% of the open ground's light) counts the lamps' mean on the
  ground too: at night it is most of the ground's light. Night town 32.4 -> 9.2 ms (each window had
  reached ~107 m, all 32 lights traced on every pixel); the picture loses the far windows' faint
  glow (mean 14.8 -> 11.8 levels, Cycles 13.1; |diff| vs Cycles 6.32 / 6.82 -> 5.89 / 6.70).
- `town_night.json`: `make_town_dusk.py --per-house 2 --night` (the sun 40° under, 36 windows of
  800 lm). Cycles and Godot get the moon as their directional light from NME's `sky/<scene>.json`.
  Godot also takes NME's light cut from it now (its own left out the lamps).

| night town, 1440p GTX 1070 | NME | Godot 4.6 |
|---|---|---|
| GPU ms (2 s warm-up, 10 s) | 9.22 | 19.35 |
| mean display level (Cycles: 13.1 / 12.1) | 11.8 / 10.4 | 27.0 / 29.7 |
| mean abs. diff vs Cycles, dusk_street / houses_street | 5.89 / 6.70 | 15.04 / 18.39 |

Same session, the other lamp-lit scenes: blue hour NME 5.40 / Godot 8.91 ms, dusk 6.86 / 7.26 ms.
Shot: `../courtyard/shots/nme_e3/town_night_nme_godot_cycles.png`. Cycles shows no moon disc (its
sun lamp isn't seen by the camera) and is speckled at night at 512 spp: compare region means, not
medians (the medians read 3-100x low).

**Stars, Milky Way and the moon's size checked (2026-12-13).** `../courtyard/town_stars.json`: no
moon (a near-full one drowns the Milky Way, as in life), windows dark, +6 stops (a Milky Way photo's
exposure, EV100 about -6); views up and towards the galactic centre. `town_moon.json`: the moon 55°
up, the view 31° tall (a 27-inch screen seen from 60 cm: the moon as large to the eye as the real one).
- The stars render: ~4,800 above the horizon, all seen at that exposure; at the town's lamp-lit
  exposure only the brightest few dozen show, one pixel each. Look: too even (one a cell).
- The Milky Way (`lib/light.slang`'s `milky_way`, the galactic plane fixed overhead for now): a band
  with clouds and a dust lane; it looks like smooth smoke, lacking the real one's grain of faint stars.
- Cost, 1440p, a view all sky: stars + Milky Way 1.04 ms (shade 1.55 -> 2.59), most of it the Milky
  Way's noise (2 x 5 octaves a pixel); it never changes, so it belongs in a texture made once.
- The moon at its true size: ~15 px at 900 lines, 24 at 1440: a white disc (thousands of times over
  white at a moonlit exposure) in a wide glow of the haze. No markings, no tone of its own.

**The night sky as the eye sees it (2026-12-13, replaced by E3i).** First tuned by hand to the
user's three game screenshots (NIGHT_* constants on sky pixels: own exposure, blue tint, stars x4);
replaced the same day by the eye model below. Shot of that version: `../courtyard/shots/nme_e3/night_sky_as_seen.png`.

## E3i: the eye model (2026-12-13)

The camera (one exposure for the frame) stays the reference for Cycles and Godot; what the screen
shows is now the eye's: it adapts at once, locally, and down to starlight. Shade writes linear light
times the exposure to an HDR image (rgba16f); three compute passes make the picture.

- `eye_luma`: the frame's luminance in 8 x 8 blocks (log10 cd/m2). `eye_blur`: an edge-aware blur,
  sigma 1.5 deg of the view, range sigma 0.5 log (the field one part of the retina adapts to).
- `eye_apply`: a pixel's adaptation from that map (joint bilateral upsample), held within +1.7 log
  over the meter's (the 3.3-3.7 log seen at once: Kunkel & Reinhard 2010, Fairchild) and 0.3 under
  it (the eye adapts to a brighter part of the view in under a second, to a darker one in minutes),
  blended in by how dark the scene is (0 at 5 cd/m2 mid grey, full at 0.005: the mesopic range,
  CIE 191). The light shown at the exposure x (global / local)^0.75.
- Colour: the rods' share from 0 at 5 cd/m2 to 1 at 0.005 (by the adaptation and the pixel's own
  luminance, so a bright window stays the cones'); their signal is Larson's scotopic luminance, grey,
  turning blue-grey (0.90, 1.00, 1.32) only as they take over.
- Exposure: the meter's as before, but followed down to EV -13 (a camera stops at -4), compensated
  by CIECAM02's brightness of white at that adaptation (`shared/shade/exposure.odin` `eye_comp`).
  It meets the hand-tuned camera curve where that was tuned: dusk -0.8 stops (camera -0.2), blue hour
  -2.2 (-2.1), lamp-lit night -3.65 (-3.1); then goes on where a camera stops: moonlight -4.9, a dark
  site -7.5. Day -0.1: eye and camera the same picture.
- Stars: the eye's limiting magnitude from the sky's luminance where they are (Crumey 2014): a dark
  site 6.3, moonlight 5.1, the lamp-lit street 4.8, the blue hour 1.6, day none. A star at the limit
  shows just seen (+~10/255 over black), brighter ones by their light over the limit's ^0.6.
- Lit windows: 500 lm each (was 800), the light they throw; the glass is drawn apart at a fire-lit
  room's 20 cd/m2 (material `light_strength` for the light, `emission_strength` for the glass;
  `make_town_dusk.py --glass-cd`; Godot's light and Cycles' non-camera rays use light_strength).
  The user's choice for now: physically 500 lm out of the town's 2.2 m2 panes is ~72 cd/m2 of glass;
  20 cd/m2 glass would throw ~140 lm (27%: the street's lamp light 0.9 -> 0.24 lux, the moon's 0.08).
- Modes: `NME_EYE=camera` (the camera's picture through the same passes), `NME_STATS=camera` raw.
- Result (`../courtyard/shots/nme_e3/eye_model.png`): day and dusk as the camera; the lamp-lit
  night's sky black, the street dimly lit and grey where only the moon reaches, windows gold; a dark
  site a bluish black (~13/255) with the Milky Way ~2x its background (13 -> 18/255) and stars; the
  moonlit sky dark grey-blue.
- Cost, 1440p night town: eye passes 0.60 ms (luma 0.29, blur 0.03, apply 0.28); total 9.88 ms
  (camera mode 9.73: the passes run there too). Not optimized yet (the user: make it work first).
- Night town regenerated (user: consistent windows, half the town dark, the walk looking up):
  `make_town_dusk.py --per-house 2 --night --glass-cd 20 --vary 1.5 --dark-half --look-up 55`.
  Each window sends what its glass does (20 cd/m2 x 2^(+-1.5) at random: 8-51 cd/m2, 53-354 lm out
  of 2.2 m2); houses with x > 0 unlit (18 lit windows); the walk pitches up by a further
  55 x max(0, sin(2 pi t / 10))^2 deg (scene `walk.look_up`, `look_every`; NME and Godot). New views
  moonlit_street (dusk_street mirrored), lit_half_sky, dark_half_sky, walk_looking_up.
  Lamps on the ground 0.108 lux (mean; was 0.9), the moon and sky's ~0.08; eye adapted 0.0107 cd/m2,
  compensation -4.84 stops, stars to 5.4. Lights end at ~0.015 lux: a 44 cd window reaches that at
  55 m on its axis, so the lit half barely reaches the moonlit one (50-75 m across). The moonlit half
  grey-blue (eye) where the camera shows it warm (moonlight is sunlight's colour, a little redder).
  The sky the same from both halves: the eye adapts at once (the user's simplification) and one star
  limit holds for the scene. 1440p walk 10.14 ms. Shot `../courtyard/shots/nme_e3/night_halves.png`.
- Colour in the dark, checked against data (user): the rods' share (MES2) had also greyed the
  colour, a fire's pool at ~1 lux lost 64-77% of it. Measured: Wuerger et al. 2020 (J. Vision
  20(4):23, 0.02-7,000 cd/m2) chromatic thresholds, cone contrast, red-green 0.064 / 0.019 / 0.007 /
  0.003 / 0.002 at 0.02 / 0.2 / 2 / 20 / 200 cd/m2, yellow-violet 0.26 / 0.18 / 0.058 / 0.018 / 0.016
  (Table 2, 1/Smax; log-log slopes -0.42 / -0.36, Table 1). Now: colour by those thresholds
  (`eye_apply.slang` colour_seen: each opponent part shown at sqrt(c^2 - threshold^2), Kulikowski's
  suprathreshold matching; extrapolated under 0.02 cd/m2, colour gone by ~0.001); the rods change only
  the luminance (MES2) and, as they take over, the blue-grey tint. A fire's orange keeps 97% of its
  colour at 0.02 cd/m2 (was 20%), a warm plaster 41%; a dark site (1e-4) is colourless + the tint.
- Far windows white, near ones yellow: a small far pane is under one 8 x 8 adaptation block of dark
  street, so it shows ~2 log over white and Filmic's per-channel clip turned it white; a near pane
  fills blocks, the local adaptation rises 1.7 log and it shows in range: yellow. The eye's display
  now keeps a light's hue past white (its brightest channel brought to white; a camera's film still
  clips each channel): far and near panes the same amber. The moon now cream (moonlight's colour).
  Day eye vs camera mean |diff| 2.5-3.7 levels (pixels past white), dusk ~20 (the eye's -0.8 stops).
- Eye passes 0.61 ms (apply 0.28 -> 0.34). Shots `../courtyard/shots/nme_e3/eye_colour.png`,
  `eye_windows_far_near.png`.
- The display (user: the screens looked dark on a 180-nit SDR monitor). The pipeline was right (sRGB
  values, UNORM swapchain, a straight blit) and day at the photographic standard; the night was
  mine: CIECAM02's drop in brightness (-4.8 stops night town, -7.5 a dark site) applied as exposure,
  for a viewer adapted to their room, not the night. Replaced by `world/display.odin` (eye_comp
  gone): Wanat & Mantiuk 2014 (ACM TOG 33(4), sec. 4.1): one tone curve (log cd/m2 -> log cd/m2 on
  the display) minimising (G - Gt(l) - T' G + Gt_d(T))^2 + 1e-4 (l - T)^2 (Kulikowski's contrast
  matching, G 0.4), solved at load (gradient steps, checked against scipy's SLSQP: 0.003 log);
  thresholds Wuerger et al. 2020's achromatic CSF at 2 cpd scaled to W&M's 0.4% at 100 cd/m2; the
  scene's eye adapts no lower than 0.3 log under its whole-view adaptation, the viewer no lower
  than 0.3 log under the room's (DISPLAY_ROOM 0.2 x white); the display 180 cd/m2 white
  (`NME_DISPLAY_NITS`), 0.4 black with reflections (subtracted). Scene range: mid grey -2.55 log to
  a white surface (at the display's white), then 8 nodes for the lights up to the brightest seen
  (moon, sun, glowing materials), squeezed under white. Then W&M's local step, one band: the detail
  over the 1.5 deg adaptation map keeps its amount over threshold (the curve's squeeze no longer
  flattens texture by day). Filmic is gone from the eye mode (the camera keeps it).
- Found on the way: a W/m2/sr is 31,831 cd/m2 (as lux a W/m2), not 10,132: the eye passes saw every
  pixel pi too dark (the airglow and Milky Way's radiance and the star limit's zenith had the same
  error, which cancelled). Fixed; the dark site's airglow is now its intended 2e-4 cd/m2 (was 6e-4).
- Result (`../courtyard/shots/nme_e3/eye_display.png`): day mean 110/255 (Filmic 118), detail
  contrast restored (log std of detail 0.290; Filmic 0.279; the curve alone 0.259); dusk and blue
  hour near day's brightness (mid grey 40 / 35 nits: at 3.7 cd/m2 the eye still sees nearly all);
  night town mid grey 3.7 nits (was ~0.6), white surfaces 19, moon and windows to 180; moonlit 3.6;
  a moonless dark site 0.46 nits, near black: its stars (2x the 2 cpd threshold) and Milky Way
  barely show on the screen, though the eye sees thousands (open: points and wide glows are seen
  by other thresholds than 2 cpd gratings: Ricco's law, the scotopic CSF's lower peak).
- Cost: eye passes 0.86 ms (apply 0.34 -> 0.52); night town 10.24 ms. Not optimized yet.
- Stars fixed (`../courtyard/shots/nme_e3/eye_stars.png`): the dark site had come out near black,
  its stars and Milky Way barely shown (187 pixels clear of the sky). Two causes. (1) Stars are
  points, seen by their light (Ricco), not by a 2 cpd contrast: in the eye mode they no longer go
  in as light; the shade pass writes each one's light in its pixel as multiples of the eye's
  threshold for a point (world.odin's star_limit, Crumey 2014's fit) to the HDR's alpha, and
  eye_apply shows it as as many multiples of the viewer's own (the same fit, at the display's sky,
  adapted no lower than to the room), over the pixel's solid angle at their eye (DISPLAY_DEG 27:
  a 27" screen at 70 cm; NME_DISPLAY_DEG): a star at the limit at the viewer's limit, one a
  magnitude brighter a magnitude over it; orange ones by the sign. (2) The thresholds were 2 cpd's
  (W&M's "peak"): at night the eye's peak is at 0.6-0.7 cpd and 0.3 log more sensitive (Wuerger
  Table 2's Smax), and wide glows are seen by it: the curve and the detail step now use Smax
  (x 5.049 to W&M's 0.4% at 100), its lowest decade's slope (0.353) below the data: a 0.2 Weber
  contrast seen at 4e-5 cd/m², as Blackwell 1946's 2 deg discs. Day unchanged (mid grey 40.2
  nits); night town mid grey 3.7 -> 7.3 nits (white walls 39), a dark site 0.46 -> 1.06; stars
  3,467 pixels clear of the sky (zenith), the Milky Way's band and rift faint but there. Eye
  passes at the dark site 0.61 ms.
- The night's look, tuned to two of the user's reference game shots (moonlit desert; a lamp-lit
  cabin, the moon out of view), past the eye model on purpose (`../courtyard/shots/nme_e3/
  night_look_vs_reference.png`). Each knob fades in with the night (the rods' share of the whole
  view's adaptation: 0 at 5 cd/m², all at 0.005); day and blue hour unchanged (110.3 / 132.6 mean).
  - the drawn sky on the display x NIGHT_SKY (0.14, 0.15, 0.24) (eye_apply): a real moonlit sky is
    about as bright as the ground; the reference's is a dark navy. Sky pixels known by the HDR's
    alpha (-60000 a surface, -40000 the moon, else the stars).
  - a glow round the moon on the sky (MOON_HALO 0.55 of the moon's brightness at its edge, x^-0.78,
    gone by ~16 radii; the reference's profile), round a roof hiding it too
  - the lights' top by night NIGHT_LIGHTS 0.25 of white (world.odin, display.odin's lights part):
    the moon a warm grey (sRGB 170; reference 157), not white; its colour MOON_GREY 0.3 paler;
    MOON_DRAWN 3.8 deg (5% of the view's height, as the reference's)
  - the moon's seas: ten soft dark patches where the big maria are (light.slang moon_albedo, mean 1)
  - stars softer (sigma 1.1 px, was 0.6), STAR_GAIN 2.5 by night, near-white tints
  - tried and dropped: raising the colour thresholds by night (firelight less orange) turned the
    fire-lit plaster pink (the yellow-violet part goes first, red stays)
  Result: night town mean 28.9 (reference 28), lit half 25.3 (reference 27.5), sky (19, 20, 29)
  (reference 12, 14, 22). NME_MOON=off takes the moon away (run_night.bat nomoon): the sky goes
  near black (airglow, stars), the dark half black but for the stars. Eye passes 0.89 ms.
- Second pass (user: the reference's softness is its video compression; its glow partly its clouds;
  `../courtyard/shots/nme_e3/night_look_2.png`): the moon's glow a clear sky's (MOON_HALO 0.25,
  x^-1.3, gone by ~8 radii); stars sharp again (sigma 0.75 px); the moon's face sharp: ragged-edged
  maria of their own darkness (0.58-0.74), grainy highlands, Tycho and Copernicus, the right way
  round (Procellarum left, Crisium right; its right axis had been mirrored); its rim's part-sky
  pixels kept under the lights' top (they went white through the detail step). The Milky Way out
  of the HDR in the eye mode (lib/milky_way.slang, shared with light.slang): eye_apply adds it as
  the stars, past the sky's dimming (its contrast over the sky through the curve, its light on the
  display kept, x STAR_GAIN by night): the night sky's dimming had taken it away. Moon disc mean
  165 (reference 157); day unchanged (110.3); eye passes 0.89 ms at a dark site.
- Open: the moon's drawn size (MOON_DRAWN 4.5 deg, true 0.52; perception of size is not light),
  glare and bloom round bright lights (E4), the Filmic curve (E9), the dark site's faint Milky Way
  on dim screens.

### The rings on the box walls, and F4: the moon (2026-12-13)

The noisy orange rings on the big plaster boxes at night (the user's F12 shots
debug/town-20261213-175521 and -175601) were the lit windows' light, but not too much of it: their
shadow rays. A window's light is a glowing box laid over its pane, and its shadow rays stopped at that
box's face. The house's pane and frame, drawn in 4 cm bricks, stand up to a brick proud of that face,
so near the window each ray ended just inside or just outside them, and which one changed with the
angle: rings of light and shadow, centred on the window, on a wall 19 m across the street. They showed
with the eye off and the GI off (the direct lights only). Fix (lib/lights.slang light_skip): a
panel's rays stop 6 cm (a brick and a half) short of its face. The walls now take the windows' light
evenly; the night views' brightness is unchanged within a level (dusk_street 26.6 -> 27.3).

Do the windows reach the next building? Yes, and they should: a lit window faintly lights the wall
across the street. Each window light ends where it falls under the cut (world/lights.odin
LIGHT_CUT_SKY), not at a fixed range.

F4 in the town demo (run_night.bat, run_town.bat) takes the moon off and puts it back while running:
world.set_moon builds the sky again and the light block, exposure, lights' cut, the eye's adaptation
and display curve, as at the start (NME_MOON=off). Switching it at frame 20 gives the same picture as
starting that way (mean difference 0.06 of 255 off, 0.10 back on). An F12 shot's repro line carries
NME_MOON=off when the moon is off. NME_F4_AT=<frame> presses it from a script.

### E3j: GI off at night (2026-12-13)

The user's F12 shot (debug/town-20261213-210309) showed soft blotches on plain box walls that moved
as the camera did and flickered a little with it held. Both are the GI's: with NME_GI=off the walls
are even, and a traced reference (NME_GI_REF=128) is even too. The flicker is the probes' 32 random
rays (6 levels at the 99th percentile frame to frame; 128 rays: 2, for ~4 ms more); the blotch
shapes are not noise (they stay with 128 rays, and with the probes' visibility test off).

At night the GI costs a third of the frame (debug view, 1440p: 7.28 ms on, 4.85 off) and changes
the open views by ~1 level in 255. So by the cost-follows-impact rule it is off when the eye is
adapted under GI_NIGHT_LA = 0.1 cd/m² (moonlight 0.01, the blue hour 3.7: kept there); the open
sky's light stands in (scene_shade without GI). NME_GI=on keeps it on.

What it costs in looks (courtyard/shots/nme_e3/night_gi_off.png; error against the reference,
blurred, mean / 99th percentile in levels of 255, GI on -> off): your shot 0.8/9 -> 3.1/33, walled
court 0.6/7 -> 2.1/20, a 1.5 m gap between a wall and a box 2.1/9 -> 13.0/46, window-lit box
0.6/6 -> 1.5/8, houses street 0.5/4 -> 1.1/8. Open streets: fine. Enclosed places come out too
bright: the open sky's light is not blocked by the walls round them (worst in narrow gaps).

Then the sky blocked (same day): at night gi.odin runs only the gather, which writes the open sky's
light (pbr_sh) times sky_open (lib/gi_common.slang): scene_ao's five cones out to NIGHT_AO_RADIUS =
8 m (NME_NIGHT_AO; 0: the plain open sky), five samples each, no fading with distance, each cone
weighted by how high it looks. Debug view, 1440p: 5.62 ms (GI 7.28, plain sky 4.78). Error against
the reference, GI / plain / blocked: your shot 0.8 / 3.1 / 1.9, walled court 0.6 / 2.1 / 1.5, narrow
gap 2.1 / 13.0 / 4.6, window-lit box 0.6 / 1.5 / 1.5, street 0.5 / 1.1 / 1.4
(courtyard/shots/nme_e3/night_sky_blocking.png). Steady (no randomness), but it draws its own soft
dark shapes on plain walls next to other boxes. Tried and dropped: the AO as it is (radius 4 m: it
fades distant samples, the gap stayed +7.8 too bright), 13 narrower cones (0.63 ms more, same error,
busier shapes), a product of the samples (darkened twice), objects listed further out (no change).

**Then plain GI off at night (the user's choice, same day).** The sky blocking had a worse flaw than
its shapes: a point on a detailed house's wall lies inside the house's own bounding box, so it found
itself fully hidden and the house sides out of the moon came out black (the user's F12 shot
debug/town-20261213-221304; the test places had looked at plain boxes). The night now runs without
the GI at all (`w.gi_on` false, "GI: off at night" in the log): night walk 1440p 5.64 ms. The sky
blocking stays behind `NME_NIGHT_AO=<metres>`. Shot: `../courtyard/shots/nme_e3/night_plain_gi_off.png`.

## E3k: the eye's adaptation moving, and the look in the scene file (2026-12-13)

After a review of the light curves against measurements and games (Ghost of Tsushima's SIGGRAPH 2021
talk: illuminance-based exposure, a bilateral local tone map, a measured night shift, "artists
adjust globally"; RDR2's per-hour grading), the user chose two changes:

**1. One adaptation level that moves** (`src/world/adapt.odin`, `shaders/eye_meter.slang`). E3i's
level was set once at load (mid grey on open ground), and five things followed that one number: the
display curve, the local adaptation's range and the night's look (eye_apply), the star limit, and
where lights end. A lamp-lit room entered from a moonlit street (~2.5 log brighter) would have burnt
out: the local adaptation reaches only +1.7 log over it. Now:
- the meter: one 256-thread group after `eye_luma` takes the adaptation map's blocks (log10 cd/m²),
  makes a histogram and averages the blocks between two shares of them, darkest first (`look.meter`,
  50-98%: a black shadow or the moon do not move it); a host buffer, read a frame or two later;
- the eye follows it: time constants `look.adapt_up` 0.5 s (to a brighter view) and
  `look.adapt_down` 4 s (to a darker one; the rods take minutes in life);
- the followers: the display curve from a table of 25, 0.25 log apart from 2.5 log under the load's
  level to 3.5 over it (5 ms at load: solving one is fast enough); the eye passes' push; the star
  limit in the light block; the lights' cut scaled with the level. The shading's exposure stays the
  load's (in the eye mode it only scales the HDR image), so nothing feeds back but the lights' cut
  (the eye adapting down lets dim lights reach further: converges in the test below);
- shots snap (`adapt_snap`: each view's first reading taken as it is); `NME_SHOT_FRAMES` default 4 in
  the eye mode; F12's repro line carries `NME_EYE_LEVEL=<log10>` (the eye held at that moment's
  level); `NME_ADAPT=off` holds the load's level (E3i); `NME_ADAPT_LOG=on` prints it every 0.25 s;
  the stats line shows "eye adapted to ... (sees ...)". The camera mode (`NME_EYE=camera`) keeps
  the load's level: it is the reference for Cycles and Godot.

What the meter reads against the load's estimate (cd/m², GI off, 1600 x 900):

| scene | views | meter / load (log10) | picture mean, metered / held |
|---|---|---|---|
| day `town_same.json` | 3 | +0.02 to +0.07 | 98-109 / 100-117 |
| dusk `town_dusk.json` | 4 | +0.17 to +0.55 | 94-108 / 126-143 |
| blue hour `town_blue.json` | 4 | +0.16 to +0.65 | 100-116 / 131-152 |
| night `town_night.json` | 8 | -0.40 to +0.09 | 21-30 / 21-28 |

Day and night stay as they were. Dusk and the blue hour come out 1-2 stops darker in the street
views: the eye now adapts to the bright twilight sky and the sunlit fronts the open-ground estimate
left out (held at the load's level, the dusk street was brighter than noon's: mean 143 vs 114). Shot:
`../courtyard/shots/nme_e3/eye_moving_adaptation.png` (held left, metered right). The moon switched
off (F4) at the moonlit street: the eye goes from 0.0049 to 0.0006 cd/m² over ~5 s while the meter
sees 0.0003. Cost: `eye_meter` 0.095 ms at 1440p (night walk 5.64 ms total, held 5.65).

**2. The look in the scene file** (`scene.Look`, `"look": {...}`; the user decides on it from the
live results). The night's hand-tuned values moved out of the code (world.odin, eye_apply.slang) to
the file, `scene.LOOK_DEFAULT` where it leaves one out (the same values: the pictures unchanged):
`night_sky` [0.14, 0.15, 0.24], `night_lights` 0.25, `moon_grey` 0.3, `moon_drawn` 3.8,
`moon_halo` 0.25, `star_gain` 2.5, `adapt_up` 0.5, `adapt_down` 4, `meter` [0.5, 0.98]. The town demo
reads the look again when the file changes (checked every 0.5 s; `world.set_look`: the light block,
the moon, the display curves; tested by editing the file under a running demo). eye_apply gets the
values in the display curve's buffer (`Display_Curve.look`).

Also moved to the roadmap (CONCEPT.md 7.1): the eye's glare to E4 (it replaces `moon_halo`), the
GI's night switch keyed to impact to E6 (interiors).
**Review pass (2026-12-14)**, the E3 stage's code read again for waste. Pictures unchanged (every
view of the four towns and the night's camera mode within 1 level in 255 of before); GPU ms at 1440p:

| pass | night, before | after | day (eye), before | after |
|---|---|---|---|---|
| `eye_luma` (a group a block, a thread a pixel: reads side by side) | 0.240 | 0.173 | 0.252 | 0.172 |
| `eye_meter` (1024 threads, not 256: one SM waiting on its reads) | 0.096 | 0.046 | 0.096 | 0.046 |
| `eye_apply` (thresholds in log10: no pow/log10 round trips, no indexed constant tables; the HDR read once) | 0.827 | 0.730 | 0.729 | 0.606 |
| the eye's passes in all | 1.19 | 0.98 | 1.11 | 0.85 |

- The camera mode (`NME_EYE=camera`, the Cycles and Godot comparisons) and `NME_STATS=camera` no
  longer draw the adaptation map nobody reads: 0.28 ms off those benchmarks.
- The town demo never gave back Odin's temporary memory: every frame's stats text, the lights' pick
  list and three switch lookups piled up (0.17 MB/s at 250 fps, ~0.6 GB an hour). Now freed each
  frame (`runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD` in the loop); memory flat over a run.
- Switches read every frame (`NME_EYE_LEVEL`, `NME_ADAPT_LOG`, `NME_LIGHT_REACH`) are read once at
  open; the rods' share formula (written out in four places) is `night_share` everywhere; a dead
  line gone (`mode = 2` set before the flags it tested).
- The lights: `scene_lights` skips a 2 x 2 block none of whose samples or pixels any light reaches
  (it read 11 surfaces a block regardless): pictures bit-identical; at 1440p night walk_looking_up
  0.51 -> 0.39 ms, lit_half_sky 0.68 -> 0.55, the street views unchanged. Where the lights' time
  goes (counted, then the counters removed): houses_street traces 2.86 M shadow rays a frame (4.4 a
  half-resolution sample), 85-98% of them unoccluded (full length): the 18 lit windows (each under
  0.03 W) reach 40-98 m under the night's cut, the whole town. Cutting their reach (NME_LIGHT_CUT_SKY
  0.2, 0.5) saves 3-4.5 ms there but changes the street views by up to 135-197 levels: the far
  windows' light is the night's look. (That look turned out to come from too strong a window: see
  "Window light from a torch" below.)

## Window light from a torch (2026-12-14)

The night town's windows had been sized by eye (glass ~20 cd/m², ~140 lm each, x0.35-2.8 at random)
and lit the whole town (reach 40-98 m). Now they come from a measured light source and a room:

- **The night baseline first** (no window light: `NME_LIGHTS=off`, moon and sky only, 1440p): the
  sky is shaded only where a pixel sees it (`scene_shade`), the Milky Way baked once into a
  2048 x 512 map (`milky_way_bake.slang`, read by `eye_apply`; it had cost 0.3-0.67 ms a frame):
  the nine night views 2.4-5.5 -> 2.4-5.0 ms (houses_street 4.61 -> 4.13), pictures <= 1 level off.
- **The torch** (`courtyard/photometry.py` LUMENS["torch"]): 3.5 cd every way, 44 lm. Medina-Alcaide
  et al. 2021 (PLOS ONE 16(6) e0250497) measured reconstructed Palaeolithic torches in a cave: the
  best 21.94 lux at 40 cm, 3.5 cd by the inverse square (the paper's own 14.04 cd is that at 80 cm;
  its hearth's and lamp's cd are lux x 0.4²). Their "action radius" (2.5-3.3 m) is where a lux meter
  read 0, not where the light stops showing (moonlight is 0.1-0.25 lux). A bare torch
  (`courtyard/make_town_torch.py`: ZSE's torch on a wall, its flame a glowing capsule) checked in
  Cycles at 200 lm and at 44 lm: NME within 2-4 levels of Cycles both times.
- **The room** (`make_town_dusk.py --room 4x4x2.5`, absorb 0.6): the torch in a room behind each
  window; the window sends its area's share against what the room's surfaces take, A / (A + 0.6 x
  72 m²): a 2.22 m² window 4.9% (2.15 lm), a 0.31 m² one 0.7%; the glass shows the lit room, 0.31
  cd/m² whatever its size (the full torch through the glass had made the small panes 7x brighter).
- **Cycles' windows** (`blender_reference.py`): a lit pane (thin glowing box with a facing) is a
  one-sided area light of the pane's size, seen by the camera (the glass as seen; it matches the
  material's radiance); glowing materials always sampled as lights (Auto skipped the torch's flame).
- **The moon was missing in Cycles and Godot**: `sky_export` wrote the key light with `%f`, the
  moon's 5.5e-6 W/m² as 0; now `%g`. Every night comparison before had no moon.
- At 1440p (lights passes = half + fill + edges):

| view | windows before (eye-sized) | full 200 lm out of the glass | room, 200 lm | room, 44 lm (now) | no lights |
|---|---|---|---|---|---|
| houses_street | 13.2 | 13.3 | 10.1 | 6.73 | 4.13 |
| dusk_street | 11.5 | 11.0 | 7.55 | 6.20 | 4.52 |
| houses_corner | | 17.0 | 5.75 | 5.67 | 4.99 |
| lit_half_sky | 8.1 | 10.6 | 6.32 | 3.85 | 3.05 |
| moonlit_street | | 13.2 | 4.97 | 4.92 | 4.22 |

- NME vs Cycles at 44 lm (camera mode, same exposure): houses_street |diff| 1.9 levels, dusk_street
  2.1, torch_close 4.2, torch_wide 2.0.
- Open: the torch's hard shadow under itself (its flame one point; Cycles' spread-out flame leaves
  a soft trace); the eye adapts to the view's mean (0.017 cd/m² in torch_close) and sees no glare
  from a flame (~0.8 lux at the eye 4.5 m off: a veil ~5x that), so a torch lights the house across
  the street in eye mode. A higher light cut (NME_LIGHT_CUT_SKY 0.15-0.6) halves the lights' time
  again but shows in eye mode (35-40% of houses_street off by > 2 levels at 200 lm): glare first.

## E4a: the eye's glare (2026-12-14)

Light scattered inside the eye spreads a bright source over the rest of the view as a veil: L = E x
K(θ) cd/m² θ degrees from a source giving E lux at the eye, K CIE 146:2002's general disability
glare equation for a young eye (Stiles-Holladay's 10/θ² its middle part). `lib/glare.slang`:

- `eye_luma` also sums each 8 x 8 block's light at the eye (radiance x solid angle), only the part
  past the eye's range seen at once (EYE_UP over its adaptation): the viewer's own eye already
  scatters what the screen shows (Spencer et al. 1995); counting every pixel drew a grey fog over the
  whole view. The moon and the sky round it (its aureole, to 8 drawn radii) left out: the moon is
  drawn ~7x its size at its true radiance, and its glow is the look's `moon_halo`.
- `eye_cells` sums blocks into 64-pixel cells; `eye_glare` gives each block its veil from the blocks
  of the 3 x 3 cells round it one by one and the other cells whole, after listing the few blocks and
  cells with light in shared memory (every block over every block and cell: 2.9 ms; listed: 0.05-0.09).
  The veil also goes into the adaptation map: the meter and the local adaptation rise round a flame.
- `eye_apply` adds the veil (bilinear from the blocks) to each pixel before the eye's curve.
- `eye_luma`'s sums by subgroup adds (`WaveActiveSum`): 0.30 -> 0.185 ms with the second sum.
- Cost at 1440p: ~0.19 ms (cells 0.02, glare 0.05-0.09, the veil's read in eye_apply 0.08).
  `NME_GLARE=off` without it.
- Seen: near the torch (torch_close, 4.5 m) the eye adapts 0.0051 -> 0.0076 cd/m² and a warm veil
  lowers the dark's contrast (the flame ~0.23 lux at the eye: ~0.004 cd/m² of veil 20° off, the dark
  adapted level); further off a soft glow round the flame. The night town (windows 0.31 cd/m²) and
  moon-only views: unchanged (<= 1 level but houses_street's near window, 1.6% of pixels).
- It does not hide the far tails of the lights: a light cut of 0.15 changes the same 4.4% of
  houses_street (max 34 levels) with glare on or off (the 44 lm windows; 35% at 200 lm). It would
  save ~1 ms there (6.9 -> 5.9 ms); left at 0.05.

## A bonfire (2026-12-14)

`courtyard/make_town_bonfire.py`: town_bonfire.json, the night town with a fire in the dark east
half's street (27.85, 0, 0), between the house row and the box inner_0: the measured hearth of
Medina-Alcaide et al. 2021, 3.07 cd (38.6 lm), a 45 cm flame (a glowing capsule) in a ring of stones
with three logs. NME vs Cycles (camera mode, same exposure): |diff| 1.6-2.6 levels in four views. It
pools light on the street within ~3-5 m; a face 10 m off turned to it gets ~0.03 lux, a faint red.
Open: its stones and logs throw hard spoke shadows (its flame one point; Cycles' spread flame soft
ones), and its cost: moonlit_street 5.06 -> 9.01 ms, bonfire views ~8 ms. Under the night's cut its
light counts to ~63 m (the whole dark half traces a ray to it) and the spokes' edges take exact rays
(edges 1.3-1.7 ms). A still light in a still scene: its shadows could be traced once (a map per
light) instead of a ray a pixel a frame.

`run_night.bat` (2026-12-14) opens town_bonfire.json (the night town with the bonfire) full screen in a
frameless window (`NME_FULLSCREEN=window`, new: the screen's size without the exclusive mode of
`on`); `plain`, `torch`, `window`, `noglare` switch it; F5 in the town demo steps through the
scene file's views (the free camera put at each).

## Night tuning after the user's walk (2026-12-14)

- Glare (E4a) shelved: off by default, `NME_GLARE=on` (run_night.bat `glare`); kept for bright days.
- Lights' reach: the scene look's `light_reach` (default 0.05 = LIGHT_CUT_SKY, as before): a light
  without a range ends (fading over its last doubling) where it adds that share of the open ground's
  light (sky, moon, the lamps' mean). The night files (make_town_dusk.py --night, the torch and bonfire
  scenes from it) now 1.0: where it adds the moonlit ground's own light. The bonfire's pool ~6-8 m,
  no tint on the houses 10 m off (Cycles has one: physics, but not what the eye or the user's
  references show by moonlight). Its farthest reach 63 m -> 14 m. Cost at 1440p: moonlit_street with
  the bonfire 8.55 -> 4.97 ms (the town without the fire was 5.06), bonfire_street 7.51 -> 4.78,
  town_night houses_street (the windows) 6.62 -> 5.14. `NME_LIGHT_CUT_SKY` overrides it.
- The eye's sensitivity: the look's `eye_stops` (0; -0.5: half a stop less sensitive): the display,
  the stars and where lights end as for an eye adapted 2^-stops brighter; its rods and colour still
  the metered light's. `NME_EYE_STOPS` overrides it. -0.5 stop: 4.97 -> 4.81 ms.
- Live tuning in the town demo: F6/F7 the eye a quarter stop down/up, F8/F9 lights end sooner/later
  (light_reach x2, /2); the stats line shows both and the farthest reach in metres, F12's repro keeps them.
- The walls' grey-green by moonlight (eye_apply): moonlight is warmer than sunlight (MOON_TINT
  1.06 : 1 : 0.82, redder through the air), so a moonlit cream wall is a peach in linear light, and
  the eye model had no chromatic adaptation. At the rods' edge (~0.04 cd/m²) the wall lost its
  colour's red-green part first (Wuerger's thresholds) and kept its blue-yellow part, the blue-yellow
  axis' greenish yellow; the rods' tint, multiplied in, added more green than red. A first fix (the two
  opponent parts fading together, the rods' blue added along blue-yellow only) cancelled the yellow
  and left the red: peach. Diluting all colour by the rods' share fixed the walls but greyed the
  fire's pool and the panes too (dropped). The fix: the eye's chromatic adaptation (von Kries, in
  cone space) to the key light's colour, the moon's by night, fading in with the night share as the
  rest of the night look (by day the viewer's eye, adapted to the display, keeps a sunset warm as in
  a photo); its degree at full night 1 (CIECAM02's D ~0.8-1). Surfaces only: the sky's and moon's
  night colours are the look's, tuned past it. Kept from the first fix: the two opponent parts fade
  together along the colour's hue (their thresholds an ellipse), the rods' blue added as cone
  contrast with red equal to green (0.975 : 0.975 : 1.322). Moonlit plaster now a neutral slate grey
  (hue 240, saturation ~0.11, as the timbers), the fire's pool orange (hue 12, saturation 0.54),
  the sky unchanged. Display_Curve.white (its spare 3 floats, 41-43) carries the cones' gains.
- Follow-up after a second walk (2026-12-14): with no moon in view the eye adapted lower, and the
  box inner_0 got a haze round it and the bonfire's light on its moon-shadowed face, both going
  (gradually, as the eye adapted) once the moon came into view. (1) Where lights end no longer
  follows the eye's moving adaptation (adapt.odin: it scaled the cut with the eye's level since
  E3k): a lit surface must not change with where one looks; the cut is the scene's (light_cut_for)
  and the eye's sensitivity (eye_stops) no longer moves it. (2) light_reach 1 -> 2 for the night
  files: at 1 the fire (14 m) still lit that face 10 m off, which only the sky lights; at 2 it ends
  at ~10 m. (3) The haze was the local adaptation's: the adaptation map's edge-aware blur took the
  box and the sky behind it (~0.3 log apart) as one region (EYE_EDGE 0.5 log); 0.2 keeps the edge
  (`NME_EYE_EDGE`). Its bright rims round the houses against the sky went too.

## Immediate to-do: the light curve to the established standard (decided 2026-12-14; BUILT the same day, see below)

The user's decisions after reviewing the night layers; no tuning by eye, each step on a published anchor.

1. Shelve adaptation over time (adapt.odin's 0.5 s up / 4 s down): a gimmick on top, not a systemic
   feature. What the eye adapts to then (the user, 2026-12-14): one level per scene, from the scene's
   own light (the sun, the sky or the moon), as Frostbite's and Unreal's manual exposure, a fixed
   physical camera setting; no per-frame metering (it would pop as the view turns).
2. Remove the display curve (display.odin, Wanat & Mantiuk 2014 on an assumed 180 cd/m² white, 0.4
   cd/m² black, a viewer adapted to their room, a 27 degree screen; its 25-curve adaptation table).
   NME is not built for one display: the output is relative sRGB (IEC 61966-2-1) on any calibrated
   sRGB monitor, as games and films do. Where a value is needed, a standard's.
3. The established anchors:
   - physical units in EV100 (Lagarde & de Rousiers 2014, Frostbite): sunny day ~15, a full-moon
     landscape ~-2 to -3 (already the camera mode's);
   - mid grey: the adapted luminance (log mean of the view) shown as 18% grey (Reinhard et al. 2002's key);
   - night darker than day: the key falling with the absolute adaptation level (Krawczyk, Myszkowski
     & Seidel 2005: key = 1.03 - 2 / (2 + log10(L + 1)), ~0.03 by moonlight instead of 0.18);
   - white: the tone curve's own white point (ACES-like, a few stops over mid grey; the sun's disc
     clips); black: the curve's toe into the display's black (no absolute black anchor);
   - out: sRGB encoding.
   The tone curve itself (the user, 2026-12-14): the fitted ACES curve (Narkowicz 2015) until the
   Filmic curve (E9, still open) replaces it, in both modes.
4. Follow-ups of 2-3: the night look's values (sky colour, moon halo, the lights' top, star gain) were
   tuned in the display curve's units: re-express or re-tune; eye_apply's detail loss (thresholds at the
   viewer's display adaptation) and the stars' brightness (the screen's 27 degrees) read display values:
   redefine from the eye alone or drop.
5. SUPERSEDED by 7 (the user, 2026-12-14): the per-light radius and the 0.01 lux cap replace it.
   Was: the light cut back to an invisible one (0.05 of the open ground's
   light, ~ the eye's contrast threshold by moonlight; checked against the uncut picture), and the
   bonfire physical (Cycles; its faint light on a wall 10 m off) or with an authored range in metres.
6. The eye's other layers (the user, 2026-12-14): local adaptation shelved (little value); the
   detail loss in the dark dropped, and no acuity loss at night either; colour and rods (colour fading,
   the rods' blue-grey) and the white balance to the moonlight re-checked against Kirk & O'Brien 2011
   ("Perceptually based tone mapping for low-light conditions") and made switchable for comparison,
   off by default; the output the standard of 2-3 (filmic later); the night look's art values
   reviewed again once the rest is settled.
7. Lights' reach as games do it: each light's attenuation radius (Unreal's Attenuation Radius,
   Unity HDRP's Range, Frostbite's (Lagarde & de Rousiers 2014)), inverse-square inside, windowed to
   zero at the radius (Karis 2013: (1 - (d/r)^4)^2, NME's already); set per light by the artist, or
   derived from the light's intensity and a fixed threshold when not set. Replaces the cut that
   followed the scene's light and the eye.
   The threshold (the user's pick, 2026-12-14): 0.25 lux, r = sqrt(I / 0.25 lux). Anchor: Medina-
   Alcaide et al. 2021's measured radii of action (a PCE-L335 lux meter stepped out 10 cm at a time
   to its first 0 lux reading, in a dark cave): the hearth 3.07 cd / 3.30 m^2 = 0.28 lux (0.15 at its
   4.5 m), the grease lamp (exp. 7) 0.59 cd / 1.57 m^2 = 0.24 lux (their torch's 14.04 cd does not fit
   its 2.47 m: left out). A meter's limit, not the eye's; ~ a full moon's 0.1-0.25 lux on the ground.
   Gives: the bonfire 3.5 m (measured 3.3-4.5), the torch (3.5 cd) 3.7 m, a lit window (~0.7 cd)
   ~1.7 m, a 100 W bulb (~130 cd) ~23 m.
   CHECKED THE SAME DAY: does not hold. (a) The PCE-L335 reads down to 0.01 lux (its 40 lux range),
   so its "0 lux" is under ~0.01 lux, not ~0.25: a 3.07 cd fire facing the meter gives 0.28 lux at
   3.3 m, which it would read. The radii fit the meter lying on the floor under a low flame (light at
   a grazing angle: ~0.2 m / 3.3 m of 0.28 lux = 0.017 lux, 0.007 at 4.5 m; "close to zero from 2 m")
   (inferred: the paper says the tape lay on the floor). A radius of action is the meter's limit in
   that geometry, not a property of the source nor of what the eye sees. (b) Hobaiter & Dominy 2026
   (Proc. R. Soc. B, doi 10.1098/rspb.2026.0602), a campfire: ~19 lux at 40 cm, ~3 lux at 2 m: far
   from inverse-square (an extended flame: its intensity from 2 m ~12 cd, four times one taken at
   40 cm); fires differ several-fold. Pending the user's choice of another anchor.
   DECIDED (the user, 2026-12-14): as the big engines: an authored radius in metres per light, default
   10 m (Unreal's Attenuation Radius 1000 cm, Unity's Range 10; Filament's 1 m), physical inverse-
   square inside, Karis's window to zero at the radius; no scene or eye in it. On top (the user,
   2026-12-14): a cap at 0.01 lux (~4% of a full moon's 0.25 lux, about the eye's least visible step
   there): the radius used is min(the light's radius, sqrt(I / 0.01 lux)), the window fading to zero
   at it (a cut on its own would leave a 0.01 lux step). Only dim lights shrink: a lit window (~0.7 cd)
   8.4 m, a 0.1 cd lamp 3.2 m; over ~1 cd the 10 m stands (a 3 cd fire's 0.01 lux is at 17 m).
   Checks when built: (a) the wall case (the bonfire at (27.85, 0, 0), inner_0's face at x = 18,
   9.85 m off): no light seen there (the window leaves ~0.35% of the physical 0.03 lux, ~1e-4 lux)
   by a picture diff with and without the bonfire (<= 1 level), the moon in view or not; (b) no edge
   at the radius (the window alone, the old cut's own fade over its last doubling gone, not both);
   (c) cost: the bonfire views against the fireless town (moonlit_street was 5.06 ms without it,
   8.55 with the old 63 m reach) and the lit-window street; lights whose radius misses the view skipped.
8. Drop the tuning keys (the user, 2026-12-14): F8/F9 (light reach; meaningless with per-light radii)
   and F6/F7 (eye stops, a manual brightness offset = tuning by eye), with the look's light_reach and
   eye_stops, NME_LIGHT_CUT_SKY, NME_EYE_STOPS, make_town_dusk.py's night look block, run_night.bat's
   clearing of them and the stats line's reach part.

## Built: the light curve to the standard (2026-12-14)

The to-do above, done (items 1-8), on the user's go:
- The eye (shaders/eye_apply.slang, lib/eye.slang; world.odin's eye_key, Eye_Params): one adapting
  luminance a scene, mid grey on open ground from the scene's own light (eye_adaptation: unchanged),
  as a manual exposure; shown at the key, min(0.18, Krawczyk 2005's 1.03 - 2 / (2 + log10(L + 1)));
  the ACES curve (Narkowicz 2015's fit, input x 0.6: "For the original ACES curve just multiply input
  (x) by 0.6", his post); sRGB. Day: 4.16e3 cd/m², key 0.180; the moonlit town: 0.00463 cd/m², key 0.031.
  Kept from the eye: its star limit (Crumey 2014): only the stars it sees, now as light (lib/light.slang),
  times the look's star_gain by night (Light_Block.sun_seen.w); the Milky Way (baked map) as light.
- Shelved to nme/shelved (out of the build): adapt.odin (the meter, adaptation over time),
  display.odin (Wanat & Mantiuk's display curve), eye_meter.slang and eye_blur.slang (the local
  adaptation's map). Dropped: the detail loss and the display's star thresholds. Optional, off by
  default: NME_EYE_COLOUR=on (run_night.bat colour): the white balance, colour_seen and the rods as
  before (the re-check against Kirk & O'Brien 2011 still to do). The glare as before (NME_GLARE=on).
- The night look kept as the file's values, for the later review: night_sky (the sky's colour),
  moon_grey, moon_drawn, moon_halo (now added on the display after the curve, times night_lights,
  the moon's old shown share), star_gain. night_lights no longer caps the lights (no display curve):
  the moon shows white.
- Lights (lights.odin's light_radius; lib/lights.slang): the radius, the file's range or LIGHT_RADIUS
  10 m, capped at sqrt(I / 0.01 lux); Karis's window alone (the cut, its fade, light_cut_for,
  LIGHT_CUT, LIGHT_CUT_SKY, lamps_top, NME_LIGHT_REACH gone). NME_LIGHT_RADIUS=<m>: tests only.
  sky/<scene>.json now writes light_radius and light_cap_lux instead of light_cut (courtyard/godot/
  main.gd, if run again, falls back to its own old cut: to follow up when Godot is next compared).
- Gone: F6-F9, look.light_reach and look.eye_stops, NME_LIGHT_CUT_SKY, NME_EYE_STOPS, NME_ADAPT,
  NME_EYE_LEVEL, NME_EYE_EDGE, NME_DISPLAY_NITS, NME_DISPLAY_DEG; make_town_dusk.py's night look block
  (town_night, town_torch, town_bonfire regenerated). The camera mode (NME_EYE=camera) unchanged: it is
  the Cycles/Godot reference (its tone the file's), so ACES is the eye mode's only.
- Checks (2560x1440, the user's debug views town-20261214-211320 (no moon in view) and -211347 (moon in
  view)), all lights at their radius against all cut to 0.01 m (NME_LIGHT_RADIUS: the scene's level the
  same; NME_LIGHTS=off had changed it, the lamps count in it):
  (a) the box's faces 9.85 m from the fire: at most 1 level in 255 in both views (8-bit rounding: a
  faint disc where the radius meets the face, 1 level); the fire's pool on the cobbles as before;
  (b) no ring at the radius: the pool fades out smoothly (the window alone);
  (c) cost, GPU ms at 1440p (before: the old 0.05 cut / the reach-1 cut):
  moonlit_street 4.35 (8.55 / 4.97), its lights 0.02 of it; bonfire_street 4.16 (7.51 / 4.78), lights
  0.11; town_night houses_street 4.99 (6.62 / 5.14), lights (18 windows at ~8.4 m) 0.65. The eye
  passes: eye_apply alone, 0.26 ms (the map, blur and meter gone).
- 2026-12-15, the user's go: dithering before the 8-bit frame (eye_apply's dither: triangular noise
  of +-1 level in sRGB, fixed per pixel, three lowbias32 hashes; narrowed at 0 and 1; as Playdead's
  INSIDE, GDC 2016). The box face's hard-edged 1-level disc where the fire's radius meets it is now
  scattered noise (0.19% of the face's pixels off by 1, none by more); the sky's rings round the
  moon (8-bit bands, plain in a x20 diff) gone in a stretched crop. Cost: eye_apply 0.264 -> 0.295 ms
  (seven hashes had cost 0.09). The camera mode left as it was (the references').
- 2026-12-15, the user's go: the eye's white balance, always on (taken out of NME_EYE_COLOUR, which
  keeps the colour fading and the rods): CIECAM02's (CIE 159:2004) chromatic adaptation, von Kries in
  CAT02 space, from the scene's illuminant (the light on open ground, the key light and the sky:
  shared/shade's new Sky_Map.ground_rgb; a fire's or a window's light is not it) to sRGB's white
  (D65), by CIECAM02's degree D = 1 - e^((-L_A - 42) / 92) / 3.6 (F 1, L_A the eye's la); one 3x3 on
  linear sRGB on everything seen (world.odin's eye_white). Before the night look and the key.
  The moonlit town: the ground's light rgb 1.18 0.98 0.69 of its luminance, D 0.82: the moonlit box
  from brown to neutral grey, the fire's pool still orange, the sky navy as before. Day (noon): 1.07
  0.99 0.89, D 1.00 (a touch cooler). Dusk: 1.31 0.93 0.82, D 1.00: the low sun's light on the
  ground neutral, its lit walls still warmer than the sky-lit ones. The flame's core now clips to
  white (~300x the moonlit ground; per-channel ACES), was yellow.
- 2026-12-15, the user's go ("the fire and other sources should not be pale"): the colours in the
  dark, always on (NME_EYE_COLOUR and run_night.bat's colour gone; the old optional layers in
  nme/shelved/eye_colour.slang.txt). By the light the eye is adapted to round each pixel: each 8 x 8
  block's mean luminance, written by scene_shade as it writes the light (eye_tmp; eye_luma now only
  for the glare, and a mean, not the mean of logs: a cobble's dark gaps had pulled a block down by
  decades), bilinear between blocks, never below the scene's la (by day the rods are saturated). One
  level for neighbouring pixels: the old layers took each pixel's own luminance, which faded a wall's
  pixels apart into patches. Then, as cone contrast: the colour's strength against the cones'
  threshold there (Wuerger et al. 2020, Kulikowski's sqrt(c² - t²)) and the rods' share (1 - CIE
  191:2010's m = 0.767 + 0.3334 log10 L) as Larson's scotopic luminance in the rods' blue-grey.
  Tried first, a plain blend to the rods' grey by CIE 191's share (one matrix, the user's "shift the
  colours"): the fire's pool went grey. The pool is ~0.01 cd/m² (the 3.07 cd hearth: ~0.1 lux on the
  cobbles near it), where CIE 191 gives the rods ~90%; but m weighs brightness, not colour: a
  saturated orange keeps its hue there (Wuerger's thresholds). Now: the flame, the goblins it lights
  and its pool orange; the pool dimmer and smaller than with the white balance alone (Purkinje: an
  orange light's scotopic luminance ~0.36 of its photopic); the moonlit street, walls and box
  blue-grey, the window panes still blue; no patches on the walls (a x3 crop) nor blocks on the box
  face (x10); dusk and day as before. Cost (1440p, the moonlit view, one session): scene_shade +0.07
  ms (the map), eye_apply +0.06 (the colour step, its map read once a group in shared memory: four
  reads a pixel had cost 0.16), frame 4.37 ms. With Hobaiter & Dominy 2026's campfire (~12 cd) the
  pool would be ~4x brighter, the rods' share ~70% there.
- 2026-12-15, replaced the same night (the user: the view went violet; back to the old 0.06 ms model,
  without the per-pixel bugs; is the Purkinje shift overestimated?). Found: no shipped engine models
  this (none found in Unreal, Unity, Frostbite docs or talks; only a hobbyist Unreal forum filter, a
  paid Unity asset that desaturates by depth, darktable's photo module, a Blender compositor test);
  games grade night by art (blue LUTs, the film day-for-night convention), the player must see, and
  real-time RGB has no spectra for the rods (Kirk & O'Brien 2011 needed a fitted RGB-to-rods map).
  The moonlit blue is a convention and an untested hypothesis (Khan & Pattanaik 2004, rod-to-S-cone
  spill); rods alone see no colour. So now (eye_apply): the colours fade by their strength against
  Wuerger's thresholds at the scene's adapting luminance (one level for the whole view: no pixel's
  own luminance, so no patches; no map: scene_shade's map write, eye_luma's mean, photometry.slang
  undone), applied after the curve towards grey of the luminance as shown (before it a faded orange
  showed darker: the toe lifts one strong channel more than three even ones), the night look's sky
  tint applied before the colour is judged. Gone: the rods' tint (the violet) and the Purkinje
  brightness (the exposure and key own brightness; it had darkened everything on top of a photopic
  key: the moonlit ground ~x0.7, the fire's orange ~x0.36). Moonlit box and walls neutral grey, panes
  blue, the sky navy, the flame and its pool orange (shown luminance the same to 5 digits, saturation
  0.99 -> 0.96 near it, 0.77 -> 0.66 at its dim edge); the moonlit cobbles' faint warmth (the white
  balance's 82%) greys. Day: max 5 levels, 2.2% of pixels over 1. Cost (1440p, moonlit, A/B in one
  session): eye_apply 0.36 -> 0.39 ms; no map.
- 2026-12-15, the user's go after F12 shots (a grey "cone" under the moon, no colour with the moon
  off, the box and panes too colourful): (1) the night look's sky tint (night_sky, hand-set) gone: the
  sky through the light curve as by day. The "cone" was the air's glow round the moon (forward
  scattering off the haze, brightest towards the horizon: the sun's by day, the same sky code); the
  tint had made it near grey, the fade greyed it, and grey beside navy looked yellow. Now a physical
  moonlit sky about as bright as the ground, its glow white round the moon. (2) The moon full: its
  sun 2 degrees off opposite (the least clear of the earth's shadow; was ~15 degrees, 98% lit) in
  town_night, town_torch, town_bonfire, town_moon and make_town_dusk.py: the bonfire town's moon 0.184
  lux facing it (was 0.135; Allen's full moon 0.32 lux above the air), open ground 0.105 lux (was
  0.077), la 0.0062 cd/m². Smith et al. 1994 (Appl. Opt. 33:4741, Table 2): a full moon gives 0.10 lux
  on the ground at 30 degrees up, 0.267 at the zenith. (3) The colours judged by the light round each
  pixel again (scene_shade writes each 8 x 8 block's log mean luminance, eye_apply reads a group's
  3 x 3 once; eye_luma writes the mean too): moonless, the windows' pools orange (were grey); cost
  scene_shade +0.07, eye_apply +0.05 ms (1440p, moonlit). Checked against Smith et al. 1994's colour
  naming under full moonlight (13 observers, 6 hues x 2 saturations, 0.5-4 degrees): our thresholds
  rank the chips as their naming does (saturated red, orange, blue, yellow and the light desaturated
  yellow above; desaturated red, orange, green, blue and the purples below) but keep too much: chips
  people mostly could not name (desaturated red 15%, orange 0%) keep 70-90% of their colour here
  (Wuerger's are detection thresholds at their most sensitive; naming needs ~2-3x: the split falls
  at q ~1.9 if their moonlight was ~0.1 lux, ~2.8 at 0.27). Moonlit cream walls now show tan. Open:
  the thresholds' scale fitted to Smith's naming; the windows white past the curve (per-channel ACES,
  E9); the night look's other hand-set values (moon_halo, moon_drawn, moon_grey, star_gain,
  night_lights).
- 2026-12-15, the user's go: the thresholds scaled to Smith et al. 1994's naming (eye_apply NAMING).
  Their Table 5 (13 observers, 12 chips, 4 and 2 degree fields) fitted by maximum likelihood, a
  Weibull of q over a factor with chance 1/8; the chips' luminance from the full moon of their Table 2
  (0.101 lux at 30 degrees up to 0.267 at the zenith; the test's own level is behind the paywall, the
  middle 0.164 lux used). A constant factor fits 2.95 (95%: 2.60-3.35) but would change day and dusk,
  where Wuerger's detection thresholds already matched; so the factor grows with the rods' share
  (1 - CIE 191's m: none above 5 cd/m^2), fitted 3.40 at their full share (95%: 2.96-3.92; 2.6 if the
  test was at 0.10 lux, 4.6 at 0.267), about as good a fit (log-likelihood -184.4 vs -181.6). Kept
  colour of Smith's chips: saturated red, orange, yellow 0.70-0.75 (were 0.97), blue 0.60, light
  desaturated yellow 0.14, the rest none (were 0.5-0.9). Seen: the moonlit cream walls and the dark
  box grey, the moonlit sky grey round the moon, the bonfire's pool orange near the fire; moonless,
  the windows' dim pools grey again (the torch-in-a-room windows light them below the moon's level).
  Day: max 3-4 levels, 0.6% over 1 (run noise); dusk: within its run-to-run noise. A few
  instructions, not timed.
- 2026-12-15, ROLLED BACK the same day (the user): the naming factor out of eye_apply. Smith's are
  naming rates, not measured colour strength: the fit needed an assumed curve and a guessed light
  level (their test's is paywalled), and turned the moonlit town near black-and-white. Back to
  Wuerger's thresholds alone (the box view identical to before the fit). Wanted: measured colour
  strength against light level (saturation scaling), not naming, before any night-colour retune.


## To-do: back to the measured night curve (decided 2026-12-15, not built)

The planned chain, drawn: `light_curve_scheme.svg` (beside this file). Keep it current: update it
whenever a layer below is decided, built or dropped.

The user, after a review of the light curve's layers (no code yet):
- Krawczyk 2005's key (layer 5) goes: it was made for Reinhard's L/(1+L) curve; through ACES's toe
  the moonlit mid grey shows at 24/255 instead of its intended 48 (~1.7 stops darker), day agrees.
- Back to Wanat & Mantiuk 2014 (ACM TOG 33(4)), measured contrast and brightness perception by night,
  shelved in `shelved/display.odin.txt`, accepting an assumed typical monitor (its white, black and
  size: to pick from a standard). It replaces the key and the brightness part of the tone curve.
  BUILT 2026-12-15, under review: world/display.odin (from the shelved file, the global curve only:
  no lights' part, no local detail step), eye_apply's key and ACES gone (past white: the brightest
  channel brought to white, hue kept, until AgX's fade). The monitor: no single standard for games,
  so NME_DISPLAY_NITS (default 100, BT.1886/BT.2035's SDR reference), black white/1000. Compared
  (debug/curve/compare_wm.png, 1280x720): 100 vs 300 nits differ ~1 level on average (max 3-5 by
  night, 25-29 at dusk/blue hour in bright skies): the choice barely matters. Against the old chain:
  mean levels day 94 -> 116, dusk 96 -> 121, blue 112 -> 134, moonlit night 38 -> 45, bonfire
  23 -> 31 (the ACES toe's double darkening gone), moonless 14 -> 9: the stars and Milky Way
  much fainter (E3i had shown them by their own point thresholds, not brought back). Lit windows
  orange (were near white under per-channel ACES). Open: the stars; W&M's local detail step.
- AgX's fade to white (layer 6), BUILT 2026-12-15, under review: eye_apply keeps a colour's shown
  luminance and gives up just enough saturation to fit the display (only past it). Found: AgX's own
  colour part can't be taken apart from its curve (its matrices cancel without it), so this is the
  behaviour, not AgX's formula. With white at a ground-lit white surface the dusk sun-lit wall and
  the blue hour's sky went white (no room left over it); so the curve's main part now spans to the
  brightest surface the scene's light can make (world.odin surface_top: a white wall facing the key
  light, or the sky outside the sun's and moon's aureoles, AUREOLE_DEG 15, to check), the lights'
  part (display.odin, back from E3i without the night cap) from there to the brightest seen.
  Colours kept (debug/curve/compare_surface.png), but the bright skies now set the scale: mean
  levels dusk 127 -> 69, blue hour 137 -> 86, day 115 -> 103 (night unchanged). Pending the user:
  a global curve can't keep both a bright sky and the ground bright; W&M's local step would.
  CORRECTED the same day after reading the paper (author copy: cl.cam.ac.uk/~rkm38/pdfs/
  wanat14lum_retargeting.pdf): W&M's local step does NOT do that. Sec. 4.1.2: a Laplacian pyramid
  of log luminance, only the bands finer than ~2 cpd rescaled (Eq. 16-17, m_k = (c_k - G(Mt) +
  G(Mt~)) / c_k, c_k a local RMS contrast, Eq. 13); the base band comes from the global curve. So
  it restores fine detail, not the sky-to-ground balance. Their global curve spans the image's
  range; an optional saliency weight (a contrast-weighted histogram) lets small bright areas count
  less, set to 1 for video (it changes with content). Thresholds at each pixel's own luminance
  (La = L, sec. 4.1.1), S = 8.6 (0.4% at 100 cd/m²). Colour (sec. 4.2): the rods' input into the
  cone channels measured by Cao et al. 2008 (k1 0 / 0.0173 / 0.173, k2 0 / 0.0101 / 0.357 at 10 /
  0.62 / 0.10 cd/m², interpolated), then a saturation factor s(Y) = Y / (Y + 0.108) fitted to their
  own matching experiment (Fig. 11, 0.1-100 cd/m², a 200 cd/m² reference): measured, but only down
  to 0.1 cd/m² (moonlit scenes span ~0.001-0.1 cd/m²; the test town's mid grey 0.006).
  Option 2 built (the user's pick): display.odin's scene_weights, W&M's saliency weights once a
  scene (not a frame): the upper half of directions the sky map by solid angle, the lower half
  surfaces spread evenly in log to a white wall facing the key light; the 15 deg aureole cut gone
  (a narrow aureole now counts little by its share). NME_CURVE_DEBUG=on prints the solved curve.
  Effect small (mean levels dusk 69 -> 76, blue hour 86 -> 86, day 103 -> 98): the dusk sky's bulk
  (430-4,400 cd/m²) lies just over the ground's mid grey (360), so it is most of the scene and its
  weight is high where the ground is too. The real lever found: CURVE_BELOW (2.55 log of shadows
  kept under mid grey, E3i's value, unverified): the whole curve's slope is ~0.75 and mid grey sits
  2.55 x 0.75 log over the display's black. Pending the user: an anchor for it.
  Then (the user's pick: ColorChecker black, 3.1%, in open shade as the curve's start) the frames
  went darker still (day mid grey 4.7 cd/m², dusk 1.3): W&M's curve shapes contrast but does not set
  exposure; 2.55 had been the exposure knob in disguise (the range overfilled the display and was
  stretched black to white). DECIDED (the user): option 3, a highlight shoulder, by AgX, with W&M
  moved after it as night retargeting: the design case in LIGHT_CURVE.md (the order follows W&M's
  own Fig. 2 and 13). The build still holds the dark anchor until this is built.
- Bright, saturated lights past white (flame, windows; ACES's per-channel clip now): AgX's path
  to white (Sobotka; Blender's default), its colour part only (W&M owns brightness, so no AgX curve
  and no "punchy" look), applied only to colours past what the screen can show: midtones keep their
  colour, nothing hand-set (decided 2026-12-15).
- Colours in the dark (layer 7, decided 2026-12-15): replace eye_apply's colour fading (Wuerger's
  thresholds, the 8x8 local map) with Wanat & Mantiuk 2014's own colour part, so one model owns
  brightness and colour at night. First check its data sources (rods mixing into colour vision;
  compare with Shin et al. 2004's measured colour appearance from day to night levels); build only
  if they are measurements, not fitted looks. No standard covers this (CIE 191 is brightness only).
- The night look's hand-set values (moon_halo, moon_grey, moon_drawn, star_gain, night_lights):
  tune later, once everything else works properly (decided 2026-12-15).
- The glare veil (E4a, NME_GLARE=on, off by default): to be removed for now, to keep the chain
  simple (decided 2026-12-15). DONE 2026-12-15: eye_luma, eye_cells, eye_glare and lib/glare.slang
  moved to shelved/glare (as .txt), their buffers, passes, NME_GLARE and run_night.bat's glare gone;
  eye_apply's veil binding gone (eye_map now binding 4). Check (tools/curve_shots.ps1, six views
  at 1280x720, debug/curve/0_before vs 1_noglare): the night views identical, day/dusk/blue within
  their run-to-run noise (GI: max 6/26/13 levels between two runs of one build). Files before the
  light-curve work kept in shelved/pre-wm-2026-12-15.
- A day/night cycle without hand-set time-of-day keys (decided 2026-12-15; the games, e.g. The
  Witcher 3, Genshin, key exposure and grade by hand per hour, RDR2 adds clamped auto exposure):
  1. the clock moves the sun and moon; the physical sky is rebuilt, so the open ground's light, the
     adapting level (layer 3) and the Wanat & Mantiuk curve follow by themselves;
  2. the sky rebuilt every few game seconds on a background thread, blended between two builds.
  Robustness rules (no jumps): the level never meters the frame's pixels (turning to a lamp or the
  sun changes nothing); it follows the sky, which moves smoothly, blended between builds. Check
  when built: a day's cycle plotted, no steps.
  Removed the same day (the user): the level from the probes round the eye and the eye's
  adaptation speed (games need the speed because they meter the frame; NME doesn't). Interiors
  (indoor level and tint, as games' per-area values blended at doorways) decided at E6.
- The white balance (layer 4) kept, two fixes (decided 2026-12-15): (a) the degree of adaptation
  from measurements that include warm light (Zhai & Luo 2018, to check: the eye adapts less to low
  colour temperatures), so the golden hour stays warm; (b) one owner by night: CIECAM02 is untested
  there and may overlap Wanat & Mantiuk's colour part, pick one; (c) removed the same day (the
  user): the light's colour from where the eye is; it stays the open ground's light, interiors at
  E6. Must not flatten colour: sunsets warm,
  nights and firelit rooms keep their tint, compared with Cycles' unbalanced picture.

## Global illumination: surface cells, and denoising tried (2026-12-19)

GI is surface cells stored on the objects (gi.odin, gi_cells*.slang, lib/gi_cells.slang); the
screen probes, world cache and grid are shelved. Denoising tried the same day, in the user's order:
1. blue-noise ray offsets per cell (Georgiev & Fajardo 2016): KEPT (young cells smoother, free);
2. shrinking a young cell's light to its parent cell (James-Stein): reverted (worse walking);
3. an a-trous screen filter (SVGF-style), five variants: reverted. A wide enough blur removes the
   moving blotches but smooths real shading away and, as the user saw, draws square patterns more
   visible than the blotches (+0.3 ms). Code in shelved/gi_atrous_2026-12-19/built and
   shelved/gi_blur_switch_2026-12-19/built.

The exposure is fixed at the scene's own level (an 18% card on open ground); the picture meter
removed (shelved/meter_removed_2026-12-19).

### The GI rework (2026-12-24)

Researched first (id Tech 8's light cache 1.9 ms and EA's surfels 2.5 ms on a Series X, 1440p, with ray hardware; AMD GI-1.0,
SDFDDGI, 3D radiance cascades): the surface cells kept, their time spent better. Steps: 1 sleeping cells (built), 2 the shape
maps for the sun's and lamps' shadows where a ray lands, 3 one gather texel a pixel instead of four (the upscaler smooths it;
dropped if its noise shows), 4 one rule for any light and any room (the 0.5% share): PARKED for later (the user, 2026-12-24: "a side quest"); its campfire
street to be shown before it becomes the default.

Step 1, built:
- gi_cells_due.slang lists the cells that trace this frame; gi_cells and gi_cells_smooth run over the list (indirect). The
  gain is mostly this: in the 262144-slot table about one GPU thread in 30 had a cell, so its batches of 32 ran for one ray.
- Settled cells sleep (gc_due): every frame up to 256 rays, every 4th to 1024, then every 16th, a watch.
- gi.odin's gi_wake_* wake them the same frame: sky, sun or look: all; a light come, gone, moved 5 cm or changed 10% (a
  fire's flicker aside): twice its reach + 2 m; an object: as far as it hides 0.5% of a cell's view, and its shadow. Checked
  with moving boxes and the ball: as near NME_GI_SLEEP=off as two such runs to each other, or nearly (0.79 / 0.49% of pixels
  > 3 levels, 0.29 / 0.30%). A light switched while the cells sleep: not tested.
- All cells of a frame must take the same step of the ray sequence: a step of each cell's own doubled gi_cells (0.80 -> 1.6).
- gi_cells + due + smooth, 1440p at 85%: street 0.80 + 0.12 -> 0.18 + 0.02 + 0.03 standing (sleep off 0.30), walking ~0.80
  + 0.13 -> 0.28 + 0.04 + 0.06. The frame: street 7.02 -> 6.27 ms, walking 6.38, the night room at the doorway 7.68 -> 7.15.
- No fixed ray budget: not needed at this cost.

Step 3, built (before 2) and kept (the user, 2026-12-24): scene_shade's gi_read takes one gather texel a pixel, not four, while the upscaler runs
(each as often as its bilinear weight: the frame's Halton point turned by the pixel's own gradient noise); off the surface,
or without the upscaler, the four as before. scene_shade_gi 1.73 -> 1.62 ms street, 1.77 -> 1.62 walking, 1.65 -> 1.45 night
room; the frame 6.31 -> 6.21, 6.37 -> 6.22, 7.21 -> 7.00. Frame to frame, standing: 2.9% of pixels > 3 levels, 2.5% with
four; close up (`debug/gi_one_sample.png`, x3, four left, one right) a trace of grain where the light falls off steeply.

### To-do (future, not now): ReSTIR GI

The one untried denoiser: reservoir resampling (Ouyang et al. 2021, ReSTIR GI) — each cell keeps
its best light samples and borrows neighbours' and last frames', so it is less noisy to begin with
instead of blurred afterwards. Days of work, about +0.5-1 ms. Try it if the walking blotches
(today at 4 m/s: 0.6% of pixels more than 8 levels off) come back as a problem.

## E4: the bonfire (2026-12-19)

Research (the user: "the usual list"): engines draw fire as baked flipbooks on cards (Unreal, Unity:
cheap, flat from above), live fluid sims (Niagara Fluids: heavy) or ray-marched noise volumes
(Fuller et al. 2007, shader demos). The last fits NME (compute only, procedural, any angle): built.

First version (Lab F based, unasked: the user objected; kept in `shelved/fire_lab_f_2026-12-19/`):
hand-shaped lobes, a hand colour ramp, 7 lights tried. Rebuilt the same day from published sources:
- `../shared/effect/fire.glsl` (the formula, its sources in its header), `fire.json`, `fire.odin`.
  From the hearth's D and its flames' measured height L: Q by Heskestad (25.5 kW for 0.40 m / 0.45 m),
  presence 50% on a cone to L (Zukoski's 50% intermittency), puffing 1.5 D^-0.5 Hz (Cetegen & Ahmed),
  rise and temperature by McCaffrey 1979 (the mean / presence: the flame's own), soot glow by Planck ×
  (550/λ)^1.39 (Hottel & Broughton) through the CIE observer (Wyman et al. fit), turbulence with
  Kolmogorov's octave falloff taken as a normal deviate (so each point has flame its presence's share
  of the time). Ours (no source found): spread σ, puff size and spacing, eddy size and stretch.
- The soot κ is fitted so the fire sends its measured 3.07 cd (Medina-Alcaide): κ 3.6 /m. The fit
  needs flames ~20 cd/m²; soot at McCaffrey's 1146 K glows at most 48 cd/m²: the measured hearth
  and the models agree within that. Colour: linear (1, 0.08, 0), deeper than the old (1, 0.34, 0.06).
- One point light at the flames' centre of light (0.16 m up), its strength the measured flames' over
  one puff (8 moments: 91%..110%).
- `shaders/fire_march.slang`: half resolution, 20 steps over a cylinder round the flames.
- Cost at 1440p: fire_march 0.19 ms in every view (the Lab F version: 1.25 close, 0.39 walking).
- Preview: `run_fire.bat` (`day`, `dark`), `courtyard/make_fire_preview.py`; `debug/fire/shots.sh TAG`.
- Open: white at the town's night exposure (13 stops over the street); (until 2026-12-23, see "the campfire by day") invisible by day (~20 cd/m²:
  NOT physics, the user 2026-12-23: real flames show orange by day; the fit to a small fire's candelas and to
  a mean temperature makes them ~100-200x too dim, while they still block light: dark smoke); hard shadow spokes from the stones (point light; soft shadows parked).
- In the town's night (2026-12-19, the user's ask): `courtyard/town_cycle_fullmoon.json` has both fires
  at the hearth (the glowing capsule removed): the sourced one (`fire.json`) and the Lab F based one
  restored as `../shared/effect/fire_labf.*` (pattern "fire_labf", one light). F1 menu "Fire:" switches
  them (NME_FIRE=labf starts on Lab F). Both scaled to 1 m flames (lengths x2.22, light x4.94 = the
  flames' area: 15.2 cd); sourced: Q 187 kW, puffing 1.59 Hz, soot 1.34 /m. The hearth's logs and
  stones unchanged. 1440p fire_look: fire_march sourced 0.17 ms, Lab F 0.37 ms.
- Combined fire (2026-12-20, the user: Lab F's look, the sourced one's cost; the sourced one kept as
  it is for wider flames later): `../shared/effect/fire_combined.*` (pattern "fire_combined"): Lab
  F's tongues, colours and breathing marched the sourced way (cylinder, 20 steps, one 3-octave noise,
  the tongues placed once a ray, sway as sines, the noise skipped away from the tongues). Its foot
  0.36 m: inside the stone ring (stones' inner edge 0.37 m). In the night town as a third fire; the F1
  "Fire:" line now cycles sourced / Lab F / combined (NME_FIRE=labf|combined starts on one).
  1440p fire_march: fire_look view sourced 0.18, Lab F 0.37, combined 0.19 ms; close up (1.6 m off)
  0.37, 4.67, 0.57 ms.
- 2026-12-20, the user's pick: the combined fire is THE campfire (renamed `../shared/effect/campfire.*`,
  pattern "campfire"), replacing the glowing capsule in every town scene (`town_cycle_*`,
  `town_bonfire`, `fire_preview*`) and their generators (`tools/day_cycle.py`,
  `courtyard/make_town_bonfire.py`, `make_fire_preview.py`). Lab F's files shelved
  (`shelved/fire_lab_f_2026-12-19/scaled_2026-12-20/`); the menu switch and NME_FIRE removed. The
  sourced fire (`fire.*`, pattern "fire") stays in the engine, unused, for wider flames later.
- 2026-12-20 (the user): the town menu's **Flame exposure** (EV, the drawn flames only: fire_march
  × 2^FIRE_FLAME_EV; their light, the exposure unchanged). **W&M off for the campfire, flame and
  street:** the fires' lights are marked (lights block count.y), scene_shade writes the fires' share
  of each pixel's light into the HDR alpha (a surface -60000 + 25000 s; the sky behind a flame
  -4 s) and eye_apply fades the night step and its colour fade out by it. NME_WM=off: W&M off for
  the whole frame (the test).
- 2026-12-20 (the user): **the campfire exempt from the night's exposure.** The fires' share of each
  pixel (as for W&M and AgX) exposed for the fire's own light: an 18% card 2 m from the brightest
  fire, facing it, at mid grey (fire.odin's fire_meter_la: 0.217 cd/m² for 15.2 cd; never brighter
  than the scene's exposure; eye_apply, prm[0].z). In the moonless night that is 3.9 EV under the
  night's exposure. NME_FIRE_EXPOSURE=night: as before.
  Then (the user, same day): AgX back on the fires' part; W&M stays off it.
- 2026-12-20, **campfire v2** (the user: reshape to the real campfire; review the 7 tongues; edge
  dithering; cost limited). Reference: the first 30 s of youtube 9lh_becOt4Y (debug/fire/ref, the
  user's OK to download): one body widest at ~1/3 of its height, licking streaks, tips torn off,
  brightness peak 2.6 Hz, height surge ~0.55 Hz, shapes renewed within ~80 ms, ~10% of it white.
  campfire.glsl v2: one envelope (no tongues) carved by a rising 3-octave noise, streaks from a second
  noise's ridges; colour AND brightness from soot temperature (fire_soot_glow table, 1100-1850 K:
  hot streaks ~4 stops brighter and yellower); Kirchhoff self-absorption (opacity 1); the noise
  framed across the view (its change along the ray slow at `depth` 0.25), which removed v1's edge
  speckle at 24 steps. fire_march 1440p: street 0.175 ms, close 0.257 ms (v1 0.19 / 0.57).
  Sequence tool: debug/fire/v2/seq.sh TAG EV (20 frames 80 ms apart beside the reference).
  v1 in shelved/campfire_v1_2026-12-20. NME_FLAME_EV=<ev>: the menu's Flame exposure at start.
  Open: at Flame exposure 0 the flame is white (it is ~8 stops over the 2 m card); our AgX cannot
  show bright saturated orange (bright orange -> salmon), so the photo's orange streaks need
  either a lower Flame exposure (~-6) or another display path for the flame.
- 2026-12-20 (the user): AgX at partial strength on the fires' part (eye_apply mixes AgX's picture
  with the light as it is): FIRE_AGX 0.33, the user's pick; menu lever "AgX on the fire",
  NME_FIRE_AGX at start. The light's colour unchanged (its hue already the flame's; AgX's
  bleaching made the flame look paler).
- 2026-12-20 (the user: Flame exposure stays 0; slightly less light; flame regions that clip white
  naturally with cooler orange round them, as debug/fire/ref/user_regions.webp): campfire.json 12 cd
  (Hobaiter & Dominy's ~3 lux at 2 m; was 15.2); a hot core (core_at 0.3, spread 0.22, sharp 3; soot
  1000-1900 K) inside a cooler body (outer_heat 0.1), less dense (10/m: the core shows through);
  broader (radius 0.34, widest at 0.35, taper 0.8). The fire's non-AgX part is now the plain display
  (each channel clipped: orange -> yellow -> white as a camera's), not the hue-kept scale (which
  never whitened). AgX 1/3 kept (0.2 yellower, 0.5 paler). Check: debug/fire/v2/look.sh TAG.
- 2026-12-20 (the user: "not one, but many and they swirl and change places and disappear and
  reappear within different flame tongues"): the single hot core replaced by hot spots, the peaks of a
  churning noise (spot_scale 42, tall 0.3, cut 0.48, churn 3/s) split along the streaks, inside the
  lower flames (core_at 0.55, soft edge 0.2). Clip (debug/fire/ref/hot_seq.png): ~20 white spots a
  frame, a quarter of their area left 40 ms on; ours ~12 a frame, 0.18 left. Cost unchanged (1440p
  fire_march 0.17 street / 0.32 close). Check: debug/fire/v2/hot.sh TAG.
- 2026-12-20 (the user: "replace the current crude logs+balls part of the campfire with the same
  pyramid structured wood pieces (with the characteristic charred texture) and irregular, yet rounded
  and elongated boulders you see in the reference video"): make_town_bonfire.py's campfire_props
  (day_cycle.py uses it; debug/fire/v2/swap_fire.py puts it into every scene with the fire): a teepee
  of 10 split sticks (new prop shape `stick`: a chamfered convex box from `from` to `to`) and 2
  fallen ones, inside a ring of 12 field stones, each two tilted capsules side by side (capsule props
  take `from`/`to`), 3 resting on the others. Surfaces: new solid (3D, world-space) surfaces
  ../shared/surface/char.{glsl,json} (alligator char cells, black cracks, ash, unburnt patches) and
  rock.{glsl,json} (lumps, tone, speckle, dirt low down), helpers solid.glsl, packers solid.odin; a
  material's `surface` file with pattern char/rock is packed after the materials (gpu.odin, its
  block number in e1's bits 16..30) and drawn by scene_shade's solid branch. Flame top raised as the
  teepee rose (campfire.json height 1.15 -> 1.45, light_height 0.5). Cost: props may share an
  instance (`group`: a stone's two capsules, all the wood) and pass the point lights' shadow rays
  (`lights_pass`, INSTANCE_LIGHTS_PASS: the wood: its flame's light comes from all round); surfaces
  with gradient noise and a 2x2x2 cell search. 1440p vs the old logs and balls: street view +0.08 ms,
  close (the fire filling the frame) +0.3 ms (fire light's shadow rays through the ring 0.13, the
  surfaces ~0.1). Check: debug/fire/v2/base.sh TAG. Fixed on the way: solid.odin's parse returned the
  struct before unmarshal filled it (return p, unmarshal(&p)).
- 2026-12-20 (the user: stones "look like potatoes": dark grey, rocky, more rectangular, irregular,
  fewer, a smaller circle; the char glowing hot, as a coloured texture, no light; an ultra cheap ash
  bed of the same material): stones = 8 new `rock` props (a convex box with its 12 edges and 8
  corners cut at random by seed: blocky, irregular), dark grey (0.22 sRGB), ring 0.42 m; teepee
  foot 0.22-0.28 m. char.glsl glows (glow_color x glow_strength, linear radiance): its cracks in hot
  patches (glow_share), some blocks (block_share x block_glow), fading out above glow_height (world
  y, the fire's foot at 0); counted as the fire's light (scene_shade adds it to fpart: the fire's own
  exposure and look). Its cells less regular (stretch varies in patches, warped). Ash bed = one `disc`
  prop (12-sided prism, bevelled top) of char's recipe ash.json (fine pale cells, ember blocks),
  in the wood's instance (lights_pass): no extra instance. Strengths are tiny (char 0.0004, ash
  0.0008) because night radiance is: 0.2 clipped white. 1440p vs the old logs and balls: street
  view +0.02 ms (noise), close +0.28 ms.
- 2026-12-20 (the user: elongate some stones to close the gaps, 1-2 more; the glow even, not
  fading with height, and much weaker; the ash bed to the stones, charred like the wood, embers only):
  9 stones, every other 0.32-0.38 m long along the ring (yaw ±10°); char.glsl's height fade now
  optional (glow_height 0: even, as the reference video's wood); char glow 0.00002, deep red
  (1, 0.22, 0.02 sRGB), in patches (share 0.6); ash.json = the wood's char (0.05), 8 % ash, embers
  in some blocks and a few cracks (0.00012); the ash disc 0.37 m, under the stones' inner edges.
- 2026-12-20 (the user: the ash bed too costly for so small a patch; from scratch, "almost black ...
  with a few larger embers glowing here and there. Ultra cheap"): new shared/surface/embers.{glsl,json}
  (pattern embers: the material's own albedo, no bump, glow = one 2D value noise over x, z above a
  threshold; packed by solid.odin, scene_shade's solid branch kind 3); fire_ash near black (0.02
  sRGB), no_specular (its 4 % sheen of the fire light had shown it brown). ash.json (char's recipe)
  deleted. 1440p vs the old logs and balls: no difference measurable at either view (3 runs each,
  ±0.1 ms noise).
- 2026-12-20 (the user: puffs slower; the campfire's cost as a whole; the ash bed a plain near-black
  patch, close to free): puffing 2.6 -> 1.9 Hz (a pool fire's 1.5/sqrt(D), D ~0.6 m; amplitudes kept);
  the ash bed a flat 10-sided disc, 1.5 cm, plain near black, no_specular (embers surface removed;
  disc_shape bevels only with cut > 0). Cost at 1440p, fire_look / close: no fire 3.1 / 3.2 ms, the
  fire alone (flame + light, no props) +2.3 ms: the light's shadows ~1.7 (scene_lights_half 0.93,
  scene_lights 0.59, _edges 0.14), scene_shade +0.29, fire_march 0.17 / 0.34; the props +0.1 / +0.4
  (most of it their shadows in the fire's light). Tried: the stones as one instance (no change,
  reverted); march 16 steps (-0.075 ms close, visibly grainy: kept 24). The light's radius (10 m)
  is the lever: 6 m saves 1.0 ms at fire_look, but visibly cuts the light off the houses.
- 2026-12-20 (the user): the tongues a fifth slower (rise 2.0 -> 1.6 m/s: the clip's 0.67 m/s at about
  half our height, x sqrt 2 for ours: rise speed goes as the root of the height); the fire's light a
  6 m reach (campfire.json light_range; the user's three photos: the ground clearly lit 2.5-3 m out,
  upright faces ~5 m), ending in the engine's own window (Karis, (1 - (d/r)^4)^2): no edge seen, moon
  on or off (debug/fire/v2/r6.png).
- 2026-12-20 (the user: the tongues "like low framerate"; slower, smoother than the 25 fps clip): the
  churn was m/s inside each layer's scale, so the finer the layer the faster it scrambled (spots
  42/m x 3 m/s = a new pattern every ~8 ms, streaks ~40 ms, body ~95 ms): tuned to the clip's
  40 ms change, it copied the video's choppiness. Churn now noise cells a second, any scale (a
  shape lives ~1/churn s): body + streaks 3, spots 7 (eddies' life ~ (l/L)^(2/3) L/U: 0.1-0.3 s).
  Change between frames 5 ms apart 0.016 -> 0.005 (1 - correlation; debug/fire/v2/smooth.py).
- 2026-12-20 (the user: "very close, but now somewhat slow"; a second reference,
  youtube.com/watch?v=ggZJuEkE8rE, its first 30 s in debug/fire/ref2, 30 fps): its scale from the
  lantern (Feuerhand 276, 26 cm = ~296 px at 1080p: ~1000 px/m at the fire): the flame ~0.73 m, half
  ours. debug/fire/v2/motion.py: 9 cm blocks of the upper flame followed frame to frame, both at
  281.5 px/m: the clip rises 0.96 m/s median (mean 0.71), its shapes changed once followed 0.31 /
  0.46 / 0.58 / 0.72 after 33 / 67 / 133 / 267 ms; at our size (x sqrt 2: speeds up, times longer)
  ~1.35 m/s, ~0.22 / 0.37 / 0.51 / 0.64. Ours now (churn 4.5, spots 10, rise 1.45): 1.49 m/s median
  (mean 1.08), 0.11 / 0.25 / 0.47 / 0.71: as fast as the clip over 0.1-0.3 s, smoother frame to frame.
  The lantern (~7 cd as sold) vs the fire on the log between them: ~6x the light at ~1.5x the distance,
  the fire ~10x the lantern (rough: distances guessed in depth, the clip's grading unknown).
- 2026-12-20 (the user: shooting stars "from time to time ... thin lines, appearing for less than a
  second", cost next to zero): lib/light.slang meteors(), after the stars: one every ~12 s on average
  (METEOR_SLOT 6 s, METEOR_SHARE 0.5), 0.25-0.75 s, 6-20 deg arcs from 25-75 deg up, heading anywhere
  but upward (sporadics: no radiant; later the same day x3 longer, 18-60 deg, and thinner: x0.7, the stars' steeper edge; then quicker and fainter: 0.15-0.45 s, afterglow 0.35, mag 1-4.5; the user), mag -0.5..3.5, greenish white, the stars' width across, each
  point of the path glowing 0.6 of the flight after the head passes; the stars' eye limit and gain.
  Cost: within noise (fire_look 1440p, with one in view and without). Shots debug/fire/v2/met*.png.
- 2026-12-20 (the user): the camera's FOV 103 deg across on 16:9 (Valorant's fixed view; the common
  shooters' 90-106): fov_y 70.53 in all 43 courtyard scenes (was 75, ~107.5 across) and world.odin's
  CAMERA_FOV_Y (the default; lights.odin's light picking uses the same). Hor+: wider screens more across.
- 2026-12-20 (the user: "Port the textures"): house2's looks (courtyard/house/fit/house2.json, the
  Shapeshifter Module's) in NME: src/scene/faces.odin reads a house file's looks block (colour over
  the scene's, the library surface with its set, under/ground/mirror) and packs the surfaces after
  the materials as the solid ones; vis.z now carries the shape met (bits 8..23, material in 0..7);
  a pass of its own, scene_faces (lib/faces.slang: end_grain, knob, planks, bars, glass, stones,
  limewash, shingles, in the prototype's frame as the preview's), writes albedo, roughness, bumped
  normal and the relief's sun share per pixel; scene_shade reads them. Glass opaque (see-through since E6),
  ~paint (far only) not ported; WoodPlanks has no colour in the looks or the scene: grey.
  Cost (town_cycle_40, dusk_street, 1440p, white house as house2): flat 6.64 -> textured 8.28 ms
  (scene_faces 1.57, shade +0.12). Inside scene_shade the code alone had cost 0.7 ms on every pixel
  (5.79 ms shade), hence its own pass. stones.glsl: its 9 points found once a pixel for all 9 height
  taps (1.71 -> 1.05 ms, same picture); limewash.glsl: zero-strength and faded parts skipped (exact).
  Per surface (alone): stones 1.05, limewash 0.49, shingles 0.46, planks 0.32, the rest ~0.1.
- 2026-12-20 (the user: the preview's colours in the scene): the house materials without a look
  colour take the preview's (shapeshifter/preview/make_preview.py's PAL, the check views'): Plaster,
  Wood, RoofTiles, Stone, Brick, DoorType1_2, RustedMetal, WindowBlue1/2, LogEdgeWeathered, and
  WoodPlanks (new: Wood's), in the 38 courtyard scenes with houses. The rest still differs by the
  light: the preview's fixed light, no curve (about 0.7 of the albedo on a sunlit wall); NME's
  mid-day at the eye's key +1 EV through AgX (wood shows (190,138,104) where the preview's is about
  (120,65,30)); and the glass: opaque here, the preview's shows the dark inside through it.
- 2026-12-21: the textured town, full-screen flyby (the file's 40 s walk loop, two laps, 2560x1440,
  town_cycle_40 with the white house as house2: ../courtyard/_bench_new.json, since deleted): GPU 6.84 ms average
  (scene_faces 1.00, scene_shade_gi 1.95), CPU frame p50 6.78, p99 8.08 ms (146 fps); the static
  dusk_street view, the worst for the faces, 8.41 ms (scene_faces 1.61). debug/_flyby_textured.profile.txt.
- 2026-12-21 (the user: far mode; stones lit wrongly; shimmer far away):
  - Stones on the shaded side: the sun on their bumps where the flat wall faces away from it (scene_shadow
    leaves such faces unshadowed, their flat normal had kept them dark): scene_shade now fades the sun
    out by the flat normal (smoothstep 0..0.05 of n.l) for the face surfaces, and the lamps' light the
    same way for every bumped surface (lights_direct's ng). Not the GI.
  - Shimmer: the face surfaces' footprint now stretched by the slant as the ground's (scene_faces);
    shingles.glsl fades its gaps, butt faces and their shadow into their mean share once under a few
    pixels (the rest unchanged near). Far roofs' frame-to-frame change (2 cm step, 45 m): 3.09 -> 1.31.
    What still shimmers is the beams' own edges (geometry, no anti-aliasing).
  - (Removed 2026-12-27, the user: the engine's own far pictures took its place, COST_FOLLOWS_SIZE.md.) Far mode: each house file's far version (shared/gen/house_far.odin: 478 -> 287 shapes, 328
    painted pieces) as a prototype after the near one; world.far_update swaps an instance beyond
    NME_FAR_AT (30 m to its bounds; back inside 28 m); off by default since 2026-12-21 (the user), NME_FAR=on; scene_faces paints the
    pieces (paint.glsl, the ~paint look) with an exact skip of those too far to show. Flyby (two
    laps, full screen 1440p): far off 6.89 ms, far on 7.03 (scene_faces +0.15, outline -0.04): the
    shapes it saves cost NME little (raster visibility), the painting more. Smoother beams far away.
- 2026-12-21 (the user: shading and GI cost vs impact): parts measured by switching each off (temporary
  levers, removed), the flyby (one lap, full screen, _bench_new.json, day), GPU ms:
  - scene_shade_gi 2.05: its floor (read vis, write, eye map) 0.42; the ground's setts surface 0.64;
    reading the GI (gi_read) 0.50; the rest (sun, sky, specular, materials, the faces' read) ~0.5;
    lamps 0 by day.
  - GI 2.06 in all (28% of the frame): gi_cells 0.76 (its rays' march ~0.6, the sun test at their hits
    0.12), gi_filter 0.45 (radius 2: 0.15, 0: 0.04), gi_read 0.50, gi_gather 0.17, smooth 0.12, mark 0.06.
  - Impact, dusk_street at rest (1600x900, 120 frames): GI vs the open sky's light: 3.4 levels mean,
    8.8% of pixels > 8 levels; filter radius 2 or 0 vs 4: 0.35 / 0.43 levels (its noise shows only
    moving: not measured). debug/_part_*.txt, _part_gi_vs_sky.png.
- 2026-12-22 (the user: "Make the fixes", the three from the parts above): the flyby 6.99 -> 6.51-6.64 ms
  (one lap; old and new back to back; debug/_fix_old.txt, _new, _final, _final2):
  - The GI's smoothing 0.46 -> 0.11 ms: the texels' plane test without rebuilding their rays (a texel
    keeps its place along its pixel's unnormalised ray: 0.39), read as a texel buffer (0.32), radius 4 -> 2
    (0.11). In motion against 256-ray references (7 walking frames, sun and house shadow) radius 4, 3, 2
    and 0 are equally near (mean 1.44, 1.43, 1.43, 1.42 levels); frame-to-frame change the same.
  - The GI's read in scene_shade: the same plane test and texel buffer: the pass 1.99 -> 1.91-1.99, near nothing. The 12-texel
    fallback costs 0-0.15 (kept); what is left is the four texels' reading, ~0.35.
  - The setts in a pass of their own (as the houses' faces): no gain (0.69 + 1.43 against 2.0), undone;
    nor skipping the stone's noises in the joints and the dirt's on the stones (0.68), undone. Their
    ~0.65 ms is the formula's own work (up to 11 noises a pixel): less only by fewer or simpler layers.
  - Same picture but for the radius: differences within two identical runs' own (the GI's noise).

## E4: haze and mist (2026-12-22)

The user: "distant houses fade into the air, with mist lying low over the street in the morning or at
night". `../shared/effect/fog.glsl` (formula), `src/world/fog.odin` (values), drawn at the end of
scene_shade's pixel and over the flames in fire_march. Off unless the scene file (or NME_FOG) asks.
- Two layers thinning with height as exp(-y / height), their depth along the ray in closed form: no
  march, nothing kept between frames. Given as visibility V (extinction 3.912 / V, Koschmieder).
- Haze takes the sky's colour at the horizon behind it (light.slang's sky_air, split from sky_seen), so
  far houses fade into the sky there is, day or night. Mist: the sky's mean light + the sun's or
  moon's through a Henyey-Greenstein phase (g 0.6: a droplet's ~0.85 spread by many scatterings).
- Order: the haze behind the mist, the mist, the haze before it, split at the mist's mean seen place
  (one mix of the two by depth had drawn a seam at the horizon from above).
- The sun reaches only part of the mist between the houses: its share over the whole ground from 32 x 32
  CPU rays once a change of sun or height (sun 6 deg: 22%, 40 deg: 67%). Without it the shaded street glowed.
- The eye: a sky pixel's alpha 0..1 is what the air hides (the Milky Way dimmed by it, W&M's
  saturation as on the houses: a blue strip had shown at the night's horizon).
- Scene file: `"fog": {"haze_visibility": 2000, "haze_height": 60, "mist_visibility": 80, "mist_height":
  1.2}` (metres), read again while running; F1 levers; run_town.bat mist | morning | haze.
- Cost at 1440p, the flyby, with the light balance below: +0.53 ms in all (6.49 -> 7.02; scene_shade_gi
  1.88 -> 2.38), haze ~0.35 and mist ~0.15 on two fixed views. The first version had measured +0.18 on
  one pair of laps. Moving the constants to the CPU (fog_phase) changed the time little (2.41 -> 2.38);
  the haze's sky_air a pixel is the likely rest (a table by azimuth would replace it: not tried).
  Off: none, the night picture the same.
- Not in it: the mist's dimming of the skylight on the ground.
- Light balance (same day; the user: the haze "multiplies light, instead of absorbing it partially"; true:
  the shown light had gone up 6% by day, ~42% at sun 6 deg, 40-69% at night). Three leaks closed:
  - the haze took the horizon sky's full brightness (towards a 6 deg sun 30x a sunlit white card): now at
    most what air lit by the sun and sky it gets can show (fog_air_light);
  - surfaces kept all their sunlight: now dimmed by the haze (light block, so the GI too: 13% at sun 40
    deg and 1.5 km, 46% at 6 deg and 2 km; half of the scattered part comes back as sky light) and by
    the mist over each point (fog_sun); 10% of what haze scatters and 2% of the mist's is absorbed;
  - the forward-scattered share (g^2: 49% haze, 72% mist) counted as let through and shown again: once now
    (delta scaling). The mist between houses gets only the sky open to it (CPU rays, with the sun's share).
  After: day +1%, sun 6 deg +19-23% (white mist over dark shaded cobbles), night +5%, moon +18%; pixels at
  white fewer than without fog. The exposure is not adapted to it.

### The near grid (2026-12-22)

The user: fog's benefit "comes mostly from the play of sunrays and projected shadows, scattered light
around light sources (campfire)"; if not cheap, back to the plain one. It is as cheap: kept, on with fog.
- `shaders/fog_grid.slang`: 160 x 90 columns, 48 cells out to 100 m (as Assassin's Creed 4's, Wronski
  2014), one pass: a ray to the sun or moon and to each light in reach a cell, added up from the eye out;
  a pixel reads one place. Each frame alone: no blending with the last one, nothing lags. Past 100 m the
  closed form. The haze's sky colour is kept a column (no sky lookup a pixel).
- Found on the way: cells longer than the mist is deep drew rings from above (a pixel now takes its share
  of the cell's mist, not of its length, ending at the ground); the sky by the fire turned blue (its alpha
  held the fire's share or the haze's, now both packed); no rays behind the farthest surface of a column
  (0.55-0.66 -> 0.34-0.45 ms); fewer rays in thin air saved nothing (a warp waits for its slowest lane);
  48 cells for 64 look the same (mean 0.1-0.4 levels), 0.75 -> 0.60 ms at night.
- Cost at 1440p: the day flyby 6.57 -> 7.04 ms, +0.47 (the closed form alone: +0.53; grid 0.30, the rest in
  the shade pass). The campfire under a full moon +0.83 (flat +0.5): the moon's rays ~0.4, the fire's ~0.16.
- Walking in 5 cm steps the mist is as steady as the flat one (1.67 against 1.72 levels, 8-pixel blocks).
- NME_FOG_GRID=off. Not in it: the flames' own fading still by the even mist.

### Clear rays, thin mist (2026-12-22)

The user's F12 shots: vertical "walls" of mist sliding one way, circles round the fire, thick mist with
barely visible rays; wanted (RDR2's Roanoke Ridge): clear rays, the near and middle scene readable.
- Walls: the mist's drifting patches varied over the ground only, so each was a column: removed. With the
  camera still, 6 s apart, the mist no longer changes (mean 0.25 level).
- Circles: the sky's alpha held two shares (hidden by air, the fires') in too few steps. Now the hidden one
  is the half float's octave (8 levels, dithered), the fires' its 1024 steps (scene_shade, eye_apply).
- Rays: the mist's sunlight was shown only by the part off the light's way (28%); now all of it, at
  FOG_MIST_G_SEEN 0.75. The surfaces' balance above is unchanged; towards a low sun the air is brighter.
- Presets thinner and taller: morning 5000,60,500,10, night (mist) 5000,60,300,6 (thicker again the same
  day, below); haze unchanged. F1 steps
  widened to match (mist to 1000 m, height to 15 m).
- The sky's hidden share is now the air's share of the light there (was of the depth): thin air no longer
  turned the night horizon blue.
- Cost at 1440p: day flyby +0.56 to +0.79 ms over three laps (off 6.46-6.58; laps differ by ~0.2),
  campfire under the full moon +0.79 (6.56 -> 7.35, before the horizon fix). Fog off: the night picture
  is identical, pixel for pixel. 5 cm steps: 1.63 against the flat fog's 1.61.

### Rings facing the sun, thicker night (2026-12-22)

- The user, on the night sweep: "only the first row looks like fog": run_town.bat mist = 2000,60,60,6.
- The user: "moving circles visible on the fog during the day scene flyby, when the camera is facing the
  sun". The edges of the houses' shadows in the air: a grid cell was all lit or all dark, so an edge jumped
  from one distance to the next, rings round the eye that move with it. Found by drawing the air alone on
  black surfaces, high-passed x50 (the walk at 33.8 s).
- Now fog_grid asks the sun at every second cell's far end (half the rays) and halves the stretch between
  two that differ, up to 4 times while its sunlight still shows (as exposed, 0.0007): fine towards the
  sun, none by moonlight. The edges are shared out among a group's 64 columns (one with six had kept the
  others waiting). Ripple on the houses in the air alone 0.36 -> 0.17 levels (the plain fog's 0.20).
- Left: an arc of about half a level on the day's plain wall, as strong as one there without fog.
- Cost at 1440p: day flyby 6.57 -> 7.37 ms, +0.8 (grid 0.46, was 0.29); campfire 5.97 -> 6.40 without the
  moon, +0.4, and 6.49 -> 7.38 with it, +0.9 (grid 0.47, was 0.56); morning street, facing it, grid ~0.7.
  Tried first: 48 rays and a search in each cell, grid 0.80 by day, 1.54 at night.

### No blocks, stronger rays, simpler (2026-12-22)

The user: a "blocky aura" round lights from afar, the same blocks on the morning's rays, rays "still less
pronounced than desired", and no growing cost.
- The fires' and lamps' glow is out of the grid: scene_shade's fog_glow, a pixel's own, in closed form by
  angle (3 steps). No rays, so a light behind a house can glow a little before it, within its reach (shadows since, below).
- The grid is the sun's rays only: 128 x 72 x 32 (was 160 x 90 x 48), 2 halvings an edge, then
  fog_smooth.slang (1 2 1 both ways, 0.03 ms). Past 100 m both layers as one step (fog_far).
- (Removed the same day, below:) by day the sun's light in the mist is wider and stronger than real (FOG_RAYS 2.5, FOG_RAYS_G 0.6): as
  bright at the sun, 2.7x 30 deg from it, 4x at 60. The moon and the fires as before.
- Cost at 1440p, one run each: day flyby 7.37 -> 7.27 ms (without fog 6.57), campfire without moon 6.40 ->
  6.48 (5.97). What is left is mostly the pixels' own part (~0.35 ms).

### Fog by the physical model alone, the moon in it (2026-12-22)

The user, after a try at RDR2's rays by hand (sunlit mist x5, shaded mist x0.3, the picture 1.5 EV darker):
"For fog no manual compensation is required." All of it removed, and the first boost (FOG_RAYS 2.5) too: sun,
moon and fires go through the same model. The three rules the user set, and how each holds:
- Sources are brightest without fog: sky, sun, moon and flames times what comes through. The moon's disc is
  drawn under white (MOON_DISC_MEAN), so its dimming follows a curve from its light over its drawn size
  (fog.grid.z), never over its clear value, never under the glow before it (eye_apply, p.eye.z).
- Less light in fog than without: per optical depth tau, exp(-tau) comes straight through, 0.98 of the rest is
  scattered on, mostly forward (HG 0.75), 0.02 absorbed. Straight and scattered forward together: 0.96 at
  tau 0.5, 0.89 at 1, 0.72 at 2. New: the mist takes its part of the lamps' and fires' light on the
  surfaces and in their own glow (fog.haze.w), and of the sky's light (as the haze did).
  A picture can still be brighter than without fog where it was dark: light bent towards the eye.
- The same shadows: fog_grid asks the sun or moon with the surfaces' own ray (trace_instances). The fires'
  and lamps' glow too (the user: "yes, do so"): fog_lights.slang writes a 64 x 64 map a light of how far its
  light gets (the surfaces' shadow rays), fog_glow reads it at the 4 ends of its steps. Night campfire, 1440p,
  one run each: 6.61 ms (5.98 without fog), of it the shadows 0.13; 10 reads a pixel had cost 0.40 for the
  same picture (at most 6 levels apart, on 0.04% of one view). Not so past 100 m (the town's mean share in the sun).
- The stars overhead in 8-10 m of mist are right: straight up there are only those metres of it.

### E4: GPU particles, the campfire's sparks (2026-12-22)

- ../shared/effect/sparks.{glsl,json,odin}, shaders/sparks.slang. No store: where spark k is follows from k and
  the time (nothing on the CPU, no lag). A thread group a spark draws its streak over the shaded frame, hidden
  by what is before it, dimmed by the fog; no pass over the screen. No light of its own (one light a fire).
- Measured on the user's clip debug/fire/ref2 (its first 30 s, 1 px = 1 mm): a spark moves ~1.15 of its streak a
  frame, so its shutter is ~1/35 s (1/60 had been assumed). Pops (the user: "when an ember pops inside the
  flames, it releases a spark stream for a fraction of a second"): big ones at 14.2, 17.2 and 26.2 s, ~6 small;
  100-200 sparks, past the flames in ~0.13 s, over in ~0.4 s. So: 96 calm turns of 1.6 s, 70% born, 2.4 m/s;
  a pop every 3.3 s of up to 280, mostly small, poured out in 0.25 s at 4.8 m/s from one place, then drifting.
  The calm speed is set over the clip's median streak (the user: "they should rise faster"). Size (1 mm) and
  temperature (1280 to 1000 K, glowing char) are not measured; the colour by eye to the clip's.
- With it campfire.json's flames ~14% faster (rise 1.65, churn 5.1, spot_churn 11.4; the user: "just a bit"),
  in every scene.
- Brightness: Planck at that temperature, shared out over the pixels a streak covers; the fires' own exposure.
- Cost: 0.029 ms (the preview, close, 1440p, the mean over 10 s with its pops).
- A fire has them by `"sparks": "../shared/effect/sparks.json"` in the scene file: since 2026-12-23 (the user:
  "add them, but make the number of pops rarer") all 25 town scenes with the campfire and their generators;
  a pop every 8 s now (the clip: about every 3). Saving sparks.json redraws.

## E4: the glow in the air close to a fire (2026-12-23)

The user, of the fog's glow round the campfire: "a real feel of heat ... very subtle and only at close
distance", "no double-work when fog and maybe other light scattering in the future is present".

- Thin smoke round the light, `(1 - r²/R²)²` of its density, lit by it: over the light's 1/r² that has an
  exact sum along a ray (one arctangent, no steps). `../shared/effect/glow.json`: density 0.0018 /m, radius
  1.6 m, all of it within 1.5 m of the eye, none past 4.4 m (then no cost; the user, of 6 m: "more subtle and translucent ... only closer to fire"). A fire has it by `"glow"` in the scene
  file; since 2026-12-23 all 25 town scenes with the campfire and their generators.
- No double work: the mist's density is taken off it on the CPU (lights_pack), so where the mist is thicker it
  adds nothing and is not worked out (mist 60 m: the same picture to the level). Another scattering air later:
  taken off in the same place.
- In fire_march, half resolution, behind the flames; its shadows from the fog glow's map of the light
  (fog_lights, only the lights with a glow when there is no mist).
- Cost at 1.7 m, 1440p: ~0.13 ms (the map 0.02, fire_march +0.065, eye_apply +0.045); nothing in mist or past 4.4 m. Tried first:
  the fog's stepped sum at full resolution 0.57, the exact sum there 0.23.
- Only added, the same everywhere: it has its own half of fire_march's image (under the flames'), at its light's
  own exposure (lights.air z), and eye_apply adds it to the finished picture. In the pixel's own light it had
  dimmed the sky behind it (the fires' share exposes the whole pixel) and gone grey over dark ground (the night
  step's colour fade). Lamps can have one the same way.
- Walked in from 4.5 to 1 m (debug/fire/glow_walk.png): it grows steadily, orange over sky and ground alike.
- In real life most of such a halo in clear air is made in the eye or lens, not the air (the shelved glare
  veil, E4a, was that); this is the smoke's part, chosen as the look to have.

## E4: the campfire by day (2026-12-23)

The user: "the fire during day should be clearly visible, as in the video, just smaller and with less overly
bright areas inside the flames compared to night". It had stood as dark smoke: 12 cd (a small, dim measured
fire) spread over 1.45 m of nearly solid flame, 1/180 of what soot that hot gives.

- `campfire.json`: soot 1300-1820 K (was 1000-1900; the top no longer too cool to glow), `dense` 1.2 (was 10:
  see-through), `intensity_cd` 700. The start's log prints what the soot gives by its temperature and density
  beside `intensity_cd` (678 against 700): keep the two near each other, or it blocks more than it glows.
- The check: mean over the flames ~1,700 cd/m² (sunlit street ~5,000, open shade ~300-1,300: plain in the
  shade, paler before sunlit paving); at 2 m 175 lux, 0.2% of the sun's 75,000: seen, but lighting nothing.
- Is 700 cd too much? Measured hearths (Hoare 2025, EXARC, 1 m wide, seven woods) give 6-57 lux at 1 m, no flame
  heights given. By the flames' area it is not: at our 1,700 cd/m² 57 cd is a flame of 0.034 m² (~30 x 11 cm),
  ours is 0.41 m². A candle (1 cd, Unity HDRP's table, over ~3 cm², an estimate) is ~3,000 cd/m²; an Unreal
  article gives its flames 3,000 (dev.to/taku25, its author's pick), another developer's bonfire 10,000-50,000 cd
  (itch.io, no source). Kept.
- EmberGen (docs.jangafx.com): no physical unit for a flame's brightness; flames added over the picture, blocking
  nothing behind them; the light they throw on the smoke a separate slider.
  Blocking nothing tried on ours by day (`opacity` 0): no gain, the flames already block little; before sunlit
  paving a touch paler (the paving's white comes through whole). Not kept. Unreal practice: the flames' material
  undoes the camera's exposure (EyeAdaptationInverse), the same brightness day and night.
- By night the same picture as approved, to 1 level of 255 (the user: "restore the same look at night as before"):
  `fire_look_weight` (world/fire.odin) weighs the fires' light and flames at the source to a fire of FIRE_LOOK_CD
  (12), 1 by day; and the flames take campfire.json's `night` values (the approved ones: few white-hot spots in
  cooler flames), blended in at dusk (`fire_night`). A display step, not physics. In between the drawn flames have
  an exposure of their own (`fire_flame_gain`, FIRE_FLAME_KEY). Tried first: the weight in eye_apply, per pixel: a
  hard edge to the lit circle, all the mist orange; one set of values for both: no white spots by night.
- Cost: none (night, close, 1440p: 7.33 before, 7.39 after: noise).

## E4: the logs, burning by day (2026-12-23)

The user: "the underlying logs are now completely black at day, which is wrong as they are hot,
reddish-orangish at places", their clip youtu.be/urTHtxFyxrw from 0:30; "absolutely not more expensive".

- `../shared/surface/char.*` redone: black char in ~1 cm blocks with dark cracks (the old ones, cut 4 mm deep,
  mirrored the sky: white lines by day), pale ash in patches on the outer side, brown wood at the foot
  (`wood_height`), glowing red to orange up from there (`glow_height`), most on the side facing the fire. That
  side is found without the fire: leaning logs' undersides are their inner sides (normal down).
- The hottest glows ~600 cd/m² by day (soot at ~1,280 K); by night ~0.2 as approved (lights_pack: the fires'
  weight squared). A texture: the fire still has its one light.
- 8 logs of 10-13 cm, nearly round (were 10 of 6-9 cm); the teepee and the flames as high as before.
  `courtyard/make_town_bonfire.py`, written into the 27 scenes by debug/fire/v2/swap_fire.py.
- Cost, old and new in turn, 1440p by night: the logs filling the view 9.40 -> 9.16 ms (scene_shade 1.94 -> 1.85),
  from 3 m 6.74 -> 6.77 (noise). The patches are two bent waves in place of a value noise; the blocks' search is
  skipped where they are too small to see.

## E5: the upscaler (2026-12-23)

The scene drawn smaller than the frame, its camera moved by a part of a pixel each frame (Halton 2, 3), and built
up over the frames into the whole picture. After AMD's FSR 3.1 (MIT; the licence is in `shaders/lib/upscale.slang`):
its kernels, weights, history clamp and sharpening. Three passes in place of its eight, as NME knows what FSR guesses:

- `upscale_prepare` (drawn size): where each pixel's point was the last frame (the exact point, moved objects
  included), whether it was seen then (shape ids), whether the same lights reached it (the shadows' bits). Flames,
  sparks and shooting stars are known too and keep little or no history.
- `upscale_blend` (frame size): this frame's nine pixels into the history.
- `upscale_sharpen`: RCAS and the dither.

It works on the eye's finished picture, so it needs no exposure or tone mapping of its own. `src/world/upscale.odin`.
The town's default since 2026-12-23, at 85% (the user: "100% is still a notch cleaner in very far small details"); `NME_UPSCALE=off` for
measuring without it. F1 menu: Upscaler (off, plain stretch, FSR 3.1 for NME), the drawn size, sharpening. Scripts:
`NME_UPSCALE=fsr|stretch`, `NME_SCALE`, `NME_SHARPNESS`. At 100% it only smooths the edges.

GPU ms, 1440p, GTX 1070:

| | full size | 67%, upscaled | of it the upscaler |
|---|---|---|---|
| night, at the fire | 7.38 | 5.07 | 1.44 |
| day street | 7.68 | 5.77 | 1.42 |
| day walk (moving) | 6.84 | 5.40 | 1.52 |

Lag, measured: walking, houses stand within 0.12 pixels of a still picture of the same moment, the paving within
0.17. The moon switched off: right in the next frame. A shooting star leaves no trail. The bounced light (GI) keeps
its own pace.

Found on the way: 1440 x 0.667 made a width of 1708 for 1706.7, the picture squeezed by up to 0.7 pixels: the width
is now rounded up and the frame met inside it. Edges and stars trusted without a limit held the moon's light for
over 20 frames: a change of the scene's light (`relight`) now holds every history to the new frame.

The user's find, the same day: flames and sparks left ghosts on the sky. The open sky's history is trusted whole (for
the stars), and nothing told it of the fire. Now a pixel a flame or spark was over is held to the new frame for 6
frames more (sky and house edges alike), and sky inside the fire's flickering glow in the air is not trusted that way.

Faster with the same picture (2026-12-23, the table above is from before): 1.44 -> 1.24 ms at the fire. The last
frame's shapes in 8 bytes a pixel, were 16 (prepare 0.55 -> 0.41); fewer sums for the same filter (blend 0.62 -> 0.57);
texture reads for image reads (sharpen 0.27 -> 0.26). Largest difference in a night walk 4 levels of 255, mean 0.02. What is left is
mostly memory traffic (sharpen: 0.17 of 0.26 only reads and writes the frame) and the filter itself. Tried, no gain: a
plain copy to the screen in place of the blit (0.21 ms either way).

Lag from reading the input to the picture done on the GPU (1440p, night at the fire, no vsync; the screen's own time
comes on top): full size 21.6 ms, upscaled at 67% 14.5. The upscaler holds no frame back; the gain is the shorter
frames. Built the same day: `frame_begin` polls the input after its waits for the GPU, was before them: 9.8 ms upscaled
(measured with a probe, since removed).

The firelight's flicker had been damped by the history: the paving by the fire swung by 4 levels where the full picture
swings by 16, about 2 frames late. The fires' strength and place are known in both frames, so the history is brightened or
dimmed by them before it is used: per pixel from the light's two places and the fires' share of its light
(`lit_by_fire`, through the display's curve: `relit`), and the glow in the air by its own change (`fire_march`, in the
glow's alpha). Now 13.4 of 15.6 levels and 0.6 frames late, the glow in full and at once. +0.14 ms at the fire
(the upscaler 1.37 ms there, the frame 5.0); nothing where no fire is near.

Exact edges tried and removed (2026-12-23): the way without history, each edge pixel mixed by how much of it each
shape covers, shapes thinner than a pixel drawn a pixel wide and mixed down, the sun's shadow edges alike. Smooth in
stills for +0.8 ms (day street 7.70 -> 8.47), but the user: "half-anti-aliasing", too much shimmer left in motion
(it works on each frame alone; lines inside surfaces, thin shadows and the fires' shadow edges stayed raw).
Full-size anti-aliasing is the upscaler at 100%: night fire 7.38 -> 9.32 ms, day street 7.70 -> 9.48 (prepare
0.9-1.0, blend 0.6, sharpen 0.26). Proposed, not built: extra rays only in the pixels without a history (NVIDIA's
adaptive temporal anti-aliasing, 2018).

Cheaper again (2026-12-23, the user: likes the anti-aliasing at 100%, not its cost): 1.77 -> 1.47 ms at 100% on the day
street (prepare 0.92 -> 0.64, blend 0.59 -> 0.57, sharpen 0.26), at 67% prepare 0.29. `scene_shade` has what a pixel shows and
what lights it at hand and leaves it in 8 bytes (`note_of`, lib/upscale.slang), read as this frame's and again as the
last one's; `upscale_prepare` had fetched 16 bytes five times over from a buffer (storage buffers pass by Pascal's near
cache) and written it all once more. Inside a surface one of the last frame's four pixels is met, and five of the nine
neighbours. The picture: night fire at most 7 levels off, a night walk 0.07% of pixels over 3. No gain: prepare and
blend in one pass at 100% (removed).

| frame, GPU ms at 1440p | no anti-aliasing | 100% | 85% | 67% |
|---|---|---|---|---|
| day street | 7.70 | 9.22 | 7.39 | 5.45 |
| night, at the fire (moon on) | 7.38 | 9.21 | 7.09 | 4.92 |

85% (new in the menu) looks as 100% does in stills. The paving has no anisotropic filter: `scene_shade` gives it one
round footprint, the pixel's width stretched by the slant to the power 0.25, where the true one is far longer along the
view (20 m off: 2 by 23 cm, 3.6 used). So between about 12 and 40 m its rows are finer than a pixel is long and beat
(moire) without the upscaler; over the frames its part-pixel moves average along the whole footprint, as an anisotropic
filter does.

## E6: one material on any shape (2026-12-23)

Step 1 of the plan (materials, then see-through glass, one real room, indoor light, the eye indoors). There had been
three routes: the paving (setts, the ground only), the campfire's solid surfaces (char, rock) and the houses' looks (face
surfaces, houses only). Now one entry, the same keys in a scene file's "materials" and a house file's "looks":
`albedo`, `roughness`, ... and `surface` (a library surface's name or file), `set` (its keys changed), `under`, `ground`,
`mirror` (src/scene/faces.odin). Packed in one layout by shared/surface/material.odin (the hand-over's "shared glue"; the
module's preview, in Python, does not use it yet).

- Boxes, props and shapes added while running take every surface, in their own frame (it moves with them), each its own
  random choices. Round shapes: the side unrolled into a flat face, x round the axis (a seam at the back; it pinches at
  a ball's poles). The setts lie on any face too; the ground takes any surface (setts still in scene_shade, the rest in
  scene_faces).
- Not yet: char and rock go by the place in the world, so they would slide over a moving object; boxes next to each other
  don't share one run of stones; the bounce light sees a surface's base colour (the setts' mean).
- Checked: the fire view identical; the day street as far from before as two runs of one build are from each other (the
  GI's noise, ~2.7% of pixels over 3 levels). Day street at 85%: 7.39 -> 7.40 ms.
- The town's plain walls, crate, column and boxes keep their flat colours (the user, 2026-12-23: "Keep it flat").

Step 2, see-through glass (2026-12-23): `scene_faces` lists the panes' pixels, `scene_glass` (run on that list alone) finds
what is seen through them and off them, `scene_shade` adds it to the glass's own haze and glint.
- Through: one ray in the pane's own house, x the measured tint (34% through). The room is lit by its pane as an area
  light plus a fixed share off its walls (`BOUNCED`); out by another window: the sky or the street. A lamp in a room, objects
  in it: steps 3 and 4.
- Off it: Fresnel x the sky, the street or the houses opposite as plain boxes. Exact rays there had cost 0.53 ms of the
  pass's 0.59 for the same picture.
- Behind panes that stand out of their wall the generator left the wall whole: now cut (`House_Opening.open`, set by scene.odin
  for glass less than 0.3 m out). A bay's pane keeps its own small room. The windows' light panels (props with
  `facing`) stood behind the glass: left out while they give no light.
- Cost: scene_glass 0.06 ms on the day street, 0.04 at the fire; the frames 7.39 and 7.02 ms at 85% (before E6: 7.39, 7.09).
- Haze and veil (2026-12-23): the haze's 0.15 had all been sent back at the viewer, a milky coat in the sun. Haze is the share
  of the light passing *through* that is scattered (ASTM D1003): 0.15 of what comes through is now spread evenly over the
  room's mean (no measurement for such glass found; the user: 15% or more). `veil` 0.085 (~5% of the light on it, the user's
  pick) goes back: the most their photo of an old leaded window allows, its darkest panes 4-5% against the stone at 40%. The
  reflection counts both faces, the back one through the tinted glass twice. scene_glass 0.065 ms.
- The black strip by day where House2's stone part meets its timber part was a real slit between the two, 17 cm wide and
  over 3 m deep: closed in step 4.

Step 3, one real room (2026-12-23; the user: the white house, coloured as the others, its ground floor's empty room):
- The white check house (`house2_white.json`) is out of the town's day-cycle scenes: House2 with `"inside":
  "house/fit/house2_inside.json"` in its place, a prototype of its own (the white card stays).
- An inside file: `doors` (an opening's name: degrees swung in), `materials` (as a scene's), `props` (as a scene's, in the
  house's frame). The props are shapes of the house's prototype, so its panes show them; the bounce light meets them too.
- An open door (`../shared/gen/house_doors.odin`): the wall and the beam behind it cut, the leaf 4 cm thick, its knob turned with it.
- The hall: 7.1 x 4.2 m, floorboards, 5 joists, table, 2 benches, chest, shelf, barrel (32 shapes).
- Cost at 85%, 1440p: day street 7.40 -> 7.58 ms (one more textured house), the fire 6.98, standing in the room 8.14.
- Left for step 4: no light through the panes, leaked light along the ceiling and posts, the room by night lit as the
  street. For step 5: by day it is near black at the street's exposure.
- The house's braces showed through on the inside of the walls (fitted 22 cm deep, the walls 20): cut in step 4.

Step 4, indoor light (2026-12-23):
- House2's window frames were one solid board right behind each pane: cut into two stiles and two rails
  (`house_window_board`, `house_window_frame`), so light and the view pass.
- Daylight through the glass: the sun's shadow rays and the bounce light's rays pass a pane (a shape with `core` =
  GLASS_CORE; `GLASS_THROUGH` in lib/march.slang), x the glass's tint each (at most two counted). The lamps' own shadow
  rays, the fog's and NME_SOFT's still stop at it.
- Dark by night: `light.room` is the box of the room with an open door (the first in the scene only). Within 3 m of it (9 with
  a fire in it, its bounce fading in over the last 3) the GI runs for its pixels alone (ROOM_FLAG); from further it gets no sky light at all, also with the GI switched off by day.
- Leaks: the room's surface cells are kept apart from those across its wall (they had shared the street's light), its
  windows' and door's reveals with the outside ones.
- Cost at 85%, 1440p: day street 7.58 -> 7.84 ms, the night fire 6.98 -> 7.14, in the room by day 8.14 -> 8.50.
- House2 mended (the user), its outside kept: `../courtyard/house/fit/fix_house2.py`, which merge_house.py calls too: the
  slit closed, 60 braces that came through the walls cut flat inside them, a tip out of a window. Left: the back
  part's upright posts and a few corner stones, standing up to 10 cm into the hall.
- The hall's ceiling limewashed (a thin board under the floor band, albedo 0.8).
- The torch (`../shared/effect/torch.json`): the campfire's flame made small, 3.5 cd / 44 lm, one light, where the wall's X
  was. An inside file can hold `fires`. The fires' night weight is the brightest one's: a fainter fire keeps its
  real light up to what that one is shown at (`fire_weight`). By day it is lost against the sun's exposure (light_faint).
- Its bounce: the GI in the room, worked out from the flame's mean strength and shown breathing with it (`room_fires`),
  in the fire's own exposure. The room's window shows it from the street (scene_glass, no shadows).
- Its shadow rays test the room's house first, on the few shapes the GI meets (with the posts and window frames in the
  room, `indoors`), and nothing else where nothing else stands in the room; the sun's do the same: in the lit room at night
  13.6 -> 11.7 ms.
- Cost now: day street 7.92 ms, the night fire 7.42, in the room by day 8.45, by night with the torch 11.7 (its shadows
  ~3 ms of it).
- Open: the torch's shadow under itself is hard (its light one point); lamps' light stops at a pane.

Step 5, the eye indoors (2026-12-23):

- The room has its own level (`room_level`, world.odin), an 18% card as the scene's: the light through the doorway and the
  panes over what the room's surfaces take up (BRE's average daylight factor), plus the torch's. At noon 18 cd/m² against
  the street's 4290. No metering, nothing over time.
- The eye goes between the two by where it stands (`room_share`): from 1 m before the doorway to 1.5 m past it. By
  night the scene's level holds (the torch has its own exposure): unchanged.
- One level a frame: from inside the street is white, from the street the room is dark, as in a photo.
- On the room's level the torch counts again by day (1% of the light) and brought its shadows' 3 ms back: a room's lights
  that add under one display level (LIGHT_SHADOW_SHARE) now cast no shadow in it, their light kept: 11.8 -> 9.2 ms.
- Cost: the room by day 8.45 -> 9.23 ms (the torch's light and flame shown again), elsewhere none.

To do next (the user, 2026-12-23: "review and re-work two main performance drains ... the shadows and the GI. I'm not happy
with either"; a torch's shadow at 3 ms "absurd by any standard", its worth under 0.1 ms):

- Shadows at 85%, 1440p: the lit room by night 4.2 ms of 11.8 (the torch's 3.1, the moon's 1.1), the day street 1.2 of 8.0.
- A light bubble for the torch, as the campfire's 6 m (the user; tried 2026-12-23, `debug/torch_bubble.png`, not yet chosen):
  `light_range` 1.6 m (by the flames' heights) or 3.2 m (the same brightness at its edge as the campfire's); the lit room by
  night 11.8 -> 8.6 / 11.1 ms. NME_ROOM_BOUNCE=off: dark beyond it (the test). The user: 1.6 m with the bounced light,
  set. Against measurements (Medina-Alcaide et al. 2021's radii, where a lux meter on the floor read 0: a look's guide, not
  physics, as to-do 7 found): torch 2.5-3.0 m, hearth 3.3, grease lamp 1.6. So 1.6 m is a lamp's reach; one edge of 0.4 lux
  for every light gives torch 3.0, hearth 2.8, lamp 1.2 and the campfire (as shown, 12 cd) 5.5 m (now 6).
- The global light and shadow setup (the user: "global, ready to use", tweaks per scene only after it), its first part BUILT
  2026-12-23. For every light, from its kind, strength, colour and place alone:
  - Reach (`lights.odin`'s light_radius): its direct light ends at 1/3 lux (LIGHT_EDGE_LUX), the bounced light alone beyond;
    30 m at most. `light_range` stands where given
    (now 0 in campfire.json and torch.json; courtyard_dusk's five lights, not in real units, keep 10 m by their own `range`).
    It replaces the 10 m of 2026-12-14. A lit window (off in the town now) will reach far less than its old 10 m: not looked at.
  - Shadows (`src/scene/lamp_maps.odin`, `shaders/lib/lamp_maps.slang`): each light that shines all round and stays gets a
    shape map seen from it: 128 x 128 texels of an octahedron, made for the whole way its flame moves, each test run to where
    the light is now. Looked up in `scene_resolve`; when every light in view has one, the three lamp passes are not run.
    Moving things: a list a lamp, anew each frame something moves (at most 255 shapes near one lamp).
  - The flames (the user: "use one rule", 2026-12-23): every fire at its real candela, all shown at the strongest one's
    exposure (a fainter one had kept its real light), their edge at 19.4 lux (FIRE_EDGE_LUX: the campfire's 700 cd at the 6 m
    of the user's photos): campfire 6 m, torch 1.9 m, candle 0.23 m. That is as seen beside the campfire; a candle alone in the
    dark reaches further (a grease lamp of 0.59 cd: 1.6 m, Medina-Alcaide et al. 2021): the exposure's to do, not the radius's.
    SINCE 2026-12-24 the edge is 10 lux (the user's pick; FIRE_EDGE_LUX): campfire 8.4 m, portal 3.0, torch 2.7, candle 0.31.
    The maze (1440p, 85%): a camp with 12 goblins in view 7.96 -> 8.03 ms, close to a torch 8.20 -> 8.07 (its fainter outer
    light to 4 m dropped with it). In the town the campfire now reaches the houses' walls (`debug/light_10lux.png`).
  - A flame's light is its own soot's (`intensity_cd` 0: its size, density and temperature, measured at the start): the candle
    (`shared/effect/candle.json`, new) 42 mm and 77 W as NIST's (Hamins et al. 2005), 9 mm wide (estimated),
    ~1700 K and ~1.9 ppm of soot: 0.99 cd against a common candle's 1. The torch 70 cd (was 3.5 by hand, a thin stick torch's;
    from the candle by the fuel its height burns, 6.5 kW: 85). The campfire keeps 700 (its soot: 678) and its look.
    `debug/one_rule_fires.png`: the room before, after, and a candle on its table.
  - The room's light (2026-12-23, the user: a torch in so small a room "a really awkward idea"): the torch off the wall
    (torch.json stays in the library), an iron holder with three large candles on the table, a light and a map each. Their
    direct light 0.23 m, "the rest lit by GI": for the bounced light the room's fires count as one, at the first one's place,
    with their whole light, past the radius too (room_fires, gi_common.slang). Three candles' direct light and shadows:
    0.01 ms; the night room 7.46 ms, of it the GI's passes 1.02. At the campfire's exposure the room is black
    (`debug/room_physical.png`), so indoors by night the picture is the light as calculated, 1 cd/m² as 1 cd/m² on the
    display (100 white), and nothing else (the user: "no other value and then I will adjust the exposure"): no night's or
    fires' exposure, compensation curve or night step (eye_apply, in by where the eye stands: room_share), times the F1 menu's Room
    exposure (ROOM_EV, NME_ROOM_EV; +5 stops, the user's pick by eye, 2026-12-24; +4 the day before), then AgX at the campfire's strength (without it the
    flames, far past white, stayed one flat yellow at any exposure). `run_town.bat room` starts there.
    For the bounced light they are 0.15 m wide together (ROOM_FIRE_WIDE): as a point, a ray meeting the wax under a flame lit
    a square of wall.
  - The candles' direct light past their 0.23 m, "added to the GI" (2026-12-24): gi_gather's room_fires_direct, a quarter of the
    screen each way, what light_irradiance's window leaves out, each candle's shadow from its shape map (made for the whole
    room now: 9.2 m, 1.8 MB, 0.42 s at the start, was 0.06), three steps softened by gi_filter: no ray, nothing counted twice (the
    bounce already took their whole light). By night, in the room alone. A wall 2 m off: 3.3 times the light
    (`debug/room_direct_gi.png`: before, now, from the back corner). Cost: gi_gather 0.17 -> 0.31 ms; the night room 7.46 ->
    7.68 at the doorway (eye_apply 0.39 -> 0.51: both pictures while they blend), 7.45 deep in the room (0.29: the room's alone).
  - To do (the user, 2026-12-24): the bubble shrinking with the surroundings' light, for every light source, by the rule that
    already leaves a light out (light_faint: under 0.5% of the eye's level on mid grey at 1 m): its radius the smaller of its
    own and where it adds that 0.5%, 1 m x sqrt(its share at 1 m / 0.5%). The campfire at a 40 deg sun (2.6%): 2.3 m, not 6,
    about 1/7 of the ground; by night unchanged. Now the radius is fixed (light_radius).
  - Its own holder: what stands in the middle half of its flame casts none of its shadows (the campfire: the 11 pieces that
    `lights_pass` had marked by hand; the torch: its head).
  - Rays still: spots, lit windows, orbiting lights, a house moved; the GI's and the fog's (light_skip, lights_pass: theirs).
  Cost at 85%, 1440p: a torch's lookup 0.10 ms, light and mask 0.07, for the lamp passes' 0.47-0.87; frames: day street 7.42
  -> 6.91, fire by night 6.60 -> 5.84, room by day 7.34 -> 7.13, by night 7.62 -> 7.57 (the torch's reach doubled there: the
  GI's cells 0.50 -> 0.77). The room's maps 0.6 MB, 0.06 s at the start. Pictures as by rays but for the torch's own head
  (`debug/lamp_maps_room.png`). To do: bounced light for any light in any room (rooms[0] alone now), the untuned test scene.
- IN TILES since 2026-12-27 (E7 step 5; what follows this item is the map as first built): the grid across the light is cut into
  tiles of 64 x 64 texels, in 8 levels round the viewer, each of twice the texel and twice the reach. Level 0, 10 cm, is the exact
  map as before, as far as 10 cm is a pixel (102 m at 1440p, by the picture's height and angle); from there on a texel lists the
  topmost shape at four points, a pixel or less apart, each still met exactly, and what no point hit is as at the nearest one.
  So each doubling of the distance costs as many tiles, and fewer shapes a pixel. A tile nothing stands in takes no memory; the
  others are one block each (texels, rows counted from the tile's corner, lists) in one pool of 32 MB or more. New ones are made in
  the background as the viewer moves (2 MB a frame sent), until then the next level is read; a jump, another light or a house gone: all
  at once, 40 to 160 ms. Panes count in level 0 alone.
  GTX 1070, 1440p at 85%: the town 4.74 -> 4.73 ms, 90 houses from 100 m 5.49 -> 5.27, memory (1080p) 24.9 -> 24-26 MB and 75 -> 46 MB; 112
  houses in 8 villages over 6 km (`run_town.bat hills villages`) 19.5 MB. Against the map before: three near views at most 3
  pixels; far houses 0.02-0.08% of the pixels, single ones, as bright. A flight at 120 m/s from village to village: 5.5 ms, at most
  7.9; its end as a fresh start there, to the pixel. By day 24 moving boxes as by rays but for 19 pixels.
- BUILT 2026-12-23, the shape map (`src/scene/shape_map.odin`, `shaders/lib/shape_map.slang`): the sun's or the moon's hard
  shadow without rays. A grid of 10 cm texels across the light lists the whole shapes that can shadow through each: empty
  (76%), closed below a height (6%), or 3.2 shapes on average, each three rows (a box's pairs of faces). Exact at
  any distance, so no cascades and no far map for the town: 12.8 MB, made in ~0.12 s at the start. Looked up in
  `scene_resolve`, which writes the pixel anyway (a pass of its own took 0.38 ms, most of it reading and writing vis).
  Cost at 85%, 1440p: day street 0.72 -> 0.18 ms, fire by night 0.97 -> 0.19, room by day 1.37 -> 0.11, by night 1.05 ->
  0.07; frames 7.96 -> 7.42, 7.36 -> 6.60, 8.57 -> 7.34, 8.57 -> 7.62. Pictures: at most 0.006% of the pixels differ (edges).
  NME_SHAPE_MAP=off: the rays (`scene_shadow`).
  Moving things (the same day): what moves or is added leaves the map for a list made anew each frame something moves, the
  same entries in a 64 x 64 grid over the moving things alone (`shape_map_moves`); its planes in the map are blanked, so only
  houses may close texels. 24 boxes and a rolling ball (NME_DEMO=boxes), 85%, 1440p: +0.03 ms; the sun's shadow in that view
  0.16 ms, by rays 0.55; pictures at most 0.003% of the pixels off. Room: 32768 planes (about 5400 boxes), 255 shapes a cell.
  Back to the rays: past that room, a house moved or removed, the light moved (the map is not remade: 0.12 s). The GI's and the fog's sun rays and the lamps' still search the scene.
- The "fountain" (a capsule as high as it is wide: no length, so `lib/hit.slang` divided 0/0 and never drew it) is out of all
  scenes (the user, 2026-12-23: a leftover). Make a ball a sphere: the map leaves such capsules out too.
- The count before it: 9703 shapes cast; the sun
  at 10 cm a texel: 70-84% empty or closed (sun 10 or 40 degrees up), a listed texel 3.0 shapes on average, 5-11 MB; at
  20 cm 8-10 (walls no wider than a texel close none). The torch 1.9-2.2, the campfire 3.4 (its own wood counted).
- GI: the lit room 1.1 ms of tracing and gathering and part of the shading's 1.8; the day street 1.0 and part of 1.7. The
  room's walls also show soft blotches by day, which differ from run to run: seen now that the room is bright.

## The live scene (E8, 2026-12-24)

- A running town takes its files over when they are saved: the scene file, the houses, their insides, their surfaces. The world is made again in place (0.9 s at 720p; the look and fog alone: at once, as before; fires watch their own files). Camera, time, upscaler, moon and GI switches stay; the look's and the fog's menu levers go back to the file's.
- A mistake in a file, or more than the fixed tables hold (512 objects), leaves the scene as it was and says so on screen, with the line, until it is right.
- `src/world/reload.odin` (`watch` once a frame before `frame_begin`, `reload`), `src/scene/reload.odin`. After a reload a program's ids and what it made on `w.frame` are gone: it makes them again (the town's main loop). `NME_RELOAD_AT=<frames>`: a reload each so many frames (tests).
- A reload is quick because the GPU's programs are kept (`g.programs`, a pipeline cache): making them is about 5 of the 7 s of a start. In memory only so far; **To-do (the user, 2026-12-24): kept in a file, so a start takes about 2 s instead of 7.**
- Odin's JSON parser crashes on a mistake when it was given the temp allocator (`destroy_value` without it): files go through the validator first.
- Each reload leaves about 5 MB of ordinary memory behind (the old scene's lists); the GPU's memory comes back whole.
- Saving a picture (F12, `NME_SHOT`) had taken 19 s at 1440p: the PNG writer read the GPU's buffer directly. Copied first: about 1 s.

## The walking player (E8, 2026-12-24)

- `src/world/walker.odin`: someone on foot in any world, without input or window of its own (`walker_place`, `walker_move`, `walker_eye`). In the town: F switches between walking and flying, `run_town.bat play` starts on foot.
- 1.7 m tall, 0.5 m wide, eye at 1.6 m; 3 m/s, running 6; C: crouching, 1.1 m tall, eye at 1.0 m, 1.5 m/s, standing up again only where there is room; climbs steps up to 35 cm (the eye follows smoothly), falls by gravity, slides along walls, stays on the file's ground. A campfire's flames are a wall to it. No jump yet.
- It meets the drawn shapes themselves (`query.odin`), no collision map. 4 us a frame in the town (at most 35).
- An object that moves is taken out of the query's grid at its first move and looked at by itself (`movers`): the grid had been built again each frame something moved (10 ms in the town).
- Checked by a scripted walk: a 10 m fall, walls head-on and slantwise, 10 stairs up and off the end, a 50 cm block and a low beam (stopped), the furnished room's door at five places, a box pushing it, the campfire, 200 s of random running (never nearer than 0.20 m to anything, never stuck).

## The basalt maze (E8, 2026-12-24; the look waits for the user)

`run_town.bat maze`: ZSE's maze (`play_rooms_b.bat`, the user's map, its seed) by the full moon, on foot.
The original is untouched. Scene `../courtyard/maze.json`; its `cliffs` entry names `maze/basalt.json`.

- **Layout:** `../shared/gen/maze.odin`, the same draws, so a seed gives ZSE's maze.
  Right way round since later that day (the user: "isn't it mirrored?" It was: looking along z, ZSE's right is x, NME's -x):
  `basalt.odin` works in ZSE's plan and hands everything out turned round (`mirrored`); checked against ZSE's map picture.
- **Start:** at the original's starting point (its lower left corner, looking down the longest passage), with the portal at the
  player's back; view `start`.
- **Mist**: off for now (the user, to be tuned later; the numbers are in the scene file's note). As it was: seen 120 m through, 3 m deep, haze 1500 m; the physical model, no compensation. +1.4 ms at the camps,
  +0.8 beside a torch (1440p, 85%), after a fix for every scene: `fog_lights` traced each light's glow map each frame (26 of them: 2.6 ms).
  Now a map stays until its light or something near it moves, and is read from the light's own shape map
  (`fog_lights_near`, no rays): 0.02 ms, and dancing goblins now cast shadows into the mist. Lights without a shape map still trace.
- **Rock:** `../shared/gen/basalt.odin`, ZSE's column pattern, but each column and loose piece is a solid
  of its own (3,296 columns, 5,690 pieces, made in 0.3 s), met exactly: nothing marches through a
  texture of the plan, which was the old wall's trouble (fins, hairs, jagged joints).
- **Its grid:** `Prototype.voxel` 12.5 cm (1 m cells): a big thing of plain solids needs no fine one.
- **Surface:** `../shared/surface/basalt.*`, kind 20, drawn by `scene_faces_rock`, a program
  of its own (since 2026-12-25), run only for a scene that has it, so the town pays nothing.
- **Torches** (2026-12-24): 22, where ZSE's map puts them (`gen.basalt_torches`: the same draws; flat on a
  column's side instead of along the axes), built by `../shared/gen/torch.odin`, their flame
  `../shared/effect/torch.json`: 73 cd from its own soot, lit to 2.7 m by the one rule, their heads 1.5 m up.
  (At the older edge of 1.9 m the ground round a torch stayed black and a fainter outer light went on to 4 m; taken out,
  code and all, with the edge at 10 lux.) No GI. In the engine for the torches:
  `MAX_FIRES` 32 (was 4), only those in view drawn, nearest first (`fires_seen`); a flame of the same file is
  measured once; the fires' exposure is made for a campfire's 700 cd at least (`FIRE_ANCHOR_CD`), so a torch
  alone looks as it does beside one; a `holder` prototype casts no shadow from the flame it holds;
  `scene_resolve` finds the lights that reach a block of 8 x 8 pixels once (1.13 -> 0.91 ms, same picture), and
  `scene_shade` looks for flames only in the part of the picture they may cover. A view with a torch costs
  0.9-1.1 ms more than the same without (7.8 ms against 6.9).
  Then moved where their light gets out (`gen.basalt_torches_free`, the user's word): one with rock standing in its light (within 70
  degrees either way of straight out, 2.4 m) goes to the nearest column side looking out freely, 9 of the 22; the two on a wall with a
  banner hang beside it and light its edge. The rest stay; three by corners have some rock 1-2 m to one side still.
- **Day and night** (2026-12-24, N, every scene; `world.set_day`, `NME_DAY=on|off`, `NME_N_AT=<frame>`): a scene's own hour and the other one,
  midday (sun 60 degrees up, no moon) or the town's night. Sky, light, exposure, the shadow map (`resolve_make`) and the GI's night rule again;
  all open worlds at once, 0.33 s for town and maze, so the portal still takes < 3 ms. The moon switched in the menu has its shadow map made too
  (it had fallen back to rays). 1440p, 85%: the maze's camps 11.5 ms by day (8.1 by night; the bounced light 2.4 + 0.7 more), the town 6.3.
  2026-12-25, cheaper: the rock's edge search reads four planes at once through the texture cache (2.0 -> 1.1 ms, the same picture), its bricks'
  cells 0.72 m, not 1 m (the bounced light's rays 2.0 -> 1.0 ms; ~290 MB more video memory): camp 8.2 -> 7.4 by night, 11.3 -> 9.4 by day,
  a torch-lit passage 7.3 -> 6.1 and 10.3 -> 7.8. ZSE's in the same views (native, no anti-aliasing): 9.5, 9.6, 5.5, 5.4.
  Then the bounced light by day, 2.2 -> 1.4 ms at the camp: cells out of sight trace less often, settled ones every 8th frame, not 4th
  (rays 1.0 -> 0.6, walking 1.4 -> 0.9), and a pixel whose one sample misses its surface tries the three beside it, no longer 20 more
  (0.3 ms). Camp 9.3 -> 8.6; mean error against the settled light after 5 s 1.05 levels (0.96 before).
  **The flight, against ZSE's maze** (2026-12-25; `run_town.bat maze fly`, `courtyard/maze/flyby.txt`, `NME_FLY`, `NME_FLY_LOG`; 1440p, 65 degrees, 301 m,
  60 s, both with two camps; ms a frame, each stretch of the way counted alike), ZSE / NME: by night 7.2 / 6.5 (camps 9.6 and 10.7 / 6.8,
  passages 5.0-5.6 / 6.3-6.5, slowest quarter second 15.1 / 8.1); by day 7.3 / 8.45 (camps 9.9 and 10.9 / 9.2, passages 4.9-5.7 / 7.8-8.3). NME at
  85% with the upscaler or at 100% without: the same 6.5. ZSE: rock at half resolution first, no anti-aliasing, by day a baked fill light, no GI.
  Then the rock got a program of its own (`scene_faces_rock`; `rock_pass`): as a part of the houses' it paid 0.6 ms a frame for code it never
  ran (the GPU keeps registers for the longest way through a program: 94 -> 64). **The rule: one program per family of surfaces, run only where a
  scene has it.** And the worn edges' search 0.57 -> ~0.1 ms (no roots for planes out of reach; the material read after it). The pass 1.97 -> 1.24,
  the same picture; the flight by night 6.5 -> 5.96 (camps 6.4, passages 5.6-5.9).
  **To-do (the user, 2026-12-25): the size of the rays' grid cells chosen by itself**, from how densely an object is packed, instead of by hand
  (`CLIFF_VOXEL`, today for the cliffs alone). An object each, not a scene; with a limit on video memory; set only at loading; its value shown in
  the profile; by hand still possible. When the next dense object comes, so the rule has a third case to be checked against.
- **The game starts** in the town's candle-lit room, on foot (`run_town.bat`, `run_town.bat play`); `fire` for the old start at the campfire.
- **Campfires** (2026-12-24): one in each plaza, the town's own. A scene can place a ready-made object
  now (`objects`: `params`, `at`, `yaw`): a file of materials, props and fires round its own 0, so far
  `../shared/object/campfire.json` (the town still lists its pieces itself). The cliffs' `camp` puts one at each plaza's
  clearest spot, 3.4 m from the rock at least, no rubble within 1.1 m. A fire 4.5 m off: +0.5 ms (6.8 ms against 6.2).
  2026-12-25 (the user: as ZSE's): a plaza whose fire would stand within 12 m of another's gets none (`CAMP_APART`): two camps and
  12 goblins on this map, no longer three and 18.
- **Portal** (2026-12-24): a standing-stone gate in the town (near the campfire) and one in the maze, each leading to
  the other. A scene's `portals` (`params` the object, `at`, `yaw`, `to` the other scene's file, `wide`); `src/world/
  portal.odin`: `portal_met` (the walker within 32 cm of its middle), `portal_step` (out of the one there that leads
  back, the same way and pace), `park` / `resume` (what the sky leaves in globals; the upscaler afresh). The program keeps
  every world a portal leads to open from the start (interactive runs), so stepping through takes < 2 ms. On foot only.
  Its light: `shared/surface/portal.glsl` (drifting veils), a material with `emission_as_flame`: real cd, shown at the
  flames' exposure, reaching by their rule (88 cd: 2.1 m). No measurable frame cost. `NME_MOON` and `NME_FOG` are the first world's; the others have
  their files' own (`World.linked`): the maze its moon and mist, the town neither (its moon is `off` in its file until F1 or `NME_MOON=on`).
  Fixed on the way: `find` (a glowing prop after a group of props was looked up as another object: no light), an
  object's materials (only the colour was taken), a reload with the moon switched (crashed), the flames' light counted
  into the eye's level when a menu lever relit the scene (not at the start).
  A world's start view (`NME_VIEW`, `NME_CAMERA`) is dropped at the crossing: looked up in the other world, it ended the game.
  Both open cost nothing a frame (2026-12-25: the passage 5.84 ms, alone 5.83). What is the screen's size (what each pixel shows, its light, the
  picture, the upscaler's memory) is one set for all worlds open (`world/screen.odin`; `World.screen` set before `open` to another's): 1440p
  town + maze 3.7 -> 3.3 GB of video memory in use (1.0 of it the desktop's), so the second world costs ~0.23 GB, not 0.62. A new screen-sized
  buffer goes through `screen_image` / `screen_buffer`; nothing in it may be counted on after a crossing. A fresh load at the gate instead would
  take 0.7 s into the town, 2.5 s into the maze. Proposed, not built: with many places, only the nearest ones kept open.
  Fixed with it: N pressed outdoors by night in the town gave a white day (`relight` now has `exposure_apply` start afresh).
- **Goblin banners** (2026-12-24): up to two round each camp (four in this map), all with the camp's one sign (hand
  print, skull, eye, claw marks, grin: ZSE's). The cliffs' `banner` names their material. `shared/gen/banner.odin` finds the
  flattest cliff near the fire and in sight of it (0.12 s at the start) and hangs the rag over the columns standing out
  furthest: 10-12 upright strips of thin cloth, convex shapes as any other, torn from the hem up, so outline and shadows cost
  no code of their own. The cloth (`shared/surface/banner.glsl`, kind 21) is painted once at the start into one image
  (`banner_paint.slang`, 1 cm, two coarser copies for afar; 12 MB); a pixel reads it once: colour and the folds' slope. With one
  large in view the frame is 0.17 ms cheaper than without (7.59 against 7.76): they cover dearer rock.
  They sway a little (`src/world/sway.odin`, a prototype's `sways`): turned about the top edge, the hem 15-41 cm out from the
  rock and up to 13 cm to either side, a slow ripple in the folds' light. Their torn lower ends (0.5-1.1 m, 6-9 a
  banner, `banner_shapes`' flaps) flutter on hinges of their own, up to 12 degrees out and 4 in, the light bending over 40 cm under
  the hinge. Not one of the moving things (their lists and the lights'
  maps made again each frame): only their own 96 bytes each are written, in view and within 45 m, and its shadow stays the one
  at rest. The upscaler follows it (no trail). No measurable cost (7.63 ms, 7.59 before).
- **Goblins** (2026-12-24): a pack of six round each camp fire, ZSE's six kinds with their weapons and dance (`shared/object/goblins.json`:
  sizes, skins, materials; a cliffs entry's `goblins`). `shared/gen/goblin.odin` makes each as 13 stiff parts at its own size
  (`goblin_shapes`) and says where they are at a moment (`goblin_pose`: hops, legs and arms bent to reach, head, weapon).
  A part is a new kind of shape, a body (`Shape.bones`, `shaders/lib/figure.slang`): tapering, pressable bones melted together or cut
  out (eye sockets, mouth), sphere traced in a raster program of its own (`raster/figure.slang`), only the bones a ray comes
  near; all else (shadows, walking into them) takes the plain capsule inside. As the banners they are none of E1's moving things:
  their own records alone are written (`src/world/goblins.odin`), in view and within 45 m, and the upscaler follows
  each part. Shadows from the fire and the moon within 25 m: the lamps' lists of moving things are now by direction (16 x 16) and sorted by
  distance. No ray meets them (`Instance.limb`): no bounced light from them. Cost: 12 in view, one close: 7.22 -> 7.95 ms (1440p, 85%). CPU 0.31 ms a frame (the pose 0.05, the shadow lists and writes 0.26).
  2026-12-25, cheaper: 0.9 -> 0.7 ms at the camp by night (1440p), the same look: a limb of one bone, and a ray that meets one bone
  only, is answered directly (`bone_span`), bones are two rows instead of three, and the fires' lists of moving things are split four times
  finer and made for where the flame is that frame (0.2 ms of processor time). Left: the melted bodies' steps, 0.45 ms. Tried and
  dropped: 12 steps instead of 32 (0.12 ms less, but the helmets' brims were cut), longer steps on slanted skin (0.18 ms less, but the
  noses tore at the brow).
- **Fireballs** (2026-12-24; Space, on foot and flying, in any scene with a fire; `src/world/fireball.odin`): ZSE's flight (15 m/s,
  straight, out where they touch something or after 6 s; six at once). Look approved, then its soot and dark orange lifted
  (`lift`: colours taken at a temperature of 0.3 at least, the hot parts as they were). Drawn by ZSE's shader, no marching (`shared/effect/fireball.glsl`, `.json`,
  reloaded live; the user's choice over the campfire's flame laid along the flight), its colours drawn to our flames' orange, less contrast.
  Its picture is shown at a set brightness (`bright`, in the display's white), not its light's; its light on the scene is 130 cd, what soot of that
  size and heat gives: 3.6 m. It wakes no bounced light and casts no shadows: 64 x 64 rays a frame cost 0.5 ms (pieces of rays side
  by side, 32 x 32, the distance field instead of the shapes: no better) and the pictures showed no difference. One in view +0.13 ms,
  four +0.50 (1440p, 85%; its drawing 0.04 each).
- **No trails from moving lights** (2026-12-24, the user: "a systematic approach"; `upscale_prepare`'s `by_light`): what a moving light can touch,
  its flames and the rim the half-size image spreads them over, a spark and the 2 pixels round it, the surfaces and the mist a flying light lights, is held to
  the frame's own colours until 6 frames after it has gone. The fireball's trail was that rim, 1 to 2 pixels that nothing had marked. A new kind of moving
  light only has to be among these. (The mist came last: the edges of the rock had kept the ball's glow from before, outlines round every column.)
- **The banners' cloth is lit as one bend** (`Shape.bend`, scene_resolve): it is flat strips, each of which had its own even shade near a light. The
  dark or glowing lines at their joints were the upscaler's: an edge kept the light it had before the ball came or went. For scripts: `NME_THROW=<eye>,<forward>`, `NME_THROW_AT=<s>`, `NME_THROW_EVERY=<s>`.
- **GI** off by night as everywhere (tried on: darker and deeper, but half as bright; the user chose off). The
  depth comes from the stone instead: darker basalt, more difference between columns, a darker foot, no grain.
- **In the engine, every scene:** the camera's shapes are drawn nearest first (`placed_sort`, again each
  2 m the eye moves): the maze's outline pass 3.36 -> 0.49 ms. And a thin edge none of the GI's texels
  matches takes the dimmest near it, not the open sky's light (pale slits between columns).
- **Cost** (2560x1440 at 85%, GTX 1070): 5.9 ms in the plaza, 6.8 close to a wall (without a torch in view); the rock's surface
  2.0-2.8 of it.

## E7: thousands of objects (2026-12-27)

The user: bigger scenes. 512 objects were the limit (a uniform block of 64 KB); now 16,384, and 128 kinds of objects (32 before).
- The objects' records and a tree of boxes over them in one texel buffer (`src/scene/objects.odin`; `lib/scene.slang`: `instance_at`, `node_at`), bound with
  the grids' uniform block (`eng.Table`). The tree takes the place of E2's 64 groups for everything that looks for objects: the GI's rays, AO, the lights'
  rays, the glass. Built when objects come or go, its boxes only fitted when they move (built anew once they have grown by half).
- The first 512 stay in the uniform block as well: read from the texel buffer alone, drawing the maze's shapes took 0.81 ms instead of 0.63.
- Six views the same to the last bit. Street 5.83 -> 5.88 ms, maze 5.64 -> 5.78 (one run each).
- `open_view_many.json` (tools/make_open_view.py): 90 House2s among 3,900 crates, balls and posts on 400 m: 5.74 ms, 5.55 without the 3,900.
  With 24 boxes moving: 5.91 ms, and 0.79 ms of CPU a frame (0.22 without the 3,900), as every record is written again: the next step.
- Still limited: 4,096 boxes and props of the file's own (`WORLD_ROOM`; placed objects don't count); the sun's shadow map was one for all, 205 MB here: in tiles round the viewer since 2026-12-27 ("IN TILES" above).

## E7: large terrain in the engine (2026-12-27)

`run_town.bat hills`; design, checks and costs: LARGE_TERRAIN.md (4.11 for what a scene file says). `src/land`, `src/world/land.odin`,
`shaders/lib/land.slang`, `shaders/raster/land.slang`. Over a land Shift flies at 50 m/s (120 until 2026-12-28, too fast for the user). G there: a flight by itself at 25 m/s where the mouse looks, W and S higher and lower at 10 m/s; it takes off, climbs and turns gradually (`Auto_Flight`).
The land's own shadow (stage 3, `run_town.bat hills low`; 4.12): `src/land/shade.odin`, `lib/land.slang`'s `land_sun`, `scene_land_air`, `scene_land_air_even`; `NME_LAND_SHADOW=off`.
The land's surface (stage 4; LARGE_TERRAIN.md 4.13): `../shared/surface/land.{glsl,json,odin}`, `lib/land.slang`'s `land_lie`, the LAND part of `scene_shade.slang`; land.json is read again when saved.
The hills' light and mist (stage 5, `run_town.bat hills mist`; 4.14): `src/land/sky.odin`, `scene_shade.slang`'s `land_ambient`, `scene_land_mist.slang`, `lib/land_mist.slang`; the scene file's `fog` (mist_visibility, mist_height, mist_valley: how deep a valley has to be, mist_away: from how far off) or the F1 menu.

## Lens flare (2026-12-28)

`shaders/raster/flare.slang`, `flare_draw` in `src/world/world.odin`: the sun in a camera's lens, nine discs on the line from it through the picture's middle, added to the finished picture after the upscaler (they stand on the glass: no trails).

- 0.07 ms with the sun in the picture, nothing at all otherwise. It fades as trees, houses or hills cover the sun, by haze and mist, and towards the picture's edge.
- On in every scene, at 1.5 (the user, 2026-12-29); F1 menu "Lens flare (sun)", 0 = off; `NME_FLARE=<strength>`.
- `flare_draw` takes any light's direction, colour, size and strength: the moon, a torch, a fireball or the portal could use it. Only the sun does.

## Smoke over a fire (2026-12-29)

The user: "a thin stream of smoke ascending from the fire above the wood carpet so it can be seen from afar"; of the first one: "unrealistic and causes FSR glitches ... the same anti-FSR treatment as the tuned bonfire ... smoke elements in the existing bonfire, let's amplify and recolor them".

- The campfire has no smoke of its own, but its flames' tips tear off and rise: `../shared/effect/smoke.{glsl,json,odin}` carries those on upwards: the flames' own noise (`cf_noise`) and cutting (`amp`, `cut`, `churn` as in campfire.json) in a widening, grey stream. A fire has it by `"smoke": "../shared/effect/smoke.json"` in the scene file (now: the forest scene's hamlet); the fire itself is the same campfire.json, logs and stones as the town's. Saving the json redraws.
- 120 m high, 0.2 m wide at the fire, some 9 m at the top; eddies as large as it is wide there.
- `shaders/raster/smoke.slang`: one strip of 48 pieces turned to the eye, blended into the light image before the eye's passes (`Mix.Over`): only the pixels it covers cost anything: 0.02 ms from afar, 0.05 beside it, 0.35 where it fills the picture (1070, 1440p at 85 %). A flight twice round it, 45 m to 3 m off: 9.34 ms a frame with it, 9.14 without; the slowest hundredth 11.5 and 11.2; as steady. Leaving its noise out where it cannot be gained nothing (tried, undone).
- The upscaler: it marks its pixels (from 4 % cover on) as those beside a spark: the one rule for all that flames and sparks touch holds their history to the frame's own colours: no trail in flight. Needs a card whose drawing programs may write images (`fragmentStoresAndAtomics`: every desktop card); without it none is drawn.
- Lit by the sun or moon and the sky, seen through the land's air. Not lit by its fire; casts no shadow.
- Char and rock (`scene_shade`) go by the height over the ground: on a land that was taken from the sea's level: the hamlet's logs, 77 m under it, were raw wood without char or glow.

## What turns on an object: rotors (2026-12-30)

The goblins' gyrocopter (`../shapeshifter/gyrocopter`; placed by a scene file's `houses`, as any house file). The user: real blades while slow, a see-through blur when fast.

- A house file's `joints` (shared/gen: `House_Joint`): a part of a file of its own, where it sits, its axis, its full speed, and its blades' widths and colours (`bands`). Two blades.
- `src/world/rotors.odin`: slow, the real shapes turn, as the goblins' limbs (their own record written, the upscaler follows, a shadow while seen). Once a tip moves on by about its own width a frame,
  a disc is drawn over them (`shaders/raster/rotor.slang`, as the smoke): a point's cover is the share of the way the blades went lately that lay over it, worked out. That way starts as a blade's
  width (the disc then as solid as the blade: the real one is taken away under it, unseen) and grows with the speed. Fast (the user's reference, a gyroplane filmed from its cockpit: a dark smear at another angle in every frame, none in some):
  each blade one soft smear a frame where it is just then (`ROTOR_SMEAR`), over a faint even haze (`ROTOR_HAZE`). The full speed isn't a round part of 60 a second: the smears would fall on the same few places.
- `rotors_run(w, throttle)`: up to speed, down again; `NME_ROTORS=run`, or `=<0..1>` held at that share of the full speed. They follow their object when it moves.
- The upscaler forgets what lies just behind a real blade and under the disc at any speed (`mark`): the blade at rest had left specks for seconds, the full disc's rim trailed when the camera moved.
- Cost (1070, 1440p at 85 %): 0.12 ms from the seat, 0.16 with the whole disc in view, at full speed; nothing at rest beyond its shapes. Lighting it once a corner instead of per pixel: 0.008 less, dropped.
- Not there: lamps' and fires' light on the disc (sun, moon and sky only), a shadow from it. Without `fragmentStoresAndAtomics` the real blades turn at any speed.
- **Its pilot and its stick** (2026-12-30): a house file's `pilot` (`House_Pilot`): one of the goblins' kinds, held to the object at its hips, grips and ankles (`goblin_ride` in shared/gen/goblin.odin), moved with the object by
  `goblins_dance`, near or far. Still (the user) but for steering: `steer(w, -1..1)` (`NME_STEER`), eased: a joint that `steers` (the stick) turns, the two hands stiff on its bar, the arms after them, the head to that side.
  From its own eyes (`GOBLIN_EYES`) its head and neck are away.
- What is seen from the seat is plain capsules: arms and hands of melted bones had cost 0.4 to 0.6 ms (1.6 at first: a shape whose box touches the eye is met over the whole picture). From the seat in the town (1070, 1440p at 85 %),
  over the same view without: the pilot 0.06, the machine 0.14, the spinning rotors 0.23; from outside, alone: the pilot 0.06.
- Parts that stand and then move close by had left their edge behind as a dotted line (the upscaler keeps a still edge). The pilot and his stick are marked `let_go` (scene.odin): in the part of the picture round them (`left_where`, upscale.odin),
  while they move, `upscale_prepare` drops the history beside where they were. 0.035 ms while steering (1440p at 85 %).

## Flying the gyrocopter (2026-12-30)

It stands in the town's square where the white test card lay, and at the same place in the hilltop town of `hills forest`, one in each world, empty; one starts in the house with the candles, in the hills at its door (2026-12-31; no bounced light there yet, its room is black; `hills forest hamlet`: by the fire below): `"vacant": true` on its entry in a scene's `houses`; `seat` in its own file is where one looks from.

- **Keys** (`src/demos/town/gyro.odin`): E near it: aboard, the rotors run up for 5 s, seen from outside with the goblin (the mouse goes round it), then from the goblin's eyes. F: up, slowly, to 10 m; from there or lower down again, and the rotors stop.
  In the air W faster, S slower, A D to the left and right, Space higher, C lower (5 m/s, 11 at full speed, and C follows a falling hillside down; C while it takes off: no higher), up to 100 km/h (10 s to get there, under 6 to stop); the mouse only looks round, 110 degrees to a side; E: seen from outside, three quarters from the front, and back (2026-12-31). E on the ground: off it. It keeps the speed and the height it has.
- **Flight** (`src/world/gyro.odin`, no input there, as the walker): it leans into a turn as far as speed and turn ask for (28 degrees at most, so fast turns are wide; 0.45 of the lean is shown, `GYRO_LEANS`); the stick, the hands and the head go with the steering.
  Its body and its blades' tips are pushed out of what they meet (the drawn shapes; not trees). It lands on ground up to 27 degrees steep (`GYRO_SLOPE`), a flat roof too, and lies as the ground does. The levers are the constants at its top.
- On foot one is as tall as its pilot (2026-12-31, the user): eyes at 1.05 m, 1.2 m in all, crouching 0.5 and 0.85 (`world/walker.odin`).
- Its file is a house's, but the engine takes it for a machine (`scene.machine`: it has parts that turn): it closes no shadow map as a wall does, its pieces keep the sky's light off the ground (a house's are trim and don't), and grass grows
  where it stood. Below 500 shapes it has no far picture.
- From its seat the pilot's head is put out of sight, its shadow is not (`Instance.shade`).
- Its shadow is sharp at any height. A softer one the higher it flies was tried (0.17 ms) and taken out: not next to free.
- Several in a scene: `rotors_only(w, object)` says whose rotors and stick `rotors_run` and `steer` move (none said: all).
- `World.over`: the way over the viewer's head, for a camera that leans.
- **Controller (2026-12-31)**, beside keys and mouse (`engine/input.odin`, by GLFW): left stick turns, climbs and sinks (on foot: walks), right stick looks round, right trigger faster (on foot: runs), left slower, A takes off and lands, X boards, gets off and shows it from outside, the menu button records. As far as a stick or trigger is pushed, so strong; `PAD_REST`, `PAD_CURVE` there, `PAD_TURN` in the town's main.odin.
- `NME_KEYS=E@20,F@340,W@850-1000,x6@900-1050`: keys and mouse moves by frame instead of the real ones (`engine/input.odin`), with NME_SHOT and NME_PROFILE too.
- **Put right on the way:** an object with joints no longer closes the shadow maps' texels as a house does (its first metre had thrown the lamps' maps away for good); what is put away far below casts nothing (it had stretched the sun's
  list of moving things over kilometres: +1 ms); a face at just 45 degrees keeps to one axis in the bounced light's cells (it had flickered on a turning object).
- The moving things' shadows lie in one grid, so it takes only what is within 100 m of the viewer (`MOVE_REACH`, 2026-12-31): with a second machine 1.7 km off its cells had grown metres wide, 1.2 ms more hovering, 3 flying.
- Cost (1070, 1440p at 85 %): hovering 0.1 ms by day and by night over the same view without it. In the hills the whole frame: 8.7 ms hovering in the hamlet, 12.0 flying low over houses and trees.

## Sound (2026-12-31)

From formulas, no recordings: `../shared/sound` (building blocks, and a sound each: numbers in a JSON file, a procedure that fills
frames), `src/engine/sound.odin` (the default output, by miniaudio from Odin's vendor folder), `src/world/sounds.odin` (what is heard,
from what goes on in the world). Found by ear in SuperCollider first (`tools/sound/gyro_sketches.py`), then written anew here.

So far the gyrocopter's blades (`../shared/sound/flit.json`, read again when it changes; `loud`: 1 as picked, `beats` a second): from the
rotors' own speed, a little louder and brighter when it works hard, beyond 4.5 m quieter with the distance and from its side.
0.2 % of one processor core, nothing on the graphics card. Against the sketch: every third of an octave within 2 dB, the same beat.
The films have it too (below). `NME_SOUND=off`: none; `NME_SOUND=<file.wav>`: into a file (with `NME_FIXED_DT`).

## Films (2026-12-31)

R in the town program: starts and stops a film, `videos/town-<UTC time>.mp4` (not in git), the window's size, 60 frames a second, without the text on the screen (`src/engine/record.odin`, `shaders/record_nv12.slang`). It needs ffmpeg on the PATH (or `NME_FFMPEG`).

- The card packs the picture (NV12), a thread hands it to ffmpeg, which compresses it as it comes (x264 veryfast, crf 16) on the processor: the same on any card. About 40 to 90 Mbit/s at 1440p, so 300 to 700 MB a minute.
- While it records the game runs at just 60 frames a second and its clock goes 1/60 s a frame: no frame is skipped or doubled. Where a frame takes longer than 16.7 ms the game goes slower, the film doesn't.
- The sound (2026-12-31): each frame brings its 1/60 s of it, made for the film by the film's clock (not what the loudspeakers got), into a file beside; at the end ffmpeg joins the two (AAC, 192 kbit/s; the picture as it is). Till then there are a `.part.mp4` and a `.pcm`; they go by themselves.
- Cost (1070, 1440p): 0.5 ms a frame on the card (0.1 packing, 0.4 copying) while it records, nothing else; 5.5 MB a frame over the bus.
