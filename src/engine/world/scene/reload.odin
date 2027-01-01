// E8 (2026-12-24): what the live reload needs of a scene file (src/engine/world/reload.odin)
package scene

import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:strings"
import "core:time"

Read_File :: struct {
	path:  string,
	saved: time.Time, // as it was read
}

// A file the scene was read from, kept for the watch (each once)
@(private)
noted :: proc(s: ^Scene, path: string) {
	for r in s.reads do if r.path == path do return
	saved, _ := os.modification_time_by_path(path) // (before it is read: a save while the scene loads is seen after)
	append(&s.reads, Read_File{strings.clone(path), saved})
}

// What is wrong with a JSON file as text, with its line ("": nothing; temp allocator). By the
// library's validator: its parser frees what it had with another allocator than it took it from when
// a file has a mistake (core/encoding/json/parser.odin's destroy_value), a crash with the temp allocator.
json_error :: proc(path: string) -> string {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return fmt.tprintf("%s: cannot be read", path)
	p := json.make_parser(data, allocator = context.temp_allocator)
	if json.validate_value(&p) && p.curr_token.kind == .EOF do return ""
	return fmt.tprintf(
		"%s: a mistake near line %d, at \"%s\"",
		path,
		p.curr_token.pos.line,
		p.curr_token.text,
	)
}

// A scene file's content but its look and fog (those change without a reload): equal sums, equal scenes
rest_sum :: proc(data: []byte) -> u64 {
	if !json.is_valid(data) do return 0
	v, jerr := json.parse(data, allocator = context.temp_allocator)
	if jerr != nil do return 0
	root, ok := v.(json.Object)
	if !ok do return 0
	delete_key(&root, "look")
	delete_key(&root, "fog")
	out, merr := json.marshal(root, {sort_maps_by_key = true}, context.temp_allocator)
	if merr != nil do return 0
	return hash.fnv64a(out)
}

// Whether the fixed-size tables hold the scene ("": they do; else which one doesn't): their
// makers stop the program, a reload must not
over_limits :: proc(s: ^Scene) -> string {
	if n := len(s.instances); n > MAX_INSTANCES do return fmt.tprintf("%d objects, room for %d", n, MAX_INSTANCES)
	if n := len(s.protos); n > LIT_GRIDS do return fmt.tprintf("%d kinds of objects, room for %d", n, LIT_GRIDS)
	if n := len(s.protos[0].shapes); n > WORLD_ROOM do return fmt.tprintf("%d boxes and props, room for %d", n, WORLD_ROOM)
	if n := len(s.material_names); n >= MAX_MATERIALS do return fmt.tprintf("%d materials, room for %d", n, MAX_MATERIALS)
	blocks := 2 * len(s.material_names) + 3 // (and the far objects': materials_pack)
	for name in s.material_names do if sd, ok := s.surfaces[name]; ok do blocks += len(sd.blocks)
	if blocks > MATERIAL_BLOCKS do return fmt.tprintf("too many materials and surfaces (%d of %d blocks)", blocks, MATERIAL_BLOCKS)
	return ""
}
