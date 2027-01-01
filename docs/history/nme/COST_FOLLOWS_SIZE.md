# Cost follows size: design and test plan

> NME's design document, kept as written, with its measurements and history; paths are NME's ([`README.md`](README.md), "Now"). How the world renderer works now: section 6 of [`docs/ARCHITECTURE.md`](../../ARCHITECTURE.md).

Status (2026-12-27): **stages 1 to 4 done: House2's pictures are in the engine and fade in**; stage 7: on by default (F1: "Far houses
from pictures"; `NME_PICTURES=off`). **Stage 6 built**: House3 and the ten-house wall have pictures too
(`run_town.bat mixed`). **Stage 5 built**: shapes that can't be seen are skipped, the
default since 2026-12-27, the user (F1: "Skip shapes that can't be seen"; `NME_UNSEEN=off`); a small gain, test 7 not met. The user's requirement: a fundamental engine pillar, reliable and universal: whatever is drawn
further away, and so smaller, takes a proportionally smaller share of the resources.

Every number is marked: **(M)** measured, **(C)** calculated, **(E)** an estimate that a test has to confirm.

## 1. The requirement, precisely

> What an object costs in a frame is at most a fixed amount per pixel it covers.
> Twice as far = a quarter of the pixels = about a quarter of the cost.

- It holds for every kind of object, still or moving, with no setting per object and no set distances.
- Nothing visible is lost, **in motion as well as in stills**, judged at real size on a full 1440p screen, never enlarged.
- There is one model per object. Nobody makes, stores or tunes a second one.
- If anything runs out of room, the picture gets coarser. An object never goes missing.

The floor is one shape per visible object, plus a small fixed cost for the passes themselves.

## 2. Where we stand

GTX 1070, 1440p at 85%: 2.66 million drawn pixels, 70.5 degrees up and down.

| Fact | Value |
|---|---|
| One more shape drawn | 0.0038 to 0.0043 ms per 1,000 (M) |
| All the work per pixel (street view, 5.8 ms) | 0.0022 ms per 1,000 pixels (C) |
| So one shape costs as much as | about 2 pixels (C) |

**The balance to aim for: at most one shape drawn per 10 pixels covered.** Drawing shapes then stays under about a fifth
of the per-pixel work. It is a pass mark for cost, not the trigger; the trigger is what can be seen (3.2).

House2 (2,508 shapes) at 85%:

| Distance | Pixels it covers (M) | Pixels per shape today (C) |
|---|---|---|
| 50 m | 27,900 | 11 |
| 100 m | 7,000 | 2.8 |
| 200 m | 1,750 | 0.7 |
| 400 m | 440 | 0.17 |
| 800 m | 110 | 0.04 |

Up to about 50 m House2 is in balance as it is. From there on its shapes cost too much.

Who needs this at all (M): only four kinds in the town and the maze have more than a few dozen shapes.

| Object | Shapes | Across |
|---|---|---|
| Block (ten houses) | 25,105 | 77 m |
| Maze rock | 8,973 | 118 m |
| House3 | 4,532 | 19 m |
| House2 | 2,508 | 19 m |
| Banner, torch | 12, 5 | 6 m, 0.7 m |

### Stage 1, measured (2026-12-26): narrower boxes

Each shape's box was drawn 1.5 pixels wider on every side; now 0.25 (`raster/outline.slang`; bodies keep 1.5, their bones melt past
their boxes). 90 House2s in the open, 225,720 shapes, by day, drawing in GPU ms (M):

| Distance | 1.5 px (before) | 0.05 px | 0.25 px (kept) |
|---|---|---|---|
| 25 m | 2.61 | 1.65 | |
| 100 m | 2.55 | 1.23 | 1.41 |
| 200 m | 2.13 | 0.99 | |
| 400 m | 1.68 | 0.91 | |
| 800 m | 1.55 | 0.91 | 0.92 |
| looking away | 0.91 | 0.90 | |

- Six views with bounced light off: the same picture to the last bit.
- **What is left is the count alone:** at 800 m the houses cost as much as behind the camera. That floor doesn't fall with distance.

### Stage 2, tried and compared (2026-12-26): what may stand in for far shapes

Test programs without the graphics card, simple light, no shadows, no upscaler. House2:

| Way | Shapes drawn at 200 / 400 / 800 m | Verdict |
|---|---|---|
| 1. A tree of plain boxes, one colour a side | 2,291 / 972 / 461 | dropped: hardly saves before 300 m |
| 2. A tree of boxes with small pictures, loose test | 279 / 112 / 45 | dropped: the wall shows through the roof, most errors |
| 3. The same, strict test | 735 / 421 / 208 | dropped: beaten by 4 on count, flicker and picture |
| **4. One picture of the whole object** | **1 / 1 / 1** | **chosen** |

Way 4 against the full model, running past at 6 m/s, one sample a pixel (M):

| | 150 m | 200 m | 300 m | 400 m | 800 m |
|---|---|---|---|---|---|
| Strong flicker, full model (share of its pixels) | 12.0% | 14.0% | 14.8% | 15.2% | 13.3% |
| Strong flicker, way 3 | 10.9% | 11.1% | 10.1% | 10.7% | 9.7% |
| **Strong flicker, way 4** | **4.7%** | **3.2%** | **2.2%** | **1.9%** | **1.7%** |
| Sharpness, way 4 (perfect anti-aliasing = 100%) | 98% | 109% | 102% | 101% | 96% |

- Strong flicker: the error against a clean picture of the same moment changes by over 50 of 255 levels from one frame to the next.
- Sharpness was measured on one frame. The full model without anti-aliasing reads 139 to 187%: false crispness, the same that flickers.
- To see it: `debug/far/run.html` (clips) and `compare.html` (stills). The program: `src/demos/far`.

### Stage 3, measured (2026-12-27): House2's pictures in the engine

90 House2s by day, 1440p at 85%, with sun, shadows, bounced light and the upscaler. Drawing (`outline`) in GPU ms (M):

| | 200 m | 400 m | 800 m | nothing in view |
|---|---|---|---|---|
| Real shapes | 1.148 | 0.935 | 0.910 | |
| **Pictures** | **0.230** | **0.116** | **0.067** | 0.044 |
| Whole frame, shapes | 5.38 | 5.08 | 4.72 | |
| **Whole frame, pictures** | **4.29** | **3.95** | **3.75** | 3.47 |

- **Cost follows size:** the houses' own part (the empty pass taken off) is 0.19, 0.07, 0.02 ms: 2.6 and 3.1 times less for each doubling.
  (The mark was 3; the houses stand 120 m deep, so their pixels themselves fall by about 3.1 and 3.5.)
- **The picture's pixels** add 0.01 to 0.04 ms to `scene_resolve` and save more in the surface and glass passes.
- **Against the true picture** (drawn four times larger and averaged), today's full model is 8 to 14 levels too dark (its
  roofs up to 29), the pictures 2 to 5 too light. Sharpness standing still 97% (full model 135%).
- **In motion with the upscaler** (6 m/s sideways), strong flicker: 200 m 2.3% against 4.8% for the full model, 400 m 1.1% against 2.8%.
- With the pictures off, six views are the same to the last bit. A view without far objects keeps its own program.
- Made in 0.3 s at loading (16 threads), 13.9 MB: no file needed yet.
- Learned: a square whose surfaces face different ways is lit less than its mean facing says: its colour is taken down by the mean
  facing's length. Window glass is dark with a sky reflection, not its tint.
- In motion the pictures measured softer than the full model (81% and 76% against 100% and 98%): explained in stage 4.

### Stage 4, measured (2026-12-27): the change-over fades

- **How:** from the distance a picture takes over at to 8% further (127 to 137 m at 85%), the shapes are drawn too, and each pixel shows
  the one or the other by its share, in a pattern that changes each frame; the upscaler blends them. `raster/fade.slang`, `PICTURE_FADE`.
- **The jump is gone.** Running towards the houses at 6 m/s, every frame kept: the worst step in brightness of any 20-pixel tile from one
  frame to the next is 12.4 levels with a hard switch, **6.5 with the fade**, 9.9 for the full model with no switch at all.
- **Cost** with several houses in the fade: whole frame 5.50 (shapes), 4.47 (hard switch), **4.60 ms (fade)**.
- **What still shows:** the two don't look alike. The real roofs are darker and speckled at that distance (the full model's own aliasing), the
  picture's are clean; so a roof changes its look over those 10 m. The near side is the wrong one: stage 5.
- **Softness in motion, explained.** The sharpness measure counted speckle as sharpness. Split into detail that is in the true picture and noise
  that isn't: 200 m, pictures 74% and 61%, full model 79% and 68%; 400 m, 74% and 62% against 70% and 74%. Without the upscaler the pictures have
  92% and 102% of the detail: the upscaler loses about a quarter in motion, of both alike. It is not the pictures' doing.
- **Tried and taken out:** holding pictures in the upscaler as thin shapes (no gain); sharper pictures and finer copies (1 to 2% more true
  detail, more flicker).
- With the pictures off, six views are the same to the last bit.

### Calm roofs (2026-12-27): tried, rejected, taken out

Small pieces lit by the mean facing of their box. The user saw a front of darkening roofs moving with them. Cause: the two sides of any change
had different mean brightness, so fading only spread the step.

### The mean stays, the pattern fades (trial, 2026-12-27)

- **Rule:** the mean light of a surface never changes with distance; only the contrast of its small detail fades.
- **The real cause of the dark roofs:** the upscaler averaged the display's values. Dark and lit specks average too dark in those: roofs 24% under the
  true light at 130 m, 13% at 48 m. Without the upscaler they were right (0%). Now it averages light (`upscale_blend`, `to_light`; F1: "Upscaler
  averages light"; the default everywhere since 2026-12-27, the user; `NME_UPSCALE_LIGHT=off`). No cost. Any later AA has to keep this.
- **The blend** (`scene_faces_near`): from 0.6 to 1.0 of the distance the picture takes over at (76 to 127 m at 85%), a real house takes its light more
  and more from its own picture: colour, facing, sun, shadow. What is blended is the light sent on, so the mean holds. Windows stay real.
- **Approach from 200 to 48 m, roofs' light against the true picture:** real houses with the upscaler -13 to -28%; trial -2 to +4.5%, at most 0.9% in any 4 m;
  trial without the upscaler +1 to +7%.
- **Strong flicker of roofs at 100 m** (over 50 levels, running): with the upscaler 7.6% to 1.8%, without 25.6% to 11.5%.
- **Cost** at 100 m: the pass 0.16 ms (only the part of the screen such houses are in); whole frame 5.67 (shapes) to 5.20 ms.
- Off, six views are the same to the last bit. **Off by default**; on in `run_town.bat open`.
- **Left:** pictures are up to 7% too light on roofs (they have no tile's own small shadow), and lose the tiles' stripes a little before the true picture does
  (squares of 15 cm). The upscaler's change in the other scenes (night town, campfire,
  candle room, stars, maze, town by day; two of them moving): 0 to 1.4% of the pixels change by more than 10 levels, edges and the paving's joints; no trail seen.
  Fireballs in flight not looked at.

### Stage 5, measured (2026-12-27): the unseen skipped

`world/unseen.odin`, `shaders/unseen*.slang`. As designed in 3.5, but for each shape alone, with no question to its object first.

| View (1440p, 85%) | drawing before | drawing with the checks | whole frame |
|---|---|---|---|
| town street | 0.51 ms | 0.41 | 5.91 -> 5.82 |
| town square | 0.53 | 0.43 | 5.73 -> 5.65 |
| candle room | 0.54 | 0.42 | 6.04 -> 5.95 |
| 90 houses, 50 to 150 m | 1.19 | 0.95 | 6.54 -> 6.31 |
| maze (forced) | 0.64 | 0.72 | 5.66 -> 5.76 |

- **The gain is small because shapes are cheap**: all of the town's 66,000 cost under 0.3 ms, and the asking costs about 0.13 ms whatever the scene.
  So it runs only from 40,000 placed shapes on (`UNSEEN_FROM`): the maze is drawn as before. It pays more the fuller the scene.
- **Test 7 (half the drawing at 50 to 150 m) is not met**: a fifth less. What is left there is shapes that do show.
- **Test 9 is met**: six views the same to the last bit; 120 frames of a run with fast turns: at most 4 of 2 million pixels differ, none late.
- The order, nearest first, has to be kept: without it the maze's drawing took 1.19 ms.
- Two shapes sharing a face: the lower number now shows, always (before, the order of drawing decided). This holds with the skipping off, too.

### Stage 6, measured (2026-12-27): House3, the wall, night

- **House3** needed nothing: the rule takes any object of over 500 shapes (from 152 m at 1440p). The maze has none.
- **The ten-house wall** (25,105 shapes, 75 m) is cut into 5 pieces of 15 m that go 0.3 m past the cuts, so no gap opens. All pieces of an object
  change over together, by the nearest: from 191 m. Any object wider than 16 m is cut so, if a piece keeps over 500 shapes.
- **Colours come from the surfaces' own code** (`world/picture_paint.odin`), run once for each picture: joints, moss and relief as close up, for any
  surface. Before, a picture knew each material's base colour only.
- **Small shadows** (`scene/picture_shade.odin`): how much sun a square's own detail keeps off, measured at making, in 6 bits taken from the
  height; one formula turns it to any sun or moon.
- **Light against the true picture**, base colours alone -> now: House3's timber +11 -> +4%, brown roof +3 -> -1%, red roof +14 -> +8%, stone about +30 -> +5 to +11%,
  brick +15 -> +11%, white timber +22 -> +16% (part of it the yardstick's: it averages after the tone curve).
- **Walking from 227 to 98 m**: all the houses' light +1 to +6% against the real shapes', +1 to +5% with the upscaler (real shapes with it: -2 to -7%), no jump.
- **Cost** (2 walls, 12 houses; 1440p at 85%): 210 m, drawing with its checks 0.44 -> 0.16 ms, frame 4.40 -> 3.98; 110 m, frame 4.77 -> 4.97 (the blend).
- **Memory** 97.5 MB for 7 pictures' kinds, made in 1.9 s (House2, House3, 5 pieces): stage 7 packs it.
- **Night**: moonlight and torchlight on far houses match. **Lit windows**: none is seen at any distance since the panes became
  see-through (the glowing panel stands behind the glass), so there is nothing to put into a picture yet.
- With the pictures off six views are the same to the last bit. Not tested: one house's shadow on another at a low sun (test 6).

### Stage 7, measured (2026-12-27): on by default

- **On everywhere** (`NME_PICTURES=off`, F1). A scene without objects of over 500 shapes, like the maze, makes none.
- **Memory**: only the 8 x 8 squares that show something are stored: 13.9 -> 8.3 MB a kind, the same picture to the last bit; the town 66 MB (8 kinds).
  Packing by the card's own formats would about halve it again; not needed at this number of kinds.
- **Start**: the town's pictures take 1.5 s (2.2 before) at each start, 1.2 s at a reload. Since 2026-12-27 they are kept on the disk between starts: 0.07 s (WORLD_IN_PIECES.md, stage 3).
- **Worst case** (test 8): 90 houses about the change-over, the camera turning right round every second: 99 of 100 frames under 5.6 ms (5.7 without),
  the worst 6.9 (6.7). No list too full: what finds no room stays drawn from its shapes.
- **Low sun** (test 6): house-long shadows fall where they should; light against the true picture -0.2 levels (real shapes -3.2).
- **The blend** before the change-over (0.21 ms at 110 m) stays: about 0.002 ms per 1,000 pixels, as any surface; half of it is the shadow lookup, which the
  change-over needs to be seamless.
- **`house_far`** removed from NME (the user), with the painted pieces only it used (`shared/surface/paint.*`, `NME_FAR`). `shared/gen/house_far.odin`
  itself stays for now: the old engine's `src/tools/house` is built with it (its `--far`).
- **The town itself gains nothing yet**: it is about 120 m across, so nothing in it is far enough; its far corner pays 0.05 ms for the blend.

## 3. The design

### 3.1 The rule in one line

**Near: the real shapes, without those that can't be seen. Far: one picture of the object, one shape.**

### 3.2 When the picture takes over

When one of its squares is no larger than one drawn pixel. Finer detail than that can't be shown by the full model either. It needs no
distance set by hand; at 85% (C):

| Object | From |
|---|---|
| House2, House3 | about 130 m |
| Block, in pieces of one house or two (3.4) | about 170 m |

- "One pixel" is the only setting: one global number, quality against cost.
- **Only where it saves:** an object of few shapes (banner, torch) keeps its shapes at any distance. The engine compares the count with the
  pixels covered, so nobody marks objects.
- Between about 50 m and the change-over the real shapes are out of balance. Skipping the unseen (3.5) has to cover that gap.

### 3.3 The picture

- **Made by the engine at loading** from the object's own shapes: 64 pictures, from all round and above, the lowest ones level with the
  ground. 128 x 128 squares: colour, direction, roughness, depth, how much is covered.
- **Followed in depth:** each pixel's ray is followed through the depths of the picture nearest to its direction, so the object keeps its true
  form and turns properly between two pictures.
- **Three directions:** the nearest almost alone; the next is blended in only where they change over; the others are asked where the first
  can't see (behind a chimney). A spot none of them sees stays empty.
- **Four sizes** (128, 64, 32, 16 squares), each faded into the next, so a square is always a quarter to one pixel. Without them it shimmers at 800 m.
- **Sharpened once, when made**, by as much as reading between the squares softens. Costs nothing per frame.
- **Memory:** 14 MB a kind of object as numbers of 10 bytes a square (C), shared by all copies. Packed by the graphics card's own formats
  about 4 MB (E).

### 3.4 Large objects are cut into pieces

One picture of the 77 m block would only be fine enough from about 520 m on (C). So the engine cuts anything larger than about 20 m into
house-sized pieces, each with its own pictures and its own change-over.

- The block: about five pieces, some 20 MB packed (E).
- The cuts must not open a gap between two pictures side by side: test 3.
- The maze rock: 9 to 25 pieces, but its shapes are large. It is in balance to nearly 200 m and nothing in the maze is that far. No pictures
  until a scene needs them.

### 3.5 Near: skip what can't be seen

About half of a house's shapes can be seen from any one side, and a third or less of the block's (M). A pass on the graphics card asks of
each object, then of each of its shapes:

1. **Is it in view?**
2. **Is it hidden behind something nearer?** What was visible in the last frame is drawn first; the rest is tested against that depth, and
   whatever proves visible is drawn in the same frame. Nothing appears a frame late.

- No tree is needed: far objects are one shape each, so the list stays short. The town's 66,000 shapes: about 0.05 to 0.1 ms (E).
- Pictures go through the same two questions.
- Objects start nearest first, as now, so hidden pixels are still rejected early.

### 3.6 The change-over, and the upscaler

- The change is under a pixel by the rule, but it is there: the test program shows one house changing 2.8 times as much as usual for one frame.
- So it is faded over some metres: each pixel takes one or the other in a pattern that changes each frame, its share set by the distance. Both are drawn only for the
  few objects inside that band.
- A player standing on the line sees no flipping: the share follows the distance alone, so there is nothing to flip.
- The upscaler tells things apart by shape number (`note_of`). For pictures it compares the object only, and gets its motion from
  the picture's depth. That is simpler than with parts.

### 3.7 Light on the picture

- **Sun and lamps** light it in the frame like any surface: it carries colour and direction, not light. Day, night and moving lamps just work.
- **Shadows it throws** stay those of the real shapes. **Shadows it receives** are looked up at the place its depth gives, started one square further out.
- **Bounced light:** its cells belong to the object and grow with distance already. No change.
- **Windows and lamps:** a square also keeps how much it glows, multiplied by the lamp's state in the frame. Glass by day: its
  usual sky reflection, from the square's direction and roughness.

### 3.8 Movement

- **Whole objects that move** (a cart, a door): the picture moves along. Nothing to do.
- **Bodies and cloth** (goblins, banners) change shape, so a picture would freeze them. They have few shapes and keep them. Instead they are
  posed again only when the change would be visible, about a quarter of a pixel. This replaces the set 45 m and 25 m, where they stop today.

### 3.9 What it serves later

| Later step | Its use |
|---|---|
| Loading in pieces | a far region needs only its pictures, not its shapes |
| Sun shadow map in tiles | far tiles could be cast from pictures, so memory follows size too |
| RTS mode | hundreds of buildings at one shape each |

## 4. What this is not

- Not classic LOD: no second models, nobody makes or tunes anything, no hand-over distances set by hand. The picture is taken from the one model.
- Not `house_far` (2026-12-21): that swapped a house at 30 m for a painted copy made by hand. It can be deleted once this is proven.
- Not a gain for today's town. All its shapes cost 0.25 ms (C), and most are near. It pays in open views and large scenes.

## 5. Test plan

The judge is **the true picture**: the full model, averaged over many samples a pixel. Today's single frame is no judge at a distance.
Pictures are looked at in real size, full screen, and in motion.

| # | Test | How | Passes when |
|---|---|---|---|
| 1 | **Cost follows size** | 90 House2s at 100, 200, 400, 800 m; the empty scene's time taken off | from the change-over on, each doubling cuts the time to a third or less; **the picture's pixels cost no more than the full model's** |
| 2 | **Sharp and true** | stills against the true picture, sun high, sun low, night | sharpness 90 to 110%; mean tone within 2 levels |
| 3 | **No holes** | 1,000 random cameras, object or sky compared per pixel; the block's cuts looked at closely | no hole larger than a pixel; no object missing |
| 4 | **Calm in motion** | the run of stage 2 in the engine, **with the upscaler** | flickers no more than the full model with the upscaler; the change-over can't be seen |
| 5 | **Every kind** | House2, House3, the block in pieces, a tree-like thin object | tests 1 to 4 with the same setting |
| 6 | **Light** | lit windows and torches at night, sun low, shadow of one house on another | no visible change at the change-over |
| 7 | **50 to 150 m** | 90 House2s there, with the unseen skipped | drawing at most half of today's |
| 8 | **Worst case** | as many houses as fit, the camera turned fast | no list too full; no frame over budget |
| 9 | **Nothing near changes** | town and maze, today's reference views | same picture; no more than 0.1 ms slower |
| 10 | **The user's eye** | a live walk, F1 switch on/off | the user approves |

Tests 1 and 4 decide. **Passed for House2 by day (stages 3 and 4):** 1, 9, and 4 but for the roofs' change of look (stage 5). **Open until tested:** the block's pieces (3, 5), night windows and
shadows (6), and the gap from 50 to 150 m (7).

Known limit: the sun shadow map stops loading somewhere between 90 and 126 House2s (M). Until it is in tiles, tests 1 and 8 use 90 houses.

## 6. Stages, each with a gate

| Stage | What | Goes on only if |
|---|---|---|
| 1 (done) | Measure an open view; narrower boxes | the picture stays the same |
| 2 (done) | Compare the ways to stand in, in test programs | one way beats the full model at a distance, stills and motion |
| 3 (done) | **Pictures in the engine**: House2 only, by day, sun and shadows, simple switch | test 1 (cost), then tests 2 and 4 by eye |
| 4 (done) | **Smooth change-over**, the upscaler told about pictures | tests 3 and 4 |
| 5 (built) | **Skip the unseen** near | test 9 passed; test 7 not (a fifth less, not half) |
| 6 (built) | **Everything else**: House3, the block in pieces, windows and lamps, movement by visible change | tests 5 and 6 |
| 7 (done) | Packing, worst case, on by default; `house_far` deleted | tests 8 and 10 |

Stage 3 comes first because it answers the two big questions, cost and look with the upscaler, before anything else is built on them.

## 7. Risks

| Risk | Answer |
|---|---|
| Following the depth costs too much per pixel (24 steps today, up to 3 pictures) | test 1 in stage 3. Levers: fewer steps at the smaller sizes, a coarse depth first, one picture only outside the change-over of directions |
| The upscaler blurs or trails the pictures | test 4; they carry true depth and motion, as any surface |
| The change-over shows | faded (3.6); if not enough, it moves further out |
| A gap at the block's cuts | pieces overlap a little and also show their neighbour at the seam |
| Thin things (railings, bare branches) thin out or thicken | test 5; "how much is covered" decides, not all or nothing |
| 50 to 150 m stays too dear | the strict small pictures of stage 2 would halve it. They come back only if test 7 fails |
| Memory with many kinds | packing; kinds far from the player keep only the small sizes |

## 8. To fit into the code

- Done: `scene/pictures.odin` (made at loading), `world/pictures.odin` (which are far, each frame), `lib/picture.slang`, `raster/picture.slang`,
  `scene_resolve_far.slang`. The colour goes through the `faces` buffer to a material of its own (kind 23), so the shading didn't change.
- `world.odin`: per object, shapes or picture; `placed_list` and `placed_sort` give way to the list of 3.5 and an indirect draw.
- `raster/`: a picture is drawn as one box whose pixels follow the ray and write their own depth.
- `scene_resolve.slang`: a picture's colour, direction, roughness, glow and shadow start.
- `lib/upscale.slang`, `upscale_prepare.slang`: pictures compared by object (3.6).
- `goblins.odin`, `sway.odin`: the set distances go (3.8).
- `engine/raster.odin`: the depth image kept after drawing (today it is dropped) for 3.5.
- `scene/tree.odin`, `demos/count`: ways 1 to 3, no longer needed. `scene/pictures.odin` and `demos/far` still use its view and colour helpers; those move over when it goes.
