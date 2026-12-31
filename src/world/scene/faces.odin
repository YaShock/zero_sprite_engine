// One material entry for every shape (E6, 2026-12-23): the scene file's "materials" and a house
// file's "looks" (courtyard/house/fit/house2.json, the Shapeshifter Module's) take the same keys:
//   albedo (sRGB), roughness, metallic ... (scene.odin's Material)
//   surface   a library surface (shared/surface): its name, or its .json from the file's folder
//   set       the surface's keys changed
//   under     a knob's planks, the bars' wood: the material whose colour (and surface) lies under it
//   ground    the surface under it, if not under's (the bars' glass)
//   mirror    a knob on the left
//   look      a vfx look in place of a library surface, with its scale and set (looks.odin)
// The surfaces' blocks go after the materials (gpu.odin's materials_pack, a material's first block
// in its e1's bits 16..30), in one layout (shared/surface's surface_blocks), read by scene_shade
// (solid surfaces: char, rock) and shared/surface/faces.glsl (face surfaces: all the rest):
//   [0] kind (shared/surface/material.odin), the ground's kind under it (0 none), mirror (-1), 0
//   [1] the base colour (linear rgb: the "under" material's: a knob's planks, the bars' wood), the glass's haze
//   [2..] the surface's blocks, then the ground's
// A look's albedo goes over the scene's colour; a material the scene lacks takes the look's colour
// (else grey, and a warning).
package scene

import shade "../../shared/shade"
import surface "../../shared/surface"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

Material_Blocks :: struct {
	blocks: [][4]f32,
	mean:   [3]f32, // seen flat (the bounce light's rays): linear
}

@(private)
look_colour :: proc(e: json.Object) -> (c: [3]f32, ok: bool) {
	a := e["albedo"].(json.Array) or_return
	if len(a) < 3 do return
	for i in 0 ..< 3 {
		#partial switch x in a[i] {
		case json.Float:
			c[i] = f32(x)
		case json.Integer:
			c[i] = f32(x)
		case:
			return
		}
	}
	return c, true
}

@(private)
material_entry :: proc(entries: json.Object, name: string) -> json.Object {return(
		entries[name].(json.Object) or_else nil \
	)}

// A material's colour (sRGB): its entry's, else that of `from` (the scene's)
@(private)
material_colour :: proc(
	from: map[string]Material,
	entries: json.Object,
	name: string,
) -> (
	c: [3]f32,
	ok: bool,
) {
	if e := material_entry(entries, name); e != nil do if c, ok = look_colour(e); ok do return
	m := from[name] or_return
	return m.albedo, true
}

// An entry's surface file and its changes over it
@(private)
surface_read :: proc(s: ^Scene, path: string, e: json.Object) -> (data, set: []byte, ok: bool) {
	name := e["surface"].(json.String) or_return
	file: string
	if strings.has_suffix(name, ".json") do file, _ = filepath.join({filepath.dir(path), name}, context.temp_allocator)
	else do file, _ = filepath.join({"src", "shared", "surface", strings.concatenate({name, ".json"}, context.temp_allocator)}, context.temp_allocator)
	noted(s, file)
	err: os.Error
	data, err = os.read_entire_file(file, context.temp_allocator)
	if err != nil {
		fmt.eprintfln("scene: cannot read the surface %s", file)
		return
	}
	if sv, sok := e["set"].(json.Object); sok do set, _ = json.marshal(sv, allocator = context.temp_allocator)
	return data, set, true
}

// The entry `name` of the file at path (a scene's or a house's) onto the scene's materials
@(private)
material_apply :: proc(
	s: ^Scene,
	path: string,
	entries: json.Object,
	name: string,
) -> (
	surfaced: bool,
) {
	m, b, listed := material_look(s, path, entries, name, s.file.materials)
	if !listed do return
	name := strings.clone(name) // (the entries are gone before the scene)
	s.file.materials[name] = m
	if b.blocks != nil do s.surfaces[name] = b
	return b.blocks != nil
}

// What the entry `name` of the file at path makes of the material of that name in `from`, and its surface (none: no blocks);
// listed: there is one
@(private)
material_look :: proc(
	s: ^Scene,
	path: string,
	entries: json.Object,
	name: string,
	from: map[string]Material,
) -> (
	m: Material,
	b: Material_Blocks,
	listed: bool,
) {
	has: bool
	m, has = from[name]
	e := material_entry(entries, name)
	if e == nil do return m, {}, has
	listed = true
	if !has do m = Material {
		albedo    = {0.5, 0.5, 0.5},
		roughness = 0.8,
	}
	under := e["under"].(json.String) or_else name
	if c, ok := look_colour(e); ok do m.albedo = c
	else if !has {
		if uc, cok := material_colour(from, entries, under); cok && under != name { 	// a knob on its planks: their colour
			m.albedo = uc
		} else {
			fmt.eprintfln("scene: %s: material %s has no colour (scene or look): grey", filepath.base(path), name)
		}
	}
	if "look" in e { 	// a vfx look (looks.odin)
		b.blocks = look_blocks(s, path, e, name, m.albedo)
		b.mean = shade.linear(m.albedo)
		return
	}
	data, set, read := surface_read(s, path, e)
	if !read do return
	uc, known := material_colour(from, entries, under)
	if !known || under == name do uc = m.albedo
	ms := surface.material_surface(data, set, uc)
	if ms.kind == 0 {
		fmt.eprintfln(
			"scene: %s: material %s: its surface is not one NME draws (yet)",
			filepath.base(path),
			name,
		)
		return
	}
	ground := e["ground"].(json.String) or_else under
	gs: surface.Material_Surface
	if ground != name do if ge := material_entry(entries, ground); ge != nil {
		if gdata, gset, gok := surface_read(s, path, ge); gok do gs = surface.material_surface(gdata, gset, uc)
	}
	b.mean = ms.mean if ms.kind == surface.SETTS_KIND else shade.linear(m.albedo)
	b.blocks = surface.surface_blocks(ms, gs, e["mirror"].(json.Boolean) or_else false)
	return
}

// Materials of its own for each house (2026-12-27; until then a name was one material for the whole scene, so the last house read
// coloured the others): each look goes over the scene file's material, never over another house's. The same look twice is kept
// once, under the name itself; another one of that name as name@2, name@3 ...
@(private)
Own_Materials :: struct {
	materials: map[string]Material, // the scene file's, before any house's
	surfaces:  map[string]Material_Blocks,
	placed:    map[string]bool, // the scene's materials that came from houses
}

@(private)
own_materials :: proc(s: ^Scene) -> (own: Own_Materials) {
	context.allocator = context.temp_allocator
	for name, m in s.file.materials do own.materials[name] = m
	for name, b in s.surfaces do own.surfaces[name] = b
	own.placed = make(map[string]bool)
	return
}

// The scene's name for the material `name` as the file at path has it
@(private)
material_own :: proc(
	s: ^Scene,
	own: ^Own_Materials,
	path: string,
	entries: json.Object,
	name: string,
) -> (
	as: string,
	surfaced: bool,
) {
	m, b, listed := material_look(s, path, entries, name, own.materials)
	surfaced = b.blocks != nil
	if !surfaced do b = own.surfaces[name]
	if !listed do m = Material {
		albedo    = {0.8, 0, 0.8},
		roughness = 1,
	} // (magenta: missing)
	for k := 1;; k += 1 {
		as = name if k == 1 else fmt.aprintf("%s@%d", name, k)
		if as in own.placed || k == 1 && slice.contains(s.material_names[:], name) { 	// (the scene's own things wear it)
			c := s.surfaces[as]
			if s.file.materials[as] == m && c.mean == b.mean && slice.equal(c.blocks, b.blocks) do return
			continue
		}
		if k == 1 do as = strings.clone(name) // (the entries are gone before the scene)
		s.file.materials[as] = m
		if b.blocks != nil do s.surfaces[as] = b
		else do delete_key(&s.surfaces, as)
		own.placed[as] = true
		return
	}
}

// The scene file's own materials' surfaces (data: the file)
scene_surfaces :: proc(s: ^Scene, data: []byte) {
	v, err := json.parse(data, allocator = context.temp_allocator)
	if err != nil do return
	root := v.(json.Object) or_else nil
	entries := root["materials"].(json.Object) or_else nil
	for name, e in entries {
		o := e.(json.Object) or_else nil
		if o != nil && ("surface" in o || "look" in o) do material_apply(s, s.path, entries, name)
	}
}

// Whether a material wears a face surface (world's scene_faces pass)
face_material :: proc(s: ^Scene, name: string) -> bool {
	b, ok := s.surfaces[name]
	return ok && b.blocks[0].x > 10
}

// Which programs a scene's face surfaces need (each run only where there is one): the houses' (scene_faces), basalt or banners
// (scene_faces_rock), looks (scene_faces_look); and whether there is a banner
has_house_faces :: proc(s: ^Scene) -> bool {
	for _, b in s.surfaces do if b.blocks[0].x > 10 && b.blocks[0].x != surface.BASALT_KIND && b.blocks[0].x != surface.BANNER_KIND && b.blocks[0].x != surface.LOOK_KIND do return true
	return false
}
has_looks :: proc(s: ^Scene) -> bool { 	// (scene_faces_look)
	for _, b in s.surfaces do if b.blocks[0].x == surface.LOOK_KIND do return true
	return false
}
has_fieldstone :: proc(s: ^Scene) -> bool { 	// (scene_faces_stone: over the pixels scene_faces lists)
	for _, b in s.surfaces do if b.blocks[0].x == surface.FIELDSTONE_KIND do return true
	return false
}
has_basalt :: proc(s: ^Scene) -> bool {
	for _, b in s.surfaces do if b.blocks[0].x == surface.BASALT_KIND do return true
	return has_banner(s)
}
has_banner :: proc(s: ^Scene) -> bool {
	for _, b in s.surfaces do if b.blocks[0].x == surface.BANNER_KIND do return true
	return false
}

// The banner material `name` with this sign: made once
banner_material :: proc(s: ^Scene, name: string, sign: int) -> string {
	own := fmt.aprintf("%s~%d", name, sign)
	if own in s.file.materials do return own
	s.file.materials[own] = s.file.materials[name]
	if b, ok := s.surfaces[name]; ok && b.blocks[0].x == surface.BANNER_KIND {
		blocks := make([][4]f32, len(b.blocks))
		copy(blocks, b.blocks)
		blocks[2].x = f32(sign)
		s.surfaces[own] = {blocks, b.mean}
	}
	return own
}

// Whether a material is glass one sees through, or bars over it
glass_material :: proc(s: ^Scene, name: string) -> bool {
	b, ok := s.surfaces[name]
	return ok && (b.blocks[0].x == 15 || b.blocks[0].x == 14 && b.blocks[0].y == 15)
}

// The planks material `name` for a frame's single members (its pattern had drawn a frame's joints on one
// board: planks.glsl's `frame`): made once
FRAME_MEMBER :: "~member"
frame_member :: proc(s: ^Scene, name: string) -> string {
	member := fmt.aprintf("%s%s", name, FRAME_MEMBER)
	if member in s.file.materials do return member
	s.file.materials[member] = s.file.materials[name]
	if b, ok := s.surfaces[name]; ok {
		blocks := make([][4]f32, len(b.blocks))
		copy(blocks, b.blocks)
		if blocks[0].x == 13 && len(blocks) >= 6 do blocks[5] = {}
		s.surfaces[member] = {blocks, b.mean}
	}
	return member
}

// What one pane of the scene's window glass lets through (linear rgb; its leads' share taken off); 0: no glass
glass_through :: proc(s: ^Scene) -> [3]f32 {
	LEADS :: 0.87
	for _, b in s.surfaces {
		if b.blocks[0].x == 15 do return b.blocks[2].xyz * LEADS
		if b.blocks[0].x == 14 && b.blocks[0].y == 15 do return b.blocks[4].xyz * LEADS // (after the bars' two)
	}
	return {}
}

// The scene's names for a house's materials (used), with the looks of its file at house_path
house_looks :: proc(
	s: ^Scene,
	own: ^Own_Materials,
	house_path: string,
	used: []string,
) -> []string {
	names := slice.clone(used)
	looks: json.Object
	if data, err := os.read_entire_file(house_path, context.temp_allocator); err == nil {
		if v, perr := json.parse(data, allocator = context.temp_allocator); perr == nil {
			root := v.(json.Object) or_else nil
			looks = root["looks"].(json.Object) or_else nil
		}
	}
	surfaced, apart := 0, 0
	for &name in names {
		as, has := material_own(s, own, house_path, looks, name)
		if has do surfaced += 1
		if as != name do apart += 1
		name = as
	}
	if looks != nil do fmt.printfln("scene: %s: %d materials with their looks' surfaces, %d of its own beside others of the same name", filepath.base(house_path), surfaced, apart)
	return names
}
