// vfx looks in the world (2026-12-31, step 5 of "Merging NME", docs/3D_TRANSITION.md).
//
// Materials whose surface is a look: a material entry (faces.odin) with
//   look   a look script: its name in src/shared/looks, or a .look file from the file's folder
//   scale  look units a metre (LOOK_SCALE: a centimetre each)
//   set    the look's params changed: a number, a list of numbers or "#rrggbb" each
// Its blocks (shared/surface's LOOK_KIND) carry the look's number in s.looks and its slots; the
// world writes every look of the scene into one generated include (vfx.world_source) of its
// scene_faces_look pass, which draws them on the faces of any shape, as scene_faces draws the
// face surfaces. The look gives the albedo (its colors as sRGB, over the material's colour by
// its alpha); the roughness is the material's, and there is no relief.
//
// Looks built in code: a program gives a vfx look it made as nodes (vfx.world_function's) a name with
// add_code_look before it loads the scene, and the scene's file names it as "code:<name>", as a
// material's look or a prop's (Light Room's solids on the world renderer).
//
// Shapes that are a look: a prop (scene.odin's Prop_Ref) with shape "look", its look a 3D shape (a
// distance, a float expression of point3(), y up) living in the box of the prop's size, turned by
// its yaw, scale look units a metre (SHAPE_SCALE: metres) and set as above. On the CPU it is that
// box (collisions, picking, the far pictures, its bounds); on the GPU kind 5, its look's number
// and slots (sh.Shape's look, look_slots), which lib/scene.slang's shape_dist and lib/hit.slang's
// shape_hit sphere trace through the scene's shapes' include (shapes_source), which every shader
// that meets shapes gets (gpu.set_shapes_folder).
package scene

import vfx "../../engine/vfx"
import shade "../../shared/shade"
import sh "../../shared/shape"
import surface "../../shared/surface"
import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

LOOK_SCALE :: 100 // a material's look units a metre, unless it says
SHAPE_SCALE :: 1 // a shape's
LOOKS_FOLDER :: "src/shared/looks" // where a bare look name is

CODE_LOOK :: "code:" // a look's name that starts so is one built in code (add_code_look)

Scene_Look :: struct {
	path: string,
	look: vfx.WorldFunction,
}

// The looks programs built in code, by name (add_code_look)
@(private)
code_looks: map[string]vfx.WorldFunction

// A look built in code, which scene files loaded from now on name as "code:<name>" (kept for
// the program's life; a name given again replaces the look)
add_code_look :: proc(name: string, look: vfx.WorldFunction) {
	if name in code_looks do code_looks[name] = look
	else do code_looks[strings.clone(name)] = look
}

// A look's file: a bare name from LOOKS_FOLDER, a .look file from the folder of the file at path
@(private)
look_file :: proc(path, look: string) -> (file: string) {
	if strings.has_prefix(look, CODE_LOOK) do return look
	if strings.has_suffix(look, ".look") do file, _ = filepath.join({filepath.dir(path), look}, context.temp_allocator)
	else do file, _ = filepath.join({LOOKS_FOLDER, strings.concatenate({look, ".look"}, context.temp_allocator)}, context.temp_allocator)
	return
}

// The look script at `file` (or the look built in code it names) compiled for the world as a material or a shape (its number in
// s.looks or s.shape_looks; added if new), or -1 with what is wrong
@(private)
look_number :: proc(s: ^Scene, file: string, shape: bool) -> (k: int, problem: string) {
	list := &s.shape_looks if shape else &s.looks
	for l, i in list do if l.path == file do return i, ""
	if strings.has_prefix(file, CODE_LOOK) {
		look, known := code_looks[file[len(CODE_LOOK):]]
		if !known do return -1, "no such look built in code"
		if look.error != "" do return -1, look.error
		if look.shape != shape do return -1, "a shape where a material is wanted, or a material where a shape is"
		append(list, Scene_Look{strings.clone(file), look})
		return len(list) - 1, ""
	}
	noted(s, file)
	text, err := os.read_entire_file(file, context.temp_allocator)
	if err != nil do return -1, "cannot read it"
	script, serr, ok := vfx.parse_script(string(text))
	if !ok do return -1, fmt.tprintf("line %d, column %d: %s", serr.line, serr.col, serr.message)
	look := vfx.world_function(script.look, script.size, shape)
	if look.error != "" do return -1, look.error
	append(list, Scene_Look{strings.clone(file), look})
	return len(list) - 1, ""
}

// The numbers of a "set" value: a number, a list of them, or a colour "#rrggbb" (0..1 each, as a
// look script's colour params)
@(private)
set_values :: proc(v: json.Value) -> (out: [4]f32, n: int) {
	#partial switch x in v {
	case json.Float:
		return {f32(x), 0, 0, 0}, 1
	case json.Integer:
		return {f32(x), 0, 0, 0}, 1
	case json.String:
		if len(x) != 7 || x[0] != '#' do return
		for i in 0 ..< 3 {
			c, ok := strconv.parse_uint(x[1 + 2 * i:3 + 2 * i], 16)
			if !ok do return {}, 0
			out[i] = f32(c) / 255
		}
		out[3] = 1
		return out, 4
	case json.Array:
		for e in x {
			if n == 4 do break
			e4, k := set_values(e)
			if k != 1 do return {}, 0
			out[n] = e4[0]
			n += 1
		}
	}
	return
}

// A look's slots (its defaults) with `set` (a JSON object, or anything else: none) over them, as
// vec4s; `what` names the material or prop in warnings
@(private)
look_slots :: proc(l: vfx.WorldFunction, set: json.Value, what, file: string) -> [][4]f32 {
	blocks := make([][4]f32, len(l.defaults) / 4)
	slots := (cast([^]f32)raw_data(blocks))[:len(l.defaults)]
	copy(slots, l.defaults)
	values, ok := set.(json.Object)
	if !ok do return blocks
	for key, v in values {
		found := false
		for p in l.params do if p.name == key {
			found = true
			numbers, n := set_values(v)
			width := 1 if p.type == .Float else 2 if p.type == .Vec2 else 4
			if n != width && !(n == 1 && p.count > 0) {
				fmt.eprintfln("scene: %s: the look's %s takes %d numbers", what, key, width)
				break
			}
			for i in 0 ..< n do slots[p.offset + i] = numbers[i]
		}
		if !found do fmt.eprintfln("scene: %s: the look %s has no param %s", what, file, key)
	}
	return blocks
}

// A number of the entry (a float or an integer), else `default`
@(private)
json_number :: proc(v: json.Value, default: f32) -> f32 {
	#partial switch x in v {
	case json.Float:
		return f32(x)
	case json.Integer:
		return f32(x)
	}
	return default
}

// The blocks of the entry e's look (from the file at path) on a material of colour albedo
// (sRGB): nil, and a warning, if there is something wrong with it
@(private)
look_blocks :: proc(
	s: ^Scene,
	path: string,
	e: json.Object,
	name: string,
	albedo: [3]f32,
) -> [][4]f32 {
	file := look_file(path, e["look"].(json.String) or_else "")
	what := fmt.tprintf("%s: material %s", filepath.base(path), name)
	k, problem := look_number(s, file, false)
	if k < 0 {
		fmt.eprintfln("scene: %s: the look %s: %s", what, file, problem)
		return nil
	}
	l := s.looks[k].look
	slots := look_slots(l, e["set"], what, file)
	blocks := make([][4]f32, 2 + len(slots))
	copy(blocks[2:], slots)
	delete(slots)
	base := shade.linear(albedo)
	blocks[0] = {
		surface.LOOK_KIND,
		f32(k),
		json_number(e["scale"], LOOK_SCALE),
		f32(hash.fnv32a(transmute([]byte)l.code) & 0xffffff), // (the far pictures' store tells looks apart by it)
	}
	blocks[1] = {base.x, base.y, base.z, 0}
	return blocks
}

// A prop of shape "look" (from the scene file at path) as a shape of material m: false, and a
// warning, if there is something wrong with its look
@(private)
look_shape :: proc(s: ^Scene, path: string, p: Prop_Ref, m: int) -> (shape: sh.Shape, ok: bool) {
	file := look_file(path, p.look)
	what := fmt.tprintf("%s: prop %s", filepath.base(path), p.name)
	k, problem := look_number(s, file, true)
	if k < 0 {
		fmt.eprintfln("scene: %s: the look %s: %s", what, file, problem)
		return
	}
	return {
			kind       = .Box, // (the CPU's: its box)
			center     = p.center,
			size       = p.size / 2,
			turn       = yaw_turn(p.yaw),
			material   = m,
			look       = k + 1,
			look_scale = p.scale if p.scale > 0 else SHAPE_SCALE,
			look_slots = look_slots(s.shape_looks[k].look, p.set, what, file),
		}, true
}

// The scene's looks as the world's scene_faces_look includes them (vfx.world_source; "" if it
// has none): their slots in `materials`
looks_source :: proc(s: ^Scene, allocator := context.temp_allocator) -> string {
	return world_looks(s.looks[:], "vfx_materials", "materials", allocator)
}

// The scene's shapes that are looks as every shader meeting shapes includes them
// (vfx.world_source, through gpu.set_shapes_folder; "" if it has none): their slots in `planes`
shapes_source :: proc(s: ^Scene, allocator := context.temp_allocator) -> string {
	return world_looks(s.shape_looks[:], "vfx_shapes", "planes", allocator)
}

@(private)
world_looks :: proc(
	list: []Scene_Look,
	space, block: string,
	allocator := context.allocator,
) -> string {
	if len(list) == 0 do return ""
	looks := make([]vfx.WorldFunction, len(list), context.temp_allocator)
	for l, i in list do looks[i] = l.look
	return vfx.world_source(looks, space, block, allocator)
}
