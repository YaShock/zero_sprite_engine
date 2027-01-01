# Forests: design and test plan

> NME's design document, kept as written, with its measurements and history; paths are NME's ([`README.md`](README.md), "Now"). How the world renderer works now: section 6 of [`docs/ARCHITECTURE.md`](../../ARCHITECTURE.md).

Status (2026-12-28): **stage 1 built (`run_terrain.bat forest`; section 7.1), stage 2 built (`run_wood.bat`; section 7.2), its look approved by the user (2026-12-28), stage 3 built (`run_town.bat hills forest`; section 7.3): near, middle and far in the engine, stage 4 built (section 7.4): the trees' shadows; seen in motion by the user, "it looks good" (2026-12-28). Stage 5 begun (section 7.5): wind built, the birch approved by the user and mixed into the forest; undergrowth approved by the user (2026-12-28) and planted in the engine, bushes and young trees at the edges; open: the cost (3.6 to 4.6 ms in and beside the wood, 3 planned), edges further than about 150 m still bare trunks.** Part of E7 step 7 (CONCEPT.md §7.2), on the ground of LARGE_TERRAIN.md. The user: "a very large and difficult one, let's take a cautious
and forward looking approach."

Numbers are marked **(M)** measured in NME, **(C)** calculated, **(E)** an estimate that a test has to confirm, **(R)** read in a source (section 9).

## 1. The requirement

> The forest is a forest, near and far. What it costs follows how much of the screen it fills, not how many trees there are.

- **No line** where trees turn into something else: no ring, no popping, no moving "wall" of changed brightness.
- **Where that change happens is found by test and by the user's eye**, not set by calculation: "we would need to establish this transition zone empirically."
- **Procedural through and through**: one rule says where each tree stands, how tall, which kind, which colour. Near trees, far forest, shadows and walker all ask that rule.
- **A floor and headroom**: complete and good-looking on the GTX 1070, "the very low end". Better cards turn the same numbers up; nothing the look depends on needs them.
- The ground under it can change: a crater takes its trees along.
- Scenes without a forest stay as they are, to the last bit, at no cost.

The look to reach: Kingdom Come: Deliverance 2 (time stamps in section 9). First forest: **pines**. Grass is a design of its own: GRASS.md (in the forest's openings since 2026-12-29).

## 2. The balance

Two costs, and they behave differently: **shapes** cost by number, without end; **work per pixel** is capped by the screen.

GTX 1070, 1440p at 85%, 103 degrees across, all of it forest, one tree per 25 m2, 10 m of crown (C, from 0.0043 ms per 1,000 shapes (M)):

| Single trees up to | Trees in view | A crown there | 1 shape a tree | 10 shapes a tree |
|---|---|---|---|---|
| 200 m | 1,400 | 43 pixels | 0.01 ms | 0.06 ms |
| 300 m | 3,200 | 29 | 0.01 | 0.14 |
| 500 m | 9,000 | 17 | 0.04 | 0.39 |
| 800 m | 23,000 | 11 | 0.10 | 0.99 |
| 1,200 m | 52,000 | 7 | 0.22 | 2.2 |
| 2,000 m | 144,000 | 4 | 0.62 | 6.2 |

- This is the count alone. Pixels drawn over each other, light and shadows come on top.
- A crown of 17 pixels needs several shapes to look like a tree. So a forest of single trees gets dear between 500 and 800 m, while a layer costs the same at any distance.
- **Single leaves are out of reach**: about 200,000 on a tree, 0.9 ms for one tree (C). The smallest piece is a twig with its needles.

## 3. What others do

| Who | What they do | What we take | What we leave |
|---|---|---|---|
| **Flight Simulator** (R, slides 72 to 84) | 6.3 million trees in view, one engine-made picture each. Colour taken from the ground's photo, so trees "fade out naturally". Evenly spread places, so any number of them can be left out; the last ones fade in a fine pattern. Dark between far trees by short shadows found on the screen | one colour for tree and ground; leaving trees out one by one; dark gaps | a picture for every tree to the horizon; photos |
| Its players (R) | complain about a visible ring of trees round the plane, trees popping in, orange trees against green land | what to test for | |
| **Kingdom Come 2** (seen in videos and pictures; no talk found) | full trees with shadows for a few hundred metres, then smooth simple ones nearly to the horizon | dark inside with sunlit patches, uneven mix, dense edges | separate models by distance |

Flight Simulator's slides 77 and 78 show one hillside with the forest only in the ground's colour, then with trees. On the far ridges they look nearly the same. Closer, the coloured
ground is a smear without outlines. **So a layer can start early, but it needs bumps, dark gaps and rough edges, not colour alone.**

## 4. The design

### 4.1 In one line

**Near: trees from twigs. Middle: the same trees from fewer, larger shapes. Far: the forest is part of the land, raised and rough. One rule for all three.**

### 4.2 The rule

- The ground is divided into places 5 m apart, each moved a little by chance.
- Each place has fixed numbers by chance: height, turn, tint, and a **rank** from 0 to 1.
- The land says how dense the forest is there (slope, height, damp, a slow pattern for clearings). A tree stands where its rank is below that density.
- **Exceptions** in a short list: felled trees, craters, a clearing for a house.
- Trees are never listed for the whole world, and take no place among the 16,384 objects. They are made for patches of ground round the eye, on other threads, as the ground's rings are.

### 4.3 The far forest: a layer of the land

- The ground's rings keep four more bytes a point: how high the forest stands, how dense, its tint, its kind (4 MB a ring (C)).
- **The height is made from the very trees of the rule**: a bump where each tree stands, a dip between. It is written when points are made, so a pixel pays for one read.
- When drawing, the card raises the ground by it. **No second surface, no more triangles.** The walker, the houses and the light's rays still know the true ground.
- **Light**: its facing from the bumps, dips darker, the forest's own roughness.
- **Further out** a tree is smaller than the points are apart (from about 1 km). Then bumps fade into an even roughness with **the same mean brightness**, as the land's surface does.
- Its height counts for the hills' shadow and sky light, so a wood shades the field beside it.
- **Weak spot**: where a forest ends it drops like a wall, and against the sky it looks too smooth. Single trees stay longer along edges and skylines.

If raising the ground isn't good enough: a second surface above it, only over forest. Dearer, but the ground stays visible under it.

### 4.4 The change from trees to layer

- **Over a wide band, not at a line.** Trees disappear one by one by their rank, each fading in the fine pattern our far houses use, while the layer rises from the ground between them.
- **Both show the same tree** in the same place, height and tint. A tree that goes leaves its own bump.
- **The mean light must match**, or the user's moving "wall" is back. The layer's colour is therefore measured from the real trees by the engine, not chosen.
- Set as **a crown's size in pixels**, not in metres, so it holds at any resolution and zoom.
- From above one sees between the trees, from the side only the first rows. If the two need different distances, the angle goes into the rule.

### 4.5 The near tree

- Trunk and branches from round shapes, grown by a recipe: a file of numbers, as every object of the library, made and judged in the preview first.
- **Twigs with needles as single shapes**, about 500 a tree. 200 trees: 100,000 shapes, 0.4 ms by count (C). What their pixels cost is not known: they overlap a lot.
- Two ways to draw a twig, to be compared in stage 2:
  1. a flat shape with needles cut out by a formula;
  2. a small picture of a twig, made by the engine from real needle shapes.
- Not every tree its own: about 8 different ones a kind, turned, scaled and tinted.
- Both ways need the holes to close evenly with distance, or crowns grow thin or shimmer.

### 4.6 The middle tree

The same recipe stopped earlier: branches with all their needles as one rough shape each, then a few for the crown, down to one. Not a second model. The step follows from the size in pixels,
as with everything else. If this can't be made to look right, our far pictures (64 directions, 8 MB a kind (M)) are the tested way out.

**Built (stage 3): pictures at once**, not the rough shapes: one square a tree, 2 triangles, with that pine's picture taken by the engine from its own twigs when the world opens (8 pines, 8 sides, 5 heights, 32 MB for all). Still one model: change the recipe and the pictures follow.

### 4.7 Light

What makes a forest look real is mostly light: dark inside, bright patches, crowns glowing against the sun.

| What | Near | Far |
|---|---|---|
| Sun's shadow | the shape map in tiles, as for houses | the layer's dips and height |
| Sun through needles | light from behind passes in part | in the layer's colour, by the sun's direction |
| Sky light under the trees | taken away by density and height below the crowns: one read | the same number |
| Bounced light | as houses in the open: by formula | the same |

- Trees that sway move their shadows, so their tiles would be redrawn each frame. Likely answer: only the nearest trees' shadows move.
- By physics first, no hand-set correction. Night, moon and fires use the same path.

### 4.8 Floor and headroom

| Lever | GTX 1070 (proposal) | Better cards |
|---|---|---|
| Size at which trees become layer | found in stage 1 | smaller, so later |
| Twigs a tree | about 500 | more and finer |
| Shadows from single trees | near ones | further |
| Undergrowth | sparse, close | dense, further |
| Bounced light | by formula | traced |

All are numbers of one system. The card asks for its power and memory already (WORLD_IN_PIECES.md, stage 5).

## 5. Cost targets (GTX 1070, 1440p at 85%, the screen full of forest)

| Part | At most (E) |
|---|---|
| Near and middle trees, drawing and surface | 1.5 ms |
| Their shadows and light | 0.8 ms |
| Layer, beyond the ground it replaces | 0.3 ms |
| Undergrowth | 0.4 ms |
| **In all** | **3 ms** (a proposal; the hills are at 4.7 to 5.5 ms without trees (M)) |
| Card memory | 150 MB |
| CPU per frame | 0.2 ms, making patches on other threads |

A forest 2 km away that fills a tenth of the screen may cost a tenth of this.

## 6. Test plan

| # | Test | Passes when |
|---|---|---|
| 1 | **The change can't be found**: from the ground, a hilltop, in flight at 50 m/s | the user can't point to it, full screen, in motion |
| 2 | **Mean brightness** of a wooded slope while one comes nearer | steady within 1% |
| 3 | **Cost follows size**: the same forest at 250, 500, 1,000, 2,000 m | at most in step with its pixels |
| 4 | Same tree: layer's bump against the tree that stood there | same place, height, tint |
| 5 | Calm: needles and crowns in motion, with and without the upscaler | no glitter, no trails |
| 6 | Worst views: inside the forest; its edge from 10 m; from above | within the 3 ms |
| 7 | A crater in the forest | trees gone near and far, no bump left |
| 8 | **Town, maze, hills without forest** | same pictures to the last bit, same time |
| 9 | The look up close | the user approves |

Per stage only the tests it names.

## 7. Stages, each with a gate

| Stage | What | Goes on only if |
|---|---|---|
| **1** | **The change-over test.** In the terrain test program: the forest at true density by the rule, plain cone trees, the raised layer. Keys for the size at which it changes (200, 300, 500, 800, 1,200 m) and for the width of the band (narrow, medium, wide) | tests 1, 2, 4 at some setting; layer within 0.3 ms. That setting is kept |
| **2** | **A small pine wood, 30 x 30 m, close up**, in the preview. Both ways of drawing a twig | tests 5, 9; cost known for the first time |
| 3 | The middle trees, and all three joined, in the engine: hills with a forest | tests 1 to 4, 7, 8 again with real trees |
| 4 | Light: shadows, sun through needles, dark under the crowns | tests 6, 9 |
| 5 | Wind; a second kind, with leaves; edges and undergrowth; mixed woods | 3 ms still held; the user's eye |

### 7.1 Stage 1, measured (2026-12-28)

`run_terrain.bat forest`: `src/demos/terrain/forest.odin`, `shaders/terrain/forest*.slang`. A real forest's density (a place every 5 m), plain cone trees.

- **The rule runs on the card.** Each frame it asks every place about the eye, keeps the trees in view, and draws them. No list of trees is stored; only the layer's points are.
  (Planned: made on other threads. Not needed so far.)
- **Keys**: 1 to 5 where the change begins, B how wide, L trees alone or layer alone, E edges, X the layer in colours, G a flight.
- **One light for trees, layer and the ground under them**: darker the deeper below the crowns.
- **The layer's mean light**: how deep one sees into the forest is measured from the drawn trees at the start (8 densities, 64 angles), the faces seen are worked out from the view and the sun.
  Measured with the sun in it on level ground, it was 15% off on slopes; so apart it needs no new measuring when the sun moves.

Cost, GPU ms, 1440p at 85% (M). Finding: asking the places and what the ground hides. Light: beyond trees drawn to 3 km:

| Change begins at (medium band) | Trees drawn: meadow / hilltop / flight | Finding and drawing them | Light, more by |
|---|---|---|---|
| 200 m | 600 / 1,600 / 30 | 0.15 to 0.21 | 0.12 to 0.34 |
| 300 m | 2,800 / 4,400 / 300 | 0.16 to 0.23 | 0.11 to 0.31 |
| 500 m | 11,400 / 12,400 / 3,500 | 0.21 to 0.29 | 0.05 to 0.24 |
| 800 m | 31,700 / 20,500 / 23,400 | 0.41 to 0.48 | 0.03 to 0.16 |
| 1,200 m | 69,400 / 35,400 / 61,600 | 0.61 to 0.95 | 0.03 to 0.07 |
| Trees alone, to 3 km | 91,400 / 109,600 / 144,700 | 0.91 to 1.19 | 0 |

- The land's triangles cost the same with and without the raised forest (0.6 to 0.7 ms).
- These are cones of 10 to 14 triangles. Real trees will take several times that, so the choice between 500 and 1,200 m weighs more later.

Brightness against all trees drawn, forest part of three views (M): on the mean 0.96 to 1.03; single rows of the picture 0.94 to 1.11 (the worst: a shaded slope, change at 200 m). **Test 2's 1% isn't met.**

- **What still gives it away is sharpness, not brightness.** The layer's points are 1 to 4 m apart where it matters, a pixel there is 0.3 to 0.9 m: soft bumps beside crisp trees, plain at 300 and 500 m, least at 800 m.
- **The sharp layer (built the same day, key C)**: each pixel of the layer follows its ray through the places under it and shows the very crown the drawn tree has.
  - It takes the sharpness difference away in the stills: at 300 m the two sides show the same trees. Light 0.95 to 1.02 on the mean (M).
  - Each place's answer is kept in a map about the eye (1,024 x 1,024 places, 4 MB); worked out anew for every pixel it was dearer still.
  - Out to where a crown is about 4 pixels wide, then the measured mean.
  - **It costs too much for what it gives** (forest over bare land, GPU ms, M; the three views):

| Change begins at | Soft layer | Sharp layer |
|---|---|---|
| 300 m | 0.4 to 0.5 | 0.7 to 1.5 |
| 500 m | 0.3 to 0.5 | 0.5 to 1.4 |
| 800 m | 0.5 to 0.6 | 0.6 to 1.1 |
| Trees alone, to 3 km | 0.9 to 1.2 | |

  - So where forest fills the picture, simply drawing all these plain trees is as cheap or cheaper. Its cost follows the pixels, theirs the number of trees and triangles: it could only win against far dearer trees.
  - **Proposal**: the soft layer, begun at 800 m or later, and the trees before it drawn plainly (as few triangles as here) once they are small. To be tried in stage 2 with a real tree.
- Left out: craters taking trees along (stage 3), the land's own shadow, the upscaler.

### 7.2 Stage 2, measured (2026-12-28)

`run_wood.bat`: a wood of 60 x 60 m (key B: 30, 120), 135 pines. `src/demos/wood/main.odin`, `shaders/wood/*.slang`.

- **The pine** is a file of numbers, `../shared/object/pine.json`, grown by `../shared/gen/pine.odin`; saved while the program runs, it grows anew (0.1 s for 8 different ones with their picture).
  About 590 twigs a tree, each a flat square of 0.75 m with some 2,400 needles on a metre of shoot.
- **Trunks** are tubes of 12 sides, **branches** strips turned to the eye; both are lit as exactly round.
- **A needle is thinner than a pixel**, so it is lit as a round thread: the mean over the side the eye sees, plus a little sun through it. No facing is stored, only which way the needle points.
- **Holes close evenly with distance**: where a pixel holds several needles, as many pixels stay as they cover, in a fine pattern.
- **Sky light** is worked out while the tree grows, for each twig: standing alone, and in a wood. Two numbers a twig.

Both ways to draw a twig (GPU ms, GTX 1070, 1440p at 85%, one sample a pixel (M)):

| View, twigs drawn | Trunks, branches | Twigs by formula | Twigs from the picture | Light (picture) |
|---|---|---|---|---|
| Inside, 55,000 | 0.11 | 1.44 | **0.27** | 1.15 |
| Edge from 11 m, 78,000 | 0.17 | 2.29 | **0.42** | 1.14 |
| 1.2 m before a twig, 78,000 | 0.19 | 1.65 | **0.53** | 1.45 |
| From above, 78,000 | 0.16 | 1.99 | **0.32** | 1.48 |

- **The picture wins**: 3 to 6 times cheaper, and it looks like needles where the formula looks like leaves. It takes 8 MB for all four kinds of twig together; the engine makes it from the needles, no file.
- **The risk "twigs cost more pixels than thought" is answered**: drawing stays at 0.4 to 0.7 ms in these views, of the 1.5 ms allowed.
- **Light is now the larger part**: 1.1 to 1.5 ms for the whole picture, ground included, 8 looks at the sun's shadow a pixel. That is stage 4's work.
- Not counted: drawing the sun's shadow picture (once here, the wood stands still). The user saw no shimmer at all in motion, at 4 samples a pixel; one sample with the upscaler, as in the engine, is still to be seen (test 5, stage 3).
- Stand-ins: the flat ground with its moss, a plain sky, one shadow picture for the wood.

### 7.3 Stage 3, measured (2026-12-28)

`run_town.bat hills forest`: the hamlet in a clearing, pines on the hills to the horizon. Code: `src/world/forest.odin`, `shaders/forest/`, the rule in `shaders/lib/forest_rule.slang`; a scene asks for it with `ground.forest`: the tree's recipe.

| Drawn as | From | A tree is |
|---|---|---|
| The approved pine, twig by twig | 0 to about 80 m | over 170 pixels tall |
| Its own picture | to about 800 m | down to 16 |
| The raised layer | from there on (at 1,120 m alone, at a forest's edge twice as far) | under 16 |

GPU, ms, GTX 1070, 1440p at 85%:

| View | Near | Middle | Finding them | The whole frame |
|---|---|---|---|---|
| Inside the wood | 1.36 | 0.22 | 0.07 | 7.7 |
| Hamlet | 0.50 | 0.38 | 0.07 | 7.2 (5.6 without the forest) |
| From 120 m up | 0.03 | 0.74 | 0.06 | 6.4 |

- **Trees 0.8 to 1.65 ms** of the 1.5 allowed: inside the wood a tenth over. All of it together, hamlet: +1.6 ms, of which 0.6 is surface and light. Card memory +82 MB (of 150).
- **Test 2, brightness** when the changes are moved: twigs against pictures 0 to 1.4%, trees against layer 0.4 to 2% from the ground and from 120 m up; 2 to 3% looking down steeply from 700 m. The 1% asked for is not reached everywhere.
- **Test 5**, one sample and the upscaler: it needed to learn what needles are (they hide nothing for good), else crowns were grainy; now no trails on the sky. Near crowns still step a little: standing still 2% of their pixels by more than 24 of 255 levels, walking they are rougher than at rest.
- **Test 7**: a crater clears its trees near and far (`NME_CRATER_AT=<frame>,<x>,<z>,<radius>`).
- **Test 8**: town and maze the same to the last bit without the upscaler (six views, 0 pixels); with it, the town differs from the old version by 26 pixels, from itself run twice by 46.
- **Light so far is a mean**: how much sun comes through is set by the true shadows of the approved wood (needles 0.51 to 0.61, floor 0.39), by height and density. No shadow of a tree falls on anything yet: stage 4.
- Tests 1 and 3 with the user's eye, in motion: open.
- **The user saw a crumpled, dark band where the layer begins (fixed the same day)**: the land's points stand 4 to 8 m apart there, too coarse to raise each crown, and the dips were darkened too much. Now the layer's shape is the smooth canopy and the crowns are only in its colour, at about a third of the contrast. Trees against layer after it: within 1% in that view, 1.7% in the one from 120 m up.
- **The user saw the dark spots on sunlit bark flicker (fixed the same day)**: a tree's own pattern was picked by its slot in the graphics card's list, and that order is another every frame. Now by the tree itself (`own` of a `Stand`), for the bark, the twigs' and the pictures' grain. Standing still, frame to frame, pixels that step by more than 12 levels: trunk 20% before, 0.02% after; near crowns 7.8%, 0.06%. Rule: never take a pattern from a slot of a list filled on the card.
- **The user saw circles round the camera, looking down from a flight, where treetops change shape (fixed the same day)**. Two causes. (1) A tree's picture is taken from 5 heights, and all trees took the next one at the same angle: a circle at 104 m, a weaker one at 220 m. Now each tree goes over at its own moment, for a short while with both, and the picture is bent to the height it is seen from; the same for its 8 sides. (2) Where twigs end (80 to 100 m) the pictures were flatter than the twigs: they knew no needle's way. Now a second picture keeps that and the twigs' own colour, and is lit as twigs are. Twigs against pictures: 1 to 2% in brightness; the light and dark within crowns 15.0 against 16.4 of 255 (pictures 12.4 before).
- Its cost: pictures 0.74 to 1.02 ms from 120 m up (the whole frame 6.4 to 6.8), hamlet 0.38 to 0.47 (7.2 to 7.4), inside the wood 0.22 to 0.26 (7.7 to 7.8); card memory +33 MB (the forest 115). A tree's picture is now drawn as a square for the crown and a narrow strip for the trunk, which took back 0.1 to 0.2.
- Seen, not done: the layer's open edge at 1 km and more is a plain slope, brown at its foot, where trees have trunks; thin dead branches against the sky are dashed; the wood's floor is plain; the engine's last object number (16,383) is the forest's.

### 7.4 Stage 4, measured (2026-12-28)

- **How**: the trees near the eye are drawn once as the sun sees them, each crown from its picture, each trunk as a strip, onto five squares round the eye: 82 m wide with texels of 8 cm, each next one twice as wide and coarse, the last 1.3 km. Kept: how much of the light crowns take and from how high, and the same for trunks. One look a pixel for needles, bark, ground and houses. A square is drawn again when the eye has moved a sixteenth of it, one a frame at most. By night the moon, by the same code (not looked at yet: this scene has no moon). No shadow with the sun under 7 degrees.
- **Not the houses' shape map**: that one lists whole shapes and meets them exactly; needles have no exact shape worth meeting.
- **The first version ended at 170 m in a plain edge** that would have moved with the eye. Now the shadows reach as far as single trees are told apart and fade into the mean from 260 to 560 m.
- **The mean had to learn where the eye looks from**: with the sun behind, one sees mostly the lit sides. Against the drawn shadows, from five sides: the mean was 7% too bright to 25% too dark, now within 5% where the two meet (`seen_lit`).
- **Further off** a wood shades the field beside it by one look at the canopy towards the sun.

| View (GPU ms) | Whole frame before | After | Shadows' part |
|---|---|---|---|
| Inside the wood | 7.86 | 8.11 | 0.25 |
| Hamlet | 7.41 | 7.67 | 0.26 |
| From 120 m up | 6.81 | 7.03 | 0.22 |
| Steeply down from 120 m | 9.04 | 9.41 | 0.37 |
| Flight at 50 m/s, mean | 7.21 | 7.30 | 0.09, no long frames |

- **0.1 to 0.4 ms of the 0.8 allowed.** Card memory +51 MB: the forest is at 166 MB, **over the 150 planned**.
- Test 8: town and maze the same (six views, 0 pixels). Test 5: standing still 0.00 to 0.04% of pixels step; walking as before.
- Not done: wind in the shadows (stage 5), trees in the air's and the mist's shadow, in the houses' bounced light.

### 7.5 Stage 5, so far (2026-12-28)

**Wind** (`forest.slang`'s `blow_at`, `swung`; `NME_WIND=<strength>`, 1 as a rule, 0 none):

- One wind for all, from a tree's place and the time alone: gusts pass over the wood, in them each tree swings at its own moment. A top leans up to 16 cm, a branch rocks 5 cm at its end. Pictures lean too; the far layer stands still (there it is less than a pixel).
- Light on a tree is worked out where its spot grew, so its own shadows go with it. On the ground and houses the shadows are moved when read (`under_wind`), the shade is not drawn again.
- Each tree's pixel tells the upscaler how far it moved (`went`), else crowns would smear: with wind 4% less fine detail than without, no trails.
- Cost: 0.08 to 0.18 ms. Town and maze the same (six views, 0 pixels).

**Birch** (`../shared/object/birch.json`, `run_wood.bat birch`): the pine's generator, with leaves on the twigs instead of needles where a recipe has `leaf`. About 570 twigs a tree. A leaf is lit as flat: from its own side, or shining through from the other. The pine stays the same to the last bit.

| View (ms, 1440p at 85%, one sample) | Trunks, branches | Twigs | Light |
|---|---|---|---|
| Inside, 53,000 twigs | 0.09 | 0.43 | 1.39 |
| Edge, 76,000 | 0.14 | 0.63 | 1.32 |
| From above | 0.13 | 0.50 | 1.67 |

- Twigs cost up to half as much again as the pine's: larger, and more of each is leaf.
- The user loves the look (2026-12-28).

**Mixed woods** (`ground.forest_second` in the scene file; `forest.slang`'s `Kind`, `second_share`, `which_tree`):

- Birches stand in groups among the pines, and more of them where the forest is thin and along its edges. A place's kind comes from the same rule as its tree, so near, middle and far agree.
- **The pictures are shared**: of the eight trees with pictures, four are pines and four birches. A second kind so takes 8 MB more, not 66: the forest 174 MB, the card 853 MB. The price: four different pines, not eight. A scene without a second kind still has eight, and its picture is as before.
- The far layer keeps each point's share of birches (7 bits; height has 13 now, density 12) and mixes two measured lights, one of each kind's wood.
- Light at the changes, on a forest of birches alone (the pine's in brackets): near to picture from the ground +3 to 4% (0 to 1%), from above -4 to -10% (-7 to -11%), picture to layer +6% (+4 to 5%).
- Shadows close up are now read through a smooth curve (`shade_at`, `close`), not straight from texel to texel: a thin slanting trunk's shadow was a chain, and in the wind shadows moved in squares. 0.05 ms, on ground and houses only.

| GPU ms (1070, 1440p at 85%) | Pines, wind | Pines and birches |
|---|---|---|
| Steep, from 120 m | 9.62 | 9.65 |
| Over the wood | 7.10 | 7.14 |
| In the wood | 8.42 | 8.57 |
| Hamlet | 7.83 | 8.01 |

Town and maze the same (six views, 0 pixels).

**Undergrowth, in the preview only** (`run_wood.bat under`; `../shared/gen/undergrowth.odin`; recipes `fern`, `bilberry`, `hazel`, `pine_young`, `birch_young` in `../shared/object`):

- Given back as a pine is (branch pieces, twigs, four twig pictures a kind), so whoever draws trees draws it. A fern's leaf is four flat pieces, each leaning further over; a bilberry is 22 twigs, a fern 34, a hazel 74. Young trees are the trees' own recipes with other sizes.
- A place every 0.8 m: ferns and bilberries in patches of their own, bushes and young trees at the edge and in gaps.
- Cost there (60 m wood, everything drawn whatever its size): in the wood 0.8 ms, at the edge 0.6, from above 0.5. **Over the 0.4 planned**; from above nearly all of it is wasted. In the engine it has to end where it is too small to see, and skip what is out of the picture.
- Twig pictures: 16 MB a kind in the preview's simple sheet, 2 to 8 MB of it used.

**Undergrowth, in the engine** (look approved by the user, 2026-12-28; `run_town.bat hills forest`; `ground.forest_under` in the scene; `NME_UNDER=off`, or `NME_UNDER=low,tall` for other ends):

- Its places, 0.8 m apart, are kept in a map of 1024 x 1024 round the eye (`forest_low.slang`), by the preview's rule; "inside the wood" is how dense the trees stand there.
- Each frame the card picks those in the picture (`forest_seen_low.slang`), two lists: tall (bushes, young trees, at most 4,096) and low (ferns, bilberries, at most 16,384). Each plant ends where it is 8 (low) or 20 (tall) pixels high, half of them earlier, thinning out by itself: no circle.
- Where they are gone the floor takes on their green, in the same patches; more from the side than from above, as plants hide more of it from the side. Against everything drawn: 4 % off from the side, 4 to 9 % from above (red and green, over the pixels it changes).
- They throw shadows: low ones on the finest of the five squares, tall ones on three.
- Each twig's square is cut to what its picture fills, and the nearest are drawn first: 0.1 to 0.2 ms less, for the trees too.
- Cost by turns with and without (GTX 1070): wood **1.05 ms** (it changes 23 % of the screen), hamlet **1.1** (35 %), from above **0.03**. **The 0.4 planned is not held**; about 0.65 of it is a leaf pixel's light, twice a ground pixel's, 0.4 the drawing. Tried without gain: no wind, no gloss, no tree shadows on them, a shorter way for them alone; ending twice as early.
- Memory: +17 MB; the forest 191 MB, the card 870.
- The whole forest against the bare hills: wood 9.54 against 4.92 ms (**4.6**), hamlet 9.15 against 5.55 (**3.6**): over the 3 planned.

**After the user's flight (2026-12-28):**

- Trees were missing in the picture's bottom corners when looking down: both quick tests of what lies beside the picture (forest.odin, `forest_seen.slang`) had a fixed angle. They now use the angle of the picture's own corners (`looked_at`), all round when it shows the ground straight below.
- "The shadow contrast on the ground is overdone; only trunks and thick branches cast full shadows": crowns and undergrowth now take 0.7 of the sun (`CROWNS_TAKE`, forest.slang) on the ground, on houses and on what grows low; trunks take all. The mean further off follows (`floor_sun`). Shadows on the trees themselves unchanged. No time gained, none lost.
- Short ghosts behind plants passing close: leaves large on the screen now hide what is behind them, for the upscaler as trunks do. A small gain (1.9 to 1.7 % of the pixels off, walking through ferns); the rest left as the upscaler's (the user: not worth much effort).

**The green-brown wall in the wood (2026-12-28, after the user's walk video, https://ya.ru/video/preview/11183583401405697422, 19:39 to 19:49):** one sees 15 to 25 m there, not 80 to 100; the cost is paid near by, and what lies behind is neither seen nor drawn.

- **Young firs** (`fir_young.json`, 3 to 6 m, green to the ground) stand between the trunks, in clumps with room to walk (`thicket`, forest.slang): worked out near the eye each frame (`forest_seen`), no map and no memory. From twigs to about 30 m, then from pictures, gone at 82 m. They take two of the birches' four picture places. They cast no shadow of their own.
- **Right behind them the far layer rises** (`FOREST_WALL`: from 38 to 55 m, to 0.85 of its height; `NME_WALL=from,to,height`), drawn as thickets with dark between: whatever lies behind it is skipped. As the eye climbs from 14 to 30 m over the ground it sinks to the layer under the tops, which now begins at 24 to 36 m, not at 65: only a cone right below stays open.
- **Dead wood** (`deadwood.json`: a fallen trunk with moss, heaps of dry branches; no twigs, cheap); half the ferns brown; more moss and litter on the floor, which is darker; trunks differ in thickness by up to 45%.
- **Light back from the wood** (`wood_back`): a spot that does not see the sky sees needles and floor in the sun. Without it all shade was black.
- **A fault found:** the mean light's 48 passes ran in one frame, 2.04 s, and Windows takes the card away after 2 s (it happened once). Now one pass a frame: about 2.4 s of slower frames after the start and after a change of the sun.
- GPU ms (1070, 1440p at 85%), before and after:

| | Before | After |
|---|---|---|
| In the wood, three places | 11.7, 11.2, 8.9 | 11.0, 11.2, 8.2 |
| Steep, from above | 8.5 | 8.4 |
| Low over the tops | 9.8 | 9.6 |

- The dearest part in the wood is now the light on twigs and leaves (`scene_resolve_forest`, 3.0 ms); trees from pictures fell from 1.8 to 0.2. Memory as before (870 MB). Town and maze the same (six views, 0 pixels).
- Open: the wood is dark, its exposure being the open field's; the wall not yet judged in motion.

**Crowns and hills after the drone video (2026-12-29, the taiga video again: 0:33 to 0:45 rising from the ground through the crowns, 0:46 to 1:16 the panorama; not its blue tones, cloud shadows or autumn larches):**

- **Four crowns instead of one for the pines** (`forms` in `pine.json`, taken by turns): a broad cone and a narrow spire, both down to 2 or 3 m, a dense round top, an old sparse one with a bare trunk (the look before). Each year's growth is shorter than the last one's, so branches crowd towards the top. About 670 twigs each (635 before).
- **Heights** from 0.6 to 1.12 of the mean tree, most of them tall (0.85 to 1.1 before): low ones fill the room between.
- Bark within a crown is dark from where that tree's own crown begins (it was a fixed height; orange lines showed from above). Birches a little more evenly spread.
- **Hills of this scene only** (`hills` in `make_hills.py`): broad low ridges one behind another, half of all slopes under 8 degrees, 600 m from lowest to highest (780), no sharp peaks. The other hill scenes keep theirs.
- **Forest over nearly all of it** (`pattern`, forest_rule.slang); a village keeps a meadow of 16 to 40 m about it.
- Seen from a meadow, the layer behind the first trees was a smooth blotchy wall: it now lies in the wood's shade.
- A tree's picture is as wide as that tree (it was its kind's widest) and ends where the layer covers it: 0.1 to 0.25 ms back.
- GPU ms (1070, 1440p at 85%), old crowns and new on the same new hills: in the wood 11.0 and 10.9, 11.2 and 11.2; 18 m up 9.8 and 9.9; 40 m up 9.5 and 9.9; 160 m up 7.2 and 7.5; panorama 6.8 and 7.0. **Not free from above: 0.2 to 0.4 ms**, all of it trees drawn from pictures (fuller crowns cover more). Giving way to the layer a fifth sooner would bring back 0.08 only; not done.
- Town and maze the same (six views, 0 pixels).

**After the user's flight (2026-12-29):**

- "Right below the camera the trees twitch and turn." A tree's picture turned with the eye, while its eight sides are 45 degrees apart: from above that is a turn of up to 22 degrees and a jerk back; and the steepest picture was taken from 69 degrees, so passing over a tree tipped it over. Now the fifth picture is taken from straight above, and each picture is laid where the crown's spots are (`way_to`, forest.slang): from the side as before, from above it simply turns, so the crown keeps still. Over five spots of a flight the crowns stay as those drawn from twigs do.
- Found with it: on slopes the layer under the tops cut straight through crowns seen from above (a picture lies at its tree's middle). They now count as nearer there, for the depth alone: crowns are whole, the treetops closer together.
- **Wind off** (`gale` 0; `NME_WIND=1` brings it back): branches in the middle and fallen trunks moved too. To be tuned later.
- **The wood's edge** thins out over some 50 m, in no circle, trees, bushes and ferns stepping into the meadow (`pattern`, the pads' clear radii). The layer rises 20 m and more behind the first trees, not right behind them, and from a meadow only to 0.48 of its height; it grows to the wall as the eye comes in among the trees (`dense_about`, worked out once a frame). The black shade of the wall is gone again.
- GPU ms: in the wood 10.9 and 11.2, now 10.7 and 10.2; 40 m up 9.9, now 10.1; panorama 7.0, now 7.2; straight down 8.5 (the user's own shot), now 9.4: whole crowns are more to light.

**Real trees under the eye, edges, birches, a town (2026-12-29, the user's next four points):**

- **Real trees below the camera**: a patch round the spot under the eye, as wide as 0.7 of the eye's height over the tree (`FOREST_BELOW`, `NME_FOREST_BELOW=<n>`, 0 = off), until a tree is under 4 px/m (about 216 m up). High up they are drawn thin: every other twig, 1.4 times as large, no branches. Twigs and pictures now share one gloss (`leaf_gloss`): birches from twigs were whiter from above, which would have shown as a moving circle.
- GPU ms straight down, without and with: 150 m up 9.3 and 10.8, 210 m up 10.05 and 11.6; 90 m up 10.5 both. Nothing when looking ahead. Steadiness over 3 m of flight (1 = still), mean and worst tenth: 0.901 / 0.815 without, 0.925 / 0.876 with, 0.932 / 0.893 were all trees real.
- **No wall seen from a meadow**: `deep` (land_ask.slang) = how far inside the wood a spot lies, 0 at an edge, 1 from 45 m in. Seen from low down the layer rises only where it is deep; before that stand real trees and young firs, to 340 m at edges, to 82 m inside.
- **Birches**: 24 to 80 % by place (`second_share`), most at edges and round clearings.
- **A town on the hilltop** at -1275, -655: houses and candles of `town_cycle_fullmoon` (`make_hills.py`; its campfire stands in the hamlet since 2026-12-29, at -1760, 1010, with a stream of smoke), the ground levelled to 69 m, no trees to about 83 m. Its paving is the scene file's `ground.paved` {at, half, material}: a paved square on a land, rounded, the meadow growing in at its edge. `run_town.bat hills forest town` starts there. Left out: the maze's portal (it leads back to the old town). No bounced light on a land yet, so the candle room is dark by day.
- GPU ms: beside the town's fire 7.8, the town from the air 9.2, from 350 m off 9.0. **In the wood 10.7, now 11.4**: not the patch, but more twigs (birches) and their light. At an edge 11.9, the dearest view.
- Town and maze the same (six views, 0 pixels). Not seen in motion by me.

**Fewer birches, far hills of one colour, a snowy range (2026-12-29, after the user's flight):**

- "Camouflage" on the far hills: the birches' groups are some 60 m across, the layer's points further apart than that from 1.6 km on, so they picked groups at random and drew them hundreds of metres wide. Where points can't tell them apart the layer now has the groups' mean (`second_share`'s `even`).
- Birches 17 to 37 % inside the wood, at most 50 % at edges and clearings (24 to 80 before).
- The range: LARGE_TERRAIN.md. GPU ms with and without it in two views: 8.7 and 8.2, 5.6 and 6.1 (so within what two runs differ by; its own part some 0.1 for the air's shadow).
- In the wood 11.5, at an edge 12.2: **fewer birches brought nothing back**, so the 0.7 since the last change is not theirs, as had been written above.
- **The extra ms found (the same day):** every pixel asked for the mountains' shadow (0.4); the town's camp fire was worked out for the whole picture though out of view (0.12); the slower program for far houses ran over the whole picture when one was in view (0.2; now only where they are, resolve_parts). In the wood 11.55 -> 10.99 ms (10.65 before the town and the range), at the edge 12.2 -> 11.5 (10.7), above the hamlet 9.6 (9.3). What is left is not the mountains (under 0.1): about 0.1 is the paving's code, the rest most likely the border's own firs, birches and bushes.
- **Trees, moss, one tone (2026-12-29, the user, with a frame of the taiga video marked so):** a first try the same day (patches of lighter and darker green on the layer, its relief stronger) was "a smeared mess, worse than the uniform green before". Why: such patches lie on the ground; seen across they are drawn out into streaks, and they differed in colour where a real far wood differs in light and shadow. Taken out. Now:
  - **Trees** to 940 m, gone by 1,250 m (edges twice as far), exactly as the layer comes (`still`, forest.slang).
  - **Moss** (`moss`): the look of each pixel of the layer is followed into the treetops, at most 10 places; each place's own tree (forest_rule.slang: the very ones drawn nearer by) is a pointed crown; sunlit side, shaded side, darker the deeper, nearly black between. No colours of its own: those are the mean's. Its own mean is measured with the forest's (forest_mean.slang, the w of the b layers) and divided out, so it can fade without a change of tone.
  - **One tone**: the moss fades from 1.3 to 4.5 m a pixel (about 1.3 to 4.5 km); what stays is the mean light, shadows in it (rays through the trees' pictures), corrected by the trees as drawn: the layer had been 5 to 20 % too bright, most seen across (`as_trees`). Slopes lit by their lie to the sun, drawn trees too (`hill_lit`).
  - **Dents = patches of rarer wood (2026-12-29, the user: the first ones, an oval in every 130 m square, "look round, evenly sized and evenly placed ... the right way is to place rarer wood patches there, like you already have"):** `thinned()` in `lib/forest_rule.slang`, a factor of `pattern()`: three sizes of noise bent by another, over a threshold that itself drifts over 430 m: no two alike in size, outline or thinness, many in some stretches, none in others; about a tenth of the wood, down to 15 % of its trees. Being a part of the density, trees, undergrowth, shadows, ground, birches at the rims and the moss all follow by themselves; it is asked only when places are made, not per pixel. Costs 0.08 ms (over the hills) to 0.2 ms (the user's view close over the treetops): more trunks and lit ground come into view (1070, 1440p at 85 %)
  - **The timer lost passes (found 2026-12-29):** `MAX_STAMPS` was 32 a frame (now 128); the forest scene had grown past it, so its GPU totals left out the last ones (the upscaler's end: 0.6 to 1.9 ms) in some views, and a pass more hid another: the panorama said 6.6 ms, is 8.6; the hamlet 6.9, is 9.1; the user's view over the treetops 11.8 as said. Differences between two versions with the same passes stand; the regular town (21 passes) was never touched. The first 3 s after a start ran at 53 ms a frame: the forest's mean light was worked out then (forest_mean), 48 frames of 16 rays.
  - **The mean light spread out and kept (2026-12-29):** the same 768 rays a direction, one a frame (16 in the first), and the finished sums in the store (`data/store/forest-*.bin`, 0.26 MB) under the hash of all it is made from: trees, pictures, programs, the sun's height (it depends on nothing else of the sun). GTX 1070, the panorama: a first start 11.7 ms a frame for some 9 s, then 8.8; every later one 8.8 from the third frame on. Day to night: no long frame, the old light stays for 16 frames. The picture as before (mean difference 0.07 of 255). With NME_SHOT 16 rays a frame, so that a check's picture is finished by frame 49
  - The upscaler treats the layer as it does needles (scene_shade's note): before that the moss moved 1.1 levels of 255 a frame in a still picture, now 0.19, the drawn trees 0.22.
  - Paid for by: no drawn trees beyond their handover, young firs not asked about past 340 m (they had been to 2 km), a closed wood's normal from 9 reads, not 16.
  - GPU ms (1070, 1440p at 85%), before both tries and now: in the wood 10.99, 10.89; above the hamlet 9.57, 9.64; over the clearing towards the hills 7.18, 7.22.
  - Open: hilltops against the sky are still smooth beyond the drawn trees; moonlight not looked at.

### 7.6 Notes

- **Stages 1 and 2 decide whether this works**, and don't depend on each other. 1 comes first: it is cheap and tells how many near trees we need at all.
- Stage 1 uses stand-in trees. Real ones have finer outlines, so its setting is checked again in stage 3.
- The test program has no upscaler: it will flicker more than the engine does. Judge the change there, not the flicker.
- Its present trees stand 15 m apart, at most a ninth of a real forest. At true density they are planted only as far as needed.

## 8. Risks

| Risk | Answer |
|---|---|
| **Twigs cost more pixels than thought**: many lie over each other | stage 2 measures it before anything is built on it; larger twigs, fewer near trees |
| The change shows from the air, though not from the ground | the angle goes into the rule; the second surface of 4.3 |
| Real trees and layer differ in light when the sun moves | measured at several heights of the sun, not one |
| Needles shimmer | holes close evenly with distance; the upscaler; larger twigs |
| Swaying shadows are dear | only near ones move |
| It looks planted | density, height and kinds vary in groups; young trees, dead ones, gaps |
| It grows beyond one sub-project | grass, bushes and flowers stay outside; one kind of tree until stage 5 |

## 9. Sources

- **Flight Simulator**: L. Fuentes (Asobo), GDC 2022: [slides](https://www.asobostudio.com/files/inline-images/Designing_Terrain_System_Fuentes_Lionel.pdf), saved with notes and as searchable text in
  `../papers/asobo_terrain_gdc2022/` (not in git: list of papers in `../papers/README.md`). Trees 72 to 78, shadows 79 to 83, ground details 84 to 90, water 61 to 65. It gives no times.
- Its players: [the ring of trees](https://forums.flightsimulator.com/t/lod-trees-latest-update/770895).
- **Kingdom Come 2**: [video](https://www.youtube.com/watch?v=z-B0vm_Su0c), 2:30 near and middle, 9:11 to 9:18 middle and far; [without added filters](https://www.youtube.com/watch?v=-9CjdTljrog), 1:31 to
  1:40 far and very far. How it works is read off the pictures.
- NME's own: COST_FOLLOWS_SIZE.md (far pictures, the fade, the mean stays), LARGE_TERRAIN.md (rings, 1c: a million things), WORLD_IN_PIECES.md (memory).

**The treetops as one surface (2026-12-28, after the user's taiga video, https://ya.ru/video/preview/7352118072761929830, from 0:40; not its sun patches):** "In the video the treetops form a dense surface which stretches until the hilltops ... our forest is clearly made of thin trees standing at a distance from each other."

- Trees every 4 m, not 5 (half as many again), thin places filled up (0.88 of the places at least, 0.7 before). Pines pointed (`crown.point`), wider below, green from 0.4 of their height.
- **The layer under the tops** (`sea_at`, forest.slang; `FOREST_SEA`): with the eye 15 to 30 m over the ground and more, the far layer also lies under the drawn trees, at 0.48 of its height, in the shade of the crowns. It hides the ground, the undergrowth and the trunks below, which are then neither drawn nor lit. `NME_FOREST_SEA=off` for comparing: it saves 0.6 to 0.8 ms from above.
- Greens closer: pine a little lighter, birch darker; birches mixed more evenly (no pale blobs far off). A pine's trunk inside its own crown gets 0.45 of the light: no orange lines over the treetops; below the crown its bark is as approved.
- Twigs drawn to about 65 m, not 85 (`FOREST_NEAR_PX` 14): the denser wood hides more.
- Before and after, same minute, GPU ms (1070, 1440p at 85%):

| | Before | After |
|---|---|---|
| Steep, from above | 8.65 | 8.52 |
| Low over the tops | 9.96 | 9.75 |
| In the wood, four places | 8.0 to 10.3 | 8.9 to 11.6 |

- **Open: in the wood it costs 0.9 to 1.3 ms more**: more trees in view, drawn from their pictures and twigs. Memory as before (870 MB).
- The preview (`run_wood.bat`) still stands its trees 5 m apart.
- Town and maze the same (six views, 0 pixels).
