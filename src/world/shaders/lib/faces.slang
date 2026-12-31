// 2026-12-20 (the user: "Port the textures"): the face surfaces of the shared library
// (../shared/surface: end_grain, knob, planks, bars, glass, stones, limewash, shingles, setts) on the
// shape a pixel shows, as the Shapeshifter Module's preview draws them (shapeshifter/preview/
// make_preview.py): in the prototype's own frame (a house's: its 18 copies alike, the stones'
// unwrap in its axes), the face's frame from the shape's centre, axes and half sizes. The blocks:
// src/world/scene/faces.odin. through: what the glass lets through (0 elsewhere: scene_glass.slang).
// The dispatch itself is shared with the engine's looks (2026-12-31, step 5 of "Merging NME"):
// ../shared/surface/faces.glsl, reading the materials buffer here. Included by scene_faces after
// the materials, surface.glsl and setts.glsl.
#include "../../../shared/surface/end_grain.glsl"
#include "../../../shared/surface/knob.glsl"
#include "../../../shared/surface/planks.glsl"
#include "../../../shared/surface/bars.glsl"
#include "../../../shared/surface/glass.glsl"
#include "../../../shared/surface/stones.glsl"
#include "../../../shared/surface/limewash.glsl"
#include "../../../shared/surface/shingles.glsl"

#define SURFACE_BLOCK(i) materials[i]
#include "../../../shared/surface/faces.glsl"
