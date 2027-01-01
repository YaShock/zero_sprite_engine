// The far pictures kept on the disk between starts (WORLD_IN_PIECES.md, stage 3): an object's are made once, and again when anything
// they are made from changes: its shapes, its materials, the surfaces' programs or the code that makes them.
package world

import "core:mem"
import "core:os"
import "core:slice"
import "scene"
import "shaders"
import "store"

// The code they are made by: a change to it makes them again by itself
@(private = "file")
CODE := [?]u64 {
	#load_hash("pictures.odin", "fnv64a"),
	#load_hash("picture_store.odin", "fnv64a"),
	#load_hash("picture_paint.odin", "fnv64a"),
	#load_hash("query.odin", "fnv64a"), // (shape_ray)
	#load_hash("scene/pictures.odin", "fnv64a"),
	#load_hash("scene/picture_shade.odin", "fnv64a"),
	#load_hash("scene/tree.odin", "fnv64a"),
	#load_hash("scene/gpu.odin", "fnv64a"),
}

// An object's pictures: its pieces one after another, tiles counted within them (0: nothing there)
Picture_Pack :: struct {
	kinds:   [dynamic]Picture_Kind,
	tiles:   [dynamic]u32,
	depths:  [dynamic]u16,
	squares: [dynamic][2]u32,
}

@(private)
pack_delete :: proc(p: ^Picture_Pack) {
	delete(p.kinds)
	delete(p.tiles)
	delete(p.depths)
	delete(p.squares)
	p^ = {}
}

// What an object's pictures are made from. number: the copy they are painted from
@(private)
picture_key :: proc(w: ^World, proto: ^scene.Prototype, number: u32) -> u128 {
	b := make([dynamic]byte, 0, len(proto.shapes) * 256, context.allocator)
	defer delete(b)
	put :: proc(b: ^[dynamic]byte, v: $T) {
		v := v
		append(b, ..mem.ptr_to_bytes(&v))
	}
	for c in CODE do put(&b, c)
	for file in ([]string{"scene_faces.spv", "scene_faces_stone.spv"}) {
		program := shaders.spirv(file)
		put(&b, len(program))
		append(&b, ..program)
	}
	put(&b, [2][3]f32{proto.lo, proto.hi})
	put(&b, [2]int{proto.traced, proto.lit})
	stones := false
	numbers := make(map[int]u32, context.temp_allocator) // the scene's number of a material: another in every scene
	for s in proto.shapes {
		own, known := numbers[s.material]
		if !known {
			own = u32(len(numbers))
			numbers[s.material] = own
			if s.material < len(w.s.material_names) {
				name := w.s.material_names[s.material]
				m, listed := w.s.file.materials[name]
				put(&b, [4]bool{true, listed, m.no_specular, scene.glass_material(&w.s, name)})
				put(
					&b,
					[12]f32 {
						m.albedo.x,
						m.albedo.y,
						m.albedo.z,
						m.roughness,
						m.metallic,
						m.ior,
						m.emission.x,
						m.emission.y,
						m.emission.z,
						m.emission_strength,
						m.light_strength,
						0,
					},
				)
				if look, ok := w.s.surfaces[name]; ok {
					put(&b, look.mean)
					append(&b, ..slice.to_bytes(look.blocks))
					stones ||= look.blocks[0].x == 22
				}
			}
		}
		plain := s
		plain.material, plain.core = 0, 0
		put(&b, scene.shape_pack(plain, 0, own))
		put(&b, [2]bool{s.fine, s.relief})
		append(&b, ..slice.to_bytes(s.planes))
		append(&b, ..slice.to_bytes(s.bones))
	}
	if stones do put(&b, number) // (each copy's stones are split in their own way: scene_faces_stone's seed)
	return store.key_of(b[:])
}

@(private)
pack_read :: proc(name: string, key: u128, n: int, p: ^Picture_Pack) -> bool {
	data, whole, ok := store.read(name, key)
	if !ok do return false
	defer delete(whole)
	counts: [4]int
	if len(data) < size_of(counts) do return false
	mem.copy(&counts, raw_data(data), size_of(counts))
	if counts[0] != n || size_of(counts) + counts[0] * size_of(Picture_Kind) + counts[1] * 4 + counts[2] * 2 + counts[3] * 8 != len(data) do return false
	at := size_of(counts)
	take :: proc(data: []byte, at: ^int, n: int, out: ^[dynamic]$T) {
		resize(out, n)
		copy(slice.to_bytes(out[:]), data[at^:])
		at^ += n * size_of(T)
	}
	take(data, &at, counts[0], &p.kinds)
	take(data, &at, counts[1], &p.tiles)
	take(data, &at, counts[2], &p.depths)
	take(data, &at, counts[3], &p.squares)
	return true
}

@(private)
pack_write :: proc(name: string, key: u128, p: ^Picture_Pack) {
	counts := [4]int{len(p.kinds), len(p.tiles), len(p.depths), len(p.squares)}
	data := slice.concatenate(
		[][]byte {
			mem.ptr_to_bytes(&counts),
			slice.to_bytes(p.kinds[:]),
			slice.to_bytes(p.tiles[:]),
			slice.to_bytes(p.depths[:]),
			slice.to_bytes(p.squares[:]),
		},
	)
	defer delete(data)
	store.write(name, key, data)
}
