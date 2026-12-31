package vfx

import "core:fmt"
import "core:hash"
import "core:strconv"
import "core:strings"

ParamSlot :: struct {
	name:    string,
	offset:  int,
	type:    Type,
	count:   int, // param_array / data_array: number of values; 0 for a single value
	texture: bool, // data_array: `offset` is into the material's data texture, not the uniforms
}

// Result of compiling a look. Two trees with the same structure (and parameter names)
// produce identical sources; layout() tells that without generating the source.
Program :: struct {
	source:    string,
	defaults:  []f32, // initial value of every parameter slot, padded to a multiple of 4
	params:    []ParamSlot, // named slots, settable at runtime
	animated:  bool, // reads time(), age() or the scene lights, so it changes from frame to frame
	data_size: int, // floats in the data texture that the look's data_arrays need; 0 = none
	instances: [2]int, // instanced looks: first value and values per record of the instance records in the data texture; {0, 0} = not instanced
	layer:     int, // the buffer layer the look samples (vfx.layer_sample); -1 = none
	layer2:    int, // a second one it samples (u_layer2); -1 = none
	depth:     DepthUse, // how a depth layer's depth sees it (vfx.depth)
}

DepthUse :: enum u8 {
	None, // tested at z = 0 on a depth layer (always passes), never written
	Test, // tested at its depth, not written (vfx.depth with write = false)
	Write, // tested at its depth and written
}

// The line a look tested at its depth but not writing it has in its source, for the renderer
DEPTH_TEST_ONLY_MARKER :: "// depth: tested, not written\n"

@(private)
Gen :: struct {
	w:         ^Walker, // the tree's slots, assigned before anything is emitted (see walk)
	funcs:     strings.Builder,
	ids:       map[^Node]int, // nodes emitted as functions
	animated:  bool,
	layer:     int, // see Program
	layer2:    int, // see Program
	depth:     DepthUse, // writes gl_FragDepth (vfx.depth), and whether its depth is written
	shapes:    map[^Node]^ShapeFunction, // the shapes evaluated by march, shape_normal, shape_at
	varies:    map[^Node]bool, // whether a node depends on point3() (see varies_with_point)
	in_shape:  bool, // emitting a shape's function: point3() is its parameter q
	scenes:    map[^Node]^ShapeFunction, // the objects of scene shapes: object_<id>, scene_<id>
	in_object: bool, // emitting a scene object's function: its record starts at `o`
	surface:   bool, // has a surface node: LOOK_PX scales with px_scale (see compile)
	looks:     map[^Node]int, // looks evaluated elsewhere by at and surface: look_<id>(vec2 p)
	library:   bool, // calls the shared library's surfaces (library_surface): LIBRARY_GLSL goes in
}

// The GLSL type of a node's value: a library surface's call holds all its parts
@(private)
glsl_type :: proc(n: ^Node) -> string {
	return "LibrarySurface" if n.op == .LibraryCall else GLSL_TYPE[n.type]
}

// A shape's GLSL function `float shape_<id>(vec3 q, ...)`, and its march and normal (see
// glsl/shape.glsl) once something needs them. The parts of the shape that don't depend on the
// point are computed by the caller, once per pixel, and passed in (`hoisted`, in order).
@(private)
ShapeFunction :: struct {
	id:      int,
	hoisted: [dynamic]^Node,
	params:  string, // `, float a0, vec4 a1...`, the hoisted values' parameters
	written: bit_set[ShapePart], // the parts of glsl/shape.glsl written for it so far
}

// The parts of glsl/shape.glsl, each written for a shape once something uses it
@(private)
ShapePart :: enum {
	March,
	Normal,
	Shadow,
	Shadows,
	Occlusion,
}

// Inputs of an instanced look, from vertex_instanced.glsl
@(private)
INSTANCED_HEADER :: `flat in int v_instance; // this pixel's instance
in vec2 v_local;  // position from the instance's center (coord())
in vec2 v_center; // the instance's center in the entity's frame
uniform ivec2 u_instances; // first value and values per record of the instance records in u_data
int instance_base() {
	return u_instances.x + v_instance * u_instances.y;
}
`

// The prelude function behind each GlowFalloff
@(private)
FALLOFF_FUNCTION := [GlowFalloff]string {
	.Soft      = "glow_falloff",
	.Dot       = "dot_falloff",
	.Quadratic = "quadratic_falloff",
}

@(private)
GLSL_TYPE := [Type]string {
	.Float = "float",
	.Vec2  = "vec2",
	.Vec4  = "vec4",
}

@(private)
TYPE_WIDTH := [Type]int {
	.Float = 1,
	.Vec2  = 2,
	.Vec4  = 4,
}

// Compiles a look into a fragment shader. Everything is allocated with `allocator`.
// `bake_constants` writes constants into the source as literals instead of uniform slots: the
// driver can fold them (and unroll loops of a fixed length), at the price of looks that
// differ only in a constant no longer sharing one shader.
compile :: proc(root: Expr, allocator := context.allocator, bake_constants := false) -> Program {
	context.allocator = context.temp_allocator
	r := to_node(root)
	w := walk_tree(r, bake_constants)
	g := Gen {
		w      = &w,
		layer  = -1,
		layer2 = -1,
	}
	strings.builder_init(&g.funcs)
	locals: Locals
	strings.builder_init(&locals.sb)
	value := emit_local(&g, &locals, r)

	sb := strings.builder_make()
	strings.write_string(&sb, FRAGMENT_HEADER)
	instanced := w.instances[1] > 0
	if instanced {
		strings.write_string(&sb, INSTANCED_MARKER)
		strings.write_string(&sb, INSTANCED_HEADER)
	}
	for s in w.named {
		fmt.sbprintf(&sb, "// param %s @ %d\n", s.name, s.offset)
	}
	if g.layer >= 0 {
		// Looks that differ only in the layer they read must not share a program
		fmt.sbprintf(&sb, "// samples layer %d\n", g.layer)
	}
	if g.layer2 >= 0 {
		fmt.sbprintf(&sb, "uniform sampler2D u_layer2; // samples layer %d too\n", g.layer2)
	}
	if g.depth == .Test {
		strings.write_string(&sb, DEPTH_TEST_ONLY_MARKER)
	}
	if g.surface {
		// The pixel size the prelude's anti-aliasing uses, changed while a surface's look is
		// computed (other looks keep the prelude's LOOK_PX, u_px)
		strings.write_string(&sb, "float px_scale = 1.0;\n#define LOOK_PX (u_px * px_scale)\n")
	}
	strings.write_string(&sb, PRELUDE)
	if g.library {
		strings.write_string(&sb, LIBRARY_GLSL)
	}
	strings.write_string(&sb, strings.to_string(g.funcs))
	to_rgba := [Type]string {
		.Float = "vec4(vec3(%s), 1.0)",
		.Vec2  = "vec4(%s, 0.0, 1.0)",
		.Vec4  = "%s",
	}
	fmt.sbprintf(
		&sb,
		`void main() {{
	u_size = v_shape.xy; u_rot = v_shape.z; u_age = v_shape.w;
	u_extent = v_frame.xy; u_origin = v_frame.zw;
	vec2 p = %s;
%s%s	finalColor = %s;
}}
`,
		"v_local" if instanced else "(fragTexCoord - 0.5) * u_extent",
		// As far as can be wherever the look doesn't say, on every path
		"\tgl_FragDepth = 1.0;\n" if g.depth != .None else "",
		strings.to_string(locals.sb),
		fmt.tprintf(to_rgba[r.type], value),
	)

	return clone_program(
		{
			strings.to_string(sb),
			w.values[:],
			w.named[:],
			g.animated,
			w.data_size,
			w.instances,
			g.layer,
			g.layer2,
			g.depth,
		},
		allocator,
	)
}

// A look compiled for the 3D world (see world_source): one of its materials, or one of its shapes
WorldFunction :: struct {
	code:     string, // the look's functions and `vec4 color(vec2 p)`, its color at p; a shape's `float dist(vec3 q)`, its distance at q
	shape:    bool, // a shape (world_function's `shape`)
	size:     [2]f32, // what the look's size() is (a script's `size`)
	defaults: []f32, // its slots' initial values, padded to a multiple of 4 (Program.defaults)
	params:   []ParamSlot, // its named slots
	animated: bool, // reads time()
	error:    string, // why the world can't draw it ("": it can)
}

// The nodes the world's looks can't have: there is no screen, camera, layer, light or 3D scene
// where the world calls a look, only a point on a face or in a shape
@(private)
world_unsupported :: proc(n: ^Node, seen: ^map[^Node]bool) -> string {
	if n == nil || n in seen^ do return ""
	seen[n] = true
	#partial switch n.op {
	case .Depth:
		return "depth (the world has its own)"
	case .LitScene:
		return "lit_scene (the world lights its materials itself)"
	case .LayerSample:
		return "layer_sample (no layers in the world's looks)"
	case .Camera, .PreviousScreen, .FrameNumber:
		return "a camera node (the world's looks see no camera)"
	case .SceneShape, .SceneObject, .SceneRecord:
		return "the engine's 3D scene"
	case .LibraryCall:
		return "library_surface (a world material can wear the surface itself)"
	case .Instance, .InstanceOf, .InstanceIndex, .Instanced:
		return "instances"
	case .ParamArray:
		if n.count[1] == LIGHTS_3D_ARRAY do return "lights_3d (the world lights its materials itself)"
	}
	for i in 0 ..< n.nargs {
		if why := world_unsupported(n.args[i], seen); why != "" do return why
	}
	return ""
}

// Whether a look is a 3D shape: a distance (a float) in terms of point3(), as the world's shapes
// are (world_function's `shape`) and the editor previews them
is_shape_look :: proc(root: Expr) -> bool {
	has_point :: proc(n: ^Node, seen: ^map[^Node]bool) -> bool {
		if n == nil || n in seen^ do return false
		seen[n] = true
		if n.op == .Point3 do return true
		for i in 0 ..< n.nargs do if has_point(n.args[i], seen) do return true
		return false
	}
	context.allocator = context.temp_allocator
	r := to_node(root)
	seen: map[^Node]bool
	return r.type == .Float && has_point(r, &seen)
}

// Compiles a look for the 3D world, its constants baked in, its slots read from the world's
// buffers (world.glsl's LOOK_BLOCK): a material's, a function of the point on a face in look units
// (y down, as everywhere in looks), or with `shape` a shape's, the distance at a point in its own
// space (y up), a float expression of point3(). Put together with others by world_source.
// Everything is allocated with `allocator`.
world_function :: proc(
	root: Expr,
	size := [2]f32{160, 160},
	shape := false,
	allocator := context.allocator,
) -> (
	f: WorldFunction,
) {
	context.allocator = context.temp_allocator
	f.size = size
	f.shape = shape
	r := to_node(root)
	seen: map[^Node]bool
	if why := world_unsupported(r, &seen); why != "" {
		f.error = strings.clone(why, allocator)
		return
	}
	if shape && r.type != .Float {
		f.error = strings.clone("a shape is a distance: a float expression of point3", allocator)
		return
	}
	w := walk_tree(r, true)
	if w.data_size > 0 {
		f.error = strings.clone("data_array (the world gives a look no texture)", allocator)
		return
	}
	g := Gen {
		w      = &w,
		layer  = -1,
		layer2 = -1,
	}
	strings.builder_init(&g.funcs)
	locals: Locals
	strings.builder_init(&locals.sb)
	code: string
	if shape {
		// the shape's function, with what doesn't depend on the point computed once by its caller
		fn := emit_shape(&g, r, .ShapeAt)
		args := strings.builder_make()
		for h in fn.hoisted do fmt.sbprintf(&args, ", %s", emit_local(&g, &locals, h))
		code = fmt.tprintf(
			"%sfloat dist(vec3 q) {{\n%s\treturn shape_%d(q%s);\n}}\n",
			strings.to_string(g.funcs),
			strings.to_string(locals.sb),
			fn.id,
			strings.to_string(args),
		)
	} else {
		value := emit_local(&g, &locals, r)
		to_rgba := [Type]string {
			.Float = "vec4(vec3(%s), 1.0)",
			.Vec2  = "vec4(%s, 0.0, 1.0)",
			.Vec4  = "%s",
		}
		code = fmt.tprintf(
			"%svec4 color(vec2 p) {{\n%s\treturn %s;\n}}\n",
			strings.to_string(g.funcs),
			strings.to_string(locals.sb),
			fmt.tprintf(to_rgba[r.type], value),
		)
	}
	f.code = strings.clone(code, allocator)
	f.defaults = make([]f32, len(w.values), allocator)
	copy(f.defaults, w.values[:])
	f.params = make([]ParamSlot, len(w.named), allocator)
	for s, i in w.named {
		f.params[i] = s
		f.params[i].name = strings.clone(s.name, allocator)
	}
	f.animated = g.animated
	return
}

// The 3D world's include of a set of its looks (world_function's, all materials or all shapes):
// `import glsl;`, then in the namespace `space` world.glsl, the prelude and each look in a namespace
// of its own (look_<i>), their slots read from `block`[look_base + i] (`block`: the world's buffer
// of float4s that holds them, a global of the includer). Then the entry, outside it:
//   materials: `vec4 look_color(int index, uint base, vec2 p, float px, float time)`, the color of
//     look `index` at p, its slots from block[base], px look units a pixel (magenta for an index
//     it doesn't have)
//   shapes: `float look_shape_dist(int index, uint base, vec3 q)`, the distance of shape `index`
//     at q (1e30 for an index it doesn't have), and the macro VFX_SHAPES
// Each set has its own copy of the prelude, so a shader can include both. The macros that stand in
// for the screen's inputs are undefined at the end.
world_source :: proc(
	looks: []WorldFunction,
	space, block: string,
	allocator := context.allocator,
) -> string {
	shapes := len(looks) > 0 && looks[0].shape
	sb := strings.builder_make(allocator)
	fmt.sbprintf(
		&sb,
		"import glsl;\nnamespace %s {{\nstatic uint look_base = 0u;\n#define LOOK_BLOCK(i) %s[look_base + uint(i)]\n",
		space,
		block,
	)
	strings.write_string(&sb, WORLD_HEADER)
	strings.write_string(&sb, PRELUDE)
	for f, i in looks {
		assert(f.shape == shapes, "vfx.world_source: materials and shapes in one set")
		fmt.sbprintf(&sb, "namespace look_%d {{\n%s}}\n", i, f.code)
	}
	strings.write_string(&sb, "}\n")
	if shapes {
		fmt.sbprintf(
			&sb,
			"#define VFX_SHAPES\nfloat look_shape_dist(int index, uint base, vec3 q) {{\n\t%s::look_base = base;\n",
			space,
		)
		for _, i in looks {
			fmt.sbprintf(&sb, "\tif (index == %d) return %s::look_%d::dist(q);\n", i, space, i)
		}
		strings.write_string(&sb, "\treturn 1e30;\n}\n")
	} else {
		fmt.sbprintf(
			&sb,
			"vec4 look_color(int index, uint base, vec2 p, float px, float time) {{\n\t%s::look_base = base;\n\t%s::u_px = px;\n\t%s::u_time = time;\n",
			space,
			space,
			space,
		)
		for f, i in looks {
			fmt.sbprintf(
				&sb,
				"\tif (index == %d) {{ %s::u_size = %s; %s::u_extent = %s::u_size; return %s::look_%d::color(p); }}\n",
				i,
				space,
				literal({f.size.x, f.size.y, 0, 0}, .Vec2),
				space,
				space,
				space,
				i,
			)
		}
		strings.write_string(&sb, "\treturn vec4(1.0, 0.0, 1.0, 1.0);\n}\n")
	}
	strings.write_string(
		&sb,
		"#undef LOOK_BLOCK\n#undef LOOK_PX\n#undef u_p\n#undef gl_SampleMask\n#undef dFdxFine\n#undef dFdyFine\n#undef texelFetch\n",
	)
	return strings.to_string(sb)
}

// What the shader cache needs from a look, without generating any GLSL: a key for its
// structure (equal keys mean identical generated shaders) and the initial values of its
// parameter slots, laid out exactly as compile lays them out.
Layout :: struct {
	key:      u64,
	defaults: []f32, // padded to a multiple of 4, like Program.defaults
}

layout :: proc(root: Expr, bake_constants := false, allocator := context.allocator) -> Layout {
	w: Walker
	{
		context.allocator = context.temp_allocator
		w = walk_tree(to_node(root), bake_constants)
	}
	defaults := make([]f32, len(w.values), allocator)
	copy(defaults, w.values[:])
	return {hash.fnv64a(w.bytes[:]), defaults}
}

// The tree's structure and slots, from one pass over it that both layout and compile use, so
// they always agree on where every slot is.
@(private)
Walker :: struct {
	ids:       map[^Node]int, // in walk order: children first, every shared node once
	bytes:     [dynamic]u8, // everything that shapes the generated code
	values:    [dynamic]f32, // initial values of the parameter slots
	named:     [dynamic]ParamSlot,
	slots:     [dynamic]int, // per node id: the slot of a Const or Param; -1 for others
	data_size: int, // see Program
	instances: [2]int, // see Program
	bake:      bool, // constants are literals (see compile)
}

@(private)
walk_tree :: proc(root: ^Node, bake: bool) -> (w: Walker) {
	w.bake = bake
	put(&w, int(bake))
	walk(&w, root)
	// Slots are packed into vec4s, as they're laid out in the instance records.
	for len(w.values) % 4 != 0 {
		append(&w.values, 0)
	}
	return
}

@(private)
put :: proc(w: ^Walker, v: int) {
	bytes := transmute([8]u8)u64(v)
	append(&w.bytes, ..bytes[:])
}

// Records each node's op, type, compile-time counts, names and child ids, which together
// determine the generated source (with constants' values when they are baked in), and
// assigns the parameter slots.
@(private)
walk :: proc(w: ^Walker, n: ^Node) -> int {
	if id, ok := w.ids[n]; ok {
		return id
	}
	c: [MAX_ARGS]int
	for i in 0 ..< n.nargs {
		c[i] = walk(w, n.args[i])
	}
	id := len(w.ids)
	w.ids[n] = id

	put(w, int(n.op))
	put(w, int(n.type))
	put(w, n.nargs)
	for i in 0 ..< n.nargs {
		put(w, c[i])
	}
	put(w, n.count[0])
	put(w, n.count[1])
	if len(n.name) > 0 {
		put(w, len(n.name))
		append(&w.bytes, n.name)
	}

	slot := -1
	#partial switch n.op {
	case .Const:
		if w.bake {
			for i in 0 ..< TYPE_WIDTH[n.type] {
				put(w, int(transmute(u32)n.value[i]))
			}
		} else {
			slot = len(w.values)
			for i in 0 ..< TYPE_WIDTH[n.type] {
				append(&w.values, n.value[i])
			}
		}
	case .Param:
		for s in w.named {
			if s.name == n.name {
				assert(
					s.type == n.type && s.count == 0,
					"vfx: param used with two different types",
				)
				slot = s.offset
			}
		}
		if slot < 0 {
			slot = len(w.values)
			append(&w.named, ParamSlot{n.name, slot, n.type, 0, false})
			for i in 0 ..< TYPE_WIDTH[n.type] {
				append(&w.values, n.value[i])
			}
		}
	case .ParamArray:
		put(w, int(n.value[0])) // an instances array's record length
		array_slot(w, n)
	case .Instance, .InstanceOf, .Instanced:
		// The instance records: an instanced look computes world() and coord() differently
		records := n.args[1] if n.op == .Instanced else n.args[0]
		offset := array_slot(w, records)
		assert(
			w.instances[1] == 0 || w.instances[0] == offset,
			"vfx: a look reads one instances array",
		)
		w.instances = {offset, int(records.value[0])}
	}
	append(&w.slots, slot)
	return id
}

// First slot of a param_array or data_array (an offset into the data texture for a
// data_array), allocated (zeros) the first time the name is seen.
@(private)
array_slot :: proc(w: ^Walker, n: ^Node) -> int {
	if n.count[1] == LIGHTS_3D_ARRAY {
		return 0 // the frame's uniforms
	}
	count, texture := n.count[0], n.count[1] != 0
	for s in w.named {
		if s.name == n.name {
			assert(
				s.count == count && s.texture == texture,
				"vfx: array used with two different lengths or kinds",
			)
			return s.offset
		}
	}
	// Arrays start on a group of four, so their readers can fetch four values at once
	offset: int
	if texture {
		w.data_size = (w.data_size + 3) &~ 3
		offset = w.data_size
		w.data_size += count
	} else {
		for len(w.values) % 4 != 0 {
			append(&w.values, 0)
		}
		offset = len(w.values)
		for _ in 0 ..< count {
			append(&w.values, 0)
		}
	}
	append(&w.named, ParamSlot{n.name, offset, .Float, count, texture})
	return offset
}

// The slot walk assigned to a Const or Param node
@(private)
slot_of :: proc(g: ^Gen, n: ^Node) -> int {
	return g.w.slots[g.w.ids[n]]
}

clone_program :: proc(prog: Program, allocator := context.allocator) -> Program {
	out := Program {
		source    = strings.clone(prog.source, allocator),
		defaults  = make([]f32, len(prog.defaults), allocator),
		params    = make([]ParamSlot, len(prog.params), allocator),
		animated  = prog.animated,
		data_size = prog.data_size,
		instances = prog.instances,
		layer     = prog.layer,
		layer2    = prog.layer2,
		depth     = prog.depth,
	}
	copy(out.defaults, prog.defaults)
	for s, i in prog.params {
		out.params[i] = {strings.clone(s.name, allocator), s.offset, s.type, s.count, s.texture}
	}
	return out
}

delete_program :: proc(prog: Program, allocator := context.allocator) {
	delete(prog.source, allocator)
	delete(prog.defaults, allocator)
	for s in prog.params {
		delete(s.name, allocator)
	}
	delete(prog.params, allocator)
}

@(private)
slot_expr :: proc(offset: int, type: Type) -> string {
	slot :: proc(i: int) -> string {
		components := "xyzw"
		return fmt.tprintf("u_p(%d).%c", i / 4, components[i % 4])
	}
	switch type {
	case .Float:
		return slot(offset)
	case .Vec2:
		return fmt.tprintf("vec2(%s, %s)", slot(offset), slot(offset + 1))
	case .Vec4:
		return fmt.tprintf(
			"vec4(%s, %s, %s, %s)",
			slot(offset),
			slot(offset + 1),
			slot(offset + 2),
			slot(offset + 3),
		)
	}
	unreachable()
}

// A constant as GLSL: each component the shortest decimal that reads back as the same f32
@(private)
literal :: proc(value: [4]f32, type: Type) -> string {
	number :: proc(v: f32) -> string {
		assert(v == v && v - v == 0, "vfx: a constant must be a finite number")
		buf: [32]u8
		s := strconv.write_float(buf[:], f64(v), 'g', -1, 32)
		if s[0] == '+' {
			s = s[1:]
		}
		if !strings.contains_any(s, ".e") {
			return fmt.tprintf("%s.0", s)
		}
		return strings.clone(s, context.temp_allocator)
	}
	switch type {
	case .Float:
		return number(value[0])
	case .Vec2:
		return fmt.tprintf("vec2(%s, %s)", number(value[0]), number(value[1]))
	case .Vec4:
		return fmt.tprintf(
			"vec4(%s, %s, %s, %s)",
			number(value[0]),
			number(value[1]),
			number(value[2]),
			number(value[3]),
		)
	}
	unreachable()
}

// Emits the GLSL function for `n` (after its children) and returns its index: `T n<id>(vec2 p)`,
// for the subtrees that are evaluated at other positions (`lit`, `shatter`). Inside a
// function, a child used twice is called twice; main avoids that (see emit_local), and so do
// the looks of `at` and `surface` (emit_look).
@(private)
emit :: proc(g: ^Gen, n: ^Node) -> int {
	if id, ok := g.ids[n]; ok {
		return id
	}
	assert(
		n.op != .Point3,
		"vfx: point3() is only defined inside a shape (march, shape_normal, shape_at)",
	)
	c: [MAX_ARGS]int
	args: [MAX_ARGS]string // call of each argument at the current position
	if is_shape_use(n.op) {
		// The shape is a function of its own point; its other arguments and the shape's
		// hoisted parts are calls at p
		fn := emit_shape(g, n.args[0], n.op)
		for i in 1 ..< n.nargs {
			args[i] = fmt.tprintf("n%d(p)", emit(g, n.args[i]))
		}
		hoisted := make([]string, len(fn.hoisted), context.temp_allocator)
		for h, i in fn.hoisted {
			hoisted[i] = fmt.tprintf("n%d(p)", emit(g, h))
		}
		id := len(g.ids)
		g.ids[n] = id
		fmt.sbprintf(
			&g.funcs,
			"%s n%d(vec2 p) {{ return %s; }}\n",
			GLSL_TYPE[n.type],
			id,
			shape_call(n, fn, args, hoisted),
		)
		return id
	}
	for i in 0 ..< n.nargs {
		if i == 0 && (n.op == .At || n.op == .Surface) {
			c[0] = emit_look(g, n.args[0]) // look_<id>, straight-line
			continue
		}
		c[i] = emit(g, n.args[i])
		args[i] = fmt.tprintf("n%d(p)", c[i])
	}
	id := len(g.ids)
	g.ids[n] = id

	sb := &g.funcs
	fmt.sbprintf(sb, "%s n%d(vec2 p) {{ ", glsl_type(n), id)
	if n.op == .Gate {
		// The value's function is only called past the test
		fmt.sbprintf(sb, "if (%s <= 0.0) return %s(0.0); ", args[0], GLSL_TYPE[n.type])
	}
	body := node_code(g, sb, n, args, c)
	if body != "" {
		fmt.sbprintf(sb, "return %s; ", body)
	}
	strings.write_string(sb, "}\n")
	return id
}

// Straight-line evaluation at p, for main: every node is computed once into a local
// (t<k>), however many parents use it. A gate's value is computed inside its `if`, and the
// locals made there are forgotten after it. Nodes that evaluate a child at other positions
// call their function (see emit; emit_look for at and surface, whose position is a local).
// The same form makes the functions of shapes (emit_shape) and of looks (emit_look).
@(private)
Locals :: struct {
	sb:    strings.Builder,
	names: map[^Node]string,
	made:  [dynamic]^Node, // in order, so a gate can forget the ones made inside it
	count: int,
}

@(private)
emit_local :: proc(g: ^Gen, l: ^Locals, n: ^Node) -> string {
	if name, ok := l.names[n]; ok {
		return name
	}
	type := glsl_type(n)
	name: string
	#partial switch n.op {
	case .At, .Surface:
		// The look is a function of its position, which is a local like any other value
		look := emit_look(g, n.args[0])
		pos := emit_local(g, l, n.args[1])
		if n.op == .At {
			name = fmt.tprintf("t%d", l.count)
			fmt.sbprintf(&l.sb, "\t%s %s = look_%d(%s);\n", type, name, look, pos)
		} else {
			pixel := emit_local(g, l, n.args[2])
			name = fmt.tprintf("t%d", l.count)
			g.surface = true
			// Back to 1 after, for the rest of main (a surface inside the look's function
			// saves and restores it, see node_code)
			fmt.sbprintf(
				&l.sb,
				"\tpx_scale = %s / u_px;\n\t%s %s = look_%d(%s);\n\tpx_scale = 1.0;\n",
				pixel,
				type,
				name,
				look,
				pos,
			)
		}
	case .Lit, .LitScene, .Shatter:
		assert(!g.in_shape, "vfx: lit, lit_scene and shatter can't depend on a shape's point")
		id := emit(g, n)
		name = fmt.tprintf("t%d", l.count)
		fmt.sbprintf(&l.sb, "\t%s %s = n%d(p);\n", type, name, id)
	case .Gate:
		cond := emit_local(g, l, n.args[0])
		name = fmt.tprintf("t%d", l.count)
		l.count += 1
		// The test as the function form makes it, so a NaN condition behaves the same
		fmt.sbprintf(&l.sb, "\t%s %s = %s(0.0);\n\tif (!(%s <= 0.0)) {{\n", type, name, type, cond)
		mark := len(l.made)
		value := emit_local(g, l, n.args[1])
		fmt.sbprintf(&l.sb, "\t%s = %s;\n\t}}\n", name, value)
		for made in l.made[mark:] {
			delete_key(&l.names, made)
		}
		resize(&l.made, mark)
	case .Choose:
		// Only the chosen case is computed: an if for each but the first, which takes the rest
		index := emit_local(g, l, n.args[0])
		name = fmt.tprintf("t%d", l.count)
		l.count += 1
		fmt.sbprintf(&l.sb, "\t%s %s;\n\tint %sk = int(%s);\n", type, name, name, index)
		for i in 2 ..< n.nargs {
			fmt.sbprintf(
				&l.sb,
				"\t%sif (%sk == %d) {{\n",
				"" if i == 2 else "} else ",
				name,
				i - 1,
			)
			choose_case(g, l, name, n.args[i])
		}
		strings.write_string(&l.sb, "\t} else {\n" if n.nargs > 2 else "\t{\n")
		choose_case(g, l, name, n.args[1])
		strings.write_string(&l.sb, "\t}\n")
	case .SceneShape:
		// The scene at the shape's own point, its object's hoisted parts passed on (they are
		// the shape's hoisted parts too, so they are names here)
		assert(g.in_shape && !g.in_object, "vfx: scene_shape is only defined inside a shape")
		fn := emit_scene(g, n.args[0])
		skip := emit_local(g, l, n.args[1])
		hoisted := strings.builder_make(context.temp_allocator)
		for h in fn.hoisted {
			fmt.sbprintf(&hoisted, ", %s", emit_local(g, l, h))
		}
		name = fmt.tprintf("t%d", l.count)
		fmt.sbprintf(
			&l.sb,
			"\tfloat %s = scene_%d(q, %s%s);\n",
			name,
			fn.id,
			fmt.tprintf("ivec2(%s)" if n.args[1].type == .Vec2 else "ivec2(int(%s))", skip),
			strings.to_string(hoisted),
		)
		g.animated = true // the scene changes from frame to frame
	case .March, .ShapeNormal, .ShapeAt, .ShapeShadow, .ShapeShadows, .ShapeOcclusion:
		fn := emit_shape(g, n.args[0], n.op)
		args: [MAX_ARGS]string
		for i in 1 ..< n.nargs {
			args[i] = emit_local(g, l, n.args[i])
		}
		hoisted := make([]string, len(fn.hoisted), context.temp_allocator)
		for h, i in fn.hoisted {
			hoisted[i] = emit_local(g, l, h)
		}
		name = fmt.tprintf("t%d", l.count)
		fmt.sbprintf(&l.sb, "\t%s %s = %s;\n", type, name, shape_call(n, fn, args, hoisted))
	case:
		args: [MAX_ARGS]string
		for i in 0 ..< n.nargs {
			args[i] = emit_local(g, l, n.args[i])
		}
		name = fmt.tprintf("t%d", l.count)
		stmts := strings.builder_make()
		body := node_code(g, &stmts, n, args, {})
		if strings.builder_len(stmts) == 0 {
			fmt.sbprintf(&l.sb, "\t%s %s = %s;\n", type, name, body)
		} else {
			// Statements in a block of their own, so their names don't clash
			fmt.sbprintf(
				&l.sb,
				"\t%s %s; {{ %s%s = %s; }}\n",
				type,
				name,
				strings.to_string(stmts),
				name,
				body,
			)
		}
	}
	if n.op != .Gate && n.op != .Choose {
		l.count += 1
	}
	l.names[n] = name
	append(&l.made, n)
	return name
}

// A look evaluated at other positions by at and surface, as a function `T look_<id>(vec2 p)`
// (written once) of straight-line locals like main's, so the parts it uses several times are
// computed once
@(private)
emit_look :: proc(g: ^Gen, look: ^Node) -> int {
	if id, ok := g.looks[look]; ok {
		return id
	}
	l: Locals
	strings.builder_init(&l.sb)
	was := g.in_shape
	g.in_shape = false // the look is a 2D function of p, even when a shape's point moves it
	value := emit_local(g, &l, look)
	g.in_shape = was
	id := len(g.looks)
	g.looks[look] = id
	fmt.sbprintf(
		&g.funcs,
		"%s look_%d(vec2 p) {{\n%s\treturn %s;\n}}\n",
		GLSL_TYPE[look.type],
		id,
		strings.to_string(l.sb),
		value,
	)
	return id
}

// One case of a choose in main: its value into `name`, its locals forgotten after it (as a
// gate's)
@(private)
choose_case :: proc(g: ^Gen, l: ^Locals, name: string, value: ^Node) {
	mark := len(l.made)
	v := emit_local(g, l, value)
	fmt.sbprintf(&l.sb, "\t%s = %s;\n", name, v)
	for made in l.made[mark:] {
		delete_key(&l.names, made)
	}
	resize(&l.made, mark)
}

// The ops that evaluate a shape (their first argument) as a function of its own point
@(private)
is_shape_use :: proc(op: Op) -> bool {
	return(
		op == .March ||
		op == .ShapeNormal ||
		op == .ShapeAt ||
		op == .ShapeShadow ||
		op == .ShapeShadows ||
		op == .ShapeOcclusion \
	)
}

// Writes a shape's function (once) and its march or normal (once each, as `use` needs them).
// Its parts that don't depend on the point are found first (hoisted), so the body only
// computes what changes from point to point.
@(private)
emit_shape :: proc(g: ^Gen, shape: ^Node, use: Op) -> ^ShapeFunction {
	fn, ok := g.shapes[shape]
	if !ok {
		fn = new(ShapeFunction)
		fn.id = len(g.shapes)
		g.shapes[shape] = fn
		seen: map[^Node]bool
		collect_hoisted(g, shape, &fn.hoisted, &seen)
		l: Locals
		strings.builder_init(&l.sb)
		params := strings.builder_make()
		for h, i in fn.hoisted {
			name := fmt.tprintf("a%d", i)
			l.names[h] = name
			fmt.sbprintf(&params, ", %s %s", glsl_type(h), name)
		}
		fn.params = strings.to_string(params)
		was := g.in_shape
		g.in_shape = true
		value := emit_local(g, &l, shape)
		g.in_shape = was
		fmt.sbprintf(
			&g.funcs,
			"float shape_%d(vec3 q%s) {{\n%s\treturn %s;\n}}\n",
			fn.id,
			fn.params,
			strings.to_string(l.sb),
			value,
		)
	}
	part: ShapePart
	#partial switch use {
	case .March:
		part = .March
	case .ShapeNormal:
		part = .Normal
	case .ShapeShadow:
		part = .Shadow
	case .ShapeShadows:
		part = .Shadows
	case .ShapeOcclusion:
		part = .Occlusion
	case:
		return fn // shape_at calls the shape's function itself
	}
	needs := bit_set[ShapePart]{part}
	if part == .Shadows {
		needs += {.Shadow} // which it calls, so written first
	}
	parts := shape_template_parts()
	for p in ShapePart {
		if p in needs && p not_in fn.written {
			fn.written += {p}
			strings.write_string(
				&g.funcs,
				instantiate_shape_template(parts[p], fn.id, fn.params, len(fn.hoisted)),
			)
		}
	}
	return fn
}

// Writes the functions of a scene shape (once): its object's distance, `float object_<id>(vec3
// q, int o, ...)` with the object's record from scene_value(o), and the scene's distance,
// `float scene_<id>(vec3 q, ...)`, from glsl/scene.glsl. The object's parts that depend
// neither on the point nor on the record are found first (hoisted) and passed in by the
// scene's caller.
@(private)
emit_scene :: proc(g: ^Gen, object: ^Node) -> ^ShapeFunction {
	if fn, ok := g.scenes[object]; ok {
		return fn
	}
	fn := new(ShapeFunction)
	fn.id = len(g.scenes)
	g.scenes[object] = fn
	seen: map[^Node]bool
	collect_hoisted(g, object, &fn.hoisted, &seen)
	l: Locals
	strings.builder_init(&l.sb)
	params := strings.builder_make()
	for h, i in fn.hoisted {
		name := fmt.tprintf("a%d", i)
		l.names[h] = name
		fmt.sbprintf(&params, ", %s %s", glsl_type(h), name)
	}
	fn.params = strings.to_string(params)
	was_shape, was_object := g.in_shape, g.in_object
	g.in_shape, g.in_object = true, true
	value := emit_local(g, &l, object)
	g.in_shape, g.in_object = was_shape, was_object
	fmt.sbprintf(
		&g.funcs,
		"float object_%d(vec3 q, int o%s) {{\n%s\treturn %s;\n}}\n",
		fn.id,
		fn.params,
		strings.to_string(l.sb),
		value,
	)
	strings.write_string(&g.funcs, instantiate_scene_template(fn.id, fn.params, len(fn.hoisted)))
	return fn
}

// glsl/scene.glsl (from its function on) for scene shape `id`, whose object's function takes
// `count` hoisted values (declared by `params`) besides the point and the record
@(private)
instantiate_scene_template :: proc(id: int, params: string, count: int) -> string {
	template := SCENE_TEMPLATE
	start := strings.index(template, "float scene_SCENE")
	assert(start >= 0, "vfx: glsl/scene.glsl lost its function")
	args := strings.builder_make(context.temp_allocator)
	for i in 0 ..< count {
		fmt.sbprintf(&args, ", a%d", i)
	}
	t, _ := strings.replace_all(template[start:], "SCENE_PARAMS", params, context.temp_allocator)
	t, _ = strings.replace_all(t, "SCENE_ARGS", strings.to_string(args), context.temp_allocator)
	t, _ = strings.replace_all(t, "SCENE", fmt.tprint(id), context.temp_allocator)
	return t
}

// The parts of glsl/shape.glsl: the march from `// Sphere tracing` on, then each part from
// its marker line (`// normal`, `// shadow`, `// occlusion`) to the next
@(private)
shape_template_parts :: proc() -> (parts: [ShapePart]string) {
	MARKERS :: [ShapePart]string {
		.March     = "// Sphere tracing",
		.Normal    = "// normal\n",
		.Shadow    = "// shadow\n",
		.Shadows   = "// shadows\n",
		.Occlusion = "// occlusion\n",
	}
	t := SHAPE_TEMPLATE
	markers := MARKERS
	starts: [ShapePart]int
	for m, part in markers {
		starts[part] = strings.index(t, m)
		assert(starts[part] >= 0, "vfx: glsl/shape.glsl lost one of its marker lines")
	}
	for part in ShapePart {
		from := starts[part] + (0 if part == .March else len(markers[part]))
		to := len(t) if part == .Occlusion else starts[ShapePart(int(part) + 1)]
		assert(from <= to, "vfx: glsl/shape.glsl's parts are out of order")
		parts[part] = t[from:to]
	}
	return
}

// A part of glsl/shape.glsl for shape `id`, whose function takes `count` hoisted values
// (declared by `params`) besides the point
@(private)
instantiate_shape_template :: proc(part: string, id: int, params: string, count: int) -> string {
	args := strings.builder_make(context.temp_allocator)
	for i in 0 ..< count {
		fmt.sbprintf(&args, ", a%d", i)
	}
	t, _ := strings.replace_all(part, "SHAPE_PARAMS", params, context.temp_allocator)
	t, _ = strings.replace_all(t, "SHAPE_ARGS", strings.to_string(args), context.temp_allocator)
	t, _ = strings.replace_all(t, "SHAPE", fmt.tprint(id), context.temp_allocator)
	return t
}

// The call that evaluates a shape for a March, ShapeNormal, ShapeAt, ShapeShadow or ShapeOcclusion node: `args` are the
// node's arguments (from the second on), `hoisted` the shape's hoisted values
@(private)
shape_call :: proc(
	n: ^Node,
	fn: ^ShapeFunction,
	args: [MAX_ARGS]string,
	hoisted: []string,
) -> string {
	extra := strings.builder_make(context.temp_allocator)
	for h in hoisted {
		fmt.sbprintf(&extra, ", %s", h)
	}
	#partial switch n.op {
	case .March:
		return fmt.tprintf(
			"march_%d((%s).xyz, (%s).xyz, %s, %s, %d%s)",
			fn.id,
			args[1],
			args[2],
			args[3],
			args[4],
			n.count[0],
			strings.to_string(extra),
		)
	case .ShapeNormal:
		return fmt.tprintf(
			"vec4(normal_%d((%s).xyz%s), 0.0)",
			fn.id,
			args[1],
			strings.to_string(extra),
		)
	case .ShapeAt:
		return fmt.tprintf("shape_%d((%s).xyz%s)", fn.id, args[1], strings.to_string(extra))
	case .ShapeShadow:
		return fmt.tprintf(
			"shadow_%d((%s).xyz, (%s).xyz, %s, %s, %s, %d%s)",
			fn.id,
			args[1],
			args[2],
			args[3],
			args[4],
			args[5],
			n.count[0],
			strings.to_string(extra),
		)
	case .ShapeShadows:
		return fmt.tprintf(
			"shadows_%d((%s).xyz, (%s).xyz, %s, %s, %s, %s, %s, %d%s)",
			fn.id,
			args[1],
			args[2],
			args[3],
			args[4],
			args[5],
			args[6],
			args[7],
			n.count[0],
			strings.to_string(extra),
		)
	case .ShapeOcclusion:
		return fmt.tprintf(
			"occlusion_%d((%s).xyz, (%s).xyz, %s, %d%s)",
			fn.id,
			args[1],
			args[2],
			args[3],
			n.count[0],
			strings.to_string(extra),
		)
	}
	unreachable()
}

// Whether a node depends on point3(): a shape evaluated by March, ShapeNormal or ShapeAt
// has a point of its own, so those depend on it only through their other arguments
@(private)
varies_with_point :: proc(g: ^Gen, n: ^Node) -> bool {
	if v, ok := g.varies[n]; ok {
		return v
	}
	v := n.op == .Point3 || n.op == .SceneObject // a scene object's record changes per object
	for i in (1 if is_shape_use(n.op) else 0) ..< n.nargs {
		if varies_with_point(g, n.args[i]) {
			v = true
		}
	}
	g.varies[n] = v
	return v
}

// The largest parts of a shape that don't depend on its point, in the order first met:
// computed by the caller and passed to the shape's function. Constants stay in the function
// (baked ones fold there), and so do arrays, which their readers address directly.
@(private)
collect_hoisted :: proc(g: ^Gen, n: ^Node, out: ^[dynamic]^Node, seen: ^map[^Node]bool) {
	if n in seen {
		return
	}
	seen[n] = true
	if !varies_with_point(g, n) {
		if !constant_only(n) && n.op != .ParamArray {
			append(out, n)
		}
		return
	}
	for i in 0 ..< n.nargs {
		collect_hoisted(g, n.args[i], out, seen)
	}
}

// Whether a node is computed from constants alone
@(private)
constant_only :: proc(n: ^Node) -> bool {
	if n.op == .Const {
		return true
	}
	if n.nargs == 0 {
		return false
	}
	for i in 0 ..< n.nargs {
		if !constant_only(n.args[i]) {
			return false
		}
	}
	return true
}

// The GLSL for one node: statements written to `sb`, then the expression of its value (empty
// when the statements return it themselves). `args` are the arguments' values; `c` their
// function ids, only for the nodes that call a child at another position (function form).
@(private)
node_code :: proc(
	g: ^Gen,
	sb: ^strings.Builder,
	n: ^Node,
	args: [MAX_ARGS]string,
	c: [MAX_ARGS]int,
) -> (
	body: string,
) {
	switch n.op {
	case .Const:
		if g.w.bake {
			body = literal(n.value, n.type)
		} else {
			body = slot_expr(slot_of(g, n), n.type)
		}
	case .Param:
		body = slot_expr(slot_of(g, n), n.type)
	case .Coord:
		body = "p"
	case .World:
		body =
			"u_origin + rot2(v_center + p, u_rot)" if g.w.instances[1] > 0 else "u_origin + rot2(p, u_rot)"
	case .Uv:
		body = "p / u_size + 0.5"
	case .Size:
		body = "u_size"
	case .Time:
		body = "u_time"
		g.animated = true
	case .Age:
		body = "u_age"
		g.animated = true
	case .Px:
		body = "LOOK_PX"
	case .Camera:
		// See CameraValue; u_cameras[4c].w is 1 / the focal length in virtual units
		switch CameraValue(n.count[0]) {
		case .Origin:
			body = "vec4(u_cameras[u_camera * 4].xyz, 0.0)"
		case .Corner, .Right, .Down:
			body = fmt.tprintf("u_cameras[u_camera * 4 + %d]", n.count[0])
		case .Pixel:
			body = "u_px * u_cameras[u_camera * 4].w"
		}
		g.animated = true
	case .PreviousScreen:
		body = fmt.tprintf("previous_screen(%s)", args[0])
		g.animated = true
	case .FrameNumber:
		body = "u_frame.x"
		g.animated = true
	case .Add:
		body = fmt.tprintf("%s + %s", args[0], args[1])
	case .Sub:
		body = fmt.tprintf("%s - %s", args[0], args[1])
	case .Mul:
		body = fmt.tprintf("%s * %s", args[0], args[1])
	case .Div:
		body = fmt.tprintf("%s / %s", args[0], args[1])
	case .Min:
		body = binary_call(n, "min", args[0], args[1])
	case .Max:
		body = binary_call(n, "max", args[0], args[1])
	case .Mix:
		body = fmt.tprintf(
			"mix(%s(%s), %s(%s), %s)",
			GLSL_TYPE[n.type],
			args[0],
			GLSL_TYPE[n.type],
			args[1],
			args[2],
		)
	case .Smoothstep:
		body = fmt.tprintf("smoothstep(%s, %s, %s)", args[0], args[1], args[2])
	case .Step:
		body = fmt.tprintf("step(%s, %s)", args[0], args[1])
	case .Saturate:
		body = fmt.tprintf("clamp(%s, 0.0, 1.0)", args[0])
	case .Abs:
		body = fmt.tprintf("abs(%s)", args[0])
	case .Neg:
		body = fmt.tprintf("-%s", args[0])
	case .Sin:
		body = fmt.tprintf("sin(%s)", args[0])
	case .Cos:
		body = fmt.tprintf("cos(%s)", args[0])
	case .Exp:
		body = fmt.tprintf("exp(%s)", args[0])
	case .Log:
		body = fmt.tprintf("log(max(%s, 1e-30))", args[0])
	case .Sqrt:
		body = fmt.tprintf("sqrt(max(%s, 0.0))", args[0])
	case .Asin:
		body = fmt.tprintf("asin(clamp(%s, -1.0, 1.0))", args[0])
	case .Pow:
		body = fmt.tprintf("pow(max(%s, 0.0), %s(%s))", args[0], GLSL_TYPE[n.type], args[1])
	case .Floor:
		body = fmt.tprintf("floor(%s)", args[0])
	case .Fract:
		body = fmt.tprintf("fract(%s)", args[0])
	case .Length:
		body = fmt.tprintf("length(%s)", args[0])
	case .Angle:
		body = fmt.tprintf("angle2(%s)", args[0])
	case .Dot:
		body = fmt.tprintf("dot(%s, %s)", args[0], args[1])
	case .Swizzle:
		body = fmt.tprintf("(%s).%s", args[0], n.name)
	case .MakeVec2:
		body = fmt.tprintf("vec2(%s, %s)", args[0], args[1])
	case .MakeRgba:
		body = fmt.tprintf("vec4(%s, %s, %s, %s)", args[0], args[1], args[2], args[3])
	case .Rotate:
		body = fmt.tprintf("rot2(%s, %s)", args[0], args[1])
	case .Tile:
		body = fmt.tprintf("tile2(%s, vec2(%s))", args[0], args[1])
	case .CellId:
		body = fmt.tprintf("floor(%s / vec2(%s))", args[0], args[1])
	case .BrickLocal:
		body = fmt.tprintf("brick_local(%s, vec2(%s), %s)", args[0], args[1], args[2])
	case .BrickId:
		body = fmt.tprintf("brick_id(%s, vec2(%s), %s)", args[0], args[1], args[2])
	case .At:
		body = fmt.tprintf("look_%d(%s)", c[0], args[1])
	case .Surface:
		// The position and pixel first, at the caller's pixel size
		g.surface = true
		fmt.sbprintf(
			sb,
			"vec2 sp = %s; float sk = %s / u_px; float ss = px_scale; px_scale = sk; %s sv = look_%d(sp); px_scale = ss; ",
			args[1],
			args[2],
			GLSL_TYPE[n.type],
			c[0],
		)
		body = "sv"
	case .Hash:
		if n.args[0].type == .Float {
			body = fmt.tprintf("hash11(%s)", args[0])
		} else {
			body = fmt.tprintf("hash12(vec2(%s))", args[0])
		}
	case .Noise:
		if n.args[0].type == .Vec4 {
			body = fmt.tprintf("vnoise3((%s).xyz)", args[0])
		} else {
			body = fmt.tprintf("vnoise(%s)", args[0])
		}
	case .Fbm:
		body = fmt.tprintf(
			"%s(%s, %d, %s, %s)",
			"fbm3" if n.args[0].type == .Vec4 else "fbm",
			fmt.tprintf("(%s).xyz", args[0]) if n.args[0].type == .Vec4 else args[0],
			n.count[0],
			args[1],
			args[2],
		)
	case .Voronoi:
		body = fmt.tprintf("voronoi(%s)", args[0])
	case .VoronoiEdge:
		body = fmt.tprintf("voronoi_edge(%s)", args[0])
	case .SdBox:
		body = fmt.tprintf("sd_box(%s, vec2(%s), %s)", args[0], args[1], args[2])
	case .SdCircle:
		body = fmt.tprintf("length(%s) - %s", args[0], args[1])
	case .SdSegment:
		body = fmt.tprintf("sd_segment(%s, %s, %s)", args[0], args[1], args[2])
	case .Fill:
		body = fmt.tprintf("fill_aa(%s)", args[0])
	case .Stroke:
		body = fmt.tprintf("fill_aa(abs(%s) - 0.5 * %s)", args[0], args[1])
	case .Glow:
		body = fmt.tprintf("exp(-max(%s, 0.0) / max(%s, 1e-4))", args[0], args[1])
	case .Palette:
		body = fmt.tprintf(
			"vec4(clamp(%s.rgb + %s.rgb * cos(6.2831853 * (%s.rgb * %s + %s.rgb)), 0.0, 1.0), 1.0)",
			args[1],
			args[2],
			args[3],
			args[0],
			args[4],
		)
	case .Over:
		body = fmt.tprintf("over(%s, %s)", args[0], args[1])
	case .Shade:
		body = fmt.tprintf(
			"vec4(%s.rgb * %s, %s.a)",
			args[0],
			vec3_of(n.args[1].type, args[1]),
			args[0],
		)
	case .Mask:
		body = fmt.tprintf("%s * vec4(1.0, 1.0, 1.0, %s)", args[0], args[1])
	case .Depth:
		// One look has one root, so one vfx.depth
		g.depth = .Write if n.count[0] == 0 else .Test
		fmt.sbprintf(sb, "gl_FragDepth = depth_value(%s, %s); ", args[1], args[2])
		body = fmt.tprintf("cover_samples(%s, %s)", args[0], args[2])
	case .Lit:
		// Surface normal from central differences of the height field.
		h := c[1]
		fmt.sbprintf(
			sb,
			"float e = %s; vec2 g = vec2(n%d(p + vec2(e, 0.0)) - n%d(p - vec2(e, 0.0)), n%d(p + vec2(0.0, e)) - n%d(p - vec2(0.0, e))) / (2.0 * e); ",
			args[6],
			h,
			h,
			h,
			h,
		)
		body = fmt.tprintf(
			"light(%s, g * %s, %s, %s, %s)",
			args[0],
			args[2],
			args[3],
			args[4],
			args[5],
		)
	case .LitScene:
		h := c[1]
		fmt.sbprintf(
			sb,
			"float e = %s; vec2 g = vec2(n%d(p + vec2(e, 0.0)) - n%d(p - vec2(e, 0.0)), n%d(p + vec2(0.0, e)) - n%d(p - vec2(0.0, e))) / (2.0 * e); ",
			args[5],
			h,
			h,
			h,
			h,
		)
		body = fmt.tprintf(
			"scene_light(%s, g * %s, %s, %s, u_origin + rot2(p, u_rot))",
			args[0],
			args[2],
			args[3],
			args[4],
		)
		g.animated = true
	case .ParamArray:
		// As a value it reads as its first number; its readers index the slots directly.
		offset, get := array_offset(g, n)
		body = fmt.tprintf("%s(%d)", get, offset)
	case .LibraryCall:
		assert(!g.in_shape, "vfx: library_surface can't depend on a shape's point")
		offset, _ := array_offset(g, n.args[0])
		g.library = true
		body = fmt.tprintf(
			"library_surface(%d, %d, %d, %s, %s, %s, %s, %s, %s, %s, %s)",
			n.count[0],
			n.count[1],
			offset,
			xyz_of(n.args[1].type, args[1]),
			xyz_of(n.args[2].type, args[2]),
			xyz_of(n.args[3].type, args[3]),
			xyz_of(n.args[4].type, args[4]),
			xyz_of(n.args[5].type, args[5]),
			xyz_of(n.args[6].type, args[6]),
			args[7],
			args[8],
		)
	case .LibraryPart:
		body = fmt.tprintf("%s.%s", args[0], n.name)
	case .Array4:
		offset, get := array_offset(g, n.args[0])
		body = fmt.tprintf("%s4(%d + int(%s))", get, offset, args[1])
	case .Curve:
		offset, get := array_offset(g, n.args[0])
		count := n.args[0].count[0]
		fmt.sbprintf(
			sb,
			"float t = clamp(%s, 0.0, %d.0); int i = min(int(t), %d); ",
			args[1],
			count - 1,
			count - 2,
		)
		body = fmt.tprintf(
			"mix(%s(%d + i), %s(%d + i + 1), t - float(i))",
			get,
			offset,
			get,
			offset,
		)
	case .SdCapsules:
		offset, get := array_offset(g, n.args[1])
		shape := fmt.tprintf(
			"int k = %d + i * %d; vec4 s = %s4(k); vec4 r = %s4(k + 4); d = min(d, sd_capsule(q, s.xy, s.zw, r.x, r.y));",
			offset,
			CAPSULE_STRIDE,
			get,
			get,
		)
		emit_shape_loop(
			g,
			sb,
			n,
			args[0],
			args[2],
			args[3],
			n.args[1].count[0] / CAPSULE_STRIDE,
			"float d = 1e9;",
			shape,
			n.args[4],
		)
		body = "d"
	case .Metaballs:
		offset, get := array_offset(g, n.args[1])
		shape := fmt.tprintf(
			"vec4 l = %s4(%d + i * %d); vec2 dq = q - l.xy; float r2 = l.z * l.z; float k = 1.0 - dot(dq, dq) / max(r2, 1e-12); if (k > 0.0) {{ f.x += l.w * k * k; f.yz += l.w * (-4.0 * k / r2) * dq; }}",
			get,
			offset,
			GLOW_STRIDE,
		)
		emit_shape_loop(
			g,
			sb,
			n,
			args[0],
			args[2],
			args[3],
			n.args[1].count[0] / GLOW_STRIDE,
			"vec4 f = vec4(0.0);",
			shape,
			n.args[4],
		)
		body = "f"
	case .Gate:
		body = args[1] // the test is the caller's (emit, emit_local)
	case .Instance:
		body = fmt.tprintf(
			"%s(instance_base() + %d)",
			"dget4" if n.type == .Vec4 else "dget",
			n.count[0],
		)
	case .InstanceOf:
		body = fmt.tprintf(
			"dget4(u_instances.x + int(%s) * u_instances.y + %d)",
			args[1],
			n.count[0],
		)
	case .Instanced:
		body = args[0]
	case .InstanceIndex:
		body = "float(v_instance)"
	case .Falloff:
		body = fmt.tprintf("%s(%s)", FALLOFF_FUNCTION[GlowFalloff(n.count[0])], args[0])
	case .SdCapsuleGroups:
		offset, get := array_offset(g, n.args[1])
		shape := fmt.tprintf(
			"int k = %d + i * %d; vec4 s = %s4(k); vec4 r = %s4(k + 4); float e = sd_capsule(q, s.xy, s.zw, r.x, r.y); " +
			"if (i < e0) d.x = min(d.x, e); else if (i < e1) d.y = min(d.y, e); else if (i < e2) d.z = min(d.z, e); else d.w = min(d.w, e);",
			offset,
			CAPSULE_STRIDE,
			get,
			get,
		)
		// Where each group ends (first is the clamped start the loop sets up)
		init := fmt.tprintf(
			"vec4 d = vec4(1e9); int e0 = first + int(%s); int e1 = e0 + int(%s); int e2 = e1 + int(%s);",
			args[3],
			args[4],
			args[5],
		)
		total := fmt.tprintf("(%s + %s + %s + %s)", args[3], args[4], args[5], args[6])
		emit_shape_loop(
			g,
			sb,
			n,
			args[0],
			args[2],
			total,
			n.args[1].count[0] / CAPSULE_STRIDE,
			init,
			shape,
			n.args[7],
		)
		body = "d"
	case .LayerSample:
		// The first layer a look samples is u_layer, a second one u_layer2; a layer's previous
		// image (layer_history) counts as a layer of its own
		sampler := "u_layer"
		layer := n.count[0] + n.count[1] * LAYER_HISTORY
		if g.layer < 0 || g.layer == layer {
			g.layer = layer
		} else {
			assert(g.layer2 < 0 || g.layer2 == layer, "vfx: a look samples two layers at most")
			g.layer2 = layer
			sampler = "u_layer2"
		}
		// Render textures are upside down: the screen's top is the image's last row
		body = fmt.tprintf(
			"texture(%s, vec2(%s.x / u_screen.x, 1.0 - %s.y / u_screen.y))",
			sampler,
			args[0],
			args[0],
		)
	case .IntFbm:
		body = fmt.tprintf(
			"int_fbm(%s, uint(%s) * 65536u + uint(%s) + %du, %d)",
			args[0],
			args[1],
			args[2],
			n.count[1],
			n.count[0],
		)
	case .GlowPoints:
		offset, get := array_offset(g, n.args[1])
		shape := fmt.tprintf(
			"vec4 l = %s4(%d + i * %d); light += l.w * %s(length(q - l.xy) / max(l.z, 1e-6));",
			get,
			offset,
			GLOW_STRIDE,
			FALLOFF_FUNCTION[GlowFalloff(n.count[0])],
		)
		emit_shape_loop(
			g,
			sb,
			n,
			args[0],
			args[2],
			args[3],
			n.args[1].count[0] / GLOW_STRIDE,
			"float light = 0.0;",
			shape,
			n.args[4],
		)
		body = "light"
	case .Shatter:
		emit_shatter(sb, n, c)
	case .Sparks:
		body = fmt.tprintf(
			"sparks(p, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %d)",
			args[0],
			args[1],
			args[2],
			args[3],
			args[4],
			args[5],
			args[6],
			args[7],
			args[8],
			args[9],
			n.count[0],
		)
	case .PointLights:
		offset, get := array_offset(g, n.args[5])
		entries := n.args[5].count[0] / LIGHT_STRIDE
		fmt.sbprintf(
			sb,
			"vec3 P = (%s).xyz; vec3 N = (%s).xyz; vec3 V = (%s).xyz; vec3 albedo = (%s).rgb; vec4 m = %s; vec4 sh = %s; float maskf = %s; int mask = int(maskf); " +
			"int count = int(%s); int last = count < 0 ? %d : min(count, %d); vec3 sum = vec3(0.0); " +
			"for (int i = 0; i < last; i++) {{ if (maskf >= 0.0 && ((mask >> i) & 1) == 0) continue; " +
			"vec4 lp = %s4(%d + i * %d); vec4 lc = %s4(%d + i * %d + 4); vec3 l = lp.xyz - P; float d2 = dot(l, l); vec3 ln = l * inversesqrt(d2); " +
			"float x = d2 / (lp.w * lp.w); float w = clamp(1.0 - x * x, 0.0, 1.0); float fall = w * w / (d2 + 1.0) * (i < 4 ? sh[min(i, 3)] : 1.0); " +
			"float ndl = dot(N, ln); if (ndl <= 0.0 || fall <= 0.0) continue; " +
			"float spec = m.x * pow(max(dot(N, normalize(ln + V)), 0.0), m.y); sum += (albedo + spec) * ndl * fall * lc.rgb * lc.w; }} ",
			args[0],
			args[1],
			args[2],
			args[3],
			args[4],
			args[7],
			args[8],
			args[6],
			entries,
			entries,
			get,
			offset,
			LIGHT_STRIDE,
			get,
			offset,
			LIGHT_STRIDE,
		)
		body = "vec4(sum, 0.0)"
	case .CapsuleShadows:
		lights, lget := array_offset(g, n.args[1])
		offset, get := array_offset(g, n.args[2])
		// The first four lights' directions and distances, then per capsule a quick test of its
		// bounding sphere (grown by the penumbra) against each light's ray before the real one
		init := fmt.tprintf(
			"vec3 P = (%s).xyz; float size = %s; vec4 vis = vec4(1.0); vec3 L[4]; float D[4]; " +
			"for (int j = 0; j < 4; j++) {{ vec3 l = %s4(%d + min(j, %d) * %d).xyz - P; D[j] = max(length(l), 1e-6); L[j] = l / D[j]; }}",
			args[0],
			args[5],
			lget,
			lights,
			n.args[1].count[0] / LIGHT_STRIDE - 1,
			LIGHT_STRIDE,
		)
		shape := fmt.tprintf(
			"vec4 s0 = %s4(%d + i * %d); vec4 s1 = %s4(%d + i * %d + 4); vec3 cm = 0.5 * (s0.xyz + s1.xyz); float reach = s0.w + 0.5 * length(s1.xyz - s0.xyz); " +
			"vec3 to = cm - P; float to2 = dot(to, to); " +
			"for (int j = 0; j < 4; j++) {{ float tc = dot(to, L[j]); if (tc < -reach || tc > D[j] + reach) continue; " +
			"float r2 = reach + size * max(tc, 0.0) / D[j]; if (to2 - tc * tc > r2 * r2) continue; " +
			"vis[j] *= capsule_light(P, L[j], D[j], s0.xyz, s1.xyz, s0.w, size); }}",
			get,
			offset,
			CAPSULE3_STRIDE,
			get,
			offset,
			CAPSULE3_STRIDE,
		)
		bins: ^Node = n.args[7] if n.nargs > 7 else nil
		emit_shape_loop(
			g,
			sb,
			n,
			args[6],
			args[3],
			args[4],
			n.args[2].count[0] / CAPSULE3_STRIDE,
			init,
			shape,
			bins,
		)
		body = "vis"
	case .CapsuleOcclusion:
		offset, get := array_offset(g, n.args[2])
		init := fmt.tprintf(
			"vec3 P = (%s).xyz; vec3 N = (%s).xyz; float sky = 1.0;",
			args[0],
			args[1],
		)
		shape := fmt.tprintf(
			"vec4 s0 = %s4(%d + i * %d); vec4 s1 = %s4(%d + i * %d + 4); vec3 ba = s1.xyz - s0.xyz; " +
			"vec3 to = s0.xyz + ba * clamp(dot(P - s0.xyz, ba) / max(dot(ba, ba), 1e-12), 0.0, 1.0) - P; float d2 = dot(to, to); " +
			"if (d2 > 36.0 * s0.w * s0.w) continue; sky *= 1.0 - clamp(max(dot(N, to), 0.0) * inversesqrt(d2) * s0.w * s0.w / d2, 0.0, 1.0);",
			get,
			offset,
			CAPSULE3_STRIDE,
			get,
			offset,
			CAPSULE3_STRIDE,
		)
		bins: ^Node = n.args[6] if n.nargs > 6 else nil
		emit_shape_loop(
			g,
			sb,
			n,
			args[5],
			args[3],
			args[4],
			n.args[2].count[0] / CAPSULE3_STRIDE,
			init,
			shape,
			bins,
		)
		body = "sky"
	case .HazeLights:
		offset, get := array_offset(g, n.args[3])
		entries := n.args[3].count[0] / LIGHT_STRIDE
		fmt.sbprintf(
			sb,
			"vec3 O = (%s).xyz; vec3 dir = (%s).xyz; float far = %s; float core = %s; int count = int(%s); int last = count < 0 ? %d : min(count, %d); vec3 sum = vec3(0.0); " +
			"for (int i = 0; i < last; i++) {{ vec4 lp = %s4(%d + i * %d); vec4 lc = %s4(%d + i * %d + 4); sum += lc.rgb * lc.w * light_haze(O, dir, far, lp.xyz, core); }} ",
			args[0],
			args[1],
			args[2],
			args[5],
			args[4],
			entries,
			entries,
			get,
			offset,
			LIGHT_STRIDE,
			get,
			offset,
			LIGHT_STRIDE,
		)
		body = "vec4(sum, 0.0)"
	case .Point3:
		assert(
			g.in_shape,
			"vfx: point3() is only defined inside a shape (march, shape_normal, shape_at)",
		)
		body = "vec4(q, 0.0)"
	case .SceneRecord:
		body = fmt.tprintf("scene_record4(%s, %d)", args[0], n.count[0])
		g.animated = true
	case .SceneObject:
		assert(g.in_object, "vfx: scene_object is only defined inside a scene_shape's object")
		k := n.count[0]
		if n.type == .Float {
			body = fmt.tprintf("scene_value(o + %d)", k)
		} else if k % 4 == 0 {
			body = fmt.tprintf("scene_vec4(o + %d)", k) // records start at a multiple of 4
		} else {
			body = fmt.tprintf(
				"vec4(scene_value(o + %d), scene_value(o + %d), scene_value(o + %d), scene_value(o + %d))",
				k,
				k + 1,
				k + 2,
				k + 3,
			)
		}
	case .SceneShape:
		panic("vfx: scene_shape is only defined inside a shape")
	case .Primitive3:
		switch Primitive3(n.count[0]) {
		case .Sphere:
			body = fmt.tprintf("sd3_sphere((%s).xyz, %s)", args[0], args[1])
		case .Box:
			body = fmt.tprintf(
				"sd3_box((%s).xyz, %s, %s)",
				args[0],
				xyz_of(n.args[1].type, args[1]),
				args[2],
			)
		case .Cylinder:
			body = fmt.tprintf(
				"sd3_cylinder((%s).xyz, %s, %s, %s)",
				args[0],
				args[1],
				args[2],
				args[3],
			)
		case .Ellipsoid:
			body = fmt.tprintf(
				"sd3_ellipsoid((%s).xyz, %s)",
				args[0],
				xyz_of(n.args[1].type, args[1]),
			)
		case .Torus:
			body = fmt.tprintf("sd3_torus((%s).xyz, %s, %s)", args[0], args[1], args[2])
		case .Capsule:
			body = fmt.tprintf("sd3_capsule((%s).xyz, %s, %s)", args[0], args[1], args[2])
		}
	case .SmoothMin:
		body = fmt.tprintf("smin(%s, %s, %s)", args[0], args[1], args[2])
	case .SmoothMax:
		body = fmt.tprintf("smax(%s, %s, %s)", args[0], args[1], args[2])
	case .Rotate3:
		axes := [3]string{"x", "y", "z"}
		body = fmt.tprintf("rot_%s(%s, %s)", axes[n.count[0]], args[0], args[1])
	case .Repeat3:
		body = fmt.tprintf("repeat3(%s, %s)", args[0], xyz_of(n.args[1].type, args[1]))
	case .Choose:
		// The function form (emit); main writes its own ifs (emit_local)
		fmt.sbprintf(sb, "int k = int(%s); ", args[0])
		for i in 2 ..< n.nargs {
			fmt.sbprintf(sb, "if (k == %d) return %s; ", i - 1, args[i])
		}
		body = args[1]
	case .March, .ShapeNormal, .ShapeAt, .ShapeShadow, .ShapeShadows, .ShapeOcclusion:
		unreachable() // emit and emit_local call shape_call
	}
	return
}

// First slot of a param_array or data_array, and the GLSL function that reads its values by
// index (pget: the instance record, dget: the data texture), as walk assigned it.
@(private)
array_offset :: proc(g: ^Gen, n: ^Node) -> (offset: int, get: string) {
	if n.count[1] == LIGHTS_3D_ARRAY {
		g.animated = true // set every frame
		return 0, "lget"
	}
	return array_slot(g.w, n), "dget" if n.count[1] != 0 else "pget"
}

// Emits `init`, then `body` (which reads the position q and the shape index i) for the
// shapes first ..< first + count of an array of `entries` shapes (count < 0: all the rest).
// With `bins` (a data_array, see engine.bin_shapes; nil = none) only the shapes listed in the grid cell under q
// are visited: the lists are ascending, so a binary search finds `first` and the loop stops
// at `last`.
@(private)
emit_shape_loop :: proc(
	g: ^Gen,
	sb: ^strings.Builder,
	n: ^Node,
	p, first, count: string,
	entries: int,
	init, body: string,
	bins: ^Node,
) {
	fmt.sbprintf(
		sb,
		"vec2 q = %s; int first = max(int(%s), 0); int count = int(%s); int last = count < 0 ? %d : min(first + count, %d); %s ",
		p,
		first,
		count,
		entries,
		entries,
		init,
	)
	if bins == nil {
		fmt.sbprintf(sb, "for (int i = first; i < last; i++) {{ %s }} ", body)
		return
	}
	at, _ := array_offset(g, bins)
	fmt.sbprintf(
		sb,
		"vec4 bh = dget4(%d); vec4 bh2 = dget4(%d); ivec2 cell = ivec2(floor((q - bh.xy) / bh.z)); " +
		"if (cell.x >= 0 && cell.y >= 0 && cell.x < int(bh.w) && cell.y < int(bh2.x)) {{ " +
		"int ci = %d + 8 + 2 * (cell.y * int(bh.w) + cell.x); int at = %d + int(bh2.y) + int(dget(ci)); int end = at + int(dget(ci + 1)); " +
		"int hi = end; while (at < hi) {{ int mid = (at + hi) >> 1; if (int(dget(mid)) < first) at = mid + 1; else hi = mid; }} " +
		"for (; at < end; at++) {{ int i = int(dget(at)); if (i >= last) break; %s }} }} ",
		at,
		at + 4,
		at,
		at,
		body,
	)
}

@(private)
binary_call :: proc(n: ^Node, fn, x, y: string) -> string {
	// GLSL min/max accept (genType, float) but not (float, genType).
	if n.args[0].type == .Float && n.type != .Float {
		return fmt.tprintf("%s(%s, %s)", fn, y, x)
	}
	return fmt.tprintf("%s(%s, %s)", fn, x, y)
}

// A float or a vec4's xyz as a vec3 (3D shapes' sizes)
@(private)
xyz_of :: proc(t: Type, s: string) -> string {
	assert(t != .Vec2, "vfx: a 3D size is a float or a vec4 (xyz)")
	return fmt.tprintf("vec3(%s)", s) if t == .Float else fmt.tprintf("(%s).xyz", s)
}

@(private)
vec3_of :: proc(t: Type, s: string) -> string {
	switch t {
	case .Float:
		return s
	case .Vec2:
		return fmt.tprintf("vec3(%s, 1.0)", s)
	case .Vec4:
		return fmt.tprintf("(%s).rgb", s)
	}
	unreachable()
}

// Inverse-maps the pixel into every shard's rest frame and keeps the first shard that owns
// it (Voronoi ownership test against all shard seeds).
@(private)
emit_shatter :: proc(sb: ^strings.Builder, n: ^Node, c: [MAX_ARGS]int) {
	cols, rows := n.count[0], n.count[1]
	fmt.sbprintf(
		sb,
		`
	const int COLS = %d; const int N = %d;
	float t = n%d(p); vec2 imp = n%d(p); float sd = n%d(p);
	float speed = n%d(p); float grav = n%d(p); float spin = n%d(p);
	vec2 hs = u_size * 0.5; vec2 cell = u_size / vec2(%d.0, %d.0);
	vec2 seeds[N];
	for (int i = 0; i < N; i++) {{
		vec2 h = hash22(vec2(float(i) * 3.17, sd));
		seeds[i] = -hs + cell * (vec2(float(i %% COLS), float(i / COLS)) + 0.15 + 0.7 * h);
	}}
	for (int i = 0; i < N; i++) {{
		vec2 s = seeds[i];
		float r = hash11(float(i) * 7.31 + sd);
		vec2 away = s - imp; away /= max(length(away), 1e-3);
		vec2 vel = (away * (0.55 + 0.9 * r) + vec2(0.0, -0.5)) * speed;
		vec2 off = vel * t + vec2(0.0, 0.5 * grav * t * t);
		vec2 q = s + rot2(p - s - off, -(r - 0.5) * 2.0 * spin * t);
		if (abs(q.x) > hs.x || abs(q.y) > hs.y) continue;
		float edge = 1e9;
		for (int j = 0; j < N; j++) {{
			if (j == i) continue;
			vec2 sj = seeds[j]; vec2 dir = normalize(sj - s);
			edge = min(edge, dot(0.5 * (s + sj) - q, dir));
		}}
		if (edge < 0.0) continue;
		vec4 col = n%d(q);
		if (col.a < 0.01) continue;
		col.rgb *= mix(0.55, 1.0, smoothstep(0.0, 2.5, edge));
		col.a *= clamp(edge / LOOK_PX + step(t, 0.0), 0.0, 1.0);
		return col;
	}}
	return vec4(0.0);
`,
		cols,
		cols * rows,
		c[1],
		c[2],
		c[3],
		c[4],
		c[5],
		c[6],
		cols,
		rows,
		c[0],
	)
}
