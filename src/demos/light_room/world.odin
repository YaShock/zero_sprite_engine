package main

// Light Room on the 3D world renderer (ROOM_RENDERER=world; step 8 of "Merging NME" in
// docs/3D_TRANSITION.md): scene 1, made by the same code and seed as the looks' room (the
// room, the objects, the logo, the hatch, the lamp and the flying lights), drawn by the world
// (src/engine/world) instead of as quads, to see which of the two draws it for less.
//
// The room is boxes, its floor wearing a look of its tiles (room_floor_look); the spheres,
// boxes and capsules are the world's own shapes, the other solids props whose shape is their
// solid's look (solid_shape, the function the quads march), each in a material of its first
// color; the letters are their capsules, one object each. The lamp is a light of the scene file
// (the world gives it a shadow map); the flying lights are the world's point lights, added in
// code and moved every frame (reaching as far as the world's lights do: their own range cut a
// curve into the walls), their shadows traced. What the world has no counterpart for is left
// out: the reflections in the floor, the shadows' soft edges, the haze, the bloom and the glows
// round the lights, the objects' patterns, the balloons' foil (a metal here) and the cables.
// The flood and the deep stay the looks'.
//
//   ROOM_RENDERER=world odin run src/demos/light_room
//   ROOM_RENDERER=world ROOM_GI=on ...          with the world's bounced light
//   ROOM_RENDERER=world ROOM_SHADOWS=off ...    the flying lights without shadows
//
// It writes its scene into debug/light_room/scene.json and opens that, so the world loads it
// as any scene file; the solids' and the floor's looks are given to it in code
// (scene.add_code_look). Escape quits (the world's frame_begin); the engine's settings
// (ZSE_SHOT, ZSE_FIXED_DT, ZSE_PROFILE_SECONDS, autoplay) work as for the world's demos.

import eng "../../engine"
import fx "../../engine/vfx"
import nw "../../engine/world"
import "../../engine/world/gpu"
import wscene "../../engine/world/scene"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:math/rand"
import "core:os"
import "core:strings"

WORLD_SCENE :: "debug/light_room/scene.json"
WORLD_WALL :: 0.2 // the room's walls, floor and ceiling: boxes this thick, outside the room
WORLD_LIGHT_POWER :: 18 // W of a world light per unit of a look light's intensity
WORLD_TRIM_DEPTH :: 0.01 // how far the trim along the walls stands out
WORLD_FLOOR_RISE :: 0.002 // the floor box's top over the ground's plane (which it hides)

// The world's objects made from the room's (their Ids, NO_ID where none), where each letter's
// instance was placed (its capsules' mean middle, as the world keeps a group) and the flying
// lights
World_Room :: struct {
	objects:   [dynamic]nw.Id,
	letters:   [LOGO_LETTERS]nw.Id,
	letter_at: [LOGO_LETTERS]Vec3,
	lights:    [MAX_LIGHTS]nw.Light_Id,
}

// The room's x mirrored: the world's x runs to the left of a camera looking along +z (its right
// is forward × up), the room's to the right, so everything goes into the world mirrored and
// the picture comes out as the looks draw it
mx :: proc(v: Vec3) -> Vec3 {return {-v.x, v.y, v.z}}

// sRGB of a linear color, undoing the looks' squaring (linear in looks.odin)
srgb3 :: proc(c: Vec3) -> Vec3 {return linalg.sqrt(linalg.max(c, Vec3{}))}

// A solid's shape as the world's look: solid_shape's marching distance for that kind, its
// size a param (the look's, in metres)
solid_look :: proc(kind: Solid) -> ^fx.Node {
	size := fx.param("size", [4]f32{0.3, 0.3, 0.3, 0.03})
	q := fx.mul(fx.point3(), [4]f32{-1, 1, 1, 1}) // (mirrored back: mx)
	march, _ := solid_shape(fx.to_node(f32(kind)), size, q)
	return march
}

// The floor's tiles as the world's look: two tones and the grout between them, in metres of
// the face (sRGB, as the world's looks give their albedo)
room_floor_look :: proc() -> ^fx.Node {
	uv := fx.world()
	tile := [2]f32{TILE_SIZE, TILE_SIZE}
	tone := fx.mix(FLOOR_TILE_A, FLOOR_TILE_B, fx.mul(fx.hash(fx.cell_id(uv, tile)), 0.8))
	return fx.mix(tone, GROUT, floor_grout(uv, fx.px()))
}

// Roughness of a Blinn-Phong shininess (the looks'), as the world's GGX takes it
roughness_of :: proc(shininess: f32) -> f32 {
	return math.clamp(math.sqrt(2 / (shininess + 2)), 0.05, 1)
}

// The scene file: materials, the room's boxes, the objects and letters as props
world_scene_json :: proc() -> string {
	b := strings.builder_make(context.temp_allocator)
	vec :: proc(b: ^strings.Builder, v: Vec3) {
		fmt.sbprintf(b, "[%.5f, %.5f, %.5f]", v.x, v.y, v.z)
	}
	material :: proc(
		b: ^strings.Builder,
		name: string,
		albedo: Vec3,
		roughness: f32,
		metallic: f32 = 0,
		extra := "",
	) {
		fmt.sbprintf(b, "\t\t%q: {{\"albedo\": ", name)
		vec(b, albedo)
		fmt.sbprintf(
			b,
			", \"roughness\": %.3f, \"metallic\": %.2f%s}},\n",
			roughness,
			metallic,
			extra,
		)
	}
	srgb_of :: proc(c: eng.Color) -> Vec3 {return Vec3{f32(c.r), f32(c.g), f32(c.b)} / 255}

	fmt.sbprintln(&b, "{")
	fmt.sbprintln(
		&b,
		"\t\"about\": \"Light Room's scene 1, written by Light Room (ROOM_RENDERER=world) for the world renderer\",",
	)
	fmt.sbprintln(&b, "\t\"materials\": {")
	material(
		&b,
		"floor",
		srgb_of(FLOOR_TILE_A),
		roughness_of(60),
		extra = ", \"look\": \"code:room_floor\", \"scale\": 1",
	)
	material(&b, "wall", srgb_of(WALL), roughness_of(10))
	material(&b, "trim", srgb_of(TRIM), roughness_of(10))
	material(&b, "ceiling", srgb_of(CEILING), roughness_of(10))
	material(&b, "foil", srgb_of(FOIL), 0.25, 1)
	for o, i in room.objects {
		extra := ""
		if o.emission > 0 {
			extra = fmt.tprintf(
				", \"emission\": [%.4f, %.4f, %.4f], \"emission_strength\": %.2f, \"emission_unlit\": true",
				srgb3(o.col_a).x,
				srgb3(o.col_a).y,
				srgb3(o.col_a).z,
				o.emission * 4,
			)
		}
		material(
			&b,
			fmt.tprintf("m%d", i),
			srgb3(o.col_a),
			roughness_of(o.shininess),
			extra = extra,
		)
	}
	strings.pop_rune(&b) // (the last comma)
	strings.pop_rune(&b)
	fmt.sbprintln(&b, "\n\t},")

	// (the lamps' light over the floor's area sets the eye's level: lamps_on_ground; the floor's box
	// lies just over it)
	fmt.sbprintfln(
		&b,
		"\t\"ground\": {{\"size\": [%d, %d], \"material\": \"floor\"}},",
		2 * ROOM_HALF_WIDTH,
		ROOM_DEPTH,
	)
	fmt.sbprintln(&b, "\t\"boxes\": [")
	W, H, D, T :: f32(ROOM_HALF_WIDTH), f32(ROOM_HEIGHT), f32(ROOM_DEPTH), f32(WORLD_WALL)
	boxes := [?]struct {
		name:         string,
		center, size: Vec3,
		material:     string,
	} {
		{"floor", {0, WORLD_FLOOR_RISE - T / 2, D / 2}, {2 * W, T, D}, "floor"},
		{"ceiling", {0, H + T / 2, D / 2}, {2 * W + 2 * T, T, D + 2 * T}, "ceiling"},
		{"left", {-W - T / 2, H / 2, D / 2}, {T, H + 2 * T, D + 2 * T}, "wall"},
		{"right", {W + T / 2, H / 2, D / 2}, {T, H + 2 * T, D + 2 * T}, "wall"},
		{"back", {0, H / 2, D + T / 2}, {2 * W, H + 2 * T, T}, "wall"},
		{"front", {0, H / 2, -T / 2}, {2 * W, H + 2 * T, T}, "wall"},
		{
			"trim_left",
			{-W + WORLD_TRIM_DEPTH / 2, TRIM_HEIGHT / 2, D / 2},
			{WORLD_TRIM_DEPTH, TRIM_HEIGHT, D},
			"trim",
		},
		{
			"trim_right",
			{W - WORLD_TRIM_DEPTH / 2, TRIM_HEIGHT / 2, D / 2},
			{WORLD_TRIM_DEPTH, TRIM_HEIGHT, D},
			"trim",
		},
		{
			"trim_back",
			{0, TRIM_HEIGHT / 2, D - WORLD_TRIM_DEPTH / 2},
			{2 * W, TRIM_HEIGHT, WORLD_TRIM_DEPTH},
			"trim",
		},
	}
	for x, i in boxes {
		fmt.sbprintf(&b, "\t\t{{\"name\": %q, \"center\": ", x.name)
		vec(&b, x.center)
		fmt.sbprint(&b, ", \"size\": ")
		vec(&b, x.size)
		fmt.sbprintf(&b, ", \"material\": %q}}%s\n", x.material, "," if i + 1 < len(boxes) else "")
	}
	fmt.sbprintln(&b, "\t],")

	fmt.sbprintln(&b, "\t\"props\": [")
	first := true
	for o, i in room.objects {
		if o.presence == .Deep do continue
		if !first do fmt.sbprintln(&b, ",")
		first = false
		fmt.sbprintf(&b, "\t\t{{\"name\": \"o%d\", \"material\": \"m%d\", ", i, i)
		// Spheres, boxes and capsules are the world's own shapes (met exactly; the boxes' edges
		// not rounded), the rest their solid's look. A prop keeps the turn it was placed with
		// (only capsules have one): its ends turned; the others are turned every frame
		// (world_update), from upright.
		#partial switch o.kind {
		case .Sphere:
			fmt.sbprintf(&b, "\"shape\": \"sphere\", \"radius\": %.5f, \"center\": ", o.size.x)
			vec(&b, mx(o.center))
		case .Box:
			fmt.sbprint(&b, "\"shape\": \"box\", \"center\": ")
			vec(&b, mx(o.center))
			fmt.sbprint(&b, ", \"size\": ")
			vec(&b, 2 * o.size.xyz)
		case .Capsule:
			along := Vec3{0, o.size.y, 0}
			if o.prop {
				rows := object_rows(o.axis, o.spin_phase)
				along = {rows[0].y, rows[1].y, rows[2].y} * o.size.y // (the rows' column y)
			}
			fmt.sbprintf(&b, "\"shape\": \"capsule\", \"radius\": %.5f, \"from\": ", o.size.x)
			vec(&b, mx(o.center - along))
			fmt.sbprint(&b, ", \"to\": ")
			vec(&b, mx(o.center + along))
		case:
			assert(!o.prop || o.spin_phase == 0, "a prop turned other than a capsule")
			side := 2 * o.bound + 0.02
			fmt.sbprintf(
				&b,
				"\"shape\": \"look\", \"look\": \"code:room_%v\", \"center\": ",
				o.kind,
			)
			vec(&b, mx(o.center))
			fmt.sbprintf(
				&b,
				", \"size\": [%.4f, %.4f, %.4f], \"scale\": 1, \"set\": {{\"size\": [%.5f, %.5f, %.5f, %.5f]}}",
				side,
				side,
				side,
				o.size.x,
				o.size.y,
				o.size.z,
				o.size.w,
			)
		}
		if o.emission > 0 do fmt.sbprint(&b, ", \"lights_pass\": true") // (the lamp's light is in its bulb)
		fmt.sbprint(&b, "}")
	}
	for letter, k in room.logo.letters {
		span := letter.capsules
		for c in room.logo.placed[0][span[0]:][:span[1]] {
			fmt.sbprintf(
				&b,
				",\n\t\t{{\"name\": \"letter%d\", \"shape\": \"capsule\", \"from\": ",
				k,
			)
			vec(&b, mx(c.a))
			fmt.sbprint(&b, ", \"to\": ")
			vec(&b, mx(c.b))
			fmt.sbprintf(
				&b,
				", \"radius\": %.4f, \"material\": \"foil\", \"group\": \"letter%d\"}}",
				LOGO_TUBE,
				k,
			)
		}
	}
	fmt.sbprintln(&b, "\n\t],")

	// The ceiling lamp, in the file: a light that stays, with a shadow map of its own (the
	// flying ones are added in code, world_main)
	lamp := room.lamp
	fmt.sbprint(&b, "\t\"lights\": [{\"name\": \"lamp\", \"at\": ")
	vec(&b, mx(lamp.pos))
	fmt.sbprint(&b, ", \"color\": ")
	vec(&b, srgb3(lamp.color.rgb))
	fmt.sbprintfln(&b, ", \"power\": %.2f}}],", lamp.color.a * WORLD_LIGHT_POWER)
	// Night, no sky: the room is closed, lit by its lamps only
	fmt.sbprintln(
		&b,
		"\t\"sun\": {\"to_sun\": [0.3, -0.9, 0.3], \"color\": [1, 1, 1], \"energy\": 0},",
	)
	fmt.sbprintln(&b, "\t\"ambient_occlusion\": {\"radius\": 0.5},")
	fmt.sbprintfln(
		&b,
		"\t\"global_illumination\": {{\"enabled\": %v}},",
		os.get_env("ROOM_GI", context.temp_allocator) == "on",
	)
	fmt.sbprintfln(&b, "\t\"camera\": {{\"fov_y\": %d, \"near\": 0.05, \"far\": 40}}", CAMERA_FOV)
	fmt.sbprintln(&b, "}")
	return strings.to_string(b)
}

// The world's turn (world from the object's own axes, as columns) of an object's rows
// (room to object space)
rows_turn :: proc(rows: [3]Vec3) -> (m: matrix[3, 3]f32) {
	for r in 0 ..< 3 do for c in 0 ..< 3 do m[r, c] = rows[c][r]
	return mirrored_turn(m)
}

// A turn in the room as the mirrored world has it (mx on both sides)
mirrored_turn :: proc(m: matrix[3, 3]f32) -> matrix[3, 3]f32 {
	m := m
	m[0, 1], m[0, 2], m[1, 0], m[2, 0] = -m[0, 1], -m[0, 2], -m[1, 0], -m[2, 0]
	return m
}

// The room's turn of a letter's pose: leaning round z, then turned round y
pose_turn :: proc(p: Pose) -> matrix[3, 3]f32 {
	lean := matrix[3, 3]f32{
		p.lean[0], -p.lean[1], 0,
		p.lean[1], p.lean[0], 0,
		0, 0, 1,
	}
	turn := matrix[3, 3]f32{
		p.turn[0], 0, p.turn[1],
		0, 1, 0,
		-p.turn[1], 0, p.turn[0],
	}
	return turn * lean
}

// The objects, letters and lights where they are `t` seconds into scene 1
world_update :: proc(w: ^nw.World, wr: ^World_Room, t: f32) {
	room.scene_time = t
	room.camera = camera_at(t)
	update_logo(t)
	update_objects(t)
	update_lights(t)
	for o, i in room.objects {
		if o.prop || wr.objects[i] == nw.NO_ID do continue
		nw.move_turned(w, wr.objects[i], mx(o.pos), rows_turn(o.rows))
	}
	for letter, k in room.logo.letters {
		pose := letter_pose(letter, t)
		turn := pose_turn(pose)
		at := pose.pivot + pose.lift + turn * (wr.letter_at[k] - pose.pivot)
		nw.move_turned(w, wr.letters[k], mx(at), mirrored_turn(turn))
	}
	for l, i in room.lights[:room.lit] {
		nw.light_move(w, wr.lights[i], mx(l.pos))
	}
}

// Light Room's scene 1 on the world renderer, until the window closes or Escape
world_main :: proc(width, height: i32, fullscreen, vsync: bool) {
	g: gpu.Gpu
	gpu.init(
		&g,
		{
			title = "Light Room (world)",
			width = width,
			height = height,
			borderless = fullscreen,
			vsync = vsync,
		},
	)
	defer gpu.shutdown(&g)

	// The scene as build_room makes it, as far as scene 1 goes (the same random numbers)
	rand.reset(room.seed)
	room.camera = camera_at(0)
	place_logo()
	hatch := len(room.objects)
	place_hatch()
	for &o in room.objects[hatch:] do o.presence = .Always
	place_lamp()
	place_objects(room.object_count)
	make_lights()
	room.stage = .Playing

	for kind in Solid {
		look := fx.world_function(solid_look(kind), shape = true)
		if look.error != "" do fmt.eprintfln("light room: the %v's look: %s", kind, look.error)
		wscene.add_code_look(fmt.tprintf("room_%v", kind), look)
	}
	floor := fx.world_function(room_floor_look())
	if floor.error != "" do fmt.eprintfln("light room: the floor's look: %s", floor.error)
	wscene.add_code_look("room_floor", floor)

	os.make_directory("debug")
	os.make_directory("debug/light_room")
	if err := os.write_entire_file(WORLD_SCENE, transmute([]byte)world_scene_json()); err != nil {
		fmt.eprintfln("light room: cannot write %s: %v", WORLD_SCENE, err)
		return
	}
	// The eye adapts to the lamps' light, not held at the night sky's as outdoors by night
	if os.get_env("NME_NIGHT", context.temp_allocator) == "" do os.set_env("NME_NIGHT", "off")
	w := new(nw.World)
	w.day = false
	if !nw.open(w, &g, WORLD_SCENE) do return
	defer nw.close(w)
	if gpu.env("NME_UPSCALE") == "" do w.up.mode = .Temporal // (anti-aliased over time, as the looks' room)
	if gpu.env("NME_SCALE") == "" do w.scale = 1

	wr: World_Room
	resize(&wr.objects, len(room.objects))
	for o, i in room.objects {
		wr.objects[i] = nw.NO_ID if o.presence == .Deep else nw.find(w, fmt.tprintf("o%d", i))
	}
	for k in 0 ..< LOGO_LETTERS {
		wr.letters[k] = nw.find(w, fmt.tprintf("letter%d", k))
		wr.letter_at[k] = mx(nw.position(w, wr.letters[k]))
	}
	for l, i in room.lights[:room.lit] {
		c := Vec3{l.color.r, l.color.g, l.color.b}
		wr.lights[i] = nw.light_point(w, mx(l.pos), srgb3(c), l.color.a * WORLD_LIGHT_POWER)
		// ROOM_SHADOWS=off: they cast none (the world's fireballs' way: no shape map, no rays)
		if !room.effects.shadows do w.lights[wr.lights[i]].moving = true
	}
	nw.settings_changed(w, false) // (the eye's level from the lamps, added after open)

	frame := &w.frame
	for {
		if !gpu.frame_begin(&g, frame) do break
		t := eng.time()
		world_update(w, &wr, t)
		nw.draw(w, mx(room.camera.pos), mx(room.camera.fwd), t)
		gpu.frame_end(&g, frame)
	}
}
