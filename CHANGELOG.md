# Changelog

Each entry records a commit with the engine's own profiler results, so performance changes are visible commit by commit.

**How the numbers are measured.** `python3 src/tools/benchmark.py run <label>` runs every demo for 20 s with `ZSE_PROFILE_SECONDS=20` on a virtual X display (see "Run headlessly" in `CLAUDE.md`), and `benchmark.py summary <labels> --against <labels>` turns the reports into the tables below (entries before the profiler's JSON reports used `src/tools/benchmark.sh`). To compare two versions, run them alternately, twice each, in one session (the previous commit from a `git worktree`, with `--root`): the laptop heats up over a session, and runs taken minutes apart differ more than most changes do. Tables show the average of both runs and the worst frame of either, and hitches in both runs together. Since the Vulkan backend entry, every game plays itself under `ZSE_PROFILE_SECONDS` (autoplay, fixed seed): Breakout plays, Galcon runs a 3-bot game, tower defense builds towers and calls waves. In earlier entries Breakout and Galcon got no input, so they measured the serve scene and the title screen, and the tower defense run included only its first wave (at 12 s); `ZSE_AUTOPLAY=off` measures that way again, for comparisons with those commits.

- GPU time per frame, startup time and shader compiles are representative, though GPU time drifts with the GPU's clock speed (by up to 2× within one session so far), so only compare entries measured side by side.
- FPS and CPU usage are not representative: presenting through the virtual display copies every frame back to system memory, which caps Breakout (set to 120 FPS) at about 75 FPS and keeps a CPU core busy. They are still comparable between versions measured the same way.
- Startup and compile times also depend on the graphics driver's own shader cache.

Hardware for all entries so far: NVIDIA GeForce RTX 3070 Laptop GPU.

## Name the settings after what reads them

Phase 6 of `docs/LAYOUT.md`, the last.

- **No setting is called `NME_*` any more**, and the old names do nothing. The 126 that were left have the prefix of what reads them: `ZSE_WORLD_*` (the 3D world, in any program: `ZSE_WORLD_GI`, `ZSE_WORLD_FOV`), `TOWN_*` (`TOWN_SCENE`, `TOWN_VIEW`), `WOOD_*` (`WOOD_TREE`; `NME_W` is `WOOD_MODE`), `TERRAIN_*` (`NME_T` is `TERRAIN_MODE`) and `PREVIEW_*` (the surface preview).
- **Clearer names** for those that needed their history to be understood, such as `ZSE_WORLD_NIGHT_STEP` (`NME_WM`), `ZSE_WORLD_GROUND_SURFACE` (`NME_SURFACE` in the world; in the preview it is `PREVIEW_SURFACE`) and `ZSE_WORLD_OBJECTS` (`NME_WORLD`). `docs/history/nme/README.md` lists all, old and new.
- **Windows and profiler reports** are named without NME: "Town", "Pine wood", "Terrain walk", "Surface preview".
- Touched `.odin` files are formatted.
- Checked: with the names put back, the code is the old code but for the titles. Of 17 frames of the demos and presets, 10 are identical to the old build's; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) differ as much between two runs of the old build. Five scripted plays take the same way, and four end in the same picture (the gyrocopter's varies in either build). The validation layers report as many messages as before, and town's debug shot writes a command that draws it again. Every demo and tool type-checks for Linux and Windows.
- Performance: no change. The GPU's clock moves between runs of either build, which makes up the differences in GPU time below, in both directions. Breakout and Tower defense, higher in the table, were run again, four times with each build and the clock recorded: 0.76 million GPU cycles a frame old and 0.74 new, 0.17 and 0.18.

Measured alternately with d6ac384 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 89.1 | 10.97 / 16.21 / 24.46 | 4 | 0.72 | 95% | 40 | 0 (36 from manifest in 7–19 ms) |
| Tower defense | 57.7 | 16.71 / 26.36 / 65.67 | 13 | 0.25 | 84% | 56 | 0 (42 from manifest in 10–19 ms) |
| Galcon | 58.4 | 16.71 / 23.19 / 32.55 | 0 | 0.78 | 89% | 35 | 0 (29 from manifest in 4–12 ms) |
| AlgoGame | 53.1 | 18.28 / 29.97 / 48.29 | 11 | 1.44 | 96% | 74 | 0 (24 from manifest in 4–9 ms) |
| Light Room | 38.6 | 25.51 / 35.78 / 52.42 | 0 | 2.32 | 97% | 262 | 0 (37 from manifest in 45–47 ms) |
| Town | 56.2 | 17.30 / 31.08 / 48.50 | 15 | 1.40 | 152% | 6160 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.38 ms, `brick_look` 0.27 ms; Tower defense: `terrain_look` 0.05 ms, `tree_look` 0.05 ms; Galcon: `space_look` 0.56 ms, `planet_look` 0.19 ms; AlgoGame: `unless_hidden` 0.31 ms, `light_splats_look` 0.29 ms, `jelly_look` 0.26 ms; Light Room: `surface_buffer_look` 0.50 ms, `room_look` 0.46 ms, `object_gbuffer_look` 0.31 ms; Town: `land` 0.38 ms, `scene_shade_land` 0.20 ms.

Stress test, the average of two runs (p6-old-1, p6-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 14.1 | 22.1 (24.2) | 29.1 (43.3) |
| 2. animated | 800 | 11.7 | 24.8 (26.7) | 34.3 (46.9) |
| 3. movers and lights | 1,160 | 6.7 | 25.4 (25.5) | 33.0 (32.3) |
| 4. spawn churn | 1,160 | 0 | 27.2 (26.9) | 35.9 (33.6) |
| 5. double load | 1,860 | 19.7 | 28.0 (28.7) | 32.7 (35.4) |

Over the whole run: draw calls per frame 610 → 607 on Vulkan; GPU 1.73 → 1.88 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 79.5 → 89.1 (+12%) | 0.58 → 0.72 (+24%) | 0.132 → 0.113 (-14%) | 0.171 → 0.150 (-12%) | 11.97 → 10.70 (-11%) | 45 → 40 (-11%) |
| Tower defense | 58.6 → 57.7 (-2%) | 0.20 → 0.25 (+26%) | 0.054 → 0.052 (-5%) | 0.220 → 0.237 (+8%) | 14.88 → 14.67 (-1%) | 59 → 56 (-5%) |
| Galcon | 57.8 → 58.4 (+1%) | 0.71 → 0.78 (+10%) | 0.145 → 0.125 (-14%) | 0.289 → 0.300 (+4%) | 15.57 → 15.28 (-2%) | 37 → 35 (-5%) |
| Stress test | 37.6 → 39.2 (+4%) | 1.73 → 1.88 (+9%) | 0.329 → 0.306 (-7%) | 1.698 → 1.635 (-4%) | 24.22 → 23.31 (-4%) | 87 → 82 (-6%) |
| AlgoGame | 51.6 → 53.1 (+3%) | 1.50 → 1.44 (-4%) | 1.949 → 1.904 (-2%) | 0.701 → 0.683 (-2%) | 16.45 → 15.91 (-3%) | 72 → 74 (+4%) |
| Light Room | 39.5 → 38.6 (-2%) | 2.81 → 2.32 (-17%) | 0.653 → 0.657 (+1%) | 0.540 → 0.543 | 23.92 → 24.50 (+2%) | 252 → 262 (+4%) |
| Town | 55.5 → 56.2 (+1%) | 2.20 → 1.40 (-36%) | 0.830 → 0.834 | 0.150 → 0.144 (-4%) | 16.82 → 16.46 (-2%) | 5914 → 6160 (+4%) |

## d6ac384 — Move NME's documents into the history

Phase 5 of `docs/LAYOUT.md`, documents only.

- **NME's documents are history** (`docs/history/nme/`, they were `docs/world/`): its designs and development log, kept as written. The courtyard's development log, which lay among the scene files as `assets/scenes/README.md`, is with them as `COURTYARD.md`.
- **`docs/ARCHITECTURE.md`** lists the world's packages and what may import what, and no longer names files that are gone. Every file and procedure it cites was checked against the code.
- **The plan has a phase 6:** the 126 settings still named `NME_*` get names after what reads them (`ZSE_WORLD_*`, `TOWN_*`, `WOOD_*`, `TERRAIN_*`, `PREVIEW_*`).
- Performance: not measured, since only documents changed.

## 8944e3c — Merge the duplicate settings into the engine's

Phase 4 of `docs/LAYOUT.md`.

- **The window's settings are the engine's** (`settings.odin`), for every game: `ZSE_SIZE`, `ZSE_FULLSCREEN`, `ZSE_MONITOR` and `ZSE_VSYNC` replace what the game asks for, and `InitOptions.fullscreen` starts a game filling a monitor. `ZSE_SHOT_FRAMES` takes the screenshot after a number of frames instead of at a time.
- **Old names are gone:** `NME_SIZE`, `NME_FULLSCREEN`, `NME_MONITOR`, `NME_VSYNC`, `NME_VALIDATE`, `NME_FIXED_DT`, `NME_PROFILE_WARMUP`, `NME_KEYS`, `NME_SOUND`, `NME_FFMPEG`, `NME_SHADER_LOG` and `NME_CARD` no longer do anything, nor do `ROOM_` and `ALGO_` with `SIZE`, `FULLSCREEN` and `VSYNC`, and `ROOM_MONITOR`: use the same name with `ZSE_`.
- **Renamed**, as they do something else than `ZSE_SHOT` and `ZSE_PROFILE_SECONDS`: `NME_SHOT` is `ZSE_WORLD_SHOT` (with `_FRAMES`, `_COUNT`, `_EVERY`, and `ZSE_WORLD_SHOTS`) and saves the world's picture at its own size and without text, not the screen; `NME_PROFILE_SECONDS` is `ZSE_WORLD_PROFILE_SECONDS` and measures town as it is set up instead of playing by itself.
- The world's lights have the engine's kind of names: `add_point_light`, `add_spot_light`, `move_light`, `set_light`, `remove_light`.
- Touched `.odin` files are formatted.
- Checked against the old build: of 17 frames of the demos and presets, 10 are identical; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) vary between runs of either build. Two scripted plays are identical, pictures and positions. The validation layers report as many messages as before. Breakout, AlgoGame, Light Room (both renderers), town and the wood were started with the window's settings, in a window and full screen, and the old names were seen to do nothing. Every demo and tool type-checks for Linux and Windows; running on Windows, and several monitors, are untested.
- Performance: no change. The GPU's clock moves between runs of either build, which makes up the differences in GPU time below. Breakout, Tower defense and AlgoGame, higher in the tables, were run again, four times with each build: 0.96 ms old and 0.93 new, 0.33 and 0.34, 1.93 and 1.95. The old names were removed afterwards, which only changes what is read at startup, so that wasn't measured again.

Measured alternately with 5225b00 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 79.8 | 12.43 / 17.72 / 28.60 | 3 | 1.33 | 96% | 29 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.7 | 16.71 / 19.34 / 32.57 | 0 | 0.53 | 87% | 44 | 0 (42 from manifest in 8 ms) |
| Galcon | 59.7 | 16.70 / 18.90 / 36.31 | 1 | 1.04 | 89% | 32 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 53.2 | 18.59 / 24.72 / 44.93 | 2 | 2.41 | 96% | 58 | 0–1 (23–24 from manifest in 4 ms) |
| Light Room | 39.7 | 24.75 / 34.53 / 42.73 | 0 | 4.24 | 98% | 201 | 0 (37 from manifest in 18–20 ms) |
| Town | 56.0 | 17.19 / 29.60 / 38.63 | 7 | 3.45 | 144% | 5443 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.68 ms, `brick_look` 0.51 ms; Tower defense: `terrain_look` 0.13 ms, `enemy_look` 0.11 ms; Galcon: `space_look` 0.74 ms, `planet_look` 0.25 ms; AlgoGame: `unless_hidden` 0.48 ms, `jelly_look` 0.45 ms, `light_splats_look` 0.44 ms; Light Room: `surface_buffer_look` 0.95 ms, `room_look` 0.61 ms, `object_gbuffer_look` 0.54 ms; Town: `land` 0.94 ms, `scene_shade_land` 0.56 ms, `upscale_blend` 0.32 ms.

Stress test, the average of two runs (set-old-1, set-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 11.9 | 20.7 (22.0) | 26.7 (30.9) |
| 2. animated | 800 | 10.9 | 25.5 (25.0) | 29.9 (32.2) |
| 3. movers and lights | 1,160 | 7.5 | 26.7 (26.6) | 31.1 (32.1) |
| 4. spawn churn | 1,160 | 0 | 27.2 (27.3) | 33.6 (33.5) |
| 5. double load | 1,860 | 18.3 | 28.8 (28.5) | 34.6 (34.9) |

Over the whole run: draw calls per frame 604 → 602 on Vulkan; GPU 2.65 → 2.51 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 80.3 → 79.8 (-1%) | 1.06 → 1.33 (+25%) | 0.118 → 0.110 (-7%) | 0.208 → 0.219 (+5%) | 11.85 → 11.93 (+1%) | 35 → 29 (-15%) |
| Tower defense | 58.6 → 59.7 (+2%) | 0.41 → 0.53 (+31%) | 0.051 → 0.048 (-6%) | 0.287 → 0.293 (+2%) | 14.53 → 14.64 (+1%) | 47 → 44 (-5%) |
| Galcon | 59.0 → 59.7 (+1%) | 1.11 → 1.04 (-6%) | 0.133 → 0.123 (-8%) | 0.361 → 0.362 | 14.85 → 14.79 | 30 → 32 (+5%) |
| Stress test | 38.5 → 38.8 (+1%) | 2.65 → 2.51 (-5%) | 0.322 → 0.314 (-2%) | 1.765 → 1.746 (-1%) | 23.58 → 23.36 (-1%) | 72 → 66 (-9%) |
| AlgoGame | 52.5 → 53.2 (+1%) | 2.14 → 2.41 (+12%) | 1.846 → 1.848 | 0.789 → 0.866 (+10%) | 16.07 → 15.78 (-2%) | 60 → 58 (-4%) |
| Light Room | 38.8 → 39.7 (+2%) | 4.64 → 4.24 (-9%) | 0.644 → 0.651 (+1%) | 0.614 → 0.570 (-7%) | 24.23 → 23.71 (-2%) | 203 → 201 (-1%) |
| Town | 53.5 → 56.0 (+5%) | 4.26 → 3.45 (-19%) | 0.814 → 0.801 (-2%) | 0.148 → 0.144 (-2%) | 17.45 → 16.56 (-5%) | 5481 → 5443 (-1%) |

## 5225b00 — Dissolve the world's own engine layer

The fifth and last part of phase 3 of `docs/LAYOUT.md`: the package `src/engine/world/gpu` is gone.

- **The Slang cache is the engine's** (`slang_cache.odin`, with the cache's folders in `cache.odin`): which shaders there are and how each is compiled stays beside them (`src/engine/world/shaders/shaders.odin`, the package `shaders`). `ZSE_SHADER_LOG=on` times the compiling (`NME_SHADER_LOG` is another name for it).
- **The rest went where it is used.** `world.init`, `shutdown`, `frame_begin` and `frame_end`, and what the world needs of a GPU, are the package `world`'s (`init.odin`, `frame.odin`, `card.odin`); the store on the disk is the package `store`. `eng.fill_monitor` can wait for the window's new size. The `Gpu` struct and the argument some 55 procedures passed along are gone, and only the engine imports GLFW.
- **Fixed:** 21 shader variants that only define something and include another source were missing from the list of shaders, so a first start compiled those it needed one by one, and `editor --check` left them out. The first start of `hills forest` went from 30.2 s to 26.4 s, and the check compiles 199 world shaders instead of 178.
- Stored houses are made once more at the next start (1.7 s in town), as the code they are keyed by moved. Compiled shaders stay valid.
- Touched `.odin` files are formatted.
- Checked against the old build: compiled from empty caches, all shaders are identical byte for byte. Of 17 frames of the demos and presets, 10 are identical; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) vary between runs of either build. Eight scripted plays have identical positions, and seven of them identical last pictures (the eighth, `gyro`, varies between runs). The validation layers report as many messages as before, and a broken shader and a GPU below the limits are reported as before. Every demo and tool type-checks for Linux and Windows; running on Windows is untested.
- Performance: no change shown. The GPU's clock moves between runs of either build, which makes up most of the differences below. Galcon's and Tower defense's GPU times, higher in the tables, were checked again: Tower defense took 0.52 ms old and 0.53 new over four more runs of each build, and Galcon, with the clock logged beside it, 1.54 and 1.52 ms over six (0.71 million GPU cycles a frame in both). Town's startup is longer in the tables because its first run made the stored houses again; after that it takes 5.7–6.0 s, as before. Town's p99 was higher in the runs made first (32.0 ms old, 34.5 new, 15 runs each, all of it waiting in `present`); in a fresh set of 12 runs each it was 30.9 and 32.0 ms, which is within chance (p = 0.32), with the same FPS and median.

Measured alternately with 53e5fbe in one session (old, new, new, old; town five runs each).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 73.8 | 13.11 / 21.40 / 32.23 | 8 | 1.23 | 95% | 43 | 0 (36 from manifest in 7–23 ms) |
| Tower defense | 55.8 | 17.08 / 24.97 / 31.79 | 0 | 0.59 | 91% | 52 | 0 (42 from manifest in 9–16 ms) |
| Galcon | 55.7 | 17.14 / 25.79 / 34.60 | 1 | 1.51 | 92% | 34 | 0 (29 from manifest in 5–8 ms) |
| AlgoGame | 48.7 | 20.33 / 32.06 / 43.05 | 1 | 2.73 | 96% | 62 | 0 (24 from manifest in 5–9 ms) |
| Light Room | 35.3 | 27.87 / 36.86 / 47.23 | 0 | 5.04 | 98% | 218 | 0 (37 from manifest in 18–33 ms) |
| Town | 51.1 | 18.94 / 31.31 / 47.49 | 11 | 3.76 | 147% | 6635 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.64 ms, `brick_look` 0.47 ms; Tower defense: `terrain_look` 0.17 ms, `enemy_look` 0.12 ms; Galcon: `space_look` 1.07 ms, `planet_look` 0.36 ms; AlgoGame: `unless_hidden` 0.56 ms, `light_splats_look` 0.50 ms, `jelly_look` 0.49 ms; Light Room: `surface_buffer_look` 1.04 ms, `room_look` 0.65 ms, `object_gbuffer_look` 0.57 ms; Town: `land` 0.91 ms, `scene_shade_land` 0.54 ms, `upscale_blend` 0.39 ms.

Stress test, the average of two runs (layer-old-1, layer-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.4 | 22.3 (22.7) | 29.4 (31.1) |
| 2. animated | 800 | 11.9 | 27.2 (28.1) | 38.4 (32.5) |
| 3. movers and lights | 1,160 | 7.0 | 29.2 (29.2) | 39.6 (35.7) |
| 4. spawn churn | 1,160 | 0 | 29.4 (29.8) | 40.8 (38.3) |
| 5. double load | 1,860 | 18.8 | 31.7 (30.4) | 42.2 (37.2) |

Over the whole run: draw calls per frame 604 → 600 on Vulkan; GPU 2.88 → 3.09 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 70.8 → 73.8 (+4%) | 1.15 → 1.23 (+7%) | 0.123 → 0.123 | 0.231 → 0.243 (+5%) | 13.47 → 12.89 (-4%) | 41 → 43 (+6%) |
| Tower defense | 56.3 → 55.8 (-1%) | 0.47 → 0.59 (+26%) | 0.053 → 0.051 (-5%) | 0.300 → 0.308 (+3%) | 16.41 → 16.42 | 56 → 52 (-7%) |
| Galcon | 56.4 → 55.7 (-1%) | 1.16 → 1.51 (+30%) | 0.136 → 0.135 (-1%) | 0.366 → 0.385 (+5%) | 16.48 → 16.56 | 37 → 34 (-8%) |
| Stress test | 35.6 → 35.9 (+1%) | 2.88 → 3.09 (+7%) | 0.336 → 0.327 (-3%) | 1.835 → 1.833 | 25.50 → 25.37 | 82 → 73 (-11%) |
| AlgoGame | 46.7 → 48.7 (+4%) | 3.12 → 2.73 (-13%) | 1.933 → 1.896 (-2%) | 0.980 → 0.903 (-8%) | 18.18 → 17.38 (-4%) | 66 → 62 (-5%) |
| Light Room | 35.0 → 35.3 (+1%) | 5.50 → 5.04 (-8%) | 0.667 → 0.665 | 0.656 → 0.642 (-2%) | 26.95 → 26.74 (-1%) | 219 → 218 |
| Town | 50.0 → 51.1 (+2%) | 4.27 → 3.76 (-12%) | 0.857 → 0.855 | 0.152 → 0.154 (+1%) | 18.65 → 18.22 (-2%) | 5805 → 6635 (+14%) |

## 53e5fbe — Move the world's sound and films into the engine

The fourth part of phase 3 of `docs/LAYOUT.md`.

- **Sound is the engine's** (`sound.odin`): `eng.open_sound` plays what a program's procedure computes, in any game, and `ZSE_SOUND=off` or `ZSE_SOUND=<file.wav>` turns it off or writes it into a file (`NME_SOUND` is another name for it). The building blocks for sounds from formulas are the package `src/engine/sound`.
- **Films are the engine's** (`film.odin`): `start_film`, `film_frame`, `film_sound` and `stop_film` film a picture a program's passes write. `begin_frame` paces the frames and `close_context` finishes the file, so a program doesn't have to. ffmpeg's path is `ZSE_FFMPEG` (or `NME_FFMPEG`). The shader that turns the picture into NV12 is GLSL compiled with the engine's others, not one of the world's Slang shaders. The engine's screen of looks can't be filmed yet.
- **Fixed:** on Linux, a game was killed when ffmpeg ended in the middle of a film. Now the film is stopped and the game says so, as was meant.
- `world/gpu` went from 1,500 lines to 1,060. Every game's binary grew by 0.7 MB, miniaudio, without a new library to load.
- Checked against the old build: films with and without sound, two films in one run and a film cut off by quitting are identical byte for byte, and so is a WAV file of a flight with the gyrocopter. An ffmpeg that ends at once or halfway is reported and leaves no files behind. A small 2D game writes its sound into a file through `run` alone. Not heard: the sound from loudspeakers, which the code opens as before. Not tested: running on Windows.
- Frames: of 17 frames of the demos and presets, 10 are identical; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) vary between runs of either build. Eight scripted plays have identical positions, and seven of them identical last pictures (the eighth, `gyro`, varies between runs). The validation layers report as many messages as before. Every demo and tool type-checks, also for Windows; `editor --check` passes.
- Performance: no change that can be told from noise. In some runs the GPU stays slow for the whole run, with either build, which makes up the differences below. Light Room's loss in the tables didn't hold over three more runs of each build: with the GPU slow it ran at 34.9 and 35.6 FPS old and at 34.2, 34.8 and 34.8 new, with it fast at 37.7, 37.7 and 38.7 old and at 35.2 and 39.2 new. Town ran twice more with each build and takes 4.31 ms of GPU time a frame old (2.68 to 6.00) and 3.58 ms new (2.70 to 6.04), its `update` 0.86 and 0.87 ms.

Measured alternately with 1438cef in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 72.4 | 13.92 / 19.07 / 34.92 | 3 | 1.64 | 95% | 40 | 0 (36 from manifest in 6–7 ms) |
| Tower defense | 58.0 | 16.99 / 21.58 / 30.14 | 0 | 0.84 | 92% | 45 | 0 (42 from manifest in 8 ms) |
| Galcon | 53.7 | 18.78 / 24.04 / 30.70 | 0 | 2.32 | 93% | 32 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 47.5 | 21.22 / 29.83 / 41.31 | 0 | 3.03 | 96% | 60 | 0 (24 from manifest in 4 ms) |
| Light Room | 34.7 | 28.32 / 43.09 / 83.38 | 4 | 5.01 | 98% | 211 | 0 (37 from manifest in 18–19 ms) |
| Town | 49.6 | 19.34 / 32.10 / 53.73 | 4 | 4.37 | 147% | 5708 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.85 ms, `brick_look` 0.63 ms; Tower defense: `terrain_look` 0.20 ms, `enemy_look` 0.16 ms; Galcon: `space_look` 1.64 ms, `planet_look` 0.56 ms; AlgoGame: `unless_hidden` 0.61 ms, `jelly_look` 0.58 ms, `light_splats_look` 0.57 ms; Light Room: `surface_buffer_look` 1.10 ms, `room_look` 0.72 ms, `object_gbuffer_look` 0.64 ms; Town: `land` 1.06 ms, `scene_shade_land` 0.63 ms, `upscale_blend` 0.45 ms.

Stress test, the average of two runs (film-old-1, film-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.0 | 21.4 (20.8) | 26.1 (25.1) |
| 2. animated | 800 | 11.8 | 28.2 (28.4) | 37.2 (31.6) |
| 3. movers and lights | 1,160 | 7.7 | 30.4 (32.1) | 41.9 (39.4) |
| 4. spawn churn | 1,160 | 0 | 31.0 (35.1) | 48.5 (41.0) |
| 5. double load | 1,860 | 18.3 | 33.3 (36.8) | 40.9 (41.4) |

Over the whole run: draw calls per frame 589 → 595 on Vulkan; GPU 5.04 → 3.50 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 70.5 → 72.4 (+3%) | 2.20 → 1.64 (-25%) | 0.118 → 0.119 | 0.290 → 0.279 (-4%) | 13.50 → 13.12 (-3%) | 51 → 40 (-21%) |
| Tower defense | 58.2 → 58.0 | 0.84 → 0.84 (-1%) | 0.049 → 0.052 (+7%) | 0.356 → 0.342 (-4%) | 15.81 → 15.84 | 65 → 45 (-30%) |
| Galcon | 53.1 → 53.7 (+1%) | 2.45 → 2.32 (-5%) | 0.133 → 0.132 (-1%) | 0.420 → 0.408 (-3%) | 17.41 → 17.19 (-1%) | 46 → 32 (-30%) |
| Stress test | 33.5 → 35.0 (+4%) | 5.04 → 3.50 (-30%) | 0.307 → 0.327 (+6%) | 1.880 → 1.841 (-2%) | 27.25 → 26.09 (-4%) | 91 → 66 (-27%) |
| AlgoGame | 48.0 → 47.5 (-1%) | 3.03 → 3.03 | 1.861 → 1.942 (+4%) | 0.976 → 0.987 (+1%) | 17.65 → 17.83 (+1%) | 71 → 60 (-16%) |
| Light Room | 36.8 → 34.7 (-6%) | 4.90 → 5.01 (+2%) | 0.647 → 0.682 (+5%) | 0.619 → 0.665 (+7%) | 25.66 → 27.11 (+6%) | 206 → 211 (+2%) |
| Town | 49.9 → 49.6 (-1%) | 4.34 → 4.37 (+1%) | 0.857 → 0.887 (+4%) | 0.158 → 0.154 (-3%) | 18.76 → 18.89 (+1%) | 5739 → 5708 (-1%) |

## 1438cef — Move the world's input and text into the engine

The third part of phase 3 of `docs/LAYOUT.md`.

- **Controllers are the engine's** (`input.odin`): `eng.gamepad()` returns the first controller's sticks, triggers and buttons, and whether it was touched last. Controllers are looked for only once a program asks.
- **Scripted input works in every game**: `ZSE_KEYS=W@100-200,x3@50-80` (or `@<file>`) plays keys, mouse moves and a controller by frame in place of the real ones, but Escape. `NME_KEYS` is another name for it in the 3D world's demos.
- `eng.mouse_moved` and `eng.capture_mouse` join the mouse's procedures in `window.odin`.
- **Lines of text are the engine's** (`text_grid.odin`): `add_text_grid` makes lines of text in columns on dark bands, for statistics, help and simple menus; a program writes and shows them each frame (`text_grid_line`, `show_text_grid`).
- Town, wood, terrain and the surface preview use these, and no longer import GLFW. Town's text and menu stay as they are through a reload or a portal instead of being made again. `world/gpu` went from 1,800 lines to 1,500; its `input.odin` and `text.odin` are gone.
- Touched `.odin` files are formatted.
- Frames, compared with the old build: of 17 frames of the demos and presets, 10 are identical; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) differ as much as two runs of the old build do. Eight scripted plays have identical positions, and seven of them identical last pictures (the eighth, `gyro`, varies between runs). Pictures with the menu, the help lines and a scripted controller match too, and a recorded film is identical byte for byte. Walking, looking around, the menu and its levers also work with real key and mouse events. The validation layers report as many messages as before. Every demo and tool type-checks, also for Windows; `editor --check` passes. Not tested: a real controller, and running on Windows.
- Performance: no loss. In some runs the GPU stays slow for the whole run, with either build, which makes up the GPU differences in the tables below (Light Room's 3.73 and 5.56 ms old, 3.68 and 5.96 ms new). Town ran twice more with each build, and over its four runs takes 4.88 ms of GPU time a frame old (2.68 to 6.07) and 4.28 ms new (2.75 to 6.02), its `update` 0.93 ms old and 0.84 ms new.

Measured alternately with 5e1f4b6 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 78.5 | 12.03 / 18.39 / 27.24 | 5 | 0.96 | 94% | 36 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.3 | 16.71 / 21.20 / 34.06 | 1 | 0.41 | 85% | 48 | 0 (42 from manifest in 8–9 ms) |
| Galcon | 57.5 | 17.28 / 22.17 / 38.02 | 2 | 1.68 | 90% | 34 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 51.0 | 19.82 / 26.37 / 33.47 | 0 | 2.82 | 96% | 63 | 0 (24 from manifest in 4 ms) |
| Light Room | 38.7 | 26.06 / 34.42 / 38.23 | 0 | 4.82 | 98% | 197 | 0 (37 from manifest in 18–19 ms) |
| Town | 55.7 | 17.61 / 30.08 / 40.83 | 5 | 3.52 | 146% | 5445 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.50 ms, `brick_look` 0.37 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 1.20 ms, `planet_look` 0.41 ms; AlgoGame: `unless_hidden` 0.58 ms, `jelly_look` 0.54 ms, `light_splats_look` 0.53 ms; Light Room: `surface_buffer_look` 1.05 ms, `room_look` 0.68 ms, `object_gbuffer_look` 0.60 ms; Town: `land` 0.91 ms, `scene_shade_land` 0.57 ms, `upscale_blend` 0.32 ms.

Stress test, the average of two runs (input-old-1, input-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 11.9 | 20.3 (21.3) | 25.5 (30.5) |
| 2. animated | 800 | 11.0 | 26.7 (26.5) | 32.3 (31.4) |
| 3. movers and lights | 1,160 | 6.9 | 29.1 (29.9) | 35.3 (34.8) |
| 4. spawn churn | 1,160 | 0 | 30.4 (30.9) | 36.5 (36.6) |
| 5. double load | 1,860 | 19.5 | 32.0 (33.2) | 40.5 (44.1) |

Over the whole run: draw calls per frame 596 on Vulkan; GPU 4.11 → 3.76 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 76.1 → 78.5 (+3%) | 1.41 → 0.96 (-32%) | 0.129 → 0.119 (-7%) | 0.237 → 0.182 (-23%) | 11.98 → 12.13 (+1%) | 36 → 36 (-1%) |
| Tower defense | 58.3 → 59.3 (+2%) | 0.61 → 0.41 (-33%) | 0.052 → 0.049 (-8%) | 0.319 → 0.286 (-10%) | 14.54 → 14.59 | 49 → 48 (-2%) |
| Galcon | 56.0 → 57.5 (+3%) | 1.73 → 1.68 (-3%) | 0.138 → 0.124 (-10%) | 0.389 → 0.380 (-3%) | 15.42 → 15.54 (+1%) | 36 → 34 (-8%) |
| Stress test | 35.9 → 36.8 (+2%) | 4.11 → 3.76 (-9%) | 0.317 → 0.315 (-1%) | 1.821 → 1.808 (-1%) | 25.23 → 24.76 (-2%) | 74 → 72 (-3%) |
| AlgoGame | 48.5 → 51.0 (+5%) | 3.02 → 2.82 (-7%) | 1.932 → 1.875 (-3%) | 0.983 → 0.917 (-7%) | 16.79 → 16.51 (-2%) | 63 → 63 (+1%) |
| Light Room | 37.4 → 38.7 (+3%) | 4.64 → 4.82 (+4%) | 0.669 → 0.636 (-5%) | 0.637 → 0.610 (-4%) | 24.81 → 24.31 (-2%) | 219 → 197 (-10%) |
| Town | 53.5 → 55.7 (+4%) | 3.75 → 3.52 (-6%) | 0.911 → 0.807 (-11%) | 0.158 → 0.142 (-10%) | 17.44 → 16.70 (-4%) | 5625 → 5445 (-3%) |

## 5e1f4b6 — Move the world's frames, clock and report into the engine

The second part of phase 3 of `docs/LAYOUT.md`.

- The world's `frame_begin` and `frame_end` are thin now: the picture's copy onto its layer is the engine's `show_picture`, the frame's command buffer `frame_commands` (with `frame_slot` and `FRAMES_IN_FLIGHT`, in place of `vulkan_frame`), and saving an image `image_save`. `world/gpu` went from 2,200 lines to 1,800.
- **One clock.** The world's own is gone: town and the surface preview take the engine's scene time. `set_fixed_step` makes every frame advance by a fixed step (films), and `skip_time` leaves out what a reload or a change between day and night takes. With a fixed step, town's first frame is at one step now, as the engine's is, not at 0, so its pictures are one step later than older builds'. `NME_FIXED_DT` is another name for `ZSE_FIXED_DT`.
- **One report.** `NME_PROFILE_SECONDS` writes the engine's JSON report in place of NME's text report, for the scene as it is set up (town doesn't play itself, and no overlay is drawn). It warms up for the engine's 5 s, not 2, unless `NME_PROFILE_WARMUP` says otherwise. Every report also has the GPU memory of images and buffers (`gpu_mb`, `gpu_peak_mb`) and the bytes read from and written to files; the world's have a row `disk`.
- The demos' own measurements (terrain's and wood's) use `passes_ms`, `PassSums`, `pass_sums_add` and `pass_mean` in place of a callback and five ways of adding up.
- Dropped: `pace.odin`, NME's late-start Vsync, which did nothing since the merge. `NME_VSYNC=late` isn't read any more (it was plain Vsync); `TOWN=tv` asks for `on`.
- Touched `.odin` files are formatted.
- Frames, compared with the old build with only its clock's first step changed: of 17 frames of the demos and presets, 10 are identical; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) differ as much as two runs of the old build do. Eight scripted plays have identical positions, and seven of them identical last pictures (the eighth, `gyro`, varies between runs). A recorded film is identical byte for byte. The validation layers report the same messages, and terrain's and wood's measuring modes print the same counts and similar times. Every demo and tool type-checks, also for Windows; `editor --check` passes.
- Performance: no change that can be told from noise. Town's and the stress test's losses in the tables below are not the new code's: in some runs the GPU stays slow for the whole run, with either build, and nothing changed in how the stress test draws. Three more runs of each build (GPU ms/frame, all five):

| Demo | Old | New |
|---|---|---|
| Town | 2.69, 2.68, 2.64, **4.31**, 2.80 | 2.75, **5.79**, 2.67, 2.99, **5.74** |
| Stress test | 2.63, 2.53, 2.62, 2.74, **4.98** | 2.53, 2.57, 2.66, **5.06**, **4.79** |

  Town's `update` takes 0.87 ms old and 0.89 ms new on average over the five runs, each between 0.83 and 0.94. The rest of this entry is from the first two runs of each.

Measured alternately with 7a9801a in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 80.8 | 11.70 / 19.64 / 38.92 | 10 | 0.94 | 96% | 41 | 0 (36 from manifest in 6 ms) |
| Tower defense | 58.3 | 16.72 / 23.81 / 45.73 | 3 | 0.38 | 88% | 52 | 0 (42 from manifest in 8 ms) |
| Galcon | 58.6 | 16.75 / 22.11 / 28.78 | 0 | 0.98 | 90% | 35 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 52.2 | 18.43 / 27.60 / 38.65 | 1 | 2.16 | 96% | 62 | 0 (24 from manifest in 4 ms) |
| Light Room | 40.3 | 23.95 / 34.81 / 55.72 | 1 | 3.65 | 98% | 204 | 0 (37 from manifest in 19 ms) |
| Town | 51.8 | 18.10 / 33.58 / 55.56 | 18 | 4.27 | 146% | 5593 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.49 ms, `brick_look` 0.36 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.69 ms, `planet_look` 0.24 ms; AlgoGame: `unless_hidden` 0.44 ms, `light_splats_look` 0.42 ms, `jelly_look` 0.38 ms; Light Room: `surface_buffer_look` 0.83 ms, `room_look` 0.54 ms, `object_gbuffer_look` 0.47 ms; Town: `land` 1.02 ms, `scene_shade_land` 0.66 ms, `upscale_blend` 0.44 ms.

Stress test, the average of two runs (frames-old-1, frames-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.2 | 21.0 (20.4) | 27.6 (26.4) |
| 2. animated | 800 | 11.7 | 25.1 (23.2) | 36.0 (28.8) |
| 3. movers and lights | 1,160 | 7.4 | 27.5 (24.2) | 42.3 (30.0) |
| 4. spawn churn | 1,160 | 0 | 29.3 (25.6) | 51.5 (33.0) |
| 5. double load | 1,860 | 18.9 | 29.5 (27.6) | 38.0 (34.7) |

Over the whole run: draw calls per frame 603 → 601 on Vulkan; GPU 2.58 → 2.55 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 80.5 → 80.8 | 1.49 → 0.94 (-37%) | 0.120 → 0.127 (+5%) | 0.228 → 0.192 (-16%) | 11.34 → 11.28 (-1%) | 37 → 41 (+10%) |
| Tower defense | 59.5 → 58.3 (-2%) | 0.39 → 0.38 | 0.050 → 0.054 (+9%) | 0.276 → 0.293 (+7%) | 13.32 → 14.42 (+8%) | 50 → 52 (+5%) |
| Galcon | 59.5 → 58.6 (-2%) | 1.00 → 0.98 (-3%) | 0.142 → 0.138 (-3%) | 0.317 → 0.369 (+17%) | 13.36 → 14.47 (+8%) | 39 → 35 (-10%) |
| Stress test | 41.0 → 38.0 (-7%) | 2.58 → 2.55 (-1%) | 0.312 → 0.326 (+4%) | 1.737 → 1.800 (+4%) | 21.62 → 23.47 (+9%) | 76 → 72 (-4%) |
| AlgoGame | 54.9 → 52.2 (-5%) | 2.02 → 2.16 (+7%) | 1.893 → 1.942 (+3%) | 0.740 → 0.796 (+8%) | 14.59 → 15.42 (+6%) | 65 → 62 (-4%) |
| Light Room | 40.5 → 40.3 | 3.71 → 3.65 (-2%) | 0.668 → 0.651 (-3%) | 0.570 → 0.573 | 22.71 → 22.78 | 206 → 204 (-1%) |
| Town | 59.4 → 51.8 (-13%) | 2.68 → 4.27 (+59%) | 0.851 → 0.899 (+6%) | 0.142 → 0.153 (+7%) | 15.54 → 17.99 (+16%) | 7349 → 5593 (-24%) |

## 7a9801a — Move the world's images, buffers and programs into the engine

The first part of phase 3 of `docs/LAYOUT.md`.

- `src/engine/world/gpu`'s `resources.odin` and `raster.odin` and most of its `card.odin` are the engine's now, public for any code that draws with programs of its own: `vk_resources.odin` (images, buffers, samplers, writes during a frame), `vk_compute.odin` (compute programs and the time of each pass), `vk_raster.odin` (raster programs) and `vk_limits.odin` (the GPU's limits and the memory taken). They work on the engine's device and command buffer, so the calls lost their `^Gpu` argument. What is left of `world/gpu` went from 3,704 lines to 2,200.
- In the world's code `eng` is the engine now, as everywhere else, and `gpu` what is left of the world's layer (it was `eng`, and the engine `zse`).
- Some names changed on the way: `Compute` is `GpuProgram` (raster programs are ones too), `Pictures` `PictureStack`, `Mix` `RasterMix`, `once` `run_once`, `stamp` `gpu_pass`, `card_left` `gpu_memory_left`.
- Programs take SPIR-V; `gpu.compute_create` and `gpu.raster_create` find it by the world shader's name.
- Writes during a frame go through the engine's ring in place of two 16 MB buffers of the world's own, with the same limit a frame (`FRAME_WRITES`).
- `time_passes` and `pass_times`: every pass's GPU time without the profiler, in place of the world's own queries. `DeviceRequest.statistics` prints the driver's statistics of each program (`NME_SHADER_STATS=on`).
- Fixed: `NME_T=time` of the terrain demo crashed on the pass `picture` (renamed from `present blit` when NME was merged), and the pass report's size of the data on disk counted the old `scenes` folder in place of `assets`.
- Touched `.odin` files are formatted.
- Frames: of 17 frames of the demos and presets, 10 are identical to the old build's; the other seven (AlgoGame, Light Room and town's street, bricks, column, sun and looks presets) differ as much as two runs of the old build do. Eight scripted plays have identical positions, seven of them identical last pictures. Wood's other kinds, terrain's sea, and runs with the validation layers, `NME_STATS=clock`, `NME_SHADER_STATS=on` and `NME_CARD=memory=300` draw the same pictures, and the layers report the same messages. A recorded film has the same length and size. Every demo and tool type-checks, also for Windows; `editor --check` passes.
- Performance: no change but two small ones in town: its CPU work a frame (`update`) is 0.05 ms longer (0.82 and 0.84 ms old, 0.90 and 0.87 ms new), and its memory peak about 30 MB lower, without the two staging buffers (750 and 758 MB old, 725 and 723 MB new). Town's and Light Room's GPU times are not gains: one old run of each was slow (town 5.44 and 2.68 ms old, 2.64 and 2.70 ms new).

Measured alternately with 9f2a94a in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 77.7 | 12.89 / 17.65 / 25.23 | 1 | 1.48 | 96% | 36 | 0 (36 from manifest in 6–7 ms) |
| Tower defense | 59.5 | 16.75 / 19.39 / 27.43 | 0 | 0.41 | 85% | 49 | 0 (42 from manifest in 8 ms) |
| Galcon | 59.1 | 16.76 / 21.11 / 38.28 | 2 | 1.01 | 88% | 35 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 52.8 | 18.53 / 26.24 / 38.31 | 1 | 2.16 | 95% | 62 | 0 (24 from manifest in 4 ms) |
| Light Room | 40.7 | 23.77 / 33.63 / 39.68 | 0 | 3.80 | 98% | 202 | 0 (37 from manifest in 18–19 ms) |
| Town | 57.8 | 16.38 / 27.99 / 39.90 | 6 | 2.67 | 146% | 5505 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.77 ms, `brick_look` 0.57 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.72 ms, `planet_look` 0.24 ms; AlgoGame: `light_splats_look` 0.46 ms, `unless_hidden` 0.43 ms, `jelly_look` 0.38 ms; Light Room: `surface_buffer_look` 0.87 ms, `room_look` 0.55 ms, `object_gbuffer_look` 0.49 ms; Town: `land` 0.74 ms, `scene_shade_land` 0.47 ms, `upscale_blend` 0.23 ms.

Stress test, the average of two runs (compute-old-1, compute-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.2 | 21.8 (21.0) | 27.9 (27.2) |
| 2. animated | 800 | 11.7 | 25.2 (24.9) | 31.6 (30.1) |
| 3. movers and lights | 1,160 | 7.8 | 26.4 (26.6) | 31.7 (31.3) |
| 4. spawn churn | 1,160 | 0 | 27.1 (27.8) | 33.9 (33.2) |
| 5. double load | 1,860 | 17.8 | 28.2 (28.0) | 34.7 (34.5) |

Over the whole run: draw calls per frame 603 → 606 on Vulkan; GPU 2.66 → 2.59 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 78.5 → 77.7 (-1%) | 1.40 → 1.48 (+5%) | 0.126 → 0.121 (-3%) | 0.229 → 0.234 (+2%) | 11.58 → 11.72 (+1%) | 35 → 36 (+2%) |
| Tower defense | 59.4 → 59.5 | 0.38 → 0.41 (+6%) | 0.051 → 0.051 | 0.271 → 0.282 (+4%) | 13.70 → 13.69 | 47 → 49 (+5%) |
| Galcon | 59.2 → 59.1 | 1.05 → 1.01 (-3%) | 0.142 → 0.137 (-4%) | 0.352 → 0.343 (-3%) | 14.06 → 14.05 | 36 → 35 (-2%) |
| Stress test | 38.9 → 38.7 (-1%) | 2.66 → 2.59 (-2%) | 0.323 → 0.326 (+1%) | 1.776 → 1.796 (+1%) | 22.85 → 22.94 | 68 → 71 (+5%) |
| AlgoGame | 52.7 → 52.8 | 2.24 → 2.16 (-3%) | 1.913 → 1.956 (+2%) | 0.854 → 0.800 (-6%) | 15.23 → 15.17 | 62 → 62 (+1%) |
| Light Room | 38.8 → 40.7 (+5%) | 4.82 → 3.80 (-21%) | 0.639 → 0.655 (+3%) | 0.616 → 0.570 (-7%) | 23.86 → 22.60 (-5%) | 204 → 202 (-1%) |
| Town | 54.5 → 57.8 (+6%) | 4.06 → 2.67 (-34%) | 0.830 → 0.883 (+6%) | 0.195 → 0.154 (-21%) | 17.12 → 15.96 (-7%) | 5540 → 5505 (-1%) |

## 9f2a94a — Move town's game out of the 3D world, behind hooks

Phase 2 of `docs/LAYOUT.md`.

- The walker, the gyrocopter, goblins, rotors, fireballs, portals and sounds moved from `src/engine/world` to `src/demos/town`, the only program that uses them. Town's `gyro.odin` (the gyrocopter's keys and cameras) is `ride.odin` now, and `gyro.odin` the machine.
- `World.hooks` (`hooks.odin`): a program's own code in the world's frame, set before `open` and kept through a reload: `open`, `close`, `move` (parts that always move: `limb_place`, `limbs_cast`) and `over` (see-through things over the picture: `over_picture`). They are called where `draw` called the goblins and rotors itself. Town's are in `own.odin`, with what it keeps for each world.
- Fireballs: town throws and flies them, the world draws and lights them (`flying_fires.odin`, `fire_fly`), as their places are part of the fire shader's buffer.
- Staying in the world: debris and the breakable wall, and `park` and `resume` for several open worlds (`park.odin`).
- Touched `.odin` files are formatted; some of the moved ones for the first time.
- Frames: eight plays scripted with `NME_KEYS` (boarding, flying, landing and leaving the gyrocopter, fireballs, walking, a portal, a live reload), each frame's eye and gyrocopter logged: every position is the same as the old build's, and seven of the eight last pictures are identical; the eighth differs in about 150 pixels, as two runs of the old build do. Of seven of town's presets and Light Room's world mode, three are identical and five differ as much as two runs of the old build do. Every demo and tool type-checks, also for Windows; `editor --check` passes.
- Performance: no change, every demo within its runs' spread. Town's GPU time is not a gain: one old run was slow (3.17 and 2.65 ms old, 2.67 and 2.69 ms new).

Measured alternately with 04595cb in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 73.5 | 12.79 / 21.90 / 35.97 | 11 | 1.01 | 95% | 42 | 0 (36 from manifest in 7 ms) |
| Tower defense | 58.9 | 16.71 / 24.04 / 35.26 | 1 | 0.38 | 89% | 52 | 0 (42 from manifest in 8–9 ms) |
| Galcon | 58.9 | 16.71 / 22.29 / 31.57 | 0 | 0.97 | 92% | 35 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 51.0 | 19.00 / 29.41 / 40.87 | 6 | 2.20 | 96% | 64 | 0 (24 from manifest in 4 ms) |
| Light Room | 38.3 | 25.12 / 38.95 / 65.47 | 4 | 3.67 | 98% | 211 | 0 (37 from manifest in 19 ms) |
| Town | 55.8 | 16.86 / 31.06 / 44.43 | 12 | 2.68 | 148% | 5769 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.52 ms, `brick_look` 0.38 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.69 ms, `planet_look` 0.23 ms; AlgoGame: `unless_hidden` 0.46 ms, `light_splats_look` 0.44 ms, `jelly_look` 0.37 ms; Light Room: `surface_buffer_look` 0.87 ms, `room_look` 0.54 ms, `object_gbuffer_look` 0.48 ms; Town: `land` 0.77 ms, `scene_shade_land` 0.44 ms, `upscale_blend` 0.24 ms.

Stress test, the average of two runs (layout2-old-1, layout2-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.1 | 21.9 (21.6) | 29.2 (25.3) |
| 2. animated | 800 | 12.4 | 27.5 (24.5) | 35.0 (29.7) |
| 3. movers and lights | 1,160 | 7.8 | 28.5 (28.4) | 34.2 (32.4) |
| 4. spawn churn | 1,160 | 0 | 28.3 (27.4) | 34.6 (35.1) |
| 5. double load | 1,860 | 18.5 | 29.2 (28.8) | 36.3 (35.1) |

Over the whole run: draw calls per frame 604 on Vulkan; GPU 2.72 → 2.54 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 75.9 → 73.5 (-3%) | 0.97 → 1.01 (+4%) | 0.130 → 0.132 (+2%) | 0.192 → 0.203 (+6%) | 11.96 → 12.36 (+3%) | 42 → 42 (-1%) |
| Tower defense | 58.6 → 58.9 | 0.38 → 0.38 | 0.053 → 0.054 (+2%) | 0.288 → 0.289 | 14.52 → 14.43 (-1%) | 53 → 52 (-3%) |
| Galcon | 59.0 → 58.9 | 0.94 → 0.97 (+3%) | 0.144 → 0.146 (+1%) | 0.363 → 0.386 (+6%) | 14.43 → 14.76 (+2%) | 39 → 35 (-10%) |
| Stress test | 38.0 → 37.0 (-3%) | 2.72 → 2.54 (-7%) | 0.319 → 0.330 (+3%) | 1.761 → 1.801 (+2%) | 23.37 → 24.10 (+3%) | 73 → 72 (-1%) |
| AlgoGame | 51.5 → 51.0 (-1%) | 2.22 → 2.20 (-1%) | 1.917 → 1.934 (+1%) | 0.794 → 0.794 | 15.64 → 15.78 (+1%) | 65 → 64 (-1%) |
| Light Room | 39.0 → 38.3 (-2%) | 3.67 → 3.67 | 0.653 → 0.665 (+2%) | 0.575 → 0.583 (+1%) | 23.68 → 24.07 (+2%) | 204 → 211 (+3%) |
| Town | 55.6 → 55.8 | 2.91 → 2.68 (-8%) | 0.885 → 0.880 (-1%) | 0.169 → 0.158 (-7%) | 16.62 → 16.55 | 5706 → 5769 (+1%) |

## 04595cb — Move the 3D world into the engine and its data into assets

Phase 1 of `docs/LAYOUT.md`: files move, nothing else changes.

- `src/world` is now `src/engine/world`. `src/shared` is split: the face surfaces' Odin and GLSL are `src/engine/surface`, the other code (`shade`, `shape`, `gen`, `effect`, `sound`) is in `src/engine/world`, and the JSON and look scripts are in `assets/` (`objects`, `houses`, `surfaces`, `effects`, `sounds`, `looks`). `scenes/` is `assets/scenes/`.
- Imports, `#load` paths, shader includes, paths in the JSON files, code, comments and documents follow. Comments that still named NME's paths from before the merge (`src/land`, `src/scene`) name the current files. Touched `.odin` files are formatted (about 100 lines, mostly the order of imports).
- The world's shaders compile again once, and the stored houses and far pictures are made again once.
- Frames: 17 compared with the previous build's (Breakout, tower defense, Galcon, AlgoGame, Light Room and its world mode, seven of town's presets, two of wood's, terrain, the surface preview). 11 are identical; the other 6 differ as much as two runs of the old build do. Every demo and tool type-checks, also for Windows; `editor --check` passes.
- Performance: no change. Town's startup is 35% longer on average only because the first new run made its far pictures again (9,570 ms; the second took 5,525 ms, the old code 5,677 and 5,485 ms). The stress test's and AlgoGame's lower GPU times are not a gain: the old code's runs were slow (AlgoGame 3.77 and 2.16 ms old, 2.13 and 2.02 ms new; the stress test 3.91 and 4.41 ms old, 2.58 ms in the previous entry).

Measured alternately with 0445aee in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 77.6 | 12.21 / 18.50 / 28.06 | 6 | 0.95 | 95% | 42 | 0 (36 from manifest in 7–13 ms) |
| Tower defense | 59.5 | 16.71 / 19.79 / 26.62 | 0 | 0.39 | 85% | 51 | 0 (42 from manifest in 8 ms) |
| Galcon | 59.0 | 16.74 / 20.80 / 27.72 | 0 | 1.14 | 88% | 35 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 54.0 | 18.05 / 25.02 / 32.10 | 0 | 2.07 | 96% | 63 | 0 (24 from manifest in 4 ms) |
| Light Room | 39.8 | 24.42 / 34.91 / 43.58 | 0 | 3.83 | 98% | 204 | 0 (37 from manifest in 18–20 ms) |
| Town | 58.3 | 16.34 / 27.57 / 44.25 | 8 | 2.63 | 147% | 7547 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.49 ms, `brick_look` 0.37 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.81 ms, `planet_look` 0.28 ms; AlgoGame: `unless_hidden` 0.42 ms, `light_splats_look` 0.40 ms, `jelly_look` 0.37 ms; Light Room: `surface_buffer_look` 0.88 ms, `room_look` 0.56 ms, `object_gbuffer_look` 0.48 ms; Town: `land` 0.75 ms, `scene_shade_land` 0.47 ms, `upscale_blend` 0.22 ms.

Stress test, the average of two runs (layout1-old-1, layout1-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.1 | 20.9 (20.6) | 25.9 (23.2) |
| 2. animated | 800 | 12.0 | 24.0 (26.6) | 29.0 (35.8) |
| 3. movers and lights | 1,160 | 8.0 | 27.4 (29.0) | 33.4 (39.5) |
| 4. spawn churn | 1,160 | 0 | 26.5 (31.4) | 34.0 (38.7) |
| 5. double load | 1,860 | 17.9 | 28.2 (33.8) | 35.0 (50.9) |

Over the whole run: draw calls per frame 591 → 603 on Vulkan; GPU 4.16 → 2.62 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 78.4 → 77.6 (-1%) | 0.95 → 0.95 | 0.131 → 0.133 (+2%) | 0.190 → 0.205 (+8%) | 11.59 → 11.73 (+1%) | 40 → 42 (+5%) |
| Tower defense | 59.5 → 59.5 | 0.40 → 0.39 (-4%) | 0.051 → 0.052 (+1%) | 0.297 → 0.289 (-3%) | 14.00 → 13.93 (-1%) | 50 → 51 (+1%) |
| Galcon | 57.8 → 59.0 (+2%) | 1.14 → 1.14 | 0.139 → 0.133 (-4%) | 0.375 → 0.359 (-4%) | 14.49 → 14.17 (-2%) | 36 → 35 (-3%) |
| Stress test | 35.7 → 39.3 (+10%) | 4.16 → 2.62 (-37%) | 0.314 → 0.317 (+1%) | 1.827 → 1.754 (-4%) | 25.19 → 22.59 (-10%) | 81 → 72 (-11%) |
| AlgoGame | 50.2 → 54.0 (+8%) | 2.96 → 2.07 (-30%) | 1.917 → 1.897 (-1%) | 0.940 → 0.772 (-18%) | 16.12 → 14.85 (-8%) | 65 → 63 (-3%) |
| Light Room | 39.9 → 39.8 | 3.90 → 3.83 (-2%) | 0.663 → 0.666 (+1%) | 0.573 → 0.581 (+1%) | 23.09 → 23.17 | 203 → 204 (+1%) |
| Town | 57.9 → 58.3 (+1%) | 2.71 → 2.63 (-3%) | 0.877 → 0.878 | 0.154 → 0.157 (+1%) | 15.94 → 15.81 (-1%) | 5581 → 7547 (+35%) |

## 0445aee — Draw Light Room's first scene on the world renderer too

Step 8 of "Merging NME" in `docs/3D_TRANSITION.md`: Light Room on the world renderer, if it turned out cheaper there. It doesn't, so Light Room stays on quads, with the world mode beside it.

- `ROOM_RENDERER=world` (`src/demos/light_room/world.odin`): scene 1 made by Light Room's own code and seed, written into a scene file (`debug/light_room/scene.json`) and drawn by the world, the objects, letters and lights moved every frame. Spheres, boxes and capsules are the world's own shapes, the other solids props wearing `solid_shape` as a look, the floor a look of its tiles; everything goes in mirrored in x (the world's x runs the other way); the eye adapts to the lamps (`NME_NIGHT=off`). Without the reflections, glows, bloom, patterns, cables and soft shadow edges, which the world has no counterpart for. `ROOM_SHADOWS=off` and `ROOM_GI=on` work there too.
- `scene.add_code_look`: a program gives the world's scene loader a look built as vfx nodes, which scene files name as `"code:<name>"` (`src/world/scene/looks.odin`).
- The letters' pose moved out of `update_logo` (`letter_pose`, `pose_move`) for both modes; Light Room's frames are unchanged (the old and new build differ in 473 pixels of 1.44 million, two runs of the old one in 1,036).
- The comparison, GPU time a frame on the real display (a window of 950 × 1030, Vsync off; under Xvfb the GPU's clock followed the load and the ratios swung), two runs each: quads 1.32 and 1.34 ms, the world 2.58 and 2.45 ms; without the flying lights' shadows 1.00 and 1.00 ms against 1.21 and 1.20 ms. The world traces every moving light's shadow at every pixel every frame (1.4 ms); Light Room two of four lights a frame at half resolution.
- Light Room now links the world (its binary 3.0 → 7.9 MB) and loads libslang at startup, even drawing quads: startup 196 and 204 ms old, 208 and 198 ms new. GPU: Light Room 3.60 and 3.65 ms old, 3.72 and 3.71 ms new, with the same shaders (the refactor is on the CPU), its looks 3–8% slower in the first new run but the cables 8% faster, as the clock moves them; no other demo's frame work changed and all are within their runs' spread.

Measured alternately with f3c62ec in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 79.9 | 11.74 / 18.63 / 28.71 | 4 | 0.98 | 96% | 37 | 0 (36 from manifest in 6–7 ms) |
| Tower defense | 59.6 | 16.72 / 18.77 / 24.68 | 0 | 0.38 | 86% | 50 | 0 (42 from manifest in 8 ms) |
| Galcon | 59.2 | 16.71 / 20.90 / 37.98 | 1 | 0.97 | 88% | 35 | 0 (29 from manifest in 5 ms) |
| AlgoGame | 53.5 | 18.03 / 25.59 / 42.18 | 1 | 2.11 | 96% | 63 | 0 (24 from manifest in 4 ms) |
| Light Room | 41.3 | 23.62 / 33.35 / 35.70 | 0 | 3.72 | 98% | 203 | 0 (42 from manifest in 20 ms) |
| Town | 57.8 | 16.37 / 28.55 / 42.59 | 14 | 2.73 | 146% | 5548 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.51 ms, `brick_look` 0.38 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.69 ms, `planet_look` 0.23 ms; AlgoGame: `unless_hidden` 0.43 ms, `light_splats_look` 0.43 ms, `jelly_look` 0.37 ms; Light Room: `surface_buffer_look` 0.84 ms, `room_look` 0.57 ms, `object_gbuffer_look` 0.49 ms; Town: `land` 0.78 ms, `scene_shade_land` 0.48 ms, `upscale_blend` 0.24 ms.

Stress test, the average of two runs (step8-old-1, step8-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.0 | 21.0 (20.7) | 26.8 (25.3) |
| 2. animated | 800 | 11.9 | 24.6 (24.3) | 31.1 (29.5) |
| 3. movers and lights | 1,160 | 7.0 | 26.8 (26.3) | 32.6 (31.6) |
| 4. spawn churn | 1,160 | 0 | 26.7 (27.3) | 33.4 (38.2) |
| 5. double load | 1,860 | 18.8 | 28.3 (28.1) | 34.2 (33.9) |

Over the whole run: draw calls per frame 602 → 603 on Vulkan; GPU 2.54 → 2.58 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 81.1 → 79.9 (-1%) | 0.95 → 0.98 (+4%) | 0.127 → 0.128 (+1%) | 0.192 → 0.189 (-2%) | 11.18 → 11.35 (+2%) | 37 → 37 |
| Tower defense | 59.5 → 59.6 | 0.38 → 0.38 (+1%) | 0.053 → 0.050 (-6%) | 0.277 → 0.263 (-5%) | 13.66 → 13.74 (+1%) | 50 → 50 (-1%) |
| Galcon | 59.4 → 59.2 | 1.01 → 0.97 (-4%) | 0.135 → 0.137 (+1%) | 0.343 → 0.347 (+1%) | 13.90 → 14.03 (+1%) | 35 → 35 |
| Stress test | 39.4 → 39.0 (-1%) | 2.54 → 2.58 (+2%) | 0.320 → 0.317 (-1%) | 1.766 → 1.745 (-1%) | 22.54 → 22.73 (+1%) | 83 → 71 (-15%) |
| AlgoGame | 54.8 → 53.5 (-2%) | 2.08 → 2.11 (+2%) | 1.888 → 1.901 (+1%) | 0.754 → 0.763 (+1%) | 14.62 → 15.03 (+3%) | 63 → 63 (+1%) |
| Light Room | 41.0 → 41.3 (+1%) | 3.63 → 3.72 (+2%) | 0.651 → 0.646 (-1%) | 0.552 → 0.550 | 22.44 → 22.25 (-1%) | 200 → 203 (+2%) |
| Town | 59.2 → 57.8 (-2%) | 2.70 → 2.73 (+1%) | 0.845 → 0.861 (+2%) | 0.157 → 0.153 (-2%) | 15.57 → 15.97 (+3%) | 5509 → 5548 (+1%) |

## f3c62ec — Compute Blender's AgX from its formula; drop NME's Windows leftovers

Step 7 of "Merging NME" in `docs/3D_TRANSITION.md`: platform clean-up.

- AgX: `src/engine/agx.odin` computes the 57³ tables of Blender's AgX that came with NME as files (`src/world/data/agx_base.bin`, `agx_c125_w1.2.bin`, 2.2 MB each, now gone), from the generator of Blender's `AgX_Base_sRGB.cube` (Eary Chow's AgX_LUT_Gen: guard rails, inset and outset from rotated Rec.2020 primaries, log2, Jed Smith's sigmoid, the hue mix) and, for a look, Blender's OCIO config ("AgX Log" with its 37³ guard rail table, the contrast round the pivot, the white point on the E-Gamut stops). Against the old files on every node: AgX Base within 2e-5 (mean 2e-8), contrast 1.25 and white 1.2 within 1.2e-4 (mean 1.4e-6); it needs the generator's earlier luminance weights, with which Blender's cube was made. `agx_table_data` bakes a table on up to 8 threads (about 50 ms, 30 ms optimized) and caches it in the user's cache directory (`zero_sprite_engine/agx`, named by a hash of `agx.odin`'s source and the look), read in under 2 ms after. The engine's tone map and the world's eye (`gpu.agx_table`) take it from there; `NME_AGX_LOOK` takes any `c<contrast×100>[_w<white>]` or `base`.
- Windows: town's F12 debug shot writes its repro command for the shell, ending in `odin run src/demos/town` (PowerShell on Windows); comments and the recipes' `about` texts give `odin run` commands and this repository's paths in place of NME's `.bat` scripts, `.exe` files and folders.
- The Python generators (scenes, the shapeshifter block house) stay in NME: their JSON is here and is the source now (`CLAUDE.md`, `docs/world/README.md`).
- Frames: Light Room's (`ZSE_SHOT=6`, autoplay, fixed step) and town's street (`NME_SHOT`) differ from the previous build's by one 8-bit level in about 6,000 of 1.44 million pixels (the tables' last digits), beyond that no more than two runs of one build differ (Light Room's 10+ level pixels: 593 between two new runs, 60 between an old and a new one). Every demo, tool and the editor type-check, also for Windows; `editor --check` passes.
- Performance: no demo's frame work changed. Startup: Light Room's first new run baked the table (247 ms against 195 and 203 ms old), the second read it from the cache (197 ms). GPU: Light Room 4.31 and 3.71 ms new against 3.61 and 3.61 old and town 3.60 and 3.00 against 2.63 and 2.73, but per look the same share slower across every pass, as the GPU's clock; Light Room's looks match within 0.04 ms in the second new run and in an extra pair (new 4.03, old 3.84 ms in total, each look within 5%). Town came out slower in three new runs in a row, so four more town runs tested it, the new code also from a worktree beside the old: 3.00 (new), 3.89 (old), 5.34 (new), 4.44 ms (new), the clock falling over the session by up to 1.8×, an old run slower than a new one.

Measured alternately with 575962a in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 79.8 | 11.87 / 17.57 / 28.26 | 3 | 0.97 | 96% | 35 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.5 | 16.75 / 18.66 / 27.67 | 0 | 0.38 | 86% | 48 | 0 (42 from manifest in 8–9 ms) |
| Galcon | 59.4 | 16.74 / 20.31 / 32.35 | 0 | 0.99 | 87% | 34 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 54.0 | 17.73 / 26.49 / 38.05 | 4 | 2.04 | 96% | 59 | 0 (24 from manifest in 4 ms) |
| Light Room | 40.0 | 24.22 / 34.78 / 40.99 | 0 | 4.01 | 98% | 222 | 0 (37 from manifest in 17–19 ms) |
| Town | 57.5 | 16.18 / 26.94 / 36.84 | 7 | 3.30 | 146% | 5317 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.51 ms, `brick_look` 0.38 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.71 ms, `planet_look` 0.24 ms; AlgoGame: `unless_hidden` 0.42 ms, `light_splats_look` 0.39 ms, `jelly_look` 0.37 ms; Light Room: `surface_buffer_look` 0.90 ms, `room_look` 0.58 ms, `object_gbuffer_look` 0.51 ms; Town: `land` 0.86 ms, `scene_shade_land` 0.53 ms, `upscale_blend` 0.30 ms.

Stress test, the average of two runs (step7-old-1, step7-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 11.3 | 20.6 (21.2) | 24.6 (27.5) |
| 2. animated | 800 | 11.5 | 23.7 (23.8) | 28.7 (28.9) |
| 3. movers and lights | 1,160 | 7.2 | 26.8 (26.4) | 30.5 (30.4) |
| 4. spawn churn | 1,160 | 0 | 26.0 (26.6) | 32.5 (32.7) |
| 5. double load | 1,860 | 17.1 | 28.2 (28.3) | 35.0 (35.8) |

Over the whole run: draw calls per frame 604 → 603 on Vulkan; GPU 2.63 → 2.59 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 80.7 → 79.8 (-1%) | 0.95 → 0.97 (+2%) | 0.124 → 0.128 (+3%) | 0.183 → 0.199 (+8%) | 11.27 → 11.39 (+1%) | 32 → 35 (+9%) |
| Tower defense | 59.4 → 59.5 | 0.47 → 0.38 (-19%) | 0.049 → 0.050 (+2%) | 0.275 → 0.258 (-6%) | 13.76 → 13.76 | 44 → 48 (+9%) |
| Galcon | 59.3 → 59.4 | 1.02 → 0.99 (-2%) | 0.136 → 0.137 (+1%) | 0.352 → 0.330 (-6%) | 14.00 → 13.81 (-1%) | 35 → 34 (-5%) |
| Stress test | 39.5 → 39.9 (+1%) | 2.63 → 2.59 (-1%) | 0.317 → 0.310 (-2%) | 1.771 → 1.724 (-3%) | 22.45 → 22.29 (-1%) | 74 → 66 (-11%) |
| AlgoGame | 55.0 → 54.0 (-2%) | 2.06 → 2.04 (-1%) | 1.892 → 1.901 | 0.760 → 0.780 (+3%) | 14.58 → 14.88 (+2%) | 61 → 59 (-3%) |
| Light Room | 41.4 → 40.0 (-3%) | 3.61 → 4.01 (+11%) | 0.645 → 0.643 | 0.545 → 0.575 (+5%) | 22.26 → 23.11 (+4%) | 199 → 222 (+11%) |
| Town | 59.7 → 57.5 (-4%) | 2.68 → 3.30 (+23%) | 0.854 → 0.815 (-5%) | 0.156 → 0.172 (+11%) | 15.44 → 16.11 (+4%) | 5403 → 5317 (-2%) |

## 575962a — Describe the 3D world renderer in the architecture document

Step 6 of "Merging NME" in `docs/3D_TRANSITION.md`: the docs.

- `docs/ARCHITECTURE.md` has a section "6. The 3D world" with a diagram of its frame (`docs/diagrams/5-world-frame.svg`): the scene (prototypes and instances, shapes and materials, what goes to the GPU, the bricks, the CPU's queries), a frame of `world.draw` pass by pass, the shadows from maps, cost following size and the world's engine layer. "Where each step lives" has rows for the world.
- `docs/world/` stays as NME wrote it, as history; each design document opens with a note pointing to section 6, and the README's layout, repository and build sections (NME's standalone setup) are replaced by a short "Now" section that maps NME's paths onto the engine's.
- `CLAUDE.md` and `docs/3D_TRANSITION.md` point to the new section.
- Performance: not measured, since only documents changed.

## 46b1b73 — Make vfx looks' 3D shapes objects of the 3D world

Part 3 of step 5 of "Merging NME" in `docs/3D_TRANSITION.md`: shapes as world objects.

- Scenes: a prop can be a look's shape: `"shape": "look"`, `"look"` (as a material's), its box (`"center"`, `"size"`, `"yaw"`), `"scale"` (look units a metre, 1) and `"set"` (`look_shape` in `src/world/scene/looks.odin`). The look is a 3D shape, a float of `point3` (y up, the origin at the box's middle). To the CPU it is its box (collisions, picking, bounds); to the GPU shape kind 5, its record carrying the look's number, its scale and where its slots are in the planes buffer (`shape_pack`, `upload`, `Shape.look_first`; a world shape rewritten while running keeps its slots).
- Look language: `world_function(look, size, shape = true)` compiles a shape into `float dist(vec3 q)` through the shape codegen `march` uses (`is_shape_look`, `emit_shape`). `world_source(looks, space, block)` writes a set of looks into a namespace of its own with its own prelude (`vfx_materials` over the materials buffer, `look_color(index, base, p, px, time)`; `vfx_shapes` over the planes, `VFX_SHAPES` and `look_shape_dist(index, base, q)`), so both sets can share a shader.
- World shaders: every shader that includes `lib/scene.slang` includes `shapes.slang`, a stand-in that defines nothing (`src/world/shaders/shapes/`, on every shader's include path) or the scene's own in a generated folder (`gpu.set_shapes_folder`, set when the world opens; the shaders whose stand-in SPIR-V read it, 33, compile again at once). `shape_dist` and `shape_hit` sphere trace kind 5 inside its box (the bricks' distances, GI, the march, the raster outline, `scene_resolve`); the outline draws its box, meets the shape to a quarter of a pixel and hands `scene_resolve` its distance in the id's upper half, as the goblins' bodies do.
- Shadows: the sun's and the lamps' shape maps list a look's shape as a new entry (planes' number 255, `MAP_LOOK`: its box's rows, then its frame, its look and its half sizes), which `look_shape_met` traces along the light within the box's span; its box never closes a texel. Before this the column cast its box's shadow, and shadowed itself.
- Town: `scenes/town_looks.json` stands `src/shared/looks/column.look` (a twisted column with a melted ring and a bumpy skin) before the courtyard's north wall, `TOWN=column` (view `shape_column`). It costs about 0.6 ms of GPU time a frame at 1600×900 where it covers a tenth of the frame (alternate runs with and without it: 4.25 and 4.10 against 3.81 and 3.38 ms), at its own pixels: the outline 0.12 → 0.43 ms, `scene_resolve` 0.37 → 0.98 ms. Out of view it costs `scene_resolve` 0.02 to 0.05 ms.
- Editor: `--check` compiles every shape look of `src/shared/looks` into six shaders that meet shapes (`WORLD_SHAPE_SHADERS`, 3.3 s).
- Frames: scenes without shapes are unchanged: town's haze preset differs from the previous build's no more than two runs of that build differ from each other (0.383 against 0.376 levels on average). Every demo, tool and the editor type-check, also for Windows. Three of NME's shaders keep their CRLF line endings.
- Performance: no 2D demo's code changed. The GPU clock ran high in the first new run (Galcon 2.59 ms, the stress test 4.85, Breakout 1.97, against 0.95, 2.55 and 1.19 in the second); the second new run matches the second old one within 5% on every GPU column but Breakout's (Breakout 1.19 against 0.99 ms, matching the first old run's 1.18; Galcon 0.95 against 0.97, Light Room 3.66 against 3.66, the stress test 2.55 against 2.61, AlgoGame 2.23 against 2.33, town 2.71 against 2.72). Town's startup +33% is the first new run compiling the world's shaders again (12.3 s): their cache keys now include the stand-in's include path. The second new run starts in 5.70 s against the second old run's 5.63 s.

Measured alternately with 2a86ed8 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 76.5 | 13.19 / 18.56 / 33.71 | 5 | 1.58 | 96% | 42 | 0 (36 from manifest in 6–7 ms) |
| Tower defense | 59.2 | 16.71 / 21.87 / 33.88 | 1 | 0.61 | 90% | 52 | 0 (42 from manifest in 8–9 ms) |
| Galcon | 57.0 | 17.64 / 21.06 / 34.42 | 1 | 1.77 | 92% | 37 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 49.5 | 20.54 / 27.26 / 36.81 | 0 | 2.99 | 96% | 65 | 0 (24 from manifest in 4 ms) |
| Light Room | 39.0 | 24.87 / 35.83 / 57.91 | 1 | 3.88 | 98% | 209 | 0 (37 from manifest in 18 ms) |
| Town | 57.0 | 16.78 / 28.01 / 39.35 | 6 | 2.69 | 146% | 9020 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.82 ms, `brick_look` 0.60 ms; Tower defense: `terrain_look` 0.15 ms, `enemy_look` 0.12 ms; Galcon: `space_look` 1.26 ms, `planet_look` 0.43 ms; AlgoGame: `unless_hidden` 0.62 ms, `jelly_look` 0.58 ms, `light_splats_look` 0.57 ms; Light Room: `surface_buffer_look` 0.90 ms, `room_look` 0.56 ms, `object_gbuffer_look` 0.50 ms; Town: `land` 0.76 ms, `scene_shade_land` 0.45 ms, `upscale_blend` 0.23 ms.

Stress test, the average of two runs (step5c-old-1, step5c-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.1 | 20.9 (23.1) | 26.8 (35.5) |
| 2. animated | 800 | 11.8 | 26.2 (26.9) | 29.6 (37.3) |
| 3. movers and lights | 1,160 | 7.4 | 28.7 (28.3) | 32.0 (39.0) |
| 4. spawn churn | 1,160 | 0 | 30.3 (30.1) | 37.5 (44.4) |
| 5. double load | 1,860 | 17.9 | 31.8 (31.2) | 39.4 (39.4) |

Over the whole run: draw calls per frame 602 → 598 on Vulkan; GPU 3.20 → 3.70 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 79.4 → 76.5 (-4%) | 1.08 → 1.58 (+46%) | 0.126 → 0.124 (-1%) | 0.233 → 0.255 (+9%) | 11.38 → 11.85 (+4%) | 45 → 42 (-8%) |
| Tower defense | 59.1 → 59.2 | 0.42 → 0.61 (+45%) | 0.052 → 0.051 (-3%) | 0.303 → 0.306 (+1%) | 14.24 → 14.44 (+1%) | 55 → 52 (-4%) |
| Galcon | 57.6 → 57.0 (-1%) | 0.98 → 1.77 (+80%) | 0.139 → 0.137 (-2%) | 0.381 → 0.395 (+4%) | 15.28 → 15.34 | 44 → 37 (-17%) |
| Stress test | 36.0 → 36.8 (+2%) | 3.20 → 3.70 (+16%) | 0.328 → 0.308 (-6%) | 1.849 → 1.796 (-3%) | 24.75 → 24.29 (-2%) | 79 → 76 (-4%) |
| AlgoGame | 51.0 → 49.5 (-3%) | 2.56 → 2.99 (+17%) | 1.897 → 1.865 (-2%) | 0.863 → 0.946 (+9%) | 15.77 → 16.43 (+4%) | 72 → 65 (-10%) |
| Light Room | 39.0 → 39.0 | 4.27 → 3.88 (-9%) | 0.634 → 0.655 (+3%) | 0.590 → 0.582 (-1%) | 23.70 → 23.61 | 213 → 209 (-2%) |
| Town | 54.9 → 57.0 (+4%) | 2.71 → 2.69 (-1%) | 0.947 → 0.892 (-6%) | 0.164 → 0.161 (-2%) | 16.80 → 16.18 (-4%) | 6766 → 9020 (+33%) |

## 2a86ed8 — Draw vfx looks as materials of the 3D world, in a pass of their own

Part 2 of step 5 of "Merging NME" in `docs/3D_TRANSITION.md`: looks as world materials.

- Scenes: a material entry (scene or house file) can wear a look script in place of a library surface: `"look"` (a name in `src/shared/looks`, or a `.look` file from the file's folder), `"scale"` (look units a metre, 100) and `"set"` (its params: numbers, lists or `"#rrggbb"`), read by `src/world/scene/looks.odin`. Its blocks are a new kind, `surface.LOOK_KIND` (30): the look's number in the scene, the scale, a hash of its code (the far pictures' store tells looks apart by it), the material's colour, then the look's slots. The look file is noted for reloads. `src/shared/looks/brick.look` is the first: running-bond bricks in mortar, albedo only.
- Look language: `world_function(look, size)` compiles a look into a function of the point on a face, `vec4 color(vec2 p)`, constants baked in, its slots read through `LOOK_BLOCK(i)`; it turns down looks that need what a material doesn't have (depth, `lit_scene`, `layer_sample`, the camera nodes, the engine's 3D scene, `library_surface`, instances, `lights_3d`, data arrays). `world_source` writes a scene's looks into one Slang include: `glsl/world.glsl` (the screen header's uniforms as statics the caller sets; derivatives, textures and the sample mask stubbed by macros, undefined at the end), the prelude unchanged, each look in a namespace of its own and `look_color(index, p)`. Every other look's source is unchanged.
- World: `gpu.generated_folder` writes a generated file into a folder of the cache named by its hash, given to Slang as an include path (`compute_create`'s `include`, part of the SPIR-V's key, so a scene's looks compile once); `GENERATED_SOURCES` are left out of `all_shader_files`, and `check_shader` compiles one with a folder. The new pass `scene_faces_look.slang` runs after `scene_faces` where a scene has looks: per pixel of a look material, the point on the face as the face surfaces find it (x along the face, y up it, in the prototype's frame; a ball's or capsule's side unrolled), the look evaluated with the pixel's footprint as its pixel size, and its albedo (the look's sRGB colors over the material's colour by alpha) with the material's roughness written into `faces`, which `scene_shade` lights. The far pictures' painter runs it too. Not yet: relief, the ground, and the bounce light and far pictures' flat colours, which take the material's own colour.
- Town: `TOWN=bricks` (`scenes/town_looks.json`, the town by day) dresses the courtyard walls in `brick.look`. The pass costs 0.63 ms of GPU time a frame at 1600×900 with the wall over about half the frame (`scene_faces` 0.46 ms in the same frame).
- Editor: `--check` compiles every look of `src/shared/looks` into `scene_faces_look` (0.3 s). All 13 editor presets that don't read the camera compile into one include too (checked once, not kept).
- Frames: scenes without looks are unchanged: town's houses by day differ from the previous build's no more than two runs of that build differ from each other (0.27 against 0.28 levels on average). Every demo, tool and the editor type-check, also for Windows.
- Performance: no demo draws differently. The first new run matches the first old one within 4% on every GPU column (Breakout 0.93 against 0.97 ms, Galcon 0.91 against 0.94, Light Room 3.69 against 3.74, the stress test 2.54 against 2.60, AlgoGame 2.14 against 2.08, town 2.71 against 2.69); the second new run was at a low GPU clock (Galcon 2.61 ms, Breakout 2.27, the stress test 4.96, AlgoGame 3.80) and the second old one partly (Light Room 5.16, town 3.50), which makes the 2D demos' GPU columns 27–86% slower and their FPS a few percent lower, and town's and Light Room's slightly faster. Town's startup +35% is the first new run painting its far pictures again (4.2 s): the store's key holds a hash of `picture_paint.odin`, which this change edits; the second new run read them from the store (5.4 s).

Measured alternately with b18e5f2 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 76.5 | 13.08 / 17.27 / 27.37 | 1 | 1.60 | 96% | 34 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.5 | 16.71 / 18.86 / 26.11 | 0 | 0.60 | 88% | 44 | 0 (42 from manifest in 8 ms) |
| Galcon | 56.8 | 17.70 / 21.30 / 31.47 | 0 | 1.76 | 90% | 31 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 49.6 | 20.34 / 27.08 / 35.86 | 0 | 2.97 | 96% | 61 | 0 (24 from manifest in 4 ms) |
| Light Room | 38.8 | 25.85 / 34.51 / 51.02 | 0 | 4.36 | 98% | 203 | 0 (37 from manifest in 18 ms) |
| Town | 56.0 | 16.95 / 29.18 / 40.90 | 5 | 2.70 | 147% | 7507 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.83 ms, `brick_look` 0.61 ms; Tower defense: `terrain_look` 0.15 ms, `enemy_look` 0.12 ms; Galcon: `space_look` 1.25 ms, `planet_look` 0.42 ms; AlgoGame: `unless_hidden` 0.61 ms, `jelly_look` 0.58 ms, `light_splats_look` 0.55 ms; Light Room: `surface_buffer_look` 0.94 ms, `room_look` 0.62 ms, `object_gbuffer_look` 0.53 ms; Town: `land` 0.77 ms, `scene_shade_land` 0.44 ms, `upscale_blend` 0.22 ms.

Stress test, the average of two runs (step5b-old-1, step5b-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 11.7 | 20.7 (21.6) | 28.2 (27.0) |
| 2. animated | 800 | 11.7 | 25.4 (25.6) | 29.1 (30.6) |
| 3. movers and lights | 1,160 | 7.4 | 28.8 (27.5) | 33.6 (31.0) |
| 4. spawn churn | 1,160 | 0 | 30.2 (27.0) | 37.4 (35.3) |
| 5. double load | 1,860 | 17.9 | 32.6 (28.8) | 38.6 (34.7) |

Over the whole run: draw calls per frame 604 → 595 on Vulkan; GPU 2.56 → 3.75 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 77.0 → 76.5 (-1%) | 1.14 → 1.60 (+40%) | 0.126 → 0.123 (-2%) | 0.225 → 0.244 (+9%) | 11.77 → 11.90 (+1%) | 32 → 34 (+6%) |
| Tower defense | 58.6 → 59.5 (+2%) | 0.45 → 0.60 (+35%) | 0.052 → 0.053 (+3%) | 0.298 → 0.309 (+4%) | 14.17 → 14.08 (-1%) | 46 → 44 (-5%) |
| Galcon | 59.0 → 56.8 (-4%) | 0.95 → 1.76 (+86%) | 0.137 → 0.135 (-1%) | 0.373 → 0.374 | 14.59 → 15.02 (+3%) | 33 → 31 (-4%) |
| Stress test | 38.3 → 37.0 (-4%) | 2.56 → 3.75 (+46%) | 0.320 → 0.304 (-5%) | 1.790 → 1.776 (-1%) | 23.24 → 24.30 (+5%) | 70 → 68 (-3%) |
| AlgoGame | 52.8 → 49.6 (-6%) | 2.33 → 2.97 (+27%) | 1.887 → 1.921 (+2%) | 0.845 → 0.934 (+11%) | 15.22 → 16.33 (+7%) | 58 → 61 (+4%) |
| Light Room | 38.5 → 38.8 (+1%) | 4.45 → 4.36 (-2%) | 0.637 → 0.631 (-1%) | 0.620 → 0.602 (-3%) | 24.00 → 23.80 (-1%) | 199 → 203 (+2%) |
| Town | 57.0 → 56.0 (-2%) | 3.10 → 2.70 (-13%) | 0.859 → 0.889 (+3%) | 0.166 → 0.158 (-5%) | 16.23 → 16.50 (+2%) | 5544 → 7507 (+35%) |

## b18e5f2 — Draw the 3D world's face surfaces in looks and the editor

Part 1 of step 5 of "Merging NME" in `docs/3D_TRANSITION.md` (step 5 is now three parts: surfaces in looks, looks as world materials, shapes as world objects).

- Shared: the world's face surfaces (end grain, knob, planks, bars, glass, stones, limewash, shingles, setts) are picked and drawn by one dispatch, `face_surface`, moved from the world's `lib/faces.slang` into `src/shared/surface/faces.glsl`; it reads a material's blocks through `SURFACE_BLOCK(i)`, which each engine defines (the world: its materials buffer). `face_surface_of` takes the kinds as arguments, so a caller with constant kinds compiles only its surface. A material's blocks are packed by `surface_blocks` (`src/shared/surface/material.odin`), which the world's `faces.odin` now calls.
- Look language: `library_surface(kind, settings, base, p, normal, size, sun, view, footprint, seed, under)` draws a face surface on a box through that dispatch, its numbers from a param array laid out as the world's materials, and returns three parts of one call (`color`: albedo and roughness; `normal`: the normal bent by the relief and how much it lets the sun in; `through`: what glass lets through): a `LibraryCall` node, whose GLSL type is the struct `LibrarySurface`, and `LibraryPart` nodes. Only looks that use it get `LIBRARY_GLSL` (the shared surface files, embedded with `#load`, `faces.glsl` and `glsl/library.glsl`), so every other look's source is unchanged. Engine: `set_material_param_array`, for previews.
- Editor: opened on a surface's JSON (`odin run src/tools/editor -- src/shared/surface/planks.json`, `surface.odin`) it shows the surface on a box under a sun, from three quarters, with a slider for the color and for every number in the file; a slider writes its number into the text (`json_numbers` finds them, checked against the JSON parser on all 17 files), and ctrl+s saves the file the world reads. `--check` compiles the looks of the nine face surfaces.
- Frames: town's frames differ from the previous build's no more than two runs of that build differ from each other (the street and the candle-lit room by a few pixels, the houses by day and the sun on the fire by 0.3 levels on average). Breakout's frame is byte for byte the previous build's (one run of 7 diverged in play, not drawing: a different score). Every demo, tool and the editor type-check, also for Windows.
- Performance: no demo draws differently. The GPU's clock fell for the last run (old-2: Galcon 2.57 ms against 0.94–0.97 in the other three, Light Room 6.03 against 3.66–3.91), which makes every GPU column look 25–46% faster; the first old run and the two new ones agree. Town's startup -27% is the first old run compiling `scene_faces` again, whose cached SPIR-V was this change's.

Measured alternately with d8aebae in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 76.5 | 12.30 / 18.86 / 31.51 | 7 | 0.97 | 95% | 35 | 0 (36 from manifest in 6–7 ms) |
| Tower defense | 59.3 | 16.71 / 20.67 / 29.06 | 0 | 0.38 | 88% | 51 | 0 (42 from manifest in 8 ms) |
| Galcon | 59.0 | 16.70 / 21.20 / 38.69 | 2 | 0.95 | 90% | 41 | 0 (29 from manifest in 4–9 ms) |
| AlgoGame | 52.4 | 18.54 / 25.58 / 28.67 | 0 | 2.12 | 95% | 67 | 0 (24 from manifest in 4–8 ms) |
| Light Room | 39.2 | 24.65 / 35.11 / 49.81 | 1 | 3.74 | 97% | 210 | 0 (37 from manifest in 20–24 ms) |
| Town | 56.0 | 16.80 / 31.81 / 43.52 | 18 | 2.75 | 146% | 5559 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.51 ms, `brick_look` 0.38 ms; Tower defense: `terrain_look` 0.09 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.67 ms, `planet_look` 0.23 ms; AlgoGame: `unless_hidden` 0.42 ms, `light_splats_look` 0.41 ms, `jelly_look` 0.37 ms; Light Room: `surface_buffer_look` 0.86 ms, `room_look` 0.55 ms, `object_gbuffer_look` 0.48 ms; Town: `land` 0.77 ms, `scene_shade_land` 0.50 ms, `upscale_blend` 0.23 ms.

Stress test, the average of two runs (step5a-old-1, step5a-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.2 | 21.7 (20.7) | 26.3 (24.6) |
| 2. animated | 800 | 12.7 | 24.8 (27.0) | 32.2 (32.5) |
| 3. movers and lights | 1,160 | 7.4 | 28.3 (29.3) | 32.8 (33.0) |
| 4. spawn churn | 1,160 | 0 | 27.5 (30.7) | 34.3 (40.1) |
| 5. double load | 1,860 | 18.9 | 29.3 (32.6) | 37.1 (40.3) |

Over the whole run: draw calls per frame 596 → 603 on Vulkan; GPU 3.72 → 2.62 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 74.7 → 76.5 (+2%) | 1.11 → 0.97 (-12%) | 0.127 → 0.128 | 0.230 → 0.186 (-19%) | 12.20 → 11.88 (-3%) | 37 → 35 (-3%) |
| Tower defense | 59.4 → 59.3 | 0.61 → 0.38 (-39%) | 0.052 → 0.053 (+4%) | 0.320 → 0.284 (-11%) | 14.41 → 14.11 (-2%) | 48 → 51 (+6%) |
| Galcon | 56.6 → 59.0 (+4%) | 1.77 → 0.95 (-46%) | 0.140 → 0.141 | 0.410 → 0.376 (-9%) | 15.57 → 14.58 (-6%) | 37 → 41 (+12%) |
| Stress test | 36.3 → 38.0 (+5%) | 3.72 → 2.62 (-29%) | 0.312 → 0.326 (+4%) | 1.794 → 1.767 (-2%) | 24.73 → 23.42 (-5%) | 79 → 84 (+6%) |
| AlgoGame | 49.5 → 52.4 (+6%) | 2.98 → 2.12 (-29%) | 1.853 → 1.896 (+2%) | 0.938 → 0.786 (-16%) | 16.47 → 15.35 (-7%) | 74 → 67 (-9%) |
| Light Room | 37.3 → 39.2 (+5%) | 4.97 → 3.74 (-25%) | 0.640 → 0.648 (+1%) | 0.630 → 0.565 (-10%) | 24.80 → 23.51 (-5%) | 205 → 210 (+3%) |
| Town | 56.0 → 56.0 | 2.68 → 2.75 (+3%) | 0.887 → 0.887 | 0.155 → 0.163 (+5%) | 16.48 → 16.49 | 7612 → 5559 (-27%) |

## d8aebae — Draw the engine's layers over the 3D world with one AgX tone map

Step 4 of "Merging NME" in `docs/3D_TRANSITION.md`: the engine's layers and text over the world's picture, the world's depth for looks, and one tone map.

- Engine: a picture layer that is also a depth layer can carry its depth (`layer_picture_depth` in `vulkan.odin`): an R32F image of the distance each pixel shows along the layer camera's rays, written into the screen's depth image by `PICTURE_SHADER` as `vfx.depth` writes a look's, untested (`VkDepthMode.Replace`), so depth looks drawn after it hide behind the picture. `add_text` takes a `cell` width that sets each glyph in a cell of its own, centered (columns).
- Tone map: AgX everywhere. The engine's `set_layer_tone_map` draws the screen through Blender's AgX with the world's table (embedded with `#load`, read tetrahedrally as the world's `eye_apply.slang` does), in place of `(1 - e^(-x))^(1/2.2)`; `ToneCurve` and the exponential shader are gone. Measured with each curve on Light Room and town before choosing: the same cost (Light Room 6.16/6.33 ms of GPU time a frame with the exponential curve, 6.10/6.25 ms with AgX; town's `eye_apply` 0.19/0.17 against 0.18/0.19 ms), and better pictures with AgX (more contrast and fuller colors in Light Room; town's day not dulled and its fire's warm light kept).
- World: it puts its camera in the engine's camera slot 0 every frame, and with `world.share_depth` (`src/world/depth.odin`) a pass (`picture_distance.slang`) writes the frame's distances from the visibility buffer, which `frame_end` copies into the picture layer's depth: about 0.11 ms of GPU time at 1600×900, off unless asked for. Its text is engine texts on dark bands on `TEXT_LAYER` (`text.slang` is gone), so `NME_SHOT` pictures and films have no text and `ZSE_SHOT` frames do. Town's `TOWN="... looks"` stands three copies of the editor's `shapes_3d` look in the world, depth-clipped by it (`src/demos/town/looks.odin`).
- Light Room: its conversions between display values and light (`to_display`, `to_light`, for AlgoGame's colors in the deep and the lens) follow AgX's grey axis, as fitted polynomials (within 0.005 of the table forwards, 0.006 backwards between 0.01 and 0.97), and so does `glowing` on the CPU (`light_of_display`). AgX's toe is much darker than the old curve's, so the cave's murk is now given as the color it showed (`CAVE_MURK`); the rest of the deep, lit by its lights, is darker than before, and the corals' bright glows go whiter. `ROOM_TONE` is gone.
- Frames: Breakout's frame is byte for byte the previous commit's (the other 2D demos don't set a tone map either); Light Room's change with the curve. The validation layers report the same messages in town as before, none in Light Room.
- Performance: the GPU's clock moved through the session (Galcon 2.42, 2.44, 2.48 and then 1.00 ms in the last, old, run), which is all Galcon's, Breakout's and tower defense's GPU columns show. Light Room's GPU time was 6% and 2% above the old run beside it at the same clock (5.81 → 6.14, 3.48 → 3.54 ms): AgX's table lookups and the polynomial conversions. Town's `render` rose by about 0.1 ms (0.08 → 0.20) for drawing its text as engine texts, its GPU time about the same without its text pass. Breakout's startup +50% is noise: alone, three runs each started in 29–39 ms old and 29–32 ms new.

Measured alternately with dd4ae36 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 79.3 | 12.76 / 17.54 / 26.02 | 2 | 1.51 | 96% | 48 | 0 (36 from manifest in 11–23 ms) |
| Tower defense | 59.0 | 16.74 / 21.70 / 30.66 | 0 | 0.69 | 88% | 56 | 0 (42 from manifest in 8–24 ms) |
| Galcon | 54.5 | 18.52 / 22.26 / 36.84 | 0 | 2.46 | 93% | 36 | 0 (29 from manifest in 4–5 ms) |
| AlgoGame | 52.1 | 19.27 / 27.57 / 40.28 | 1 | 2.80 | 96% | 64 | 0 (24 from manifest in 4 ms) |
| Light Room | 39.1 | 25.50 / 35.09 / 53.62 | 2 | 4.84 | 98% | 218 | 0 (49–61 from manifest in 27–53 ms) |
| Town | 55.5 | 17.52 / 30.35 / 43.70 | 7 | 4.10 | 145% | 5369 | 2 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.78 ms, `brick_look` 0.58 ms; Tower defense: `terrain_look` 0.17 ms, `enemy_look` 0.14 ms; Galcon: `space_look` 1.75 ms, `planet_look` 0.59 ms; AlgoGame: `unless_hidden` 0.56 ms, `light_splats_look` 0.54 ms, `jelly_look` 0.54 ms; Light Room: `surface_buffer_look` 1.05 ms, `room_look` 0.68 ms, `object_gbuffer_look` 0.60 ms; Town: `land` 1.04 ms, `scene_shade_land` 0.61 ms, `upscale_blend` 0.42 ms.

Stress test, the average of two runs (step4-old-1, step4-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.3 | 20.3 (19.7) | 27.8 (24.3) |
| 2. animated | 800 | 11.9 | 27.2 (25.3) | 31.5 (31.4) |
| 3. movers and lights | 1,160 | 7.3 | 31.8 (27.4) | 45.8 (32.9) |
| 4. spawn churn | 1,160 | 0 | 27.1 (30.0) | 37.8 (36.5) |
| 5. double load | 1,860 | 18.5 | 26.4 (30.1) | 34.6 (39.4) |

Over the whole run: draw calls per frame 596 → 608 on Vulkan; GPU 3.64 → 3.28 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 77.3 → 79.3 (+3%) | 1.38 → 1.51 (+9%) | 0.125 → 0.118 (-5%) | 0.233 → 0.246 (+6%) | 11.79 → 11.50 (-3%) | 32 → 48 (+50%) |
| Tower defense | 59.4 → 59.0 (-1%) | 0.61 → 0.69 (+13%) | 0.049 → 0.050 (+1%) | 0.311 → 0.327 (+5%) | 14.05 → 14.26 (+1%) | 48 → 56 (+18%) |
| Galcon | 57.6 → 54.5 (-5%) | 1.71 → 2.46 (+44%) | 0.136 → 0.134 (-1%) | 0.356 → 0.416 (+17%) | 14.54 → 16.10 (+11%) | 35 → 36 (+5%) |
| Stress test | 38.3 → 38.2 | 3.64 → 3.28 (-10%) | 0.318 → 0.320 | 1.810 → 1.797 (-1%) | 23.38 → 23.30 | 78 → 91 (+17%) |
| AlgoGame | 52.8 → 52.1 (-1%) | 2.87 → 2.80 (-2%) | 1.865 → 1.866 | 0.909 → 0.909 | 15.36 → 15.52 (+1%) | 64 → 64 |
| Light Room | 39.4 → 39.1 (-1%) | 4.64 → 4.84 (+4%) | 0.631 → 0.626 (-1%) | 0.615 → 0.617 | 23.47 → 23.60 (+1%) | 189 → 218 (+15%) |
| Town | 55.8 → 55.5 (-1%) | 4.17 → 4.10 (-2%) | 0.764 → 0.820 (+7%) | 0.076 → 0.200 (+161%) | 16.90 → 16.84 | 5353 → 5369 |

## dd4ae36 — Compile the 3D world's Slang shaders in the engine's process

Step 3 of "Merging NME" in `docs/3D_TRANSITION.md`: the engine compiles the world's Slang shaders itself, and `editor --check` checks them.

- Engine: `vk_slang.odin` binds Slang's C API (the flake's `shader-slang`, now on the library paths too). `slang_open` makes a global session with GLSL enabled (13 world shaders `import glsl`); `slang_compile` takes a source and slangc's own arguments (`spProcessCommandLineArguments`) and returns the SPIR-V (the target's code: `spGetEntryPointCodeBlob` crashes on a request set up from arguments), the files Slang read and its diagnostics, in memory; `slang_close` destroys the session and, on Linux, trims glibc's arenas (`malloc_trim`), which kept 1.3 of 1.66 GB after 8 sessions closed (46 MB left). Odin links the library only into programs that call it, so the 2D demos don't load it.
- World: `src/world/gpu/shaders.odin` compiles through it instead of running `slangc` per shader (`slangc` and `ZSE_SLANGC` are gone), with a session per thread and at most `SHADER_THREADS` = 8 threads, since each session holds about 230 MB (on 20 cores: 8 threads 3.9 s and 2.1 GB, 20 threads 3.6 s and 4.7 GB, one 17.8 s). A cold cache compiles 178 shaders in 4.0 s instead of 180 in 11.6 s: a `slangc` process loaded Slang's core module every time (0.2 s of a tiny shader's 0.24 s). The cache key adds Slang's version (a new Slang used to keep stale SPIR-V), and the files a shader read are listed beside it (`<spv>.files`, in place of slangc's depfile). `all_shader_files` lists the sources that only compile with a value (`PARTS=2`) only through their rules, so the ten plain variants that always failed, and a second `wood_tile_draw`, aren't compiled.
- Editor: `--check` compiles every world shader afresh, in memory, after the look library (`check_shaders`, 178 in about 4 s), and fails with the logs of those that don't compile (a stray line in `lib/halves.slang` failed every shader that includes it).
- Frames: the SPIR-V is byte for byte slangc's (all 187 files of a cold cache compared), and so are the lists of files read, so the world draws the same frames; town, wood and surface_preview run. Every demo, tool and the editor type-check, also for Windows (linking needs Slang's `slang.lib`).
- Performance: no demo's drawing changed, and the 2D demos' programs are the same code. The GPU's clock fell through the session (Breakout 0.55 ms in the first old run, 2.23 ms in the last; Light Room 2.03 → 6.40 ms), which is all the GPU column shows. Tower defense's -14% FPS is one new run with 31 hitches; alone, alternately, it came to 58.5/59.2 FPS old and 59.0/59.2 new. Town's startup -32% is mostly the first old run compiling 41 shaders that were stale in the old build's cache (4.4 s with `slangc`); with warm caches the two start alike.

Measured alternately with 7eadd32 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 81.2 | 11.68 / 21.88 / 42.73 | 23 | 0.56 | 95% | 51 | 0 (36 from manifest in 19–23 ms) |
| Tower defense | 50.2 | 18.53 / 41.05 / 88.42 | 40 | 0.16 | 92% | 89 | 0 (42 from manifest in 22–29 ms) |
| Galcon | 55.6 | 17.01 / 28.35 / 50.59 | 7 | 0.64 | 94% | 50 | 0 (29 from manifest in 12–14 ms) |
| AlgoGame | 50.3 | 19.17 / 30.56 / 62.79 | 8 | 2.04 | 96% | 76 | 0 (24 from manifest in 9 ms) |
| Light Room | 37.5 | 25.79 / 37.27 / 71.70 | 3 | 3.38 | 98% | 228 | 0 (37 from manifest in 34–40 ms) |
| Town | 51.0 | 18.89 / 32.14 / 45.71 | 9 | 4.07 | 150% | 6918 | 0 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.30 ms, `brick_look` 0.21 ms; Tower defense: `tree_look` 0.04 ms, `boulder_look` 0.03 ms; Galcon: `space_look` 0.46 ms, `planet_look` 0.16 ms; AlgoGame: `light_splats_look` 0.51 ms, `unless_hidden` 0.45 ms, `jelly_look` 0.32 ms; Light Room: `surface_buffer_look` 0.75 ms, `room_look` 0.53 ms, `object_gbuffer_look` 0.43 ms; Town: `land` 0.90 ms, `scene_shade_land` 0.54 ms, `upscale_blend` 0.49 ms.

Stress test, the average of two runs (slang-old-1, slang-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 13.4 | 23.3 (22.7) | 28.8 (37.9) |
| 2. animated | 800 | 12.2 | 26.3 (27.7) | 32.4 (33.3) |
| 3. movers and lights | 1,160 | 8.1 | 27.7 (30.2) | 41.7 (49.2) |
| 4. spawn churn | 1,160 | 0 | 26.7 (32.7) | 35.5 (56.9) |
| 5. double load | 1,860 | 19.7 | 33.4 (32.3) | 51.1 (38.7) |

Over the whole run: draw calls per frame 601 → 600 on Vulkan; GPU 2.70 → 1.56 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 73.4 → 81.2 (+11%) | 1.39 → 0.56 (-60%) | 0.129 → 0.132 (+2%) | 0.533 → 0.170 (-68%) | 12.10 → 11.17 (-8%) | 51 → 51 |
| Tower defense | 58.3 → 50.2 (-14%) | 0.50 → 0.16 (-68%) | 0.056 → 0.067 (+21%) | 0.290 → 0.262 (-10%) | 14.74 → 17.98 (+22%) | 62 → 89 (+45%) |
| Galcon | 55.9 → 55.6 | 1.56 → 0.64 (-59%) | 0.149 → 0.158 (+6%) | 0.359 → 0.317 (-12%) | 15.56 → 16.03 (+3%) | 44 → 50 (+13%) |
| Stress test | 34.8 → 36.0 (+4%) | 2.70 → 1.56 (-42%) | 0.347 → 0.355 (+2%) | 1.873 → 1.857 (-1%) | 25.68 → 24.68 (-4%) | 80 → 96 (+19%) |
| AlgoGame | 48.3 → 50.3 (+4%) | 2.35 → 2.04 (-13%) | 1.975 → 1.987 (+1%) | 0.910 → 0.771 (-15%) | 16.77 → 16.05 (-4%) | 72 → 76 (+5%) |
| Light Room | 35.8 → 37.5 (+5%) | 4.22 → 3.38 (-20%) | 0.675 → 0.661 (-2%) | 0.661 → 0.581 (-12%) | 25.88 → 24.63 (-5%) | 225 → 228 (+1%) |
| Town | 50.0 → 51.0 (+2%) | 4.06 → 4.07 | 0.880 → 0.857 (-3%) | 0.086 → 0.083 (-3%) | 18.82 → 18.44 (-2%) | 10220 → 6918 (-32%) |

## 7eadd32 — Merge NME's 3D world onto the engine's window and device

NME ("No Mesh Engine"), the 3D-only engine that branched off an older ZSE, is merged in as the engine's 3D world renderer: steps 1 and 2 of "Merging NME" in `docs/3D_TRANSITION.md`, which lists what is left.

- Code: NME's engine layer is `src/world/gpu` (`package gpu`), its world, scenes and terrain `src/world`, `src/world/scene`, `src/world/land`, the shading model, sky, shapes and generators shared with its shaders `src/shared`, its Slang shaders `src/world/shaders`, the AgX tables `src/world/data`, its scene files `scenes/` and its documents `docs/world/`. Its demos are `src/demos/town` (with run_town.bat's presets as `TOWN=`, `presets.odin`), `wood` and `terrain`, its tools `src/tools/surface_preview`, `world_count` and `world_far`. The shaders are compiled at startup by `slangc` into the user's cache (`src/world/gpu/shaders.odin`, `SHADER_RULES`), beside the sky tables and the store of far pictures.
- Engine: the world runs on the engine's window, device and frame. `InitOptions.device` (`DeviceHooks`) lets a program turn GPUs down and ask for features and extensions (`DeviceRequest`); `pick_device` also requires a queue family with compute. `run` is now `begin_frame`, the update and `end_frame`, then `close_context`, for programs with their own loop; `vulkan_context` and `vulkan_frame` hand out the device and the frame's command buffer; picture layers (`set_layer_picture`, `layer_picture`) take an image written by the program and draw it over the virtual screen; `gpu_pass` adds the world's compute passes to the profiler as `<pass> (gpu pass)` rows. The world's `frame_begin`/`frame_end` wrap the engine's frame, record its passes into the engine's command buffer and blit its picture onto layer 0, so `ZSE_SHOT`, `ZSE_FIXED_DT`, `ZSE_PROFILE_SECONDS`, `ZSE_AUTOPLAY`, `ZSE_GPU` and `ZSE_VALIDATE` work for it. Its swapchain, frames in flight and late-start Vsync are gone (`NME_VSYNC=late` is plain Vsync for now). Town plays itself under autoplay (`hills forest auto`, without sound) and is in `benchmark.py`, which skips demos a `--root` checkout doesn't have.
- Toolchain: the flake's nixpkgs moved to 2026-12-29 for Odin dev-2026-12 (dev-2026-07's LLVM 18 crashed compiling town), shaderc 2026.1, and `shader-slang` for `slangc`. `stbi.write_png`'s stride is now a `ptrdiff_t`.
- Formatting: all of NME's Odin code (about 130 files) was formatted with odinfmt for the first time, which makes most of its diff layout; three one-line `do` statements that the new odinfmt breaks were rewritten with braces or a named struct.
- Fixes on the way: wood bound null pipelines without `NME_W_TREE` (its grass map is made only for the new meadow), which crashed on the NVIDIA driver; wood and terrain's walk take `NME_SHOT`.
- Frames: the merged world draws NME's frames (street and maze identical, town, the sun and fire scenes within NME's own run-to-run differences; on the engine's device street's shot differs from NME's in 2 pixels), and `ZSE_SHOT` is the world's picture pixel for pixel. Breakout's frame is the same as 9e132ab's, Light Room's within its run-to-run differences. Validation reports only the messages NME's own build has (a depth image used before its first transition, an R16_UINT image sampled linearly through an R32ui view). Every demo, tool and the editor type-check, also for Windows; `editor --check` passes.
- Performance: the existing demos' code is unchanged apart from the frame split, and their numbers are within the session's noise: GPU times moved both ways (Light Room -9%, AlgoGame +5%), and Breakout's +10% came to 0.42 → 0.44 and 0.55 → 0.56 ms in an A/B of Breakout alone (both builds draw the same SPIR-V, the cache being keyed by source). `render` and `update` are a little lower under the new compiler. Town, at 1280×720 under Xvfb, holds 58 FPS on 1.35 ms of GPU work (`land` 0.38 ms, `scene_shade_land` 0.22 ms), its hitches being present stalls; its 6.3 s startup is the world's opening (scene, sky tables, far pictures), and its shaders, compiled by `slangc`, aren't counted in the shader column.

Measured alternately with 9e132ab in one session (old, new, new, old); town only in the new runs.

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 81.5 | 11.95 / 18.52 / 31.18 | 6 | 0.63 | 95% | 53 | 0 (36 from manifest in 18–19 ms) |
| Tower defense | 59.4 | 16.69 / 20.77 / 33.64 | 1 | 0.17 | 86% | 60 | 0 (42 from manifest in 9–18 ms) |
| Galcon | 58.7 | 16.68 / 22.57 / 34.54 | 2 | 0.59 | 90% | 46 | 0 (29 from manifest in 5–12 ms) |
| AlgoGame | 52.5 | 18.72 / 26.61 / 33.10 | 0 | 1.44 | 95% | 79 | 0 (24 from manifest in 4–9 ms) |
| Light Room | 38.6 | 25.48 / 34.31 / 44.82 | 0 | 2.20 | 97% | 252 | 0 (37–52 from manifest in 23–30 ms) |
| Town | 58.0 | 16.58 / 28.21 / 43.32 | 13 | 1.35 | 159% | 6287 | 0 |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.33 ms, `brick_look` 0.23 ms; Tower defense: `tree_look` 0.04 ms, `boulder_look` 0.03 ms; Galcon: `space_look` 0.42 ms, `planet_look` 0.14 ms; AlgoGame: `light_splats_look` 0.36 ms, `unless_hidden` 0.34 ms, `jelly_look` 0.24 ms; Light Room: `surface_buffer_look` 0.45 ms, `room_look` 0.35 ms, `object_gbuffer_look` 0.28 ms; Town: `land` 0.38 ms, `scene_shade_land` 0.22 ms.

Stress test, the average of two runs (nme-old-1, nme-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 13.7 | 22.9 (23.7) | 27.5 (31.9) |
| 2. animated | 800 | 12.6 | 25.0 (26.1) | 30.5 (32.4) |
| 3. movers and lights | 1,160 | 8.6 | 26.2 (26.8) | 31.5 (33.0) |
| 4. spawn churn | 1,160 | 0 | 27.0 (27.9) | 33.8 (33.8) |
| 5. double load | 1,860 | 21.8 | 28.9 (31.3) | 34.7 (38.2) |

Over the whole run: draw calls per frame 605 → 606 on Vulkan; GPU 1.54 → 1.57 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 79.0 → 81.5 (+3%) | 0.57 → 0.63 (+10%) | 0.159 → 0.141 (-11%) | 0.293 → 0.177 (-40%) | 11.13 → 11.04 (-1%) | 44 → 53 (+19%) |
| Tower defense | 58.9 → 59.4 (+1%) | 0.18 → 0.17 (-4%) | 0.066 → 0.059 (-9%) | 0.252 → 0.231 (-8%) | 14.03 → 13.97 | 66 → 60 (-8%) |
| Galcon | 58.6 → 58.7 | 0.58 → 0.59 (+1%) | 0.203 → 0.149 (-26%) | 0.309 → 0.298 (-3%) | 14.44 → 14.51 | 44 → 46 (+4%) |
| Stress test | 36.8 → 38.2 (+4%) | 1.54 → 1.57 (+2%) | 0.418 → 0.361 (-14%) | 2.236 → 1.841 (-18%) | 23.58 → 23.12 (-2%) | 89 → 91 (+3%) |
| AlgoGame | 51.2 → 52.5 (+2%) | 1.36 → 1.44 (+5%) | 2.189 → 2.073 (-5%) | 0.722 → 0.702 (-3%) | 15.26 → 15.21 | 94 → 79 (-15%) |
| Light Room | 37.8 → 38.6 (+2%) | 2.43 → 2.20 (-9%) | 0.786 → 0.708 (-10%) | 0.600 → 0.577 (-4%) | 23.99 → 23.74 (-1%) | 272 → 252 (-8%) |

## 9e132ab — Shade Light Room's letters from the G-buffer

Light Room's logo letters join the deferred G-buffer and take their shadows and occlusion from the surface buffer, as the room and the objects do (phase 3 of `docs/3D_TRANSITION.md`).

- Engine: `vfx.scene_shape`'s `skip` can be a `[2]f32`, a run of objects (first, last) left out of the scene's distance; `scene.glsl`'s `scene_SCENE` takes an `ivec2`, and a float skip becomes `ivec2(int(skip))`.
- Light Room: under deferred shading each letter is also drawn into the G-buffer (`letter_gbuffer_look`): its smooth normal, octahedrally encoded (`oct_encode`), in place of the motion, its distance and its key, `LETTER_KEY` (-1000) - its number, below 0.5 so the temporal layer takes it to stand still. `surface_buffer_look` decodes the normal for letter pixels, traces all four lights for them and leaves out the letter's own proxies in the scene, for its shadows and its occlusion (param array `letter_skip`, the first and last of their scene numbers per letter, set in `update_scene`). `logo_look` then reads its distance and normal from the G-buffer and its shadows and occlusion through `surface_values`, in place of finding its nearest tube again and tracing its six nearest neighbor capsules (the neighbor lists are now set only on the forward path). The cables stay forward: they have no shadows, are a pixel or two wide, which the half-resolution surface buffer can't resolve, and their cost is finding the nearest of their segments.
- GPU: the whole session ran on a low, unsteady clock (Light Room's `room_look`, which the change doesn't touch, 0.80–0.87 ms against about 0.5 ms in the last entry), and the 2D demos' differences below (Breakout's first new run at 0.93 ms, the others 1.9–2.3 ms) are the clock, not their code, which is unchanged. Light Room's four runs agree: `logo_look` 0.97/0.98 → 0.30/0.28 ms, for 0.25 ms of `letter_gbuffer_look`, about 0.06 ms more `surface_buffer_look` and 0.05 ms more `object_gbuffer_look` (its depth tests against the letters), so Light Room 6.26 → 5.76 ms. In an A/B of Light Room alone on a normal clock the letters came to about 0.14 ms less (`logo_look` 0.49 → 0.15 ms).
- Frames: the forward paths (`ROOM_DEFERRED=off`, `ROOM_AA=msaa|off`, `ROOM_TEMPORAL=off`, the reflection) are the same as 80ac97d's. The deferred frames differ from 80ac97d's in 201 pixels of scene 1, all on the letters: the yellow light beyond the E no longer catches the right edges of the Z and the S, which the other letters now shadow (with the exact letter capsules in the scene in place of the proxies the same highlights go, so the shadow is real; the six nearest capsules missed it). The flood and the deep are unchanged. No validation messages, with shadows, occlusion or both off, `ROOM_AO=full`, haze, reflections, motion or depth off, `ROOM_AA=msaa|off` and `ROOM_TEMPORAL=off` too; `editor --check` passes (its library test calls the scene with an `ivec2` skip), and every demo and the editor type-check, also for Windows.

Measured alternately with 80ac97d in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 79.6 | 12.64 / 16.92 / 23.12 | 0 | 1.43 | 97% | 32 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.6 | 16.74 / 18.53 / 30.04 | 0 | 0.62 | 88% | 53 | 0 (42 from manifest in 8–16 ms) |
| Galcon | 57.5 | 17.41 / 23.04 / 29.24 | 0 | 1.73 | 90% | 30 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 49.4 | 20.79 / 28.94 / 42.92 | 1 | 3.37 | 97% | 67 | 0 (24 from manifest in 4 ms) |
| Light Room | 36.7 | 28.24 / 35.84 / 50.16 | 0 | 5.76 | 98% | 214 | 0 (37 from manifest in 18 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.74 ms, `brick_look` 0.55 ms; Tower defense: `terrain_look` 0.15 ms, `enemy_look` 0.12 ms; Galcon: `space_look` 1.23 ms, `planet_look` 0.42 ms; AlgoGame: `jelly_look` 0.69 ms, `unless_hidden` 0.69 ms, `light_splats_look` 0.62 ms; Light Room: `surface_buffer_look` 1.26 ms, `room_look` 0.81 ms, `object_gbuffer_look` 0.73 ms.

Stress test, the average of two runs (lg-old-1, lg-old-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.9 | 20.1 (20.9) | 23.4 (27.8) |
| 2. animated | 800 | 12.3 | 25.7 (28.7) | 32.3 (33.2) |
| 3. movers and lights | 1,160 | 8.4 | 27.9 (32.8) | 33.2 (42.1) |
| 4. spawn churn | 1,160 | 0 | 32.2 (35.2) | 40.9 (39.0) |
| 5. double load | 1,860 | 18.9 | 31.7 (38.4) | 39.4 (47.0) |

Over the whole run: draw calls per frame 586 → 594 on Vulkan; GPU 5.50 → 3.92 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 70.4 → 79.6 (+13%) | 2.28 → 1.43 (-37%) | 0.134 → 0.132 (-2%) | 0.287 → 0.191 (-34%) | 12.79 → 11.41 (-11%) | 33 → 32 (-3%) |
| Tower defense | 58.3 → 59.6 (+2%) | 0.79 → 0.62 (-22%) | 0.056 → 0.052 (-7%) | 0.360 → 0.315 (-13%) | 14.79 → 13.90 (-6%) | 46 → 53 (+16%) |
| Galcon | 53.7 → 57.5 (+7%) | 2.43 → 1.73 (-29%) | 0.165 → 0.159 (-3%) | 0.414 → 0.362 (-13%) | 16.24 → 14.71 (-9%) | 32 → 30 (-6%) |
| Stress test | 32.8 → 37.0 (+13%) | 5.50 → 3.92 (-29%) | 0.341 → 0.336 (-1%) | 2.138 → 2.053 (-4%) | 27.07 → 23.85 (-12%) | 68 → 67 (-1%) |
| AlgoGame | 46.5 → 49.4 (+6%) | 3.81 → 3.37 (-11%) | 1.977 → 1.978 | 1.094 → 1.016 (-7%) | 17.33 → 16.29 (-6%) | 70 → 67 (-4%) |
| Light Room | 35.0 → 36.7 (+5%) | 6.26 → 5.76 (-8%) | 0.710 → 0.695 (-2%) | 0.694 → 0.667 (-4%) | 26.26 → 25.07 (-5%) | 224 → 214 (-4%) |

## 80ac97d — Defer the shading of Light Room's objects

Light Room shades its objects from a full-resolution G-buffer under temporal anti-aliasing (phase 3 of `docs/3D_TRANSITION.md`, design decision (b)), built from the engine's buffer layers; the engine is unchanged.

- Light Room: the objects' G-buffer is drawn at full resolution (motion, distance, and a key per object, `object_key`: its number in the scene + 1, or -1 - its index outside the scene, so that every object has its own; the record's material w carries it), and `object_look` marches nothing (`object_hit(deferred)`): each pixel takes the distance from the G-buffer and only the object whose key it holds shades it. One half-resolution 32-bit float surface buffer with a history (`surface_buffer_look`, on `LAYER_OBJECT_SHADOWS`) replaces the room's shadow buffer and the objects': it traces the shadows of whatever each pixel shows, room or object, two lights a frame as before (the room's only while it is shown, param `room_on`), and probes the objects' occlusion, moved out of the G-buffer; it stores the lights packed two to a channel (`pack2`: 32-bit floats aren't filtered, so `surface_history` reads the history bilinearly by hand), the surface's key with its occlusion, and its distance. The room and the objects read their shadows from the buffer pixels holding the same surface at about the same distance (`surface_values`). `ROOM_DEFERRED=off`, `ROOM_AA=msaa|off`, `ROOM_TEMPORAL=off` and the floor's reflection keep the forward path, whose frames are the same as 761ad8f's.
- GPU: in an A/B with `ROOM_DEFERRED=off`, the passes it replaces cost 2.10 ms and the new ones 1.97 ms (the surface buffer 0.71 against 0.57 + 0.36, the G-buffer 0.42 against 0.23, `object_look` 0.31 against 0.45, `room_look` 0.53 against 0.49), and Light Room 3.81/3.66 → 3.61/3.64 ms. In the runs below the looks it changes come to 2.97 and 2.98 ms in the old runs and 2.83 ms in the second new one; the first new one (4.16 ms) ran on a slower GPU clock (`logo_look`, which the change doesn't touch, 0.60 ms against 0.53–0.56), so the table's 3.85 → 3.93 is the clock. `cables_look` reads about 0.08 ms more in every deferred run, though nothing of the cables changed: the GPU timestamps around it take in the end of the objects' pass before it. Light Room has little overdraw, so lighting each pixel once saves little by itself: the gain is each object marched once per pixel instead of twice, and each half-resolution pixel's shadows traced once. Startup 230 → 249 ms: the first new run compiled the new shaders.
- Frames: Light Room differs from 761ad8f by 0.18 channel values on average in scene 1, 0.02 in the flood and 0.01 in the deep (the objects' outlines, and shadows sampled at the full-resolution surfaces). No validation messages, with shadows, occlusion or both off, haze, `ROOM_AA=msaa|off` and `ROOM_TEMPORAL=off` too; `editor --check` passes, and every demo and the editor type-check, also for Windows. The other demos' code is unchanged.

Measured alternately with 761ad8f in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 84.0 | 11.22 / 16.73 / 30.11 | 5 | 0.93 | 96% | 38 | 0 (36 from manifest in 6–7 ms) |
| Tower defense | 59.5 | 16.78 / 18.44 / 31.40 | 0 | 0.38 | 86% | 51 | 0 (42 from manifest in 8–11 ms) |
| Galcon | 59.5 | 16.76 / 19.51 / 31.18 | 0 | 0.98 | 86% | 32 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 54.5 | 18.26 / 24.36 / 37.03 | 1 | 2.32 | 97% | 71 | 0 (24 from manifest in 4 ms) |
| Light Room | 40.9 | 23.68 / 33.36 / 39.72 | 0 | 3.93 | 98% | 249 | 0–2 (66–70 from manifest in 37–41 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.48 ms, `brick_look` 0.36 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.69 ms, `planet_look` 0.23 ms; AlgoGame: `unless_hidden` 0.47 ms, `light_splats_look` 0.44 ms, `jelly_look` 0.42 ms; Light Room: `surface_buffer_look` 0.73 ms, `logo_look` 0.56 ms, `room_look` 0.55 ms.

Stress test, the average of two runs (dfprev-1, dfprev-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.5 | 20.4 (20.2) | 24.5 (23.7) |
| 2. animated | 800 | 12.3 | 24.0 (23.8) | 28.7 (27.8) |
| 3. movers and lights | 1,160 | 8.4 | 25.9 (25.9) | 31.0 (30.3) |
| 4. spawn churn | 1,160 | 0 | 26.1 (26.2) | 32.7 (32.4) |
| 5. double load | 1,860 | 19.0 | 27.7 (28.6) | 34.1 (34.8) |

Over the whole run: draw calls per frame 601 → 602 on Vulkan; GPU 2.51 → 2.54 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 84.2 → 84.0 | 0.93 → 0.93 | 0.132 → 0.135 (+2%) | 0.172 → 0.171 | 10.70 → 10.74 | 37 → 38 (+3%) |
| Tower defense | 59.5 → 59.5 | 0.39 → 0.38 (-3%) | 0.054 → 0.053 (-2%) | 0.286 → 0.276 (-3%) | 13.43 → 13.50 (+1%) | 55 → 51 (-6%) |
| Galcon | 59.4 → 59.5 | 1.01 → 0.98 (-3%) | 0.161 → 0.163 (+1%) | 0.347 → 0.328 (-6%) | 13.71 → 13.48 (-2%) | 37 → 32 (-16%) |
| Stress test | 40.2 → 40.1 | 2.51 → 2.54 (+1%) | 0.339 → 0.343 (+1%) | 2.005 → 1.985 (-1%) | 21.65 → 21.77 (+1%) | 70 → 72 (+3%) |
| AlgoGame | 53.6 → 54.5 (+2%) | 2.41 → 2.32 (-4%) | 1.951 → 1.992 (+2%) | 0.846 → 0.818 (-3%) | 14.85 → 14.53 (-2%) | 75 → 71 (-5%) |
| Light Room | 41.0 → 40.9 | 3.85 → 3.93 (+2%) | 0.699 → 0.688 (-2%) | 0.569 → 0.555 (-2%) | 22.30 → 22.37 | 230 → 249 (+8%) |

## 761ad8f — Probe Light Room's object occlusion in their G-buffer

The objects' ambient occlusion (5 probes of the scene's exact shapes along the normal) moves from every pixel of every object's quad at full resolution into the objects' half-resolution G-buffer (phase 3 of `docs/3D_TRANSITION.md`).

- Light Room: `object_gbuffer_look` probes it and stores it in the fraction of the object's number (number + 1 + occlusion × `GBUFFER_OCCLUSION`, 0.45, so the number still rounds to itself and the temporal layer still tells set pixels by a > 0.5). `object_look` reads it back with its shadows (`buffered_shadows` became `buffered_surface`), from the four buffer pixels that hold the same object at about the same distance; the floor's contact darkening stays per pixel. `ROOM_AO=full` probes it per pixel as before (`Effects.buffered_occlusion`).
- GPU: `object_look` 0.65 → 0.44–0.46 ms, `object_gbuffer_look` 0.16 → 0.21–0.22 ms (overlapping quads all probe there, since writing depth from the shader rules out early depth tests). Light Room 3.92 → 3.84–3.88 ms against the first old run; the second old run (5.66 ms) ran on a slower GPU clock throughout (`shadow_buffer_look`, which the change doesn't touch, 0.76 ms against 0.55), so the table's 4.79 → 3.86 overstates the gain. An A/B against `ROOM_AO=full` on one clock gave 3.79 → 3.69 ms (the objects and their G-buffer 0.79 → 0.65 ms). The other demos' differences are the GPU clock (tower defense: 0.37, 0.38 / 0.38, 0.63 ms); their code and frames are unchanged.
- Frames: against `ROOM_AO=full`, 0.01 channel values on average (at most 6) in scene 1, 0.00 in the flood and the deep; the occlusion as a whole changes scene 1 by 1.02. No validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows.

Measured alternately with 6397da4 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 78.6 | 12.18 / 17.65 / 24.53 | 0 | 0.97 | 96% | 33 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.5 | 16.73 / 18.98 / 46.04 | 1 | 0.51 | 88% | 45 | 0 (42 from manifest in 8 ms) |
| Galcon | 59.5 | 16.74 / 18.85 / 30.09 | 0 | 1.03 | 89% | 30 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 53.5 | 18.35 / 24.29 / 30.82 | 0 | 2.16 | 96% | 70 | 0 (24 from manifest in 4 ms) |
| Light Room | 41.0 | 23.71 / 33.47 / 37.61 | 0 | 3.86 | 98% | 227 | 0 (43 from manifest in 24 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.49 ms, `brick_look` 0.37 ms; Tower defense: `terrain_look` 0.13 ms, `enemy_look` 0.10 ms; Galcon: `space_look` 0.73 ms, `planet_look` 0.25 ms; AlgoGame: `unless_hidden` 0.44 ms, `light_splats_look` 0.42 ms, `jelly_look` 0.38 ms; Light Room: `shadow_buffer_look` 0.57 ms, `logo_look` 0.54 ms, `room_look` 0.49 ms.

Stress test, the average of two runs (aoprev-1, aoprev-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.8 | 20.4 (20.9) | 23.0 (26.0) |
| 2. animated | 800 | 12.2 | 24.7 (24.6) | 28.0 (28.2) |
| 3. movers and lights | 1,160 | 8.0 | 24.8 (27.9) | 29.6 (35.6) |
| 4. spawn churn | 1,160 | 0 | 27.4 (27.8) | 33.0 (36.1) |
| 5. double load | 1,860 | 19.2 | 28.9 (28.4) | 37.2 (34.7) |

Over the whole run: draw calls per frame 601 → 600 on Vulkan; GPU 2.47 → 2.56 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 81.8 → 78.6 (-4%) | 1.00 → 0.97 (-4%) | 0.132 → 0.135 (+2%) | 0.192 → 0.185 (-3%) | 11.01 → 11.42 (+4%) | 31 → 33 (+5%) |
| Tower defense | 59.5 → 59.5 | 0.37 → 0.51 (+35%) | 0.054 → 0.054 | 0.272 → 0.299 (+10%) | 13.79 → 13.94 (+1%) | 45 → 45 (-1%) |
| Galcon | 58.6 → 59.5 (+2%) | 0.97 → 1.03 (+7%) | 0.167 → 0.177 (+6%) | 0.367 → 0.378 (+3%) | 14.36 → 13.94 (-3%) | 31 → 30 (-3%) |
| Stress test | 38.4 → 39.5 (+3%) | 2.47 → 2.56 (+4%) | 0.350 → 0.343 (-2%) | 2.069 → 2.014 (-3%) | 22.71 → 22.12 (-3%) | 65 → 67 (+3%) |
| AlgoGame | 53.5 → 53.5 | 2.12 → 2.16 (+2%) | 1.982 → 2.002 (+1%) | 0.793 → 0.790 | 14.79 → 14.78 | 68 → 70 (+2%) |
| Light Room | 39.2 → 41.0 (+4%) | 4.79 → 3.86 (-19%) | 0.689 → 0.694 (+1%) | 0.609 → 0.568 (-7%) | 23.39 → 22.34 (-5%) | 225 → 227 (+1%) |

## 6397da4 — Follow Light Room's moving objects in the temporal anti-aliasing

The temporal layer learns how objects that move on their own moved (`docs/3D_TRANSITION.md`, blocker 9), so the turning and tumbling objects in Light Room keep their detail instead of having their history clamped away.

- Engine: `set_layer_temporal(z, weight, motion)` takes an optional buffer layer below it that holds, per pixel, the point's screen motion as drawn (rg: its previous screen position minus the drawn one, jitter included), its distance along the ray (b) and a > 0.5 where set. The resolve (`TEMPORAL_SHADER`, its motion texture at the new descriptor binding 6, `u_motion_on` in the push constants) blends the motion of the four buffer pixels around a pixel whose distance matches its depth, with bilinear weights, and reprojects the rest as standing still, as before. Buffer layers can be 32-bit float (`set_layer_buffer(z, divisor, float32 = true)`, `gfx_load_target(..., float32)`): read unfiltered, and drawn only unblended, since the pipeline turns blending off for that format; the pipeline key now carries the target's format instead of a half-float flag.
- Light Room: the objects' half-resolution G-buffer becomes 32-bit float and holds the motion, the ray's distance and the object's number (`object_gbuffer_look`: the point carried back with its object, `carried_back`, through the last frame's camera, `vfx.previous_screen`), and it is the temporal layer's motion buffer. The objects' light masks moved from the G-buffer into their scene records (the first row's w), so `object_shadow_look` reads them with `fx.scene_record4`. `ROOM_MOTION=off` turns the motion off.
- GPU: Light Room 3.79 → 3.92 ms in the runs below; an A/B earlier in the session gave 3.80 → 3.86 and 4.35 → 4.42 ms. All of it is `object_gbuffer_look`, 0.08 → 0.15–0.17 ms. The other demos' rows differ by the GPU clock: the second new run was slow throughout (AlgoGame 3.79 ms, the stress test 3.99), while the first matched the old runs (AlgoGame 2.12 against 2.09 and 2.15, the stress test 2.56 against 2.52 and 2.62), and their code and frames are unchanged. Tried and dropped: the motion in a pass of its own, 0.15 ms at half resolution and 0.075 ms at quarter resolution (and softer).
- Frames: against a supersampled reference of scene 1 (2560×1440 without anti-aliasing, scaled down), the error over the tumbling cylinder falls from 0.012 to 0.005 (RMSE), and objects standing still have no motion. No validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows. The other demos draw the same frames (the stress test's differ only in its frame-time text).

Measured alternately with d014300 in one session (old, new, new, old).

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 80.1 | 11.77 / 16.45 / 264.15 | 2 | 0.96 | 96% | 43 | 0 (36 from manifest in 6 ms) |
| Tower defense | 58.9 | 16.79 / 20.48 / 70.38 | 1 | 0.41 | 88% | 58 | 0 (42 from manifest in 8 ms) |
| Galcon | 56.2 | 17.81 / 23.95 / 31.08 | 0 | 1.71 | 91% | 38 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 49.5 | 20.67 / 26.26 / 33.30 | 0 | 2.96 | 96% | 79 | 0 (24 from manifest in 4 ms) |
| Light Room | 40.4 | 24.03 / 33.39 / 40.78 | 0 | 3.92 | 98% | 236 | 0 (39 from manifest in 19–20 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.50 ms, `brick_look` 0.37 ms; Tower defense: `terrain_look` 0.11 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 1.21 ms, `planet_look` 0.41 ms; AlgoGame: `unless_hidden` 0.59 ms, `jelly_look` 0.57 ms, `light_splats_look` 0.57 ms; Light Room: `object_look` 0.66 ms, `shadow_buffer_look` 0.56 ms, `logo_look` 0.54 ms.

Stress test, the average of two runs (mvprev-1, mvprev-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.7 | 20.6 (21.2) | 26.0 (25.0) |
| 2. animated | 800 | 12.3 | 25.8 (24.9) | 31.6 (27.9) |
| 3. movers and lights | 1,160 | 8.2 | 27.4 (26.6) | 36.0 (30.7) |
| 4. spawn churn | 1,160 | 0 | 30.3 (26.8) | 35.7 (33.1) |
| 5. double load | 1,860 | 18.6 | 33.4 (28.6) | 37.3 (33.7) |

Over the whole run: draw calls per frame 603 → 594 on Vulkan; GPU 2.57 → 3.28 ms on Vulkan.

Vulkan, old → new:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 78.7 → 80.1 (+2%) | 1.23 → 0.96 (-22%) | 0.133 → 0.132 (-1%) | 0.221 → 0.328 (+49%) | 11.42 → 11.09 (-3%) | 33 → 43 (+31%) |
| Tower defense | 58.7 → 58.9 | 0.58 → 0.41 (-29%) | 0.056 → 0.056 | 0.319 → 0.319 | 14.29 → 13.97 (-2%) | 50 → 58 (+16%) |
| Galcon | 59.0 → 56.2 (-5%) | 1.19 → 1.71 (+43%) | 0.158 → 0.166 (+5%) | 0.359 → 0.390 (+9%) | 14.04 → 15.20 (+8%) | 30 → 38 (+25%) |
| Stress test | 39.0 → 36.5 (-6%) | 2.57 → 3.28 (+27%) | 0.349 → 0.342 (-2%) | 2.048 → 2.345 (+14%) | 22.35 → 23.83 (+7%) | 67 → 79 (+18%) |
| AlgoGame | 54.1 → 49.5 (-9%) | 2.12 → 2.96 (+39%) | 1.991 → 2.018 (+1%) | 0.778 → 0.950 (+22%) | 14.62 → 16.20 (+11%) | 68 → 79 (+15%) |
| Light Room | 41.1 → 40.4 (-2%) | 3.79 → 3.92 (+3%) | 0.699 → 0.700 | 0.577 → 0.577 | 22.16 → 22.60 (+2%) | 223 → 236 (+6%) |

## d014300 — Anti-alias Light Room over time instead of multisampling

The engine gains temporal anti-aliasing (phase 3 of `docs/3D_TRANSITION.md`, blocker 9), and Light Room uses it in place of 8× multisampling of its objects' and reflection's layers.

- Engine: `set_layer_temporal(z, weight = 0.1)`. From then on every 3D camera moves by a sub-pixel jitter each frame (`temporal_jitter`: Halton points of bases 2 and 3 over 8 frames, added to the camera's screen center in `camera_uniforms`), and at the layer `draw_temporal` blends the screen drawn so far with the layer's history (two half-float images, swapped every frame) through `TEMPORAL_SHADER` (`vk_draw.odin`, image shader `.Temporal`). It reads the screen image itself (no copy), finds each pixel's point from the screen's depth image along the camera's ray without the jitter (far away where nothing wrote depth), puts it through the last frame's camera without its jitter, reads the history there through a 5-tap Catmull-Rom filter, clamps it to the pixel's 3×3 neighborhood this frame (mean ± standard deviation) and blends, weighting colors by 1 / (1 + their largest channel). A tone map right after the layer reads its history instead of copying the screen. Depth layers below it draw their `vfx.depth` looks with hard edges (`u_hard`, bit 17 of `u_draw`: `cover_samples` covers the pixel where coverage ≥ 0.5), so their edges come out right in any order, as on multisampled layers; `layer_any_order` tells whether a layer has either. Single-sample depth images are now sampled too (`SAMPLED` usage, `gfx_screen_depth`), and `vfx.frame_block_glsl` gives the engine's shaders the looks' Frame block.
- Light Room: `LAYER_TEMPORAL` (12) below the tone map, the layers above it shifted by 1 (`LAYER_COUNT` 19). The room and the cave write depth for it (`Effects.depth`, `LAYER_ROOM` a depth layer), and the objects' and reflection's layers are no longer multisampled, so the objects draw into the screen with its depth, still in one draw per view (`room.any_order`). `ROOM_AA=msaa` (with `ROOM_SAMPLES`, 8) multisamples them as before, and its frames are the same as 6b73291's but for the frame-rate text; `ROOM_AA=off` uses neither.
- GPU: Light Room 3.99 → 3.72–3.75 ms against the first old run below; the second old run (5.11 ms) ran on a slower GPU clock throughout (`shadow_buffer_look`, which the change doesn't touch, 0.70 ms against 0.56), so the table's 4.55 → 3.73 overstates the gain. An earlier A/B in the same session gave 4.00 → 3.69 ms. The objects, letters and cables cost 1.85 → 1.42–1.43 ms together (`object_look`, `logo_look`, `cables_look`); the resolve pays back part of it.
- Frames: Light Room differs from 6b73291 by 0.76 channel values on average in scene 1, 0.65 in the flood and 0.92 in the deep. Edges are smoother than with 8× multisampling, surfaces slightly softer, most on the turning objects, whose own motion the depth can't follow (their history is clamped, not moved). No validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows. The other demos draw the same frames (the stress test's differ only in its frame-time text).
- Tried in this step and dropped: drawing each cable and each capsule of the letters as its own instanced 3D record on the multisampled layer. The letters' total didn't change, and the cables' time moved into the other looks of the layer: without the cables at all, the frame was only 0.06 ms faster.

Measured alternately with 6b73291 in one session, headless on the NVIDIA GPU, in the order old, new, new, old.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 82.1 | 11.53 / 16.76 / 22.27 | 0 | 0.96 | 96% | 37 | 0 (36 from manifest in 6–11 ms) |
| Tower defense | 59.5 | 16.79 / 17.76 / 24.74 | 0 | 0.40 | 85% | 52 | 0 (42 from manifest in 8–17 ms) |
| Galcon | 59.5 | 16.79 / 18.93 / 26.33 | 0 | 1.04 | 87% | 35 | 0 (29 from manifest in 4–8 ms) |
| AlgoGame | 55.1 | 17.56 / 23.94 / 30.42 | 0 | 2.01 | 96% | 66 | 0 (24 from manifest in 4 ms) |
| Light Room | 41.2 | 23.78 / 33.10 / 35.46 | 0 | 3.73 | 98% | 224 | 0 (38 from manifest in 19–20 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.50 ms, `brick_look` 0.37 ms; Tower defense: `terrain_look` 0.10 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.74 ms, `planet_look` 0.25 ms; AlgoGame: `light_splats_look` 0.40 ms, `unless_hidden` 0.39 ms, `jelly_look` 0.36 ms; Light Room: `object_look` 0.67 ms, `shadow_buffer_look` 0.56 ms, `logo_look` 0.53 ms.

Stress test, the average of two runs (aprev-1, aprev-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.2 | 20.5 (20.6) | 26.2 (26.2) |
| 2. animated | 800 | 12.8 | 24.5 (23.5) | 29.2 (30.9) |
| 3. movers and lights | 1,160 | 8.6 | 26.3 (27.1) | 30.2 (30.4) |
| 4. spawn churn | 1,160 | 0 | 26.2 (26.2) | 32.5 (32.4) |
| 5. double load | 1,860 | 18.7 | 28.7 (27.9) | 35.0 (34.2) |

Over the whole run: draw calls per frame 602 on Vulkan; GPU 2.60 → 2.55 ms on Vulkan.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 79.5 → 82.1 (+3%) | 0.94 → 0.96 (+2%) | 0.138 → 0.132 (-4%) | 0.261 → 0.177 (-32%) | 11.21 → 10.95 (-2%) | 34 → 37 (+10%) |
| Tower defense | 59.6 → 59.5 | 0.37 → 0.40 (+9%) | 0.053 → 0.052 (-2%) | 0.264 → 0.283 (+7%) | 13.62 → 13.47 (-1%) | 52 → 52 (-1%) |
| Galcon | 59.6 → 59.5 | 0.97 → 1.04 (+7%) | 0.170 → 0.162 (-5%) | 0.353 → 0.358 (+2%) | 13.69 → 13.67 | 33 → 35 (+5%) |
| Stress test | 39.6 → 39.4 (-1%) | 2.60 → 2.55 (-2%) | 0.338 → 0.353 (+4%) | 1.982 → 2.016 (+2%) | 22.04 → 22.11 | 74 → 72 (-3%) |
| AlgoGame | 54.0 → 55.1 (+2%) | 2.08 → 2.01 (-4%) | 1.990 → 1.987 | 0.752 → 0.742 (-1%) | 14.66 → 14.33 (-2%) | 70 → 66 (-5%) |
| Light Room | 38.4 → 41.2 (+7%) | 4.55 → 3.73 (-18%) | 0.720 → 0.698 (-3%) | 0.614 → 0.565 (-8%) | 23.89 → 22.11 (-7%) | 230 → 224 (-2%) |

## 6b73291 — Trace Light Room's object shadows from a half-resolution G-buffer

Light Room's objects take their shadows from a half-resolution buffer traced two lights a frame, like the room's (phase 3 of `docs/3D_TRANSITION.md`, "The objects' shadows from a buffer"), instead of tracing four lights per pixel of every overlapping quad at full resolution.

- Engine: `BlendMode.Replace` (no blending, alpha too) for buffer layers whose channels hold values other than color, and `vfx.scene_record4(number, offset)`, four values of a scene object's record by its number, anywhere in a look (zeros past the scene's objects).
- Light Room: the objects are drawn first into `LAYER_OBJECT_GBUFFER` (half resolution, with depth, `Replace`; `object_gbuffer_look`): per pixel the ray's distance as a multiple of 1/64 and the rest (two half floats, about 1e-5 together), the object's number in the scene + 1 and its light mask + 16 if convex. `object_shadow_look` fills `LAYER_OBJECT_SHADOWS` (half resolution, with a history) from it: the normal is the gradient of the scene's exact shapes (or towards the camera for an object not in the scene), two of the four lights are traced per frame and the other two are taken from where the point was in the last frame, carried along with its object (the scene records grow from 20 to 36 values with the object's last center and rotation, `SCENE_RECORD`). `object_look` reads its shadows back from the four buffer pixels around its pixel that hold the same object at about the same distance, bilinearly weighted (`buffered_shadows`), all four if none does. The objects' records (`OBJECT_RECORD`'s last value) now hold the object's number in the scene for every object, not only convex ones; convexity comes from the kind in the shader. `update_buckets` fills one list for all buckets, which the G-buffer takes whole. `ROOM_TEMPORAL=off` traces in `object_look` as before (frames identical to 0b86029's there).
- GPU: Light Room 4.61 → 4.10 ms in the runs below (the objects' looks 1.79 → 1.23 ms together: `object_look` 0.78, `object_shadow_look` 0.35, `object_gbuffer_look` 0.09), 3.1–3.2 → 2.7–2.8 ms in a still-camera A/B. Its `render` CPU time rises 0.08 ms (the G-buffer entity's records placed by the engine).
- Frames: Light Room differs from 0b86029 by 0.11 channel values on average in scene 1, the flood and the deep alike, at objects' outlines and the manhole's inner ring; with `ROOM_SAMPLES=1` by 0.04, 0.02 and 0.17. A moving object's shadows are a frame late for half the lights every other frame, and where it uncovers another object that object's history is wrong for that frame. No validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows. The other demos draw the same frames.

Measured alternately with 0b86029 in one session, headless on the NVIDIA GPU, in the order old, new, new, old. The stress test's startup in the first new run includes compiling its 70 shaders, whose prelude changed (none in the second run); the GPU times of the other demos move with the GPU's clock.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 81.5 | 11.58 / 17.55 / 29.96 | 4 | 0.98 | 96% | 45 | 0 (72 from manifest in 12–17 ms) |
| Tower defense | 59.5 | 16.75 / 18.72 / 26.55 | 0 | 0.38 | 87% | 62 | 0 (84 from manifest in 16–24 ms) |
| Galcon | 59.4 | 16.71 / 19.74 / 35.80 | 1 | 0.95 | 90% | 40 | 0 (58 from manifest in 8–13 ms) |
| AlgoGame | 52.9 | 18.42 / 25.86 / 37.61 | 1 | 2.11 | 96% | 70 | 0 (48 from manifest in 7 ms) |
| Light Room | 39.3 | 24.92 / 34.35 / 44.68 | 0 | 4.10 | 98% | 236 | 0 (38 from manifest in 20–23 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.51 ms, `brick_look` 0.37 ms; Tower defense: `terrain_look` 0.09 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.68 ms, `planet_look` 0.23 ms; AlgoGame: `unless_hidden` 0.42 ms, `light_splats_look` 0.42 ms, `jelly_look` 0.38 ms; Light Room: `object_look` 0.78 ms, `logo_look` 0.63 ms, `shadow_buffer_look` 0.57 ms.

Stress test, the average of two runs (oprev2-1, oprev2-2 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 11.3 | 20.4 (20.9) | 24.2 (26.3) |
| 2. animated | 800 | 11.9 | 24.0 (23.9) | 29.0 (28.3) |
| 3. movers and lights | 1,160 | 7.8 | 26.7 (26.9) | 31.0 (31.2) |
| 4. spawn churn | 1,160 | 0 | 28.2 (27.2) | 41.0 (33.6) |
| 5. double load | 1,860 | 19.2 | 28.7 (28.6) | 36.1 (34.7) |

Over the whole run: draw calls per frame 602 → 601 on Vulkan; GPU 2.57 → 2.70 ms on Vulkan.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 76.8 → 81.5 (+6%) | 0.84 → 0.98 (+16%) | 0.147 → 0.134 (-9%) | 0.195 → 0.169 (-13%) | 11.65 → 11.02 (-5%) | 42 → 45 (+7%) |
| Tower defense | 59.4 → 59.5 | 0.39 → 0.38 (-3%) | 0.054 → 0.055 (+2%) | 0.288 → 0.279 (-3%) | 13.68 → 13.72 | 56 → 62 (+9%) |
| Galcon | 59.5 → 59.4 | 0.97 → 0.95 (-2%) | 0.166 → 0.159 (-5%) | 0.352 → 0.367 (+4%) | 13.90 → 14.17 (+2%) | 31 → 40 (+28%) |
| Stress test | 39.1 → 39.0 | 2.57 → 2.70 (+5%) | 0.343 → 0.340 (-1%) | 2.005 → 2.046 (+2%) | 22.31 → 22.39 | 80 → 245 (+208%) |
| AlgoGame | 53.9 → 52.9 (-2%) | 2.09 → 2.11 (+1%) | 1.986 → 1.996 (+1%) | 0.761 → 0.764 | 14.71 → 15.03 (+2%) | 68 → 70 (+4%) |
| Light Room | 39.3 → 39.3 | 4.61 → 4.10 (-11%) | 0.702 → 0.720 (+3%) | 0.502 → 0.579 (+15%) | 23.36 → 23.28 | 221 → 236 (+7%) |

## 0b86029 — Reuse the last frame for Light Room's room shadows

Buffer layers can keep their last frame, and looks can reproject onto it (phase 3 of `docs/3D_TRANSITION.md`, "Reusing the last frame"); Light Room's room shadows use it to trace half their lights per frame.

- Engine: `set_layer_history(z)` gives a buffer layer a second image (`Layer.previous`), swapped with its image before it is drawn in `render_layer_images` (cleared when made or resized; such a buffer is drawn every frame). `vfx.layer_history(z, at)` reads the previous image (the program's layer is `z + vfx.LAYER_HISTORY`, which `layer_texture` resolves; a layer with no image reads as white). The frame block carries the 3D cameras as the last frame drew them (`engine.previous`, stored after each render; the current ones in the first frame) and the frame's number: `vfx.previous_screen(pos)` gives where a 3D point was on the virtual screen in the last frame (the prelude's `previous_screen`, w 1 if it was in front of the camera), and `vfx.frame_number()` the frame's number.
- Light Room: the room's shadow buffer keeps its last frame and traces two of its four lights per frame (0 and 1 in even frames, 2 and 3 in odd ones, the others' range set to 0 in `scene_shadows`), taking the other two from where the same point of the room was in the last frame (the room stands still, so the camera's motion is the whole reprojection). The buffer costs 0.55–0.66 → 0.27–0.36 ms in the runs below (0.85 → 0.50 in a still-camera A/B), for half the shadows one frame late every other frame. `ROOM_TEMPORAL=off` traces all four every frame, as before.
- Frames: Light Room differs from 84cb9e6 by 0.28 channel values on average in scene 1, 0.008 in the flood and about 0.17 in the deep (most of the deep's the frame-rate text); without the reprojection the flood, where the camera moves most, would differ by 0.16. No validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows. The other demos draw the same frames.
- Tried first and dropped: fewer steps per frame (8, 6, 4 instead of 16), with the first step jittered per pixel and frame and the results accumulated in the history, clamped to the neighborhood. Below 16 steps the trace stops short of far occluders and loses shadow outright (at 4, a box's shadow on the wall nearly vanishes), a bias that accumulating doesn't remove, and at 8 the saving (about 0.3 ms) was no larger than tracing half the lights.

Measured alternately with 84cb9e6 in one session, headless on the NVIDIA GPU (old, new, new, old, then new, old; the first new run is left out, since a compile ran beside it). The GPU's clock varied a lot between runs (Light Room's old runs 3.12–3.67 ms), so the GPU times of the unchanged demos move with it.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 73.0 | 13.55 / 17.60 / 27.34 | 1 | 0.63 | 95% | 40 | 0 (36 from manifest in 7–8 ms) |
| Tower defense | 56.2 | 17.21 / 25.93 / 39.80 | 2 | 0.14 | 94% | 60 | 0 (42 from manifest in 10–11 ms) |
| Galcon | 55.2 | 17.40 / 27.26 / 36.39 | 1 | 0.67 | 94% | 37 | 0 (29 from manifest in 5 ms) |
| AlgoGame | 47.5 | 20.82 / 25.88 / 37.33 | 0 | 1.38 | 96% | 81 | 0 (24 from manifest in 4–5 ms) |
| Light Room | 35.0 | 28.30 / 36.36 / 50.19 | 0 | 2.74 | 98% | 326 | 0 (35 from manifest in 26 ms) |

Most expensive looks (GPU ms/frame, Vulkan): Breakout: `wall_background_look` 0.33 ms, `brick_look` 0.24 ms; Tower defense: `tree_look` 0.03 ms, `boulder_look` 0.03 ms; Galcon: `space_look` 0.47 ms, `planet_look` 0.16 ms; AlgoGame: `unless_hidden` 0.34 ms, `light_splats_look` 0.32 ms, `jelly_look` 0.24 ms; Light Room: `object_look` 1.03 ms, `room_look` 0.52 ms, `logo_look` 0.34 ms.

Stress test, the average of two runs (tprev-2, tprev-3 in parentheses), Vulkan:

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 17.0 | 25.3 (26.4) | 30.0 (35.6) |
| 2. animated | 800 | 14.5 | 27.5 (26.9) | 32.1 (34.1) |
| 3. movers and lights | 1,160 | 9.7 | 30.3 (29.6) | 42.2 (35.9) |
| 4. spawn churn | 1,160 | 0 | 32.8 (30.5) | 48.1 (37.5) |
| 5. double load | 1,860 | 25.5 | 33.4 (32.5) | 40.3 (44.1) |

Over the whole run: draw calls per frame 606 → 604 on Vulkan; GPU 1.66 → 1.62 ms on Vulkan.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 73.4 → 73.0 (-1%) | 0.54 → 0.63 (+18%) | 0.163 → 0.166 (+2%) | 0.191 → 0.190 (-1%) | 12.09 → 12.19 (+1%) | 47 → 40 (-15%) |
| Tower defense | 58.2 → 56.2 (-3%) | 0.18 → 0.14 (-22%) | 0.065 → 0.071 (+8%) | 0.249 → 0.263 (+5%) | 15.19 → 15.86 (+4%) | 64 → 60 (-6%) |
| Galcon | 56.0 → 55.2 (-1%) | 0.62 → 0.67 (+8%) | 0.191 → 0.196 (+3%) | 0.310 → 0.321 (+3%) | 15.90 → 15.99 (+1%) | 41 → 37 (-8%) |
| Stress test | 34.0 → 33.5 (-1%) | 1.66 → 1.62 (-3%) | 0.429 → 0.434 (+1%) | 2.303 → 2.321 (+1%) | 25.67 → 26.09 (+2%) | 88 → 91 (+3%) |
| AlgoGame | 47.5 → 47.5 | 1.52 → 1.38 (-9%) | 2.257 → 2.261 | 0.749 → 0.744 (-1%) | 16.71 → 16.65 | 84 → 81 (-3%) |
| Light Room | 34.0 → 35.0 (+3%) | 3.39 → 2.74 (-19%) | 0.810 → 0.785 (-3%) | 0.556 → 0.554 | 27.00 → 26.20 (-3%) | 303 → 326 (+7%) |

## 84cb9e6 — Take Light Room's ambient occlusion from the 3D scene

Light Room's objects and room take their ambient occlusion from the engine's 3D scene, like their shadows (phase 3 of `docs/3D_TRANSITION.md`, "A global scene").

- `scene_occlusion` probes the scene's exact shapes out along the normal (`fx.shape_occlusion` of `room_scene(exact = true)`, 5 samples to `SCENE_OCCLUSION_REACH` = 0.3, within the scene's margin of 0.35: beyond the margin the scene's distance is only a lower bound, which would darken). Every object uses it for its occlusion, with the floor's contact term, in place of its six neighbors' capsules and, for the concave kinds, its own shape (each object is in the scene, so its creases and holes still darken), and the room's quarter-resolution air buffer uses it in place of the occluders' capsules binned on screen.
- Gone: the objects' neighbor lists (`find_neighbors` keeps only the letters', which still shade them as capsules: a letter would shadow itself through its own proxies in the scene, and `skip` leaves out only one object), the `neighbors` data array of the object buckets, the occlusion bins (`update_occluders` keeps only the occluder list; the `occlusion bins` zone, `MAX_BINS`, `BIN_CELL`, `OCCLUSION_REACH`) and the air buffer's `occluders`/`occluder_count` params. With no array indexed by record, the object buckets' records are now set `.Far_To_Near` instead of `.Kept`, so those out of view are left out. The scene is kept while either shadows or occlusion are on.
- Frames: Light Room differs from cfe0e99 by 0.45 channel values on average in scene 1, 0.17 in the flood and 0.13 in the deep. The room's occlusion is the same except in thin bands where objects touch the floor; the capsules' wide, faint darkening around each object is gone. No validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows. The other demos are unchanged.
- Tried for the scene's speed, and not kept, since they measured no faster: each cell's entries holding their spheres inline, sorted nearest the cell's center first (one load per entry for the skip test instead of two dependent ones, and fewer exact objects; `update` +0.24 ms for the sorting); and the pixels of each 2×2 quad tracing one light each and sharing the results through subgroup operations (four times fewer traces, the same frames, but enabling the subgroup extensions made Light Room's looks slower overall, the room look too, which used none of it). One scene function for both shadows and occlusion (the marching shapes) measured the same as two.

Measured alternately with cfe0e99 in one session, headless on the NVIDIA GPU, in the order old, new, new, old. The GPU ran slower throughout this session than in the previous entries' (Light Room 4.7–5.1 ms against 2.4–3.9), so compare only within this entry.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 80.8 | 11.73 / 17.02 / 25.22 | 1 | 0.95 | 96% | 33 | 0 (36 from manifest in 6 ms) |
| Tower defense | 59.6 | 16.78 / 18.00 / 24.45 | 0 | 0.38 | 86% | 45 | 0 (42 from manifest in 7–8 ms) |
| Galcon | 59.5 | 16.78 / 18.75 / 25.91 | 0 | 0.92 | 87% | 29 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 54.3 | 17.87 / 24.75 / 34.37 | 0 | 2.07 | 96% | 71 | 0 (24 from manifest in 4 ms) |
| Light Room | 39.2 | 25.22 / 33.92 / 39.82 | 0 | 4.77 | 98% | 235 | 0 (36 from manifest in 19 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.49 ms, `brick_look` 0.36 ms; Tower defense: `terrain_look` 0.09 ms, `enemy_look` 0.08 ms; Galcon: `space_look` 0.65 ms, `planet_look` 0.22 ms; AlgoGame: `unless_hidden` 0.41 ms, `light_splats_look` 0.41 ms, `jelly_look` 0.36 ms; Light Room: `object_look` 1.71 ms, `scene_shadows` 0.94 ms, `logo_look` 0.58 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 76.9 → 80.8 (+5%) | 1.28 → 0.95 (-26%) | 0.134 → 0.134 | 0.227 → 0.177 (-22%) | 11.69 → 11.11 (-5%) | 38 → 33 (-12%) |
| Tower defense | 59.5 → 59.6 | 0.63 → 0.38 (-40%) | 0.053 → 0.053 (+1%) | 0.320 → 0.274 (-14%) | 14.18 → 13.61 (-4%) | 49 → 45 (-8%) |
| Galcon | 57.6 → 59.5 (+3%) | 1.72 → 0.92 (-46%) | 0.155 → 0.169 (+9%) | 0.364 → 0.353 (-3%) | 14.67 → 13.62 (-7%) | 37 → 29 (-21%) |
| Stress test | 39.1 → 39.2 | 2.61 → 2.58 (-1%) | 0.345 → 0.342 (-1%) | 2.025 → 1.986 (-2%) | 22.31 → 22.22 | 72 → 68 (-6%) |
| AlgoGame | 54.5 → 54.3 | 2.04 → 2.07 (+1%) | 1.993 → 1.992 | 0.760 → 0.753 (-1%) | 14.50 → 14.58 | 70 → 71 (+1%) |
| Light Room | 38.7 → 39.2 (+1%) | 4.88 → 4.77 (-2%) | 0.966 → 0.702 (-27%) | 0.539 → 0.500 (-7%) | 23.47 → 23.38 | 230 → 235 (+2%) |

Light Room's `update` drops by the occlusion bins (0.24 ms). Its GPU time stays about the same: `object_look` 1.64/1.58 ms before and 1.72/1.71 after (the scene's five probes cost a little more than the neighbors' capsules), the shadow buffer 1.02/0.94 and 0.95/0.94, the air buffer 0.14/0.18 and 0.15/0.15, the logo and cables 1.08/0.97 and 0.95/0.96. The other demos' code didn't change; their differences are the clock (the first old run's GPU times were up to 2.7 times the others', Galcon's 2.50 ms against 0.91–0.93).

Stress test, the average of two runs (cfe0e99 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.2 | 20.7 (21.1) | 25.0 (27.0) |
| 2. animated | 800 | 11.8 | 23.8 (23.7) | 28.5 (27.8) |
| 3. movers and lights | 1,160 | 8.4 | 27.5 (26.7) | 31.0 (31.2) |
| 4. spawn churn | 1,160 | 0 | 26.7 (26.9) | 33.3 (32.9) |
| 5. double load | 1,860 | 19.0 | 28.6 (29.6) | 34.9 (36.8) |

Over the whole run: draw calls per frame 601; GPU 2.61 → 2.58 ms.

## cfe0e99 — Trace Light Room's shadows through a global 3D scene

The engine has a 3D scene that any pixel can query, and Light Room's shadows are traced through it (phase 3 of `docs/3D_TRANSITION.md`, "A global scene"; blocker 3).

- `set_scene_3d(records, stride, spheres, margin, cell)` (`scene3d.odin`) sets the frame's objects, a bounding sphere and a record of the game's own values each. The engine bins them into a grid (each object listed in every cell its sphere grown by `margin` touches; each empty cell holds how many rings of empty cells surround it, up to 4, `free_rings`, grown with each row of cells as a 64-bit mask), and the header, cells, index and records go to the GPU once per frame in a storage buffer, binding 5 of the pipeline layout (`scene_block` in `vk_draw.odin`), which every look draw binds. `clear_scene_3d` empties it.
- `vfx.scene_shape(object, skip)` makes the scene a shape: `object` is one object's distance in terms of `point3()` and its record (`scene_object`, `scene_object4`). Codegen writes `object_<k>` and `scene_<k>` from the new template `glsl/scene.glsl` (`emit_scene`): the point's cell is looked up and its objects visited, those whose sphere is farther than the nearest so far skipped, and object number `skip` left out. The distance is capped at the margin plus the distance to the cell's walls and its empty rings: a lower bound everywhere, so sphere tracing and soft shadows work on it as on any shape. Looks that read it count as animated.
- `vfx.shape_shadows(shape, at, normal, lights, size, steps)` traces a shape towards four lights in one loop (`shadows_<k>` in `glsl/shape.glsl`, so the trace's code is written once), skipping those behind the surface or out of range.
- Light Room's objects (all but the smallest) and the logo's capsules are its scene (`update_scene`, `room_scene`), and the room (in its shadow buffer layer) and every object trace their shadows for lights 0..3 through it, 16 steps each (`scene_shadows`): the shadows have the objects' exact shapes instead of the capsules the CPU picked per object and per light, and the objects shadow each other and, where concave, themselves. A convex object leaves itself out of its own trace (`skip`), and per object a mask of the lights that have something in the way (found on the CPU from the spheres) keeps the other lights from being traced. The shadow bins (`update_shadow_bins`, the polygon clipping, `room_faces`) and the shadow buffer's occluder params are gone. Occlusion is unchanged (the neighbors' capsules, the objects' own shapes).
- Frames: Light Room's scene 1 differs from e2fd379 by 1.6 channel values on average, where the shadows changed: a cylinder's shadow on the wall is a cylinder's, the letters' and the objects' shadows on the floor follow their outlines and are a little lighter where the capsules' overlapping shadows multiplied. The flood differs by 0.09 and the deep by 0.01. The other demos draw identical frames (the stress test only roughly, as always); no validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows.

Measured alternately with e2fd379 in one session, headless on the NVIDIA GPU, in the order old, new, new, old.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 70.9 | 13.67 / 22.45 / 30.19 | 9 | 0.76 | 95% | 47 | 0 (36 from manifest in 12–14 ms) |
| Tower defense | 56.5 | 16.99 / 27.67 / 37.87 | 2 | 0.18 | 94% | 69 | 0 (42 from manifest in 18 ms) |
| Galcon | 54.7 | 17.89 / 26.24 / 40.36 | 2 | 0.77 | 95% | 48 | 0 (29 from manifest in 8–13 ms) |
| AlgoGame | 50.2 | 19.65 / 28.33 / 39.49 | 2 | 1.48 | 95% | 88 | 0 (24 from manifest in 6–10 ms) |
| Light Room | 34.9 | 27.91 / 40.08 / 83.50 | 5 | 3.17 | 98% | 319 | 0 (34 from manifest in 32–40 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.40 ms, `brick_look` 0.29 ms; Tower defense: `tree_look` 0.04 ms, `boulder_look` 0.04 ms; Galcon: `space_look` 0.55 ms, `planet_look` 0.19 ms; AlgoGame: `unless_hidden` 0.30 ms, `light_splats_look` 0.27 ms, `jelly_look` 0.26 ms; Light Room: `object_look` 1.03 ms, `scene_shadows` 0.60 ms, `room_look` 0.43 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 76.0 → 70.9 (-7%) | 0.71 → 0.76 (+8%) | 0.157 → 0.170 (+8%) | 0.189 → 0.194 (+3%) | 11.70 → 12.59 (+8%) | 56 → 47 (-16%) |
| Tower defense | 58.5 → 56.5 (-3%) | 0.27 → 0.18 (-31%) | 0.061 → 0.071 (+15%) | 0.269 → 0.272 (+1%) | 14.33 → 15.82 (+10%) | 68 → 69 (+2%) |
| Galcon | 55.9 → 54.7 (-2%) | 0.70 → 0.77 (+9%) | 0.198 → 0.204 (+3%) | 0.308 → 0.328 (+6%) | 15.60 → 16.30 (+5%) | 42 → 48 (+16%) |
| Stress test | 35.3 → 32.9 (-7%) | 1.68 → 2.10 (+24%) | 0.419 → 0.438 (+4%) | 2.244 → 2.364 (+5%) | 24.65 → 26.51 (+8%) | 96 → 100 (+4%) |
| AlgoGame | 49.0 → 50.2 (+3%) | 1.47 → 1.48 | 2.256 → 2.212 (-2%) | 0.722 → 0.719 | 16.16 → 15.75 (-2%) | 94 → 88 (-7%) |
| Light Room | 34.5 → 34.9 (+1%) | 2.64 → 3.17 (+20%) | 2.083 → 1.044 (-50%) | 0.556 → 0.558 | 25.38 → 26.03 (+3%) | 267 → 319 (+19%) |

Light Room's `update` halves: the shadow bins took 1.26–1.36 ms, the scene (`scene` zone: the records, the grid, the light masks) takes 0.25 ms. Its GPU time rises: the shadows took `object_look` 0.83/0.65 ms plus `shadow_buffer_look` 0.22/0.20 before and take `object_look` 1.24/0.83 ms plus `scene_shadows` 0.73/0.47 now, with the GPU's clock moving everything (the looks this change leaves alone, room, logo and cables, took 1.30/1.13 ms before and 1.45/0.81 after). Against those, the shadows cost 0.75–0.81 times as much before and 1.36–1.60 times after: about 0.8 ms more at the clock of the old runs. Still-camera runs (scene 1, 12 s) agree: about +0.7 ms of GPU. Most of it is the scene's traversal (with every object a sphere it costs nearly as much); the step count, the margin and the light masks change little. Its startup took about 50 ms longer in both new runs (317 and 322 ms against 276 and 259): the shaders from the manifest 12 ms more (larger shaders to make pipelines of), the rest elsewhere before the first frame, not looked into. The other demos' differences are the clock and noise (the stress test's GPU time ranged from 1.46 to 2.52 ms in the old runs alone).

Stress test, the average of two runs (e2fd379 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 16.5 | 26.4 (25.9) | 40.2 (36.9) |
| 2. animated | 800 | 12.7 | 28.0 (26.1) | 35.7 (33.0) |
| 3. movers and lights | 1,160 | 9.4 | 30.4 (28.1) | 42.3 (33.6) |
| 4. spawn churn | 1,160 | 0 | 32.3 (28.9) | 45.5 (34.6) |
| 5. double load | 1,860 | 21.2 | 34.7 (31.7) | 46.6 (38.1) |

Over the whole run: draw calls per frame 607 → 604; GPU 1.68 → 2.10 ms.

## e2fd379 — Draw Light Room in linear light, tone mapped by the engine

The engine can tone-map a scene drawn in linear light (phase 3 of `docs/3D_TRANSITION.md`, "HDR and a tone map").

- `set_layer_tone_map(z, exposure)` makes a layer a tone map: where it comes in the drawing order, the screen drawn so far is copied and drawn back through `TONE_MAP_SHADER` (`gpu.odin`), `(1 - e^(-exposure · x))^(1/2.2)`, the curve Light Room applied in every lit look. The screen image becomes RGBA16F (`screen_format` in `vk_device.odin`; only the screen image is replaced, the swapchain stays, and the blit at present converts it; screenshots convert it to 8 bits), and so do the images of the layers below the tone map (`Layer.linear`: out-of-focus, multisampled), so light adds up past 1 and blends and blurs in linear light. Layers above it draw display colors as before, and a bloom's capture is half-float when the screen is. `set_exposure` changes the exposure. Games without a tone map are unchanged: their screen stays 8-bit.
- The look language has `log` (natural logarithm, of 1e-30 at least), in the look scripts too.
- Light Room's looks return linear light: `finish` no longer applies the exposure and gamma, and no entity carries an `exposure` param except the lens (`lens_look`, above the tone map, which needs the curve itself, `to_display`) and the glows in the reflection. `LAYER_TONE_MAP` comes after the objects; the glows round the lights and the corals' tips, the bloom, the lens, the fade and the text are above it, in display values, like a lens's glare (blended in linear light, the overlapping tips' glows added up to far less). The bloom keeps its threshold on display values.
- AlgoGame's colors in the deep were display values added over the finished color; they are now the light that shows them (`to_light`), added to the scene's light so that the sum shows as the two did added (`plus_display`: the cave's and seabed's glow pools), or blended over the sea's color as before (`over_display`, with the alpha raised to the gamma, since blending thin lines' partly covered pixels in linear light showed them bolder: the fans' lace and glow), or what brightens the sea as much (`as_light`: the sea's spores, the jellyfish, the lights' glows in the reflection).
- Frames: outside the frame-rate text, Light Room differs from b766c3d by 0.34 channel values on average in scene 1 (0.23% of the pixels by more than 24), 0.07 in the flood and 0.82 in the deep (0.25%). The largest change is the lamp's bulb seen in the floor: its reflection now has the bulb's own brightness (it was the display's white times the floor's reflectivity) and shows as a bright spot. The other demos draw identical frames; no validation messages; `editor --check` passes, and every demo and the editor type-check, also for Windows.

Measured alternately with b766c3d in one session, headless on the NVIDIA GPU, in the order old, new, new, old (before the screen image was replaced on its own instead of with the swapchain, which only changes the first frame).

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 80.0 | 12.30 / 18.08 / 27.99 | 4 | 0.73 | 95% | 41 | 0 (36 from manifest in 7–14 ms) |
| Tower defense | 58.5 | 16.70 / 23.93 / 35.55 | 4 | 0.18 | 89% | 57 | 0 (42 from manifest in 10–15 ms) |
| Galcon | 59.0 | 16.69 / 21.38 / 29.90 | 0 | 0.76 | 92% | 38 | 0 (29 from manifest in 4–6 ms) |
| AlgoGame | 50.2 | 19.50 / 27.72 / 37.48 | 0 | 1.69 | 96% | 90 | 0 (24 from manifest in 4 ms) |
| Light Room | 35.2 | 27.89 / 39.29 / 47.97 | 0 | 2.98 | 98% | 325 | 0 (36 from manifest in 21–25 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.38 ms, `brick_look` 0.27 ms; Tower defense: `tree_look` 0.04 ms, `boulder_look` 0.04 ms; Galcon: `space_look` 0.54 ms, `planet_look` 0.18 ms; AlgoGame: `unless_hidden` 0.34 ms, `light_splats_look` 0.30 ms, `jelly_look` 0.28 ms; Light Room: `object_look` 0.88 ms, `logo_look` 0.51 ms, `room_look` 0.50 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 79.2 → 80.0 (+1%) | 0.66 → 0.73 (+11%) | 0.155 → 0.153 (-1%) | 0.169 → 0.170 (+1%) | 11.24 → 11.10 (-1%) | 48 → 41 (-14%) |
| Tower defense | 57.2 → 58.5 (+2%) | 0.18 → 0.18 (+5%) | 0.067 → 0.064 (-5%) | 0.259 → 0.245 (-5%) | 14.98 → 14.37 (-4%) | 66 → 57 (-13%) |
| Galcon | 58.5 → 59.0 (+1%) | 0.80 → 0.76 (-4%) | 0.198 → 0.198 | 0.305 → 0.303 (-1%) | 14.53 → 14.57 | 44 → 38 (-15%) |
| Stress test | 37.0 → 36.5 (-2%) | 1.96 → 1.90 (-3%) | 0.389 → 0.396 (+2%) | 2.089 → 2.123 (+2%) | 23.56 → 23.90 (+1%) | 81 → 79 (-3%) |
| AlgoGame | 51.2 → 50.2 (-2%) | 1.71 → 1.69 (-1%) | 2.159 → 2.200 (+2%) | 0.691 → 0.706 (+2%) | 15.39 → 15.71 (+2%) | 83 → 90 (+8%) |
| Light Room | 35.6 → 35.2 (-1%) | 2.86 → 2.98 (+4%) | 1.988 → 2.032 (+2%) | 0.502 → 0.540 (+7%) | 24.64 → 24.90 (+1%) | 256 → 325 (+27%) |

Light Room's looks take as long as before or a little less without the exposure curve (`object_look` 0.96/0.87 ms before, 0.89/0.86 after; all its looks together 2.72/2.38 before, 2.45/2.55 after); its GPU time outside the looks rose from 0.29–0.33 to 0.48–0.49 ms: the tone map's copy and pass over the half-float screen, about 0.17 ms at 1600×900. The first new run's startup (386 ms) built the new pipelines into the pipeline cache; the second took 263 ms, as the second old one did. The other demos' differences are the clock and noise.

Stress test, the average of two runs (b766c3d in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 15.1 | 23.3 (23.4) | 27.9 (31.9) |
| 2. animated | 800 | 14.8 | 25.9 (25.4) | 31.2 (35.2) |
| 3. movers and lights | 1,160 | 10.0 | 27.3 (26.8) | 33.2 (32.5) |
| 4. spawn churn | 1,160 | 0 | 28.5 (27.6) | 33.5 (31.4) |
| 5. double load | 1,860 | 23.2 | 31.2 (30.6) | 38.4 (35.1) |

Over the whole run: draw calls per frame 604 → 603; GPU 1.96 → 1.90 ms.

## b766c3d — Add soft shadows and occlusion from 3D shapes

Shapes now shade themselves (phase 2 of `docs/3D_TRANSITION.md`, "Shadows and occlusion from the shapes themselves").

- `vfx.shape_shadow(shape, at, toward, distance, light_size, reach, steps)` traces a shape from a point towards a light and covers the light's disc by how close the ray passes to the shape, `smoothstep(-1, 1, h · distance / (t · light_size))` at its closest, the same penumbra as `capsule_light`'s, so shadows from shapes and from capsules combine. `vfx.shape_occlusion(shape, at, normal, reach, samples)` compares the shape's distance at a few points out along the normal with how far out they are (it needs true distances, so a shape scaled down for marching is passed unscaled). Both are written per shape from new parts of `glsl/shape.glsl` (`shadow_<k>`, `occlusion_<k>`), each part only for shapes that use it (`ShapePart`, `shape_template_parts`), and both are in the look scripts. `vfx.array4(array, offset)` reads four values of a param, data or `lights_3d` array.
- Light Room's objects shadow themselves for lights 0..3, traced within twice their bounding radius and only where the light reaches the surface, and are occluded by their own creases and holes. Only the kinds that aren't convex (torus, blob, twisted and carved) do it, since the others can't shade themselves: the test is the same for a whole object, so whole groups of pixels skip the work. `solid_shape` returns the shape twice, for marching (the twisted box's distance scaled by 0.6) and exact, sharing every other case. Shadows between objects still come from capsules.
- The `shapes_3d` preset uses both: its ring shadows the column and its holes are dark inside.
- Frames: in Light Room's first scene 1,041 pixels changed, all on the blob (its lobes shade each other) and the carved box (its tunnels are dark inside, where light used to reach through the solid box); the flood and the deep are identical outside the text, and so is every other demo. `editor --check` passes, and every demo and the editor type-check, also for Windows.

Measured alternately with dbf7782 in one session, headless on the NVIDIA GPU, in the order old, new, new, old. The GPU's clock moved more than the change: the looks this change doesn't touch took 30–40% less time in one new run than in the others (`logo_look` 0.32 against 0.48–0.56 ms).

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 74.9 | 13.09 / 19.48 / 27.34 | 2 | 0.69 | 94% | 44 | 0 (36 from manifest in 7 ms) |
| Tower defense | 58.5 | 16.70 / 25.42 / 43.56 | 5 | 0.23 | 89% | 56 | 0 (42 from manifest in 9–10 ms) |
| Galcon | 57.0 | 16.84 / 25.96 / 36.93 | 3 | 0.75 | 94% | 39 | 0 (29 from manifest in 5 ms) |
| AlgoGame | 47.0 | 20.94 / 28.86 / 39.57 | 0 | 1.43 | 95% | 88 | 0 (24 from manifest in 4–5 ms) |
| Light Room | 32.4 | 30.38 / 41.18 / 49.38 | 0 | 2.29 | 97% | 302 | 0 (35 from manifest in 24–25 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.36 ms, `brick_look` 0.26 ms; Tower defense: `tree_look` 0.05 ms, `boulder_look` 0.05 ms; Galcon: `space_look` 0.53 ms, `planet_look` 0.18 ms; AlgoGame: `unless_hidden` 0.30 ms, `jelly_look` 0.26 ms, `light_splats_look` 0.25 ms; Light Room: `object_look` 0.63 ms, `room_look` 0.50 ms, `logo_look` 0.40 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 72.6 → 74.9 (+3%) | 0.67 → 0.69 (+2%) | 0.159 → 0.165 (+3%) | 0.310 → 0.185 (-40%) | 12.15 → 11.84 (-3%) | 43 → 44 (+3%) |
| Tower defense | 58.0 → 58.5 (+1%) | 0.18 → 0.23 (+29%) | 0.067 → 0.064 (-5%) | 0.252 → 0.263 (+5%) | 15.22 → 14.40 (-5%) | 58 → 56 (-4%) |
| Galcon | 55.7 → 57.0 (+2%) | 0.73 → 0.75 (+2%) | 0.208 → 0.192 (-8%) | 0.312 → 0.307 (-2%) | 15.97 → 15.46 (-3%) | 38 → 39 (+4%) |
| Stress test | 35.1 → 34.5 (-2%) | 1.76 → 1.85 (+5%) | 0.428 → 0.432 (+1%) | 2.266 → 2.253 (-1%) | 24.80 → 25.26 (+2%) | 85 → 87 (+2%) |
| AlgoGame | 48.2 → 47.0 (-3%) | 1.73 → 1.43 (-17%) | 2.268 → 2.314 (+2%) | 0.716 → 0.762 (+6%) | 16.38 → 16.85 (+3%) | 88 → 88 (+1%) |
| Light Room | 34.4 → 32.4 (-6%) | 2.73 → 2.29 (-16%) | 2.079 → 2.204 (+6%) | 0.528 → 0.570 (+8%) | 25.45 → 26.99 (+6%) | 284 → 302 (+6%) |

Only Light Room's objects changed; the other demos' differences are the clock and run-to-run noise (the old run's Breakout `render` of 0.31 ms is one slow run). Three more rounds of Light Room alone for 15 s each, with a still camera (`ROOM_CAMERA=still`), alternating: `object_look` took 0.655, 0.633 and 0.651 ms before and 0.859, 0.647 and 0.825 ms after; against `logo_look` + `room_look` + `cables_look` in the same run, 0.62–0.64 before and 0.79, 0.59 and 0.78 after. So the objects cost about 25% more (0.2 ms a frame, some 8% of Light Room's GPU time), in the two rounds that agree. A first version that also traced the convex kinds cost about 45% more.

Stress test, the average of two runs (dbf7782 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 16.8 | 26.0 (24.7) | 34.2 (31.1) |
| 2. animated | 800 | 15.4 | 27.4 (27.0) | 34.7 (33.6) |
| 3. movers and lights | 1,160 | 10.2 | 28.4 (28.5) | 32.0 (34.6) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 29.5 (29.4) | 33.7 (34.6) |
| 5. double load | 1,860 | 24.2 | 32.9 (32.3) | 42.1 (40.4) |

Over the whole run: draw calls per frame 605 → 606; GPU 1.76 → 1.85 ms.

## dbf7782 — Color 3D surfaces with 2D looks

Any 2D look can now be the material of a 3D surface (phase 2 of `docs/3D_TRANSITION.md`, "2D looks as surface materials").

- `vfx.surface(look, p, pixel)` evaluates a 2D look at `p`, the surface's coordinates, as `at` does, with its anti-aliasing made for pixels `pixel` look units wide: the prelude's `fill_aa` (and so `fill`, `stroke`, `glow`), `px()` and `shatter`'s edges read a macro, `LOOK_PX`, which the prelude defines as `u_px`. A look with a `surface` defines it first as `u_px * px_scale`, with a global `px_scale` set around each call (and saved and restored by a surface inside another's look), so other looks compile to the same code. The camera nodes keep the screen's `u_px`.
- `vfx.surface_pixel(distance, normal, dir)` gives the width of a screen pixel on a surface hit at `distance` along the camera ray, wider where the ray grazes it (at most 4 times), and `vfx.triplanar(look, pos, normal, scale, pixel, sharpness)` projects a look along the three axes of a shape's own space and blends the projections by the normal, each computed only where its weight (weights under 5% dropped) isn't 0, so a face pays for one look and an edge for two. All three are in the look scripts' builtins.
- The looks of `at` and `surface` are now functions `look_<k>(vec2 p)` of straight-line locals like `main` (`emit_look`), called with a position computed as a local, instead of `n<id>` functions in which every use of a shared node calls it again. So a look seen through `at` computes its shared parts once (tower defense's golems mirror their figure this way: `enemy_look` takes 0.023–0.032 ms instead of 0.088, with identical frames), and `at` and `surface` work inside a shape (a 2D look displacing a 3D surface).
- The editor's new preset `textured_3d` puts running-bond bricks on a rounded block with a dome melted onto it, through `triplanar` and `surface_pixel`.
- Frames are identical in every demo (Light Room's three scenes and the stress test outside their text). `editor --check` passes with the new preset, a scratch look with a surface inside a shape, a surface inside a surface's look and an `at` inside `lit` draws as expected, and every demo and the editor type-check, also for Windows.

Measured alternately with efd94c7 in one session, headless on the NVIDIA GPU, in the order old, new, new, old.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 73.8 | 13.09 / 21.93 / 32.98 | 8 | 0.67 | 95% | 53 | 0 (108 from manifest in 20–22 ms) |
| Tower defense | 55.3 | 17.33 / 29.85 / 42.55 | 5 | 0.16 | 94% | 78 | 0 (126 from manifest in 27–30 ms) |
| Galcon | 55.8 | 17.30 / 28.29 / 38.32 | 3 | 0.70 | 94% | 50 | 0 (87 from manifest in 16 ms) |
| AlgoGame | 48.0 | 20.49 / 26.81 / 47.53 | 2 | 1.62 | 95% | 102 | 0 (72 from manifest in 14–16 ms) |
| Light Room | 34.8 | 28.27 / 39.34 / 85.84 | 1 | 2.21 | 98% | 291 | 0 (68 from manifest in 46–51 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.36 ms, `brick_look` 0.25 ms; Tower defense: `tree_look` 0.04 ms, `boulder_look` 0.03 ms; Galcon: `space_look` 0.50 ms, `planet_look` 0.17 ms; AlgoGame: `unless_hidden` 0.40 ms, `light_splats_look` 0.31 ms, `jelly_look` 0.27 ms; Light Room: `object_look` 0.57 ms, `logo_look` 0.45 ms, `room_look` 0.37 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 75.2 → 73.8 (-2%) | 0.69 → 0.67 (-2%) | 0.158 → 0.162 (+3%) | 0.180 → 0.185 (+3%) | 11.85 → 12.03 (+2%) | 36 → 53 (+45%) |
| Tower defense | 57.6 → 55.3 (-4%) | 0.23 → 0.16 (-30%) | 0.068 → 0.075 (+10%) | 0.252 → 0.265 (+5%) | 15.23 → 16.06 (+5%) | 55 → 78 (+41%) |
| Galcon | 56.8 → 55.8 (-2%) | 0.74 → 0.70 (-5%) | 0.199 → 0.199 | 0.306 → 0.319 (+4%) | 15.61 → 15.96 (+2%) | 37 → 50 (+35%) |
| Stress test | 34.9 → 34.9 | 1.88 → 1.78 (-5%) | 0.426 → 0.420 (-1%) | 2.236 → 2.254 (+1%) | 24.98 → 24.98 | 81 → 125 (+54%) |
| AlgoGame | 47.4 → 48.0 (+1%) | 1.60 → 1.62 (+1%) | 2.282 → 2.288 | 0.735 → 0.745 (+1%) | 16.70 → 16.38 (-2%) | 87 → 102 (+17%) |
| Light Room | 34.9 → 34.8 | 2.46 → 2.21 (-10%) | 2.072 → 2.064 | 0.524 → 0.534 (+2%) | 25.02 → 25.10 | 270 → 291 (+8%) |

Tower defense's GPU time fell with its golems (`enemy_look`, see above); its other looks moved with the clock. Light Room's shaders changed only in the macro's name, and its unchanged looks dropped as much as the rest (`logo_look` 0.50 → 0.45 ms on average), so its 10% is the clock. Startup is higher because every shader's source changed (the prelude did): the worktree of efd94c7 started with an empty manifest, which holds only the sources it uses, while this tree's manifests keep two earlier versions of each source, compiled at startup, until they go unused for five runs (tower defense 126 entries, 42 used).

Stress test, the average of two runs (efd94c7 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 19.0 | 24.7 (24.8) | 30.2 (35.0) |
| 2. animated | 800 | 14.3 | 26.9 (27.1) | 33.3 (39.5) |
| 3. movers and lights | 1,160 | 9.5 | 29.0 (28.8) | 43.1 (39.0) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 29.7 (29.1) | 36.3 (34.2) |
| 5. double load | 1,860 | 21.5 | 32.5 (32.1) | 48.9 (45.0) |

Over the whole run: draw calls per frame 605 → 604; GPU 1.88 → 1.78 ms.

## efd94c7 — Preview 3D looks in the editor through an orbit camera

- Look scripts read the camera: `camera_origin`, `camera_dir` and `camera_pixel` are in `BUILTINS`.
- The editor treats a look whose shader reads the camera (`u_cameras`) as a 3D look and shows it through an orbit camera around the origin, which it puts in camera slot 0 every frame (`set_preview_camera`), centered on the preview and seeing 58° over the look's height: drag in the preview to turn it, ctrl+wheel to move it nearer or farther (3.2 m to start), right-click to put it back. The preview's info line shows the camera's distance and the controls.
- The `shapes_3d` preset uses the camera instead of a ray of its own.
- The editor opens a look script given on the command line (`odin run src/tools/editor -- FILE.look`).
- Checked with screenshots of the editor on `shapes_3d` from the start and from another orbit (from above, turned by 1 radian); `editor --check` passes, and every demo and the editor type-check, also for Windows.

No measurements: nothing a demo runs changed (no demo parses look scripts, and the engine's only change is three entries in the scripts' builtin table).

## 6f4400c — Add composable 3D shapes and a march node

The look language gets a 3D domain (phase 2 of `docs/3D_TRANSITION.md`). Until now, solids were a fixed list of nine kinds (`vfx.Solid`) hard-coded in the prelude's `sd_solid`, so a new shape meant editing the GLSL library.

- A shape is a float expression of `vfx.point3()`, the point in its own space (a vec4, w 0): primitives take a point (`sd_sphere`, `sd_box3`, `sd_cylinder`, `sd_ellipsoid`, `sd_torus`, `sd_capsule3`, through the prelude's `sd3_*`), distances combine with `min`/`max`, `smooth_union`, `smooth_subtract` and `smooth_intersect` (`smin`/`smax`), and the point is moved, turned, bent, repeated or displaced before it reaches them (`sub`, `rotate_x`/`y`/`z`, `repeat3`, and `noise`/`fbm` of a vec4, the prelude's new `vnoise3`/`fbm3`).
- `march(shape, origin, dir, bound, pix, steps)` sphere traces a shape, and `shape_normal`/`shape_at` evaluate it at a point. The code generator makes each shape a function `shape_<k>(vec3 q, ...)` (`emit_shape`) and writes its `march_<k>` and `normal_<k>` from the new template `glsl/shape.glsl`; the largest parts of the shape that don't depend on the point (`varies_with_point`, `collect_hoisted`: instance records, params, the camera, but not constants, so baked ones still fold) are computed once per pixel and passed in, so a step computes only what changes along the ray.
- `choose(index, cases...)` computes only the case it picks (an if-chain), so shapes picked per instance still share one shader.
- `march_solid`, `solid_normal`, `vfx.Solid` and `sd_solid` are gone. Light Room's nine kinds are compositions in its own `looks.odin` (`solid_shape`: one `choose`, the blob four spheres melted together, the twisted box a box whose point is turned around y by its height, the carved box a box with three tunnels subtracted), and its `Solid` enum keeps the engine's order, so its rooms are the same.
- The look scripts have the new nodes (`noise` and `fbm` take 3D points; `src/engine/vfx/script.odin` is formatted with odinfmt for the first time, which rewraps its builtin table, one line per builtin until now, so most of its diff is formatting), and the editor has a `shapes_3d` preset: a twisted, perforated column with a ring melted onto it and bumps from 3D noise, marched through a fixed camera, with occlusion probed by `shape_at`. `editor --check` compiles it, and the library check now compiles the shape template for one shape too.
- Frames are identical in every demo (Light Room's three scenes outside the frame-rate text; the stress test outside its text). A look marching a shape inside `lit` and `at`, which evaluate it from GLSL functions of their own, draws as expected. Every demo and the editor type-check, also for Windows.

Measured alternately with 6c3f05c in one session, headless on the NVIDIA GPU, in the order old, new, new, old. The GPU stayed at a high clock this time (Light Room 1.6–2.4 ms against 3.2–3.5 in the last entry), and its time still moved by 20–30% between runs of the same build (Light Room's old runs 1.63 and 2.12 ms, Breakout's new ones 0.48 and 0.63).

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 73.4 | 13.08 / 21.90 / 29.97 | 6 | 0.55 | 95% | 47 | 0 (72 from manifest in 14–15 ms) |
| Tower defense | 57.9 | 16.95 / 22.92 / 46.52 | 2 | 0.21 | 93% | 65 | 0 (84 from manifest in 19–20 ms) |
| Galcon | 54.2 | 17.91 / 28.65 / 44.93 | 4 | 0.64 | 95% | 49 | 0 (87 from manifest in 14–18 ms) |
| AlgoGame | 46.0 | 21.23 / 29.80 / 48.89 | 1 | 1.57 | 95% | 100 | 0 (72 from manifest in 13–15 ms) |
| Light Room | 33.2 | 29.51 / 41.42 / 51.12 | 0 | 2.19 | 97% | 265 | 0 (34 from manifest in 19–24 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.29 ms, `brick_look` 0.20 ms; Tower defense: `enemy_look` 0.08 ms, `boulder_look` 0.03 ms; Galcon: `space_look` 0.46 ms, `planet_look` 0.16 ms; AlgoGame: `unless_hidden` 0.38 ms, `light_splats_look` 0.31 ms, `jelly_look` 0.27 ms; Light Room: `object_look` 0.57 ms, `logo_look` 0.42 ms, `room_look` 0.36 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 72.1 → 73.4 (+2%) | 0.70 → 0.55 (-21%) | 0.162 → 0.166 (+2%) | 0.190 → 0.190 | 12.35 → 12.13 (-2%) | 40 → 47 (+18%) |
| Tower defense | 57.2 → 57.9 (+1%) | 0.17 → 0.21 (+20%) | 0.065 → 0.069 (+5%) | 0.251 → 0.253 (+1%) | 15.38 → 15.27 (-1%) | 54 → 65 (+19%) |
| Galcon | 57.2 → 54.2 (-5%) | 0.61 → 0.64 (+5%) | 0.199 → 0.204 (+3%) | 0.305 → 0.325 (+7%) | 15.46 → 16.44 (+6%) | 41 → 49 (+20%) |
| Stress test | 34.0 → 33.5 (-2%) | 1.98 → 1.67 (-15%) | 0.429 → 0.447 (+4%) | 2.306 → 2.301 | 25.59 → 26.05 (+2%) | 86 → 124 (+44%) |
| AlgoGame | 46.8 → 46.0 (-1%) | 1.62 → 1.57 (-3%) | 2.278 → 2.329 (+2%) | 0.764 → 0.774 (+1%) | 16.93 → 17.19 (+2%) | 92 → 100 (+9%) |
| Light Room | 33.9 → 33.2 (-2%) | 1.87 → 2.19 (+17%) | 2.138 → 2.150 (+1%) | 0.548 → 0.561 (+2%) | 25.75 → 26.32 (+2%) | 302 → 265 (-12%) |

Light Room's objects are the only looks whose shader changed in substance: they now compute every kind's point-independent values (the blob's centers among them) once per pixel and pass 17 values into the march, instead of five. Their GPU time, against the looks this change doesn't touch: `object_look` / (`logo_look` + `room_look`) was 0.50–0.78 in this round and an earlier one of Light Room alone, both builds overlapping. Three more rounds of 15 s each with a still camera (`ROOM_CAMERA=still`, so that the objects cover the same pixels in every run): `object_look` 0.351, 0.408, 0.335 ms before, 0.298, 0.327, 0.309 ms after, and the ratio 0.420 before, 0.430 after. So the objects cost the same, and the 17% in the table is the clock.

Startup is higher because every shader's source changed (the prelude did): the manifests keep the earlier sources, compiled at startup, until they have gone unused for five runs (Breakout 72 entries, 36 used).

Stress test, the average of two runs (6c3f05c in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 21.0 | 26.1 (25.3) | 33.5 (32.5) |
| 2. animated | 800 | 16.5 | 27.6 (27.4) | 33.7 (35.2) |
| 3. movers and lights | 1,160 | 10.3 | 29.5 (29.1) | 36.5 (37.2) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 31.6 (31.0) | 53.0 (44.1) |
| 5. double load | 1,860 | 26.1 | 33.7 (33.0) | 46.0 (53.3) |

Over the whole run: draw calls per frame 604 → 605; GPU 1.98 → 1.67 ms.

## 6c3f05c — Draw depth layers multisampled so their edges need no sorting

A depth layer's edge pixels write depth too, so until now it still needed back-to-front order for its edges, and Light Room split its objects into buckets between the letters, the jet and the plants in depth, one draw each. Depth layers can now be multisampled, which makes edges right in any order:

- `set_layer_samples(z, n)` (`entity.odin`; 2, 4 or 8, as many as the GPU supports, `gfx_target_samples`) draws the layer like a resolution layer of divisor 1 (or its own) into a multisampled image with a multisampled depth image (`Layer.multi`), resolved into the layer's image (`gfx_resolve_target`, `vk_resolve_target`) and laid over the screen premultiplied. Pipelines take the target's sample count (`VkPipelineKey.samples`), with alpha factors that keep the image premultiplied.
- `vfx.depth`'s color goes through the prelude's `cover_samples`: on a multisampled target it covers `round(coverage · samples)` samples, those farthest along the coverage's derivatives (the standard sample locations), and divides the color by the coverage. The push constants' camera slot became `u_draw` (camera, samples, premultiplied), so the push constants are now full (160 bytes).
- `vfx.depth(..., write = false)` makes a look tested at its depth without writing it (`Program.depth` is `.Test`, the source carries `DEPTH_TEST_ONLY_MARKER`), for translucent looks. On a sorted multisampled depth layer, `batch_layer` draws the depth writers first, then the rest back to front.
- Light Room's objects and reflection layers have 8 samples (`ROOM_SAMPLES`; 1 = off), so its objects are one instanced draw per view: 22 draw calls per frame → 17. The water, drops, jet, fans and corals are tested without writing depth (the corals' branches overlap at every joint, and written they showed aliased lines where they cross).
- Fixed: creating a target's depth image could leave a stale pointer to the target's image (the images array grows), which crashed in Light Room's deep scene once the reflection layer had its own image.
- Frames: Light Room with `ROOM_SAMPLES=1` is identical to before in its three scenes. With 8 samples, edges are quantized to eighths: pixels differing by more than 2% are 7.5, 0.9 and 23.6 per scene (4 samples: 24, 11 and 61), and at most 25 in the flood at five times. Drawing the objects layer unsorted changed 75, 130 and 15 pixels without multisampling and 0, 27 and 0 with it (the flood's from translucent looks). Crossings inside one pixel are still aliased. The other demos' frames are identical. Validation is clean in Light Room's scenes, `editor --check` passes, and every demo and the editor type-check, also for Windows.

Measured alternately with 54eb4dc in one session, headless on the NVIDIA GPU, three rounds; the tables leave out the first round, since the new code's first run compiled every shader again (the header and prelude changed: 257 ms in Breakout, 356 ms in the stress test, up to 73 ms each), which raised its `render` (stress test 3.77 ms) and startup. The rounds below are old then new, then new then old. The GPU clock hit the new runs in both: every look of Breakout, Galcon and tower defense took 1.5–2× as long, the trivial ones as much as the others, whereas the first round's new run matched the old one (Breakout 0.92 against 0.93 ms, tower defense 0.48 against 0.48). Short runs afterwards with the clock logged (12 s, alternately, twice each; the GPU between P8 at 300–400 MHz and P5 at 750 MHz) agree with the first round: Breakout 0.80 and 0.84 ms against 0.87 and 1.22, tower defense 0.46 and 0.44 against 0.41 and 0.42.

Startup is higher only because the manifests held both versions of the prelude from development, compiled until they drop out (Breakout 72 entries, 36 used).

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 72.2 | 13.99 / 21.96 / 37.10 | 3 | 1.80 | 96% | 39 | 0 (72 from manifest in 12 ms) |
| Tower defense | 57.3 | 17.21 / 23.29 / 33.18 | 0 | 1.00 | 92% | 53 | 0 (84 from manifest in 15–16 ms) |
| Galcon | 53.2 | 19.19 / 22.57 / 28.87 | 0 | 2.52 | 93% | 34 | 0 (58 from manifest in 8–9 ms) |
| AlgoGame | 48.2 | 20.86 / 28.87 / 50.23 | 3 | 3.01 | 96% | 71 | 0 (48 from manifest in 7 ms) |
| Light Room | 36.8 | 26.37 / 36.13 / 51.18 | 0 | 3.52 | 98% | 220 | 0 (34 from manifest in 17–19 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.94 ms, `brick_look` 0.69 ms; Tower defense: `enemy_look` 0.42 ms, `terrain_look` 0.20 ms; Galcon: `space_look` 1.79 ms, `planet_look` 0.61 ms; AlgoGame: `unless_hidden` 0.63 ms, `jelly_look` 0.57 ms, `light_splats_look` 0.57 ms; Light Room: `object_look` 0.84 ms, `logo_look` 0.72 ms, `cables_look` 0.61 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 71.8 → 72.2 | 0.92 → 1.80 (+95%) | 0.135 → 0.135 | 0.198 → 0.279 (+42%) | 12.55 → 12.43 (-1%) | 32 → 39 (+20%) |
| Tower defense | 59.3 → 57.3 (-3%) | 0.49 → 1.00 (+107%) | 0.057 → 0.056 (-2%) | 0.314 → 0.350 (+12%) | 14.24 → 15.16 (+6%) | 47 → 53 (+13%) |
| Galcon | 56.2 → 53.2 (-5%) | 1.13 → 2.52 (+122%) | 0.174 → 0.165 (-6%) | 0.381 → 0.417 (+10%) | 15.25 → 16.45 (+8%) | 31 → 34 (+11%) |
| Stress test | 36.4 → 35.8 (-2%) | 2.98 → 3.75 (+26%) | 0.357 → 0.339 (-5%) | 2.034 → 2.071 (+2%) | 24.12 → 24.61 (+2%) | 66 → 75 (+15%) |
| AlgoGame | 47.5 → 48.2 (+2%) | 3.09 → 3.01 (-3%) | 2.040 → 1.998 (-2%) | 0.957 → 0.943 (-1%) | 16.89 → 16.62 (-2%) | 70 → 71 (+1%) |
| Light Room | 34.4 → 36.8 (+7%) | 4.69 → 3.52 (-25%) | 1.869 → 1.859 (-1%) | 0.714 → 0.516 (-28%) | 25.61 → 23.89 (-7%) | 223 → 220 (-1%) |

Light Room's GPU time per run: 3.19 (old) and 3.41 (new) in the first round, 5.83 and 3.60 in the second, 3.44 (new) and 3.54 (old) in the third, so the multisampled objects cost about what the buckets saved: `object_look` 1.15 → 0.79 ms (7 draws → 2), while `cables_look`, the first look drawn into the multisampled image, went 0.11 → 0.61 ms (the cost of the bigger image and its clear lands there). Its `render` is 18–28% lower with fewer draws to batch. Headless runs with 1, 4 and 8 samples put the objects' multisampling at about 5% of Light Room's GPU time (3.27–3.33, 3.43–3.56 and 3.47–3.86 ms).

Stress test, the average of two runs (54eb4dc in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.7 | 20.9 (21.7) | 25.6 (36.3) |
| 2. animated | 800 | 12.7 | 26.0 (27.3) | 33.8 (35.5) |
| 3. movers and lights | 1,160 | 8.4 | 29.6 (28.9) | 35.7 (35.7) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 30.5 (27.6) | 34.6 (34.7) |
| 5. double load | 1,860 | 19.6 | 34.7 (32.1) | 47.8 (40.8) |

Over the whole run: draw calls per frame 599 → 591; GPU 2.98 → 3.75 ms (the GPU's clock, as above; 2.46 against 2.51 ms in the first round).

## 54eb4dc — Send 3D lights once per frame in the frame block

Light Room's 24 lights (192 values) were a parameter array that the game copied into every lit entity every frame, so each lit look's instance record carried them (48 vec4s).

- `set_lights_3d([]Light3D)` (`lights.odin`) sets up to `MAX_LIGHTS_3D` (32) lights in the world: position, reach, linear color and intensity, `vfx.LIGHT_STRIDE` values each. They go into the frame block after the cameras (`frame_block` in `vk_draw.odin`; `u_lights3d` in `header.glsl` and `header_vk.glsl`).
- `vfx.lights_3d(count)` reads the first `count` of them as an array for `point_lights`, `capsule_shadows` and `haze_lights`: a third array kind (`count[1]` = `LIGHTS_3D_ARRAY`) that takes no slots and is read with the prelude's `lget`/`lget4`. Looks that read it count as animated, like the camera nodes.
- Light Room reads its lights that way and hands them to the engine once per frame, next to its cameras; `set_shared` no longer copies them, and the shadow buffer no longer calls it.
- Frames are identical in every demo (Light Room outside the frame-rate text, in its three scenes and in the flood at five times). The header changed, so every shader is compiled again once; the stress test, whose stages follow wall time, drew the same frame again once the caches were warm. Validation is clean in Light Room's scenes, `editor --check` passes, and every demo and the editor type-check, also for Windows.

Measured alternately with 2d5665a in one session, two rounds, headless on the NVIDIA GPU. The GPU's clock moved a lot during these rounds (it idles at 210 MHz between runs and doesn't always clock up for the light demos), so the GPU times of the first round's old runs are low: Galcon 0.48 ms in one old run and 2.19 ms in the other, Breakout 0.56 and 1.10 ms. The CPU times of the light demos follow it, since `render` waits for the GPU there.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 71.3 | 14.69 / 17.23 / 245.41 | 1 | 2.26 | 96% | 31 | 0 (36 from manifest in 6 ms) |
| Tower defense | 58.2 | 17.04 / 19.17 / 78.06 | 1 | 1.04 | 92% | 42 | 0 (42 from manifest in 7 ms) |
| Galcon | 53.7 | 19.03 / 21.43 / 28.51 | 0 | 2.56 | 93% | 28 | 0 (29 from manifest in 4 ms) |
| AlgoGame | 46.8 | 22.26 / 27.57 / 38.66 | 0 | 3.71 | 97% | 67 | 0 (24 from manifest in 3–4 ms) |
| Light Room | 32.8 | 32.60 / 38.67 / 48.19 | 0 | 6.01 | 98% | 205 | 0 (34 from manifest in 15 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 1.17 ms, `brick_look` 0.85 ms, `explosion_look` 0.21 ms; Tower defense: `enemy_look` 0.44 ms, `terrain_look` 0.20 ms; Galcon: `space_look` 1.81 ms, `planet_look` 0.62 ms; AlgoGame: `jelly_look` 0.77 ms, `unless_hidden` 0.75 ms, `light_splats_look` 0.66 ms; Light Room: `object_look` 1.63 ms, `logo_look` 1.50 ms, `room_look` 1.12 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 77.7 → 71.3 (-8%) | 0.83 → 2.26 (+171%) | 0.144 → 0.131 (-9%) | 0.211 → 0.368 (+74%) | 11.46 → 12.54 (+9%) | 36 → 31 (-12%) |
| Tower defense | 58.3 → 58.2 | 0.41 → 1.04 (+153%) | 0.060 → 0.053 (-11%) | 0.286 → 0.381 (+33%) | 14.48 → 14.84 (+2%) | 46 → 42 (-9%) |
| Galcon | 56.9 → 53.7 (-6%) | 1.33 → 2.56 (+92%) | 0.177 → 0.164 (-8%) | 0.349 → 0.414 (+19%) | 15.27 → 16.28 (+7%) | 30 → 28 (-6%) |
| Stress test | 35.6 → 33.3 (-6%) | 3.63 → 5.15 (+42%) | 0.350 → 0.334 (-5%) | 2.059 → 2.366 (+15%) | 24.79 → 26.39 (+6%) | 69 → 63 (-8%) |
| AlgoGame | 48.5 → 46.8 (-3%) | 3.21 → 3.71 (+16%) | 1.982 → 1.970 (-1%) | 1.000 → 1.060 (+6%) | 16.50 → 17.15 (+4%) | 68 → 67 (-2%) |
| Light Room | 33.6 → 32.8 (-3%) | 5.48 → 6.01 (+10%) | 1.882 → 1.879 | 0.778 → 0.792 (+2%) | 26.18 → 26.97 (+3%) | 207 → 205 (-1%) |

A third round in the other order, the new code first, shows no difference:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 74.6 → 75.4 (+1%) | 0.96 → 0.93 (-3%) | 0.134 → 0.135 (+1%) | 0.199 → 0.207 (+4%) | 12.05 → 11.93 (-1%) | 31 → 31 (-2%) |
| Galcon | 59.4 → 59.4 | 1.00 → 1.01 (+2%) | 0.156 → 0.161 (+3%) | 0.357 → 0.342 (-4%) | 14.10 → 14.32 (+2%) | 29 → 29 (+1%) |
| Light Room | 37.8 → 37.8 | 3.18 → 3.29 (+3%) | 1.918 → 1.941 (+1%) | 0.588 → 0.575 (-2%) | 23.01 → 23.02 | 211 → 209 (-1%) |
| Stress test | 38.4 → 38.1 (-1%) | 2.41 → 2.57 (+7%) | 0.351 → 0.343 (-2%) | 2.020 → 2.068 (+2%) | 22.77 → 22.88 (+1%) | 64 → 66 (+3%) |

The stress test's stages in that round: 21.6 (20.9), 24.8 (25.6), 27.8 (27.5), 27.5 (27.2) and 29.1 (29.8) ms per frame, 2d5665a in parentheses. Its GPU time is within the clock's swings seen above.

So the change costs nothing measurable, and saves nothing measurable either: Light Room's copies were a few kilobytes per frame. What it removes is the per-entity light list, the first part of a light buffer (blocker 7 in `docs/3D_TRANSITION.md`).

Stress test, the average of two runs (2d5665a in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.6 | 20.7 (22.7) | 26.3 (28.6) |
| 2. animated | 800 | 11.9 | 27.8 (26.4) | 30.6 (30.2) |
| 3. movers and lights | 1,160 | 8.3 | 32.0 (28.4) | 37.6 (34.9) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 34.9 (31.3) | 42.7 (40.0) |
| 5. double load | 1,860 | 19.2 | 37.3 (33.9) | 42.3 (43.3) |

Over the whole run: draw calls per frame 598 → 587; GPU 3.63 → 5.15 ms (the GPU's clock, as above).

## 2d5665a — Place instanced records in 3D in the engine

Light Room's object buckets, corals and drops are instanced looks, one quad per record, and the game projected every record through its camera, culled and sorted them itself, after the letters, cables and jet had moved to the engine's 3D entities (24cdc43).

- `set_instances_3d(id, name, records, spheres, order)` sets an instanced look's records with an `eng.Sphere` around what each draws. The engine keeps them and places them in every frame, through the camera of the entity's layer, as it places 3D entities (`place_3d_records`, at the end of `place_3d_entities`): it writes each record's first four values, its quad. With `.Far_To_Near`, the default, it sorts them farthest first by their sphere's center and leaves out those out of view; with `.Kept` they keep their order and index, for arrays read by `vfx.instance_index` beside them, and those out of view get an empty quad. `set_instances` undoes it.
- Light Room's buckets use `.Kept`, since each object's nearest occluders are a data array read by its index; the corals and drops are sorted and culled by the engine. The drops now sort by the center of their smear instead of their head, which changes no frame.
- Frames are identical in every demo (Light Room outside the frame-rate text, in its three scenes and in the flood at 4, 6, 8, 11 and 14 s, with drops on screen; the stress test outside its label). Validation is clean in Light Room's scenes; every demo and the editor type-check, also for Windows.

Measured alternately with 9de4f03 in one session, two rounds, headless on the NVIDIA GPU. The machine ran slower in this session than in the previous entry's (Breakout 71–74 FPS against 89 there), so compare within this entry.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 70.8 | 13.53 / 20.49 / 909.20 | 6 | 0.71 | 95% | 45 | 0 (36 from manifest in 6–14 ms) |
| Tower defense | 56.8 | 16.83 / 28.52 / 39.30 | 7 | 0.20 | 95% | 71 | 0 (42 from manifest in 8–23 ms) |
| Galcon | 55.8 | 17.01 / 29.33 / 49.18 | 4 | 0.71 | 94% | 34 | 0 (29 from manifest in 4–7 ms) |
| AlgoGame | 46.9 | 21.12 / 27.57 / 32.69 | 0 | 1.59 | 95% | 88 | 0 (24 from manifest in 4–7 ms) |
| Light Room | 35.3 | 28.01 / 36.80 / 52.96 | 0 | 2.24 | 98% | 273 | 0 (34 from manifest in 18–21 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.38 ms, `brick_look` 0.27 ms; Tower defense: `enemy_look` 0.08 ms, `boulder_look` 0.03 ms; Galcon: `space_look` 0.51 ms, `planet_look` 0.17 ms; AlgoGame: `unless_hidden` 0.37 ms, `light_splats_look` 0.28 ms, `jelly_look` 0.28 ms; Light Room: `object_look` 0.73 ms, `logo_look` 0.41 ms, `room_look` 0.40 ms.

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 74.2 → 70.8 (-5%) | 0.70 → 0.71 (+2%) | 0.155 → 0.168 (+8%) | 0.184 → 0.514 (+179%) | 12.00 → 12.28 (+2%) | 38 → 45 (+19%) |
| Tower defense | 57.4 → 56.8 (-1%) | 0.22 → 0.20 (-8%) | 0.067 → 0.066 (-1%) | 0.253 → 0.253 | 15.43 → 15.59 (+1%) | 58 → 71 (+23%) |
| Galcon | 54.8 → 55.8 (+2%) | 0.75 → 0.71 (-5%) | 0.196 → 0.193 (-2%) | 0.311 → 0.303 (-3%) | 16.30 → 15.87 (-3%) | 45 → 34 (-24%) |
| Stress test | 34.7 → 33.6 (-3%) | 1.84 → 1.87 (+2%) | 0.418 → 0.431 (+3%) | 2.181 → 2.271 (+4%) | 25.24 → 25.91 (+3%) | 85 → 85 |
| AlgoGame | 45.2 → 46.9 (+4%) | 1.68 → 1.59 (-5%) | 2.304 → 2.292 | 0.745 → 0.750 (+1%) | 17.66 → 16.89 (-4%) | 88 → 88 (+1%) |
| Light Room | 33.0 → 35.3 (+7%) | 2.45 → 2.24 (-9%) | 2.195 → 2.104 (-4%) | 0.587 → 0.597 (+2%) | 26.48 → 24.61 (-7%) | 265 → 273 (+3%) |

- Light Room: its `buckets` zone takes 0.175 → 0.137 ms and `update` 0.09 ms less, while `render`, where the records are now placed, takes 0.01 ms more.
- Breakout's `render` comes from one stall in the first new run (a 909 ms frame, 159 ms in `render`); the other new run took 0.180 ms, as did 9de4f03's, and a third pair took 0.209 (9de4f03) and 0.193 ms (new).
- The stress test, which uses none of this, came out 3–4% slower in `update`, `render` and `present`, the new runs always following the old ones. Run in the other order, new first, the two took the same time (`render` 2.274 ms new, 2.284 ms 9de4f03; `update` 0.439 and 0.445 ms), so that is the machine slowing down during the session.
- Startup moved both ways by up to 13 ms (tower defense up, Galcon down).

Stress test, the average of two runs (9de4f03 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 16.7 | 25.6 (25.2) | 30.9 (29.3) |
| 2. animated | 800 | 15.0 | 27.2 (26.9) | 33.9 (30.6) |
| 3. movers and lights | 1,160 | 9.4 | 29.5 (28.7) | 36.0 (35.2) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 30.4 (29.6) | 34.6 (34.0) |
| 5. double load | 1,860 | 25.7 | 35.5 (33.1) | 50.6 (44.3) |

Over the whole run: draw calls per frame 604 → 602; GPU 1.84 → 1.87 ms.

## 9de4f03 — Choose the GPU by kind, with a low-power preference for light games

Until now the engine drew with the first GPU in the Vulkan loader's order that could present to the window, which on a laptop with hybrid graphics is the integrated one driving the screen, whatever the game.

- `InitOptions.gpu` (`GpuPreference`): `.High_Performance`, the default, ranks a dedicated GPU first, then an integrated one, a virtual one, any other, and a CPU (software rendering) last; `.Low_Power` puts an integrated GPU first. Ties keep the loader's order. Breakout, tower defense, Galcon and the editor ask for low power; AlgoGame, Light Room and the stress test keep the default.
- On Windows the engine takes the first GPU in the loader's order, which there follows the order Windows prefers for the program (its graphics settings, the drivers' profiles), unless the game sets `InitOptions.gpu_over_os`.
- `ZSE_GPU` still picks a GPU by part of its name, and now also by kind (`discrete`, `integrated`, `virtual`, `cpu`); when nothing matches, it lists the GPUs that can present.
- On this laptop's own screen the light demos get the Intel Iris Xe and the others the NVIDIA RTX 3070 (on which Light Room ran at 163 FPS against 77 on the Intel GPU, see the entry for 24cdc43). Under Xvfb only the NVIDIA GPU can present, so headless runs and benchmarks are unchanged.
- Frames are identical in every demo; every demo and the editor type-check, also for Windows.

Measured alternately with 3bdcabe in one session, two rounds, headless (both on the NVIDIA GPU).

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 89.5 | 11.03 / 15.69 / 25.10 | 4 | 0.68 | 95% | 35 | 0 (36 from manifest in 6–8 ms) |
| Tower defense | 59.5 | 16.75 / 18.98 / 29.41 | 0 | 0.23 | 79% | 49 | 0 (42–84 from manifest in 7–14 ms) |
| Galcon | 59.6 | 16.71 / 18.15 / 25.90 | 0 | 0.75 | 82% | 31 | 0 (29–58 from manifest in 4–8 ms) |
| AlgoGame | 56.6 | 17.34 / 23.23 / 32.48 | 0 | 1.48 | 96% | 74 | 0 (24–48 from manifest in 4–7 ms) |
| Light Room | 39.3 | 25.24 / 31.24 / 36.52 | 0 | 2.33 | 98% | 213 | 0 (34 from manifest in 15–16 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.35 ms, `brick_look` 0.25 ms; Tower defense: `enemy_look` 0.09 ms, `boulder_look` 0.04 ms; Galcon: `space_look` 0.53 ms, `planet_look` 0.18 ms; AlgoGame: `unless_hidden` 0.40 ms, `light_splats_look` 0.32 ms, `jelly_look` 0.25 ms; Light Room: `object_look` 0.97 ms, `logo_look` 0.36 ms, `room_look` 0.36 ms.

Compared with 3bdcabe: within noise. FPS within 1, `update` and `render` within 0.07 ms, GPU time moved both ways (Light Room 2.69 → 2.33 ms, Breakout 0.65 → 0.68). Startup is up to 7 ms longer where the main checkout's shader manifest still held stale entries from before 3bdcabe changed the prelude (tower defense compiled 84 entries in one run, 42 in the other); they are dropped after five unused runs.

Stress test, the average of two runs (3bdcabe in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 13.7 | 20.7 (20.7) | 25.6 (27.0) |
| 2. animated | 800 | 13.1 | 24.4 (23.3) | 34.3 (30.2) |
| 3. movers and lights | 1,160 | 8.6 | 26.0 (25.2) | 33.1 (34.5) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 25.5 (25.5) | 28.6 (31.1) |
| 5. double load | 1,860 | 19.8 | 27.2 (27.1) | 31.7 (32.3) |

Over the whole run: draw calls per frame 605 on both; GPU 1.70 → 1.58 ms.

## 3bdcabe — Add depth layers and draw Light Room's objects with depth

Third step of phase 1 of `docs/3D_TRANSITION.md`: layers can have a depth buffer, so that surfaces that cross each other are cut where they meet, whatever order they are drawn in.

- `vfx.depth(color, distance, coverage)`, as a look's root, writes the distance along the camera ray as depth (`gl_FragDepth`, mapped to t / (t + 1) by the prelude's `depth_value`) wherever the look covers the pixel; where it doesn't (coverage 0), the pixel fails the depth test and nothing is drawn there, which drops nothing that would show. Such shaders start `main` with `gl_FragDepth = 1.0`.
- `set_layer_depth(z, on)`: the layer's draws test against a depth image (32-bit float) beside the image they draw into (the screen, or the layer's own image if it is drawn small), made the first time a depth layer draws into it and cleared whenever that image is cleared. Looks with `vfx.depth` test and write it; every other draw is tested at z = 0, which always passes, so 2D looks and glows draw as before.
- Batching and draw calls keep depth and non-depth draws apart, as they do cameras. `submit_draws` sets the depth state per step (`vk_set_depth`), which restarts dynamic rendering with or without the depth image; pipelines have a depth mode (none, test, test and write).
- Edges still need back-to-front order: a partly covered edge pixel writes its depth too, so something farther drawn after it is hidden there. Writing depth only where a pixel is fully covered would drop every edge drawn over something farther (a pixel that fails the test loses its color), and a depth-only pre-pass would run every look twice.
- Light Room: the objects layer and the reflection layer have depth (`ROOM_DEPTH=off` turns it off). The objects, letters, cables, pipe letters and the jet write it. The bolts at the back of the hatch's lid now show (the lid's plate, sorted by its center, covered them), the cables pass behind the letters' bodies instead of over them, and the lamp's bulb is cut where it sits in its shade. The corals don't write depth: their branches overlap at every joint, where the order of their round ends showed as dark specks along the edges.
- Frames: with `ROOM_DEPTH=off`, identical to 24cdc43 in Light Room's scene 1, flood and deep. With depth, 160 pixels change in scene 1 and 70 in the flood, all where things meet as above; the deep is unchanged. The other demos' frames are identical. Validation is clean, and the editor's `--check` and every demo (also for Windows) pass.

Measured alternately with 24cdc43 in one session, two rounds of every demo, with this commit's Light Room also run with `ROOM_DEPTH=off` in each round, then two more rounds of the stress test alone. The GPU slowed down after the first run (Light Room's median frame 27.4 ms in 24cdc43's first run, 31.3 ms in every run after it), so the first round is uneven; the comparisons below use the second round where it matters.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 77.3 | 13.09 / 16.99 / 32.79 | 4 | 1.65 | 96% | 34 | 0 (72 from manifest in 10–11 ms) |
| Tower defense | 59.7 | 16.73 / 18.94 / 28.15 | 0 | 1.04 | 91% | 48 | 0 (84 from manifest in 14 ms) |
| Galcon | 55.2 | 18.42 / 21.03 / 27.43 | 0 | 2.54 | 93% | 30 | 0 (58 from manifest in 7 ms) |
| AlgoGame | 48.6 | 21.49 / 24.96 / 33.50 | 0 | 3.57 | 97% | 66 | 0 (48 from manifest in 6 ms) |
| Light Room | 34.2 | 31.32 / 36.40 / 43.78 | 0 | 5.48 | 98% | 238 | 0 (66–68 from manifest in 28–29 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.86 ms, `brick_look` 0.63 ms; Tower defense: `enemy_look` 0.44 ms, `terrain_look` 0.20 ms; Galcon: `space_look` 1.80 ms, `planet_look` 0.61 ms; AlgoGame: `unless_hidden` 0.73 ms, `jelly_look` 0.73 ms, `light_splats_look` 0.64 ms; Light Room: `object_look` 1.47 ms, `logo_look` 1.39 ms, `room_look` 0.99 ms.

Compared with 24cdc43:

- Light Room: depth costs nothing measurable. With and without it in this commit: GPU 5.52 → 5.48 ms, `render` 0.762 → 0.764 ms, FPS 34.4 → 34.2. Against 24cdc43 in the second round: GPU 5.63 → 5.59 ms, `render` 0.769 → 0.764 ms, FPS 33.9 → 34.1.
- The 2D demos: GPU time and FPS within noise (second round: Breakout 2.18 → 2.13 ms, Galcon 2.49 → 2.58, AlgoGame 3.62 → 3.55). `render` is 0.00–0.04 ms higher (tower defense 0.319 → 0.336 ms, Galcon 0.392 → 0.408, the stress test 1.956 → 1.992 over four rounds), at the edge of the spread between runs: a depth check per draw call and in batching.
- Stress test: the first round's run of 24cdc43 was the cool one (GPU 2.94 ms against 4.97). The second round matched (GPU 4.73 and 4.74 ms), and so did two more alternating rounds of the stress test alone (stage 5 at 27.9 and 28.3 ms before, 28.1 and 28.7 ms after; GPU 2.46 and 2.52 ms before, 2.53 and 2.46 ms after). The table below averages all four rounds, the cool first run included.
- Startup is 5–70 ms longer here only because the main checkout's shader manifest still held the old version of every shader (each one's source includes the prelude, which changed), and compiled both: 72 entries instead of 36 for Breakout. The old entries are dropped after five runs that don't use them.

Stress test, the average of four runs (24cdc43 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.5 | 20.1 (19.9) | 23.0 (22.7) |
| 2. animated | 800 | 11.8 | 25.0 (25.5) | 29.2 (32.2) |
| 3. movers and lights | 1,160 | 8.3 | 28.2 (27.2) | 32.3 (31.7) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 30.0 (28.1) | 37.1 (36.6) |
| 5. double load | 1,860 | 18.8 | 32.0 (29.6) | 39.2 (36.9) |

Over the whole run: draw calls per frame 597 → 594; GPU 3.16 → 3.68 ms (the first round's cool run of 24cdc43 included).

## 24cdc43 — Make Vulkan the only renderer and place 3D entities from their bounds

The OpenGL renderer and raylib are gone; Vulkan, until now behind `ZSE_BACKEND=vulkan`, draws everything. Then the second step of phase 1 of `docs/3D_TRANSITION.md`: the engine places, culls and sorts entities that have 3D bounds, which Light Room did itself for each one every frame.

**Vulkan only:**

- Engine: the OpenGL half of every `gfx_*` procedure and of the input procedures, `gpu_posix.odin`, `gpu_windows.odin` and the GL code of `gpu.odin` (program binaries, float targets, timer queries, GL shader checks) are removed, as are `Backend`, `ZSE_BACKEND`, `InitOptions.backend` and `opengl_only`. `check_glsl_library` compiles the library with shaderc.
- No raylib: the engine has its own `Color` (`vfx.Color`, the same 8-bit RGBA), `Vector2`, `Rectangle`, `Camera2D`, `Texture` and `RenderTarget`, `WHITE`/`BLACK`/`BLANK`, raylib's color helpers (`color_from_hsv`, `color_from_normalized`, `color_brightness`, `point_in_rect`) and the 2D camera matrix (`types.odin`), and `Key`/`MouseButton` enums with GLFW's values under raylib's names. The demos use `eng.Color` and friends instead of `rl.*`; the flake no longer provides raylib or libGL.
- Tools draw with `draw2d.odin` (`draw_rect`, `draw_rect_lines`, `draw_label`, `label_width`, `begin_clip`/`end_clip`). The editor's interface uses it, so the editor runs on Vulkan; its `--check` passes and its screen looks as before.
- Windows: with raylib gone, nothing excludes the Vulkan code there, and every demo and the editor type-check for Windows (`-target:windows_amd64`; shaderc is `shaderc_shared.lib` there). `profiler_windows.odin` declares `K32GetProcessMemoryInfo` itself, which `core:sys/windows` lacks; it didn't type-check before. Not run on Windows.
- `benchmark.py summary` compares two single-backend sets across backends (an older commit's OpenGL runs against Vulkan).
- Reformatting: the files this commit touches that weren't in odinfmt's style yet (most demos' looks, `bins.odin`, `lights.odin`, the editor's `ui.odin` and `text_editor.odin`) are formatted too, which changes no code.

**3D entities:**

- `set_bounds(id, points, sort_from)` (`camera3d.odin`) gives an entity points in the world: a box's or a sphere's corners, or up to `MAX_BOUND_POINTS` (24) around a curved shape. Optionally it also takes a point to sort from. `clear_bounds` makes the entity 2D again. Bounds live in a map beside the entities, so a 2D entity carries nothing more than a `culled` flag.
- At the start of `render`, before layer images and batching, `place_3d_entities` projects each entity's points through the camera its layer draws with (`screen_quad`). The screen rectangle becomes the entity's quad, the entity is culled when nothing of it is in view, and with a sort point its sort key becomes that point's distance from the camera. `Entity.culled` is separate from `visible`, which stays the game's: culled entities are neither drawn nor counted when deciding whether a layer image is empty.
- Light Room: the letters (both views), the pipe letters, the cables, the jet and the fans set bounds instead of calling `screen_quad` and `set_sort_key`. The letters also set a sort point. The cables and the jet keep their own sort keys, since the drops are split by the jet's key during `update`. Instanced records (object buckets, corals, drops) are still placed by the game.

**Frames:** identical to 09d5c4a's Vulkan backend in every demo (`ZSE_SHOT` at a fixed step) and in Light Room's scene 1, flood and deep, apart from the frame-rate text and the stress test's label at the top. Validation is clean in every demo, the editor and Light Room's three scenes.

Measured in two stages, each alternately in one session on the virtual display: the renderer change against 09d5c4a on both of its backends (OpenGL, its default, and Vulkan), two rounds each after a short warm-up run of every demo; then the 3D entities against the renderer change alone, two rounds of every demo and two more of the stress test. The table is this commit's code, from the second stage.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 80.4 | 12.21 / 18.27 / 25.92 | 1 | 0.60 | 95% | 32 | 0 (36 from manifest in 5 ms) |
| Tower defense | 56.7 | 16.71 / 30.42 / 47.20 | 14 | 0.24 | 88% | 52 | 0 (42 from manifest in 6–7 ms) |
| Galcon | 58.4 | 16.74 / 22.26 / 34.58 | 1 | 0.63 | 91% | 39 | 0 (29 from manifest in 3–4 ms) |
| AlgoGame | 53.5 | 17.93 / 28.72 / 80.07 | 11 | 1.43 | 96% | 76 | 0 (24 from manifest in 3–9 ms) |
| Light Room | 38.3 | 25.61 / 38.27 / 70.30 | 3 | 1.99 | 98% | 220 | 0 (34 from manifest in 12–37 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.32 ms, `brick_look` 0.22 ms; Tower defense: `enemy_look` 0.10 ms, `terrain_look` 0.03 ms; Galcon: `space_look` 0.45 ms, `planet_look` 0.15 ms; AlgoGame: `light_splats_look` 0.33 ms, `unless_hidden` 0.30 ms, `jelly_look` 0.25 ms; Light Room: `object_look` 0.94 ms, `room_look` 0.31 ms, `logo_look` 0.23 ms.

**The renderer change** (first stage). Compared with 09d5c4a on Vulkan, the same renderer: within noise. `render` 0.17–0.30 ms in the games and 2.15 ms in the stress test, against 0.18–0.30 and 2.11 ms; GPU time moved both ways by up to 0.15 ms (Galcon 0.53 → 0.68 ms, the stress test 1.69 → 1.41 ms); FPS within 2, apart from AlgoGame 50.9 → 52.8; startup within 5 ms.

Compared with 09d5c4a on OpenGL, what games ran by default until now:

- CPU time in `render` is 28–38% lower (Breakout 0.25 → 0.17 ms, tower defense 0.39 → 0.24, Galcon 0.42 → 0.30, AlgoGame 1.07 → 0.69, Light Room 0.76 → 0.54, stress test 3.32 → 2.15), and startup is shorter (Breakout 66 → 36 ms, tower defense 110 → 49, Light Room 253 → 228), mostly from compiling the manifest's shaders (Breakout 35–42 → 4–6 ms).
- GPU time: tower defense 0.97 → 0.17 ms, the stress test 3.47 → 1.41, Breakout 0.69 → 0.50, AlgoGame 1.39 → 1.30; Galcon 0.66 → 0.68 and Light Room 1.78 → 2.00 ms (its OpenGL runs 2.00 and 1.57 ms).
- FPS on the virtual display (Xvfb) is lower where presenting is the limit: Breakout 86.5 → 79.1, AlgoGame 55.2 → 52.8, Light Room 39.4 → 36.1, Galcon 59.7 → 58.6 (the stress test 35.3 → 37.2). `present` takes longer (Light Room 22.1 → 23.9 ms): presenting a Vulkan swapchain through Xvfb copies the frame in a slower way than OpenGL's swap there. 09d5c4a's own Vulkan runs measured the same (Breakout 78.6 and 81.4, Light Room 36.7 and 35.5), so it comes with the renderer. On a real display it goes the other way (below).

Stress test, the average of two runs (09d5c4a on Vulkan in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 17.5 | 24.4 (23.5) | 33.6 (28.6) |
| 2. animated | 800 | 16.1 | 25.5 (25.0) | 28.4 (35.0) |
| 3. movers and lights | 1,160 | 8.1 | 26.6 (26.0) | 31.0 (33.1) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 27.3 (26.6) | 32.9 (34.4) |
| 5. double load | 1,860 | 25.6 | 29.7 (29.5) | 37.6 (35.5) |

Over the whole run: draw calls per frame 606 → 608; GPU 1.69 → 1.41 ms (09d5c4a on OpenGL: 605 calls, 3.47 ms).

**The 3D entities** (second stage), against the renderer change alone:

- Light Room: `update` 2.080 → 2.032 ms, now that it doesn't project these entities. `render` 0.515 → 0.502 ms, so the engine's placement costs less than the time it saves the game. GPU 2.23 → 1.99 ms and FPS 37.2 → 38.3, within the spread between runs.
- The 2D demos don't use bounds. They pay one more flag check per drawn entity and a loop over an empty map. `render` is within 0.01 ms in tower defense, Galcon and AlgoGame, and 2.036 → 2.065 ms in the stress test (four rounds). Breakout's 0.260 → 0.171 ms comes from a slow run of the renderer change alone. GPU time moved by up to 0.05 ms in the games (tower defense 0.19 → 0.24 ms). Its 14 hitches came from one of the new runs, in a demo this change doesn't touch.
- Stress test: in the first two rounds, one run of the new code was slow from stage 4 on (stage 5 at 32.2 ms against 27.6–28.6 ms in the other three runs). Two more alternating rounds of the stress test alone showed no difference (stage 5: 27.1 and 29.0 ms before, 25.9 and 28.9 ms after). The table below averages all four rounds.

Stress test, the average of four runs (the renderer change alone in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 15.4 | 22.8 (21.9) | 30.8 (28.8) |
| 2. animated | 800 | 13.5 | 25.1 (24.8) | 31.9 (34.1) |
| 3. movers and lights | 1,160 | 8.9 | 26.1 (26.9) | 32.7 (35.9) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 27.2 (26.6) | 36.8 (35.2) |
| 5. double load | 1,860 | 24.4 | 28.8 (28.1) | 38.7 (34.7) |

Over the whole run: draw calls per frame 606 on both; GPU 1.36 → 1.47 ms.


**On a real display.** Every number above is from the virtual display. These are from the laptop's own screen (Wayland, both renderers native on it), with 09d5c4a on OpenGL against this commit on Vulkan, alternately, two rounds each, on both GPUs: the Intel Iris Xe that drives the screen, which both renderers pick by default, and the NVIDIA RTX 3070 through PRIME offload (`ZSE_GPU=nvidia` for Vulkan; for OpenGL `__NV_PRIME_RENDER_OFFLOAD=1` and NVIDIA's EGL vendor file). Tower defense, Galcon and AlgoGame run at the 60 FPS vsync cap on both, so FPS only tells in Breakout, Light Room and the stress test.

Intel Iris Xe, OpenGL → Vulkan:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 116.7 → 116.1 (-1%) | 5.57 → 3.83 (-31%) | 0.374 → 0.355 (-5%) | 0.418 → 0.471 (+13%) | 0.87 → 0.49 (-43%) | 401 → 21 (-95%) |
| Tower defense | 59.7 → 52.5 (-12%) | 1.60 → 1.29 (-20%) | 0.158 → 0.163 (+3%) | 0.821 → 3.474 (+323%) | 1.86 → 0.34 (-81%) | 162 → 597 (+269%) |
| Galcon | 59.6 → 59.6 | 3.00 → 2.67 (-11%) | 0.543 → 0.506 (-7%) | 0.929 → 0.900 (-3%) | 0.69 → 0.31 (-55%) | 73 → 323 (+341%) |
| Stress test | 124.1 → 256.6 (+107%) | 7.92 → 3.29 (-58%) | 0.238 → 0.159 (-33%) | 2.395 → 1.876 (-22%) | 4.94 → 1.50 (-70%) | 183 → 441 (+142%) |
| AlgoGame | 60.0 → 60.2 | 2.95 → 3.24 (+10%) | 2.792 → 3.126 (+12%) | 1.290 → 1.032 (-20%) | 11.88 → 11.64 (-2%) | 395 → 299 (-24%) |
| Light Room | 34.1 → 76.8 (+125%) | 29.20 → 11.16 (-62%) | 5.824 → 2.849 (-51%) | 1.148 → 0.595 (-48%) | 21.62 → 9.03 (-58%) | 6897 → 157 (-98%) |

NVIDIA RTX 3070, OpenGL → Vulkan:

| Demo | FPS | GPU ms/frame | `update` ms | `render` ms | `present` ms | Startup ms |
|---|---|---|---|---|---|---|
| Breakout | 117.1 → 115.6 (-1%) | 1.16 → 0.67 (-42%) | 0.312 → 0.293 (-6%) | 0.450 → 0.274 (-39%) | 1.29 → 0.79 (-39%) | 48 → 19 (-61%) |
| Tower defense | 59.6 → 59.6 | 1.61 → 0.31 (-81%) | 0.155 → 0.155 | 0.929 → 0.649 (-30%) | 2.18 → 0.39 (-82%) | 84 → 27 (-68%) |
| Galcon | 59.7 → 59.7 | 0.75 → 0.54 (-27%) | 0.508 → 0.486 (-4%) | 1.073 → 0.744 (-31%) | 2.08 → 0.36 (-83%) | 563 → 15 (-97%) |
| Stress test | 362.5 → 530.1 (+46%) | 1.49 → 0.32 (-79%) | 0.152 → 0.139 (-9%) | 2.125 → 1.262 (-41%) | 0.07 → 0.12 (+64%) | 1318 → 40 (-97%) |
| AlgoGame | 60.0 → 60.1 | 1.49 → 1.76 (+18%) | 2.955 → 3.280 (+11%) | 1.277 → 0.840 (-34%) | 11.69 → 11.68 | 434 → 51 (-88%) |
| Light Room | 161.9 → 162.8 | 2.49 → 1.15 (-54%) | 1.731 → 1.642 (-5%) | 0.599 → 0.342 (-43%) | 3.45 → 3.77 (+9%) | 3061 → 150 (-95%) |

- `present` is up to 5× shorter on Vulkan: the slower present on the virtual display comes from Xvfb's copy back to system memory, not from Vulkan. On Intel, Light Room runs at more than twice the frame rate (34.1 → 76.8 FPS) and the stress test too (124 → 257 FPS).
- The first Vulkan run on Intel built every pipeline from scratch (nothing had run Vulkan on that GPU before), which explains tower defense's slower start (1,164 ms) and its 1.9 s frame, and the longer startups of Galcon and the stress test. In the second run tower defense started in 30 ms and ran at 59.7 FPS with a worst frame of 17 ms. OpenGL pays the same cost on a first run: Light Room's first OpenGL run on Intel compiled its shaders for 13 s.
- AlgoGame's `update` was slower on Vulkan in three of the four pairs, but its `simulate` zone, which is game logic only, moved by a similar share, and the virtual display showed no difference (2.18 → 2.12 ms). At the 60 FPS cap the CPU's clock varies between runs.
- One Vulkan run of Breakout on Intel had a single 395 ms frame, the stall seen twice before on the virtual display (298 and 385 ms), still unexplained.

## 09d5c4a — Write profiler reports as JSON and benchmark with Python

The profiler's report is JSON, the benchmark tool is Python, and both the overlay and the tool show the CPU zones as a tree.

- Reports (`profiler.odin`, `write_report`): one JSON document (`"format": "zse-profile"`, version 1) with the frame times, the verdict, the zone tree (average and peak ms, calls, share of the frame, children), GPU time per look, memory, CPU usage, entities and shaders, written to `ZSE_PROFILE_REPORT` if set, otherwise `profiles/<title>-<date>.json`. Games add their own rows with `eng.profile_report_row(section, fields...)`; the stress test reports its stages that way (`stress_stages`), as well as printing them.
- Overlay: the zones are drawn as a tree under a `frame` row, with connectors like `├──` and `└──` drawn as 1-pixel rectangles (the default font has no box-drawing glyphs, and lines would switch raylib's 2D batch out of quads at every row). The number columns start after the longest name and are right-aligned. The overlay's own drawing is now the top-level zone `profiler overlay`, after `render`, so `render` is the game's drawing only, and the verdict leaves the overlay out.
- `src/tools/benchmark.py` (standard library only) replaces `benchmark.sh`. `run <label>` profiles every demo, on Linux under Xvfb and inside `nix develop` when needed, elsewhere in a window; it prints each demo's results with its zone tree, and at the end the run's summary in this file's form. `summary <labels> --against <labels>` averages runs into the tables below, per backend, with an old → new table. `show <report>` prints one report. `--root <worktree>` runs another checkout and collects its reports here, including the text reports of commits from before this one, which `summary` and `show` also read. For the previous entry's runs it gives the same tables as were written by hand.
- `.claude/skills/git-commit`: how commits are written in this repository (no attribution lines).

Measured alternately with cbb8676 (from a worktree, through `benchmark.py run --root`) in one session, two rounds, OpenGL only: the change is CPU code in the profiler, the same on both backends. A short run of Breakout on Vulkan with validation on gave no messages. Both checkouts used the same shader manifest; the main checkout's still held stale entries from before cbb8676's header change, which added up to 50 ms to startup until they were dropped.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 85.5 | 11.23 / 16.82 / 30.87 | 3 | 1.16 | 100% | 55 | 0 (36 from manifest in 31–32 ms) |
| Tower defense | 59.6 | 16.72 / 18.59 / 23.13 | 0 | 1.94 | 90% | 99 | 0 (42 from manifest in 58–61 ms) |
| Galcon | 59.5 | 16.75 / 19.14 / 26.59 | 0 | 1.14 | 88% | 34 | 0 (29 from manifest in 11 ms) |
| AlgoGame | 58.5 | 16.81 / 22.00 / 36.14 | 1 | 1.85 | 100% | 67 | 0 (24 from manifest in 8 ms) |
| Light Room | 40.8 | 24.31 / 31.28 / 44.28 | 0 | 3.20 | 100% | 213 | 0 (34 from manifest in 46–47 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.63 ms, `brick_look` 0.43 ms; Tower defense: `enemy_look` 1.62 ms, `panel_look` 0.13 ms; Galcon: `space_look` 0.82 ms, `planet_look` 0.26 ms; AlgoGame: `jelly_look` 0.59 ms, `fog_look` 0.21 ms; Light Room: `object_look` 0.90 ms, `room_look` 0.71 ms, `shadow_buffer_look` 0.43 ms.

Compared with cbb8676:

- `render` without the overlay: Breakout 0.18 ms, tower defense 0.35, Galcon 0.38, AlgoGame 0.86, Light Room 0.59, stress test 2.82. cbb8676's `render` included its overlay (0.52, 0.77, 0.73, 1.21, 1.00 and 3.31 ms). The new overlay takes 0.36–0.49 ms, so `render` plus overlay is 0.06–0.09 ms above cbb8676's `render` in the four smaller games, and lower in Light Room (0.98 against 1.00 ms) and the stress test (3.18 against 3.31 ms). The difference is in drawing the overlay, which draws three right-aligned numbers per row instead of one string. `batch` is unchanged (e.g. stress test 1.27 → 1.18 ms, Galcon 0.15 → 0.17 ms).
- GPU time, `update`, `present`, startup and the stress test's stages are within noise. GPU: Galcon 1.32 → 1.14 ms, Light Room 2.79 → 3.20 ms (no look code changed). Galcon's `update` came out 0.16 → 0.18 ms in both rounds, but not in two shorter comparisons in the same session (0.19 → 0.18 and 0.18 → 0.19 ms).
- Breakout's FPS is 88.4 → 85.5, lower in both rounds (87.3 and 89.5 against 84.8 and 86.3). It was 88.2 → 88.0 and 91.0 → 89.2 in two shorter comparisons of Breakout, Galcon and AlgoGame (15 s each) earlier in the session. Breakout is the one demo held back by presenting through the virtual display (see the top of this file), and its CPU and GPU work per frame are unchanged. The other games' FPS are within 1.

Stress test, the average of two runs (cbb8676 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.3 | 21.9 (21.4) | 26.2 (23.8) |
| 2. animated | 800 | 11.3 | 25.1 (25.1) | 31.2 (31.9) |
| 3. movers and lights | 1,160 | 7.9 | 26.8 (29.0) | 34.4 (38.9) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 28.0 (29.3) | 34.5 (36.6) |
| 5. double load | 1,860 | 19.4 | 31.6 (32.2) | 38.1 (38.6) |

Over the whole run: draw calls per frame 597 → 600; GPU 4.99 → 4.95 ms.

## cbb8676 — Move the 3D camera into the engine

First step of phase 1 of `docs/3D_TRANSITION.md`: the 3D camera that Light Room kept in game code is now the engine's.

- Cameras (`camera3d.odin`): `Camera3D` (position, right/up/forward, focal length, screen center), four slots (`set_camera`), and a camera slot per layer (`set_layer_camera`, 0 by default). `camera_looking`, `project`, `screen_quad`, `box_corners` and `sphere_corners` moved here from Light Room.
- Looks read their layer's camera with `vfx.camera_origin`, `camera_dir`, `camera_pixel` and `camera_value`: from uniforms (`u_cameras` and `u_camera` on OpenGL; the `Frame` block and a push constant on Vulkan), uploaded once per frame to each shader that uses them, like the scene lights. They count as animated. `camera_pixel` scales with the layer's pixel size, so a look on a reduced-resolution layer gets anti-aliasing to match.
- Batching: an entity joins a group only if the group's camera is its layer's, and a draw call has one camera.
- Light Room uses slot 0 for its camera and slot 1 for the mirrored camera of its reflection layer, instead of writing five params (`cam_pos`, `cam_a`, `cam_r`, `cam_d`, `cam_pix`) into every entity every frame. Its frames are unchanged: at `ZSE_FIXED_DT=0.016667` in scene 1 (4 s), the flood (9 s) and the deep (12 s), identical to 0446e67 on OpenGL outside the frame-rate text, and on Vulkan off by 1/255 in one channel of one pixel. Validation is clean in all three. The other demos' frames are identical too, and all of them still type-check, as does the editor (`--check` passes).
- Vulkan: shader manifest entries whose header isn't this build's are skipped (`vfx.vulkan_sources` returns false) instead of stopping the game; the header change here made every entry stale.

Measured alternately with 0446e67 (before the formatting commit d3d5ca3, which changes no code) in one session, two rounds, on both backends, after one short warm-up run of every demo on each version to fill its shader caches. GPU clocks were higher than in the previous entry's session (Light Room's GPU time 2.1 ms here against 5.1 ms there), so compare only within this entry.

OpenGL:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 80.8 | 12.25 / 18.22 / 32.19 | 6 | 0.75 | 100% | 82 | 0 (36 from manifest in 47–52 ms) |
| Tower defense | 57.8 | 17.09 / 21.09 / 30.32 | 0 | 1.41 | 96% | 128 | 0 (42 from manifest in 83–86 ms) |
| Galcon | 58.0 | 16.88 / 22.77 / 33.60 | 0 | 0.79 | 96% | 55 | 0 (29 from manifest in 22–25 ms) |
| AlgoGame | 53.3 | 18.57 / 24.54 / 33.41 | 0 | 1.32 | 99% | 95 | 0 (24 from manifest in 14–16 ms) |
| Light Room | 37.0 | 26.54 / 38.36 / 74.12 | 3 | 2.09 | 99% | 326 | 0 (34 from manifest in 69–78 ms) |

Vulkan:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 79.2 | 12.20 / 19.06 / 384.65 | 7 | 0.53 | 95% | 47 | 0 (36 from manifest in 12–21 ms) |
| Tower defense | 58.5 | 16.70 / 23.35 / 40.98 | 2 | 0.19 | 90% | 55 | 0 (42 from manifest in 6–18 ms) |
| Galcon | 59.0 | 16.69 / 22.71 / 36.49 | 2 | 0.52 | 92% | 41 | 0 (29 from manifest in 4–13 ms) |
| AlgoGame | 54.2 | 18.12 / 26.16 / 34.36 | 0 | 1.53 | 96% | 76 | 0 (24 from manifest in 3–7 ms) |
| Light Room | 37.9 | 25.94 / 34.69 / 85.64 | 4 | 1.83 | 98% | 233 | 0 (34 from manifest in 17–20 ms) |

Most expensive looks (GPU ms/frame, OpenGL): Breakout: `wall_background_look` 0.41 ms, `brick_look` 0.27 ms; Tower defense: `enemy_look` 1.06 ms, `panel_look` 0.21 ms; Galcon: `space_look` 0.57 ms, `planet_look` 0.18 ms; AlgoGame: `jelly_look` 0.49 ms, `light_splats_look` 0.19 ms; Light Room: `object_look` 0.54 ms, `room_look` 0.39 ms, `shadow_buffer_look` 0.26 ms.

Compared with 0446e67:

- Light Room: CPU time in `update` is lower without the camera params (OpenGL 2.25 → 2.14 ms, Vulkan 2.15 → 2.08 ms; `buckets` 0.20 → 0.17 ms on both). `render`, GPU time and FPS are within noise: GPU 2.14 → 2.09 ms on OpenGL, 1.67 → 1.83 ms on Vulkan (the two runs of this commit spread from 1.62 to 2.04 ms); FPS 36.5 → 37.0 and 37.4 → 37.9.
- The 2D demos: GPU time, FPS and `render` within noise on both backends (OpenGL `render`: Breakout 0.627 → 0.641 ms, tower defense 0.909 → 0.847, Galcon 0.840 → 0.853, AlgoGame 1.442 → 1.458; stress test 3.72 → 3.58). Batching has one more comparison per entity and per draw call; a first version, which keyed its table of newest groups by camera too (four times larger, and cleared at every batching pass), made the stress test's `batch` zone about 0.05 ms (4%) slower in eight alternating runs per backend, so the table is keyed by shader and blend again. In four more alternating rounds of the final version against 0446e67 per backend, `batch` came out within 0.1 ms of 0446e67's in each round, in both directions, apart from one slow run of each version (0.5 ms slower on OpenGL for this commit, 0.4 ms for 0446e67 on Vulkan); in the runs above it is 1.41 → 1.35 ms on OpenGL and 1.42 → 1.24 ms on Vulkan.
- Vulkan: one Breakout run had a single 385 ms frame (an 85 ms `render`), the other none; the previous entry saw the same once (298 ms). It isn't tied to this change, and not yet explained.
- Startup is within the spread between runs: Light Room on OpenGL 300 → 326 ms (runs of 0446e67 254 and 345 ms, of this commit 294 and 357 ms; the manifest's compile 74 ms in both), on Vulkan 367 → 233 ms (one run of 0446e67 took 498 ms); the others within 15 ms.

Stress test, the average of two runs (0446e67 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms | Vulkan avg / p99 ms |
|---|---|---|---|---|---|
| 1. still variety | 400 | 16.7 | 26.1 (26.5) | 30.1 (32.5) | 22.4 / 27.4 (24.7 / 33.1) |
| 2. animated | 800 | 12.5 | 27.3 (27.9) | 31.9 (32.2) | 24.3 / 28.7 (26.3 / 35.1) |
| 3. movers and lights | 1,160 | 10.7 | 28.4 (29.5) | 32.1 (32.3) | 25.1 / 30.8 (28.6 / 49.1) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 30.4 (30.6) | 35.2 (34.6) | 26.4 / 30.5 (28.8 / 35.3) |
| 5. double load | 1,860 | 24.4 | 32.2 (33.7) | 37.5 (37.7) | 28.5 / 37.5 (31.0 / 36.1) |

Over the whole run: 606 draw calls per frame on both versions and backends; GPU 3.85 → 3.60 ms on OpenGL, 1.32 → 1.66 ms on Vulkan.

## d3d5ca3 — Format Light Room, the look language and batching with odinfmt

Source formatting only, with `odinfmt` as the `odin-format` skill uses it: Light Room's `deep.odin`, `deep_looks.odin`, `flood.odin`, `jelly.odin`, `looks.odin` and `water_looks.odin`, and the engine's `vfx/node.odin`, `vfx/codegen.odin` and `batching.odin`, which weren't in odinfmt's style yet. Kept apart from the next commit so that its diff shows only what it changes. No code changes: every demo and the editor type-check, and the demos draw the same frames as 0446e67 (OpenGL, `ZSE_FIXED_DT=0.016667` and `ZSE_SHOT`). Not benchmarked on its own; the next entry compares 0446e67 with the code after both commits.

## 0446e67 — Add a Vulkan backend and autoplay for benchmarks

- Renderer boundary: every window, drawing, texture and render-target call the engine makes goes through `gfx_*` procedures (`gfx.odin`), and games read input, time and monitors through `eng.*` (`window.odin`) instead of raylib, so they run on either backend. All demos were ported. On OpenGL nothing changes: screenshots at a fixed time step are pixel-identical to the previous commit in Breakout, tower defense, Galcon and AlgoGame (Light Room and the stress test differ only in their FPS text).
- Vulkan backend (`ZSE_BACKEND=vulkan`, Linux only; `vk_*.odin`): Vulkan 1.3 with dynamic rendering and push descriptors, two frames in flight, per-frame ring buffers, pipelines through a pipeline cache saved on disk, SPIR-V compiled with shaderc and cached on disk. It runs the same generated look code (`vfx.vulkan_sources` swaps the header and vertex shaders) and reproduces raylib's matrices, row order, quad corners and default font, so its frames match OpenGL's to rounding (1 of 255, mostly in noise textures). Validation (`ZSE_VALIDATE=on`) is clean in every demo, on NVIDIA and on lavapipe. `ZSE_GPU` picks the GPU. The flake provides the loader, shaderc and the validation layers. The editor stays on OpenGL (`InitOptions.opengl_only`).
- Autoplay: under `ZSE_PROFILE_SECONDS` (or with `ZSE_AUTOPLAY=on`) Breakout, Galcon and tower defense play themselves on a fixed seed and start a new game after a win or a loss; `ZSE_AUTOPLAY=off` turns it off. Seeds: `BREAKOUT_SEED`, `GALCON_SEED`, `TOWER_DEFENSE_SEED`, `ALGO_SEED`, `ROOM_SEED`.
- Scene time doesn't advance in the first two frames, whose frame time spans the startup. `ZSE_SHOT=<s>` saves a screenshot at scene time `<s>` and quits, in any game.
- Source formatted with `odinfmt` (defaults; there is no `odinfmt.json`), and a Claude Code hook (`.claude/settings.json`) formats every `.odin` file Claude edits.

Measured alternately with 5d3901d in one session, two rounds: the previous commit, this one with `ZSE_AUTOPLAY=off` (the same scenes as the previous commit), this one as committed (OpenGL, autoplay), and this one on Vulkan.

OpenGL, with autoplay:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 75.8 | 13.82 / 17.11 / 46.33 | 2 | 2.09 | 99% | 54 | 0 (36 from manifest in 31 ms, 36 used) |
| Tower defense | 54.0 | 18.64 / 22.11 / 28.61 | 0 | 3.52 | 96% | 105 | 0 (42 from manifest in 67 ms, 42 used) |
| Galcon | 55.0 | 18.27 / 21.93 / 29.95 | 0 | 2.69 | 96% | 38 | 0 (29 from manifest in 10 ms, 29 used) |
| AlgoGame | 50.4 | 20.21 / 25.19 / 37.04 | 0 | 3.11 | 100% | 67 | 0 (24 from manifest in 8 ms) |
| Light Room | 34.8 | 30.45 / 33.89 / 42.61 | 0 | 5.06 | 100% | 212 | 0 (34 from manifest in 46 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 1.11 ms, `brick_look` 0.75 ms, `explosion_look` 0.21 ms; Tower defense: `enemy_look` 3.06 ms, `terrain_look` 0.15 ms; Galcon: `space_look` 1.94 ms, `planet_look` 0.62 ms; AlgoGame: `jelly_look` 0.96 ms, `light_splats_look` 0.34 ms; Light Room: `object_look` 1.59 ms, `room_look` 1.09 ms, `shadow_buffer_look` 0.72 ms.

Vulkan, with autoplay:

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 73.0 | 13.75 / 19.68 / 298.32 | 5 | 1.83 | 96% | 34 | 0 (36 from manifest in 4–11 ms) |
| Tower defense | 57.5 | 17.19 / 21.86 / 52.40 | 2 | 1.04 | 92% | 48 | 0 (42 from manifest in 6–19 ms) |
| Galcon | 53.5 | 19.00 / 23.16 / 33.80 | 0 | 2.52 | 94% | 30 | 0 (29 from manifest in 3–8 ms) |
| AlgoGame | 46.3 | 22.35 / 28.57 / 45.65 | 1 | 3.71 | 96% | 71 | 0 (24 from manifest in 3–12 ms) |
| Light Room | 32.6 | 32.38 / 39.34 / 48.21 | 0 | 5.51 | 98% | 190 | 0 (34 from manifest in 11–33 ms) |

Compared with 5d3901d:

- OpenGL, same scenes (`ZSE_AUTOPLAY=off` for Breakout, tower defense and Galcon; AlgoGame, Light Room and the stress test as committed, since they played themselves before too): GPU time per frame and FPS are within noise. GPU: Breakout 1.69 → 1.81 ms (the runs of each version spread from 1.40 to 1.98 ms), tower defense 2.19 → 2.10 ms, Galcon 2.12 → 2.14 ms, AlgoGame 3.13 → 3.11 ms, Light Room 5.05 → 5.06 ms, stress test 7.28 → 7.42 ms. FPS: 82.2 → 78.2 (one run of 5d3901d at 86.5, the other at 77.9), 56.3 → 56.2, 57.7 → 57.5, 50.8 → 50.4, 34.8 → 34.8, 32.6 → 31.9.
- CPU time in `render` is slightly higher: 0.01–0.06 ms in the games (Breakout 0.475 → 0.491 ms, tower defense 0.672 → 0.683, Galcon 0.450 → 0.457, AlgoGame 1.250 → 1.312, Light Room 0.963 → 0.982) and 3.11 → 3.29 ms in the stress test (four runs of this commit: 3.18–3.41 ms; two of 5d3901d: 3.05 and 3.17 ms), spread over `batch` and the look draws, and overlapping the spread between runs. Most likely the extra `gfx_*` call and backend check in front of each raylib call, in the unoptimized build `odin run` makes; not profiled further.
- Startup is 5–20 ms shorter (Breakout 78 → 58 ms, tower defense 110 → 98, Galcon 34 → 28, AlgoGame 77 → 67, Light Room 222 → 212), with the same shaders loaded from the manifest; not explained by this change.
- What autoplay adds on OpenGL (this commit, autoplay on against off): Breakout's GPU time 1.81 → 2.09 ms (explosions), tower defense 2.10 → 3.52 ms (`enemy_look` 1.43 → 3.06 ms with more golems on the road), Galcon 2.14 → 2.69 ms (the planets and fleets of a game in progress, 3.5 → 19.2 draw calls a frame).

Vulkan against OpenGL, the same autoplayed scenes:

- CPU time in `render` is lower in all but Breakout: tower defense 0.73 → 0.61 ms, Galcon 0.73 → 0.60, AlgoGame 1.31 → 1.29, Light Room 0.98 → 0.94, stress test 3.28 → 2.29 ms (Breakout 0.56 → 0.67 ms, from one run whose `render` peaked at 72 ms; 0.47 ms in the other).
- Startup is shorter (Breakout 54 → 34 ms, tower defense 105 → 48, Galcon 38 → 30, Light Room 212 → 190, stress test 79 → 72; AlgoGame 67 → 71): manifest shaders load as cached SPIR-V and cached pipelines.
- GPU time differs by look in both directions: the stress test 7.49 → 4.93 ms, tower defense 3.52 → 1.04 ms (`enemy_look` 3.06 → 0.44 ms; on OpenGL it costs 3 ms for 0.01 Mpx a frame, so its OpenGL shader deserves a look), Breakout 2.09 → 1.83, Galcon 2.69 → 2.52, but AlgoGame 3.11 → 3.71 and Light Room 5.06 → 5.51 ms. The two backends time draws differently (timestamp queries in the command buffer against GL timer queries), so these are less certain than comparisons within a backend.
- FPS is lower in AlgoGame (50.4 → 46.3) and Light Room (34.8 → 32.6), higher in tower defense and the stress test; under Xvfb every frame is copied back to system memory, which costs Vulkan more in `present`.
- The first Vulkan run had hitches the second didn't (Breakout 5, worst frame 298 ms with a 72 ms `render`; tower defense 2, AlgoGame 1, stress test 1), most likely pipelines created on first use that weren't in the pipeline cache yet.

Stress test, the average of two runs (5d3901d in parentheses; Vulkan in the last column):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms | Vulkan avg / p99 ms |
|---|---|---|---|---|---|
| 1. still variety | 400 | 12.3 | 22.7 (22.2) | 27.1 (25.4) | 21.3 / 27.6 |
| 2. animated | 800 | 11.2 | 29.1 (29.3) | 35.4 (33.0) | 27.9 / 30.9 |
| 3. movers and lights | 1,160 | 8.4 | 33.9 (33.1) | 40.6 (42.5) | 31.8 / 38.1 |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 34.9 (33.5) | 46.1 (40.2) | 34.6 / 40.6 |
| 5. double load | 1,860 | 19.2 | 38.1 (37.3) | 43.0 (43.7) | 35.9 / 43.3 |

Over the whole run: 591 → 590 draw calls per frame on OpenGL, 590 on Vulkan. GPU time per frame is higher in this session than in the previous entry for both versions (5d3901d measured 7.28 ms here, 97d46c3 4.85 ms in its own session), so only compare figures from the same entry.

## 97d46c3 — Merge AlgoGame and Light Room with their engine branch

Merges a branch that diverged at 8b14d71 (developed on Windows) with two new demos, adapting its engine changes to the instanced drawing and structure-keyed shader cache made here since.

- New demos: `algo_game` (an underwater cave flyer) and `light_room` (a 3D tech demo: a room, a flood and an underwater scene, every object ray-traced in its look). Both run under `ZSE_PROFILE_SECONDS` on autoplay, so `benchmark.sh` now runs them too.
- Looks: `param_array` (values in the instance record), `data_array` (a float texture per material, uploaded only where written), instanced looks (`vfx.instances`: one entity, one quad per record, one draw call, through `vertex_instanced.glsl`), shape lists (`curve`, `sd_capsules`, `sd_capsule_groups`, `glow_points`, `metaballs`) with grid bins (`bins.odin`), `gate`, `int_fbm`, `falloff`, `layer_sample`, and 3D nodes (`march_solid`, `solid_normal`, `point_lights`, `capsule_shadows`, `capsule_occlusion`, `haze_lights`). `InitOptions.bake_constants` writes constants as literals.
- Code generation: `main` is straight-line code that computes every node once; functions remain only for subtrees evaluated at other positions. `walk` now assigns every parameter slot, and `compile` only looks them up, so the cache key and the generated code can't disagree.
- Layers: `set_layer_sorted`, `set_layer_resolution` (out-of-focus, optionally blurred, half-float), `set_layer_buffer` (read by looks), `set_layer_bloom`; `Premultiplied` and `Max` blending; `quit()`.
- Program cache: linked programs are saved with `glGetProgramBinary` in `~/.cache/zero_sprite_engine/shaders` and loaded on later runs (`ZSE_SHADER_CACHE=off` disables it).
- Windows: GL loading, vsync and the profiler's memory and CPU readings are per platform (`gpu_windows.odin`, `profiler_windows.odin`); the profiler times the batch flush and offscreen work apart, since NVIDIA on Windows waits for the display there.
- Profiler: `ZSE_PROFILE_SECONDS` runs leave out a 5 s warm-up (`ZSE_PROFILE_WARMUP`), and `ZSE_PROFILE_OVERLAY=off` hides the overlay. `benchmark.sh` sets the warm-up to 0, so the reports still cover whole runs as in the entries below. `ZSE_FIXED_DT` gives repeatable frames.
- Parameter reads: a draw call of one instance now reads its parameters at constant indices (`u_p(i)` = `u_inst[3 + i]`, its record bound at the start of the block), which drivers keep in registers as they do uniforms. Indexing by the instance's `v_params` made every read a memory load: on the Intel Iris Xe of this laptop (where the desktop runs; the headless runs below use the NVIDIA GPU), Light Room ran at 44.1 ms per frame against 31.2 ms in the branch's own engine, which reads plain uniforms, `logo_look` taking 26.8 instead of 15.1 ms. Calls of several instances use a batched variant of the shader (`vfx.batched_source`), compiled the first time a look is drawn batched, by `precompile()`, or at startup from the shader manifest. On the Intel GPU Light Room now takes 29.5 ms per frame (`logo_look` 14.5 ms; the branch measured 31.2 and 33.9 ms in two runs).
- Monitors: `fill_monitor` makes the window borderless over a chosen monitor, which raylib can't do on Wayland (it can't tell where the window is, so its borderless mode always took monitor 0); Light Room takes it from `ROOM_MONITOR` (a number or a name). Runs only at startup.
- Editor: presets ported from the new demos (`cave_rock`, `cave_fog`, `nanobot`, `light_glow`), and the builtins `int_fbm`, `falloff` and `gate` for look scripts.
- Checked by screenshots at a fixed time step: the two new demos are pixel-identical to the branch's own engine in five scenes, and Breakout, Galcon and tower defense (at 14 s, during the first wave) are identical to 7b0a174 (tower defense within 1 of 255 in a few pixels).

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 93.4 | 10.41 / 15.45 / 18.01 | 0 | 0.96 | 100% | 54 | 0 (36 from manifest in 31 ms, 36 used) |
| Tower defense | 59.2 | 16.79 / 20.83 / 25.63 | 0 | 1.08 | 86% | 100 | 0 (42 from manifest in 65 ms, 42 used) |
| Galcon | 59.1 | 16.73 / 20.91 / 46.63 | 1 | 0.84 | 90% | 28 | 0 (13 from manifest in 5 ms, 13 used) |
| AlgoGame | 57.0 | 17.17 / 26.52 / 57.28 | 3 | 2.08 | 100% | 70 | 1 in one run (23 from manifest in 9 ms) |
| Light Room | 41.1 | 23.76 / 32.49 / 57.49 | 2 | 2.77 | 100% | 222 | 0 (34 from manifest in 44 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.56 ms, `brick_look` 0.39 ms; Tower defense: `enemy_look` 0.72 ms, `terrain_look` 0.08 ms; Galcon: `space_look` 0.82 ms, `asteroid_look` 0.02 ms; AlgoGame: `jelly_look` 0.66 ms, `fog_look` 0.21 ms; Light Room: `object_look` 0.80 ms, `room_look` 0.60 ms, `logo_look` 0.23 ms.

Compared with 7b0a174, measured alternately in the same session, 7b0a174 first in two pairs and second in a third:

- GPU time per frame is lower: Breakout 1.58 → 0.96 ms, tower defense 1.78 → 1.08 ms, Galcon 1.21 → 0.84 ms (in the reversed pair 1.03 → 0.94, 1.80 → 1.11 and 0.81 → 0.80 ms). Breakout's wall, the look that got 18% slower per pixel with instancing (96b76a2), is drawn alone, so it reads constant indices again: 0.86 → 0.56 ms. Before the parameter-read change, the first measurement of this merge gave 1.65, 2.14 and 2.07 ms, in an earlier session. Draw calls are unchanged.
- Light Room's GPU time went from 5.06 ms (first measurement, earlier session) to 2.77 ms, mostly `logo_look` (1.06 → 0.23 ms), whose letters read about 50 vec4 parameters per pixel.
- CPU time in `render` is 0.02–0.09 ms higher, also in the reversed pair, which this change doesn't explain per draw call (Galcon makes 3.5 calls a frame): Breakout 0.45 → 0.47 ms, tower defense 0.59 → 0.68 ms, Galcon 0.42 → 0.48 ms.
- Startup is 10–30 ms longer, from loading the batched variants of looks drawn several to a call and of those passed to `precompile()`: Breakout 42 → 54 ms (36 shaders instead of 20), tower defense 70 → 100 ms (42 instead of 27), Galcon 17 → 28 ms. The manifests were refreshed by a warm-up run of each version first; without that, the shaders of the other version still in them are compiled for nothing until they age out (5 runs).
- The program cache pays off on first runs: Light Room's 32 shaders took 3.5 s to compile on its first run and 45 ms to load on the next (startup 3638 → 209 ms), AlgoGame's 428 → 9 ms.

Stress test, the average of two runs (7b0a174 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.9 | 21.7 (20.8) | 28.2 (24.8) |
| 2. animated | 800 | 11.6 | 25.0 (24.5) | 31.2 (31.1) |
| 3. movers and lights | 1,160 | 8.7 | 28.0 (26.9) | 34.5 (33.7) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 27.9 (28.1) | 34.6 (35.4) |
| 5. double load | 1,860 | 19.6 | 30.6 (30.5) | 37.0 (37.6) |

Over the whole run: GPU time per frame 5.14 → 4.85 ms (reversed pair 5.25 → 4.90 ms), 598 → 600 draw calls per frame, `render` 3.08 → 3.26 ms of CPU (reversed pair 3.17 → 3.33 ms). The frame times are within noise of each other: in the reversed pair the stages measured 21.8 (21.4), 25.6 (25.9), 28.7 (28.3), 28.9 (29.1) and 31.6 (32.5) ms.

## 7b0a174 — Group draws by look where quads don't overlap

- Before the draw list is built, the scene is grouped: each entity joins the newest group drawing its shader with its blending, i.e. it may be drawn earlier than its place in the scene order, unless something it would then be drawn before overlaps its quad. Only the order of overlapping quads is visible, so mixed layers (and looks spread over several layers) now share draw calls. Overlaps are looked up in a 32×32 grid over the virtual screen.
- Screenshots at a fixed time step are pixel-identical to 96b76a2 in Breakout, tower defense and Galcon; the stress test differs from it only as much as two runs of either version differ from each other.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 93.5 | 10.57 / 14.62 / 23.28 | 2 | 0.68 | 100% | 56 | 0 (20 from manifest in 29 ms) |
| Tower defense | 59.3 | 16.73 / 20.46 / 28.89 | 0 | 0.84 | 84% | 74 | 0 (27 from manifest in 42 ms) |
| Galcon | 59.6 | 16.72 / 18.45 / 30.51 | 0 | 0.58 | 80% | 22 | 0 (7 from manifest in 3 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.38 ms, `brick_look` 0.29 ms; Tower defense: `enemy_look` 0.51 ms, `panel_look` 0.15 ms; Galcon: `space_look` 0.57 ms, `asteroid_look` 0.01 ms.

Compared with 96b76a2, measured alternately in the same session (it measured 0.97, 0.89 and 0.64 ms of GPU time per frame there):

- Draw calls per frame: tower defense 18.2 → 11.9 (trees 6.1 → 2, boulders 3.3 → 2), Galcon 3.5 → 3.4, Breakout unchanged at 13 (its bricks were already consecutive).
- GPU time per frame in the three games is unchanged within noise: Breakout's 0.97 → 0.68 ms comes with the same 13 draw calls, so it is the GPU's clock, not the change.
- CPU time in `render` rises slightly in the small demos, the cost of grouping (zone `batch`, which also builds the draw list): Breakout 0.39 → 0.50 ms, tower defense 0.61 → 0.65 ms, Galcon 0.40 → 0.43 ms.
- All hitches, in both versions, were spent waiting in present (the compositor), not in the game's own work.

Stress test, the average of two runs (96b76a2 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.9 | 22.3 (22.6) | 25.2 (26.2) |
| 2. animated | 800 | 10.6 | 25.1 (25.5) | 30.6 (31.1) |
| 3. movers and lights | 1,160 | 8.1 | 26.8 (26.4) | 32.3 (32.6) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 27.5 (28.7) | 32.5 (38.2) |
| 5. double load | 1,860 | 18.7 | 30.4 (30.9) | 35.6 (36.9) |

Over the whole run: 1,023 → 602 draw calls per frame, GPU time per frame 4.40 → 4.05 ms (`brick_look` 1.34 → 1.13 ms), CPU in `render` 3.47 → 3.24 ms, of which grouping takes 1.29 ms. Per family: animated tiles 51 → 20 calls, movers 93 → 27, spawned effects 7.5 → 3.6. Still tiles stay at 62–66 calls: each one's padding overlaps its neighbours', so every row has to be drawn in order. Stage frame times are present-bound on the virtual display (see bfa0220) and change within noise.

Also tried and not adopted: a variant of each look shader reading its parameters from plain uniforms, for draw calls whose instances all have the same values (compiled in the background with `KHR_parallel_shader_compile`), to recover the per-pixel cost of reading parameters from the instance block. With eight Breakout walls holding the load equal, the wall cost 2.61–2.67 ms per frame with the variant and 2.63–2.64 ms without (about 4% less relative to the bricks it doesn't affect), and Galcon's backdrop didn't change, so most of the +18% measured in 96b76a2 must come from elsewhere.

## 96b76a2 — Draw looks with instancing

- Looks are drawn with their own instanced draw calls instead of through raylib: consecutive entities with the same shader and blending share one call, and each entity's position, size, rotation, age and parameter values are a record in a uniform block that one shared vertex shader and the look's fragment shader read.
- The scene's records are uploaded once per frame; text and cached looks are still drawn by raylib, between the calls, in scene order.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 81.6 | 12.00 / 17.47 / 23.62 | 1 | 1.48 | 100% | 44 | 0 (20 from manifest in 22 ms) |
| Tower defense | 58.2 | 16.78 / 23.00 / 39.32 | 1 | 1.16 | 92% | 78 | 0 (27 from manifest in 46 ms) |
| Galcon | 58.4 | 16.77 / 22.84 / 34.27 | 2 | 1.41 | 92% | 20 | 0 (7 from manifest in 3 ms) |

Most expensive looks (GPU ms/frame): Breakout: `wall_background_look` 0.80 ms, `brick_look` 0.66 ms; Tower defense: `enemy_look` 0.77 ms, `terrain_look` 0.08 ms; Galcon: `space_look` 1.37 ms, `asteroid_look` 0.03 ms.

Compared with bfa0220, measured alternately in the same session (it measured 3.72, 3.03 and 2.63 ms of GPU time per frame there):

- GPU time per frame: Breakout −60%, tower defense −62%, Galcon −46%. Draw calls per frame: Breakout 82 → 13 (the 72 bricks take 6), Galcon 31 → 4, tower defense 33 → 21.
- CPU time in `render`: Breakout 0.79 → 0.42 ms, Galcon 0.51 → 0.42 ms, tower defense unchanged.
- Breakout's FPS rises from 70 to 82 on the virtual display; the other demos are capped at 60.
- A look's parameters are now read from the instance block with an index instead of from plain uniforms, which costs per pixel in large, heavy looks: Breakout's full-screen wall measured +18% with the load held equal (eight walls in both versions). In the table above it shows 0.50 → 0.80 ms, partly because the GPU clocks down once the rest of the frame gets cheaper.
- Shader startup compiles take longer per shader (tower defense 29 → 46 ms for 27 shaders), with the vertex shader and uniform block linked into each program.

Stress test, the average of two runs (bfa0220 in parentheses):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.9 | 22.7 (26.4) | 27.2 (38.3) |
| 2. animated | 800 | 11.2 | 27.8 (37.5) | 33.7 (53.8) |
| 3. movers and lights | 1,160 | 8.3 | 32.0 (35.7) | 39.6 (39.6) |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 32.5 (35.7) | 41.8 (40.1) |
| 5. double load | 1,860 | 19.0 | 34.5 (39.3) | 40.6 (43.7) |

Over the whole run: GPU time per frame 11.44 → 6.47 ms, CPU in `render` 5.27 → 3.47 ms. The stress layers mix families in random order, so few neighbours share a shader (1,087 → 1,006 draw calls); the gain there comes from each call being cheaper (no raylib batch flush and uniform uploads per entity): most looks cost a quarter to a third of before at the same number of calls. Heavy looks pay the per-pixel cost above: `brick_look` 0.92 → 1.76 ms, `rings_look` and `marble_look` +8%.

Tried and measured slower on the way: instance records in a buffer texture (wall +73%, one fetch per parameter per pixel), `glBufferSubData` per draw call (+35–60% for looks drawn alone, a stall per call) and mapping the buffer per draw call (the driver then keeps it in system memory: wall +94%, space +58%).

Also tried and not adopted: fading out fbm layers finer than a pixel. At the demos' native scale almost no layer is finer than a pixel, so it cost about 3% of GPU time in every demo and only helped looks drawn at half size.

## bfa0220 — Structure-keyed shader cache, shader manifest, scene lights

- Shaders are cached by a hash of the look's structure, so spawning a look seen before generates no GLSL.
- Every shader a game compiles is recorded in `.shader-cache/` and compiled at the next startup, before the first frame.
- Scene lights (`add_light`, `vfx.lit_scene`): the Breakout ball and the Galcon sun light the scene.

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 74.0 | 13.41 / 17.30 / 32.60 | 4 | 3.08 | 100% | 46 | 0 (20 from manifest in 20 ms) |
| Tower defense | 58.6 | 16.75 / 20.30 / 32.10 | 0 | 1.78 | 90% | 92 | 0 (54 from manifest in 58 ms) |
| Galcon | 59.0 | 16.75 / 22.11 / 35.71 | 1 | 1.09 | 87% | 18 | 0 (7 from manifest in 2 ms) |

Most expensive looks (GPU ms/frame): Breakout: `brick_look` 2.59 ms, `wall_background_look` 0.39 ms; Tower defense: `enemy_look` 1.08 ms, `tree_look` 0.22 ms; Galcon: `space_look` 0.63 ms, `asteroid_look` 0.31 ms.

Compared with 8b14d71, measured alternately in the same session: frame times, CPU and GPU time are unchanged within run-to-run noise (scene lighting costs nothing measurable), and no shader is compiled after startup. The gains are in situations these idle benchmarks don't exercise, measured separately:

- Spawning an explosion in Breakout: 0.6–1.7 ms of CPU → 0.09–0.15 ms.
- A later run of a game whose effects aren't precompiled (Breakout without its `precompile` calls): six mid-game hitches of 14–42 ms in the first run → none in the second.

New: the stress test demo (`src/demos/stress`), now part of `src/tools/benchmark.sh`. First results, the average of two runs (there is no earlier version to compare with):

| Stage | Entities | Setup ms | Frame avg ms | Frame p99 ms |
|---|---|---|---|---|
| 1. still variety | 400 | 12.8 | 26.2 | 32.6 |
| 2. animated | 800 | 10.3 | 33.3 | 40.8 |
| 3. movers and lights | 1,160 | 8.1 | 33.8 | 43.4 |
| 4. spawn churn (+120 effects/s) | 1,160 | 0 | 35.1 | 42.1 |
| 5. double load | 1,860 | 19.6 | 44.5 | 47.9 |

Over the whole run: about 1,065 draw calls per frame, 10.5 ms of GPU time per frame (all looks within 0.1–1.2 ms each; cost follows the number of draws more than pixels, roughly 9 µs per draw), 5.2 ms of CPU in `render`. On the virtual display the run is present-bound (most of each frame is spent in the buffer swap, which includes the frame copy-back), so stage frame times overstate the engine's own cost; GPU time and the CPU zones are the numbers to track.

The tower defense manifest still lists 27 shaders from earlier versions of its looks; they cost about 30 ms of startup until they've gone unused for 5 runs and are dropped.

## 8b14d71 — Add vsync options and measure FPS correctly

| Demo | FPS | Frame ms (median / p99 / worst) | Hitches | GPU ms/frame | CPU | Startup ms | Shaders compiled |
|---|---|---|---|---|---|---|---|
| Breakout | 72.5 | 13.75 / 17.35 / 28.34 | 1 | 3.46 | 100% | 66 | 20 in 24 ms |
| Tower defense | 57.1 | 16.79 / 22.97 / 28.04 | 0 | 2.05 | 92% | 71 | 27 in 30 ms |
| Galcon | 59.3 | 16.78 / 19.91 / 30.11 | 0 | 1.21 | 88% | 22 | 7 in 2 ms |

Most expensive looks (GPU ms/frame): Breakout: `brick_look` 2.90 ms, `wall_background_look` 0.43 ms; Tower defense: `enemy_look` 1.30 ms, `tree_look` 0.24 ms; Galcon: `space_look` 0.66 ms, `asteroid_look` 0.37 ms.
