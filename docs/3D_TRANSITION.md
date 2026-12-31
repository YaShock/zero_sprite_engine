# Toward 3D

This document looks at how well Zero Sprite Engine suits 3D procedural games, what stands in the way, what moving from raylib/OpenGL to Vulkan involves, and whether one engine can serve 2D and 3D games equally well. It describes the code as of commit 9520c7c. File and procedure names refer to that state, and so do the counts (calls, lines), which will drift as the code changes.

## Summary

- **Today the engine is 2D:** it draws one generated fragment shader per screen-space quad, ordered by layer. 3D is possible on top of it, as Light Room shows, but Light Room brings its own 3D renderer to do it: camera, projection, culling, draw order, shadows and reflections, part of the demo's ~5,400 lines.
- **What works now:** small, enclosed scenes with tens of separate objects. **What doesn't:** terrain, large or interpenetrating objects, many objects, gameplay that needs to know where surfaces are, and running well on integrated GPUs. Light Room takes 2.8 ms of GPU time per frame on an RTX 3070 Laptop GPU but 29.5 ms per frame on an Intel Iris Xe (see the "Merge AlgoGame and Light Room" entry in `CHANGELOG.md`).
- **The main blockers are engine design, not the graphics API:** there's no 3D scene model, no depth buffer, objects can't see each other, the look language is 2D, and there are no meshes. Vulkan (or OpenGL 4.5) adds the compute shaders and large buffers that the fixes need.
- **NME, a 3D-only sister engine, is being merged in** as the engine's 3D world renderer (terrain, forests, scene files, compute visibility, physical sky and lights): its code builds here, its demos run on the engine's window, device and frame, and the engine compiles its shaders (steps 1 to 3 of "Merging NME"); the later steps put 2D over it and share materials.
- **One engine for 2D and 3D is feasible** with a shared core and two scene front ends. "Equally well" is realistic for this engine's niche, procedural visuals described in math, not as a general-purpose 3D engine.

## How 3D works today

Light Room (`src/demos/light_room/`) draws every object in a quad covering its projected bounding box. The object's look casts the camera ray through each pixel and finds the surface itself: the room and the logo in closed form, the other solids by sphere tracing (`vfx.march` of a shape, see phase 2 below). The CPU does the rest:

- the camera and the projection of each object's bounding box onto the screen (`camera_looking`, `project`, `screen_quad`);
- passing the camera to every look as parameters, rewritten on every entity each frame (`set_camera`, `set_shared`);
- the drawing order: a sorted layer with one distance per quad, the objects grouped into depth "buckets" between the logo's letters (`update_buckets`);
- shadows and occlusion: each object gets the capsules approximating its 6 nearest neighbors (`find_neighbors`, `update_occluders`), plus screen bins for the room's shadows (`update_shadow_bins`);
- reflections: the whole scene projected again from a mirrored camera (`View`, `mirrored`).

The engine provides the building blocks (ray-cast nodes, parameter arrays, buffer layers, sorted layers, bloom) but nothing that knows about a 3D scene.

## Blockers for 3D procedural games

### Core design

1. **No 3D scene model.** `Entity` (`src/engine/entity.odin`) has a 2D position, a 2D size, one rotation angle and a layer. The camera lives in game code and reaches shaders as per-entity parameters.
   *Needed:* 3D transforms (position, quaternion, scale), a camera owned by the engine, view and projection as uniforms, bounding volumes and frustum culling.

2. **No depth buffer.** Nothing in the engine enables depth testing. Visibility is the painter's algorithm: each quad gets one sort key on a sorted layer (`set_layer_sorted`). Light Room's header comment says so, and the demo works around it with its depth buckets. Objects that interpenetrate, terrain, walls, or a character standing in grass can't be ordered by one key per object.
   *Smallest fix:* turn the ray-march hit distance into `gl_FragDepth` and enable depth testing. Writing depth from the shader disables early-Z; conservative depth and front-to-back ordering win part of that back.

3. **Every object is an isolated distance field in its own quad.** A look only knows its own solid, so the engine can't do smooth blending between objects, objects merging into terrain, or exact shadows and occlusion from other objects. Light Room approximates shadows and occlusion with capsules (`capsule_shadows`, `capsule_occlusion`) that the CPU picks for each object every frame. There is no scene representation on the GPU that any pixel can query: no object buffer, no grid or BVH, no baked scene distance field. *Done in phase 3:* a global scene of objects in a grid that any pixel can query, through which Light Room's shadows are traced and its occlusion probed (see "Progress on phase 3"); blending between objects doesn't use it yet.

4. **The look language is 2D.** Every node is a function of a 2D position `p`; 3D exists as special ray-cast nodes on top of that. Solids were a fixed list of 9 kinds (`Solid` in `vfx/node.odin`), hard-coded as an `if` chain in `sd_solid` in the GLSL library. A game couldn't describe a new shape in looks (union, smooth minimum, repetition, displacement by 3D noise, twisting); it had to edit the GLSL library, which defeats the purpose for procedural 3D content. *Done in phase 2:* composable shapes and `march` (see "Progress on phase 2").
   *Needed:* 3D distance-field nodes and operations, plus a `march(subtree)` node. The code generator already turns subtrees into functions it can evaluate at other positions (`at`, `lit`, `shatter`), so `march` fits the existing model.

5. **No meshes.** The vertex shader draws four vertices without attributes (`vfx/glsl/vertex.glsl`). Ray marching per pixel per quad doesn't scale to terrain, open worlds or long view distances, and overlapping quads all march, so overdraw multiplies the cost. The usual procedural answer is to turn distance fields into meshes (marching cubes, surface nets) in chunks with levels of detail. Everything that depends on is missing: vertex and index buffers, a mesh pipeline, chunk streaming.

6. **OpenGL 3.3 limits.** Shaders are `#version 330`, GL is loaded up to 3.3, and instance data goes through a 64 KB uniform buffer window per draw call (`INSTANCE_VEC4S`); `param_array` holds a few hundred values at most. There are no compute shaders, storage buffers, 3D textures (`data_array` is a 2D texture) or indirect draws, which most GPU-side procedural work needs: terrain generation, meshing, culling, particle simulation, baking distance fields. *Since the move to Vulkan* the instance window remains, but the 3D scene is the first storage buffer every look can read (see "Progress on phase 3").

### Missing subsystems

7. **Lighting.** Scene lights are 2D: xy plus a height, 8 uniforms (`vfx/glsl/header.glsl`, `lights.odin`). Light Room's lights travel as a parameter array copied into every object's record every frame. There are no shadow maps and no light culling.
   *Needed:* a light buffer, culling per screen tile or cluster, and either shadow maps or soft shadows marched against a global scene. *Done in phase 3:* soft shadows traced through the global scene (see "Progress on phase 3").

8. **Collision and gameplay queries.** `collision.odin` handles 2D rectangles and circles only. Looks exist only as GLSL, so the CPU can't ask where a surface is.
   *Design decision:* evaluate the same look tree on the CPU, through an interpreter or generated Odin code, so that collision, picking, placement and AI agree exactly with what is drawn.

9. **Post-processing and image quality.** The main scene draws straight into the backbuffer, with no HDR target; Light Room tone-maps by passing an `exposure` parameter to every look. Temporal anti-aliasing, motion vectors and temporal reuse are missing. They matter most for ray marching: they hide its noise and aliasing and let its cost be spread over several frames. *Done in phase 3:* a half-float screen and a tone map layer, so looks return linear light, and reuse of the last frame for surfaces that stand still: buffer layers with a history, reprojection through the previous frame's cameras, and temporal anti-aliasing with the motion of moving objects (see "Progress on phase 3"); texture animation and what moves without a motion buffer still only get their history clamped.

10. **Threads and large worlds.** There is one global scene and no job system, so generating chunks in the background has nowhere to run. Positions are f32, so large worlds would need the origin shifted from time to time.

11. **Tools and text.** The editor previews 2D looks only: no 3D viewport or orbit camera. Text is raylib's bitmap font, with no world-space text. *Done in phase 2:* the editor shows looks that read the camera through an orbit camera (see "Progress on phase 2").

### Design decisions to make first

- **Rendering model.** Four options, roughly in order of effort:
  - (a) keep ray marching each object in its own quad, and add depth writes (smallest change);
  - (b) deferred: each object's quad writes depth, normal and material, then one screen-space pass does the lighting, with shadows from shadow maps or a coarse global distance field;
  - (c) ray march the whole screen against a global scene with an acceleration structure, using compute;
  - (d) hybrid: meshes generated from the distance fields for terrain and large things, ray marching for detail.

  For a real game, (b) combined with (d) is the recommended direction.
- **The look language:** whether looks get a typed 3D domain next to today's 2D `p` (see "Supporting 2D and 3D equally well" below).
- **CPU evaluation of looks** for gameplay (blocker 8).
- **Scene ownership:** an engine-owned 3D scene, or every game writing its own renderer the way Light Room does.

## Moving to Vulkan

Raylib's rendering layer (rlgl) only targets OpenGL and OpenGL ES, so moving to Vulkan means removing raylib from rendering.

1. **Draw a boundary around the renderer.** Rendering calls are currently spread across `engine.odin` (31 `rl.` calls), `entity.odin` (69 `rl.`, 9 `gl.`), `material.odin` (32 `rl.`, 14 `gl.`), `gpu.odin` (121 `gl.`) and the profiler overlay. The `DrawList` built by batching is already a good seam. What leaks through it: the `RaylibDraw` steps (text and cached looks), `rl.RenderTexture` layers, `BeginBlendMode`, and the matrices read back from rlgl (`gpu_posix.odin`).
2. **Replace what raylib does besides drawing:**
   - window: GLFW (`vendor:glfw`, already used directly) or SDL3;
   - input: engine procedures, since demos currently call `rl.IsKeyPressed` themselves;
   - colors: an engine `Color` type, since `vfx.Expr` and every demo's `colors.odin` use `rl.Color`;
   - text: the engine's own font rendering, for example a distance-field atlas built with stb_truetype, which also fits the "no fixed-resolution artwork" rule better;
   - a small 2D batcher for the profiler overlay and the editor's widgets.
3. **Compile shaders at runtime.** Looks are generated while the game runs, so the engine needs glslang or shaderc linked in; Odin has no vendor bindings for them, so they need foreign bindings. The generated GLSL changes:
   - `#version 330` becomes 450;
   - the `Instances` block and the samplers get set and binding numbers;
   - `gl_InstanceID` becomes `gl_InstanceIndex`;
   - the projection follows Vulkan's clip space (depth 0 to 1, y flipped);
   - the fast path for single instances (parameters read at constant indices, kept in registers) moves to push constants or specialization constants. Indexed reads made Light Room's letters 75% slower on Intel, so this path matters.
4. **Pipelines.** Vulkan bakes blend mode and target format into each pipeline: one pipeline per (shader, blend mode, single or batched variant, target format), or the dynamic-state extensions. The shader manifest and the `glGetProgramBinary` cache map onto a `VkPipelineCache` saved to disk, keyed by the driver's `pipelineCacheUUID`.
5. **Resources and synchronization:** 2–3 frames in flight; persistently mapped instance buffers per frame instead of one upload per frame; dynamic rendering (Vulkan 1.3) for layers, bloom and blur targets, with explicit barriers; swapchain recreation on resize, with letterboxing through the viewport; bindless descriptors, which remove the rule that instances share a draw call only if they share a data texture.
6. **Profiler and vsync.** GL timer queries become `VkQueryPool` timestamps. `VSync` `On`/`Off`/`Auto` becomes a choice between the FIFO, MAILBOX and IMMEDIATE present modes. The WGL path for Windows (`gpu_windows.odin`) goes away.
7. **Check parity** with the existing screenshot hooks (`ALGO_SHOT`, `ROOM_SHOT`, with `ZSE_FIXED_DT`) against the OpenGL build, and with `src/tools/benchmark.py`.

### Progress

Phase 0's main part landed in commit 0446e67:

- **The renderer boundary** (steps 1 and 2): `gfx.odin` for drawing, targets and textures, `window.odin` for input, time and monitors. The demos use them instead of raylib, except for colors and math. On OpenGL the screenshots are pixel-identical to before.
- **A Vulkan backend** behind it (steps 3–6), on Linux, chosen with `ZSE_BACKEND=vulkan`. It uses GLFW, shaderc, Vulkan 1.3 dynamic rendering and pushed descriptors, with two frames in flight and pipelines through a cache saved on disk. Changes from the plan above:
  - The generated GLSL is kept as it is; only its header and vertex shaders are swapped (`vfx.vulkan_sources`).
  - Single-instance draws still read their parameters at constant indices of the `Instances` block, so the fast path is unchanged.
  - Vulkan draws with raylib's matrices and bottom-up rows, and blits the screen upside down at present, so its frames match OpenGL's.
  - Text keeps raylib's default font, reproduced in `vk_font.odin`.
- **Parity checks:** every demo was checked against the OpenGL build with `ZSE_SHOT` and `ZSE_FIXED_DT` (step 7), on NVIDIA and on lavapipe, with no validation errors. The frames differ only by rounding (mostly 1/255, inside noise textures).

Then Vulkan became the only renderer: the OpenGL code (`gpu_posix.odin`, `gpu_windows.odin` and the GL half of every `gfx_*` procedure) and raylib were removed. The engine has its own `Color`, `Rectangle`, `Camera2D` and color helpers (`types.odin`), plain 2D drawing for tools (`draw2d.odin`, which the editor's interface now uses) and GLFW's key codes under raylib's names (`window.odin`). Frames stayed identical to the Vulkan backend's before the change, and validation is clean in every demo and the editor. The code type-checks for Windows, untested there.

On the laptop's own screen (Wayland), Vulkan is as fast as OpenGL or faster on both of its GPUs. On the Intel Iris Xe that drives the screen, Light Room runs at 76.8 FPS against 34.1 on OpenGL (GPU 29.2 → 11.2 ms per frame) and the stress test at 257 against 124. On the NVIDIA RTX 3070, `render` takes 30–43% less CPU time and GPU time is lower in every demo but AlgoGame. Presenting is up to 5× shorter: the slower present measured on the virtual display comes from Xvfb copying every frame back to system memory, not from Vulkan (see `CHANGELOG.md`).

Still to do:

- running on Windows (it needs the Vulkan SDK's shaderc) and macOS (MoltenVK and the portability extension);
- generating Vulkan GLSL directly instead of converting GLSL 330 (`vfx.vulkan_sources`), and dropping the conventions kept from OpenGL (rows bottom-up, raylib's matrices) once frames no longer need to match it;
- bindless data textures;
- the font of step 2.

**What Vulkan adds for 3D:** compute shaders, async compute for background generation, storage buffers, indirect draws driven by the GPU, multi-threaded command recording, mesh shaders, and hardware ray queries. Ray queries fit this engine particularly well: each distance-field object can be an AABB in a hardware BVH, with an intersection shader that marches it, which would address blockers 3 and 5 for scenes with many objects.

**Caveats:**

- Everything except hardware ray tracing and mesh shaders also exists in OpenGL 4.3–4.6 (macOS stops at 4.1). Vulkan is therefore not the first blocker: blockers 1–5 are engine design. If Vulkan is planned anyway, port before building the 3D renderer, so that it isn't written twice.
- SDL3's GPU API is a cheaper middle road: it runs on Vulkan, Metal and D3D12 and includes compute, but has no ray tracing and still needs SPIR-V compiled at runtime.
- Parity is a few weeks of work: roughly 1,600 lines of rendering code rewritten, plus Vulkan setup (device, swapchain, memory, synchronization), text and UI.

## Supporting 2D and 3D equally well

This is feasible through a restructure, not by adding 3D on top of the current entity model: a shared core with two scene front ends.

### What can be shared

Most of the engine's ~7,000 lines don't depend on the number of dimensions:

- the look pipeline: the `walk` hash, parameter slots, code generation, the shader cache, the shader manifest and the program cache (`vfx/codegen.odin`, `material.odin`). 3D looks need exactly this machinery: structure-keyed shaders whose parameters change at runtime;
- drawing: instance records, the draw list and instanced draws (`gpu.odin`);
- passes: buffer layers, reduced-resolution layers and bloom are render passes, which 3D needs too;
- scene time, params, the profiler, autoplay and the benchmarks, the look-script parser.

The 2D-specific parts are small and contained: `Entity`, the letterboxed `Camera2D`, `batching.odin` (its overlap grid exists to keep painter's order), `collision.odin`, and the 2D unpacking (size, rotation, extent, origin) in the generated `main`.

### What needs two versions

| Concern | 2D | 3D |
|---|---|---|
| What's visible | Layer order and quad overlap | Depth buffer |
| Object | A quad, with the look as a function of a 2D `p` | A distance field, a mesh or a volume, with bounds |
| Camera | Virtual resolution, letterboxed | Perspective, with frustum culling |
| Lighting | Height fields (`lit`, `lit_scene`) | Light buffers, shadows, possibly global illumination |
| Physics | Rectangles and circles | 3D shapes, or distance-field queries |
| Editor | Flat preview | Orbit viewport |

### Proposed structure

1. **A renderer core that knows nothing about 2D or 3D:** passes, targets, draw lists, and a camera per pass as uniforms. A 2D pass is an orthographic camera with depth testing off, so 2D keeps exactly today's cost. That is a requirement, not a nicety: the Intel `v_params` measurements showed that generality added for one case can quietly slow down another.
2. **Two scene types feeding the same draw list:** `Scene2D`, today's entities unchanged, and `Scene3D`, with transforms, bounds, culling and depth. Light Room already contains a hand-made prototype of `Scene3D` (`View`, `Camera`, `screen_quad`, the depth buckets, the shadow bins; the camera, the quads and the shadows have since moved into the engine). Moving that into the engine is the natural first step, and Light Room then serves as the 3D regression benchmark.
3. **Typed domains in the look language.** Nodes that work in any dimension (arithmetic, noise, color, mix, distance-field operations) are written once over 2D or 3D. Looks come in three kinds: 2D looks (`p` → color), 3D shapes (`p` → distance and material) and 3D materials (position, normal, uv → color). The code generator's functions for re-evaluated subtrees are the basis for `march(shape)`.
4. **Mixing the two.** This makes it one engine rather than two in one repository:
   - a 3D view can be a 2D layer: HUDs over 3D scenes, 3D props in 2D games;
   - a 2D look can be a 3D surface material, with `p` = the surface's uv, so every existing look (bricks, planets, terrain) becomes a texture for 3D objects with no images involved;
   - 2.5D effects come almost free: parallax, depth of field, height-field lighting.

### Progress on phase 1

Phase 1 moves Light Room's 3D renderer into the engine one piece at a time, checking at every step that Light Room draws the same frames (`ROOM_SHOT` with `ZSE_FIXED_DT`, in scene 1, the flood and the deep) and runs at the same speed or faster.

Done:

- **Cameras owned by the engine** (`camera3d.odin`). A `Camera3D` goes in one of four slots (`set_camera`), and each layer draws through one of them (`set_layer_camera`). Looks read their layer's camera from uniforms with `vfx.camera_origin`, `camera_dir` and `camera_pixel`, which replace the five per-entity params (`cam_pos`, `cam_a`, `cam_r`, `cam_d`, `cam_pix`) that Light Room rewrote on every entity every frame. Batching keeps entities of different cameras in separate draw calls. Light Room's projection helpers (`project`, `screen_quad`, `sphere_corners`, `camera_looking`) moved into the engine with it. Its frames are unchanged: identical on OpenGL outside the frame-rate text, and on Vulkan off by one channel value in one pixel. Its `update` takes about 0.1 ms less; the 2D demos' timings are unchanged (see `CHANGELOG.md`).
- **3D entities and culling** (`set_bounds` in `camera3d.odin`). An entity can carry points in the world (a box's or a sphere's corners, or up to 24 points around a curved shape) and a point to sort from. At the start of `render`, before layer images and batching, the engine projects them through the camera its layer draws with: the screen rectangle becomes the entity's quad, the entity is culled (`Entity.culled`, not drawn, separate from the game's `visible`) when nothing of it is in view, and its sort key becomes the distance from the camera to the sort point. Light Room's letters, pipe letters, cables, jet and fans no longer call `screen_quad` and `set_sort_key` themselves. Its frames are identical outside the frame-rate text. Its `update` takes about 0.05 ms less and `render` no more, and the 2D demos' timings are unchanged.

- **Depth** (`set_layer_depth`, `vfx.depth`). A look whose root is `vfx.depth(color, distance, coverage)` writes the distance along its ray as depth wherever it covers the pixel, and a depth layer's draws show only where nothing nearer was drawn. Light Room's objects and reflection layers have it: the bolts at the back of the hatch's lid now show, the cables pass behind the letters, and the lamp's bulb is cut by its shade. It costs nothing measurable on the GPU or the CPU. The sorted layers and Light Room's buckets stay, because blended edges still need back-to-front order: a partly covered edge pixel writes its depth too (a pixel that fails the depth test loses its color, so edges can't be left out of it), and something farther drawn after it is hidden there. That is why Light Room's corals don't write depth: their branches overlap at every joint, and the order of their round ends showed as dark specks.
- **Instanced records in 3D** (`set_instances_3d` in `camera3d.odin`). An instanced look's records can come with a sphere each around what they draw, and the engine places them in every frame through the camera of the entity's layer, as it places 3D entities: it writes each record's quad, sorts the records far to near and leaves out those out of view, or keeps their order and index (`.Kept`) when another array is read beside them by `vfx.instance_index`. Light Room's object buckets (kept, for their nearest occluders), corals and drops no longer project, sort or cull their records; frames are identical, and its `update` takes about 0.09 ms less for 0.01 ms more in `render`. The buckets themselves, which divide the objects between the letters in depth, are still the game's: they go once edges no longer need sorting.
- **3D lights in the frame block** (`set_lights_3d` in `lights.odin`, `vfx.lights_3d`). Up to 32 lights in the world (position, reach, linear color, intensity) go to the shaders once per frame with the cameras, and `point_lights`, `capsule_shadows` and `haze_lights` read them through `vfx.lights_3d(count)`, an array kind with no slots. Light Room's 24 lights (192 values) were copied into the parameters of every lit entity every frame, and its objects', letters' and cables' records carried them; they now reach the shaders once. Frames are identical. This is the first part of blocker 7's light buffer; culling lights per tile or cluster, and more lights than a uniform block holds, still need a storage buffer.

- **Edges in any order** (`set_layer_samples`, `vfx.depth(..., write = false)`). A multisampled depth layer is drawn into an image with 2, 4 or 8 samples per pixel and its own depth, resolved, and laid over the screen. A depth look covers as many samples as its coverage says, those farthest along the coverage's derivatives (`cover_samples` in the prelude), and writes them as if it covered the whole pixel, so depth decides per sample and its edges come out right in any order; lines thinner than a pixel keep their weight. Translucent looks (Light Room's water, drops, fans and corals) are tested at their depth without writing it, and a sorted multisampled layer draws the looks that write depth first, then the rest back to front. Light Room's objects and reflection layers have 8 samples: their objects are one instanced draw per view instead of up to 12 buckets between the letters, the jet and the plants. Its frames stay within 2% of before in all but a few dozen pixels, and drawing the layer unsorted changes nothing outside the translucent looks (75, 130 and 15 pixels changed without multisampling). The GPU takes about 5% longer. Where two surfaces cross inside a pixel, the crossing is still aliased: `gl_FragDepth` is one value per pixel.

### Progress on phase 2

Phase 2 gives the look language a 3D domain. Done:

- **Composable 3D shapes and `march`** (`vfx/node.odin`, `codegen.odin`, `glsl/shape.glsl`). A shape is a float expression of `point3()`, the point in the shape's own space: primitives take a point (`sd_sphere`, `sd_box3`, `sd_cylinder`, `sd_ellipsoid`, `sd_torus`, `sd_capsule3`), distances combine (`min`, `max`, `smooth_union`, `smooth_subtract`, `smooth_intersect`), and the point is moved, turned, bent, repeated or displaced before it reaches them (`sub`, `rotate_x`/`y`/`z`, `repeat3`, `noise` and `fbm` of a 3D point). `march(shape, origin, dir, bound, pix, steps)` sphere traces it, and `shape_normal` and `shape_at` evaluate it at a point. The code generator makes each shape a function of its point, straight-line like `main`, with a march and a normal written for it from a template; the parts of the shape that don't depend on the point (instance records, params, the camera) are computed once per pixel and passed in, so a step only computes what changes along the ray. `choose(index, cases...)` computes only the case it picks, so shapes chosen per instance still share one shader.
  The fixed `Solid` kinds and `sd_solid` are gone from the engine: Light Room's nine kinds are compositions in its own `looks.odin` (`solid_shape`, one `choose` over them; the blob is four spheres melted together, the twisted box a box with its point turned around y by its height, the carved box a box with three tunnels subtracted), and its frames are identical. The look scripts have the new nodes, and the editor's `shapes_3d` preset is a twisted, perforated column with a ring melted onto it and bumps from 3D noise, marched through a fixed camera, shaded with its own normal and with occlusion probed by `shape_at`, first through a fixed camera built in the script.

- **A 3D preview in the editor** (`src/tools/editor/editor.odin`). The look scripts read the camera (`camera_origin`, `camera_dir`, `camera_pixel`), and a look that does is seen through an orbit camera around the origin, which the editor puts in camera slot 0 every frame, centered on the preview: drag to turn it, ctrl+wheel to move it nearer or farther, right-click to put it back. The `shapes_3d` preset no longer builds its own ray. The editor also opens a script given on the command line.

- **2D looks as surface materials** (`vfx.surface`, `triplanar`, `surface_pixel`), the "mixing the two" step above. `surface(look, p, pixel)` evaluates any 2D look at a surface's coordinates and anti-aliases it for the size of a screen pixel there, so bricks far away or seen edge-on blur instead of shimmering; `triplanar` projects a look along the three axes of a shape's own space and blends by its normal, computing a projection only where it shows; `surface_pixel` gives a pixel's width from the march's distance and the angle the ray meets the surface. The prelude's anti-aliasing reads a macro, `LOOK_PX`, which stays the screen pixel in every look without a surface, so 2D looks compile to the same code. The looks of `at` and `surface` are now straight-line functions with their position computed by the caller, so a look used through `at` no longer computes its shared parts several times, and a 2D look can displace a shape (a surface inside the shape). The editor's `textured_3d` preset puts the brick wall on a rounded block with a dome. Coordinates from the primitives themselves (a sphere's latitude and longitude, a cylinder's angle and height) are left for when a game needs them; triplanar covers any shape.

- **Shadows and occlusion from the shapes themselves** (`vfx.shape_shadow`, `shape_occlusion`). `shape_shadow` traces a shape from a surface point towards a light and covers the light's disc by how close the ray passes, with the same penumbra as the capsules' shadows, so the two combine; `shape_occlusion` compares the shape's distance at a few points out along the normal with how far out they are. Light Room's objects now shadow themselves for lights 0..3 (traced within twice their bounding radius, only where the light reaches the surface) and are occluded by their own creases and holes: the carved box's tunnels are dark inside, and the blob's lobes shade each other. Shadows between objects still come from each object's neighbors as capsules: tracing the other objects' exact shapes needs a shape that loops over a list of records (a scene), which belongs with phase 3's global scene. The `shapes_3d` preset shows both.

### Progress on phase 3

Phase 3 is the lighting and image quality around the looks. Done:

- **HDR and a tone map** (`set_layer_tone_map`, `set_exposure` in `entity.odin`). Where a tone map layer comes in the drawing order, the screen drawn so far is copied and drawn back through one shader, `(1 - e^(-exposure · x))^(1/2.2)`, and the screen is half-float, as are the images of the layers below it (out of focus, multisampled), so light adds up past 1 and blends and blurs in linear light; layers above it draw display colors as before. Light Room's looks return linear light: the exposure curve and gamma it applied in every lit look (`finish`, with an `exposure` param on every entity) are now the engine's one pass, and a light's reflection in the floor and in the blurred reflection layer keeps its brightness (the lamp's bulb now shows as a bright spot in the floor instead of a faint one). Its halos (the lights' glows, the corals' tips) are drawn above the tone map, like a lens's glare, and so is its bloom, which keeps its threshold on display values. AlgoGame's colors in the deep, which were display values added over the finished color, are turned into the light that shows them (`to_light`, `plus_display`, `over_display`, `as_light` in Light Room's `looks.odin`; the look language gained `log`). Its frames stay close to before (scene 1 and the flood differ by less than half a channel value on average, the deep by 0.8). The other demos don't set a tone map and draw the same frames.

- **A global scene** (`set_scene_3d` in `scene3d.odin`, `vfx.scene_shape`, `scene_object`, `shape_shadows`). The game gives the engine its objects every frame, each a bounding sphere and a record of its own values (kind, place, rotation, size); the engine bins them into a grid (each object listed in every cell its sphere grown by a margin touches, each empty cell holding how far the empty space around it reaches), and the grid and the records go to the GPU once per frame in a storage buffer that every look draw binds. `scene_shape(object)` makes it a shape: its distance at a point visits the objects of the point's cell, skipping those whose sphere is farther than the nearest so far, capped at the margin plus the empty space around, a lower bound everywhere, so the shape nodes trace it like any shape. Light Room's objects and the logo's proxies are its scene, and the room and every object trace their shadows for four lights through it (`shape_shadows`, the four in one loop): the shadows have the objects' exact shapes instead of capsules the CPU picked per object, the objects shadow each other, and the CPU's shadow bins and polygon clipping are gone (Light Room's `update` 2.1 → 1.0 ms). The GPU pays about 0.7–0.8 ms more (on the RTX 3070, 1600×900), most of it the traversal of the scene; a convex object leaves itself out of its trace, and a mask per object leaves out the lights with nothing in the way, which helps little in a room this crowded. Blocker 3 is addressed for shadows; occlusion still comes from the neighbors' capsules.

- **Occlusion from the scene** (`scene_occlusion` in Light Room's `looks.odin`). The objects and the room probe the scene's exact shapes along the normal (`shape_occlusion`, within the scene's margin), in place of each object's neighbors' capsules and the room's occluders binned on screen: the objects' creases and holes still darken, since each object is in the scene, and the room's occlusion only lost the capsules' wide, faint darkening around each object. The neighbor lists (but the letters', which still shade them as capsules) and the occlusion bins are gone (Light Room's `update` 0.97 → 0.70 ms), and the GPU time stays about the same. Blocker 3 is addressed for shadows and occlusion; the letters still use capsules, since they are several capsules each in the scene and would shadow themselves through them.

- **Reusing the last frame** (`set_layer_history` in `entity.odin`, `vfx.layer_history`, `vfx.previous_screen`, `vfx.frame_number`). A buffer layer can keep the image it was drawn into in the previous frame (two images, swapped before it is drawn), which looks read with `layer_history`; the frame block carries the 3D cameras as the last frame drew them, so `previous_screen(pos)` gives where a point was on the screen then, and `frame_number` lets a look split its work between frames. Light Room's room shadows use it: each frame traces two of the four lights (0 and 1 in even frames, 2 and 3 in odd ones) and takes the other two from the last frame, where the same point of the room was (the room stands still, so the camera's motion is the whole reprojection): the shadow buffer costs 0.85 → 0.50 ms, for half the shadows one frame late every other frame (scene 1 differs from before by 0.3 of a channel value on average, the flood by 0.01). Fewer steps per frame with jittered samples accumulated over frames was tried first and dropped: below 8 steps the traces stop short of far occluders, which loses shadow outright, a bias that accumulating doesn't remove.

- **The objects' shadows from a buffer** (Light Room's `object_gbuffer_look`, `object_shadow_look`, `buffered_surface`; the engine's `BlendMode.Replace`, `vfx.scene_record4`). The objects are drawn first into a half-resolution G-buffer with depth (per pixel the ray's distance, in two half floats, the object's number in the scene and its mask of lights), and a buffer with a history traces their shadows from it, two lights a frame like the room's, its normal the gradient of the scene's exact shapes. The other two lights come from where the point was in the last frame, carried along with its object: each object's scene record holds its last place and rotation. Each object then reads its shadows back from the four buffer pixels around its pixel that hold the same object at about the same distance, so other surfaces' shadows don't bleed over its outline. The objects no longer trace shadows per pixel of every overlapping quad at full resolution: Light Room's frame takes about 0.38 ms less (3.1–3.2 → 2.7–2.8 ms in a still-camera A/B), and the frames stay within 0.11 channel values of before on average. A moving object's shadows are a frame late for half the lights every other frame, and where it uncovers another object, that object's history is wrong for that frame.

- **Temporal anti-aliasing** (`set_layer_temporal` in `entity.odin`, `TEMPORAL_SHADER` in `vk_draw.odin`; blocker 9). Under a temporal layer the 3D cameras move by a different fraction of a pixel every frame (a Halton sequence over 8 frames), and at the layer the screen drawn so far is blended with the last frames' result: each pixel's point comes from the screen's depth image, is put through the last frame's camera, read there from the history through a Catmull-Rom filter, clamped to the spread of the pixel's neighborhood this frame and blended in at 0.1. Depth layers below it get hard edges (a depth look covers a pixel if it covers half of it), which the jitter adds up into smooth ones, so their depth looks come out right in any order, as on multisampled layers. Light Room uses it in place of 8× multisampling of its objects' and reflection's layers (`ROOM_AA=msaa` brings that back): the room and the cave write depth for the reprojection, the objects draw into the screen instead of a multisampled image, and its tone map reads the history instead of copying the screen. Its GPU time per frame drops by about 0.3 ms (4.00 → 3.69 ms in an A/B), the letters and the cables most; their edges come out smoother than with multisampling, and surfaces slightly softer, most on the objects that turn, whose own motion the depth can't follow.

- **Motion of moving objects** (`set_layer_temporal`'s `motion`, `set_layer_buffer`'s `float32`). A temporal layer can take a buffer layer that tells how its pixels' points moved on the screen since the last frame, and their distance; the resolve uses the motion of the buffer pixels around a pixel whose distance matches the screen's depth there, and reprojects the rest as standing still. Light Room's objects write it into their G-buffer, now 32-bit float (motion, distance, the object's number; the light masks moved into the scene records): each point is carried back along its object's motion as the object shadows already did, so the G-buffer pass gains a few reads and no pass is added (a separate half-resolution motion pass cost 0.15 ms, mostly for being a pass; at quarter resolution it still cost 0.075). It costs about 0.06 ms per frame, and a tumbling object in the flood comes out more than twice as close to a supersampled reference (RMSE 0.012 → 0.005 over it) instead of smeared behind where it is. The letters, cables, drops and the water's animated textures still have no motion.

- **The objects' occlusion from the G-buffer** (Light Room's `object_gbuffer_look`, `buffered_surface`). The objects' ambient occlusion (5 probes of the scene's exact shapes along the normal) moved from every pixel of every object's quad at full resolution into the half-resolution G-buffer, in the fraction of the object's number (number + occlusion × 0.45, so the number still rounds to itself and the temporal layer still tells set pixels by a > 0.5), and each object reads it back from the same four buffer pixels as its shadows, those holding the same object at about the same distance. The objects and their G-buffer cost about 0.14 ms less together (0.79 → 0.65 ms in an A/B on one clock, Light Room's GPU time 3.79 → 3.69), and the frames differ from the per-pixel occlusion by 0.01 channel values on average (at most 6), against 1.02 for the occlusion as a whole in scene 1. `ROOM_AO=full` probes it per pixel as before. The G-buffer pays for overlapping quads, since writing depth from the shader rules out early depth tests: deferred lighting (below) would do the probing once per pixel.

- **Deferred shading of the objects** (Light Room's `surface_buffer_look`, `surface_values`, `object_hit(deferred)`; design decision (b) above, built from the engine's buffer layers). Under temporal anti-aliasing, whose hard edges a G-buffer's pixels have, the objects' G-buffer is drawn at full resolution (motion, distance, and a key per object: its number in the scene + 1, or a negative number of its own outside the scene), and the objects' pass marches nothing: each pixel takes the distance from the G-buffer, and only the object whose key it holds shades it, from its own record (normal, patterns, material). One half-resolution 32-bit float surface buffer with a history replaces the room's shadow buffer and the objects': it traces the shadows of whatever surface each pixel shows, room or object, two lights a frame as before, and probes the objects' occlusion (moved out of the G-buffer), storing the lights packed two to a channel (32-bit floats aren't filtered, so the history is read bilinearly by hand), the surface's key with its occlusion, and its distance; the room and the objects read their shadows from the buffer pixels holding the same surface at about the same distance. Each object is marched once per pixel instead of twice (at half and full resolution), and each half-resolution pixel's shadows are traced once (the room's were traced behind the objects too). The passes it replaces cost 2.10 ms, the new ones 1.97 ms (the surface buffer 0.71 against 0.93, the G-buffer 0.42 against 0.23, the objects 0.31 against 0.45, the room 0.53 against 0.49); Light Room's GPU time 3.81/3.66 → 3.61/3.64 ms in an A/B with `ROOM_DEFERRED=off`. Light Room has little overdraw, so lighting each pixel once saves little by itself: the gain is the march and the shadow pass done once. The frames differ by 0.18 channel values on average in scene 1 (shadows sampled at the full-resolution surfaces, the objects' outlines).

- **The letters in the G-buffer** (Light Room's `letter_gbuffer_look`, `letter_skip`; `vfx.scene_shape`'s skip as a run). The logo's letters are drawn into the objects' G-buffer under deferred shading, with their smooth normal (octahedrally encoded) in place of the motion and keys of their own below the objects' (the temporal layer takes them to stand still), and the surface buffer traces their shadows and probes their occlusion through the scene like everything else's, leaving out the letter's own proxies: the scene's `skip` can now be a run of objects, first to last. Each letter is then shaded from the G-buffer and the surface buffer instead of finding its nearest tube a second time and tracing its six nearest neighbor capsules. The letters now take shadows from everything in the scene, the objects and the whole of the other letters: in scene 1 the yellow light beyond the E no longer catches the Z's and S's right edges (with the exact letter capsules in the scene in place of the proxies, the same highlights go). The letters cost about 0.14 ms less (`logo_look` 0.49 → 0.15 ms, for 0.11 ms of G-buffer and 0.09 ms more surface buffer, in an A/B on one clock). The cables stay forward: they trace no shadows, are a pixel or two wide, which the half-resolution surface buffer can't resolve, and their cost is finding the nearest of their segments, which the G-buffer would only move.

Next:

- **A cheaper scene.** Tracing the scene costs Light Room about 0.7 ms more GPU time than the capsules did, most of it the traversal: the steps, the margin, masks of the lights per object, spheres stored with the entries, entries sorted by distance and quads of pixels sharing the lights' traces (subgroup operations) all measured no faster. What remains is to trace less: more reuse between frames (below), or shadows of the static parts baked into the scene.
- **Light culling** (from phase 1). A light buffer in a storage buffer, with the lights culled per screen tile or cluster, for more lights than a uniform block holds and looks that loop only over the lights near them (Light Room's light masks per object do this by hand). It waits for scenes with many lights: Light Room's first scene has five that each reach the whole room, and the deep scene nine short-range ones.

### Risks

- **The 3D performance ceiling.** Marching a distance field per pixel doesn't scale to terrain or open worlds. Meshing (chunks, levels of detail, compute) is a large subsystem with no 2D counterpart, and is where most of the 3D effort would go.
- **Authoring.** "No fixed-resolution artwork" is easy to honor in 2D and hard in 3D: every character and building has to be described in math. Tools decide whether 3D is usable: a 3D editor preview, probably composition through a node graph, and CPU evaluation of looks so that collision matches what is drawn.
- **Twice the surface to maintain:** two scene APIs, two sets of docs, editor modes and benchmarks. The changelog's rule of measuring every commit helps keep both sides honest.
- **The global singletons.** `scene` and `engine` would need to become several scenes and views; Light Room already fakes this with its mirrored view.

### Effort, for one developer

| Phase | Work | Size |
|---|---|---|
| 0 | Renderer boundary, then the Vulkan port (or OpenGL 4.5) | Weeks |
| 1 | Depth, cameras, `Scene3D` built from Light Room's code; 2D untouched | Weeks |
| 2 | 3D look domain, `march(shape)`, 3D preview in the editor | 1–2 months |
| 3 | Deferred lighting, shadows, HDR, temporal anti-aliasing | 1–2 months |
| 4 | Meshing for terrain, compute, CPU evaluation of looks, 3D physics | Several months |

After phase 3, the engine would support small and medium SDF-based 3D games about as well as it supports 2D games today. Phase 4 is what large procedural worlds need.

## Merging NME

NME ("No Mesh Engine", `docs/world/CONCEPT.md`) is a sister engine that branched off a line of ZSE that isn't in this repository: the courtyard and town scenes, on Windows and OpenGL 3.3. It was rebuilt on Vulkan as a 3D-only, fully procedural engine and has gone much further in 3D than this repository: it is most of phase 4 above, and more. Instead of porting its features one at a time, its renderer is merged into this repository as the engine's 3D world renderer, and the two are then unified step by step.

### What NME has

- **A frame of compute passes.** Visibility comes from rasterizing the shapes' box faces and then hitting each shape exactly (box, sphere, capsule, convex hull), with distance bricks for generated objects. Prototypes and instances, up to 16,384 objects.
- **Scene files** (`scenes/*.json`, NME's `courtyard/`) with named views, reloaded live, and far objects drawn as pictures (impostors) kept in a store on disk.
- **Shading:** a PBR model written once in GLSL (`src/shared/shade/shade.glsl`, imported by the Slang shaders), a physical sky and atmosphere (baked tables, cached), an eye model with AgX tone mapping.
- **Lighting:** the sun's shadow map in tiles, point and spot lights with traced shadows, GI from surface cells, ambient occlusion.
- **Materials and effects:** parametric surfaces (setts, stones, planks, glass…), rooms, fire, sparks, smoke, fog and mist, lens flare; an FSR-like temporal upscaler.
- **Large worlds:** 16 km of terrain (heights as triangles in rings), forests, grass, the world streamed in pieces (`docs/world/LARGE_TERRAIN.md`, `FOREST.md`, `GRASS.md`, `WORLD_IN_PIECES.md`).
- **Game parts:** a walker, a gyrocopter, goblins, a maze, a portal, a breakable wall and its debris, CPU queries of the world, sound (miniaudio), films (ffmpeg), controllers.
- About 30,000 lines of Odin, 12,000 of Slang and 2,600 of shared GLSL.

### What this repository has that NME lacks

The 2D engine and its demos; the look language (`vfx`), look scripts and the editor; the shader manifest; the profiler's zone tree, overlay and JSON reports; `benchmark.py` with autoplay, fixed steps, `ZSE_SHOT` and the changelog's measurements; GPU choice by kind; and Light Room's quad-based 3D (depth layers, temporal anti-aliasing, the scene grid, deferred shading).

### Where the two overlap

Both open their own window and Vulkan device and read their own input. Both have a profiler, screenshots, a tone map (ZSE's exponential one against NME's eye and AgX), temporal anti-aliasing (ZSE's TAA against NME's upscaler), a 3D camera and 3D lights. Each of these has to end up as one.

### Steps

1. **The code in, building and running with this repository's toolchain.** NME's packages under `src/world/` (its engine layer as `src/world/gpu`), the code it shared with ZSE under `src/shared/`, its scene files under `scenes/`, its demos under `src/demos/town`, `wood` and `terrain` and its tools under `src/tools/`. Odin and Slang come from the flake, the shaders are compiled at startup into a cache, paths count from the repository's root, and town's presets work without the `.bat` files. Measure of success: the same frames as NME's own build.
2. **One device and one frame.** Rebuild `src/world/gpu` on the engine's Vulkan device (`vk_device.odin`): the world records its passes into the engine's command buffer and its picture becomes a layer the engine composites. One window, one input, one set of timestamps; `ZSE_SHOT`, `ZSE_FIXED_DT`, autoplay and `benchmark.py` for town.
3. **Shaders through the engine.** Compile Slang in the engine's process (libslang) or keep `slangc`, and check the world's shaders in `editor --check`, as the look library is.
4. **2D over the world.** The engine's layers and text drawn over the world's picture, the world's depth readable by looks, and one tone map: ZSE's or NME's eye and AgX, chosen by measuring both on Light Room and town.
5. **Looks and the world's materials.** NME's shared surfaces as `vfx` looks, and `vfx` shapes and looks as world prototypes and materials, so the editor can author both.
6. **Docs.** A section and a diagram of the world renderer in `ARCHITECTURE.md`; `docs/world/` folded into it where it describes the current code rather than its history.
7. **Platform clean-up.** The Windows-only parts (the `.bat` scripts, PowerShell lines in debugging code), the Python generators of the shapeshifter houses and of the courtyard, and the AgX lookup tables in `src/world/data`, baked from their formula instead of kept as files.
8. **Light Room on the world renderer**, if it turns out cheaper there than as quads: the one 3D demo then shows both paths, or only one remains.

### Progress on step 1

- **Toolchain.** The flake's nixpkgs moved to 2026-12-29: Odin dev-2026-12 (dev-2026-07's LLVM 18 crashed compiling town; the only API change for the engine was `stbi.write_png`'s stride), shaderc 2026.1, and `shader-slang` (2026.21; NME pins 2026.23.1) for `slangc`.
- **Layout.** NME's `src/engine` is `src/world/gpu` (`package gpu`, imported as `eng`), `src/scene` and `src/land` are `src/world/scene` and `src/world/land`, `src/world` stays `src/world`, `shaders/` is `src/world/shaders`, `../shared` is `src/shared` (with the shapeshifter houses' JSON, not their generators), `../courtyard` is `scenes/`, NME's own documents are in `docs/world/`. Imports are relative paths, not collections.
- **Shaders** (`src/world/gpu/shaders.odin`; step 3 moved the compiling into the engine): `slangc` compiled each one on first use, and every one at startup, in parallel, into `$XDG_CACHE_HOME/zero_sprite_engine/world/shaders`. A shader was compiled again when its source or anything it includes was newer (slangc's depfile). The variants that `build.bat`, `run_terrain.bat` and `run_wood.bat` compiled with defines are rules in `SHADER_RULES`. A first run compiled 180 shaders in about 11 s. The sky tables and the store of far pictures went to the same cache.
- **Presets.** `TOWN=<words>` (`src/demos/town/presets.odin`) does what `run_town.bat`'s arguments did, setting only the `NME_*` variables not already set.
- **Fixes.** Wood bound pipelines it never made when started without `NME_W_TREE` (crashed on Linux's NVIDIA driver). `pack.odin` uses the pointer cases of `runtime.Type_Info` that the new Odin asks for. Wood and terrain's walk take `NME_SHOT` like town.
- **Frames.** At 1600×900 with `NME_FIXED_DT`, the merged build's frames match NME's own: the maze and street pixel for pixel, the town, the sun on the fire and the candle-lit room as closely as two runs of NME's build match each other (a mean difference of 0.2–0.6 levels, from loading spread over frames by time budgets).
- **Validation.** The validation layers report three things that NME's own build reports too: a depth image drawn with before its first layout transition, and an R16_UINT image sampled with a linear filter through a shader that declares it R32ui. Step 2 kept the world's own Vulkan code where it records its passes, so they are still there, to be fixed in the world's code.

### Progress on step 2

- **One window and device.** `src/world/gpu` no longer makes a window, instance, device or swapchain: `gpu.init` opens the engine (`zse.init_context`) and takes its window, device and queue (`zse.vulkan_context`). What the world needs of the GPU goes through `InitOptions.device` (`src/engine/vulkan.odin`): `card_lacks` turns down GPUs without it, `device_request` turns on its features and extensions (maintenance4, shader draw parameters, storage image formats, fragment stores, anisotropy, the memory budget; the statistics and shader clock when asked for). The engine's GPU choice (`ZSE_GPU`, `InitOptions.gpu`) now picks the world's GPU too, and it requires a queue family with compute.
- **One frame.** The engine's `run` is split into `begin_frame`, `end_frame` and `close_context`, which the world's `frame_begin`, `frame_end` and `shutdown` call: the world records its passes into the engine's command buffer (`zse.vulkan_frame`) between them, with the engine's frames in flight, and `frame_end` blits its frame onto the engine's picture layer (`set_layer_picture`, `layer_picture`), which the engine draws with its other layers and presents. The engine's screenshot of a town frame (`ZSE_SHOT`) is identical to the world's own (`NME_SHOT`), and both to NME's build. The existing demos draw the same frames as before (breakout pixel for pixel; Light Room within its own run-to-run variation, which is larger than earlier samples showed: 0.003 to 0.05 levels on average between runs of one build).
- **One input, timings and settings.** Keys, buttons and the cursor come from the engine's input. Each of the world's passes is a GPU row in the engine's profiler (`gpu_pass`, `<pass> (gpu pass)`), its frame work the `update` zone. `ZSE_FIXED_DT` also sets the world's clock, `ZSE_SHOT`, `ZSE_PROFILE_SECONDS`, `ZSE_GPU` and `ZSE_VALIDATE` work, `NME_FULLSCREEN` fills a monitor through `fill_monitor` (on Wayland too), and `NME_MONITOR` chooses which.
- **Benchmarks.** Under autoplay town flies by itself over the hills (`hills forest auto`, silent), and `benchmark.py` runs it as `town`, skipping it for checkouts that don't have it.
- **Left for later steps.** The world still keeps its own query pool beside the engine's (its tools read `on_timings`), its gamepad, cursor capture and scripted keys (`NME_KEYS`), its text pass and its own text report (`NME_PROFILE_SECONDS`). NME's late-start Vsync (`NME_VSYNC=late`) needs the engine's present to wait for each picture and is plain Vsync until then. A world loop doesn't count allocations for the profiler, as `run` does. The world's picture is copied once per frame (a blit of the frame, about as cheap as NME's copy to its swapchain was).

### Progress on step 3

- **libslang in the engine's process.** `src/engine/vk_slang.odin` binds Slang's C API (the flake's `shader-slang`, now also on the library paths): `slang_open` makes a global session with GLSL enabled (13 world shaders `import glsl`), `slang_compile` takes the source and slangc's own arguments (`spProcessCommandLineArguments`) and returns the SPIR-V, the files Slang read and its diagnostics, in memory; `slang_close` destroys the session. The SPIR-V is byte for byte slangc's (all 187 files of a cold cache compared), and so are the lists of files read. Odin links the library only into programs that call it: the 2D demos don't load it. `spGetEntryPointCodeBlob` crashes on a request set up from arguments, so the code is the target's (`spGetTargetCodeBlob`), which holds the one entry point. `slangc` and `ZSE_SLANGC` are gone.
- **Faster first runs.** A process per shader loaded Slang's core module every time (0.2 s of a tiny shader's 0.24 s); a session per thread loads it once (about 0.15 s). A cold cache now compiles 178 shaders in 4.0 s instead of 180 in 11.6 s. Each session holds about 230 MB, so at most 8 threads compile at once (`SHADER_THREADS`): on 20 cores, 8 threads take 3.9 s and 2.1 GB, 20 threads 3.6 s and 4.7 GB, one 17.8 s and 0.46 GB. glibc kept 1.3 of 1.66 GB after the sessions closed, so `slang_close` trims its arenas (`malloc_trim`: 46 MB left).
- **The cache.** The key adds Slang's version (`slang_version`), so a new Slang compiles everything again, which the depfile didn't notice. The files a shader read are listed beside it one a line (`<spv>.files`, in place of slangc's depfile). The ten plain variants of sources that only compile with a value (`PARTS=2`: the grass, the meadow, the near tiles and maps) and a second `wood_tile_draw` aren't compiled any more: `all_shader_files` lists those sources only through their rules.
- **`editor --check`** compiles every world shader afresh, in memory, after the look library and before the presets (`check_shaders`, 178 in about 3.5 s), and fails with the logs of those that don't compile (a stray line in `lib/halves.slang` failed every shader that includes it).

## Recommended path

1. Pin down the 3D target narrowly before starting, for example "SDF scenes of room-to-level size".
2. Decide on the graphics API first (Vulkan, SDL3 GPU or OpenGL 4.5), and draw the renderer boundary before any 3D work, so that the 3D renderer is written once.
3. Make phase 1's measure of success "Light Room rebuilt on the engine's `Scene3D`, with the same frames and the same or better timings", checked with `ROOM_SHOT` screenshots and `benchmark.py`.
4. Treat the 2D demos' benchmarks as a hard guardrail throughout: no 3D feature may make a 2D frame slower.
