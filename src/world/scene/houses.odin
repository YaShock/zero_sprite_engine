// A house laid once and kept (WORLD_IN_PIECES.md, stage 4): its file read, its variant chosen, its stones, bricks and tiles laid takes
// 0.1 to 1.4 s and some hundred MB meanwhile; the finished house is a few MB in the store (engine/store.odin), read in some ms. Kept
// under its file's content, its seed and amount, and the code that lays it, so a change to any of these lays it anew.
package scene

import "../../shared/gen"
import sh "../../shared/shape"
import eng "../gpu"
import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:strings"

// The code that lays houses, all of it: whatever changes there changes the key by itself
@(private = "file")
LAID_BY := [?][]runtime.Load_Directory_File {
	#load_directory("../../shared/gen"),
	#load_directory("../../shared/shape"),
}
@(private = "file")
KEPT_BY := [?]u64{#load_hash("houses.odin", "fnv64a"), #load_hash("../gpu/pack.odin", "fnv64a")}

@(private = "file")
code_hash :: proc() -> u128 {
	@(static) hash: u128
	if hash == 0 {
		b := make([dynamic]byte)
		defer delete(b)
		for dir in LAID_BY do for f in dir do if strings.has_suffix(f.name, ".odin") {
			append(&b, f.name)
			append(&b, ..f.data)
		}
		for &k in KEPT_BY do append(&b, ..mem.ptr_to_bytes(&k))
		hash = eng.store_key(b[:])
	}
	return hash
}

// The house of that file, seed and amount, all in room of its own: gone with it (house_done)
@(private)
house_read :: proc(
	path: string,
	seed: u32,
	amount: f32,
	room: ^virtual.Arena,
) -> (
	p: gen.House_Params,
	ok: bool,
) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	context.allocator = virtual.arena_allocator(room)
	file, err := os.read_entire_file(path, context.allocator)
	if err != nil do return
	Made_From :: struct {
		code:   u128,
		file:   u128,
		seed:   u32,
		amount: f32,
	}
	from := Made_From{code_hash(), eng.store_key(file), seed, amount}
	key := eng.store_key(mem.ptr_to_bytes(&from))
	name := fmt.tprintf("house-%s#%d", filepath.stem(path), seed)
	if data, _, kept := eng.store_read(name, key); kept {
		at := 0
		if eng.unpack(data, &at, p) && at == len(data) do return p, true
		p = {}
	}
	p = gen.house_load(path) or_return
	if amount > 0 do p, _ = gen.house_mutate(p, seed, amount)
	p.source, p.variants, p.picked = nil, nil, nil // (chosen)
	b := make([dynamic]byte)
	eng.pack(&b, p)
	eng.store_write(name, key, b[:])
	return p, true
}

// Shapes out of a house's own room into the scene's, their planes in one piece
@(private)
shapes_keep :: proc(from: []sh.Shape) -> [dynamic]sh.Shape {
	out := make([dynamic]sh.Shape, len(from))
	n_planes, n_inner, n_bones := 0, 0, 0
	for s in from do n_planes, n_inner, n_bones = n_planes + len(s.planes), n_inner + len(s.inner), n_bones + len(s.bones)
	planes, inner, bones :=
		make([][4]f32, n_planes), make([]bool, n_inner), make([][4]f32, n_bones)
	take :: proc(rest: ^[]$T, from: []T) -> []T {
		if len(from) == 0 do return nil
		own := rest[:len(from)]
		copy(own, from)
		rest^ = rest[len(from):]
		return own
	}
	for s, i in from {
		out[i] = s
		out[i].planes, out[i].inner, out[i].bones =
			take(&planes, s.planes), take(&inner, s.inner), take(&bones, s.bones)
	}
	return out
}
