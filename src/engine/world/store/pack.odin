// Any value of plain data, strings, slices and structs of these as bytes, and back (for the store: store.odin). Read back it lies in
// the bytes themselves where it can: keep them as long as it. A pointer or a map is not kept: it must be empty.
package store

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:reflect"

pack :: proc(b: ^[dynamic]byte, v: any) {
	ti := runtime.type_info_base(type_info_of(v.id))
	if is_plain(ti) {
		append(b, ..mem.byte_slice(v.data, ti.size))
		return
	}
	#partial switch t in ti.variant {
	case ^runtime.Type_Info_String:
		s := (^string)(v.data)^
		n := len(s)
		append(b, ..mem.ptr_to_bytes(&n))
		append(b, ..transmute([]byte)s)
	case ^runtime.Type_Info_Slice:
		s := (^runtime.Raw_Slice)(v.data)^
		append(b, ..mem.ptr_to_bytes(&s.len))
		if is_plain(runtime.type_info_base(t.elem)) {
			for len(b) % 16 != 0 do append(b, 0)
			append(b, ..mem.byte_slice(s.data, s.len * t.elem_size))
		} else do for i in 0 ..< s.len do pack(b, any{rawptr(uintptr(s.data) + uintptr(i * t.elem_size)), t.elem.id})
	case ^runtime.Type_Info_Struct:
		for i in 0 ..< t.field_count do pack(b, any{rawptr(uintptr(v.data) + t.offsets[i]), t.types[i].id})
	case ^runtime.Type_Info_Array:
		for i in 0 ..< t.count do pack(b, any{rawptr(uintptr(v.data) + uintptr(i * t.elem_size)), t.elem.id})
	case ^runtime.Type_Info_Pointer:
		assert((^rawptr)(v.data)^ == nil, "pack: a pointer")
	case ^runtime.Type_Info_Map:
		assert((^runtime.Raw_Map)(v.data).len == 0, "pack: a map with something in it")
	case:
		fmt.panicf("pack: cannot keep a %v", v.id)
	}
}

// false: the bytes end too early
unpack :: proc(data: []byte, at: ^int, v: any, allocator := context.allocator) -> bool {
	ti := runtime.type_info_base(type_info_of(v.id))
	length :: proc(data: []byte, at: ^int) -> (n: int, ok: bool) {
		if at^ + size_of(int) > len(data) do return
		mem.copy(&n, &data[at^], size_of(int))
		at^ += size_of(int)
		return n, n >= 0
	}
	if is_plain(ti) {
		if at^ + ti.size > len(data) do return false
		if ti.size > 0 do mem.copy(v.data, &data[at^], ti.size)
		at^ += ti.size
		return true
	}
	#partial switch t in ti.variant {
	case ^runtime.Type_Info_String:
		n := length(data, at) or_return
		if n > len(data) - at^ do return false
		(^string)(v.data)^ = string(data[at^:][:n])
		at^ += n
	case ^runtime.Type_Info_Slice:
		n := length(data, at) or_return
		s := (^runtime.Raw_Slice)(v.data)
		s^ = {}
		if is_plain(runtime.type_info_base(t.elem)) {
			at^ = (at^ + 15) &~ 15
			if at^ > len(data) || t.elem_size > 0 && n > (len(data) - at^) / t.elem_size do return false
			if n > 0 do s^ = {raw_data(data[at^:]), n}
			at^ += n * t.elem_size
			return true
		}
		if n > len(data) - at^ do return false
		if n == 0 do return true
		room, err := mem.alloc_bytes(n * t.elem_size, max(t.elem.align, 1), allocator)
		if err != nil do return false
		s^ = {raw_data(room), n}
		for i in 0 ..< n do unpack(data, at, any{rawptr(uintptr(s.data) + uintptr(i * t.elem_size)), t.elem.id}, allocator) or_return
	case ^runtime.Type_Info_Struct:
		for i in 0 ..< t.field_count do unpack(data, at, any{rawptr(uintptr(v.data) + t.offsets[i]), t.types[i].id}, allocator) or_return
	case ^runtime.Type_Info_Array:
		for i in 0 ..< t.count do unpack(data, at, any{rawptr(uintptr(v.data) + uintptr(i * t.elem_size)), t.elem.id}, allocator) or_return
	}
	return true
}

// Nothing in it points anywhere
@(private = "file")
is_plain :: proc(ti: ^runtime.Type_Info) -> bool {
	ti := runtime.type_info_base(ti)
	#partial switch t in ti.variant {
	case ^runtime.Type_Info_Integer,
	     ^runtime.Type_Info_Float,
	     ^runtime.Type_Info_Boolean,
	     ^runtime.Type_Info_Enum,
	     ^runtime.Type_Info_Rune,
	     ^runtime.Type_Info_Matrix,
	     ^runtime.Type_Info_Bit_Set:
		return true
	case ^runtime.Type_Info_Array:
		return is_plain(t.elem)
	case ^runtime.Type_Info_Struct:
		if .raw_union in t.flags do return false
		for i in 0 ..< t.field_count do if !is_plain(t.types[i]) do return false
		return true
	}
	return false
}

_ :: reflect
