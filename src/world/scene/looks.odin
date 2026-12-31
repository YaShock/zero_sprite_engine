// Materials whose surface is a vfx look (2026-12-31, step 5 of "Merging NME",
// docs/3D_TRANSITION.md): a material entry (faces.odin) with
//   look   a look script: its name in src/shared/looks, or a .look file from the file's folder
//   scale  look units a metre (LOOK_SCALE: a centimetre each)
//   set    the look's params changed: a number, a list of numbers or "#rrggbb" each
// Its blocks (shared/surface's LOOK_KIND) carry the look's number in s.looks and its slots; the
// world writes every look of the scene into one generated include (vfx.world_source) of its
// scene_faces_look pass, which draws them on the faces of any shape, as scene_faces draws the
// face surfaces. The look gives the albedo (its colors as sRGB, over the material's colour by
// its alpha); the roughness is the material's, and there is no relief.
package scene

import vfx "../../engine/vfx"
import shade "../../shared/shade"
import surface "../../shared/surface"
import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

LOOK_SCALE :: 100 // look units a metre, unless a material says
LOOKS_FOLDER :: "src/shared/looks" // where a bare look name is

Scene_Look :: struct {
	path: string,
	look: vfx.WorldFunction,
}

// The look script at `file` compiled for the world (scene.looks' number of it; added if new), or
// -1 with what is wrong
@(private)
look_number :: proc(s: ^Scene, file: string) -> (k: int, problem: string) {
	for l, i in s.looks do if l.path == file do return i, ""
	noted(s, file)
	text, err := os.read_entire_file(file, context.temp_allocator)
	if err != nil do return -1, "cannot read it"
	script, serr, ok := vfx.parse_script(string(text))
	if !ok do return -1, fmt.tprintf("line %d, column %d: %s", serr.line, serr.col, serr.message)
	look := vfx.world_function(script.look, script.size)
	if look.error != "" do return -1, look.error
	append(&s.looks, Scene_Look{strings.clone(file), look})
	return len(s.looks) - 1, ""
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
	look := e["look"].(json.String) or_else ""
	file: string
	if strings.has_suffix(look, ".look") do file, _ = filepath.join({filepath.dir(path), look}, context.temp_allocator)
	else do file, _ = filepath.join({LOOKS_FOLDER, strings.concatenate({look, ".look"}, context.temp_allocator)}, context.temp_allocator)
	k, problem := look_number(s, file)
	if k < 0 {
		fmt.eprintfln(
			"scene: %s: material %s: the look %s: %s",
			filepath.base(path),
			name,
			file,
			problem,
		)
		return nil
	}
	l := s.looks[k].look
	scale := f32(LOOK_SCALE)
	#partial switch x in e["scale"] {
	case json.Float:
		scale = f32(x)
	case json.Integer:
		scale = f32(x)
	}
	blocks := make([][4]f32, 2 + len(l.defaults) / 4)
	copy((cast([^]f32)raw_data(blocks[2:]))[:len(l.defaults)], l.defaults)
	slots := (cast([^]f32)raw_data(blocks[2:]))[:len(l.defaults)]
	if set, ok := e["set"].(json.Object); ok {
		for key, v in set {
			found := false
			for p in l.params do if p.name == key {
				found = true
				values, n := set_values(v)
				width := 1 if p.type == .Float else 2 if p.type == .Vec2 else 4
				if n != width && !(n == 1 && p.count > 0) {
					fmt.eprintfln("scene: %s: material %s: the look's %s takes %d numbers", filepath.base(path), name, key, width)
					break
				}
				for i in 0 ..< n do slots[p.offset + i] = values[i]
			}
			if !found do fmt.eprintfln("scene: %s: material %s: the look %s has no param %s", filepath.base(path), name, file, key)
		}
	}
	base := shade.linear(albedo)
	blocks[0] = {
		surface.LOOK_KIND,
		f32(k),
		scale,
		f32(hash.fnv32a(transmute([]byte)l.code) & 0xffffff), // (the far pictures' store tells looks apart by it)
	}
	blocks[1] = {base.x, base.y, base.z, 0}
	return blocks
}

// The scene's looks as the world's scene_faces_look includes them (vfx.world_source; "" if it
// has none)
looks_source :: proc(s: ^Scene, allocator := context.temp_allocator) -> string {
	if len(s.looks) == 0 do return ""
	looks := make([]vfx.WorldFunction, len(s.looks), context.temp_allocator)
	for l, i in s.looks do looks[i] = l.look
	return vfx.world_source(looks, allocator)
}
