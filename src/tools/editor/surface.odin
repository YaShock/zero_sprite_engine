package main

// Surface files: the editor opened on a face surface of the shared library (src/engine/surface/
// *.json: planks, setts, stones, shingles, ...) shows it on a box through vfx.library_surface, the
// same GLSL the 3D world draws its faces with (src/engine/surface/faces.glsl), so what is edited
// here is what the world shows. The JSON is the text: typing in it, or dragging the slider of one
// of its numbers (which writes the number into the text), updates the box; ctrl+s saves the file,
// which the world reads at its next start (or reload). The color slider is the material's color,
// which a scene gives (the setts' own albedo, if the file has one, goes over it; under a knob and
// bars it is the wood's).

import eng "../../engine"
import surface "../../engine/surface"
import fx "../../engine/vfx"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"

SURFACE_DIR :: #directory + "/../../../assets/surfaces"
SURFACE_LOOK_SIZE :: [2]f32{520, 520}
SURFACE_BOX :: [4]f32{0.7, 0.45, 0.55, 0} // half sizes of the box it is shown on (m)
SURFACE_ARRAY :: "surface" // the look's param array of the material's blocks
SURFACE_SUN :: [3]f32{0.45, 0.75, -0.5}
SURFACE_ORBIT :: [2]f32{-0.65, 0.4} // the orbit camera's start: around y and up (radians)
SURFACE_DISTANCE :: 2.6 // m

// The color each kind is shown in until the slider changes it (sRGB): the scenes' usual one
@(private = "file")
surface_color :: proc(kind: int) -> [4]f32 {
	switch kind {
	case 11, 13:
		return {0.55, 0.38, 0.24, 1} // wood
	case 12, 14:
		return {0.42, 0.3, 0.2, 1} // the wood under a knob (its own color is in its blocks), the bars' wood
	case 15:
		return {0.6, 0.7, 0.7, 1}
	case 16:
		return {0.55, 0.53, 0.5, 1}
	case 17:
		return {0.86, 0.84, 0.78, 1}
	case 18:
		return {0.62, 0.3, 0.2, 1}
	}
	return {0.46, 0.44, 0.41, 1}
}

// The surface under a knob (planks) or the bars (glass), as the houses have them
@(private = "file")
surface_under :: proc(kind: int) -> string {
	switch kind {
	case 12:
		return "planks"
	case 14:
		return "glass"
	}
	return ""
}

is_surface_file :: proc(path: string) -> bool {
	return strings.has_suffix(path, ".json")
}

// The material's blocks from the text and the color param, as the world packs them
// (surface_blocks); ok false if the text isn't a face surface's JSON
@(private = "file")
surface_values :: proc(
	text: string,
	color: [4]f32,
) -> (
	values: []f32,
	kind, under: int,
	err: string,
	ok: bool,
) {
	data := transmute([]byte)text
	if _, perr := json.parse(data, allocator = context.temp_allocator); perr != nil {
		return nil, 0, 0, fmt.tprintf("not valid JSON: %v", perr), false
	}
	pattern := surface.pattern_of(data)
	k := surface.surface_kind(pattern)
	if !surface.is_face_kind(k) {
		return nil,
			0,
			0,
			fmt.tprintf(
				"\"%s\" is not a face surface (the editor shows planks, setts, stones, shingles, limewash, glass, bars, knob and end_grain)",
				pattern,
			),
			false
	}
	ms := surface.material_surface(data, nil, color.rgb)
	us: surface.Material_Surface
	if name := surface_under(int(k)); name != "" {
		path := fmt.tprintf("%s/%s.json", SURFACE_DIR, name)
		if under_data, rerr := os.read_entire_file(path, context.temp_allocator); rerr == nil {
			us = surface.material_surface(under_data, nil, color.rgb)
		}
	}
	blocks := surface.surface_blocks(ms, us, false, context.temp_allocator)
	return (cast([^]f32)raw_data(blocks))[:len(blocks) * 4], int(k), int(us.kind), "", true
}

// The look that shows a surface of kind `kind` (`under` under it) whose blocks are `count`
// values: a box seen through the orbit camera, the surface on its faces, lit by a sun and the
// sky; the color param is sRGB
surface_look :: proc(kind, under, count: int) -> ^fx.Node {
	origin, dir, pix := fx.camera_origin(), fx.camera_dir(), fx.camera_pixel()
	size := SURFACE_BOX
	hit := fx.march(fx.sd_box3(fx.point3(), size), origin, dir, 2, pix, 64)
	t := fx.swizzle(hit, "x")
	pos := fx.add(origin, fx.mul(dir, t))
	// The face's exact normal: the axis along which the point is farthest out, for its size
	a := fx.div(fx.abs(pos), [4]f32{size.x, size.y, size.z, 1})
	ax, ay, az := fx.swizzle(a, "x"), fx.swizzle(a, "y"), fx.swizzle(a, "z")
	mx := fx.step(fx.max(ay, az), ax)
	my := fx.mul(fx.step(fx.max(ax, az), ay), fx.sub(1, mx))
	mz := fx.sub(fx.sub(1, mx), my)
	side :: proc(v: ^fx.Node, c: string) -> ^fx.Node {
		return fx.sub(fx.mul(fx.step(0, fx.swizzle(v, c)), 2), 1)
	}
	n := fx.rgba(
		fx.mul(mx, side(pos, "x")),
		fx.mul(my, side(pos, "y")),
		fx.mul(mz, side(pos, "z")),
		0,
	)
	sun3 :=
		SURFACE_SUN /
		math.sqrt(
			SURFACE_SUN.x * SURFACE_SUN.x +
			SURFACE_SUN.y * SURFACE_SUN.y +
			SURFACE_SUN.z * SURFACE_SUN.z,
		)
	sun := [4]f32{sun3.x, sun3.y, sun3.z, 0}
	view := fx.neg(dir)
	base := fx.pow(fx.param("color", surface_color(kind)), 2.2)
	s := fx.library_surface(
		kind,
		fx.param_array(SURFACE_ARRAY, count),
		base,
		pos,
		n,
		size,
		sun,
		view,
		fx.surface_pixel(t, n, dir),
		7,
		under,
	)
	albedo, rough := s.color, fx.swizzle(s.color, "w")
	nb := s.normal
	// The sun on the relief (not on bumps of a face turned away from it), the sky from above
	lit := fx.mul(
		fx.mul(fx.saturate(fx.dot(nb, sun)), fx.swizzle(nb, "w")),
		fx.smoothstep(0, 0.05, fx.dot(n, sun)),
	)
	sky := fx.add(0.3, fx.mul(fx.swizzle(nb, "y"), 0.12))
	half := fx.add(sun, view)
	h := fx.div(half, fx.length(half))
	r2 := fx.mul(rough, rough)
	shine := fx.div(2, fx.max(fx.mul(r2, r2), 0.002))
	spec := fx.mul(
		fx.mul(fx.pow(fx.saturate(fx.dot(nb, h)), fx.min(shine, 2000)), lit),
		fx.mul(fx.sub(1, rough), 0.6),
	)
	light := fx.add(
		fx.add(fx.mul(albedo, fx.add(sky, fx.mul(lit, 2.6))), spec),
		fx.mul(s.through, [4]f32{0.55, 0.68, 0.85, 0}),
	)
	shown := fx.pow(fx.saturate(light), 1 / 2.2)
	return fx.mask(
		fx.rgba(fx.swizzle(shown, "x"), fx.swizzle(shown, "y"), fx.swizzle(shown, "z")),
		fx.swizzle(hit, "y"),
	)
}

// recompile for a surface file: the look again if the kind or the length of its blocks changed,
// then its blocks and the sliders of the file's numbers
surface_recompile :: proc() {
	text := editor_text(&app.editor)
	values, kind, under, err, ok := surface_values(text, surface_param_color())
	if !ok {
		set_owned(&app.error, err)
		app.error_line = 0
		return
	}
	key := [3]int{kind, under, len(values)}
	if !app.has_look || key != app.surface_key {
		look := surface_look(kind, under, len(values))
		start := time.tick_now()
		m, glsl_err, compiled := eng.try_make_material(look, "editor")
		app.compile_ms = time.duration_milliseconds(time.tick_diff(start, time.tick_now()))
		if !compiled {
			set_owned(&app.error, "the driver rejected the generated GLSL (see the GLSL tab)")
			set_owned(&app.glsl, glsl_err)
			app.error_line = 0
			return
		}
		if app.has_look {
			eng.delete_material(app.material)
		}
		app.material, app.has_look, app.surface_key = m, true, key
		app.look_size, app.pad, app.lifetime = SURFACE_LOOK_SIZE, 0, 0
		set_owned(&app.glsl, eng.material_source(m))
		app.is_3d = true
	}
	set_owned(&app.error, "")
	app.error_line = 0
	eng.set_material_param_array(&app.material, SURFACE_ARRAY, values)
	surface_params(text, kind)
	app.nodes = len(app.params)
	apply_params()
}

// Packs the blocks again after a slider moved (the color, or a number the slider wrote)
surface_repack :: proc() {
	values, _, _, _, ok := surface_values(editor_text(&app.editor), surface_param_color())
	if ok && app.has_look {
		eng.set_material_param_array(&app.material, SURFACE_ARRAY, values)
	}
}

@(private = "file")
surface_param_color :: proc() -> [4]f32 {
	for p in app.params {
		if !p.json && p.spec.name == "color" do return p.value
	}
	return surface_color(app.surface_key.x)
}

// The sliders: the color, then each number at the top of the file, in its order; a number's
// range is three times its value (from the first time it was seen, so dragging doesn't move it)
@(private = "file")
surface_params :: proc(text: string, kind: int) {
	next := make([dynamic]ParamState)
	color := ParamState {
		spec = {name = "color", type = .Vec4, default = surface_color(kind), min = 0, max = 1},
		value = surface_color(kind),
	}
	for old in app.params {
		if !old.json && old.spec.name == "color" do color.value = old.value
	}
	color.spec.name = strings.clone("color")
	append(&next, color)
	for number in json_numbers(text) {
		v := number.value
		state := ParamState {
			spec = {
				name = number.key,
				type = .Float,
				default = v,
				min = 3 * v if v < 0 else 0,
				max = 3 * v if v > 0 else (1 if v == 0 else 0),
			},
			value = v,
			json = true,
		}
		for old in app.params {
			if old.json && old.spec.name == number.key {
				state.spec.min, state.spec.max = old.spec.min, old.spec.max
			}
		}
		state.spec.name = strings.clone(number.key)
		append(&next, state)
	}
	for old in app.params {
		delete(old.spec.name)
	}
	delete(app.params)
	app.params = next
}

// A slider of the file's number `key` moved: the number in the text becomes `value`
surface_number_changed :: proc(key: string, value: f32) {
	text := editor_text(&app.editor)
	for number in json_numbers(text) {
		if number.key != key do continue
		s := fmt.tprintf("%.4g", value)
		e := &app.editor
		old_len := number.to - number.from
		remove_range(&e.text, number.from, number.to)
		inject_at(&e.text, number.from, ..transmute([]u8)s)
		shift := len(s) - old_len
		if e.cursor > number.from do e.cursor = max(e.cursor + shift, number.from)
		if e.anchor > number.from do e.anchor = max(e.anchor + shift, number.from)
		app.modified = true
		surface_repack()
		return
	}
}

JsonNumber :: struct {
	key:      string, // a slice of the text
	value:    f32,
	from, to: int, // the number's bytes in the text
}

// The numbers at the top level of a JSON object, with where they are in the text (the surfaces'
// files are flat: an object of numbers, strings and arrays)
json_numbers :: proc(text: string) -> []JsonNumber {
	out := make([dynamic]JsonNumber, context.temp_allocator)
	depth := 0
	i := 0
	for i < len(text) {
		c := text[i]
		switch c {
		case '{', '[':
			depth += 1
			i += 1
		case '}', ']':
			depth -= 1
			i += 1
		case '"':
			// A string; at the top level followed by ':' a key
			j := i + 1
			for j < len(text) && text[j] != '"' {
				if text[j] == '\\' do j += 1
				j += 1
			}
			key := text[i + 1:min(j, len(text))]
			i = j + 1
			if depth != 1 do continue
			k := i
			for k < len(text) && (text[k] == ' ' || text[k] == '\t' || text[k] == '\n' || text[k] == '\r') do k += 1
			if k >= len(text) || text[k] != ':' do continue
			k += 1
			for k < len(text) && (text[k] == ' ' || text[k] == '\t' || text[k] == '\n' || text[k] == '\r') do k += 1
			start := k
			for k < len(text) && strings.contains_rune("+-0123456789.eE", rune(text[k])) do k += 1
			if k > start {
				if v, vok := strconv.parse_f32(text[start:k]); vok {
					append(&out, JsonNumber{key, v, start, k})
				}
				i = k
			}
		case:
			i += 1
		}
	}
	return out[:]
}

// The face surfaces' files (for --check): every JSON in assets/surfaces whose pattern is drawn
// on faces
surface_files :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	entries, err := os.read_directory_by_path(SURFACE_DIR, -1, context.temp_allocator)
	if err != nil do return nil
	for entry in entries {
		if !strings.has_suffix(entry.name, ".json") do continue
		data, rerr := os.read_entire_file(entry.fullpath, context.temp_allocator)
		if rerr != nil do continue
		if surface.is_face_kind(surface.surface_kind(surface.pattern_of(data))) {
			append(&out, entry.fullpath)
		}
	}
	return out[:]
}

// Compiles the look of every face surface's file (--check); true if all of them compile
check_surfaces :: proc() -> bool {
	all_ok := true
	for path in surface_files() {
		data, _ := os.read_entire_file(path, context.temp_allocator)
		values, kind, under, err, ok := surface_values(string(data), surface_color(0))
		if !ok {
			fmt.eprintf("FAIL %s: %s\n", filepath.base(path), err)
			all_ok = false
			continue
		}
		m, glsl_err, compiled := eng.try_make_material(
			surface_look(kind, under, len(values)),
			filepath.base(path),
		)
		if !compiled {
			fmt.eprintf("FAIL %s: generated GLSL rejected\n%s\n", filepath.base(path), glsl_err)
			all_ok = false
			continue
		}
		fmt.printf("ok   %-16s kind %d, %d values\n", filepath.base(path), kind, len(values))
		eng.delete_material(m)
	}
	return all_ok
}
