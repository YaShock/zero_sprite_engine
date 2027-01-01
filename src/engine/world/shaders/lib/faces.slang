// 2026-12-20 (the user: "Port the textures"): the face surfaces of the shared library
// (src/engine/surface: end_grain, knob, planks, bars, glass, stones, limewash, shingles, setts) on the
// shape a pixel shows, as the Shapeshifter Module's preview draws them (shapeshifter/preview/
// make_preview.py): in the prototype's own frame (a house's: its 18 copies alike, the stones'
// unwrap in its axes), the face's frame from the shape's centre, axes and half sizes. The blocks:
// src/engine/world/scene/faces.odin. through: what the glass lets through (0 elsewhere: scene_glass.slang).
// The dispatch itself is shared with the engine's looks (2026-12-31, step 5 of "Merging NME"):
// src/engine/surface/faces.glsl, reading the materials buffer here. Included by scene_faces after
// the materials, surface.glsl and setts.glsl.
#include "../../../surface/end_grain.glsl"
#include "../../../surface/knob.glsl"
#include "../../../surface/planks.glsl"
#include "../../../surface/bars.glsl"
#include "../../../surface/glass.glsl"
#include "../../../surface/stones.glsl"
#include "../../../surface/limewash.glsl"
#include "../../../surface/shingles.glsl"

#define SURFACE_BLOCK(i) materials[i]
#include "../../../surface/faces.glsl"
