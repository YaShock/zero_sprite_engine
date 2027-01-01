// One material on any shape (NME's E6, 2026-12-23): a library surface's file (its "pattern" says
// which) and a material's own changes over it, packed into one layout for every surface:
//   [0] kind (surface_kind), then the engine's own (NME: src/engine/world/scene/faces.odin)
//   [1] the surface's base colour (linear rgb), a glass's haze
//   [2..] the surface's struct, vec4 by vec4 (its own Odin pack)
package surface

import "core:encoding/json"

Material_Surface :: struct {
	kind:   f32, // 0: none known
	base:   [3]f32, // the colour it varies (linear)
	mean:   [3]f32, // seen flat, from afar and by the bounce light (linear)
	haze:   f32, // glass: the share of the light through it that is scattered
	blocks: [dynamic][4]f32, // from [2] on (temp allocator)
}

SETTS_KIND :: 19

// A material whose surface is a vfx look (the world's scene_faces_look; a scene material's
// "look", src/engine/world/scene/looks.odin), its blocks:
//   [0] LOOK_KIND, the look's number (scene.looks), look units a metre, a hash of its code
//   [1] the material's colour (linear rgb), which the look's colour goes over by its alpha
//   [2..] the look's slots (vfx.world_function's defaults, with the material's "set" over them)
LOOK_KIND :: 30

// 1, 2, 3: solid surfaces (cut from a block: any shape, by the place in it); from 11 on: face surfaces
// (laid on a face; a round shape's side unrolled into one)
surface_kind :: proc(pattern: string) -> f32 {
	switch pattern {
	case "char":
		return 1
	case "rock":
		return 2
	case "portal":
		return 3
	case "end_grain":
		return 11
	case "knob":
		return 12
	case "planks":
		return 13
	case "bars":
		return 14
	case "glass":
		return 15
	case "stones":
		return 16
	case "limewash":
		return 17
	case "shingles":
		return 18
	case "setts":
		return SETTS_KIND
	case "basalt":
		return BASALT_KIND
	case "banner":
		return BANNER_KIND
	case "fieldstone":
		return FIELDSTONE_KIND
	}
	return 0
}

@(private)
blocks_of :: proc(data, set: []byte, def: $P, pack: proc(_: P) -> $K, b: ^[dynamic][4]f32) {
	p := def
	_ = json.unmarshal(data, &p)
	if set != nil do _ = json.unmarshal(set, &p)
	k := pack(p)
	append(b, ..(cast([^][4]f32)&k)[:size_of(K) / 16])
}

// data: the surface's file; set: the material's changes over it (JSON or nil); albedo: the
// material's colour (sRGB)
material_surface :: proc(data, set: []byte, albedo: [3]f32) -> (m: Material_Surface) {
	pattern := pattern_of(data)
	m.kind = surface_kind(pattern)
	m.base = {srgb(albedo.x), srgb(albedo.y), srgb(albedo.z)}
	m.mean = m.base
	m.blocks = make([dynamic][4]f32, context.temp_allocator)
	b := &m.blocks
	switch pattern {
	case "char":
		blocks_of(data, set, Char_Params{}, char_pack, b)
	case "rock":
		blocks_of(data, set, Rock_Params{}, rock_pack, b)
	case "portal":
		blocks_of(data, set, Portal_Params{}, portal_pack, b)
	case "fieldstone":
		blocks_of(data, set, FieldStone_Params{}, fieldstone_pack, b)
	case "end_grain":
		blocks_of(data, set, END_GRAIN_DEFAULT, end_grain_pack, b)
	case "knob":
		blocks_of(data, set, KNOB_DEFAULT, knob_pack, b)
	case "planks":
		blocks_of(data, set, PLANKS_DEFAULT, planks_pack, b)
	case "bars":
		blocks_of(data, set, BARS_DEFAULT, bars_pack, b)
	case "glass":
		p := GLASS_DEFAULT
		_ = json.unmarshal(data, &p)
		if set != nil do _ = json.unmarshal(set, &p)
		m.haze = p.haze
		k := glass_pack(p)
		append(b, ..(cast([^][4]f32)&k)[:size_of(Glass) / 16])
	case "stones":
		blocks_of(data, set, STONES_DEFAULT, stones_pack, b)
	case "limewash":
		blocks_of(data, set, LIMEWASH_DEFAULT, limewash_pack, b)
	case "shingles":
		blocks_of(data, set, SHINGLES_DEFAULT, shingles_pack, b)
	case "basalt":
		blocks_of(data, set, BASALT_DEFAULT, basalt_pack, b)
	case "banner":
		blocks_of(data, set, BANNER_DEFAULT, banner_pack, b)
	case "setts":
		// (its own albedo, if it gives one, over the material's)
		p := SETTS_DEFAULT
		_ = json.unmarshal(data, &p)
		if set != nil do _ = json.unmarshal(set, &p)
		if p.albedo != {} do m.base = {srgb(p.albedo.x), srgb(p.albedo.y), srgb(p.albedo.z)}
		m.mean = setts_mean(p, m.base)
		k := setts_pack(p, m.base)
		append(b, ..(cast([^][4]f32)&k)[:size_of(Setts) / 16])
	}
	return
}

// A material's numbers as the engines read them (faces.glsl's SURFACE_BLOCK; the world's
// materials buffer, a look's param array for vfx.library_surface): its surface ms, with the
// surface `under` it (a knob's planks, the bars' glass; kind 0: none), and whether a knob is on
// the left. Laid out as faces.glsl says:
//   [0] kind, under's kind, mirror (-1 or 1), 0
//   [1] the colour under it (ms.base, linear), the glass's haze
//   [2..] ms's blocks, then under's
surface_blocks :: proc(
	ms: Material_Surface,
	under: Material_Surface = {},
	mirror := false,
	allocator := context.allocator,
) -> [][4]f32 {
	b := make([][4]f32, 2 + len(ms.blocks) + len(under.blocks), allocator)
	b[0] = {ms.kind, under.kind, -1 if mirror else 1, 0}
	b[1] = {ms.base.x, ms.base.y, ms.base.z, max(ms.haze, under.haze)}
	copy(b[2:], ms.blocks[:])
	copy(b[2 + len(ms.blocks):], under.blocks[:])
	return b
}

// Whether a surface kind is drawn on a face (faces.glsl: kinds 11 to 19)
is_face_kind :: proc(kind: f32) -> bool {return kind > 10.5 && kind < 19.5}
