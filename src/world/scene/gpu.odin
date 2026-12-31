// The scene in GPU buffers (layouts mirrored in shaders/scene.slang; std430, 16-byte rows).
package scene

import shade "../../shared/shade"
import sh "../../shared/shape"
import surface "../../shared/surface"
import eng "../gpu"
import "core:fmt"
import "core:math/linalg"

Gpu_Shape :: struct #packed {
	center:      [3]f32, // capsule: one end
	kind:        u32,
	size:        [3]f32, // box/convex: half sizes of its box; sphere: x radius; capsule: other end
	material:    u32,
	t0:          [3]f32, // turn columns (identity when none)
	round:       f32,
	t1:          [3]f32,
	plane_first: u32,
	t2:          [3]f32,
	plane_count: u32,
	lo:          [3]f32, // bounds in the prototype's frame
	core:        u32, // (a cloth's strip: its Shape.bend as halves, over 0xffff)
	hi:          [3]f32,
	pad:         u32, // the shape's number in its prototype
}
#assert(size_of(Gpu_Shape) == 112)

Gpu_Instance :: struct #packed {
	at:           [3]f32,
	first_shape:  u32,
	c0:           [3]f32, // world from prototype, columns
	shape_count:  u32,
	c1:           [3]f32,
	proto:        u32,
	c2:           [3]f32,
	flags:        u32, // INSTANCE_EXACT: no grid; its shapes are met exactly
	lo:           [3]f32, // world bounds
	box_material: u32, // INSTANCE_BOX: its shape's material; what hangs: its hinge's height and bend as halves (scene_faces)
	hi:           [3]f32,
	box_shape:    u32, // INSTANCE_BOX: its shape's number in the prototype
}
#assert(size_of(Gpu_Instance) == 96)

INSTANCE_EXACT :: 1 // shaders/lib/scene.slang
INSTANCE_BOX :: 2 // and its one shape is an upright, unrounded box: its world bounds (no shape read)
INSTANCE_LIGHTS_PASS :: 4 // 2026-12-20: the point lights' shadow rays pass it (a prop's lights_pass: a fire's own wood)

Gpu_Scene :: struct {
	shapes:                          eng.Buffer,
	planes:                          eng.Buffer, // [4]f32 each, in their shape's axes; w = offset (inside: dot <= w)
	instances:                       eng.Buffer, // the objects' table: room for MAX_INSTANCES, then the tree over them (objects.odin)
	tree:                            Object_Tree,
	materials:                       eng.Buffer, // 2 [4]f32 each: linear albedo, roughness; metallic, f0 (lib/light.slang), then their surfaces' blocks
	material_blocks:                 int, // room in it
	instances_cpu:                   []Gpu_Instance, // as uploaded
	first:                           []u32, // each prototype's first shape in shapes
	n_shapes, n_planes, n_instances: int,
	world_planes:                    int, // E2: the first of the world's shapes' planes blocks (WORLD_PLANES a shape slot) for convex shapes added while running
}

// E1: the world prototype (0, exact) keeps room for shapes added while running (world.box), so the
// houses' shapes after it keep their numbers; materials named while running get their room too
WORLD_ROOM :: 4096
MAX_MATERIALS :: 4096 // (2026-12-27; 256 before: a pixel's number for it had 8 bits: seen_pack)
MATERIAL_BLOCKS :: 1 << 15 // the most: the materials' two each and their surfaces' blocks (a material's first has 15 bits)
MATERIAL_ROOM :: 512 // blocks more than the scene comes with, for those named while running
GLASS_CORE :: 0xffffffff // E6 step 4: a pane (a box; its core is unused): the sun's and the bounce's rays pass it, tinted (lib/march.slang)
WORLD_PLANES :: 32 // E2: planes a convex shape added while running may have (a Voronoi cell has 10-20)

upload :: proc(g: ^eng.Gpu, s: ^Scene) -> (out: Gpu_Scene) {
	shapes: [dynamic]Gpu_Shape
	planes: [dynamic][4]f32
	first := make([]u32, len(s.protos))
	out.first = first
	defer delete(shapes)
	defer delete(planes)
	for p, pi in s.protos {
		first[pi] = u32(len(shapes))
		for shape, k in p.shapes {
			append(&shapes, shape_pack(shape, u32(len(planes)), u32(k)))
			if shape.kind == .Box && shape.material < len(s.material_names) && glass_material(s, s.material_names[shape.material]) do shapes[len(shapes) - 1].core = GLASS_CORE
			if len(shape.bones) == 0 do append(&planes, ..shape.planes)
			if shape.look > 0 do s.protos[pi].shapes[k].look_first = u32(len(planes)) // (the shape maps' rows name it)
			append(&planes, ..shape.look_slots)
			for i := 0; i < len(shape.bones); i += 3 do bone_pack(&planes, shape.bones[i], shape.bones[i + 1], shape.bones[i + 2])
		}
		if pi == 0 && p.exact {
			assert(
				len(p.shapes) <= WORLD_ROOM,
				"the scene file has more boxes and props than WORLD_ROOM",
			)
			resize(&shapes, WORLD_ROOM)
		}
	}
	for p, pi in s.protos do assert(!p.exact || pi == 0, "only the world is exact")

	out.instances_cpu = instances_pack(s, first, context.allocator)
	materials := materials_pack(s)
	if len(planes) == 0 do append(&planes, [4]f32{})
	out.world_planes = len(planes)
	if len(s.protos) > 0 && s.protos[0].exact do resize(&planes, len(planes) + WORLD_ROOM * WORLD_PLANES)
	out.n_shapes, out.n_planes, out.n_instances = len(shapes), len(planes), len(out.instances_cpu)
	out.shapes = device_buffer(g, slice_bytes(shapes[:]))
	out.planes = device_buffer(g, slice_bytes(planes[:]))
	out.instances = eng.buffer_create(
		g,
		OBJECTS_SIZE,
		{.STORAGE_BUFFER, .UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	if n := len(s.instances); n > MAX_INSTANCES do fmt.panicf("%d objects, room for %d", n, MAX_INSTANCES)
	object_tree_build(&out.tree, s)
	if len(out.instances_cpu) > 0 {
		table := make(
			[]byte,
			NODES_AT + len(out.tree.nodes) * size_of(Gpu_Node),
			context.temp_allocator,
		)
		copy(table, slice_bytes(out.instances_cpu))
		copy(table[NODES_AT:], slice_bytes(out.tree.nodes[:]))
		eng.buffer_upload(g, &out.instances, table)
	}
	out.material_blocks = min(len(materials) + MATERIAL_ROOM, MATERIAL_BLOCKS)
	out.materials = eng.buffer_create(
		g,
		out.material_blocks * 16,
		{.STORAGE_BUFFER, .UNIFORM_TEXEL_BUFFER, .TRANSFER_DST},
	)
	eng.buffer_upload(g, &out.materials, slice_bytes(materials))
	return
}

// A shape as the shaders read it (lib/scene.slang's Shape); its planes at plane_first; pad its
// number in its prototype
shape_pack :: proc(shape: sh.Shape, plane_first: u32, number: u32) -> Gpu_Shape {
	t := shape.turn if shape.turn != {} else linalg.MATRIX3F32_IDENTITY
	lo, hi := shape_bounds(shape)
	return {
		center      = shape.center,
		kind        = 5 if shape.look > 0 else u32(shape.kind) if len(shape.bones) == 0 else 4, // (lib/figure.slang; 5: a look, lib/scene.slang)
		size        = shape.size,
		material    = u32(shape.material),
		t0          = {t[0, 0], t[1, 0], t[2, 0]},
		t1          = {t[0, 1], t[1, 1], t[2, 1]},
		t2          = {t[0, 2], t[1, 2], t[2, 2]},
		round       = shape.look_scale if shape.look > 0 else shape.round, // (a look's: its look units a metre)
		plane_first = plane_first, // (a look's: its slots)
		plane_count = u32(shape.look - 1) if shape.look > 0 else u32(len(shape.bones) / 3 * 2 if len(shape.bones) > 0 else len(shape.planes)), // (a look's: its number)
		lo          = lo,
		hi          = hi,
		core        = bones_melt(shape.bones) if len(shape.bones) > 0 else transmute(u32)[2]f16{f16(shape.bend.x), f16(shape.bend.y)} if shape.bend.y != 0 else u32(shape.core),
		pad         = number,
	}
}

// The instances as the shaders read them (lib/scene.slang's Instance), in the scene's order
instances_pack :: proc(
	s: ^Scene,
	first: []u32,
	allocator := context.temp_allocator,
) -> []Gpu_Instance {
	out := make([]Gpu_Instance, len(s.instances), allocator)
	for inst, i in s.instances do out[i] = instance_pack(s, first, inst)
	return out
}

instance_pack :: proc(s: ^Scene, first: []u32, inst: Instance) -> Gpu_Instance {
	t := inst.turn
	return {
		at = inst.at,
		first_shape = first[inst.proto] + u32(inst.first),
		shape_count = u32(inst.count),
		flags = instance_flags(s, inst),
		c0 = {t[0, 0], t[1, 0], t[2, 0]},
		c1 = {t[0, 1], t[1, 1], t[2, 1]},
		c2 = {t[0, 2], t[1, 2], t[2, 2]},
		proto = u32(inst.proto),
		lo = inst.lo,
		hi = inst.hi,
		box_material = transmute(u32)[2]f16{f16(inst.hinge.y), f16(inst.bend)} if inst.hangs > 0 else u32(s.protos[inst.proto].shapes[inst.first].material) if inst.count > 0 else 0,
		box_shape = u32(inst.first),
	}
}

// The scene's materials as the shaders read them, 2 [4]f32 each (temp allocator)
materials_pack :: proc(s: ^Scene) -> [][4]f32 {
	// 2026-12-20: after them their surfaces' blocks (faces.odin), a material's first block's number in its e1's bits 16..30
	extra := 0
	for name in s.material_names do if sd, ok := s.surfaces[name]; ok do extra += len(sd.blocks)
	// and last the far objects' (world/pictures.odin): a surface of a kind of its own, its colour given per pixel (scene_resolve's `faces`)
	last := max(len(s.material_names), 1)
	extra += 1
	materials := make([][4]f32, 2 * (last + 1) + extra, context.temp_allocator)
	next := 2 * (last + 1)
	materials[2 * last] = {0.5, 0.5, 0.5, 0.8}
	materials[2 * last + 1] = {0, 0.04, 0, transmute(f32)(u32(next) << 16)}
	materials[next] = {23, 0, 0, 0}
	next += 1
	extra -= 1
	assert(
		last < MAX_MATERIALS && next + extra <= MATERIAL_BLOCKS,
		"more materials and surfaces than MATERIAL_BLOCKS",
	)
	for name, i in s.material_names {
		m, ok := s.file.materials[name]
		if !ok {
			materials[2 * i] = {0.6, 0, 0.6, 1} // magenta: missing
			continue
		}
		a := shade.linear(m.albedo) // as ZSE's courtyard packs them
		sd, surfaced := s.surfaces[name]
		if surfaced do a = sd.mean // seen flat (GI's rays): the surface's mean
		materials[2 * i] = {a.x, a.y, a.z, m.roughness}
		e := shade.linear(m.emission) * m.emission_strength // E3: as halves (lib/light.slang's material_emission)
		e0 := u32(transmute(u16)f16(e.x)) | u32(transmute(u16)f16(e.y)) << 16
		e1 := u32(transmute(u16)f16(e.z))
		if (m.emission_strength > 0 || m.light_strength > 0) && !m.emission_unlit do e1 |= 0x80000000 // its objects have lights (gi_rays leaves their glow to them)
		ior := m.ior if m.ior > 0 else 1.5 // E3f: f0 from the refractive index (lib/pbr.glsl)
		f0 := ((ior - 1) / (ior + 1)) * ((ior - 1) / (ior + 1))
		if surfaced {
			e1 |= u32(next) << 16
			copy(materials[next:], sd.blocks)
			next += len(sd.blocks)
		}
		materials[2 * i + 1] = {
			m.metallic,
			0 if m.no_specular else f0,
			transmute(f32)e0,
			transmute(f32)e1,
		}
	}
	return materials
}

// What a pixel shows: its y and z (lib/scene.slang's seen_pack)
seen_pack :: proc(instance, material, shape: u32) -> [2]u32 {return {
		instance | material >> 8 << 16,
		material & 0xff | shape << 8,
	}}
#assert(MAX_INSTANCES <= 1 << 16)

destroy :: proc(g: ^eng.Gpu, gs: ^Gpu_Scene) {
	eng.buffer_destroy(g, &gs.shapes)
	eng.buffer_destroy(g, &gs.planes)
	eng.buffer_destroy(g, &gs.instances)
	object_tree_destroy(&gs.tree)
	eng.buffer_destroy(g, &gs.materials)
	delete(gs.instances_cpu)
	delete(gs.first)
}

@(private)
instance_flags :: proc(s: ^Scene, inst: Instance) -> (f: u32) {
	p := s.protos[inst.proto]
	if !p.exact do return 0
	f = INSTANCE_EXACT
	if inst.proto == 0 && inst.count == 1 && inst.first < len(s.lights_pass) && s.lights_pass[inst.first] do f |= INSTANCE_LIGHTS_PASS
	if inst.count != 1 || inst.turn != linalg.MATRIX3F32_IDENTITY do return
	shape := p.shapes[inst.first]
	if shape.kind == .Box && shape.round == 0 && shape.look == 0 && (shape.turn == {} || shape.turn == linalg.MATRIX3F32_IDENTITY) do f |= INSTANCE_BOX
	return
}

@(private)
device_buffer :: proc(g: ^eng.Gpu, data: []byte) -> eng.Buffer {
	b := eng.buffer_create(g, len(data), {.STORAGE_BUFFER, .UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	eng.buffer_upload(g, &b, data)
	return b
}

@(private)
slice_bytes :: proc(s: []$T) -> []byte {
	return ([^]byte)(raw_data(s))[:len(s) * size_of(T)]
}

_ :: sh

// A surfaced material's base (linear): the surface's own albedo if it gives one, else the material's
surface_base :: proc(m: Material, p: surface.Setts_Params) -> [3]f32 {
	return shade.linear(p.albedo if p.albedo != {} else m.albedo)
}

// The ground's surface for scene_shade (Ground_Surface there): its parameters, its base albedo
// (linear) in base.xyz and base.w = 1; all 0 when the ground's material has none
Ground_Surface :: struct {
	setts: surface.Setts,
	base:  [4]f32,
	paved: [4]f32, // on a land: its middle (x, z), half its side (m), its material
}

ground_surface :: proc(s: ^Scene) -> (g: Ground_Surface) {
	paved := s.file.ground.paved
	name := paved.material if has_land(s) else s.file.ground.material
	g.paved = {paved.at.x, paved.at.y, paved.half, 0}
	for n, i in s.material_names do if n == paved.material do g.paved.w = f32(i)
	sd, ok := s.surfaces[name]
	if !ok || sd.blocks[0].x != surface.SETTS_KIND do return
	g.setts = (cast(^surface.Setts)raw_data(sd.blocks[2:]))^
	g.base = {sd.blocks[1].x, sd.blocks[1].y, sd.blocks[1].z, 1}
	return
}

// The furthest any of a body's bones melts (a half): what a ray may pass each of them by and still see it
@(private = "file")
bones_melt :: proc(bones: [][4]f32) -> u32 {
	most: f32
	for i := 2; i < len(bones); i += 3 do most = max(most, bones[i].w)
	return u32(transmute(u16)f16(most))
}

// A body's bone (Shape.bones) in two rows instead of three (lib/figure.slang's bone_read): the radii as halves in the
// first's w, the melt and the press (its square; along one axis) in the second's
@(private = "file")
bone_pack :: proc(out: ^[dynamic][4]f32, a, b, c: [4]f32) {
	axis: u32
	for k in 1 ..< 3 do if c[k] != 0 do axis = u32(k)
	assert(c[(axis + 1) % 3] == 0 && c[(axis + 2) % 3] == 0, "a bone is pressed along one axis")
	half :: proc(x: f32) -> u32 {return u32(transmute(u16)f16(x))}
	radii := half(a.w) << 16 | half(b.w)
	melt := half(c.w) << 16 | half(c[axis] * c[axis]) | (axis & 1) << 31 | (axis >> 1) << 15
	append(
		out,
		[4]f32{a.x, a.y, a.z, transmute(f32)radii},
		[4]f32{b.x, b.y, b.z, transmute(f32)melt},
	)
}
