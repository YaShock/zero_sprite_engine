package shape

// Scene shapes shared by ZSE (Zero Sprite Engine) and NME (No Mesh Engine), and by the
// generators in ../gen that make them (since 2026-12-11; before, this was ZSE's
// engine.Field_Shape, which is now an alias of Shape).
//
// Frames: y up, metres.

Kind :: enum i32 {
	Box,
	Sphere,
	Capsule,
	Convex, // planes around the centre (turned by turn)
}

Shape :: struct {
	kind:       Kind,
	material:   int, // the game's own number, handed back by the queries
	core:       int, // the material of its inner faces: a breakable box's broken ones, a convex shape's `inner` planes
	center:     [3]f32, // capsule: one end
	size:       [3]f32, // box: half sizes; sphere: x radius; capsule: the other end
	round:      f32, // box: edge rounding; capsule: radius; convex: under 0.5, a field stone's number (gen/boulders.odin)
	turn:       matrix[3, 3]f32, // the shape's axes in the world (columns); zero means none
	fracture:   int, // ZSE's field_fracture: 1 + its number in field.fractures (0: whole)
	// Convex: the planes in the shape's own axes, a point q inside where dot(xyz, q) <= w
	// (the caller keeps them); size the half sizes of a box round it all in its own axes (since
	// 2026-12-10, for long beams: it had been a ball's radius in size.x)
	planes:     [][4]f32,
	inner:      []bool, // Convex: per plane, whether it is an inner face (core material); nil: none
	// left out of ZSE's shape map (field_screen): the game draws it some other way (debris
	// pieces frozen into the field, which the game keeps drawing as moving shapes)
	unseen:     bool,
	// only in ZSE's baked volume's distance (red: field_fast, occlusion, GI) and the CPU's
	// queries, not in the GLSL shapes' lists nor the soft shadows' march (the volume's alpha):
	// for many small shapes (rubble), whose exact distances near the surface would cost each
	// shadow step dearly; the game casts their shadows itself
	baked_only: bool,
	// Simpler versions for the traced passes (2026-12-12; gen.house_generate marks them, ZSE
	// ignores both). fine: seen by the camera only, no ray meets it (small pieces: handles, hinges,
	// log ends; their shadows and bounced light change nothing seen). relief: shallow relief on a
	// bigger surface (beams in a wall, frames): it casts the sun's shadow (thin lines that are part
	// of the look) but the GI's and AO's rays pass it (the light it bounces is its wall's).
	fine:       bool,
	relief:     bool,
	// 2026-12-24, NME only: a capsule the camera sees as a body instead, bones melted together, three
	// [4]f32 each (gen/goblin.odin; nme/shaders/lib/figure.slang); all else meets the capsule
	bones:      [][4]f32,
	// 2026-12-24, NME only: a flat strip of a bent cloth (gen/banner.odin): how far its front's normal turns, as a
	// tangent: bend.x + bend.y × its prototype's x, so it meets its neighbours' without a crease
	bend:       [2]f32,
	// 2026-12-31, NME only: 1 + its number among the scene's shapes that are vfx looks (0: none), sphere traced inside
	// its box by the GPU (the box: size and turn) and the box itself to the CPU; its look units a metre and its
	// slots (src/engine/world/scene/looks.odin), and where those are in the GPU's planes (set by scene.upload)
	look:       int,
	look_scale: f32,
	look_slots: [][4]f32,
	look_first: u32,
}

// An integer hash (pcg), so other programs (Python, GDScript) can repeat the same random choices.
pcg :: proc(x: u32) -> u32 {
	x := x * 747796405 + 2891336453
	w := ((x >> ((x >> 28) + 4)) ~ x) * 277803737
	return (w >> 22) ~ w
}
