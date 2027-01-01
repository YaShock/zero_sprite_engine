// The scene's shapes that are vfx looks (lib/scene.slang includes "shapes.slang"): this stand-in, found
// through this folder (gpu's shader_job), for a scene that has none, so the shaders are as they were. A
// scene with some has its own file in a folder of the cache (gpu.set_shapes_folder, scene.shapes_source,
// vfx.world_source): it defines VFX_SHAPES and float look_shape_dist(int index, uint base, vec3 q).
