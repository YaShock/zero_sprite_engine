# Courtyard: ZSE vs Godot, built in the reversed order

A typical game scene built in Godot on its default settings, then replicated in ZSE. Features are
added step by step to both (the project schedule: shading model, global scene field, shadows,
AO and sky, GI, destruction).

Now at rung 7 (a town, 2026-12-09): `town.json`, the courtyard inside 26 buildings over
100 × 100 m. ZSE's light probes follow the camera in three cascades, against Godot's SDFGI
cascades. See "Step 7" below. Rung 6b (live hits and debris) is still `courtyard.json`.

- `courtyard.json`: the scene, shared by both engines. Now at rung 3 (rung 1's file is the same
  without the props and the sun's size):
  - a 20 × 20 m courtyard: ground, four 6 m plaster walls;
  - three props: a stone ball, a stone column (a capsule) by the north wall, a wooden crate
    turned 30°;
  - sun at 40° up, 0.5° across (the real sun's size: soft shadows), procedural sky, Filmic tone
    mapping;
  - a 12 s walking loop at eye height, and three named views.
- `godot/`: the Godot 4.6 project that builds it. Only what the file asks for is set; the rest
  is Godot's default.
- `reports/godot_settings.txt`: every rendering value the Godot run used. It is the spec the ZSE
  shading model matches.
- ZSE: `zero_sprite_engine-main/src/demos/courtyard` reads the same file.
  - It uses the engine's shared shading model, the `pbr_*` functions in `prelude.glsl`. These are
    Godot 4.6.1's formulas, taken from its source: Burley diffuse and GGX specular; sky ambient as
    the cosine-weighted sky (9 SH coefficients); Karis' fit for the rough sky reflection; Filmic;
    sRGB.
  - The sky is Godot's ProceduralSkyMaterial.
- `shots/godot/`, `shots/zse/`: one screenshot per view of rung 1; `shots/godot3/`, `shots/zse3/` of rung 3, `shots/godot4/`, `shots/zse4/` of rung 4, `shots/godot5/`, `shots/zse5/`
  of rung 5, `shots/godot6a/`, `shots/zse6a/` of rung 6a.
- `fracture/`: `fracture.py` cuts the broken wall into its pieces (the reference definition of
  the fracture) and writes them for Godot (`wall_east.json`) and Mitsuba (`wall_east_*.obj`).
  Run it again after changing the file's `destruction`. `compare.py` writes
  `shots/compare_<view>.png` (ZSE, Godot, difference ×4) and prints the mean difference.
- `reports/godot_rung1.txt`, `godot_rung3.txt`, `godot_rung4.txt`, `godot_rung5.txt`, `godot_rung6a.txt` (and `_whole`: the same day without the holes): the Godot benchmarks. ZSE's reports are in the engine's `profiles/`; from rung 6b both engines' are here (`*_1440p.txt`, `godot_rung6b*.txt`, `zse_rung6b*.txt`).
- `town.json` (rung 7): written by `town/make_town.py` (fixed seed): the courtyard's walls and
  props, 4 buildings round it and 18 more in a jittered grid outside a ring street, 6–18 m tall; a 40 s walk round the ring street and four views. Its `global_illumination.cascades`
  3 makes ZSE's probes follow the camera. Shots `shots/zse7`, `shots/godot7`,
  `shots/rung7_side_by_side.png`; reports `reports/zse_rung7_*`, `godot_rung7_*`.
- `fracture/wall_east_live.json` (rung 6b): the wall after 0, 1, 2, 3 hits and every piece (its cell, the hit that frees it, centre of mass, mesh, hull points, volume, start velocity and spin), for Godot.

## Where ZSE stands (rung 7, 2026-12-09)

Two yardsticks: speed against Godot 4.6 on its defaults, and light against path-traced
references (Mitsuba 3, `reference/`, see "Ground truth" below).

| the town (rung 7), 2560×1440 full screen | ZSE GPU / frame ms | Godot GPU / frame ms |
|---|---|---|
| no GI | 2.62 / 2.92 | 2.59 / 3.04 |
| **GI (ZSE: 3 probe cascades following the camera; Godot: SDFGI)** | **4.93 / 5.09** | **4.91 / 5.34** |
| the GI's cost | +2.31 | +2.32 |

With the shadow's sharp edges marched at full resolution (on by default since the evening of
2026-12-09, `courtyard_edge_pass`, see "Left as known"; `COURTYARD_EDGE=off` for the table's
numbers): ZSE GPU 3.20 without GI, 5.55 with (frame min / average / p99 / max 5.00 / 5.72 /
6.40 / 6.74), 0.54 ms of it the pass: now 0.6 ms behind Godot's GPU time, while Godot's p99
and max stay higher (its SDFGI scrolls, below). Reports `reports/zse_rung7_gi*_edge_1440p.txt`.

Since that night the shadow is a map in the sun's view instead (see "Left as known"; the edge
pass is gone with it): the town at GPU 4.32 ms, frame 4.49 (p99 4.95) in a session where the
edge pass measured 5.05 / 5.21: ahead of Godot's 4.91 / 5.34 above, though Godot wasn't rerun
in that session. Report `reports/zse_rung7_gion_sunmap_1440p.txt`.

Rerun after the fountain fix, one session (frame ms, min / average / p99 / max): ZSE 4.58 /
5.13 / 5.54 / 5.83 (GPU 4.98), Godot 4.71 / 5.51 / 8.96 / 10.59 (GPU 5.11). Both reports now
print the minimum.

Godot's spikes (p99, max) are SDFGI scrolling: logged per frame (`--frames=<csv>`), 10.1% of
the walk's frames take +3.5 GPU ms, standing still (`--still`) 0.1%, with cells twice as big
(`--sdfgi-cell=0.4`) 4.9%. They fall on the frames where the scroll rule (gi.cpp: a cascade
moves 8 cells once the eye is 4 past its centre, every 1.6 / 3.2 / 6.4 / 12.8 m at 0.2 m
cells) moves a cascade, which Godot then re-voxelizes in that one frame. ZSE's cascades scroll
without copying anything, so they cost the same every frame.

In the open town both engines draw the same picture at the same cost; ZSE's lead in the
courtyard came from a probe grid sized to it (see "Step 7").

| 2560×1440 full screen (the screen again since the evening of 2026-12-09) | ZSE GPU / frame ms | Godot GPU / frame ms |
|---|---|---|
| rung 6a (a broken wall, static) | 3.26 / 3.52 | 5.04 / 5.43 |
| rung 6b, hits live, no debris | 3.19 / 3.44 | 5.02 / 5.42 |
| **rung 6b (hits live, 86 pieces of debris)** | **3.45 / 3.68** | **5.27 / 5.67** |
| the debris's cost | +0.26 GPU, +0.37 CPU | +0.25 GPU, +2.74 CPU (physics) |

See "Step 6b" below: ZSE's debris was first found per pixel (+0.44 GPU ms, 3.74 / 3.93 in
all); now the pieces are rasterized into a map of the screen first and only their shadows
are searched per pixel, which closes the gap to Godot's hardware rasterizer. Its own solver
costs an eighth of Godot's physics on the CPU. (The ZSE pair without and with debris is from
one session, 2026-12-09 afternoon; the same build varies by ~0.1–0.2 ms between sessions, GPU
clocks.)

| 1920×1080 full screen, GPU ms (2026-12-09) | ZSE | Godot |
|---|---|---|
| rung 5 (whole walls, GI) | 1.62 | 3.14 |
| rung 6a (a broken wall) | **1.79** (frame 1.9 ms) | **3.29** (frame 3.6 ms) |

ZSE's parts at rung 6a: picture 0.66, GI rays 0.46, shadow pass 0.42, GI pass 0.20, GI update
0.05. (The screen is 1920×1080 since 2026-12-09; at 2560×1440 rung 5 measured ZSE 2.17 against
Godot 5.12.)

| brightness vs the reference (2026-12-09, after the shade fix) | walk_3s | walk_9s | high |
|---|---|---|---|
| shade: ZSE, physical (bounce 1, AO off) | +3.1% (was −6.9) | +4.5% (−5.6) | +2.3% (−3.3) |
| shade: ZSE, as shipped (bounce 1, AO on) | **−0.0%** (was −9.3) | **+2.8%** (−6.6) | **+1.7%** (−4.0) |
| shade: Godot, as shipped | −19.8% | −14.4% | +19.8% |
| sunlit: ZSE, as shipped | −2.3% (was −4.3) | −4.7% (−6.4) | −2.6% (−4.1) |
| sunlit: Godot, as shipped | −3.6% | −0.7% | +0.8% |

ZSE's mean error per shaded pixel, as shipped: 1.7, 2.0, 1.0 levels (Godot 10.6, 7.0, 9.3).
See "The shade fix" below.

Left as known:
- Both engines' specular highlight is 70–90% of the reference's (Godot's formulas, which ZSE
  shares: Schlick's Fresnel and an approximate height-correlated Smith term, where Mitsuba
  uses exact Fresnel and the separable Smith term). On sunlit surfaces that is 1–4% (rough
  stone seen towards the sun up to 14%). See "The sun check" at the end.
- Faces seen at grazing angles too dark in Godot (its ambient light is plain matte); fixed in
  ZSE (see "The shade fix").
- Too bright right under the ball: probes 2 m apart see past the contact (no per-probe
  visibility test yet).
- Thin shadows' width varies by up to a pixel at quarter resolution.
- Shadow edges crawl in motion: the shadow pass's texels are 4 pixels apart and fixed to the
  screen, and the read-back can't place an edge between them (extrapolating from the nearest
  texel, even with exact finite-difference gradients, is off by over half a penumbra on 18% of
  sharp-edge pixels), so edges follow the texel grid, a staircase that runs along them as the
  camera moves. `COURTYARD_EDGE=on` marches sharp edges at full resolution in a pass of its own
  (`courtyard_edge_pass`: pixels whose four texels lie on one face and change by more than two
  penumbra widths; the pixel found on the texels' plane, not traced; silhouettes and wide
  penumbras left to the read-back): pixels off from the full-resolution march, 8 frames of the
  walk, courtyard 660 → 395 a frame, town 1046 → 202, 1276 → 420, 1172 → 280; the steps that ran
  along far edges are gone. Cost 0.54 GPU ms at 1440p in the town (frame 4.9 → 5.6); on by
  default at the user's choice (`COURTYARD_EDGE=off` turns it off). Tried on the way: marching every disagreeing pixel with a trace (exact, 1.29
  ms: the trace and hard-shadow code cost registers everywhere), half resolution (+2.4 ms), two-
  sided and finite-difference gradients, extrapolating along the surface (no better: even the
  best texel's extrapolation is off by over half a penumbra on 18% of sharp-edge pixels), and a
  short search near nearest misses stored with the texels instead of the march (0.35 ms, but the
  distance to a blocker's edge along the ray has a minimum millimetres wide, and a shadowed
  texel's march stops on entering the blocker: specks and light patches).
  The sun's map (2026-12-09, the default since that night; `COURTYARD_SUNMAP=<texel cm>`, `off` for the
  screen's march with the edge pass above): the
  shadow kept in the sun's view, built once from the same field march, so its errors stay put
  in the world. A grid across the sun's way (2 cm texels over the whole town: 6964 × 5245,
  RGBA32F, 557 MB) holds per texel the depth of the first surface met coming from the sun and
  of the next one behind that shape, and both surfaces' penumbra positions
  (`field_soft_res_grad`, exact shapes for the depths; `courtyard_sunmap_build`, 24 bands over
  the first frames, 0.15 s of GPU once). A pixel (`courtyard_sunmap_lit`) takes from each of the
  four texels round it the value of the surface its own plane meets there and blends them
  (texels where the plane runs into a shape count only if none matches: otherwise dark lines
  along walls' feet and specks where a ray grazes a second building). The shadow pass keeps
  only the occlusion; no edge pass. Town, 8 frames at 5, 20 and 36 s, against the full-resolution
  march: pixels off by over 16 levels 202 / 420 / 280 a frame with the edge pass, 25 / 17 / 26
  with the map; frame-to-frame changes unlike the reference's 252 / 355 / 191 → 50 / 34 / 51
  (left: mostly the reference's own march noise in wide penumbras). Cost, one session, GI on:
  GPU 5.05 → 4.28 ms (shadow pass 0.59 → 0.19 with the occlusion alone, edge pass 0.54 → 0,
  picture +0.18), frame 5.25 → 4.48 ms. Where the field changes (a live hit, the wall mended at
  the loop's start, a piece frozen into the field) the texels whose way to the sun passes
  within 0.5 m of the change are built again the next frame (`sunmap_changed`,
  `sunmap_update`; the build's quad sized to them). Made the default after the courtyard
  checked out: its three shots against the full-resolution march, pixels off by over 16 levels
  920 / 364 / 1162 with the edge pass, 202 / 161 / 702 with the map (left: shading of the debris
  pieces, which aren't in the map's depths and fall back to the texels' order); a sphere's and
  capsule's exit, met backwards from 1 km off, had lost its precision in 32 bits (ragged,
  shrunken round shadows) and is now met from just past the shape. Cost at 1440p, GI on, one
  session: courtyard GPU 4.32 → 3.31 ms (frame 4.50 → 3.55, p99 5.74 → 4.57; the rebuilds 0.04
  ms a frame on average; p99.9 ~9.5 ms either way, the field's refreshes on the CPU), town GPU
  5.05 → 4.32 (frame 5.21 → 4.49, p99 5.84 → 4.95). Reports
  `reports/zse_rung6b_gion_sunmap_1440p.txt`, `reports/zse_rung7_gion_sunmap_1440p.txt`.
  Left: 89 MB (courtyard) and 557 MB (town) of map at 32 bits; a moving sun would need it all
  built again (0.15 s of GPU for the town).
- The probes' light during the walk (cascades scrolling in fresh probes) was not checked frame
  by frame, only in still views after 200 frames.

Next items (2026-12-10). Measured GPU memory at 1440p, dedicated: courtyard ZSE 229 MB (old
default) / 311 (sun map) / Godot 1,066; town 248 / 780 / 1,066. The map grows with the world's
area, so cut it:
1. Pack the map into 8 bytes a texel (16-bit fixed point; half floats are too coarse for the
   depths): half the memory, town about 280 MB.
2. 3 cm texels instead of 2: 2.25× smaller, if the reference pictures allow it.
3. Fine texels only near the camera, coarser ones farther (cascades): a fixed size whatever the
   world, but the near part rebuilt as the camera moves.

## Run

Godot (from `godot/`; `D:\Tools\Godot_v4.6.1-stable_win64.exe\Godot_v4.6.1-stable_win64_console.exe`):

    godot --path . -- --shots=D:/VibeCoding/zero_sprite_engine-main/courtyard/shots/godot
    godot --path . -- --fullscreen --bench=10 --report=D:/VibeCoding/zero_sprite_engine-main/courtyard/reports/godot_rung1.txt

(`--shadows=off`, `--ao=off`, `--gi=off` turn those off for measuring; `--gi-bounce=<x>` sets
SDFGI's bounce feedback, `--tonemap=linear` overrides the file's tone mapper.)

ZSE (from the engine folder; build with
`odin build src/demos/courtyard -o:speed -out:build/courtyard.exe`):

    COURTYARD_SHOTS=D:/VibeCoding/zero_sprite_engine-main/courtyard/shots/zse build/courtyard.exe
    COURTYARD_FULLSCREEN=on ZSE_FIXED_DT=0.016667 ZSE_PROFILE_SECONDS=10 ZSE_PROFILE_WARMUP=2 ZSE_PROFILE_OVERLAY=off build/courtyard.exe

Rung 6b (live hits): Godot with `--fixed-fps 60` before the `--` (`--debris=off` leaves the
pieces out); ZSE `COURTYARD_DEBRIS=off` likewise.

Then `D:/Python314/python.exe compare.py [zse shots] [godot shots]`.

ZSE's camera rays meet the shapes exactly; the sun's ray is marched through the scene field,
soft. `COURTYARD_TRACE=exact` makes the sun's ray exact and hard too (rung 1's way);
`COURTYARD_TRACE=field` marches the camera's rays through the field as well (step 2's test).

Benchmarks are kept short: a 2 s warm-up, 10 s measured, one run per configuration.

## Results

Rung 1, 2026-12-08, GTX 1070, 2560×1440 full screen, vsync off:

| | frame ms (fps) | GPU ms |
|---|---|---|
| Godot (13 draw calls, 116 triangles, shadow cascades included) | 2.35 (426) | 1.89 |
| ZSE (one full-screen look) | 0.89 (1125) | 0.69 |

Picture match: the mean difference is 0.7–1.3 levels (0–255) per view, and 0.3–0.5% of pixels
differ by more than 8. Those are along the shadow edges: Godot filters its shadow maps, while
ZSE's ray to the sun gives exact hard edges.

The milliseconds here are mostly each engine's fixed cost: an empty box of a scene. They say
little yet.

Step 2, 2026-12-08: the same picture drawn from ZSE's new scene field (`engine/field.odin`).
The rays and the rays to the sun are sphere-traced through a grid of shape lists instead of
meeting the boxes exactly.
- The picture is the same as the exact version: 0.0–0.1 levels apart, and still 0.7–1.3 levels
  from Godot. `shots/zse_field/` holds the screenshots.
- Cost: 11.7 ms on the GPU against 0.69 ms exact, about 17 times as much. Most rays here skim the
  ground towards the walls, which is sphere tracing's slowest case. On top of that, every step
  reads each nearby shape from the texture (7 reads a shape), and the sun's ray is marched too.
  Not optimised yet.
- Decision: the camera's rays stay exact wherever a shape has an exact formula; the field is for
  the queries that need the whole scene (shadows, occlusion, GI, collisions). With only the
  sun's ray in the field: 5.4 GPU ms, the same picture.

Rung 3 (schedule step 3, shadows), 2026-12-08: three props and a sun of the real sun's size.
- ZSE: soft shadows marched through the scene field (`field_soft` in the engine's
  `prelude.glsl`: the nearest miss over distance against the sun's angular radius, the
  penumbra spread to both sides of the hard edge). Every shape casts and receives its real
  outline, self-shadowing included.
- Godot: `light_angular_distance` = 0.5, its PCSS soft shadows from the shadow maps.
- Picture: 0.9–1.3 levels apart, 0.8–1.4% of pixels off by more than 8, all along the shadow
  edges. ZSE's edges are clean, with a narrow penumbra (about 7 cm at a wall's shadow, as the
  sun gives). Godot's are wider and grainy, and the column's rounded top comes out jagged in its
  shadow on the wall (the shadow map's resolution there).

| 2560×1440 | frame ms (fps) | GPU ms |
|---|---|---|
| Godot, PCSS soft shadows | 2.76 (362) | 2.33 |
| ZSE, soft shadows through the field | 5.0 (about 200) | 4.82 |

ZSE is now the slower one: the march through the field costs about 4 ms. Each step reads the
cell and every nearby shape from the texture (3–6 reads a shape), and a soft shadow takes a few
dozen steps. The fix is schedule option 2, baking the field into a 3D distance texture, so a
step is one filtered read whatever the shapes. It matters more with every later step (AO, GI),
which all march the same field.

Baked field and the shadow lag, 2026-12-08: `field_build` also bakes the distances into a 3D
texture over the grid (16 voxels a cell, 12.5 cm; 320 × 64 × 320, two half floats a voxel,
26 MB, baked on the CPU at start-up in about 0.1 s).
- A soft shadow's step is one filtered read of it. Filtering is exact where the distance is
  linear (near one flat face) and centimetres off near edges, inside corners and curves. The
  penumbra formula (nearest miss h over t × the sun's angle) magnifies those errors into dark
  lines in the corners and a wobbly crate shadow.
- So every voxel also carries a mark, set at bake time where the distances around it aren't
  linear (a second difference over 1 mm). Within a voxel of a surface the march takes the exact
  shapes, but only near marked voxels.
- Shadow rays stop once above the tallest shape, and take steps up to the margin (2 m).
- Picture: the same as the unbaked march (0.0 levels; 0.1% of pixels differ by up to 18 levels
  in the soft edges, sampling).

Where the time went, found with a step-count image (exact steps vs baked steps per pixel):
every shadow ray starts on a surface and creeps away from it, and a shadowed one creeps up to
its blocker. Both took 6–8 exact steps, 20-odd texture reads each. Flat faces don't need them,
hence the marks.

| 2560×1440, GPU ms | ZSE | Godot |
|---|---|---|
| no shadows (`COURTYARD_TRACE=noshadow`, `--shadows=off`) | 0.90 | 1.63 |
| exact hard sun ray (`COURTYARD_TRACE=exact`) | 1.33 | |
| soft shadows, unbaked march | 4.82 | |
| baked, exact shapes within a voxel of any surface | 3.52 | |
| baked, volume only (dark lines, wobbly edges) | 1.98 | |
| baked, exact only near marked voxels | 2.28 | |
| + stop above the tallest shape, longer steps | **2.11** | **2.33** (PCSS) |

At that point ZSE drew the scene itself in 0.90 ms against Godot's 1.63. Its soft shadows cost
1.21 ms against Godot's 0.70: a shadow ray takes about 15 dependent 3D reads per pixel at full
resolution. Godot renders its shadow maps once and filters a few 2D taps per pixel.

Half-resolution shadows, 2026-12-08 (as Unreal's distance-field shadows):
- A pass at half resolution (a buffer layer, `courtyard_shadow_pass`) traces the camera's ray
  and marches the sun's. It stores how much sun, the ray's length and the surface's number.
- The picture's look (`courtyard_half_look`) reads back the four nearest texels. It keeps those
  on the same shape and on the pixel's own plane, weighted by position. It holds no march of
  its own.
- `COURTYARD_SHADOW_RES=full` marches every pixel in the look instead.

| 2560×1440, GPU ms | shadow pass (0.92 Mpx) | picture (3.69 Mpx) | total |
|---|---|---|---|
| full resolution | | 2.11 | 2.11 |
| half, full-resolution march as a fallback in the look (outlines, edges: 0.8% of pixels) | 0.63 | 1.69 | 2.32 |
| half, fallback in a third pass of its own, redrawing only edges and outlines | 0.61 | 1.19 + 0.75 | 2.54 |
| **half, no fallback (kept)** | **0.61** | **1.12** | **1.73** |
| Godot, PCSS | | | 2.33 |

What this taught:
- The fallback ran on under 1% of the pixels, yet it cost 0.5 ms in the look, and 0.75 ms as a
  pass of its own, where nearly every pixel left at once. A shader that holds the march needs
  so many registers that the GPU runs few pixels at a time. Every pixel then waits on its
  texture reads, marching or not. So the march has to live in a shader of its own.
- Half resolution saves less than a quarter of the march (1.21 → 0.83 ms). The half-resolution
  pass traces the camera's ray again (about 0.2 ms), and reading back costs about 0.2 ms.
- The price: a shadow edge narrower than two pixels comes out a little stepped (0.2–0.3% of
  pixels differ from the full-resolution march). It's still cleaner than Godot's grainy edges:
  `shots/shadow_edges_half_vs_full_vs_godot.png`.

ZSE now: 1.73 GPU ms against Godot's 2.33, at the same picture (0.9–1.3 levels apart).

Review and quarter resolution, 2026-12-08 (the user: revisit everything for waste; try a
quarter of the resolution):
- **Quarter-resolution shadows** (`COURTYARD_SHADOW_RES=half` or `full` for the others). At first
  they were stair-stepped, and the thin contact shadows broke up.
- **Store the penumbra position, not the light.** The shadow pass now stores where the pixel
  lies in the penumbra before it is turned into light (`field_soft_res`: −1 .. 1 across the
  penumbra, on out to ±8). That value changes smoothly across the edge. The read-back filters it
  and turns it into light per pixel (`field_penumbra`), so the edge stays sharp between texels,
  as distance-field text does. Pixels off by more than 8 levels from the full-resolution march:
  quarter 0.4–0.6% → 0.1–0.2%, half 0.2–0.3% → 0.0–0.1%. Close-ups:
  `shots/shadow_res_compare.png`. It costs 0.04 ms: shadowed rays march a little deeper.
- **Where the picture's own time went** (no shadows, 0.90 ms): sky, tone curve and the pass
  itself 0.14; finding the surface 0.42 (every pixel tested every shape); shading 0.34.
- **Read-back shortcut.** Where all four texels lie on the pixel's shape and agree it is fully
  lit or fully dark (most of the screen), no weighting is needed: read-back 0.23 → 0.06 ms.
  This relies on the shapes being convex; carved shapes later need the plane test there too.
- **Screen rectangles.** Each frame the CPU projects every shape's world box. A pixel tests only
  the shapes whose rectangle covers it, as a rasterizer pays only for what covers a pixel:
  −0.13 ms here. Before this, the cost grew with every prop for every pixel.

| 2560×1440, GPU ms | shadow pass | picture | total |
|---|---|---|---|
| half resolution (before the review) | 0.61 | 1.12 | 1.73 |
| quarter resolution | 0.25 | 1.12 | 1.38 |
| + penumbra position stored | 0.29 | 1.13 | 1.43 |
| + read-back shortcut | 0.29 | 0.96 | 1.25 |
| **+ screen rectangles (now)** | **0.29** | **0.82** | **1.12** |
| Godot, PCSS soft shadows | | | 2.33 |

ZSE now: 1.12 GPU ms, 1.31 ms a frame (about 760 fps); Godot 2.33 GPU ms, 2.76 a frame. The
pictures are 0.9–1.3 levels apart.

Lower still, 2026-12-08 (`COURTYARD_SHADOW_RES=6` or `8`): 1/6 1.01 ms, 1/8 0.98 ms (shadow
pass 0.18 and 0.16 against 0.29 at 1/4), with 2–4 times as many pixels off. The ball's shadow
gets wobbly edges and the column's contact shadow breaks into blobs
(`shots/shadow_res_lower.png`). The pass no longer shrinks with its pixel count: its fixed
costs stay, and rays further apart run less coherently. 1/4 stays the default.


Thin shadows, 2026-12-08 (the user: the column's shadow is very jagged while the camera turns,
and the jaggies go away closer up):
- **Cause.** Far off, the column's shadow along the ground is 2–3 pixels tall, under one
  quarter-resolution texel. Some texels fell inside it and most didn't, so blending turned it
  into a row of beads that crawled as the camera turned.
- **Fix: store how the penumbra position changes, and extrapolate.** The shadow pass also
  stores its change across the screen (`field_soft_res_grad`: the field's normal at the nearest
  miss over w·t, which the envelope theorem makes the whole change). Where it changes by more
  than its own width from one texel to the next, the read-back extrapolates from the lit
  texels instead of blending, which finds a shadow lying between them. Elsewhere it blends as
  before.
- **Kept out:**
  - gradients from texels in shadow (the nearest miss lies inside the wall, on its middle,
    where the way out flips from face to face: noise);
  - the march's own nearest miss (a golden-section search refines it, value and gradient;
    unrefined, sharp far edges got a step at every texel);
  - extrapolation across wide penumbras (mottled).
- **Pictures:** `shots/shadow_thin_extrapolated.png` (full resolution, before, now, over 0.8 s
  of the walk). The strip stays whole; its width still varies by about a pixel where no texel
  lands in the thin lit band between it and the wall. Pixels off by more than 8 levels from the
  full-resolution march: 0.135% → 0.109%.
- **Cost:** 1.98 → 2.17 GPU ms (shadow pass 0.30 → 0.37, picture 0.855 → 0.97).
  - Extrapolating only after the fast path matters: done for every pixel it cost 0.1 ms more.
  - The 32-bit layer costs nothing.
  - Also tried: gradients along the surface instead of the screen (no better).

## Step 4: ambient occlusion (rung 4, 2026-12-08)

The file's `ambient_occlusion` (radius 1 m) darkens the sky's light, not the sun's, near
geometry.

- **Godot:** the Environment's SSAO at its defaults (radius 1, intensity 2, power 1.5, quality
  medium, half size). Its own shader (scene_forward_clustered.glsl) multiplies the sky's light by
  the AO, then dims the sky's reflection by how bright that occluded light is ("specular
  occlusion"). `--ao=off` turns it off.
- **ZSE:** `courtyard_ao`, after Unreal's distance-field AO.
  - Five cones (one along the normal, four tilted 45°) each read the baked field volume at four
    distances out to 0.9 × the radius. A sample's occlusion fades towards the radius, as SSAO's
    samples do.
  - Strength 0.3 and the falloff were fitted to Godot's darkening along a wall's foot, measured
    in shade and fitted with an offline model of the crease rather than by trial shots.
  - It runs in the quarter-resolution shadow pass and is stored in that layer's free fourth
    channel. The look reads it back with the same surface-aware weights as the shadow.
  - It adds no pass, no ray and no surface search.
  - The shared `pbr_ambient` now takes the AO and does Godot's specular occlusion.
  - `COURTYARD_AO=off` turns it off; `COURTYARD_AO=<metres>` sets another radius.
- **Pictures** (`shots/godot4`, `zse4`, `zse4_full`, `*_noao`; darkening ×4 side by side in
  `shots/ao_godot_vs_zse_*.png`, Godot on top):
  - The same places darken in both: wall feet, corners, the ball's contact, around the crate.
  - Mean darkening: Godot 0.37/0.53/0.12 levels (walk_3s/walk_9s/high), ZSE 0.28/0.38/0.11.
  - Godot's darkest spots go a little further (24 levels against 16), mostly in vertical
    corners, which SSAO darkens more than a crease.
  - ZSE vs Godot overall: 1.0–1.4 levels apart (0.9–1.3 without AO).

| 2560×1440 | frame ms (fps) | GPU ms | AO's cost |
|---|---|---|---|
| Godot, no AO | 2.77 (361) | 2.35 | |
| **Godot, SSAO** | **3.29 (304)** | **2.85** | **0.50** |
| ZSE, no AO | 1.32 (759) | 1.13 (pass 0.29, picture 0.83) | |
| **ZSE, field AO** | **1.37 (732)** | **1.17 (pass 0.34, picture 0.83)** | **0.04** |

**Why it is cheap:** the playbook applied from the start.
- AO varies slowly, so it lives at the shadow's quarter resolution.
- The surface is already found there.
- Each sample is one texture read of the baked volume; there are no exact shapes, because AO
  tolerates the volume's small errors.
- 20 reads per texel at 1/16 of the pixels, against SSAO's full-screen depth and normal
  passes, sampling, blur and upscale.

**Sky visibility**, the long-range form (cones out to several metres: the courtyard's walls
hiding the low sky), is left for step 5. Godot has no counterpart without GI; SDFGI is the
comparison there.

## Step 5: global illumination (rung 5, 2026-12-08)

The file's `global_illumination` replaces the sky's unblocked light. Two things change:
- **Bounce:** sunlit ground and walls light the shade around them.
- **Blocked sky:** the walls hide part of the sky.

Both engines keep step 4's AO on top.

- **Godot:** the Environment's SDFGI at its defaults (4 cascades, 0.2 m cells, bounce feedback
  0.5). It is real time, with no baking. `--gi=off` turns it off.
- **ZSE:** a grid of light probes (after DDGI) traced through the scene field's baked volume.
  - **Probes:** 2 m apart over the 40 m ground, 4 levels from 0.5 m up (20 × 4 × 20 = 1600).
  - **Rays (`courtyard_gi_rays`):** each probe casts 64 rays every frame, turned at random.
    - A ray that meets a surface brings back the sun on it, with a hard shadow ray.
    - It also brings back the probes' light at that spot from the frame before, so light
      keeps bouncing. Full strength since the path-traced check below (`COURTYARD_GI_BOUNCE`;
      the step-5 numbers were measured at 0.5, Godot's bounce feedback; it costs nothing either
      way).
    - A ray that meets nothing brings back the sky.
  - **Probe update (`courtyard_gi_update`):** projects the rays onto 9 coefficients per probe
    (the sky's form, `pbr_sh`). It blends them into the probes' kept light (95% of the previous
    frame's).
  - **Per pixel (`courtyard_gi_pass`):** at the shadow's quarter resolution, reads the 8 probes
    around each surface. A short march through the field drops probes behind a wall, so outside
    light doesn't leak in.
  - **Picture:** filters the result with the shadow's weights.
  - **New engine feature, `set_layer_state`:** a fixed-size layer that keeps its image between
    frames. Two images swap each frame, and a layer's own looks read last frame's.
  - `COURTYARD_GI=off` turns the GI off.
- **Read-back fixes this needed.** Bounced light differs a lot between faces, which the shadow
  rarely did.
  - Texels now carry their face, not only their shape. Otherwise a wall's top face bled into its
    side face (jagged wall tops).
  - A pixel with none of its four texels on its own surface takes the nearest one that is.
  - A probe counts as hidden only when the way to it enters a shape. Otherwise texels in inside
    corners lost every probe and fell back to ones outside (beads along corners).
- **Energy check.** With every probe ray made to see only the sky, ZSE's GI reproduces the plain
  sky lighting to within 0.2 levels. The probes, rays and coefficients are right.
- **Pictures** (`shots/godot5`, `zse5`, `*_nogi`; `shots/gi_zse_vs_godot_*.png`, ZSE on top;
  `shots/gi_change_godot_vs_zse_*.png`: what GI changes, grey = nothing, Godot on top):
  - The same walls warm up and the same shade darkens; props pick up bounce in the same places.
  - The pictures are 5.4–6.3 levels apart, against 1.0–1.3 with GI off in both.
  - Part of the gap: SDFGI's sky light is stronger and bluer than Godot's plain sky ambient. Its
    probe rays read a blurred sky texture with their own constants, and that replaces the ambient.
    Open ground outside, which GI should leave alone, gets brighter in Godot (shade 58 → 67
    levels). Scaling ZSE's sky rays by 1.4 brings the high view from 6.3 to 3.6 levels apart, but
    not the walking views.
  - The rest is how the two approximations spread light:
    - Godot's walls are blotchy, a known SDFGI trait.
    - Godot's ball is darker underneath. ZSE's probes, 2 m apart, can't see the dark ground in the
      ball's own shadow right under it, and short-range AO covers that only partly.
  - ZSE's GI is consistent with its plain sky lighting by the energy check. Godot's SDFGI isn't
    consistent with Godot's own.
  - Run-to-run noise: 0.1–0.2 levels.

| 2560×1440 | frame ms (fps) | GPU ms | GI's cost |
|---|---|---|---|
| Godot, no GI (SSAO on) | 3.29 (304) | 2.85 | |
| **Godot, SDFGI** | **5.54 (180)** | **5.12** | **2.27** |
| ZSE, no GI (AO on) | 1.42 (705) | 1.22 | |
| **ZSE, probe grid** | **2.18 (459)** | **1.96** | **0.75** |

ZSE's GI, GPU ms:
- probe rays 0.46;
- probe update 0.05;
- per-pixel probes at quarter resolution 0.31;
- shadow pass 0.30;
- picture 0.84.

Parts, measured by switching them off:
- **Ray pass:** the rays' own march, normal and material about 0.30; the sun ray at each hit
  0.15; the bounce lookup 0.01.
- **Per-pixel pass:** line-of-sight marches 0.12; reading the probes' coefficients 0.11; AO 0.06.
- Starting the line-of-sight march from the point pushed off the surface, as DDGI does, saved
  0.04 ms. Starting on the surface made ground rays creep along it.

Left for step 6, where moving and breaking objects decide how often probes must be refreshed:
- re-tracing only part of the probes each frame (the scene is static now);
- baking the sun's visibility at the hits into a volume.

## Step 6a: holes in a wall (rung 6a, 2026-12-09)

The first half of step 6 (destruction): the end state of three hits on the east wall, standing
still. The sun shines in over that wall, so each hole drops a patch of sunlight on the courtyard
floor and changes the bounced light: shadows, AO and GI all have to see it. Step 6b will make
the hits happen live, with debris.

**One fracture for all three renderers.** The file's `destruction` names the wall, a cell size
(0.45 m), two layers through the wall's thickness, a jitter (0.25 of a cell), a seed and the
hits (centre, radius). The wall is cut into Voronoi cells, one seed per cell of a grid moved by
an integer hash (pcg) that Odin, Python and GDScript compute alike. A hit removes the cells
whose seed lies within radius × (0.8 + 0.4 r) of it, which makes the edges ragged. Broken faces
get the `rubble` material. 86 of the wall's 1144 cells go; ZSE and `fracture.py` print the same
count and checksum. `fracture.py --check` confirms that the nearest seed always lies among the
27 grid cells around a point's own (0 misses in 20 000 points), which is what the shaders search.

**Godot, the classic way:** the pieces are pre-fractured offline (`fracture.py`, as a game
would use Blender's cell fracture), loaded as one mesh with two materials (4778 + 734
triangles), replacing the wall's box. **Mitsuba:** the same pieces as OBJ files.

**ZSE: a breakable box in the scene field** (an engine feature, `engine/field.odin`):
`field_fracture` cuts a box, `field_break` removes cells. The seeds are worked out once on the
CPU and stored, one texel per cell, so the shaders never hash.
- Camera rays still meet the wall's box exactly. Only a ray entering it inside a hole's box
  walks the removed cells, face to face (each face the plane between two seeds), until it
  reaches a cell that is left or comes out through the hole (`field_fracture_hit`, 26
  neighbours a step, no marching).
- For shadows, AO and GI the field's distance leaves the removed cells out. Near a hole it is a
  bound: the distance across the face to the nearest cell of the other kind, or inside a removed
  cell the seed's clearance less the way from it (`field_fracture_dist`).

**What it cost, and the fixes** (Godot's broken wall costs it +0.14 GPU ms, more triangles):
1. First version: **+0.65 ms**, nearly all in the shadow pass (0.34 → 0.88). Measured by
   switching parts off. The hole distance itself was the cost, not register pressure: the same
   code compiled in with no holes cost +0.01. A heat map of the calls showed where: rings around
   each sun patch, rays passing within a voxel of a hole's rim. Every march step there takes the
   exact path, 20+ calls of a 27-cell search.
2. Listing each cell's faces towards cells of the other kind (instead of testing 18 neighbours)
   saved 0.12; clipping the holes' boxes to the wall and skipping exact steps deep inside the wall
   saved nothing. Both were taken out again.
3. **The fix: bake it.** Around each hole, `field_build` bakes that bound into a brick of
   2.5 cm voxels (three bricks, stacked in one 3D texture, `u_field_fine`, unit 16), and near a
   hole a query is one filtered read. Shadow pass 0.88 → 0.43; the picture is the same within
   0.03% of pixels. This is the sparse distance volume the step was planned with
   (Claybook's way).
4. Letting the brick decide wall pixels before the camera ray's cell search made the picture
   0.11 ms slower (one more texture read in the camera's loop): reverted.

Result: **ZSE +0.18 ms (1.62 → 1.79), Godot +0.14 (3.14 → 3.29).** ZSE's share: shadow +0.09,
picture +0.06 (the cell walks), GI +0.03. Breaking the wall adds 105 ms to the field's one-time
CPU build (140 → 245 ms), mostly the bricks; 6b's live hits will need just the new hole's
brick and its part of the volume re-baked.

**The sun patches at quarter resolution:** first they came out spiky. The read-back extrapolated
from each texel with the penumbra's gradient, but near a hole the field is only a bound (to the
plane of the nearest broken face, while the nearest point is often a corner), so the gradient
pointed wrong. `field_exact` now tells where the field is only a bound, and there
`field_soft_res_grad` gives no gradient, so those texels blend: smooth patches, 0.11–0.15% of
pixels off from the per-pixel march (0.109% before the holes).

**Against the reference:** the holes change the whole-frame numbers by less than 0.5% (they're
a small part of each picture); see the table under "Ground truth". Locally:

| area, physical set | ZSE | Godot |
|---|---|---|
| walk_9s, hole A (wall, broken faces) | −0.9%, 2.2 levels | +0.1%, 3.4 levels |
| high, the holes | −4.1%, 3.1 levels | +6.5%, 4.3 levels |
| high, the sun patches | −1.8%, 1.6 levels | **+24%, 11.7 levels** |

ZSE's patches have the reference's shapes (the smallest is a little rounder, from blending);
Godot's are wider and blurred by its shadow-map filtering (the high view's areas also hold the
shade around them, where Godot's SDFGI is too bright from up high). In walk_9s the
floor around the patches is 13% too dark in ZSE: the wall foot's shade, as at rung 5.

## Step 6b: live hits and debris (rung 6b, 2026-12-09)

The file's `destruction.live`: the wall starts whole and each hit lands at its time in the
walk's 12 s loop (2.5, 5.0, 7.0 s); the loop starting over mends the wall and clears the
debris. Every removed cell flies off as one piece, its own Voronoi cell, with the start
velocity and spin of the file's `debris` note (the same hash chain in both engines: ZSE's 86
pieces match `fracture.py`'s centres, volumes, velocities and spins to 1e-5). Both run on a
fixed clock, 1/60 s per frame: ZSE with `ZSE_FIXED_DT`, Godot with its own `--fixed-fps 60`
(one physics tick per frame).

**Godot** (`main.gd`): the wall's mesh and trimesh collision shape become the next stage of
`wall_east_live.json`; the pieces are `RigidBody3D`s with a `ConvexPolygonShape3D` from their
hull points, the file's friction and restitution in a `PhysicsMaterial`; ground, walls and
props get static colliders. Default physics: the project has no `physics_engine` line, so
DEFAULT, which is still GodotPhysics3D in 4.6 (only new projects get Jolt, written into their
project.godot). With Jolt (an `override.cfg`, one run) physics took 0.83 ms instead of 2.89,
the GPU the same, but 45 pieces stayed jammed in the holes (GodotPhysics 7, ZSE 2): the pieces
start touching each other and the hole's faces. A two-sided wall trimesh jammed 14 in
GodotPhysics; it is left one-sided (Godot's default).

**ZSE**:
- *The hit* (`field_break`, `field_refresh`, engine `field.odin`): only what changed is baked
  again: the new hole's 2.5 cm brick (uploaded alone into a brick texture with spare room) and
  the coarse volume around it (± the 2 m margin), on a persistent pool of worker threads, as
  half floats. The static field's build went 115 → 23 ms; a hit costs 2.9–5 ms of CPU, once.
- *The pieces* (`debris.odin`, the game's): the engine's `field_cell` gives a cell's planes;
  the piece is cut from them (corners, faces, centre of mass, volume, inertia of its box). The
  solver steps 4 times a frame: gravity, each corner against the scene field on the CPU
  (`field_distance`: impulses with restitution and Coulomb friction, pushed out by the
  deepest), flying pieces' corners against each other's planes, and a piece slow for 0.3 s
  freezes. 0.23 ms a frame on average.
- *Frozen pieces go into the scene field* as convex shapes (`field_add`, new kind `Convex`,
  `baked_only`): they are in the baked volume's distance (so occlusion and GI see the rubble)
  and in the CPU's queries (so pieces pile up on them), not in the GLSL shapes' lists nor in the
  soft shadows' march (the volume's new fourth channel, the distance without them). Each
  freeze refreshes the field around it: 1.1 ms on average (a piece is skipped where even its
  ball is farther than what was found). The loop's reset removes all 86 at once; overlapping
  boxes are merged before baking (23 → 5.6 ms).
- *Drawing* (`courtyard.glsl`, `debris_trace`, `debris_shadow`): every frame the CPU uploads the
  pieces (their planes in the world) to `u_game0`. First version: with two masks, the 16-pixel
  screen tiles each piece's ball may cover and 0.25 m bins across the sun; a camera ray tested
  its tile's pieces exactly (convex polyhedron: the planes' entering and leaving distances), a
  lit pixel the pieces of its sun bin (hard shadows, per pixel: at the shadow pass's quarter
  resolution they were stair-stepped). Now the pieces are rasterized into two maps first
  (below). A piece's pixel blends the four shadow texels plainly (it is in no soft shadow's
  march).

| 2560×1440, ZSE picture's GPU ms | picture | debris's share |
|---|---|---|
| holes only | 1.42 | |
| first version (32-pixel tiles, pieces beside the eye on every pixel, header from the texture) | 2.17 | +0.75 |
| + pieces outside the view's sides culled | 1.87 | +0.45 |
| + 16-pixel tiles, nearest-hit bound, world planes, header in the uniforms | 1.77 | +0.35 |

Of that +0.35: finding the candidates (tile and bin masks) 0.11, the ball tests 0.17, the
shadow planes 0.09; the camera rays' plane tests cost next to nothing. That was the per-pixel
search a rasterizer does in hardware, so it went:

*Rasterized debris* (the same afternoon). Before the passes that trace, each piece is drawn
as a quad into two maps, by two instanced looks (`debris_screen_look`, `debris_sun_look`):
- the screen's (`LAYER_DEBRIS`, a full-resolution buffer layer): its quad bounds the piece's
  projected corners; each texel's ray meets the piece exactly and writes which piece and how
  near, packed in one 32-bit float as (65535 − mm) × 128 + piece, blended by `Max`, so the
  nearest wins as with a depth test;
- the sun's (`LAYER_DEBRIS_SUN`, 1024² over the pieces' extent seen along the sun, a state
  layer cleared each frame): the same, rays coming down the sun.

A camera ray (picture and the quarter-resolution passes) then tests the one piece its texel
names, and a lit pixel the one piece over it in the sun's map; only if that misses (a lit face
of it, or past its edge with a lower piece in the way) the pieces of the four texels round it.
The engine gained what this needed: one-channel float layers (`single`), state layers cleared
and blended each frame (`clear`), `layer_texture_id` (the maps go to the looks as game
textures, as each look reads two layers already), and `u_screen` set for every look that
names it (it was set only for looks sampling a layer, so the quarter-resolution passes read
the map at the wrong place at first). And `debris_shadow` left `courtyard_sun`: the shadow pass
never calls it on its default path but carried its code, which cost it registers (0.05 ms).

| 2560×1440, GPU ms, one session | picture | the two maps | shadow, GI passes | all looks |
|---|---|---|---|---|
| no debris | 1.336 | | 0.639, 0.347 | 3.098 |
| rasterized debris, ball-sized quads, RGBA32F maps | 1.555 | 0.240 | 0.645, 0.364 | 3.588 |
| + quads round the projected corners | 1.555 | 0.150 | 0.643, 0.364 | 3.500 |
| + one-channel maps | 1.548 | 0.142 | 0.635, 0.362 | 3.473 |
| **+ neighbours for shadows, `debris_shadow` out of the shadow pass (now)** | **1.480** | **0.141** | **0.628, 0.362** | **3.398** |

That was +0.30 GPU ms against Godot's +0.25: the picture +0.14 (its own piece shadows 0.08
of it), the maps 0.14. But the sun's map moved the pieces' shadow edges by up to half its texel
(1-pixel lines along the ground shadows, slivers in the pile), for a saving the user judged too
small. So:

*The middle way (now)*: the screen's map for camera rays, the per-pixel sun bins back for the
shadows (`debris_shadow`: the pieces listed in P's 0.25 m bin across the sun, met exactly), the
sun's map and its look gone. The bins now bound each piece's corners seen along the sun, not
its ball, so fewer pieces are listed per bin. Shadows are exact again, and it is no slower:

| 2560×1440, GPU ms, one session | picture | screen's map | shadow, GI passes | all looks |
|---|---|---|---|---|
| no debris | 1.439 | | 0.631, 0.347 | 3.191 |
| **screen's map + per-pixel shadows (now)** | **1.604** | **0.059** | **0.632, 0.366** | **3.451** |

Debris +0.26 GPU ms against Godot's +0.25 (reports `zse_rung6b_mid*_1440p.txt`). Against the
first version's shots: walk_3s identical, `high` 48 pixels off by more than 32 levels, walk_9s
89, in 15 spots deep in the pile, where a quarter-resolution texel's ray just misses the piece
its map texel names; no shadow-edge lines (`shots/rung6b_debris_mid.png`: first version above,
now below). The engine additions stay (one-channel and cleared layers, `layer_texture_id`,
`u_screen` for every look); `clear` has no user now. The per-pixel sources are kept in
`archive/debris_perpixel/`. Tried and dropped: the
four texels round every camera ray too (for the quarter-resolution passes' edges: +0.17 ms on
the picture alone, from the loop in a function every pass inlines). The sun-map version
against the per-pixel search's shots: walk_3s identical, `high` 260 pixels off (54 by more than 32 levels),
walk_9s 1310 (399): 1-pixel lines along the pieces' ground shadows (an edge moves by at most
half a sun-map texel, ~1 cm, as with any shadow map), a few grazing slivers deep in the pile,
and faint spots where a quarter-resolution texel's ray just misses the piece its map texel
names (the sun-map version: `shots/rung6b_debris_raster.png`). Earlier, also of no use: a
plain blend for pieces' pixels in the read-back alone, re-specifying the texture each frame
(the driver's wait just moves to the next GL call), probe rays without the rubble (their +0.1
ms in the live scene is the wall being whole for part of the loop: a whole wall costs the
probe rays 0.80 ms, three holes 0.72).

Not the same in both: where pieces come to rest (two solvers; ZSE's slide farther, median
2.3 m from the wall against Godot's 1.4), Godot's GI doesn't light moving bodies (its pieces
are darker in shade), and Godot's hits cost nothing on the CPU (a mesh swap) against ZSE's
2.9–5 ms field refresh. Frame spikes: ZSE max 9.9 ms (the loop reset), Godot 11.9.
Shots: `shots/zse6b`, `shots/godot6b`, side by side in `shots/rung6b_side_by_side.png`.

## Step 7: a town, probes that follow the camera (rung 7, 2026-12-09)

Until now ZSE's probe grid covered `courtyard.json`'s 40 × 40 m ground, 2 m apart, and never
moved; Godot's SDFGI keeps cascades of probes round the camera wherever it goes. Rung 7 puts
that to the test in a larger scene, `town.json`: the courtyard inside a town of 26 buildings
on a 100 × 100 m ground (a 50 × 10 × 50 grid at 2 m would be 25,000 probes).

ZSE's GI now has cascades (the file's `global_illumination.cascades`; 0: the fixed grid, as in
`courtyard.json`, which draws as before):
- three grids of 16 × 4 × 16 probes, 2, 4 and 8 m apart (32, 64 and 128 m across), centred on
  the eye in whole steps of their spacing. They scroll without copying: a probe keeps its texels
  at its index modulo the grid's size, and those that come in at one side take the slots of
  those that left at the other and start afresh (their age is kept in the alpha, and a young
  probe counts less until it has gathered 16 frames);
- a surface takes the finest grid that holds it, blended into the next over the last two
  spacings before its edge;
- probes whose place lies in a building step out along the field's gradient (up to 0.45 of a
  spacing, as DDGI relocates them): at 8 m whole corners of the coarse cells fell inside
  buildings, and faces between them came out black;
- the finest grid is updated every frame, the coarser two take turns, with 32 rays a probe
  instead of 64, and probes still inside a building cast none.

| ZSE's GI in the town, GPU ms | rays | picture | shadow pass | GI pass | update | total |
|---|---|---|---|---|---|---|
| no GI | | 1.95 | 0.66 | | | 2.62 |
| 3 cascades, all every frame, 64 rays | 2.34 | 2.52 | 0.60 | 0.52 | 0.07 | 6.04 |
| coarse ones take turns, buried probes cast none | 1.64 | 2.48 | 0.59 | 0.52 | 0.05 | 5.28 |
| **and 32 rays for the coarse ones (now)** | **1.29** | **2.49** | **0.58** | **0.52** | **0.05** | **4.93** |

The first version lagged Godot by 1.1 ms (GI +3.42 against SDFGI's +2.32), so it was cut down
before writing this up. The two cuts change the pictures by no more than the rays' own noise
(the same view in two runs: 0.12–0.22 levels on average; full against fewer rays: 0.12–0.17).
The picture look costs 0.5 ms more with GI than without, though reading the GI layer itself
costs 0.04 ms (measured by leaving it out): more GPU work in flight, not more work in the look.
The courtyard, still one fixed grid: 3.53 GPU ms (was 3.45; the GI pass +0.05 for the cascade
loop and the moved probes' offsets, within the 0.1–0.2 ms between sessions).

Found on the way, and fixed for both scenes:
- GLSL leaves `%` of negative numbers undefined, and NVIDIA's driver gave wrong slots for grid
  indices below 0 (`gi_mod` now uses `floor`).
- Shadow edges: the shadow pass's golden-section search for the nearest miss
  (`field_soft_res_grad` in prelude.glsl) could reach a step past the march's end, out through
  the top of the field's grid, where `field_dist` is the distance to the grid: near 0, a false
  near miss. The town's tall buildings bring the grid's top close and drew dark stripes 2 m
  apart on lit walls and specks on far ones; in the courtyard it had widened the north wall's
  shadow edge by about a pixel. Now the search stops at the march's end.
- Where none of the 16 texels round a pixel lies on its surface (thin far faces), the GI and AO
  were read from the four nearest anyway, sky texels included, which hold 0: black slivers.
  Now only texels on some surface count, and with none the pixel takes the open sky's light.
- The fountain (a capsule as tall as it is wide, so no straight part) was missing from ZSE's
  picture, only its shadow drawn: the camera ray's capsule test divided 0 by 0 there. Such a
  capsule is now met as a sphere (found by the user in the first shots).
- Walls in shade showed curved light and dark bands, stepped on faces seen edge-on (found by
  the user with Space, at 30.8 s of the walk): the probes' visibility test was all or nothing
  (a march to the probe 5 mm into a shape dropped it), so a probe's weight jumped where the way
  to it crossed a building's corner. It now fades out over a tenth of the spacing of depth
  (`gi_clear`); the GI pass +0.03 ms. No view got brighter on average (no new leaks).
- The field's baked volume is 8 voxels a cell (25 cm) where 16 would pass 16 M voxels (the town:
  about 900 MB at 16); `COURTYARD_FIELD_VOXELS` overrides. The looks hold 30 shapes now
  (`MAX_SHAPES` 32).

Godot's town is its default SDFGI, which follows the camera by itself. Its pictures (see
`shots/rung7_side_by_side.png`, ZSE left) agree with ZSE's: ZSE's shade is warmer by its
bounce (1, physical, against Godot's 0.5), and Godot's SSAO darkens some shaded faces near their
edges more. Not compared against a path-traced reference.

Run (both with the file's walk; Godot `--fixed-fps 60` as for rung 6b):

    godot --path . --fixed-fps 60 -- --scene=../town.json --fullscreen --bench=10 --report=../reports/godot_rung7_gion.txt
    COURTYARD_SCENE=../courtyard/town.json COURTYARD_FULLSCREEN=on ZSE_FIXED_DT=0.016667 ZSE_PROFILE_SECONDS=10 ZSE_PROFILE_WARMUP=2 ZSE_PROFILE_OVERLAY=off build/courtyard.exe

## Scene shapes: the engine's shape map (2026-12-10)

M1 of the house work (`../zero_sprite_engine-main/docs/PROCEDURAL_OBJECTS.md`). The courtyard
no longer keeps its own list of at most 30 shapes for the camera's rays: the shapes are the
engine's scene field's, and the engine's shape map (`engine/shapes.odin`) draws a quad round
each one's box seen from the eye, each pixel meeting its shape exactly and keeping the nearest
(nearness and number in one float, `Max` blending). A look then meets only the shape its pixel
names. The sun's map is built by rays through the field's grid (`field_trace`), and the debris
pieces are the field's moving shapes, drawn into the same map. Boxes can be turned any way
(props' `pitch` and `roll`), and convex shapes of any number of planes are seen and cast exact
shadows like the rest: what the house's beams and roof slabs need.

| GPU ms, 1440p, GTX 1070 | before | after |
|---|---|---|
| courtyard | 3.32 | 3.63 |
| town | 4.34 | 3.42 |

Alternating runs. The town's picture costs less (each pixel meets one shape, not up to 30);
the map costs 0.13 ms there and 0.44 ms in the courtyard, where the broken wall's cells are
walked in the map and again in the picture, so the courtyard is 0.3 ms slower (still well under
Godot's 5.27; not chased). A first measurement gave 2.93 / 2.85: it ran with a bug since fixed
(the map's quads placed for the window's size before it went fullscreen, so the right and lower
parts of shapes were missing; the user's Space snapshots of the first loop showed it). Pictures: every view of both scenes within the run-to-run noise of
the old build (±3 levels, which the probes' random rays give), but for single pixels on outlines
(a ray grazing an edge now decides the other way within 32 bits) and the debris pile's soft
dark blotches, which move a little (pieces take their light from the four nearest
quarter-resolution texels, as before). First fix on the way: any shape reaching behind the eye
had a whole-screen quad (the old debris map's rule), 6 screens of pixels a frame in the town,
1.4 ms; now each box is clipped at the near plane. The old code, build, shots and profiles:
`archive/before_scene_shapes/`.

`house/tilt_test.json` (ZSE only: Godot's build doesn't read `pitch` and `roll`) has a slab
pitched 35°, a crate turned on all three axes and a plank rolled against a wall; their faces,
normals and shadows are right. `COURTYARD_DEBUG=id|normal|material|sun|ambient|map` shows those
instead of the picture.

## A generated house in the town (M3, 2026-12-10)

M3 of `../zero_sprite_engine-main/docs/PROCEDURAL_OBJECTS.md`: House2, rebuilt by ZSE's house
generator (`house/fit/`, M2), stands in place of block_7 in `town_rebuild.json` (written by
`house/make_town_rebuild.py`: town.json less block_7, plus the house's materials and `houses`;
the house's four views). All three renderers draw the same shapes in the same place: ZSE
generates them from `house/fit/house2.json` at start (989: 55 boxes, 934 convex), Godot reads
`house/fit/house2.obj` (the generator's OBJ, `main.gd`'s `_obj_mesh`), Cycles the same OBJ
(`reference/blender_reference.py --house house/rebuild_house.json --flat`, which also prints
where it put it: `HOUSE at`).

| the town with the house, 2560×1440 full screen | ZSE GPU / frame ms | Godot GPU / frame ms |
|---|---|---|
| without the house (block_7 a box; M1) | 3.42 | 5.11 |
| **with the house** | **3.57 / 3.78** | **5.13 / 5.53** |

Reports `reports/zse_m3_house_1440p.txt`, `reports/godot_m3_house.txt`. Two engine fixes on
the way, both met first here:
- the probes' rays found the material at their hit by walking the hit's grid cell (field_dist):
  around the house a cell lists a hundred beams, and that walk cost 3.4 ms (ZSE 7.11 against
  Godot's 5.13). The field's bake now keeps each voxel's nearest shape's material in a second
  3D texture (`field_material`, one texel). Courtyard pictures change only near the rubble:
  baked-only shapes, so the old walk never found them and the wall over the pile got its light
  bounced off the wrong material, now off the rubble (a little lighter: walk_9s 0.6% of pixels
  > 16 levels against the archived shots; the town ≤ 0.001%);
- a convex shape's distance was the furthest of its planes, which past a thin wedge's edge stays
  near 0 for metres: three bargeboards cast a pale ghost shadow 10 m off through the baked
  volume (only ZSE: Godot and Cycles draw faces). It is now also bounded by the shape's box.

Against Cycles (`house/fit/judge_engines.py`, linear tone mappers, 1600×900; the house's region
is where ZSE's picture changes when the house is left out, so the house, its shadow and the
light it bounces; brightness against Cycles, mean |difference| in display levels over 4×4
blocks, share of blocks off by more than 16):

| view | ZSE bright / levels / >16 | Godot bright / levels / >16 |
|---|---|---|
| house_front | +11.1% / 5.89 / 6.0% | +8.5% / 6.15 / 7.9% |
| house_corner | +27.2% / 10.50 / 30.0% | +23.1% / 10.30 / 29.7% |
| house_detail | +11.7% / 6.69 / 7.2% | +10.9% / 6.98 / 8.4% |
| house_high | +7.4% / 3.59 / 0.8% | +7.6% / 5.84 / 7.0% |

Sheets `house/reference/engines_judge/vs_cycles_<view>.png`. ZSE is as close as Godot or closer
in every view (its exact shadows: Godot's shadow map draws the beams' shadows blocky). Both
engines were brighter than Cycles by about the same, most in shade: ZSE's shading has since
been fitted to Cycles' (below, "Fitted to Cycles"), which brought ZSE to +0.2–3.7% in the
house's region and ±1% over whole pictures.

Commands (from the engine folder, then `godot/`):

    COURTYARD_SCENE=../courtyard/town_rebuild.json COURTYARD_TONEMAP=linear COURTYARD_SHOT_WAIT=120 COURTYARD_SHOTS=<dir> build/courtyard.exe
    godot --path . -- --scene=<abs>/courtyard/town_rebuild.json --tonemap=linear --shots=<dir>
    COURTYARD_SCENE=../courtyard/town_rebuild.json COURTYARD_FULLSCREEN=on ZSE_FIXED_DT=0.016667 ZSE_PROFILE_SECONDS=10 ZSE_PROFILE_WARMUP=2 ZSE_PROFILE_OVERLAY=off build/courtyard.exe
    godot --path . --fixed-fps 60 -- --scene=../town_rebuild.json --fullscreen --bench=10 --report=../reports/godot_m3_house.txt

### Light check: is Cycles dim? (2026-12-10)

No. `light_check.json` (the town's sun, sky, GI and materials; flat ground and one 10 m wall;
`light_check_sky.json` the same with the sun's energy 0) in Cycles (Lambert and Principled), ZSE
and Godot, linear tone mappers, luminance per patch (`house/reference/light_check/`):

| | sky | wall in shade | ground in sun | ground in shade |
|---|---|---|---|---|
| Cycles Principled | 0.2133 | 0.0746 | 0.1644 | 0.0328 |
| ZSE | −0.1% | +11.3% | −0.1% | +10.1% |
| Godot | −0.1% | +13.9% | +7.9% | +33.3% |
| sky only: Cycles / ZSE | | 0.0629 / +8.4% | 0.0324 / +4.9% | 0.0323 / +8.0% |

- Cycles' lights are right: its sky is the engines' to 0.1%, and on Lambert ground the sun adds
  0.1075 against albedo × cos = 0.1058. Its Principled material is brighter than Lambert, not
  dimmer (sunlit ground +21%).
- ZSE's sunlit surfaces match Cycles; its shade is 10–11% bright. Of that, the sky's light
  alone is 5–8% bright (on open ground too, so the ambient shading, not occlusion), and the sun
  bounced onto the wall 26% (Cycles 0.0117, ZSE 0.0148). The ambient shading was fitted to
  Mitsuba's Principled ("The shade fix": Burley's albedo at the viewing slant), and Mitsuba and
  Cycles were only cross-checked with Lambert materials.
- Godot is brighter still, in sun and more so in shade.

### Fitted to Cycles (2026-12-10)

`reference/cycles_furnace.py` measures Cycles' Principled BSDF on a sphere seen straight on:
under light from every direction alike (its directional albedo, per roughness 0.3–1 and
albedo, `cycles_furnace.json`) and lit by a sun at 70° from the view. What it showed:
- Cycles' diffuse is plain matte times a factor of the viewing slant only (0.96 straight on,
  0.91 at a grazing view at roughness 0.9, 0.62 when smooth): the specular layer's share.
  ZSE's Burley diffuse (Godot's) sent 3% more straight on and up to 42% more where lit or seen
  at a slant, and its ambient factor (fitted to Mitsuba's Burley on 2026-12-09) up to 37% more.
- Its sun reflection is GGX with Smith's exact height-correlated masking and the exact Fresnel
  of IOR 1.5 (to 0.5%); Godot's approximations of both left ZSE's 10–27% short.
- Under even light its reflection keeps light scattered more than once: Karis' split-sum fit
  had a third less on rough surfaces at a slant.

ZSE now does as Cycles: `pbr_diffuse_albedo` (refitted, rms 0.0035) for the sun and the sky,
exact Smith and Fresnel for the sun on dielectrics, `pbr_specular_albedo` (fitted) for the
sky's reflection on dielectrics (metals keep Schlick and Karis). The probes' bounced light
needed nothing of its own: it was the same excess, met at both ends of each bounce.

| light check, ZSE against Cycles | wall in shade | ground in sun | ground in shade |
|---|---|---|---|
| before | +11.3% | −0.1% | +10.1% |
| after | +0.2% | −0.1% | +2.8% |
| after, sky only | +0.1% | +0.5% | +2.9% |
| after, the sun bounced onto the wall | +0.8% | | |

(Before, the sunlit ground matched only because Burley's extra hid a reflection 27% short.)
The house in the town against Cycles (`house/fit/judge_engines.py`, the house's region):

| view | ZSE before: bright / levels / >16 | ZSE after | Godot |
|---|---|---|---|
| house_front | +11.1% / 5.89 / 6.0% | **+0.5% / 2.50 / 1.9%** | +9.1% / 6.38 / 8.4% |
| house_corner | +27.2% / 10.50 / 30.0% | **+0.2% / 2.99 / 1.5%** | +23.1% / 10.60 / 29.5% |
| house_detail | +11.7% / 6.69 / 7.2% | **+3.7% / 3.87 / 4.2%** | +11.0% / 7.01 / 8.7% |
| house_high | +7.4% / 3.59 / 0.8% | **+1.0% / 2.21 / 0.8%** | +5.4% / 6.06 / 9.2% |

Whole pictures: ZSE within ±1% of Cycles in all four views (Godot +4.5 to +8.3%). Cost: town
with the house 3.57 → 3.61 GPU ms at 1440p (`reports/zse_m3_house_cyclesfit_1440p.txt`).
Every ZSE picture changes (shade darker by about a tenth); the courtyard's and town's archived
shots no longer match by design. Godot is left on its defaults (its settings stay as they are).
The old Cycles courtyard renders in `reference/xcheck/` don't match today's courtyard (off by
30–250% in both builds), so the courtyard wasn't checked on its own.

## A street of variants (M4, 2026-12-10)

`street.json` (written by `house/make_street.py`): `town_rebuild.json` with block_4 and block_10
replaced by two variants of the same House2 parameters, seeds 2 and 6 at amount 1
(`gen.house_mutate`, docs/PROCEDURAL_OBJECTS.md "As built in M4"): variant 2 narrower
(0.91 × 0.94), jetties at 0.6, pitch +4.2°, rose upper storeys over brick, grey brick and
plaster; variant 6 the same size, jetties 0.64, pitch +6.6°, overhangs 1.28, ochre over stone,
brick and plaster. Shots and a sheet in `house/reference/street/` (`street_sheet.png`). Three
plaster tints were added as materials (Plaster's flat colour tinted).

| GPU ms/frame, 1440p, the walk | ZSE | Godot |
|---|---|---|
| town with the house (M3, after the Cycles fit) | 3.61 | 5.13 |
| street: three houses (3075 shapes) | 3.73 | 5.14 |

Reports `reports/zse_m4_street_1440p.txt`, `reports/godot_m4_street.txt`.

The start (fixed the same day): the sun's map is built over the first 24 frames
(`SUNMAP_FRAMES`), and with three houses that took 4.4 s of GPU (about 180 ms a frame; the town
with one house 2.0 s, the courtyard 0.1 s), which a 2 s warm-up left partly in the measurement
(5.14 ms). Taking parts out of the build showed where: without the penumbras 0.3 s, with them
but reading only the baked volume 0.67 s. The rest was the march's exact distance near
surfaces (`field_dist`), which walks the cell's whole list: in a house hundreds of beams within
the 2 m margin. Now the march asks `field_dist_near(p, 2 × voxel)` (prelude.glsl): a shape whose
ball or box can't come nearer than that is skipped without its planes. Build: street 4.4 →
1.8 s, town with the house 2.0 → 0.68 s, courtyard 0.11 s; pictures unchanged (street, town
and courtyard shots within 4 levels); frame cost unchanged. Tried and no gain: skipping the
march where the first shape alone puts the second surface fully in shadow (thin roofs never are
deep enough), a tighter reach (1.25 voxels), the short reach in the golden-section search too.
Left as before: a jagged shadow edge under the jetties on the ground storeys (the
original too).

## A town of houses: the shape map past 4096 shapes (2026-12-10)

The shape map kept the nearest shape per pixel as one float, nearness above a 12-bit number,
blended by Max: 4096 shapes, three houses. It now writes the number alone (+ 1, a whole number
in the float) and keeps the nearest with a depth buffer of its own (32-bit float, the distance
along the ray as depth; `set_layer_buffer(..., depth = true)`): up to 2^24 shapes, no precision
traded. The courtyard's surface key (shape × 8 + face, occlusion in the fraction) takes the
number modulo 8192, so the occlusion keeps 8 bits. Pictures: courtyard the same, town and street
the same but ~100 single pixels on outlines a frame (ties now go to the truly nearer); cost
+0.02–0.05 GPU ms (before and after alternately, twice each, street and courtyard).

`town_houses.json` (`house/make_town_houses.py`): every one of the 18 blocks a variant of House2
(seeds 1–18), turned to face the middle; 18,450 house shapes. Shots in `house/reference/town_houses/`.

| 1440p, the walk | ZSE | Godot |
|---|---|---|
| GPU ms/frame | 5.35 (5.89 with the sun's map still building) | 5.35 |
| the shape map | 1.77 ms, 8.3 Mpx a frame | |
| start: field built / sun's map | 0.83 s / 12.4 s of GPU over its 24 frames | |

Reports `reports/zse_town_houses_1440p.txt` (12 s warm-up; the sun's map's last frames are in
it, 0.54 ms), `reports/godot_town_houses.txt`. With 18 houses ZSE's lead is gone: the map's quads
(a thousand per house, overlapping on far houses) cover 2.25 screens a frame, and the GI look
and passes grow a little. The sun's map's start (0.65 s a house) is unusable at this size.
Left open at first. Tried for the map the same day and taken out: an early depth test (each
quad drawn at its box's nearest depth, the shader promising only to push depth back,
`depth_greater`). Unsorted it gained nothing (1.753 ms either way); sorted near to far it cost
2.057 ms and 1.2 ms more CPU. The reason turned out to be the shader's `discard` for misses,
which makes the GPU run the shader before testing depth; see the next section.

Where the map's pixels go (measured on the CPU over 8 frames of the walk, 2560 × 1440: per
shape its rectangle as drawn, the pixels whose ray meets its box, meets the shape, and the
nearest surface; a one-off tool, not kept):

| screens of pixels a frame | rectangles | box outlines | the shapes' own | seen |
|---|---|---|---|---|
| 18 houses | 2.32 | 1.40 (60%) | 0.93 (40%) | 0.21 |
| street, 3 houses | 0.77 | 0.53 (69%) | 0.43 (56%) | 0.26 |

With 18 houses, rectangles by the shape's distance: under 20 m 34%, 20–40 m 40%, 40–70 m 25%.

### The map's waste cut (2026-12-10)

Three changes, each checked with shots against the plain map (option 4):

1. **Hidden pixels skipped.** A miss is no longer discarded but written see-through at depth 1,
   so the GPU tests depth before the shader (with `depth_greater` and each quad at its box's
   nearest depth). Walls, roofs and floors (a face over 1 m²) are drawn first, so they hide
   what is behind them. Alone: 18 houses' map 1.75 → 1.10 ms. Pictures the same.
2. **House pieces' boxes along the pieces** (`convex` in house.odin: the tightest box along two
   of a piece's face normals; it was upright). The measuring tool then gave box outlines 0.99
   screens against the pieces' own 0.93 (2.12 for rectangles). Map 1.10 → 0.99 ms. It also
   removed ghost shadows: grey wedges on the ground under jetties and eaves that no piece
   casts (the loose upright box round a thin sloping piece leaked into the soft-shadow
   march; seen in the town, the street and 18 houses: the "jagged streaks" noted above).
3. **Outlines instead of rectangles.** Each shape is drawn as the convex hull of its box's
   projected corners (6 points at most, 1 px out; `vfx.instances(..., outline = k)`, a
   6-vertex strip), a rectangle where that is under 400 pixels or the box is cut by the near
   plane into more points. Map 0.99 → 0.72 ms. Pictures: ≤ 0.012% of pixels off by > 16, the
   usual single outline pixels.

A/B against option 4, alternately twice each, 1440p, GPU ms (`reports/zse_*_outlines_1440p.txt`):

| | frame before | frame after | map before | map after | CPU update before | after |
|---|---|---|---|---|---|---|
| 18 houses | 5.33 | 4.28 | 1.75 | 0.72 | 1.29 | 1.69 |
| street | 3.79 | 3.57 | 0.45 | 0.24 | 0.25 | 0.35 |
| courtyard | 3.71 | 3.59 | 0.49 | 0.37 | 0.53 | 0.55 |

Godot: 18 houses 5.35, street 5.14. The CPU's extra is the outlines (sorting a box's projected
points was 2 ms with `slice.sort_by`, 0.4 with an insertion sort and outlines only over 400
pixels; 100 px: map −0.005 ms, CPU +0.14; 2000 px: map +0.03, CPU −0.15). The sun's map's start
was then 11.7 s with 18 houses (12.4 before), 1.66 s on the street (1.8).

### The sun's map's start: short lists near surfaces (2026-12-10)

Level of detail by distance was the plan, but the sun's map is built once for the whole town
and the walk passes every house closely, so fewer pieces far off cannot shorten it. Measured by
taking parts out (18 houses, 11.7 s): the march's exact steps near surfaces 6.3 s, its
nearest-miss refinement 1.9 s, the two traces along the sun 1.6 s, the rest the volume's march.
The exact steps walk the cell's list, and a house's 2 m cells list hundreds of pieces: every one
within the 2 m margin. 1 m and 0.5 m cells (the margin following) gave 4.6 and 2.6 s, but the
margin also caps the volume's distances, so the shadow, occlusion and light marches would have
stepped at most 0.5 m and stopped at ~48 m; 0.5 m cells with the 2 m margin gave 11.6 s: it
is the margin, not the cell.

So a cell listing over 24 shapes now has 4 × 4 × 4 sub-cells, each listing the cell's shapes
within two voxels (50 cm in the town, 25 in the courtyard), which the near steps ask at most
(`field_dist_near`), and the refinement and its gradient use them when something is that near.
Pictures the same as before (≤ 5 levels) in the street, the town, 18 houses and the courtyard.

| sun's map's build | before | after |
|---|---|---|
| 18 houses | 11.8 s | 4.7 s |
| street | 1.78 s | 0.86 s |
| town (one house) | 0.66 s | 0.38 s |
| courtyard | 0.11 s | 0.12 s |

The field's build is unchanged (845 ms with 18 houses; binning each piece only into the
sub-cells it meets: testing every piece against every sub-cell had made it 1.5 s). The frame is
0.03 ms slower (shadow pass 0.20 → 0.22 ms with 18 houses, 0.11 → 0.13 on the street: it carries
the same march behind a branch); left as it is.

Then the traces along the sun (first surface, then the one behind it): `field_trace` tested
every shape of each cell's list, all within the 2 m margin, though a trace needs only those
whose box meets the cell. Two ways tried, timed on 18 houses only and pictures checked on 18
houses and the courtyard (≤ 8 levels, the probes' noise):

1. Lists without the margin for the trace (the trace cells): **4.7 → 2.2 s**, more than
   expected (the traces-only run had put them at 1.6 s; with the marches they cost more).
2. On top of that, walking the 0.5 m sub-cells inside split cells with their short lists:
   2.9 s, slower (those lists keep a 50 cm margin, and a piece is tested again in every
   sub-cell it spans). Taken out.

| sun's map's build | before the short lists | sub-cells | + trace lists |
|---|---|---|---|
| 18 houses | 11.8 s | 4.7 s | 2.2 s |
| street | 1.78 s | 0.86 s | 0.41 s |
| town (one house) | 0.66 s | 0.38 s | 0.22 s |
| courtyard | 0.11 s | 0.12 s | 0.10 s |

Frame unchanged (18 houses 4.31 ms).

What is left of the 2.2 s (18 houses, by taking parts out): the exact steps near surfaces
~1.5 s, the traces 0.33, the refinement and gradient 0.23, the volume's own march and the rest
~0.2–0.4. Tried and taken out: over-relaxed steps (1.4 × the distance, Keinert et al. 2014):
2.30 s, no gain, since most steps near surfaces are at the 5 mm minimum; 8 × 8 × 8 sub-cells:
2.11 s (−6%) for +180 ms of field build. Sharing the march's far part between neighbouring
texels was not tried: the volume's march is too small a part now. The exact steps come from the
town's 25 cm volume (16 voxels a cell would pass FIELD_MAX_VOXELS): a step within 25 cm of a
surface asks the shapes. A finer volume round the houses only (bricks, as for the broken
wall's holes) is what would cut them.

## The same house 18 times: ZSE, Godot and NME (2026-12-11)

`town_same.json` (`house/make_town_houses.py --same`): the 18 places of `town_houses.json`, each
the unaltered House2 (no variants), for comparing ZSE with Godot and with NME (the No Mesh
Engine, `../nme`). Godot reads one OBJ, `house/fit/house2_same.obj`, written by the current
generator (the older `house2.obj` predates the turned convex boxes of 2026-12-10 and no longer
matches ZSE's house exactly); its houses now share one mesh per OBJ (`main.gd`), which cut its
draw calls from 351 to 202 and its GPU time not at all.

| 1440p, the walk, 2 s (Godot) / 4 s (ZSE) warm-up + 10 s | ZSE | Godot |
|---|---|---|
| GPU ms/frame | 4.21 | 5.33 |
| frame ms | 4.38 | 5.76 |
| with 18 variants (`town_houses.json`, before) | 4.28 | 5.35 |

Reports `reports/zse_town_same_1440p.txt`, `reports/godot_town_same.txt`. Identical houses cost
both engines the same as variants: neither shares anything on the GPU (ZSE places 18,450 shapes;
Godot draws 18 meshes). NME's S0b stores the house once (1,025 shapes, 0.27 MB with the planes)
and places it 18 times; its check view (exact shapes, brute force, not a renderer) is in
`shots/town_same/nme/`, side by side with ZSE and Godot in `shots/town_same/compare.png`: 93–98%
of its edges lie within a pixel of ZSE's (Godot's 78–94%). Seen there and left for later: ZSE
draws a black patch on the courtyard's floor in the high view (`houses_high`; the same in the
18-variant shot of 2026-12-10; cause not looked into), NME and Godot do not.

NME's S0c (later that day) draws the same scene through distance bricks built on the GPU, the shapes met exactly in
the cells that have them: pictures as its check view's (`shots/town_same/nme_bricks/`). First 12.8 GPU ms at 1440p
with stand-in shading and a hard sun shadow; after optimizing the compute march (tile lists of instances, uniform
and texel buffers instead of storage buffers, no plane reads for missed boxes) 5.4–5.8 (march 3.6–4.0, shade 1.4)
against ZSE's 4.21 and Godot's 5.33 for the whole frame. Those frames do different work (ZSE's has GI, AO and a
sun's map built once; NME's traces its shadow every frame); on the same work, one session: with an exact sun shadow
traced per frame ZSE 10.67 vs NME 5.40 GPU ms, without shadows ZSE 2.16 vs NME 4.30 (NME's camera rays are the slow
part, ZSE's drawn outlines the fast one). NME then drew its camera visibility as the shapes' box faces, met exactly
per fragment (now its default; `NME_PRIMARY=march` for the march): 0.80 ms instead of 3.7, pictures still identical; frame 1.41 GPU ms without
shadow (ZSE 2.16) and 2.45 with a hard sun shadow traced per frame (ZSE 10.75). What was tried, and the pipeline
check, in `../nme/README.md`, "S0c".

NME's S0d shades with ZSE's own shading code, moved to `../shared/shade` (ZSE's pictures byte-identical after the
move); NME's pictures are within 0.05% of pixels of ZSE's. Same work, GI and AO off in all three (`reports/*_s0d_*`):
without shadow NME 1.50, ZSE 1.60, Godot 1.60 GPU ms (the earlier ZSE 2.16 still had its AO); with a hard sun shadow
NME 2.41 (exact, traced per frame, its rays listing instances along the sun), Godot 2.41 (shadow map), ZSE 10.03 (exact). `../nme/README.md`, "S0d".

## Setts on the ground: the same formula in ZSE, Godot and NME (S3a, 2026-12-11)

`town_same.json`'s paving has `"surface": "../shared/surface/setts.json"`: the first piece of
the shared procedural library (`../shared/surface/setts.glsl`, tuned in NME's preview; see
`../nme/README.md`, "S3"). All three engines run that one GLSL file:
- NME: Slang `import glsl`, in `scene_shade` on ground pixels.
- ZSE: `COURTYARD_GLSL` starts with it; the Setts block rides after the materials in the looks'
  `materials` array (`SETTS_AT`); `courtyard_ground_shade` in `courtyard_gi_look` (the default
  look; the others draw the paving flat); `cam_r.w` carries a pixel's angle.
  `COURTYARD_SURFACE=off` draws it flat.
- Godot: `godot/setts.gd` packs the JSON (a port of setts.odin's packing) and builds a
  ShaderMaterial from the file read at start (`shader_type spatial;` + setts.glsl + a fragment
  setting ALBEDO, ROUGHNESS and NORMAL). `--surface=off` draws it flat. Two things Godot needed:
  `E` is a built-in constant there (the formula's local renamed `drop_e`), and its
  `PROJECTION_MATRIX[1][1]` is negative (Vulkan's flipped y), so the pixel's angle takes its abs
  (unflipped, the footprint was negative, nothing faded and the ground was noise).
- Every engine fades the layers by the same footprint (distance × pixel angle / slant^0.25) and
  shades the surface's mean (setts.odin's setts_mean) wherever it's seen flat: GI's rays, the
  baked volume's material.

Pictures: `shots/setts_three_engines.png` (street and corner views, 1600×900: NME, ZSE,
Godot). The setts are the same stones in the same places in all three; Godot's ground is a
little warmer and more contrasted (its lighting, as before).

| 1440p full screen, the walk, 2 s + 10 s, one session (GPU ms) | surface off | on | its cost |
|---|---|---|---|
| NME (hard sun shadow, probe GI, AO) | 4.60 | 5.27 | +0.67 (shade 0.90 → 1.58) |
| ZSE (sun's map, probe GI, AO) | 4.27 | 5.11 | +0.84 (picture 1.69 → 2.45) |
| Godot (PCSS, SDFGI, SSAO) | 5.29 | 7.28 | +1.99 |

Frame ms (average): NME (not reported), ZSE 4.44 → 5.26, Godot 5.71 → 7.73. Reports
`reports/*_s3a_off.txt`, `*_s3a_on.txt`. The formula costs Godot about three times what it costs
NME, probably because Forward+ runs the material's fragment twice per pixel (the depth prepass
writes normal and roughness for SSAO and SDFGI, then the colour pass), not measured further.
Order unchanged: ZSE 5.11, NME 5.27, Godot 7.28.

The judge (2026-12-12): Cycles draws the setts too, through `../shared/surface/setts.osl`, the
formula ported to OSL line by line (OSL has no unsigned ints and no vec2: masked shifts, the
hash's constants as signed ints, pairs of floats; its own names `area` and `E` avoided), at full
detail with no fading (1024 samples average each pixel; the engines' fading is what's judged).
`reference/blender_reference.py --ground-surface ../../shared/surface/setts.json` packs the
JSON as setts.odin does and feeds the script node's albedo, roughness and normal into the
Principled BSDF (OSL shading system, OptiX). The same stones in the same places: NME's ground
against Cycles' correlates 0.93 unshifted, 0.10 four pixels off. `town_rebuild.json`'s paving
has the surface since then (the judge's scene; its earlier timings had a flat ground).

    blender -b --factory-startup --disable-autoexec --python blender_reference.py -- --scene ../town.json --house ../house/rebuild_house.json --flat --spp 1024 --ground-surface ../../shared/surface/setts.json --out ../house/reference/rebuild_flat_s3a

(4 views in 7 minutes; OSL's first compile takes about 3 of them.) Engines as before (linear
tone mappers, 1600×900), the house's region from ZSE's shots with and without the house, both
with setts. `reports/judge_s3a.txt`, sheets `house/reference/engines_judge_s3a/`. Whole pictures,
mean brightness against Cycles / mean difference in levels:

| view | NME | ZSE | Godot | (S2d, flat ground: NME / ZSE / Godot levels) |
|---|---|---|---|---|
| house_front | -0.8% / 1.69 | -0.5% / 1.70 | +0.2% / 2.54 | 1.24 / 1.21 / 5.50 |
| house_corner | -0.5% / 1.45 | -0.1% / 1.46 | +2.0% / 2.96 | 0.81 / 0.81 / 5.14 |
| house_detail | +0.1% / 1.89 | +0.6% / 2.10 | -0.1% / 3.53 | 1.52 / 1.68 / 3.86 |
| house_high | -0.1% / 1.59 | -0.2% / 1.56 | +3.4% / 3.28 | 0.64 / 0.53 / 3.89 |

The setts' mean is right in NME and ZSE (whole pictures within ±0.8% of Cycles' brightness);
the levels rise by 0.4-1 against the flat ground's, the stones' detail drawn once a pixel
against Cycles' 1024 samples (blocks off by more than 16 stay at 0.1-1.4%). Godot's whole
pictures came nearer (5.50 → 2.54 levels on the front view; S2d had them 4-8% too bright),
probably because the setts' mean is darker than the flat paving where Godot overlit it (not
looked into). The house's region now takes in speckles of ground
round the house (ZSE's ground differs a little with and without the house), so its numbers are
not quite S2d's region.

## Ground truth: path-traced references (Mitsuba 3)

Which engine's light is right? `reference/` renders the same file with Mitsuba 3, a physically
based path tracer, as the judge:
- `reference.py` turns `courtyard.json` into a Mitsuba scene: principled materials (GGX with
  roughness² as alpha, 4% specular), Godot's procedural sky and the 0.5° sun disc in one
  environment image (the sun at its pole, normalised to Godot's irradiance as Mitsuba looks the
  image up, `sun_irradiance`), light bouncing until
  it dies out. 2048 samples a pixel, in passes of 128, about 4 minutes a view on the CPU.
  `--aov` writes `<view>_aov.exr` (depth, albedo) for the regions.
- `compare_linear.py` compares each engine's shots, taken with the linear tone mapper so they
  decode exactly back to linear light, by region: sky, sunlit, shade (lit only by sky and bounced
  light: where GI and AO show). Outlines are left out. Pictures:
  `shots/linear/vs_reference_<set>_<view>.png` (reference, ZSE, Godot; regions, ZSE − reference,
  Godot − reference: red brighter, blue darker, full at 16 levels).

Run (Mitsuba's fast CPU mode needs an LLVM library, Odin's will do; CUDA needs a newer GPU):

    cd reference
    DRJIT_LIBLLVM_PATH=D:/VibeCoding/odin-windows-amd64-dev-2026-10/dist/LLVM-C.dll D:/Python314/python.exe -I reference.py
    D:/Python314/python.exe -I reference.py --aov --spp 16 --variant scalar_rgb
    D:/Python314/python.exe -I compare_linear.py

Shots in `shots/linear/<engine>_<set>/`, three sets:
- **physical**: what the reference computes. Bounce 1.0 (`COURTYARD_GI_BOUNCE=1`,
  `--gi-bounce=1`), AO off (the path tracer needs no AO). ZSE with a copy of the file whose
  `tonemap` is `linear`, Godot with `--tonemap=linear`.
- **default**: as the engines ship, AO on. Bounce 0.5 in Godot; in ZSE 0.5 when first measured, 1.0 since.
- **nogi**: GI and AO off, the plain sky light.

Mean brightness against the reference (luminance, %), and the mean difference in display
levels. Since 2026-12-09, after correcting the reference's sun (it was 8.6% too dim; see "The
sun check" below), so every reference is brighter than when first measured:

| physical | sunlit ZSE | sunlit Godot | **shade ZSE** | **shade Godot** |
|---|---|---|---|---|
| walk_3s | −4.1% (2.6) | −0.4% (3.1) | **−6.5% (3.2)** | −0.4% (7.8) |
| walk_9s | −6.3% (3.4) | +1.5% (1.6) | **−5.5% (3.0)** | +0.6% (4.4) |
| high | −3.9% (2.3) | +2.3% (3.6) | **−3.5% (1.5)** | +29.4% (10.1) |

| shade | ZSE default | Godot default | ZSE nogi | Godot nogi |
|---|---|---|---|---|
| walk_3s | −9.3% | −19.6% | +7.9% | +13.4% |
| walk_9s | −6.6% | −13.9% | −13.8% | −10.9% |
| high | −4.0% | +18.8% | +2.7% | +5.6% |

(ZSE default is bounce 1.0; Godot default bounce 0.5.)

- **ZSE's GI is close to the truth** at bounce 1: 3.5–6.5% dark in shade, 1.5–3.2 levels. Its
  errors are local: too bright right under the ball (2 m probes), a little dark in the
  courtyard's inner corners. Part of the dark is the specular shortfall below, which the
  bounced light carries along.
- **Godot's SDFGI errs both ways at once.** Its mean shade in the walk views lands near the
  truth (±1%), but only because two errors cancel: too dark in corners and along wall feet
  (blue), too bright on open ground. Its mean error per pixel (levels) is 1.5–7× ZSE's, and
  from high up its shade is 29% too bright. It also adds 4–6% to sunlit surfaces over the
  plain sky light, which hides its share of the specular shortfall.
- **The shipped defaults are darker in shade:** AO darkens what GI has already shaded (1–3%
  in ZSE). Godot's bounce 0.5 halves the bounced light: −14 to −20% in the walk views, its
  over-bright SDFGI winning from high up.
- **ZSE's default bounce is 1.0** (user's decision, 2026-12-08); the corrected sun puts 0.5
  still further off. Its pictures differ from Godot's by 5.6–6.1 levels (`compare.py`), since
  Godot's SDFGI errs both ways.
- Without GI, the shade is wrong in the way expected: the open courtyard too bright (the walls
  don't hide any sky), the corners too dark (no bounce).
- The sky matches within 0.3%, which checks the sky's port to Mitsuba. Sunlit surfaces are
  5–6% darker in both engines without GI (the specular shortfall plus no bounce). Faces seen at
  grazing angles are darker in both engines (blue strips on the inner wall faces in the high
  view). Both come from the shared shading model, not from GI.
- **Shadows:** ZSE's shapes match the reference: the column's round cap, the crate's corners
  (a little rounder). Godot cuts the top of the column's shadow off square, and its shadows are
  bluer.
  - Along shadow edges both engines show a thin red line: the edge sits up to a pixel off.
  - ZSE's thin far shadows break up at quarter resolution: the column's ground shadow is
    dotted in `walk_3s`. These were the jaggies seen while turning (fixed 2026-12-08, see
    "Thin shadows").

### The sun check (2026-12-09)

Both engines had looked 1–3.5% too bright in sunlight, also without GI. Checked with the sun
alone: `reference.py --sun-only --direct` (no sky, no bounces) and `--bsdf lambert` (every
material plain diffuse), against ZSE with `COURTYARD_SKY=off COURTYARD_GI=off COURTYARD_AO=off`.
- **The reference's sun was 8.6% too dim.** Its disc spans only ~11 rows of the sky image, and
  its brightness had been set from a model of how Mitsuba blends between rows, which was wrong.
  It is now set by measuring through Mitsuba's own lookup (`sun_irradiance`): 3.1411 against π,
  and a flat Lambert ground then matches albedo × cos θ within 0.2%. All references were
  rendered again.
- **The shading model:** the diffuse part (Burley) is identical to Mitsuba's principled one.
  The specular part is 70–90% of Mitsuba's, least looking towards the sun. Exact Fresnel
  instead of Schlick's (Schlick runs low between normal and grazing for a 4% surface) and the
  separable Smith term instead of Godot's approximate correlated one together close it to 0%.
  On whole sunlit surfaces that is −1 to −4% (rough stone seen into the sun −14%). Neither is
  plainly the truth: height-correlated Smith (Godot's choice) is held the more physical, while
  exact Fresnel is simply more accurate and costs one square root.

### The shade fix (2026-12-09)

ZSE's shade had been 3–7% darker than the reference (physical set), worst along wall feet and
in corners. Found by splitting the light (`reference.py --sky-only` / `--sun-only`, ZSE
`COURTYARD_SUN=off` / `COURTYARD_SKY=off`, both new) and by a debug copy that gathered the
light at each pixel by brute force (256 rays) instead of from the probes. That copy was darker
still, so the probes were not losing light: what the light did at surfaces was wrong. Three
causes:
- **Ambient light was shaded as plain matte (Lambert), the sun as Burley's diffuse.** Godot does
  so; the reference, like any path tracer, uses one diffuse for all light. Burley's sends up to
  40% more light back from rough surfaces seen at a slant (the courtyard's plaster, paving and
  rubble are 0.85–0.95 rough, and the floor is seen at a slant). Against a Lambert reference
  ZSE was 10–40% too bright; against the principled one, too dark. Now `pbr_diffuse_albedo`
  (prelude.glsl: Burley's albedo under light from all around, fitted within 1.6%) scales the
  ambient diffuse light. The probes' rays shade what they hit the same way: the sun through
  `pbr_direct`, their bounced light with that albedo, seen from the probe.
- **The sky was reflected even where walls hide it.** The rough sky reflection is 4–8% of the
  shade at a slant. It is now scaled by the light arriving against the open sky's (up to 1),
  as SDFGI's reflections in Godot are occluded too.
- Probe leaks through walls (outside probes in full sun) turned out to be small: line-of-sight
  checks in the probes' own rays changed the shade by under 0.6%. Not done.

What is left: up to +3–5% in small shadows and corners with AO off (the crate's shadow, the
inner corners): features smaller than the 2 m probe spacing, which AO covers as shipped.
Cost: +0.07 GPU ms at 2560×1440 (2.60 → 2.67, nearly all in the picture).
