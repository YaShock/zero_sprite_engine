// 2026-12-20 (the user: "Port the textures"): the face surfaces of the shared library
// (../shared/surface: end_grain, knob, planks, bars, glass, stones, limewash, shingles) on the
// shape a pixel shows, as the Shapeshifter Module's preview draws them (shapeshifter/preview/
// make_preview.py): in the prototype's own frame (a house's: its 18 copies alike, the stones'
// unwrap in its axes), the face's frame from the shape's centre, axes and half sizes. The blocks:
// src/scene/faces.odin. through: what the glass lets through (0 elsewhere: scene_glass.slang).
// Included by scene_shade after the materials, surface.glsl and setts.glsl; reads face_shapes
// (the scene's Shape records) and top (the instances).
#include "../../../shared/surface/end_grain.glsl"
#include "../../../shared/surface/knob.glsl"
#include "../../../shared/surface/planks.glsl"
#include "../../../shared/surface/bars.glsl"
#include "../../../shared/surface/glass.glsl"
#include "../../../shared/surface/stones.glsl"
#include "../../../shared/surface/limewash.glsl"
#include "../../../shared/surface/shingles.glsl"

uint face_blocks(int kind) {
    if (kind == 11) return 6u; // end grain
    if (kind == 12) return 4u; // knob
    if (kind == 13) return 4u; // planks
    if (kind == 14) return 2u; // bars
    if (kind == 15) return 5u; // glass
    if (kind == 16) return 7u; // stones
    return 4u;                 // limewash, shingles
}

Planks face_planks(uint k) { Planks g; g.board = materials[k]; g.tone = materials[k + 1]; g.rough = materials[k + 2]; g.frame = materials[k + 3]; return g; }
Glass face_glass(uint k) { Glass g; g.tint = materials[k]; g.quarry = materials[k + 1]; g.relief = materials[k + 2]; g.look = materials[k + 3]; g.lead = materials[k + 4]; return g; }

Setts face_setts(uint k) {
    Setts g; g.size = materials[k]; g.joint = materials[k + 1]; g.shape = materials[k + 2]; g.colour = materials[k + 3]; g.rough = materials[k + 4];
    g.detail = materials[k + 5]; g.wobble = materials[k + 6]; g.rows = materials[k + 7]; g.pits = materials[k + 8]; g.gravel = materials[k + 9];
    g.dirt = materials[k + 10]; g.pebble = materials[k + 11]; g.dirt_colour = materials[k + 12]; g.far = materials[k + 13];
    return g;
}

// The surface at p (prototype frame) on the face with normal n of the shape (centre c, axes turn,
// half sizes size); base its material's colour (linear); sun and view towards them (prototype
// frame); fp the pixel's footprint (m); seed the shape's own. Gives the face's frame (right, up: the slope's axes) and
// how much the relief shades the sun (stones, shingles)
Surface face_surface(uint so, float3 base, float3 p, float3 n, float3 c, float3x3 turn, float3 size, float3 sun, float3 view, float fp, uint seed,
                     out float3 right, out float3 up, out float sun_shade, out float3 through) {
    float4 h = materials[so];
    int kind = int(h.x + 0.5), uk = int(h.y + 0.5);
    float3 und = materials[so + 1].rgb;
    uint k = so + 2u, ku = k + face_blocks(kind);
    float2 q, hs;
    surf_face_frame(p, n, c, turn, size, q, hs, right, up);
    sun_shade = 1.0;
    through = 0.0;
    Surface s; s.albedo = base; s.roughness = 0.8; s.slope = float2(0.0, 0.0);
    if (kind == 11) {
        EndGrain g; g.rings = materials[k]; g.pith = materials[k + 1]; g.wobble = materials[k + 2]; g.checks = materials[k + 3]; g.edge = materials[k + 4]; g.rough = materials[k + 5];
        s = end_grain_surface(g, base, q, hs, seed, fp);
    } else if (kind == 12) {
        Knob g; g.place = materials[k]; g.knob = materials[k + 1]; g.plate = materials[k + 2]; g.shape = materials[k + 3];
        Surface u; u.albedo = und; u.roughness = 0.8; u.slope = float2(0.0, 0.0);
        if (uk == 13) u = planks_surface(face_planks(ku), und, p, n, c, turn, size, right, up, seed, fp);
        s = knob_surface(g, q, hs, u, h.z, fp);
    } else if (kind == 13) {
        s = planks_surface(face_planks(k), base, p, n, c, turn, size, right, up, seed, fp);
    } else if (kind == 14) {
        Bars g; g.grid = materials[k]; g.look = materials[k + 1];
        Surface u; u.albedo = base; u.roughness = 0.1; u.slope = float2(0.0, 0.0);
        if (uk == 15) { float solid; u = glass_surface(face_glass(ku), q, hs, seed, fp, through, solid); through *= 1.0 - bars_cover(g, q, hs, fp); }
        s = bars_surface(g, q, hs, u, und, fp);
    } else if (kind == 15) {
        float solid;
        s = glass_surface(face_glass(k), q, hs, seed, fp, through, solid);
    } else if (kind == 16) {
        Stones g; g.course = materials[k]; g.joint = materials[k + 1]; g.relief = materials[k + 2]; g.tone = materials[k + 3]; g.mortar = materials[k + 4]; g.rough = materials[k + 5]; g.unwrap = materials[k + 6];
        float3 sf = float3(dot(sun, right), dot(sun, up), dot(sun, n));
        float ss;
        s = stones_surface(g, base, float2(stones_x(g, p, n), dot(p, up)), sf, fp, ss);
        sun_shade = ss;
    } else if (kind == 17) {
        Limewash g; g.mottle = materials[k]; g.brush = materials[k + 1]; g.thin = materials[k + 2]; g.relief = materials[k + 3];
        s = limewash_surface(g, base, float2(dot(p, right), dot(p, up)), fp);
    } else if (kind == 18) {
        Shingles g; g.rows = materials[k]; g.relief = materials[k + 1]; g.tone = materials[k + 2]; g.rough = materials[k + 3];
        float3 vf = float3(dot(view, right), dot(view, up), dot(view, n)), sf = float3(dot(sun, right), dot(sun, up), dot(sun, n));
        float ss;
        s = shingles_surface(g, base, q, n.y, vf, sf, seed, fp, ss);
        sun_shade = ss;
    } else if (kind == 19) { // E6: the paving's setts on any face
        s = setts_surface(face_setts(k), float2(dot(p, right), dot(p, up)), fp, und);
    }
    return s;
}
