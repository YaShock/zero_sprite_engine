# The world in pieces: design and test plan

> NME's design document, kept as written, with its measurements and history; paths are NME's ([`README.md`](README.md), "Now"). How the world renderer works now: section 6 of [`docs/ARCHITECTURE.md`](../../ARCHITECTURE.md).

Status (2026-12-28): **stages 1 to 3 built, the first four steps of stage 4 (§4.9, §4.10) and stage 5 (§4.11); left: kinds that come and go (stage 4, step 5), and the user's flight (test 6).** E7 step 6 (CONCEPT.md §7.2). It takes in step 3 (only what changed is written) and the first two
to-dos of §7.3 (read the card's limits and memory, and keep to them).

Every number is marked: **(M)** measured on the GTX 1070, 1440p, **(C)** calculated, **(E)** an estimate that a test has to confirm, **(R)** read elsewhere.

## 1. The requirement

- **Memory and time follow what is round the viewer, not the size of the world.** Ten times the villages: the same frame, the same memory, the same start.
- **Never a stop, never a hole.** What isn't ready yet shows in its coarser form.
- **It keeps to the card it runs on**: less memory means the full form nearer to the viewer, not a crash.
- **Small scenes stay as they are**: town and maze the same to the last bit, no slower.

First size: 8 x 8 km to walk in (the ground's own first size), some 10,000 placed objects, up to 100 kinds of them. Not forests: plants are a topic of their own.

## 2. What is in memory today, and what grows

`hills_villages` (112 houses of 2 kinds, 6 km) took 900 to 970 MB of the card in all, the town 1,220, the maze alone 2,080 (M), before stage 1. Since then: 810, 940 and 940 (M, §4.8).

| What | Size | Grows with | Follows the viewer? |
|---|---|---|---|
| **A kind's distance bricks** (a house's shape for the bounced light's and other rays) | before stage 1: House2 and House3 39 MB each, the town's five kinds 388 MB, the maze's rock 525 MB; now the two houses under 1 MB each on a land, the town's five kinds 160 MB, the rock 215 MB (M) | kinds | no |
| A kind's far pictures | 8 MB a piece, the ten-house wall 5 pieces (M) | kinds | no |
| A kind's shapes and planes | 1 to 2 MB (M) | kinds | no |
| **Room for the shapes to draw** (eight lists, each with room for all) | 0.37 MB **a placed house** (C), 340 MB more for 1,000 houses than for 112 (M); since stage 2 by what is near: 7 MB | placed objects | no |
| An object's record and its place in the tree | 160 bytes (M): 10,000 take 1.6 MB | placed objects | no |
| The lamps' shadow maps | small (3 to 5 MB), but 0.75 to 1.3 s to make at the start (M) | lamps | no |
| The walker's grid for bumping into things (processor) | 2 million cells over the whole world, so its cells grew with it; since stage 2 one small grid a kind | kinds | no |
| The sun's lists for rays | 256 cells across the whole world: 18 m each in `hills_villages`, 0.65 m in the hamlet alone (M) | the world's size | no |
| Ground | 98 MB | nothing | **yes** |
| Sun and moon shadow tiles | 20 to 25 MB | nothing | **yes** |
| Bounced light's cells | 23 MB | nothing | **yes** |
| The rest: screen pictures, upscaler, sky | several hundred MB, not taken apart yet | the screen | |

Limits that stop a larger world: 16,384 objects, 128 kinds, 4,096 loose boxes in a file, 4,096 lamps.
And any change to the objects wrote every record again: 0.8 ms of processor time with 4,000 (M); since stage 2 only those that moved.
Starting takes 4.4 s for `hills_villages`, 5.9 s for the town (M).

**What this says:**
1. **Where things stand is nearly free.** 10,000 places fit in 1.6 MB: the whole world's list can stay in memory.
2. **Kinds are heavy**, a house's near 50 MB, nine tenths of that for its near form.
3. The ground, the shadows and the bounced light already work in pieces.

## 3. What others do

| Who | How | Learned |
|---|---|---|
| Unreal, World Partition (R) | the world cut into square cells, loaded by distance (their city sample: cells of 256 m, within 768 m); merged stand-in models beyond, in cells and ranges that double from layer to layer | cells hold **everything** in them, models included, so cells are the unit. The stand-ins are made in advance |
| Spider-Man, 2018 (R) | about 800 tiles of 128 m; loaded ahead, dropped behind; one new tile a second at full swing | the speed of travel sets how early to load |
| Horizon Zero Dawn (R) | plants placed by rules round the player, on the card, about 0.25 ms; only density maps are loaded, 4 MB a km² | what a rule can make needs no loading. It has to come out the same each time |
| Vulkan (R) | an extension tells how much memory the program may use now; meant to be asked again while running | ask the card, don't assume |

**Where NME differs.** Their worlds are heavy where things stand (each cell its own models), so they cut the *map*. Ours is light there and heavy in
kinds, which come back all over the map. So **we cut by kind and by form, not by map square**: simpler, and nothing is loaded twice.

## 4. The design

### 4.1 In one line

The whole world's list of places stays in memory; the card holds only what is big enough to see, and each kind only in the form its nearest copy needs.

### 4.2 Three forms of a kind

| Form | Needed | Takes | |
|---|---|---|---|
| **Speck**: the pictures' coarsest level | always, for every kind of the world | 0.1 MB (C) | always there: nothing can be missing |
| **Picture**: the finer levels | from where the speck gets too coarse | up to 8 MB a piece, a quarter for each level less | the level its nearest copy needs |
| **Full**: shapes, planes, bricks | nearer than about 150 m, where the picture hands over today | 40 MB a house before stage 1 (M); on a land now 2 to 3 MB (C) | loaded from about 250 m on |

- 100 kinds of houses as specks: 10 MB (C). In full only those round the viewer.
- If the full form isn't there in time, the house stays a picture a little longer: softer, not missing. If memory runs short, the hand-over moves nearer.
- What leaves is kept until its room is needed: going back costs nothing.
- A kind too small for pictures (a crate) has only its full form, which is tiny.

### 4.3 Which objects the card knows

- A rough grid over the world's list (cells of 128 m, in memory only, nothing in the files) finds what is round the viewer.
- **An object is on the card while it is larger than a pixel**: a house up to about 10 km, a crate up to 700 m (C). That is the pillar again: cost follows size on screen.
- It gets a number and keeps it as long as it is there: the bounced light and the upscaler know it by that number. Those near by get the first 512, which are read faster on this card.
- Only the records that changed are written (E7 step 3).

### 4.4 Room by what is near

- The lists of shapes to draw: room for the full ones only, from a fixed budget.
- The walker's grid and the sun's lists: over the surroundings, not the world; so their cells stay small and quick everywhere.
- A lamp's shadow map: made when the viewer comes near enough to see its light, in the background.
- The file's loose boxes: a cell's boxes take places in the 4,096 as they come near and give them back.

**Built 2026-12-27 (stage 2).** The test world: `hills_villages` with 888 more houses behind the viewer, 1,000 of 2 kinds in all, the same view.

| (M) | 112 houses | 1,000 houses, before | 1,000 houses, now |
|---|---|---|---|
| The card's memory | 718 MB before, 684 now | 1,058 MB | 699 MB |
| Frame on the card | 5.51 ms | 5.50 to 5.66 ms | 5.53 ms |
| Processor, a frame, all still | 0.30 ms | 0.40 ms | 0.33 ms |
| Processor, a frame, 24 boxes moving | 0.40 ms before, 0.34 now | 0.63 ms | 0.38 ms |
| The first question of what walks, flies or falls | | 2,010 ms | 0.3 ms |

- **Room for the shapes to draw** (`room.odin`): as many as can stand near enough to one viewer to be drawn from their shapes, counted from where the houses stand and how far off their pictures take over. If more come, the nearest are drawn and there is more room the next frame.
- **Only what changed is written**: the records that moved, the boxes over them in the tree, their motions for the upscaler. The sun's lists are made only when something will read them.
- **Far houses out of view** have no row among the pictures.
- **What walks, flies or falls asks** a tree of the objects, then one small grid a kind, shared by all its copies (`query.odin`), instead of a grid over the world with 32 m cells.
- Checked: the six fixed views, the villages, the moving boxes and a moment in flight the same to the last bit; 120,000 distances and 15,000 rays asked the old and the new way: 5 distances differ, inside solids. The breaking wall's pieces fall a little differently.

**Not built, because measuring showed no need yet:** objects coming and going on the card by their size on screen (4.3). 888 more objects cost 0.02 ms and 0.3 MB, so all 16,384 can simply stay. It is needed only for worlds of more objects than that.
**Moved to stage 4,** where the loader is: lamps' shadow maps made as one comes near, the loose boxes' 4,096 places given back, the sun's lists over the surroundings (they matter only for mist over a large world).
**Seen on the way:** the sun's shadow tiles take 1 to 2 s at the start with 1,000 houses (0.13 with 112), and two frames of a 22 s flight take 16 and 21 ms, before this stage as after it: both for stage 4.

### 4.5 One loader, one budget

- **In the background**: reading, making pictures, making tiles. The frame only takes what is finished: at most 2 MB and 0.3 ms of the card's time a frame (E).
- **Bricks** are made on the card, in slices over many frames: a house's take about 40 ms in one go today (M).
- **Order**: by how large on screen it is or will be within the next seconds, in the direction of travel.
- **How early**: from 250 to 150 m there are 0.8 s at 120 m/s and 17 s at a run (C).
- **Budget**: at the start the card is asked for its limits and its free memory; the pools get their sizes from that. A clear message if something needed is missing.

### 4.6 Files

- **Scene files stay as they are**, readable and reloaded when saved. The list of 10,000 places is a file of about 3 MB, read in well under a second (E).
- **New: a store of finished kinds on disk**: pictures took about 0.15 s a piece and were made at every start (M). Kept by the content of what they are made from, so a changed house makes
  its own again, and deleting the store does no harm. This also brings the faster start noted earlier.

**Built 2026-12-27 (stage 3).** `src/engine/store.odin` keeps anything under the hash of what it was made from; `src/world/picture_store.odin` keeps each object's pictures in it (`data/store`, 8 MB a house, 42 MB the ten-house wall).

| (M) | Pictures made | Pictures from the store | Start until everything is ready |
|---|---|---|---|
| Town | 1.24 to 1.34 s | 0.07 s | 4.9 -> 3.7 s |
| 112 houses over 6 km | 0.31 to 0.33 s | 0.03 s | 2.3 -> 2.1 s |

- **Made again by itself** when an object's shapes or materials, the surfaces' programs or the code that makes pictures change. The key takes in the code's own hash, so nobody has to remember a version number.
- **Checked**: the six fixed views the same to the last bit, made or kept; a changed colour, a damaged file, a store too full and no store at all each do what they should.
- **It never grows past 512 MB**: what was used longest ago goes first (`NME_STORE=<MB>`, or `off`).
- **Under 3 s (section 6) is not reached in the town**: what is left there is mostly the lamps' shadow maps (1.3 s, three of them 0.4 s each) and the bricks (0.9 s). The first could be kept in the same store.

**RAM and disk are in every timing report now** (`src/engine/usage.odin`; the user: they may be wanted later to take work off the card). The first look found 730 MB of RAM the houses' making had never given back:

| (M) | RAM before | RAM now | At most, while starting | The card |
|---|---|---|---|---|
| Town | 1,066 to 1,149 MB | 374 MB | 512 MB | 811 MB |
| 112 houses over 6 km | 996 to 1,022 MB | 473 MB | 758 MB | 684 MB |
| Maze | 288 to 309 MB | 312 MB | 319 MB | 841 MB |

On the disk about 215 MB: program and shaders 8, data 21, and 186 it made itself and can make again (two sky tables of 48 MB, one for each clearness of the air; the store about 90). It had been 407: four tables were left from tuning the moon, a new one for every value tried, never trimmed.

### 4.7 What has changed stays changed

What the player moved or broke, and changes to the ground, are kept as a short list beside the world's and applied when that place comes near again. The same list is a saved game, later.

### 4.8 Less to load (stage 1, built 2026-12-27)

What was found: a brick held two things, and rays read only one of them.
- **Its distances** (729 numbers) were read by the darkening in corners alone, in the simpler set. They are now made only there (`Distances`, bricks.odin): none on a land, all of them for soft shadows and `NME_EXACT=off`.
- **Its list of shapes** held whole copies, 112 bytes each, in a buffer with room for 4 a brick (32 with coarse cells: 990 MB reserved in the maze). It now holds the shapes' numbers, behind the cells, counted first and given just the room they take.

So fog's rays, the glass and lights without a map keep their fine set: it costs 10 MB in the whole town. Nothing had to look different.

| The card's memory, less what other programs use (M) | Before | After |
|---|---|---|
| Town | 1,190 to 1,220 MB | 910 to 940 MB |
| Maze | 2,080 MB | 940 MB |
| 112 houses over 6 km | 900 MB | 810 MB |
| The game at 720p, maze and town both open | 2,160 MB | 770 MB |

Test 1 passed: the six fixed views the same to the last bit; so are soft shadows and the courtyard's breaking wall. Time the same (town 4.74 -> 4.72 ms, by day 5.76 -> 5.75, maze 7.02 -> 6.90).

What it had asked before it was built:

Nine tenths of a kind are its bricks at 4 cm. They date from when all shadows were rays. Now the sun, the moon and the lamps have their own maps, and the bounced light
uses a second, simpler set (91 shapes of House2's 2,508). Left on the fine set: fog's rays, lights without a map, and the old way of shadows as a fallback.
If those can use the simpler set too, a house may take a few MB instead of 40, and the town 300 MB less (E). (Not needed in the end.)

### 4.9 Twenty kinds, a short start, no long frames (stage 4, steps 1 to 3, built 2026-12-27)

The test world: 1,000 houses over 8 km, 20 kinds of them (House2 and House3 varied by their own settings, ten each).

| (M) | Before | Now |
|---|---|---|
| Start with everything in the store, 1,000 houses of 20 kinds | 10.2 s with 10 kinds | 2.7 s |
| The very first start there, everything still to be made | not measured | 18.7 s, before the last two changes below |
| Start, the town | 3.7 s | 2.15 s (first time 3.0) |
| RAM, that world | 4,181 MB with 10 kinds, at most 6,241 | about 710 MB, at most 850 |
| The card, that world | 777 MB with 10 kinds | about 860 MB |
| Longest frame in a 22 s flight over it | 24.6 and 20.0 ms | 7.3 ms (median 5.2) |

- **Finished houses are kept on the disk** (`src/scene/houses.odin`, `src/engine/pack.odin`): laying a house's stones, bricks and tiles took 0.2 to 1.5 s and hundreds of MB; read back it takes about 10 ms. 1 to 2 MB a house, 8.5 MB the ten-house wall. The key takes in the house's file, its variant and all of `shared/gen` and `shared/shape`, so any change there lays the houses anew.
- **The lamps' maps are made on many processor cores**: town 1.3 -> 0.14 s, maze 0.8 -> 0.09 s. Not in the background, as planned: they are now too short to be worth it.
- **Far shadows cost what they show**: from some 400 m on, a house casts by the shapes that stand out from it (House2: 305 of 2,508), not by what lies flat on it. All tiles at the start: 1.0 -> 0.13 s. Against exact rays the shadows are as right as before (400 m: 2,212 wrong pixels against 2,219; 700 m: 932 against 957). A first try with the bounced light's 91 shapes lost real shadows on the roofs, and was dropped.
- **The two long frames are gone** since the change above and one more: the background work gives back its own memory, which the frame did before. Most likely that was the cause; the two were not measured apart.
- **Checked**: five of the six fixed views the same to the last bit, the sixth (400 m) differs in 102 pixels by the far shadows; a breaking wall the same, moving boxes but for two pixels by one step.
- **For later** (the user, 2026-12-27: "a fine line"): whether objects should be made from recipes at the start at all, or how much of it, looked at again as a question of cost. Not now.
- **Still true**: every kind is there from the start (step 5).

### 4.10 Each house its own materials (stage 4, step 4, built 2026-12-28)

- **Before**, a material's name was one material for the whole scene: two houses with a "Plaster" each got the look of the one read last. **Now** a house's looks go over the scene file's material, never over another house's (`material_own`, `src/scene/faces.odin`). The same look twice is kept once; a different one of the same name becomes `Plaster@2`, `Plaster@3` ... A house's furnished room the same.
- **A scene holds 4,096 materials, 256 before.** The number a pixel carries had 8 bits; the rest of it now sits in the unused upper half of the object's number (`seen_pack`, `lib/scene.slang` and `src/scene/gpu.odin`), so nothing more is stored or read.
- **A closer limit nobody had met**: the materials' settings had room for 1,024 rows, enough for some 90 of the houses' materials. Now as many as the scene has, up to 32,768.
- **Checked**: the six fixed views the same to the last bit; 90 House2s in 16 paints (about 370 materials) each in its own, near, far as pictures, and in the bounced light. 1,000 houses 5.43 ms (5.46 before), the same memory (M).

### 4.11 Fit the card (stage 5, built 2026-12-28)

- **The card is asked before it is used** (`src/engine/card.odin`): Vulkan 1.3, the features the programs use, a 64 KB uniform block, and with every image, table and program whether the card takes it. If not, the program ends with one line in plain words: what is missing and what the card has.
- **Less is asked than before.** 64-bit numbers, addresses of buffers, and 16-bit arithmetic are no longer needed. The last had been a hidden fault: 20 programs asked for it, a GTX 1070 has not got it, and its driver let it pass; another maker's might not have (`lib/halves.slang`).
- **The 64 KB block stays a must.** Vulkan guarantees 16, but I know of no desktop card with Vulkan 1.3 that has less than 64 (from general knowledge, not checked against a list of cards). A phone may: a port of its own.
- **Free memory** is what the driver says is free, a tenth left to others (`card_left`); where it says nothing, four fifths of all there is.
- **What gives way, in this order, only when it would not fit**: the distances for the bounced light's dark corners get coarser voxels; the far pictures lose their finest level, then the next; the shadow tiles' pool gets less to spare. What is near, and every shadow, stays exact. If it is still too much, a line says so.
- **Test 5** (M, 1440p at 85%; `NME_CARD="memory=1000"` pretends a smaller card):

| Held to | 1,000 houses of 20 kinds | Maze by day |
|---|---|---|
| all of it | 861 MB, 5.42 ms | 841 MB, 7.05 ms (median) |
| 1,000 MB | nothing given up | nothing to give up (C) |
| 900 / 850 MB | (850) far houses a little softer | (900) voxels of 5 cm: no difference beyond that between two runs |
| 700 MB | 713 MB: 13 too many, and it says so; far houses clearly smeared | voxels of 12 cm: the same, no visible difference |

- **Not nearer pictures**, as test 5 had it: that would save hardly any memory as long as all kinds are there from the start. It comes with stage 4, step 5.
- **The largest part is the window's own**: about 135 bytes a pixel, 500 MB at 1440p (at 4K some 1,100, C). It is made for the whole window though only 85% of it is drawn.
- **Seen on the way**: voxels of 6.2 cm for 4 take 146 MB less in the maze, at the same time a frame. Not made the default: to be looked at first.
- **Checked**: six fixed views the same to the last bit, the same time a frame. Run on the GTX 1070 only: the real test is a card of another maker (CONCEPT.md §7.3, 4).

## 5. What this is not

- No map squares on disk, no editor. Both can come when a world needs them.
- No forests: thousands of plants need rules, not a list.
- No worlds beyond ±4 km: numbers get too coarse for contact shadows there. The known way (the world moved under the viewer) is left for when it is needed.
- Different worlds (portal) stay as they are; later the one not shown can give its memory back.

## 6. Targets (GTX 1070, 1440p at 85%)

| | Today | Target |
|---|---|---|
| Frame, same view, 112 houses or 1,000 | grows | within 0.1 ms |
| The card's memory, 1,000 houses of 20 kinds over 8 km | about 2.2 GB before stage 1; 1,000 houses of 2 kinds 0.7 GB now, of 20 kinds 0.86 (M) | under 1.2 GB (E) |
| Longest frame in flight at 120 m/s over villages of ever new kinds | everything is there from the start; the longest 7.3 ms, median 5.2 (M) | no frame 2 ms over its neighbours |
| Start, second time | 4.4 to 5.9 s; now the town 2.15, 1,000 houses of 20 kinds 2.7 (M) | under 3 s (E) |
| Town and maze | | same pictures, same time |

## 7. Test plan

One world for all: `hills_villages` grown to 1,000 houses of 20 kinds (House2 and House3 varied by their own settings). Only the tests a stage names.

| # | Test | Passes when |
|---|---|---|
| 1 | Town and maze, six fixed views | the same to the last bit, same time |
| 2 | The same view in the world of 112 and of 1,000 houses | the targets for frame and memory |
| 3 | A flight over new villages at 120 m/s, each frame timed | no long frame; what comes late is softer, never missing |
| 4 | The flight's end against a fresh start there | the same picture |
| 5, passed | The card's memory held to 1 GB by hand, and less | runs; what gives way is the far pictures' sharpness (4.11) |
| 6 | The user flies it | no pop that disturbs |

## 8. Stages, each with a gate

| Stage | What | Goes on when |
|---|---|---|
| 1, done | **Less to load** (4.8): what still needs the fine bricks, and drop them where nothing does | test 1; a smaller town by the numbers |
| 2, done | **Only what changed is written; room by what is near** (4.4) | tests 1 and 2 |
| 3, done | **The store on disk**: pictures kept between starts | a faster start; a changed house is made again |
| 4, steps 1 to 4 done (4.9, 4.10) | **Kinds come and go** (4.2, 4.5): specks always, pictures and full forms by distance, the loader | tests 3 and 4 |
| 5, done (4.11) | **Fit the card** (4.5): limits and memory read, the pools from them | test 5, then 6 |

Stages 1 to 3 are each of use by themselves, whatever comes after.

## 9. Risks

| Risk | Answer |
|---|---|
| The simpler bricks change fog or a lamp's shadow visibly | keep the fine set for those kinds only, or coarser cells; seen before anything is dropped |
| Numbers given again confuse the bounced light or the upscaler (light or ghosts of the object before) | a number rests until both have forgotten it |
| Every village of new kinds, fast flight | the picture stays longer; the budget holds the frame, not the loader |
| Making 40 MB of bricks in slices takes too long | stage 1 shrank them: lists alone on a land |
| Memory in small gaps as kinds come and go | bricks are handed out one by one, so any gap fits; the rest is small |
| A slow disk | the store only saves time: without it everything is made as today |

## 10. Sources

- Unreal Engine, World Partition: https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-in-unreal-engine and
  its stand-ins: https://dev.epicgames.com/documentation/en-us/unreal-engine/world-partition-hierarchical-level-of-detail-in-unreal-engine
- Spider-Man's tiles: https://blog.playstation.com/2018/09/06/insomniac-interview-the-tech-behind-marvels-spider-man
- Horizon Zero Dawn, placement by rules (GDC 2017): https://www.guerrilla-games.com/media/News/Files/GDC2017_VanMuijden_GPUBasedProceduralPlacementInHorizonZeroDawn.pdf
- Vulkan, memory budget: https://docs.vulkan.org/refpages/latest/refpages/source/VK_EXT_memory_budget.html

Read as search summaries, not in full.
