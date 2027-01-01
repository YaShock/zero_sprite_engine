# File layout after merging NME

Merging NME (`docs/3D_TRANSITION.md`, "Merging NME") moved its code into this repository mostly as it was. The 3D world renderer is now a second engine beside the first one: `src/world`, its own engine layer `src/world/gpu`, and the code and data it shared with its demos in `src/shared`. This document describes a layout in which the world is part of the engine again, lists what has to change to get there, and the decisions to make first.

**Progress.** Phase 1 (moving the files) is done, with the recommended options of the decisions it depends on (1, 2, 4 and 5). "Now" below is the layout before phase 1.

Phase 2 (the game parts out of the world) is done too: decision 7 as recommended, and of decision 6 debris and the breakable wall stay while the goblins and rotors went to town behind hooks (`src/engine/world/hooks.odin`). Three parts turned out to belong to the world: drawing the fireballs (`flying_fires.odin`; town throws and flies them), `park` and `resume` for several open worlds (`park.odin`), and the rotors' shader (`shaders/raster/rotor.slang`, as every shader is found there). Placing a scene file's goblins, rotors and portals stays in `world/scene`, which reads the file.

Phase 3 (`world/gpu` into the engine) is done, in five commits, and the package is gone: images, buffers, compute and raster programs, their timestamps and the GPU's limits are the engine's (`vk_resources.odin`, `vk_compute.odin`, `vk_raster.odin`, `vk_limits.odin`), without the `^Gpu` argument, and the world imports the engine as `eng`. So are its frames: the picture's copy (`show_picture`), the clock (`eng.time`, `set_fixed_step`, `skip_time`), the passes' times, saving images, and the report, which took over what `usage*.odin` read; `pace.odin` was dropped. Input and text are the engine's as well: controllers and scripted input (`input.odin`; `ZSE_KEYS`), the captured mouse (`window.odin`), and lines of text (`text_grid.odin`). Sound and films came next: `sound.odin` and `film.odin` (not `record.odin`, as the engine's records are something else), and the sound generators stay a package of their own, `src/engine/sound`, since their names (`noise`, `pass`, `Frame`) would mean little among the engine's. The rest went where its users are. The Slang cache is the engine's (`slang_cache.odin`, with the cache's folders in `cache.odin`), and the list of shaders and their rules lies with them (`src/engine/world/shaders/shaders.odin`, a package, as `world/scene` makes programs too). The disk store and packing are `src/engine/world/store`. Opening the engine, the thin frames, what the world needs of a GPU and the report's `disk` row are the world's (`init.odin`, `frame.odin`, `card.odin`, `usage.odin`). `Gpu` and its argument are gone, so terrain and wood import `world` for `init` and the frames.

Phase 4 (the duplicate settings) is done, decision 8 as recommended. The window's size, full screen, monitor and Vsync are the engine's settings for every game (`src/engine/settings.odin`: `ZSE_SIZE`, `ZSE_FULLSCREEN`, `ZSE_MONITOR`, `ZSE_VSYNC`), and so are a screenshot after a number of frames (`ZSE_SHOT_FRAMES`) and the pretended smaller GPU (`ZSE_CARD`). NME's names for them are gone, and so are those Light Room and AlgoGame had (`ROOM_SIZE`, `ALGO_VSYNC`, …). Two turned out not to be duplicates and have names of their own: `ZSE_WORLD_SHOT` (it was `NME_SHOT`) saves the world's picture at its own size and without text (the wood draws 2560×1440 whatever the window), not the screen, and `ZSE_WORLD_PROFILE_SECONDS` (`NME_PROFILE_SECONDS`) measures the scene as it is set up, while `ZSE_PROFILE_SECONDS` lets town play itself. The world's lights are made and moved with the engine's kind of names (`add_point_light`, `add_spot_light`, `move_light`, `set_light`, `remove_light`), in watts as before. Its camera stays the scene file's (a place, a direction and the file's view height), which the world hands to the engine as a `Camera3D` every frame.

Phase 5 (the documents) is done, decision 9 as recommended: NME's documents are in `docs/history/nme/`, and with them the courtyard's development log, which was `assets/scenes/README.md`. `docs/ARCHITECTURE.md` describes the packages as they are and the order they import each other in.

Phase 6 (renaming the remaining `NME_*` settings) is done, and with it the plan. All 126 have the prefix of what reads them, 12 a clearer name besides (`NME_WM` is `ZSE_WORLD_NIGHT_STEP`); `docs/history/nme/README.md` lists them, old and new. `NME_EYE` only changed its prefix: its values (`agx`, `camera`) say what it does, and `world.odin`'s header explains it. The programs' windows and reports are named without NME ("Town", "Pine wood").

## What is wrong now

- **Games import too many layers.** Before the merge, a game imported `eng` (`src/engine`) and `fx` (`src/engine/vfx`) and nothing else. Town now imports `engine`, `engine/vfx`, `world`, `world/gpu`, `world/scene`, `shared/shape` and `vendor:glfw`. Wood imports `world/gpu`, `world/land`, `shared/gen` and `shared/shade`.
- **Two engine layers, one inside the other.** `src/world/gpu` (3,700 lines) wraps the engine's device and duplicates parts of the engine: images, buffers and compute programs, frames, text, input, frame pacing, film recording, sound, memory readings, the card's limits and its own Slang cache. It imports the engine as `zse` and calls itself `eng`, so in the world's code `eng.` means something else than in every other package.
- **`src/shared` mixes code and data.** Generators (`gen`, 6,900 lines), the shading model (`shade`), surfaces (`surface`, Odin, GLSL and JSON side by side), effects (Odin, GLSL and JSON) and a 65-line `shape` package sit next to plain data: tree and undergrowth recipes (`object`), shapeshifter houses and the gyrocopter (`shapeshifter`), look scripts (`looks`) and a sound recipe. "Shared" meant shared between NME's engine and its demos; here everything is.
- **Game code in the engine.** The walker, the gyrocopter, fireballs, portals and town's sound mixing live in `src/world`, though only town uses them.
- **Scenes at the root.** `scenes/` is the only asset folder at the top level; the other data is somewhere under `src/shared`.
- **Two sets of settings.** 144 `NME_*` variables beside the `ZSE_*` ones. Some do the same thing twice: `NME_FIXED_DT` and `ZSE_FIXED_DT`, `NME_SHOT` and `ZSE_SHOT`, `NME_VALIDATE` and `ZSE_VALIDATE`, `NME_PROFILE_SECONDS` and `ZSE_PROFILE_SECONDS`.

## Target layout

```
src/
  engine/                package engine (eng): window, frame, input, text, sound, film
                         recording, profiler, Vulkan, layers, looks' drawing, and the
                         images, buffers and compute programs the world records
    vfx/                 the look language (fx), as now
    sound/               building blocks for sounds from formulas
    surface/             face surfaces: their Odin and GLSL (vfx draws them, the world too)
    world/               package world: open, draw, lights, GI, fog, the eye, the upscaler,
                         far pictures, forest, grass, queries, debris
      scene/             scene files into prototypes and instances, houses, bricks, shape maps
      land/              terrain
      gen/               generators: houses, pines, goblins, maze, masonry, boulders
      shade/             shading model (shade.glsl), sky, exposure
      effect/            fire, smoke, sparks, fog: their Odin and GLSL
      shape/             the shape type
      store/             what takes long to make, kept on the disk
      shaders/           the Slang shaders (lib/, raster/, forest/, terrain/, wood/, shapes/),
                         and the list of them
  demos/                 as now; town also holds the walker, gyrocopter, fireballs, portals
                         and its sounds
  tools/                 as now
assets/
  scenes/                was scenes/ (with its folders: courtyard, house, maze, sky)
  objects/               was src/shared/object (trees, undergrowth, campfire, goblins, portal)
  houses/                was src/shared/shapeshifter (house3, block, gyrocopter)
  surfaces/              the surfaces' JSON, from src/shared/surface
  effects/               the effects' JSON, from src/shared/effect
  sounds/                was src/shared/sound/*.json
  looks/                 was src/shared/looks
```

A game imports `eng` and `fx`, and `world` if it draws the 3D world. Tools that need the world's internals (the surface preview, `world_count`, `world_far`) may import `world/scene` or `world/shade` too.

### The layering rule

Odin makes each folder a package and does not allow import cycles, which fixes the order:

1. Leaves, importing nothing of the engine: `vfx`, `sound`, `surface`, `shape`, `shade`, `effect`. `gen` imports only `shape` and `surface`.
2. `engine` imports `vfx` and `sound`. It reaches `surface` only through `#load` of its GLSL (`vfx/glsl.odin`), as now.
3. `world` and its subpackages import `engine` and the leaves. So the engine can't import the world: the engine's root package can't call `world.draw`, and the world stays a package a program opens, like `vfx` is a library a program builds looks with.
4. Demos and tools import any of them.

Imports stay relative paths (`"../../engine/world"`). Collections would need a `-collection` flag on every `odin run`.

## What moves where

### Code

| Now | Target | Notes |
|---|---|---|
| `src/world/*.odin` | `src/engine/world/` | without the game parts below |
| `src/world/scene`, `land`, `shaders` | `src/engine/world/scene`, `land`, `shaders` | |
| `src/shared/surface/*.odin`, `*.glsl`, `setts.osl` | `src/engine/surface/` | its JSON to `assets/surfaces` |
| `src/shared/shade` | `src/engine/world/shade/` | |
| `src/shared/gen` | `src/engine/world/gen/` | |
| `src/shared/effect/*.odin`, `*.glsl` | `src/engine/world/effect/` | its JSON to `assets/effects` |
| `src/shared/shape` | `src/engine/world/shape/` | or into `gen`, see the decisions |
| `src/shared/sound/*.odin` | `src/engine/sound/` | beside `world/gpu/sound.odin`, `src/engine/sound.odin` |
| `src/world/walker.odin`, `gyro.odin`, `fireball.odin`, `portal.odin`, `sounds.odin` | `src/demos/town/` | nothing in `world.odin` calls them |
| `src/world/goblins.odin`, `rotors.odin`, `debris.odin`, `breakable.odin` | stay in the world, or go to town | `world.draw` calls them: see the decisions |

### `src/world/gpu` into the engine

| File | Lines | Target |
|---|---|---|
| `resources.odin` (images, buffers, compute programs, descriptor sets) | 997 | the engine's compute API, `vk_compute.odin`, public for the world |
| `raster.odin` (raster programs for the shapes' boxes, reversed depth) | 298 | `vk_compute.odin` or `vk_raster.odin` |
| `frame.odin` (`frame_begin`, `frame_end`, timestamps, the picture's blit) | 392 | the engine's `begin_frame` and `end_frame`; the world's timestamps become `gpu_pass` rows only |
| `shaders.odin` (the Slang cache, `SHADER_RULES`, `check_shaders`) | 468 | the cache beside `vk_slang.odin` (`slang_cache.odin`); the rules and the list of sources stay with the world's shaders |
| `gpu.odin` (`init`, `Settings`, `Gpu`) | 240 | `init_context` and `InitOptions`; `Gpu` goes away |
| `card.odin` (limits, `NME_CARD`, `card_lacks`, `device_request`) | 226 | `vk_limits.odin`; what the world asks through `DeviceHooks` stays with it |
| `input.odin` (gamepad, cursor capture, `NME_KEYS`) | 180 | `window.odin` |
| `text.odin` (lines of text as engine texts) | 112 | the engine's `add_text` |
| `record*.odin` (films through ffmpeg) | 321 | `film.odin` in the engine |
| `sound.odin` (miniaudio) | 112 | `sound.odin` in the engine |
| `store.odin` (the disk store of houses and far pictures) | 121 | the world (`world/store`) |
| `pack.odin` (packing structs for the GPU) | 111 | the world (`world/store`) |
| `usage*.odin` (memory and disk readings) | 96 | the profiler (`profiler_posix.odin`, `profiler_windows.odin`) |
| `pace.odin` (late-start Vsync) | 30 | the engine's frame pacing (`vsync`), or dropped |

After this the world's code imports the engine as `eng`, as every other package does.

### Duplicates to merge

- **Screenshots and fixed steps:** `NME_SHOT`, `NME_SHOT_FRAMES`, `NME_FIXED_DT` against `ZSE_SHOT`, `ZSE_FIXED_DT`. `ZSE_SHOT` already gives the world's frame pixel for pixel; `NME_SHOT` counts frames instead of scene time.
- **Profiling:** `NME_PROFILE_SECONDS` (a text report in `profiles/`) and the world's own query pool (`on_timings`, `gpu_ms`) against `ZSE_PROFILE_SECONDS` and the engine's timestamps (`gpu_pass`).
- **Text:** the world's text lines against `add_text`.
- **Lights and the camera:** the world's lights (`light_point`, `light_move`) against `set_lights_3d`, and its camera (`camera_push`) against `Camera3D`. Their units differ (watts against the looks' intensity), so this is about one way of naming them, not one list.
- **Window settings:** `NME_SIZE`, `NME_FULLSCREEN`, `NME_MONITOR`, `NME_VSYNC`, `NME_VALIDATE` against the engine's options and `ZSE_*` variables.

### Data

| Now | Target |
|---|---|
| `scenes/` | `assets/scenes/` |
| `src/shared/object/*.json` | `assets/objects/` |
| `src/shared/shapeshifter/` | `assets/houses/` |
| `src/shared/surface/*.json` | `assets/surfaces/` |
| `src/shared/effect/*.json` | `assets/effects/` |
| `src/shared/sound/*.json` | `assets/sounds/` |
| `src/shared/looks/*.look` | `assets/looks/` |

The editor's presets (`src/tools/editor/presets`) stay with the editor: they are its examples, not assets a game loads.

## What has to change

Moving the files is mechanical; the paths written into code, shaders, data and documents are what takes care.

- **Imports.** `world/gpu` is imported by 6 programs (light_room, terrain, town, wood, the editor, the surface preview), `world` by 4, `world/scene` by 5, `shared/shape` by 5 packages, `shared/gen` by 3, `shared/surface` by 4, `shared/shade` by 4. Inside the world every import of `shared/...` changes too.
- **Paths in Odin code.** 12 files name `src/shared/...`, `src/world/...` or `scenes/...` as strings: `SHADER_SOURCE_DIR` and `SHAPES_STAND_IN` (`world/gpu/shaders.odin`), `LOOKS_FOLDER` (`world/scene/looks.odin`), the surfaces' folder (`world/scene/faces.odin`), `FIREBALL_FILE`, `LAND_LOOK`, `SOUND_FLIT`, the demos' default scenes (`scenes/town.json`, `scenes/hills.json`, …), the editor's folders.
- **`#load` paths.** `vfx/glsl.odin` loads the surfaces' GLSL from `../../shared/surface/`.
- **Shader includes.** 27 Slang files include `../../shared/surface/…` or `../../shared/effect/…` by relative path. The depth of each changes with the move.
- **Paths in data.** 49 JSON files name other files by relative path (`"surface": "../src/shared/surface/setts.json"`, objects, houses, the maze's cliffs).
- **Caches on disk.** The Slang cache is keyed by source and lists the files a shader read, so every shader compiles again once. The world's store of houses and far pictures is keyed by the file, so moved files are baked again once. Nothing needs deleting by hand.
- **Tools and scripts.** `benchmark.py` (its demo list), `.gitignore` (`scenes/sky/`), a comment in `flake.nix` (`src/world/shaders`).
- **Documents.** `CLAUDE.md` (commands, the architecture sections, 25 `NME_*` mentions), `docs/ARCHITECTURE.md` (the packages table, section 6, "Where each step lives") and its diagrams (`5-world-frame.svg` names files), `docs/3D_TRANSITION.md`, the recipes' `about` texts, and the header comments that give `odin run` commands or paths.

## Order of work

Each phase is one commit, or a few, checked as every commit is: `odin check` for every demo and tool (also for Windows), `editor --check`, frames compared pixel by pixel (`ZSE_SHOT` with autoplay and a fixed step for the 2D demos and Light Room, `NME_SHOT` for town's street and maze), and `benchmark.py` for the changelog.

1. **Move the files, change nothing else.** `git mv`, so that `git log --follow` keeps each file's history. Update imports, path strings, `#load` paths, shader includes, JSON paths, tools and documents. Frames must stay identical. This is a large diff with little risk, and it gives the target tree at once.
2. **Take the game parts out of the world.** The walker, gyrocopter, fireballs, portals and sounds move to town as they are. The parts `world.draw` calls (goblins, rotors, debris, the breakable wall) stay, or get a hook, as decided.
3. **Fold `world/gpu` into the engine.** Piece by piece: the compute and raster programs first (everything else uses them), then frames, then input, text, recording and sound, each merged with the engine's own and tested on its own. This is the one phase with real design work; it may be several commits.
4. **Merge the duplicate settings**, and rename the rest as decided.
5. **Documents.** `docs/world/` to `docs/history/nme/` (or wherever decided), `ARCHITECTURE.md` describing the new packages.
6. **Rename the remaining `NME_*` settings**, so that no setting refers to NME (added after phase 4, in place of decision 8's "leave the world's own settings named `NME_*`"). 126 variables are left, none of them a duplicate. Each takes the prefix of what reads it, as `ROOM_*` and `ALGO_*` do:

   | Read by | Variables | New prefix | Examples |
   |---|---|---|---|
   | the world (`src/engine/world`), also when a demo sets or reads it | 72 | `ZSE_WORLD_*` | `NME_GI` → `ZSE_WORLD_GI`, `NME_FOV` → `ZSE_WORLD_FOV`, `NME_UPSCALE` → `ZSE_WORLD_UPSCALE` |
   | town | 29 | `TOWN_*` | `NME_SCENE` → `TOWN_SCENE`, `NME_VIEW` → `TOWN_VIEW`, `NME_WALK` → `TOWN_WALK` |
   | wood | 13 | `WOOD_*` | `NME_W_TREE` → `WOOD_TREE`, `NME_W` → `WOOD_MODE` |
   | terrain | 10 | `TERRAIN_*` | `NME_T_VIEW` → `TERRAIN_VIEW`, `NME_T` → `TERRAIN_MODE` |
   | the surface preview | 2, and `NME_SCENE` and `NME_SURFACE`, which it shares | `PREVIEW_*` | `NME_PANEL` → `PREVIEW_PANEL`, `NME_SCENE` → `PREVIEW_SCENE` |

   The old names stop working, as in phase 4. With them go the window titles ("NME town", "NME pine wood"), which also name the profiler's reports. `NME_SURFACE` means two things, one in the world and one in the preview, which get a name each, and so do other names that are unclear without their history (`NME_WM`, `NME_EYE`). What changes: the code, town's presets and debug shot, `CLAUDE.md`, the headers of the demos, and the recipes in `assets/` whose `about` text gives a command. Documents in `docs/history/nme/` keep the old names, with a table of old and new in its README.

Phases 1, 2 and 6 are mostly mechanical. Phase 3 is larger: `resources.odin` alone is 1,000 lines whose API the whole world uses.

## Decisions to make

Each with the options and a recommendation.

1. **The 3D package's name.**
   - `engine/world` (recommended): the name the code, the documents and the demos already use.
   - `engine/world3d` or `engine/scene3d`: says 3D, but `scene3d.odin` in the engine is already Light Room's scene grid, and the longer name appears on every call.
   - `engine/3d` is not possible: an Odin package name can't start with a digit.

2. **Where data lives.**
   - `assets/` at the root (recommended): one place for everything a game loads; code folders hold only code.
   - Next to the code that reads it (surfaces' JSON beside their GLSL, effects' JSON beside their Odin): each piece of data near its reader, but data scattered through `src/engine`, and `src/engine` then ships game content.
   - `scenes/` stays at the root and only `src/shared`'s data moves: a smaller change, with two asset roots.

3. **Whether `world/gpu` is folded in or kept as a private layer.**
   - Folded into the engine (recommended): one device layer, one set of frames, text, input and settings, and the world's code reads like the rest.
   - Moved to `engine/world/gpu` unchanged: phase 1 only, quick, but the duplication and the `eng`/`zse` naming stay.

4. **Where `surface` goes.** It is drawn by both vfx (`library_surface`) and the world.
   - `engine/surface` (recommended): beside `vfx`, which uses it.
   - `engine/world/surface`: with the other world libraries, but then `vfx` loads files from inside the world.

5. **`shape`.** 65 lines: the `Shape` type that `gen`, `scene`, `world` and some tools use.
   - Its own leaf package `engine/world/shape` (recommended): no change to its users beyond the path.
   - Merged into `gen`: one package fewer, but `scene`, the world and the tools then import `gen` for a type.

6. **Goblins, rotors, debris and the breakable wall.** `world.draw` calls them: goblins' bodies are raster figures, rotors are drawn over the shading, debris is simulated and drawn by the world.
   - Stay in the world as features (recommended for debris and the breakable wall: destruction is general).
   - Move to town behind a hook in `world.draw` (makes sense for goblins and the gyrocopter's rotors, which only town has).

7. **The walker.** A first-person controller that walks on the world's queries.
   - Move to town (recommended for now): only town uses it.
   - Keep in the world as a reusable controller, for the next 3D game.

8. **The `NME_*` settings.** Decided: the duplicates merged in phase 4, without the old names, and the rest renamed in phase 6.
   - Merge only the duplicates into their `ZSE_*` twins, and leave the world's own settings named `NME_*` (recommended): the least churn, and the name still says where a setting came from.
   - Rename all to `ZSE_WORLD_*` or `WORLD_*`: consistent, but 144 variables, town's presets, scripts and every document change.
   - Leave all as they are.

9. **`docs/world/`** (NME's design documents and development log, kept as written).
   - `docs/history/nme/` (recommended): clearly history, beside documents that describe the current code.
   - Fold what still describes current code into `ARCHITECTURE.md` and drop the rest from the tree (it stays in git's history).

10. **The runtime output folders** (`debug/`, `videos/`, `profiles/`, `.shader-cache/`, `scenes/sky/`, screenshots from `ZSE_SHOT`).
    - One ignored `out/` folder (tidy root, one line in `.gitignore`), with `profiles/bench` staying where `benchmark.py` and the changelog expect it, or moving too.
    - Leave them (recommended unless the root bothers you): they are ignored already.

11. **Splitting the engine's own root package** (the Vulkan files `vk_*.odin`, the 2D scene, the profiler) into subfolders. Not recommended: every subpackage is a new import for games, and the engine's API would no longer be one `eng.` namespace. Prefix-named files (`vk_*`) keep it readable.

## What stays as it is

- `src/engine` as one package and its public API (`eng.add_entity`, `eng.run`, …); `src/engine/vfx` and the look language.
- `src/demos/*` each its own `package main`; `src/tools/*`.
- The 2D demos' frames, and the world demos' frames pixel for pixel.
- How shaders are compiled and cached (only their paths change).
