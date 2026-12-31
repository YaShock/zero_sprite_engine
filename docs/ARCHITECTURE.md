# Architecture

Zero Sprite Engine draws everything except text with fragment shaders that it generates from trees of math. A game never loads an image: it describes each visible thing as a function of position (and time, and a few numbers it changes while playing), and the engine turns that description into GLSL, compiles it once, and draws every entity that uses it.

This document follows that path from game code to the GPU. The diagrams are SVG files in [`diagrams/`](diagrams/), so they can be edited alongside the code.

## The packages

| Package | Role |
|---|---|
| `src/engine/vfx` | The look language: node constructors (`node.odin`), the look-script parser (`script.odin`), code generation (`codegen.odin`) and the GLSL library (`glsl/`). It knows nothing about entities or windows. |
| `src/engine` | The runtime: frame loop (`engine.odin`), entities and layers (`entity.odin`), materials and the shader cache (`material.odin`), batching (`batching.odin`), scene lights, the shader manifest and the profiler; the renderer boundary (`gfx.odin`, `gpu.odin`), plain 2D drawing for tools (`draw2d.odin`) and input (`window.odin`), carried out with Vulkan (`vk_*.odin`), see section 5; its basic types and color helpers (`types.odin`). |
| `src/demos/*` | Games. Each is a `package main` with its colors, its looks (compositions of `fx.*` calls) and its game logic. |
| `src/tools/editor` | Entity editor: look scripts with a live preview and parameter sliders, and an orbit camera for looks that read the camera. |
| `src/world`, `src/shared` | The 3D world renderer merged from NME (`docs/3D_TRANSITION.md`, "Merging NME"): scene files, compute passes in Slang (`src/world/shaders`), terrain, forests, lights and sky, on the engine's device through `src/world/gpu` (NME's engine layer, now built on `vulkan.odin`); `src/shared` holds the shading model, shapes, generators and surfaces it reads. Its demos are `src/demos/town`, `wood` and `terrain`; its own documents are in `docs/world/`. |

The world renderer draws on the engine's window and device but not through looks: it records its own compute passes into the engine's frame and copies its picture onto a picture layer (see "Code beside the engine" below). A section on its passes comes with a later step of the merge.

The engine keeps one global scene: `add_entity`, `set_param`, `run` and the rest act on it.

## 1. Making a look

![Making a look: game code builds a node tree, add_entity hashes its structure, the shader cache is looked up by that key; only a new structure is compiled](diagrams/1-making-a-look.svg)

A look is an expression tree of `^vfx.Node`, built by constructors such as `coord`, `param`, `fbm`, `sd_box`, `fill`, `glow`, `lit` and `stack`. Every node is a pure function of the local position `p` (object space, origin at the entity's center, y down). Constructors take plain numbers, vectors and colors as well as nodes, and record the procedure that called them, which the profiler uses to name looks. Trees live in temporary memory and are freed at the end of the frame.

`add_entity(look, pos, size, options)` makes a `Material` for the entity:

1. `vfx.layout` walks the tree once. It hashes the tree's structure into a key and gives every number in it a parameter slot. The slots' starting values are the material's own copy of its parameters.
2. The shader cache is looked up by that key. Entities with the same tree shape, such as all bricks of one kind, share one shader and differ only in their parameter values.
3. A key seen for the first time is compiled: `vfx.compile` generates the GLSL, and the program is taken from the first of
   - the **shader manifest** (`.shader-cache/<game>.shaders`): every shader the game used in its last runs, compiled at startup before the first frame;
   - the **SPIR-V cache** (`~/.cache/zero_sprite_engine/spirv`): modules compiled by shaderc, keyed by their source, shared by all games;
   - **shaderc**, which compiles the GLSL to SPIR-V at runtime and saves it to that cache.

   The driver then makes a pipeline the first time the shader is drawn, through a pipeline cache it keeps on disk.

`precompile(look)` does the same at load time, for looks that first appear mid-game. Games change a material's numbers with `set_param(id, name, value)`; that never recompiles anything.

## 2. From tree to shader

![The tree mask(param tint, fill(sd_circle(coord, param radius))): its params take slots 0-3 and 4, packed into u_p(0) and u_p(1); each node becomes a local t0 to t5](diagrams/2-tree-to-shader.svg)

This is the `main` that `vfx.compile` generates for the tree above, unedited:

```glsl
// the instance's record, unpacked
u_size = v_shape.xy; u_rot = v_shape.z; u_age = v_shape.w;
u_extent = v_frame.xy; u_origin = v_frame.zw;
vec2 p = (fragTexCoord - 0.5) * u_extent;
// one local per node, children first
vec4 t0 = vec4(u_p(0).x, u_p(0).y, u_p(0).z, u_p(0).w);
vec2 t1 = p;
float t2 = u_p(1).x;
float t3 = length(t1) - t2;
float t4 = fill_aa(t3);
vec4 t5 = t0 * vec4(1.0, 1.0, 1.0, t4);
finalColor = t5;
```

- Every node is computed once, into a local. Only subtrees evaluated at other positions (`lit`, `lit_scene`, `shatter`) become GLSL functions `n<id>(vec2 p)` that can be called more than once. The look that `at` or `surface` evaluates elsewhere becomes a function `look_<k>(vec2 p)` of straight-line locals like `main`'s, called with a position computed in `main`.
- Every number is a parameter slot, packed four to a `vec4` and read with `u_p(i)`. Only the structure of the tree is compiled into the shader. With `InitOptions.bake_constants` (AlgoGame, Light Room), plain constants are written as literals instead: faster shaders, but looks differing in a constant no longer share one.
- `walk` in `codegen.odin` hashes the tree and assigns the slots in one pass, which both `layout` and `compile` use, so the key and the generated code always agree. Anything that changes the generated code must also go into that hash.
- `gate(condition, value)` computes `value` only inside an `if`, so an expensive subtree costs nothing where it isn't needed, and `choose(index, cases...)` computes only the case `index` picks.
- 3D shapes are distances written in terms of `point3()`, the point in the shape's own space: primitives (`sd_sphere`, `sd_box3`, ...) take a point, and the point can be moved, turned, bent or repeated before it reaches them (`sub`, `rotate_y`, `repeat3`, 3D `noise` and `fbm`), the distances combined with `min`, `smooth_union`, `smooth_subtract` and so on. `march(shape, ...)`, `shape_normal` and `shape_at` evaluate a shape at points of their own, so the shape becomes a function `float shape_<k>(vec3 q, ...)`, straight-line like `main`, with `march_<k>` and `normal_<k>` written for it from `glsl/shape.glsl`. So are `shadow_<k>` and `occlusion_<k>` for `shape_shadow` (a soft shadow traced through the shape towards a light) and `shape_occlusion` (its ambient occlusion, probed along the normal), with which Light Room's objects shade themselves; `shape_shadows` traces four lights in one loop, so the trace's code is written once. `scene_shape(object)` makes the game's 3D scene a shape (see "Around the draw path"): `object` is one object's distance, written in terms of `point3()` and the values of its record (`scene_object`, `scene_object4`), and the scene's function `scene_<k>` (from `glsl/scene.glsl`) looks up the point's grid cell and takes the nearest of the objects listed there, through `object_<k>`. Whatever in the shape doesn't depend on the point (instance records, params, the camera, but not constants) is computed once in `main` and passed in, so a march step only computes what changes along the ray.
- Any 2D look can color a 3D surface: `surface(look, p, pixel)` evaluates it at the surface's coordinates with its anti-aliasing made for the size of a screen pixel there (`surface_pixel`), so it blurs with distance and at grazing angles instead of shimmering. The prelude's anti-aliasing reads the macro `LOOK_PX`, which is `u_px` in every other look; a look with a `surface` defines it as `u_px * px_scale` and sets `px_scale` around each call. `triplanar(look, pos, normal, scale, pixel)` projects a look along the three axes and blends the projections by the normal, computing each only where its weight isn't zero.
- The generated code calls helpers from `glsl/prelude.glsl` by name (noise, distance functions, lighting, particles) and reads its inputs as declared in `glsl/header.glsl`.

Some looks need more than a few numbers:

- `param_array` puts a list of values (a few hundred at most) in the parameter slots, read by index with `pget`.
- `data_array` keeps larger lists in a float texture owned by the material, read with `dget`; only the rows the game changed are uploaded.
- `instances` makes an instanced look: one entity drawing one quad per record of an array, in a single draw call, through `vertex_instanced.glsl`. AlgoGame's rock slices, corals and light splats work this way.
- `bins` (from `bin_shapes`) sort long shape lists into a grid, so each pixel only visits the shapes in its cell.
- 3D looks (Light Room) cast a ray through each pixel: shapes traced with `march` (Light Room's object kinds are one `choose` over its shapes, so all its objects share one shader), point lights, shadows traced and occlusion probed through the 3D scene, haze. The ray comes from the 3D camera of the entity's layer (`camera3d.odin`: `set_camera` puts a `Camera3D` in one of four slots, `set_layer_camera` picks a layer's slot), which `vfx.camera_origin`, `camera_dir` and `camera_pixel` read from uniforms, so moving the camera changes no entity. An entity given 3D bounds (`set_bounds`: box corners, a sphere's cube or the points around a curved shape) is placed, culled and sorted by the engine through that camera when the frame is drawn, so the game never computes its quad; so are the records of an instanced look given a sphere each (`set_instances_3d`), each record's quad written into it. A look whose root is `vfx.depth(color, distance, coverage)` writes the distance along the ray as depth, and on a layer with depth (`set_layer_depth`) the layer's draws show only where nothing nearer was drawn: surfaces that cross each other are cut where they meet, whatever order they are drawn in. Edges are blended, and a partly covered edge pixel writes depth too, so depth layers are still sorted back to front for their edges, unless they are multisampled (`set_layer_samples`): there each depth look covers as many samples as its coverage says, those on the covered side of its edge, as if it covered the whole pixel, and depth decides per sample, so its edges come out right in any order. Such a layer is drawn into a multisampled image before the frame, resolved and laid over the screen like an out-of-focus layer; on it the looks that write depth are drawn first, then the translucent ones (`vfx.depth` with `write = false`: tested at their depth, not written) back to front. Depth layers below a temporal layer (`set_layer_temporal`, temporal anti-aliasing) get the same order freedom another way: their depth looks have hard edges (a look covers a pixel where it covers half of it or more, and none of it otherwise), and since the 3D cameras move by a different fraction of a pixel every frame, the temporal layer's blend of each frame with the last ones adds the hard edges up into smooth ones (`layer_any_order` tells whether a layer has either).

## 3. One frame

![One frame: on the CPU, update, offscreen images, batching, the draw list and submit_draws; submit_draws uploads all instance records once and issues one instanced draw per call; on the GPU the vertex shader reads each record and the look shader reads its parameters from the same buffer](diagrams/3-one-frame.svg)

`run(on_update)` repeats until the window closes or the game calls `quit()`. Each pass is `begin_frame` (step 1 up to `on_update`), the game's update, and `end_frame` (steps 2 to 5 and presenting); a program that keeps its own loop, as the 3D world's demos do, calls those two itself and `close_context` after its last frame.

1. **Update.** Scene time advances (scaled by `set_time_scale`; `ZSE_FIXED_DT` makes it a fixed step; it stands still in the first two frames, since the first one is timed from window creation, startup included), and the game's `on_update` moves entities and sets parameters.
2. **Placing and offscreen.** Under a temporal layer the 3D cameras first move by this frame's jitter (a point of a Halton sequence over 8 frames, within a pixel, added to each camera's screen center in `camera_uniforms`). Entities with 3D bounds (`set_bounds`) are placed through their layer's camera: each one's quad becomes the screen rectangle of its bounds, it is culled if they are out of view, and its sort key becomes the distance from the camera to a point the game chose. Instanced records given spheres (`set_instances_3d`) get their quads the same way, sorted far to near with those out of view left out, or kept in order. Then cached looks whose texture is stale are re-rendered, and layer images are drawn: buffer layers (half-float, or 32-bit float for exact values) that other looks read with `layer_sample` (a buffer with a history, `set_layer_history`, first swaps its image with last frame's, which looks read with `layer_history`), reduced-resolution layers (drawn small, optionally blurred, and stretched over the screen), and multisampled layers (drawn into a multisampled image with its own depth, then resolved).
3. **Batching** (`batching.odin`). Walking the layers in z order, each entity joins the newest group of its shader, blend mode, camera (its layer's 3D camera slot) and depth testing, unless an entity in a later group overlaps its quad. A 32 × 32 grid over the screen finds the overlaps. Only the order of overlapping quads is kept, so even mixed layers share draw calls. Sorted layers (by y, or by a sort key such as distance from a 3D camera) are ordered first.
4. **The draw list.** The groups become a `DrawList`: instance records, and steps that are either draw calls or 2D draws (text and cached looks, `RaylibDraw` steps, drawn by the 2D batch). Consecutive instances with the same shader, blend mode, pixel size, camera and data texture share one call.
5. **Submit.** All records are uploaded into a uniform buffer at once. Then each call binds a 64 KB window of it starting at its first record, picks its program (section 4), sets the few values that aren't in records (matrices, time, pixel size, the camera slot; the scene lights, the cameras, the 3D lights, the cameras as the last frame drew them and the frame's number once per frame, in the frame block, and the 3D scene once per frame, in a storage buffer) and textures, and issues one instanced draw (`vkCmdDraw`).

A bloom layer, a tone map layer, a reduced-resolution layer or a picture layer interrupts the list: what was batched so far is drawn first, then its image. A tone map (`set_layer_tone_map`) copies the screen drawn so far and draws it back through one curve, `(1 - e^(-exposure · x))^(1/2.2)`, so the looks below it return linear light that can add up past 1: the screen and the images of the layers below it are half-float then, and the layers above it draw display colors. A temporal layer (`set_layer_temporal`, `draw_temporal`) blends the screen drawn so far with its history, an image of the last frame's result, into the history's second image (`TEMPORAL_SHADER` in `vk_draw.odin`, which reads the screen image itself): each pixel's point is found from the screen's depth image along the camera's ray without the jitter, put through the last frame's camera to find where it was, read there from the history through a Catmull-Rom filter, kept within the spread of the pixel's 3 × 3 neighborhood this frame (so what moved on its own leaves no trail; a `motion` buffer layer can tell how it moved instead: per pixel its point's screen motion and distance, used where the distance matches the depth) and blended in at `weight` (0.1) to the history's 0.9. The result becomes the history and is drawn back over the screen, or, when the tone map comes right after it, the tone map reads it in place of a copy of the screen. After the list, the frame is presented. Vsync starts on and, in `Auto` mode, turns off if it keeps the game below its target frame rate.

On the GPU, `vertex.glsl` draws one quad per instance from the first three `vec4`s of its record. The look's fragment shader then runs per pixel and reads the instance's parameters from the same buffer.

## 4. Instance records and the two shader variants

![The instance buffer: call A draws three instances of one look, five vec4s each, and reads them with the batched variant; call B draws another look alone and reads at constant indices with the single variant](diagrams/4-instance-records.svg)

Each instance is a record of `vec4`s:

| Row | Contents |
|---|---|
| 0 | quad center and size on screen |
| 1 | logical size, rotation, age |
| 2 | drawn extent (size plus padding), world origin |
| 3 … | the look's parameter slots |

A call's records start where the driver allows a uniform buffer window to start (`minUniformBufferOffsetAlignment`), hence the padding between calls.

How a shader finds its parameters depends on how many instances the call draws, so each look shader has two variants:

- **Single** (`u_p(i) = u_inst[3 + i]`): for calls of one instance, and for instanced looks. The indices are constants, so drivers keep the values in registers, as cheap as plain uniforms. It is compiled when the material is made.
- **Batched** (`u_p(i) = u_inst[v_params + i]`, with `v_params = gl_InstanceID × stride + 3`): for calls of several instances. The offset is known only per instance, which some drivers turn into a memory load per read: on Intel this made Light Room's letters take 75% longer. It is compiled the first time a look is drawn several to a call (or by `precompile`), and the shader manifest records it for later runs.

`call_program` in `material.odin` picks the variant for each call; `vfx.batched_source` makes the batched source from the single one.

## 5. The renderer

Everything the engine draws goes through `gfx.odin`, a boundary shaped like raylib's immediate-mode calls (the engine was built on raylib and OpenGL, which Vulkan replaced): windows and frames, targets and textures, rectangles, lines and text, blend modes, the blur and bloom shaders, screenshots. Look draws go through `gpu.odin` (`upload_instances`, `draw_instances`) and GPU timestamps for the profiler. Input, time, monitors and the clipboard go through `window.odin` (`key_pressed`, `mouse_position`, `get_time`, ...), with GLFW's key codes under raylib's names. Tools draw their interfaces with `draw2d.odin` (`draw_rect`, `draw_label`, `begin_clip`) from an overlay. Games use the engine's own types (`types.odin`: `Color`, `Rectangle`, `Vector2`) and color helpers (`color_from_hsv`, `color_brightness`); nothing links raylib.

The renderer (`vk_window.odin`, `vk_device.odin`, `vk_draw.odin`, `vk_shaderc.odin`, `vk_font.odin`) opens its window with GLFW and draws with Vulkan 1.3: dynamic rendering, synchronization2 and pushed descriptors (`VK_KHR_push_descriptor`), one pipeline layout for every shader. It was written to draw exactly as the OpenGL renderer it replaced, and frames stayed the same pixel for pixel; some of its conventions come from that:

- **Rows count up.** Everything is drawn with raylib's matrices (y down), so every image holds its rows bottom-up, as GL's did. The screen is an image of its own, blitted upside down onto the swapchain when the frame is presented. Sampling, `gl_FragCoord`, copies and screenshots keep the meaning they had. Vulkan clips z to 0..1, so the projection sends z to 0.
- **GLSL 330, converted.** Looks are generated as GLSL 330, the form the shader manifest keeps; `vfx.vulkan_sources` swaps the header for `header_vk.glsl` (explicit locations and bindings), the vertex shaders for `vertex_vk.glsl` and `vertex_instanced_vk.glsl`, and a few declarations, and leaves everything after the header alone. shaderc compiles that to SPIR-V at runtime. The loose uniforms become push constants (matrices, screen, pixel size, time, stride, camera slot, instance layout) and a `Frame` block (the scene lights and the cameras).
- **One open command buffer.** The current frame's command buffer is begun when the previous frame is submitted, so uploads and draws can be recorded at any time. Drawing into an image starts dynamic rendering lazily; whatever must happen outside it (layout transitions, copies, uploads) ends it, and the next draw resumes it. Each image's layout is tracked and changed where needed.
- **Per-frame memory.** Instance records, the frame block, the 3D scene, 2D vertices and uploads go into a ring of host-visible buffers owned by the frame. Two frames are in flight; anything unloaded is destroyed once its frame has finished on the GPU.
- **raylib's 2D drawing, reproduced.** Text, cached looks, layer images, the profiler's overlay and tool interfaces go through a 2D batch with raylib's default shader, corners, triangle split and default font (`vk_font.odin`).
- **Pipelines** are made the first time a shader is drawn with a blend mode into an 8-bit or half-float target, with or without depth, through a pipeline cache saved on disk.
- **Depth.** An image gets a depth image (32-bit float) the first time a depth layer draws into it; clearing the image clears it too. Draws of a depth layer restart dynamic rendering with it attached; a look with `vfx.depth` tests and writes it, any other draw is tested at z = 0, which always passes.

## Around the draw path

- **Scene lights** (`lights.odin`): up to 8 point or directional lights and an ambient color, read by looks built with `lit_scene`, and the 3D lights (`set_lights_3d`, up to 32 positions in the world with a reach, a color and an intensity), which `point_lights`, `capsule_shadows` and `haze_lights` read through `vfx.lights_3d`. Both go to the shaders once per frame in the frame block, so no entity carries them in its parameters.
- **3D cameras** (`camera3d.odin`): four slots of `Camera3D` (position, frame, focal length), one per layer, with the projection helpers games use to place quads (`project`, `screen_quad`, `camera_looking`), and 3D entities: `set_bounds` gives an entity points in the world that the engine projects at the start of `render` (`place_3d_entities`) into its quad, its culling (`Entity.culled`, kept apart from the game's `visible`) and, optionally, its sort key; `set_instances_3d` gives an instanced look's records a sphere each, which `place_3d_records` projects into the records' quads, sorting and culling them.
- **3D scene** (`scene3d.odin`): `set_scene_3d` gives the engine the game's objects for this frame, each a bounding sphere and a record of the game's own values (Light Room: kind, place, rotation, size). The engine bins them into a grid, listing each object in every cell its sphere grown by a margin touches, and gives each empty cell the number of empty rings of cells around it (`free_rings`). The grid and the records go to the GPU once per frame in a storage buffer (binding 5 of the pipeline layout, `scene_block`), which every look draw binds, so any pixel can ask how far the nearest object is (`vfx.scene_shape`): the objects of its cell, skipping those whose sphere is farther than the nearest so far, at most the margin plus the empty space around the cell, which is still a lower bound, so shadows trace it like any shape. Light Room's objects and the logo's capsules are its scene, and the room and the objects trace their shadows and probe their ambient occlusion through it.
- **Reusing the last frame:** a buffer layer with a history (`set_layer_history`) keeps the image it was drawn into in the previous frame: it has two images and swaps them before drawing, and `vfx.layer_history(z, at)` reads the previous one (as `layer_sample` reads the current one; the program's layer is `z + vfx.LAYER_HISTORY`, so `vk_draw_instances` binds that image). `vfx.previous_screen(pos)` gives where a 3D point was on the screen in the last frame, through the layer camera as it was then (the frame block carries the cameras of the previous frame), and `vfx.frame_number()` the frame's number, so a look can do part of its work each frame and take the rest from the last, where the same point was. Light Room's room shadows trace two of their four lights a frame this way, the other two reprojected from the frame before. Its objects' shadows too: the objects are first drawn into a half-resolution G-buffer (a buffer layer with depth and `Replace` blending, which writes the values as they are: each pixel's distance along the ray and the object's number in the 3D scene, with the surface's ambient occlusion, probed there, in the number's fraction), a second buffer traces two lights a frame from those surfaces and reprojects the other two (each object's scene record carries its last place and rotation, which `vfx.scene_record4` reads by number, so the point moves with its object), and each object reads the shadows and the occlusion back from the buffer pixels that hold the same object. Under temporal anti-aliasing it defers the objects' shading: the G-buffer is full resolution (each pixel's motion, distance and object key: the number in the scene + 1, or a negative number of its own for an object outside the scene), one half-resolution 32-bit float surface buffer with a history traces the shadows of whatever each of its pixels shows, room or object (two lights a frame, packed two to a channel, since 32-bit floats aren't filtered), with the objects' occlusion, the surface's key and its distance, and the objects' pass marches nothing: each of its pixels takes the distance from the G-buffer and is shaded only by the object whose key it holds. The room reads its shadows from the same buffer, and so do the logo's letters: they are drawn into the G-buffer too, with their smooth normal in place of the motion and keys of their own, and their pixels in the surface buffer leave out the letter's own capsules in the scene (`vfx.scene_shape` can leave out a run of objects, the letter's first to last).
- **Blending:** `Alpha`, `Additive`, `Premultiplied` (one look can draw a solid shape and the light around it), `Max` and `Replace` (no blending, for buffers whose channels hold values other than color).
- **Code beside the engine** (`vulkan.odin`): code that records its own Vulkan commands, the 3D world (`src/world`), shares the engine's window and device. `InitOptions.device` lets it turn GPUs down (`DeviceHooks.lacks`) and ask for features and extensions before the device is made (`DeviceHooks.request`, a `DeviceRequest` the engine's own are in already); `vulkan_context` gives it the window, device and queue. Between `begin_frame` and `end_frame` it records into the frame's command buffer (`vulkan_frame`, which ends the engine's rendering; the engine binds its state again after it), and `gpu_pass(name)` times its passes in the profiler, listed with the looks as `<name> (gpu pass)`. A picture layer (`set_layer_picture`) shows its result: `layer_picture` hands it the layer's image to write, in `TRANSFER_DST_OPTIMAL` layout, and the engine draws that image over the virtual screen unblended when it reaches the layer (`draw_layer_picture`), after a barrier that waits for the writes. The world copies its frame there with a blit, as it once copied it onto its own swapchain, so with `match_window` the engine's screen holds the world's frame pixel for pixel. Its Slang shaders are compiled by the engine too (`vk_slang.odin`: libslang in the process, a session per thread, `slang_compile` given slangc's arguments), and cached by the world (`src/world/gpu/shaders.odin`); `editor --check` compiles all of them.
- **Collisions** (`collision.odin`): rectangle and circle colliders, centered on their entity.
- **Profiler** (`profiler.odin`): CPU zones as a call tree, GPU time per look from timestamp queries, shader compile times, memory. F3 toggles its overlay, which shows the zones as a tree (its own drawing timed apart, as `profiler overlay`, not in `render`); `ZSE_PROFILE_SECONDS` runs a benchmark and writes a JSON report, which `src/tools/benchmark.py` collects and summarizes.
- **GPU:** of the GPUs that can draw into the window, the kind the game prefers (`InitOptions.gpu`: a dedicated GPU first, or an integrated one for light games); on Windows, the one Windows prefers for the program, unless the game sets `gpu_over_os`. `ZSE_GPU` picks one by name or kind.
- **Monitors:** `fill_monitor` makes the window borderless over a chosen monitor, also on Wayland, where the window's position is unknown.
- **Platforms:** Linux, where everything is tested; the code also type-checks for Windows (it needs the Vulkan SDK's `shaderc_shared`, and the world's programs Slang's `slang`), untested there. Memory and CPU readings for the profiler are per platform (`profiler_posix.odin`, `profiler_windows.odin`).

## Where each step lives

| Step | Code | What to look for |
|---|---|---|
| Building looks | `vfx/node.odin`, `vfx/script.odin` | One constructor per node; look scripts map onto them through `BUILTINS` |
| Key and slots | `vfx/codegen.odin` | `walk` hashes the tree and assigns slots; `emit_local` writes the straight-line `main`, `emit_shape` each 3D shape's function, `emit_look` the looks of `at` and `surface` |
| Shader cache | `material.odin` | `try_make_material`, `load_look_shader`, `call_program` |
| Reusing programs | `shader_manifest.odin`, `vk_shaderc.odin`, `vk_draw.odin` | Startup compiles from the manifest; SPIR-V and the pipeline cache on disk |
| Batching | `batching.odin`, `entity.odin` | Groups by shader, blend and camera with a 32 × 32 overlap grid; special layers in `render_entities` |
| 3D cameras | `camera3d.odin`, `vfx/node.odin` | `set_camera`, `set_layer_camera`, `camera_uniforms`, `set_bounds`, `place_3d_entities`, `set_instances_3d`, `place_3d_records`; the `vfx.camera_*` nodes, `vfx.previous_screen` |
| Last frame's images | `entity.odin`, `vk_draw.odin`, `vfx/node.odin` | `set_layer_history`, `render_layer_images`, `layer_texture`; `vfx.layer_history`, `vfx.frame_number`, `vfx.scene_record4` |
| 3D scene | `scene3d.odin`, `vk_draw.odin`, `vfx/codegen.odin`, `vfx/glsl/scene.glsl` | `set_scene_3d`, `free_rings`, `scene_block`; `emit_scene`; `vfx.scene_shape`, `vfx.shape_shadows` |
| Lights | `lights.odin`, `vk_draw.odin`, `vfx/node.odin` | `add_light`, `light_uniforms`, `set_lights_3d`, `frame_block`; `vfx.lit_scene`, `vfx.lights_3d` |
| Drawing | `material.odin`, `gpu.odin`, `vk_draw.odin` | `add_instance` builds records and calls; `submit_draws`, `draw_instances` (`vk_draw_instances`) |
| Code beside the engine | `vulkan.odin`, `engine.odin`, `vk_slang.odin` | `DeviceHooks`, `vulkan_frame`, `set_layer_picture`, `layer_picture`, `gpu_pass`; `begin_frame`, `end_frame`, `close_context`; `slang_open`, `slang_compile`, `slang_close` |
| Renderer | `gfx.odin`, `window.odin`, `draw2d.odin`, `vk_device.odin` | The `gfx_*` procedures and what they call; frames, images and presenting |
| GLSL library | `vfx/glsl/`, `vfx/glsl_vk.odin` | `header.glsl` (`u_p`), `vertex.glsl`, `vertex_instanced.glsl`, `prelude.glsl`, `shape.glsl`; their Vulkan forms (`*_vk.glsl`, `vulkan_sources`) |

## Keeping this document current

Update this file and its diagrams in the same commit as any change to what they describe: a new step in the frame, a change to how looks are cached or compiled, a new kind of record or uniform, renamed procedures or files. The diagrams are hand-written SVG; edit them as text, keep their light and dark color rules in step, and check them by opening the file or rendering it (`rsvg-convert`).
