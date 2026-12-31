package main

import eng "../../engine"
import fx "../../engine/vfx"
import "core:fmt"
import "core:math"

// 3D in a 2D engine: every look casts the camera ray through its pixel and finds what it
// hits (a closed-form intersection, or sphere tracing for the objects). 3D vectors are vec4s
// whose w is 0 (dot, length and the arithmetic then work as in 3D); positions are in
// meters, x right, y up, z into the room. The lights and occluders are lists the looks loop
// over (fx.point_lights, fx.capsule_shadows, ...), filled by game code every frame.

XYZ :: [4]f32{1, 1, 1, 0}
W1 :: [4]f32{0, 0, 0, 1}

// Drops the w of a vec4 holding a position plus something else (radius, kind, ...).
xyz :: proc(v: fx.Expr) -> ^fx.Node {return fx.mul(v, XYZ)}

normalize3 :: proc(v: fx.Expr) -> ^fx.Node {return fx.div(v, fx.length(v))}

component :: proc(v: fx.Expr, c: string) -> ^fx.Node {return fx.swizzle(v, c)}

// sRGB color as linear light (squared: close enough, and cheap), as a vec4 (w 0) or a Vec3
linear :: proc(c: eng.Color) -> [4]f32 {
	v := [4]f32{f32(c.r), f32(c.g), f32(c.b), 0} / 255
	return v * v
}

linear3 :: proc(c: eng.Color) -> Vec3 {
	v := linear(c)
	return v.xyz
}

// Which effects the looks include (ROOM_SHADOWS, ROOM_AO, ROOM_HAZE; keys 1-3), and whether
// the floor reflects (ROOM_REFLECTIONS, key 4: a second view, see View) and bright parts
// bloom (ROOM_BLOOM, key 5: LAYER_BLOOM)
Effects :: struct {
	shadows, occlusion, haze, reflections, bloom: bool,
	temporal:                                     bool, // the room's shadows traced two lights a frame (shadow_buffer_look)
	depth:                                        bool, // the room and the cave write depth, for the temporal layer (LAYER_TEMPORAL)
	motion:                                       bool, // the objects tell the temporal layer how they moved, in their G-buffer (object_gbuffer_look)
	buffered_occlusion:                           bool, // the objects' occlusion probed in their G-buffer, at its resolution (ROOM_AO=full: at every pixel)
	deferred:                                     bool, // the objects shaded from a full-resolution G-buffer, their and the room's shadows from one buffer (surface_buffer_look)
}

// Whether the objects take their occlusion from their G-buffer (object_gbuffer_look)
gbuffer_occlusion :: proc(effects: Effects) -> bool {
	return effects.occlusion && effects.buffered_occlusion && !effects.deferred
}

// The camera ray through this pixel, from the camera of the look's layer (eng.set_camera in
// on_update). camera_pixel is the angle of one pixel, so pixel-wide anti-aliasing at
// distance t is t·camera_pixel().
Ray :: struct {
	origin, dir: ^fx.Node,
}

camera_ray :: proc() -> Ray {return {fx.camera_origin(), fx.camera_dir()}}

// The camera ray through virtual position `at` (as fx.camera_dir gives it at world())
camera_ray_at :: proc(at: ^fx.Node) -> Ray {
	d := fx.sum(
		fx.camera_value(.Corner),
		fx.mul(fx.camera_value(.Right), component(at, "x")),
		fx.mul(fx.camera_value(.Down), component(at, "y")),
	)
	return {fx.camera_origin(), fx.div(d, fx.length(d))}
}

camera_pixel :: proc() -> ^fx.Node {return fx.camera_pixel()}

// The lights every look reads, filled every frame: the engine's 3D lights (eng.set_lights_3d
// in on_update), light_count of them in use
lights_list :: proc() -> ^fx.Node {return fx.lights_3d(MAX_LIGHTS)}
light_count :: proc() -> ^fx.Node {return fx.param("light_count", f32(0))}

// Param names of the logo's capsules: ca<k>/cb<k> = the ends of capsule k of a letter
logo_a_names, logo_b_names: [MAX_LOGO_CAPSULES]string
cable_a_names, cable_b_names: [MAX_CABLES]string // wa<k>/wb<k>: the ends of cable k (cables_look)

init_param_names :: proc() {
	for i in 0 ..< MAX_LOGO_CAPSULES {
		logo_a_names[i] = fmt.aprintf("ca%d", i)
		logo_b_names[i] = fmt.aprintf("cb%d", i)
	}
	for i in 0 ..< MAX_CABLES {
		cable_a_names[i] = fmt.aprintf("wa%d", i)
		cable_b_names[i] = fmt.aprintf("wb%d", i)
	}
}

// ---------------------------------------------------------------------------------------
// Lighting

// A lit point of a surface. albedo is linear color (w 0).
Surface :: struct {
	pos, normal, view, albedo: ^fx.Node,
	specular, shininess:       fx.Expr,
}

// The light reaching a surface point: hemisphere ambient plus the point lights (Lambert,
// Blinn-Phong, inverse-square falloff windowed to each light's range), lights 0..3 scaled by
// `shadow`, only the lights in `mask` (-1: all). occlusion (nil = 1) darkens the ambient fully
// and the direct light by OCCLUSION_DIRECT, as nearby surfaces also block light that would
// have bounced in. The ambient light is params (ambient_sky, ambient_ground: the room's, or
// the sea's in the deep). Linear color, w 0.
shade :: proc(s: Surface, shadow, mask: fx.Expr, occlusion: ^fx.Node) -> ^fx.Node {
	up := fx.add(fx.mul(component(s.normal, "y"), 0.5), 0.5)
	ambient := fx.mul(
		s.albedo,
		fx.mix(
			fx.param("ambient_ground", AMBIENT_GROUND),
			fx.param("ambient_sky", AMBIENT_SKY),
			up,
		),
	)
	material := fx.rgba(s.specular, s.shininess, 0, 0)
	direct := fx.point_lights(
		s.pos,
		s.normal,
		s.view,
		s.albedo,
		material,
		lights_list(),
		light_count(),
		shadow,
		mask,
	)
	if occlusion != nil {
		ambient = fx.mul(ambient, occlusion)
		direct = fx.mul(direct, fx.add(1 - OCCLUSION_DIRECT, fx.mul(occlusion, OCCLUSION_DIRECT)))
	}
	return fx.add(ambient, direct)
}

// The air between the camera and a surface `far` along the ray: it scatters the lights'
// glow towards the camera (closed form per light, fx.haze_lights) and dims what lies behind
// it; it also has a faint glow of its own.
with_haze :: proc(light: ^fx.Node, ray: Ray, far: ^fx.Node) -> ^fx.Node {
	return fx.add(fx.mul(light, haze_through(far)), haze_scattered(ray, far))
}

// What of the light from `far` away gets through the air
haze_through :: proc(far: ^fx.Node) -> ^fx.Node {return fx.exp(fx.mul(far, -HAZE_EXTINCTION))}

// The light the air scatters towards the camera along the ray up to `far` (w 0)
haze_scattered :: proc(ray: Ray, far: ^fx.Node) -> ^fx.Node {
	return fx.add(
		fx.mul(HAZE_GLOW, fx.sub(1, haze_through(far))),
		fx.mul(
			fx.haze_lights(ray.origin, ray.dir, far, lights_list(), light_count(), HAZE_CORE),
			HAZE_DENSITY,
		),
	)
}

// A lit look's color: its linear light, which the engine's tone map (LAYER_TONE_MAP,
// eng.set_layer_tone_map) turns into display values after everything below it is drawn, with
// the exposure (eng.set_exposure) and AgX's curve, a soft shoulder instead of clipping at 1
// (many lights add up)
finish :: proc(light: ^fx.Node, alpha: fx.Expr, loc := #caller_location) -> ^fx.Node {
	return fx.add(light, fx.mul(W1, alpha), loc) // named after the look calling it, for the profiler
}

// The same for a surface seen in the floor (a ray of the mirrored camera, which crosses the
// floor before it gets there), for the reflection's layer: premultiplied by its coverage
// times how much the floor reflects there
reflected :: proc(
	light: ^fx.Node,
	coverage: fx.Expr,
	ray: Ray,
	loc := #caller_location,
) -> ^fx.Node {
	k := fx.mul(reflectivity(ray), coverage)
	return fx.add(fx.mul(light, k), fx.mul(W1, k), loc)
}

// The tone map's curve along its grey axis (AgX, which brings colors towards it as they
// brighten): the display value of linear light x is 1 / (1 + e^-P(ln x)), P a polynomial
// fitted to the engine's AgX table for ln x in [-6.24, 1.73] (x from 0.002 to 5.7, past which
// the table is black or white), within 0.005 of it; and its inverse, ln x as a polynomial of
// the display value's logit, fitted on its own, within 0.006 between 0.01 and 0.97 (0.01 at
// the ends)
AGX_FORWARD :: [7]f32 {
	0.00179555261,
	0.0269927037,
	0.139238601,
	0.293525548,
	0.245786429,
	1.22104341,
	1.87105172,
}
AGX_FORWARD_RANGE :: [2]f32{-6.23832463, 1.73286795}
AGX_INVERSE :: [8]f32 {
	0.000147702427,
	-4.61006518e-05,
	-0.00470705515,
	0.00153857152,
	0.0308155063,
	-0.0348238384,
	0.850699926,
	-1.60154548,
}
AGX_INVERSE_RANGE :: [2]f32{0.002, 0.99}

// The polynomial with coefficients c (highest power first) at x, by Horner's rule
polynomial :: proc(x: fx.Expr, c: []f32) -> ^fx.Node {
	r := fx.mul(x, c[0])
	for k in 1 ..< len(c) - 1 {
		r = fx.mul(fx.add(r, c[k]), x)
	}
	return fx.add(r, c[len(c) - 1])
}

// to_light's curve on the CPU: the light (at exposure 1) that the tone map shows as the
// display value v
light_of_display :: proc(v: f32) -> f32 {
	d := clamp(v, AGX_INVERSE_RANGE[0], AGX_INVERSE_RANGE[1])
	x := math.ln(d / (1 - d))
	r: f32
	for c in AGX_INVERSE {
		r = r * x + c
	}
	return math.exp(r)
}

// Linear light as the display values the tone map makes of it (the grey axis's curve, per
// channel), for the looks drawn above it (the lens)
to_display :: proc(light, exposure: fx.Expr) -> ^fx.Node {
	forward := AGX_FORWARD
	w := fx.log(fx.max(fx.mul(xyz(light), exposure), 1e-6))
	w = fx.min(fx.max(w, AGX_FORWARD_RANGE[0]), AGX_FORWARD_RANGE[1])
	return fx.div(1, fx.add(1, fx.exp(fx.neg(polynomial(w, forward[:])))))
}

// The linear light the tone map turns into the display value v (rgb, per channel as the grey
// axis; from 0.002 up to 0.99, past which it would take ever more light)
to_light :: proc(v, exposure: fx.Expr) -> ^fx.Node {
	inverse := AGX_INVERSE
	d := fx.min(fx.max(xyz(v), AGX_INVERSE_RANGE[0]), AGX_INVERSE_RANGE[1])
	return fx.div(fx.exp(polynomial(fx.log(fx.div(d, fx.sub(1, d))), inverse[:])), exposure)
}

// Linear light plus light given as display values added over it (AlgoGame's glows, which
// were drawn over the finished color): the light that shows as the sum of the two
plus_display :: proc(light, added, exposure: fx.Expr) -> ^fx.Node {
	shown := to_display(light, exposure)
	return fx.add(
		light,
		fx.sub(to_light(fx.add(shown, xyz(added)), exposure), to_light(shown, exposure)),
	)
}

// Display light drawn over other layers (added, or premultiplied with little cover) as
// linear light: what brightens a background of the display color `base` (what it is
// usually drawn over) as much as it did. Over other backgrounds it is close.
as_light :: proc(added: fx.Expr, base: [4]f32, exposure: fx.Expr) -> ^fx.Node {
	return fx.sub(to_light(fx.add(base, xyz(added)), exposure), to_light(base, exposure))
}

// A display color `shown` drawn premultiplied with cover `cover` over a background of the
// display color `base` (what it is usually drawn over; `shown` already holds its blend with
// it), as premultiplied linear light: the same display value over `base`, and close over a
// background of its own color, since the alpha is the cover raised to the gamma (blending
// in linear light, a thin line's partly covered pixels would show bolder than they did)
over_display :: proc(shown, cover: fx.Expr, base: [4]f32, exposure: fx.Expr) -> ^fx.Node {
	alpha := fx.pow(cover, 2.2)
	behind := fx.mul(to_light(base, exposure), fx.sub(1, alpha))
	return fx.add(fx.sub(to_light(shown, exposure), behind), fx.mul(W1, alpha))
}

// Of the floor at uv (meters), the share that is grout (anti-aliased over `aa` meters)
floor_grout :: proc(uv, aa: fx.Expr) -> ^fx.Node {
	d := fx.sd_box(
		fx.tile(uv, [2]f32{TILE_SIZE, TILE_SIZE}),
		[2]f32{TILE_SIZE / 2 - GROUT_WIDTH, TILE_SIZE / 2 - GROUT_WIDTH},
	)
	return fx.smoothstep(fx.neg(aa), aa, d)
}

// How much the floor reflects where a ray of the mirrored camera comes up through it:
// Schlick's approximation from REFLECT_FACING straight on to REFLECT_GRAZING, a fifth of
// that in the grout (floor_reflect in light_room.odin is the same without the grout), and
// nothing where the flood covers the floor
reflectivity :: proc(ray: Ray) -> ^fx.Node {
	rise := fx.max(component(ray.dir, "y"), 1e-3)
	t := fx.div(fx.neg(component(ray.origin, "y")), rise)
	at := fx.add(ray.origin, fx.mul(ray.dir, t))
	uv := fx.swizzle(at, "xz")
	k := fx.mix(REFLECT_FACING, REFLECT_GRAZING, fx.pow(fx.sub(1, fx.saturate(rise)), 5))
	rr, _ := from_hatch(at)
	dry := fx.sub(1, flooded(water_param(), rr))
	return fx.mul(
		fx.mul(k, dry),
		fx.sub(1, fx.mul(floor_grout(uv, fx.mul(t, camera_pixel())), 0.8)),
	)
}

// The floor's contact shading of a surface point: undersides near the floor see mostly floor
floor_contact :: proc(pos, normal: ^fx.Node) -> ^fx.Node {
	near := fx.mul(
		fx.sub(1, fx.smoothstep(0, FLOOR_CONTACT, component(pos, "y"))),
		fx.saturate(fx.neg(component(normal, "y"))),
	)
	return fx.sub(1, fx.mul(near, 0.85))
}

// ---------------------------------------------------------------------------------------
// The room: a box seen from inside, so every ray leaves it through one of its faces. The
// face is the one whose plane the ray reaches first.

RoomHit :: struct {
	pos, normal: ^fx.Node,
	exit:        ^fx.Node, // distance along the ray
	face, ahead: ^fx.Node, // per axis: the face's axis (1), the ray going towards +axis (1)
}

room_hit :: proc(ray: Ray) -> RoomHit {
	lo := [4]f32{-ROOM_HALF_WIDTH, 0, 0, 0}
	hi := [4]f32{ROOM_HALF_WIDTH, ROOM_HEIGHT, ROOM_DEPTH, 0}
	// w 1 so that w divides 0 by 1 instead of by 0
	dir := fx.add(ray.dir, W1)
	ahead := fx.step(0, dir)
	t := fx.div(fx.sub(fx.mix(lo, hi, ahead), ray.origin), dir)
	exit := fx.min(fx.min(component(t, "x"), component(t, "y")), component(t, "z"))
	// The axis (or axes, on an edge) whose plane is reached first; the normal faces back (on
	// an edge, between the two faces: unnormalized, it would make the specular highlight
	// blow up to a white pixel)
	face := fx.step(t, fx.mul(fx.add(exit, 1e-4), [4]f32{1, 1, 1, 1}))
	normal := normalize3(fx.mul(fx.mul(face, fx.sub(1, fx.mul(ahead, 2))), XYZ))
	return {fx.add(ray.origin, fx.mul(ray.dir, exit)), normal, exit, face, ahead}
}

// Where two faces of the room meet, each hides part of the other's sky: every face at a
// right angle to the surface darkens it near their edge.
corner_occlusion :: proc(hit: RoomHit) -> ^fx.Node {
	p := hit.pos
	x, y := component(p, "x"), component(p, "y")
	gaps := fx.rgba(
		fx.sub(ROOM_HALF_WIDTH, x),
		fx.add(x, ROOM_HALF_WIDTH),
		y,
		fx.sub(ROOM_HEIGHT, y),
	)
	n := fx.abs(hit.normal)
	across := fx.sub(
		1,
		fx.rgba(component(n, "x"), component(n, "x"), component(n, "y"), component(n, "y")),
	)
	near := fx.add(
		fx.dot(fx.exp(fx.div(gaps, -CORNER_REACH)), across),
		fx.mul(
			fx.exp(fx.div(fx.sub(ROOM_DEPTH, component(p, "z")), -CORNER_REACH)),
			fx.sub(1, component(n, "z")),
		),
	)
	return fx.saturate(fx.sub(1, fx.mul(near, CORNER_STRENGTH)))
}

room_look :: proc(effects: Effects) -> ^fx.Node {
	ray := camera_ray()
	hit := room_hit(ray)
	pos, face, ahead := hit.pos, hit.face, hit.ahead
	floor := fx.mul(component(face, "y"), fx.sub(1, component(ahead, "y")))
	ceiling := fx.mul(component(face, "y"), component(ahead, "y"))
	// Surface coordinates in meters: floor and ceiling x/z, side walls z/y, back wall x/y
	uv := fx.sum(
		fx.mul(fx.swizzle(pos, "zy"), component(face, "x")),
		fx.mul(fx.swizzle(pos, "xz"), component(face, "y")),
		fx.mul(fx.swizzle(pos, "xy"), component(face, "z")),
	)
	aa := fx.mul(hit.exit, camera_pixel()) // a pixel, in meters, where the ray lands
	grime := fx.fbm(fx.mul(uv, 0.9), 4)

	// Floor: two tones of tiles with grout between them
	tile := [2]f32{TILE_SIZE, TILE_SIZE}
	tone := fx.mix(
		linear(FLOOR_TILE_A),
		linear(FLOOR_TILE_B),
		fx.mul(fx.hash(fx.cell_id(uv, tile)), 0.8),
	)
	tiles := fx.mix(tone, linear(GROUT), floor_grout(uv, aa))
	floor_color := fx.mul(tiles, fx.add(0.7, fx.mul(grime, 0.5)))

	// Walls: plaster with a dark trim along the floor
	trim := fx.sub(
		1,
		fx.smoothstep(fx.sub(TRIM_HEIGHT, aa), fx.add(TRIM_HEIGHT, aa), component(pos, "y")),
	)
	plaster := fx.mul(linear(WALL), fx.add(0.82, fx.mul(grime, 0.3)))
	wall_color := fx.mix(plaster, linear(TRIM), trim)
	ceiling_color := fx.mul(linear(CEILING), fx.add(0.9, fx.mul(grime, 0.15)))

	// The jet's water on the ceiling and running down the walls: a dark, shiny film
	water := water_param()
	film := fx.gate(
		component(water, "w"),
		wet_film(pos, uv, ceiling, fx.sub(1, component(face, "y")), water),
	)
	surface := Surface {
		pos       = pos,
		normal    = hit.normal,
		view      = fx.neg(ray.dir),
		albedo    = fx.mix(
			fx.mix(fx.mix(wall_color, floor_color, floor), ceiling_color, ceiling),
			linear(WET_FILM),
			fx.mul(film, 0.85),
		),
		specular  = fx.sum(0.04, fx.mul(floor, 0.3), fx.mul(film, 0.5)),
		shininess = fx.mix(fx.add(10, fx.mul(floor, 50)), 60, film),
	}
	// What of the first four lights gets past the objects, worked out at half resolution by
	// shadow_buffer_look, a light per channel
	shadow: fx.Expr = [4]f32{1, 1, 1, 1}
	if effects.shadows && effects.deferred {
		// From the buffer pixels around that hold the room at about this distance
		shadow, _ = surface_values(hit.exit, f32(0), true, false)
	} else if effects.shadows {
		shadow = fx.layer_sample(LAYER_SHADOW_BUFFER, fx.world())
	}
	// The objects' occlusion and the haze change slowly over the room: worked out at a
	// quarter of the resolution by air_buffer_look
	air: ^fx.Node
	if effects.occlusion || effects.haze {
		air = fx.layer_sample(LAYER_AIR_BUFFER, fx.world())
	}
	occlusion: ^fx.Node
	if effects.occlusion {
		occlusion = fx.mul(corner_occlusion(hit), component(air, "w"))
	}
	light := shade(surface, shadow, f32(-1), occlusion)
	if effects.haze {
		light = fx.add(fx.mul(light, haze_through(hit.exit)), xyz(air))
	}
	color := finish(room_water(light, ray, hit.exit), 1)
	return fx.depth(color, hit.exit, 1) if effects.depth else color
}

// The room's slowly changing parts, for the room look to read: the light the air scatters
// towards the camera (rgb) and what of the sky the occluders leave each point (w,
// scene_occlusion), drawn into the low-resolution buffer layer as they are (premultiplied
// blending).
air_buffer_look :: proc(effects: Effects) -> ^fx.Node {
	ray := camera_ray()
	hit := room_hit(ray)
	scattered: fx.Expr = [4]f32{}
	if effects.haze {
		scattered = haze_scattered(ray, hit.exit)
	}
	sky: fx.Expr = f32(1)
	if effects.occlusion {
		sky = scene_occlusion(hit.pos, hit.normal)
	}
	return fx.add(scattered, fx.mul(W1, sky))
}

// What reaches each point of the room from the first four lights past all occluders, one
// light per channel (scene_shadows), drawn into the half-resolution buffer layer the room
// look reads (premultiplied blending writes the values as they are). `shared`, with the
// buffer keeping its last frame (eng.set_layer_history): each frame traces two of the lights,
// 0 and 1 in even frames, 2 and 3 in odd ones, and takes the other two from the last frame,
// where the same point of the room was on screen then (fx.previous_screen; the room stands
// still, so only the camera moves it): half the work, for half the shadows a frame late in
// every other frame.
shadow_buffer_look :: proc(shared: bool) -> ^fx.Node {
	hit := room_hit(camera_ray())
	at := fx.add(hit.pos, fx.mul(hit.normal, 0.002))
	if !shared {
		return scene_shadows(at, hit.normal)
	}
	odd := fx.mul(fx.fract(fx.mul(fx.frame_number(), 0.5)), 2) // 0 or 1
	even := fx.sub(1, odd)
	traced := fx.rgba(even, even, odd, odd)
	before := fx.previous_screen(hit.pos)
	held := fx.layer_history(LAYER_SHADOW_BUFFER, fx.swizzle(before, "xy"))
	return fx.mix(held, scene_shadows(at, hit.normal, traced = traced), traced)
}

// ---------------------------------------------------------------------------------------
// Objects: every object of a drawing bucket in one instanced draw, one quad each. A record
// (OBJECT_RECORD values): its quad on screen | center (xyz) and bounding radius | rows of the
// rotation from room to object space, their w the solid's kind, the pattern and the mask of
// lights in reach | the solid's size | color A (rgb) and pattern scale | color B (rgb) and
// seed | specular, shininess. The solid is sphere traced in its own space (fx.march of
// solid_shape);
// each object is shaded by its NEIGHBORS nearest occluders, listed per record in the
// `neighbors` data array. With `mirror` it draws the object as the floor reflects it, for the
// reflection's layer (the view of the mirrored camera, see `reflected`).

Pattern :: enum {
	Marble,
	Checker,
	Bands,
	Rust, // patches of rust on steel (col_a), the props'
	Plain, // col_a only
}

// The shape of an object of any kind (a Solid as a float, from its record) and size, as a
// function of the point in its own space: one shape for all the kinds, so that every object
// is drawn by one shader, and only the kind's case is computed (fx.choose). `march` is for
// tracing (the twisted box's distance scaled down so that no step passes its surface), `exact`
// for occlusion, which compares distances and takes no steps; they share every other case.
// `q` is the point in the object's own space.
solid_shape :: proc(kind, size, q: ^fx.Node) -> (march, exact: ^fx.Node) {
	x, y, z, w :=
		component(size, "x"), component(size, "y"), component(size, "z"), component(size, "w")
	box := fx.sd_box3(q, size, w)

	// Blob: four spheres placed by the seed y within x, melted together; it stays within 1.7 x
	// of its center
	blob: ^fx.Node
	for i in 0 ..< 4 {
		n := fx.add(y, f32(i) * 7.13) if i > 0 else y
		spread :: proc(n: ^fx.Node, axis: f32, scale: ^fx.Node) -> ^fx.Node {
			hashed := fx.fract(fx.mul(fx.sin(fx.mul(axis, n)), 43758.5453))
			return fx.mul(fx.mul(fx.sub(hashed, 0.5), 1.1), scale)
		}
		center := fx.rgba(spread(n, 1, x), spread(n, 1.7, x), spread(n, 2.3, x), 0)
		grain := fx.fract(fx.mul(fx.sin(fx.mul(n, 3.1)), 9631.7))
		sphere := fx.sub(fx.length(fx.sub(q, center)), fx.mul(x, fx.add(0.42, fx.mul(0.2, grain))))
		blob = sphere if blob == nil else fx.smooth_union(blob, sphere, fx.mul(0.35, x))
	}

	// Twisted: the box turned around y by 1.2 radians from its middle to each end. Twisting
	// stretches distances, so the step is shortened (enough for boxes at least 1.5 times as
	// tall as wide).
	turn := fx.div(fx.mul(component(q, "y"), 1.2), y)
	twisted := fx.sd_box3(fx.rotate_y(q, turn), size, w)

	// Carved: the box with three round tunnels through its middle, along x, y and z, their
	// rims rounded
	tunnels := fx.min(
		fx.min(fx.length(fx.swizzle(q, "xy")), fx.length(fx.swizzle(q, "yz"))),
		fx.length(fx.swizzle(q, "xz")),
	)
	holes := fx.sub(tunnels, fx.mul(0.55, fx.min(x, fx.min(y, z))))
	carved := fx.smooth_subtract(box, holes, 0.04)

	sphere, cylinder := fx.sd_sphere(q, x), fx.sd_cylinder(q, x, y, w)
	ellipsoid, torus, capsule :=
		fx.sd_ellipsoid(q, size), fx.sd_torus(q, x, y), fx.sd_capsule3(q, x, y)
	march = fx.choose(
		kind,
		sphere,
		box,
		cylinder,
		ellipsoid,
		torus,
		capsule,
		blob,
		fx.mul(twisted, 0.6),
		carved,
	)
	exact = fx.choose(
		kind,
		sphere,
		box,
		cylinder,
		ellipsoid,
		torus,
		capsule,
		blob,
		twisted,
		carved,
	)
	return
}

// The point v (a direction or an offset from the center) in the space of an object whose
// rotation from room space has the rows r0..r2 (their w is data)
to_object :: proc(r0, r1, r2: ^fx.Node, v: fx.Expr) -> ^fx.Node {
	return fx.rgba(fx.dot(xyz(r0), v), fx.dot(xyz(r1), v), fx.dot(xyz(r2), v), 0)
}

// Every occluder of the room as one shape, the engine's 3D scene (update_scene), in room
// space: the objects' solids (the marching shape, with `exact` the exact one) and the
// logo's proxies, capsules. A record (SCENE_RECORD): center (xyz) and kind | rows of the
// rotation | size; a capsule's first row is half its axis and its size's x its radius.
// Occluder number `skip` is left out (-1: none).
room_scene :: proc(exact := false, skip: fx.Expr = -1) -> ^fx.Node {
	c := fx.scene_object4(0)
	r0, r1, r2 := fx.scene_object4(4), fx.scene_object4(8), fx.scene_object4(12)
	size := fx.scene_object4(16)
	kind := component(c, "w")
	q := fx.sub(fx.point3(), xyz(c))
	march, exact_shape := solid_shape(kind, size, to_object(r0, r1, r2, q))
	along := fx.max(fx.min(fx.div(fx.dot(q, r0), fx.dot(r0, r0)), 1), -1)
	capsule := fx.sub(fx.length(fx.sub(q, fx.mul(r0, along))), component(size, "x"))
	solid := exact_shape if exact else march
	return fx.scene_shape(fx.choose(fx.step(SCENE_SEGMENT - 0.5, kind), solid, capsule), skip)
}

// What of lights 0..3 reaches `pos` (just off a surface with the unit `normal`) past the
// room's occluders, one light per channel: each traced through the scene (room_scene) to the
// light, only where the light can reach (fx.shape_shadows) and, with a `mask` (bits 0..3),
// for the lights it holds, with `traced` (0 or 1 per light, a vec4) for those it gives 1;
// occluder number `skip` is left out (-1: none). The lights not traced give 1.
scene_shadows :: proc(
	pos, normal: fx.Expr,
	mask: ^fx.Node = nil,
	skip: fx.Expr = -1,
	traced: ^fx.Node = nil,
) -> ^fx.Node {
	lights := lights_list()
	channels := [4]string{"x", "y", "z", "w"}
	l: [4]fx.Expr
	for &v, j in l {
		v = fx.array4(lights, f32(j * fx.LIGHT_STRIDE))
		if mask != nil {
			// The light's range 0 where its bit is off: not traced
			bit := fx.step(
				0.25,
				fx.fract(fx.mul(fx.floor(fx.div(mask, f32(int(1) << uint(j)))), 0.5)),
			)
			v = fx.mul(v, fx.rgba(1, 1, 1, bit))
		}
		if traced != nil {
			v = fx.mul(v, fx.rgba(1, 1, 1, component(traced, channels[j])))
		}
	}
	return fx.shape_shadows(room_scene(skip = skip), pos, normal, l, LIGHT_SIZE, SHADOW_STEPS)
}

// What of the sky reaches `pos` (on a surface with the unit `normal`) past the room's
// occluders, the scene's exact shapes probed out along the normal (fx.shape_occlusion) to
// SCENE_OCCLUSION_REACH, within the scene's margin: beyond it the scene's distance is only a
// lower bound, which would darken
scene_occlusion :: proc(pos, normal: fx.Expr, skip: fx.Expr = -1) -> ^fx.Node {
	return fx.shape_occlusion(
		room_scene(exact = true, skip = skip),
		pos,
		normal,
		SCENE_OCCLUSION_REACH,
		5,
	)
}

// A unit direction (a vec4, w 0) in two values, octahedrally (for the G-buffer)
oct_encode :: proc(n: ^fx.Node) -> ^fx.Node {
	p := fx.div(fx.swizzle(n, "xy"), fx.dot(fx.abs(n), [4]f32{1, 1, 1, 0}))
	folded := fx.mul(fx.sub(1, fx.abs(fx.swizzle(p, "yx"))), sign2(p))
	return fx.mix(p, folded, fx.step(component(n, "z"), 0))
}

// The direction oct_encode gave `e` for
oct_decode :: proc(e: ^fx.Node) -> ^fx.Node {
	x, y := component(e, "x"), component(e, "y")
	z := fx.sub(fx.sub(1, fx.abs(x)), fx.abs(y))
	back := fx.max(fx.neg(z), 0)
	return normalize3(
		fx.rgba(fx.sub(x, fx.mul(back, sign2(x))), fx.sub(y, fx.mul(back, sign2(y))), z, 0),
	)
}

// 1 or -1 per component, as the sign of v's (1 at 0)
sign2 :: proc(v: ^fx.Node) -> ^fx.Node {
	return fx.sub(fx.mul(fx.step(0, v), 2), 1)
}

// An object's record (OBJECT_RECORD) and where the camera's ray through the pixel meets its
// solid (fx.march of solid_shape in the object's space)
ObjectHit :: struct {
	ray:                   Ray,
	pix:                   ^fx.Node, // camera_pixel
	c, r0, r1, r2, size:   ^fx.Node, // the record's center, rotation rows and size
	color_a, color_b, mat: ^fx.Node, // and the rest of it
	kind, shape:           ^fx.Node,
	t:                     ^fx.Node, // the distance along the ray
	local, pos:            ^fx.Node, // the hit in the object's space and the room's
	coverage:              ^fx.Node, // of the pixel, but nothing below the floor
}

object_hit :: proc(deferred := false) -> (h: ObjectHit) {
	records := fx.instances("objects", OBJECT_RECORD, MAX_OBJECTS)
	h.ray = camera_ray()
	h.pix = camera_pixel()
	h.c = fx.instance4(records, 4)
	h.r0, h.r1, h.r2 =
		fx.instance4(records, 8), fx.instance4(records, 12), fx.instance4(records, 16)
	h.size = fx.instance4(records, 20)
	h.color_a, h.color_b = fx.instance4(records, 24), fx.instance4(records, 28)
	h.mat = fx.instance4(records, 32)
	h.kind = component(h.r0, "w")

	// The ray in the object's space
	from_center := fx.sub(h.ray.origin, xyz(h.c))
	local_origin := to_object(h.r0, h.r1, h.r2, from_center)
	local_dir := to_object(h.r0, h.r1, h.r2, h.ray.dir)
	// The bound grown by two pixels at its distance, for the anti-aliased outline
	bound := fx.add(component(h.c, "w"), fx.mul(fx.mul(fx.length(from_center), h.pix), 2))
	h.shape, _ = solid_shape(h.kind, h.size, fx.point3())
	if deferred {
		// Where the G-buffer says, at the pixels it holds this object at (its key, see
		// object_key); none of the others
		g := fx.layer_sample(LAYER_OBJECT_GBUFFER, fx.world())
		key, _ := object_place(h.mat)
		h.t = component(g, "z")
		h.local = fx.add(local_origin, fx.mul(local_dir, h.t))
		h.pos = fx.add(h.ray.origin, fx.mul(h.ray.dir, h.t))
		h.coverage = fx.mul(
			fx.step(1e-4, h.t),
			fx.step(fx.abs(fx.sub(component(g, "w"), key)), 0.5),
		)
		return
	}
	march := fx.march(h.shape, local_origin, local_dir, bound, h.pix, MARCH_STEPS)
	h.t = component(march, "x")
	h.local = fx.add(local_origin, fx.mul(local_dir, h.t))
	h.pos = fx.add(h.ray.origin, fx.mul(h.ray.dir, h.t))
	// Nothing below the floor (a prop sunk into it: the floor covers that part)
	h.coverage = fx.mul(
		component(march, "y"),
		fx.smoothstep(fx.neg(fx.mul(h.t, h.pix)), fx.mul(h.t, h.pix), component(h.pos, "y")),
	)
	return
}

// The unit normal of an object's surface where the ray meets it, in the room
object_normal :: proc(hit: ObjectHit) -> ^fx.Node {
	n := fx.shape_normal(hit.shape, hit.local)
	return fx.sum(
		fx.mul(xyz(hit.r0), component(n, "x")),
		fx.mul(xyz(hit.r1), component(n, "y")),
		fx.mul(xyz(hit.r2), component(n, "z")),
	)
}

// An object's key, its number in the scene + 1 (-1 - its index in room.objects if it isn't in
// it, so that each object has its own, object_key), and the lights of 0..3 that something
// in the scene may shadow it from (bits), from its record's material w
object_place :: proc(mat: ^fx.Node) -> (place, mask: ^fx.Node) {
	shading := component(mat, "w")
	place = fx.floor(fx.div(shading, 16))
	mask = fx.sub(shading, fx.mul(place, 16))
	return
}

// 1 for the kinds of solid that are convex (they leave themselves out of their shadows), 0
// for the torus, the blob, the twisted and the carved box
convex :: proc(kind: ^fx.Node) -> ^fx.Node {
	torus := fx.mul(fx.step(f32(Solid.Torus) - 0.5, kind), fx.step(kind, f32(Solid.Torus) + 0.5))
	return fx.sub(1, fx.add(torus, fx.step(f32(Solid.Blob) - 0.5, kind)))
}

// `buffered`: the shadows come from the objects' shadow buffer (object_shadow_look) instead
// of being traced here
// With effects.deferred the object isn't traced: the G-buffer (object_gbuffer_look) holds
// where the camera's rays meet it, and the surface buffer (surface_buffer_look) its shadows
// and occlusion.
object_look :: proc(effects: Effects, mirror := false, buffered := false) -> ^fx.Node {
	deferred := effects.deferred && !mirror
	hit := object_hit(deferred)
	ray, pix, t, pos, local := hit.ray, hit.pix, hit.t, hit.pos, hit.local
	c, r0, r1, r2 := hit.c, hit.r0, hit.r1, hit.r2
	color_a, color_b, mat, coverage := hit.color_a, hit.color_b, hit.mat, hit.coverage

	normal := object_normal(hit)

	// Patterns in the object's space, scaled to its size, each worked out only where it is
	// used (the same for a whole object, so whole groups of pixels skip the others)
	q := fx.div(local, component(c, "w"))
	qx, qy, qz := component(q, "x"), component(q, "y"), component(q, "z")
	scale, seed := component(color_a, "w"), component(color_b, "w")
	pattern := component(r1, "w")
	is_checker := fx.mul(fx.step(0.5, pattern), fx.sub(1, fx.step(1.5, pattern)))
	is_bands := fx.mul(fx.step(1.5, pattern), fx.sub(1, fx.step(2.5, pattern)))
	is_rust := fx.mul(fx.step(2.5, pattern), fx.sub(1, fx.step(3.5, pattern)))
	is_marble := fx.sub(1, fx.step(0.5, pattern))
	flow := fx.add(
		fx.mul(fx.add(fx.swizzle(q, "xy"), fx.mul(fx.swizzle(q, "zz"), [2]f32{0.9, -0.6})), scale),
		seed,
	)
	marble := fx.smoothstep(
		-0.6,
		0.9,
		fx.sin(fx.add(fx.mul(qy, fx.mul(scale, 2)), fx.mul(fx.fbm(flow, 4), 7))),
	)
	k := fx.mul(scale, 3.14159)
	checker := fx.smoothstep(
		-0.08,
		0.08,
		fx.mul(fx.mul(fx.sin(fx.mul(qx, k)), fx.sin(fx.mul(qy, k))), fx.sin(fx.mul(qz, k))),
	)
	wave := fx.add(fx.mul(qy, fx.mul(scale, 4)), fx.mul(fx.sin(fx.add(fx.mul(qx, 3), seed)), 1.2))
	bands := fx.smoothstep(-0.15, 0.15, fx.sin(wave))
	// Rust: patches (scale per meter is RUST_SCALE on every prop) with grain at their edges
	smear := fx.add(
		fx.mul(fx.add(fx.swizzle(q, "xz"), fx.mul(fx.swizzle(q, "yy"), [2]f32{0.7, -0.4})), scale),
		seed,
	)
	grain := fx.sub(fx.fbm(fx.mul(smear, 5.3), 2), 0.5)
	rust := fx.saturate(fx.add(fx.smoothstep(0.4, 0.62, fx.fbm(smear, 4)), fx.mul(grain, 0.6)))
	mix_t := fx.sum(
		fx.gate(is_marble, marble),
		fx.gate(is_checker, fx.mul(checker, is_checker)),
		fx.gate(is_bands, fx.mul(bands, is_bands)),
		fx.gate(is_rust, fx.mul(rust, is_rust)),
	)

	surface := Surface {
		pos       = pos,
		normal    = normal,
		view      = fx.neg(ray.dir),
		albedo    = fx.mix(xyz(color_a), xyz(color_b), mix_t),
		specular  = component(mat, "x"),
		shininess = component(mat, "y"),
	}
	shadow: fx.Expr = [4]f32{1, 1, 1, 1}
	place, mask := object_place(mat)
	held_shadow, held_occlusion: ^fx.Node
	if deferred {
		held_shadow, held_occlusion = surface_values(t, place, effects.shadows, effects.occlusion)
	} else {
		held_shadow, held_occlusion = buffered_surface(
			t,
			place,
			effects.shadows && buffered,
			gbuffer_occlusion(effects),
		)
	}
	if effects.shadows && (buffered || deferred) {
		shadow = held_shadow
	} else if effects.shadows {
		// Every occluder's, traced through the scene from just off the hit (by the march's
		// precision, a share of a pixel), for the lights update_scene found something in the
		// way of; a convex object leaves itself out
		off := fx.add(pos, fx.mul(normal, fx.add(0.002, fx.mul(fx.mul(t, pix), 2))))
		skip := fx.sub(fx.mul(place, convex(hit.kind)), 1)
		shadow = scene_shadows(off, normal, mask, skip)
	}
	occlusion: ^fx.Node
	if effects.occlusion {
		// Every occluder's (the object's own creases and holes too) and the floor's
		sky := held_occlusion
		if sky == nil {
			sky = scene_occlusion(pos, normal)
		}
		occlusion = fx.mul(sky, floor_contact(pos, normal))
	}
	light := shade(surface, shadow, component(r2, "w"), occlusion)
	light = fx.add(light, fx.mul(surface.albedo, component(mat, "z"))) // its own glow
	// All of it only where the object covers the pixel
	if mirror {
		if effects.haze {
			light = fx.mul(light, haze_through(t)) // the air's own light is the room's
		}
		return fx.depth(reflected(fx.gate(coverage, light), coverage, ray), t, coverage)
	}
	if effects.haze {
		light = with_haze(light, ray, t)
	}
	return fx.depth(finish(fx.gate(coverage, with_water(light, ray, t)), coverage), t, coverage)
}

// The objects' G-buffer, for object_shadow_look, buffered_surface and the temporal layer
// (drawn into LAYER_OBJECT_GBUFFER: a 32-bit float buffer at OBJECT_SHADOW_DIVISOR times less
// resolution, with depth, so the nearest surface is kept, its values replacing what was
// there, eng.BlendMode.Replace), per pixel in the form eng.set_layer_temporal's motion takes:
// with `motion`, how far the point moved on the screen since the last frame (rg: carried back
// along its object's motion, carried_back, through the camera as it was, fx.previous_screen,
// minus where it is drawn now; zeros for an object not in the scene, which the temporal layer
// then takes to stand still), the distance along the camera's ray to the surface (b) and the
// object's number in the scene + 1 (a, 0 if it isn't in it), with `occlusion` plus what of
// the sky reaches the surface (scene_occlusion) times GBUFFER_OCCLUSION, which buffered_surface
// reads back. A pixel counts as the object's if it covers at least half of it; nothing covers
// it: zeros.
object_gbuffer_look :: proc(motion, occlusion: bool) -> ^fx.Node {
	hit := object_hit()
	place, _ := object_place(hit.mat)
	covered := fx.step(0.5, hit.coverage)
	moved: fx.Expr = [2]f32{}
	if motion {
		was := carried_back(hit.pos, fx.sub(place, 1))
		screen := fx.swizzle(fx.previous_screen(was), "xy")
		moved = fx.gate(fx.step(0.5, place), fx.sub(screen, fx.world()))
	}
	shading: fx.Expr = place
	if occlusion {
		sky := fx.gate(covered, scene_occlusion(hit.pos, object_normal(hit)))
		shading = fx.add(place, fx.mul(sky, GBUFFER_OCCLUSION))
	}
	values := fx.rgba(component(moved, "x"), component(moved, "y"), hit.t, shading)
	return fx.depth(values, hit.t, covered)
}

// What reaches the objects' surfaces (as the G-buffer holds them) from lights 0..3, one per
// channel, drawn into LAYER_OBJECT_SHADOWS, a buffer at the G-buffer's resolution that keeps
// its last frame (eng.set_layer_history). As the room's shadows (shadow_buffer_look), each
// frame traces two of the lights, through the scene from just off the surface (its normal
// the gradient of the scene's exact shapes there, or towards the camera for an object not in
// the scene), and takes the other two from the last frame, where the same point of the
// object was then: the object's record in the scene holds where it was and how it was turned
// (SCENE_RECORD), so the point is carried along with it (fx.scene_record4), then through the
// camera as it was (fx.previous_screen).
object_shadow_look :: proc() -> ^fx.Node {
	g := fx.layer_sample(LAYER_OBJECT_GBUFFER, fx.world())
	t, place := component(g, "z"), fx.floor(component(g, "w")) // without the occlusion
	number := fx.sub(place, 1)
	in_scene := fx.step(0.5, place)
	// Its kind and lights from its record in the scene (SCENE_RECORD); an object not in it
	// traces all four
	is_convex := convex(component(fx.scene_record4(number, 0), "w"))
	mask := fx.mix(f32(15), component(fx.scene_record4(number, 4), "w"), in_scene)
	ray := camera_ray()
	pos := fx.add(ray.origin, fx.mul(ray.dir, t))
	normal := fx.mix(
		fx.neg(ray.dir),
		fx.gate(in_scene, fx.shape_normal(room_scene(exact = true), pos)),
		in_scene,
	)
	off := fx.add(pos, fx.mul(normal, fx.add(0.002, fx.mul(fx.mul(t, camera_pixel()), 2))))
	odd := fx.mul(fx.fract(fx.mul(fx.frame_number(), 0.5)), 2) // 0 or 1
	even := fx.sub(1, odd)
	traced := fx.rgba(even, even, odd, odd)
	skip := fx.sub(fx.mul(place, is_convex), 1)
	fresh := scene_shadows(off, normal, mask, skip, traced)

	was := fx.mix(pos, carried_back(pos, number), in_scene)
	held := fx.layer_history(LAYER_OBJECT_SHADOWS, fx.swizzle(fx.previous_screen(was), "xy"))
	return fx.gate(fx.step(1e-4, t), fx.mix(held, fresh, traced))
}

// Two values of 0..1 in one float, 11 bits each, exactly (as integers below 2^24), for the
// surface buffer (surface_buffer_look), whose 32-bit floats aren't filtered
pack2 :: proc(a, b: ^fx.Node) -> ^fx.Node {
	return fx.add(fx.mul(quantize11(a), 2048), quantize11(b))
}

// v (0..1) as an integer of 0..2047 (pack2)
quantize11 :: proc(v: ^fx.Node) -> ^fx.Node {
	return fx.floor(fx.add(fx.mul(fx.saturate(v), 2047), 0.5))
}

unpack2 :: proc(v: ^fx.Node) -> (a, b: ^fx.Node) {
	hi := fx.floor(fx.div(v, 2048))
	return fx.div(hi, 2047), fx.div(fx.sub(v, fx.mul(hi, 2048)), 2047)
}

// The four lights' shadows of a surface buffer pixel (pack2 in its r and g)
unpack_shadows :: proc(s: ^fx.Node) -> ^fx.Node {
	a, b := unpack2(component(s, "x"))
	c, d := unpack2(component(s, "y"))
	return fx.rgba(a, b, c, d)
}

// With effects.deferred, what reaches the surfaces the camera sees, at half resolution
// (LAYER_OBJECT_SHADOWS, 32-bit float, keeping its last frame): the room's (where the
// G-buffer holds no object, and only while the room is shown, param room_on) and the
// objects', in place of the room's shadow buffer (shadow_buffer_look) and the objects'
// (object_shadow_look), which this does the work of in one pass. Each pixel takes the
// surface of one full-resolution pixel of its four (the top left one: its G-buffer value and
// the camera's ray through it). Lights 0..3 as those do: two traced a frame, the other two
// from the last frame where the point was then (carried with its object, carried_back; the
// room stands still), bilinear from the four pixels around; and the objects' occlusion
// (scene_occlusion; the room's is the air buffer's). Per pixel: lights 0 and 1 (r) and 2 and
// 3 (g) as pack2 packs them, the surface's key (0 for the room, object_key for an object)
// plus its occlusion times GBUFFER_OCCLUSION (b), and the distance to it along the ray (a).
surface_buffer_look :: proc(effects: Effects) -> ^fx.Node {
	full := fx.mul(fx.px(), 0.5) // a full-resolution pixel (px() is this buffer's)
	at := fx.sub(fx.world(), fx.mul(full, 0.5))
	g := fx.layer_sample(LAYER_OBJECT_GBUFFER, at)
	ray := camera_ray_at(at)
	is_object := fx.step(1e-4, component(g, "z")) // or a letter
	room_on := fx.param("room_on", f32(1))
	key := fx.mul(component(g, "w"), is_object)
	in_scene := fx.step(0.5, key)
	is_letter := fx.mul(is_object, fx.step(key, LETTER_KEY + 0.5))
	number := fx.sub(key, 1)
	room := room_hit(ray)
	t := fx.mix(room.exit, component(g, "z"), is_object)
	pos := fx.add(ray.origin, fx.mul(ray.dir, t))
	// An object's normal: the gradient of the scene's exact shapes (towards the camera for
	// one not in the scene); a letter's from the G-buffer (letter_gbuffer_look)
	scene_normal := fx.gate(
		fx.mul(is_object, in_scene),
		fx.shape_normal(room_scene(exact = true), pos),
	)
	facing := fx.mix(fx.neg(ray.dir), scene_normal, in_scene)
	facing = fx.mix(facing, fx.gate(is_letter, oct_decode(fx.swizzle(g, "xy"))), is_letter)
	normal := fx.mix(room.normal, facing, is_object)
	// A letter leaves out its proxies in the scene, which are coarser than it (param array
	// letter_skip: per letter the first and last of their numbers, update_scene); the rest
	// nothing
	skips := fx.param_array("letter_skip", LOGO_LETTERS * 4)
	letter := fx.sub(LETTER_KEY, key)
	letter_range := fx.mix(
		fx.to_node([2]f32{-1, -1}),
		fx.gate(is_letter, fx.swizzle(fx.array4(skips, fx.mul(letter, 4)), "xy")),
		is_letter,
	)
	values: fx.Expr = [4]f32{}
	shown := fx.max(is_object, room_on)
	if effects.shadows {
		// Its kind and lights from its record in the scene (SCENE_RECORD); the room and an
		// object not in the scene trace all four
		is_convex := convex(component(fx.scene_record4(number, 0), "w"))
		mask := fx.mix(f32(15), component(fx.scene_record4(number, 4), "w"), in_scene)
		object_skip := fx.sub(fx.mul(key, fx.mul(is_convex, in_scene)), 1)
		skip := fx.mix(fx.mul([2]f32{1, 1}, object_skip), letter_range, is_letter)
		pix := camera_pixel()
		off := fx.add(pos, fx.mul(normal, fx.add(0.002, fx.mul(fx.mul(t, pix), 2))))
		odd := fx.mul(fx.fract(fx.mul(fx.frame_number(), 0.5)), 2) // 0 or 1
		even := fx.sub(1, odd)
		traced := fx.mul(fx.rgba(even, even, odd, odd), shown)
		fresh := scene_shadows(off, normal, mask, skip, traced)
		was := fx.mix(pos, carried_back(pos, number), in_scene)
		held := surface_history(fx.swizzle(fx.previous_screen(was), "xy"))
		shadow := fx.mix(held, fresh, traced)
		values = fx.rgba(
			pack2(component(shadow, "x"), component(shadow, "y")),
			pack2(component(shadow, "z"), component(shadow, "w")),
			0,
			0,
		)
	}
	id := key
	if effects.occlusion {
		sky := fx.gate(is_object, scene_occlusion(pos, normal, letter_range))
		id = fx.add(key, fx.mul(sky, GBUFFER_OCCLUSION))
	}
	values = fx.add(values, fx.rgba(0, 0, id, t))
	return fx.gate(shown, values)
}

// The surface buffer's shadows (unpack_shadows) as it was in the last frame at virtual
// position `at`, bilinear between its four pixels around
surface_history :: proc(at: ^fx.Node) -> ^fx.Node {
	texel := fx.px() // the buffer's pixel
	u := fx.sub(fx.div(at, texel), 0.5)
	base := fx.floor(u)
	f := fx.sub(u, base)
	fx_, fy := component(f, "x"), component(f, "y")
	sum: ^fx.Node
	for k in 0 ..< 4 {
		dx, dy := f32(k & 1), f32(k >> 1)
		s := fx.layer_history(
			LAYER_OBJECT_SHADOWS,
			fx.mul(fx.add(base, [2]f32{dx + 0.5, dy + 0.5}), texel),
		)
		wx := fx_ if dx > 0 else fx.sub(1, fx_)
		wy := fy if dy > 0 else fx.sub(1, fy)
		v := fx.mul(unpack_shadows(s), fx.mul(wx, wy))
		sum = v if k == 0 else fx.add(sum, v)
	}
	return sum
}

// The shadows and occlusion at this pixel of a surface with key `key` (0: the room) at
// distance `t`, from the surface buffer (surface_buffer_look): of its four pixels around,
// those that hold the same surface at about the same distance, weighted as bilinear
// filtering weights them; all four as they are if none does. nil for what isn't asked for.
surface_values :: proc(t, key: fx.Expr, shadows, occlusion: bool) -> (shadow, sky: ^fx.Node) {
	if !shadows && !occlusion {
		return
	}
	texel := fx.mul(fx.px(), f32(OBJECT_SHADOW_DIVISOR)) // a buffer pixel, in virtual units
	u := fx.sub(fx.div(fx.world(), texel), 0.5)
	base := fx.floor(u)
	f := fx.sub(u, base)
	fx_, fy := component(f, "x"), component(f, "y")
	sum, plain: [2]^fx.Node
	weights: ^fx.Node
	for k in 0 ..< 4 {
		dx, dy := f32(k & 1), f32(k >> 1)
		at := fx.mul(fx.add(base, [2]f32{dx + 0.5, dy + 0.5}), texel)
		s := fx.layer_sample(LAYER_OBJECT_SHADOWS, at)
		values: [2]^fx.Node
		if shadows {
			values[0] = unpack_shadows(s)
		}
		if occlusion {
			values[1] = fx.div(fx.fract(component(s, "z")), GBUFFER_OCCLUSION)
		}
		wx := fx_ if dx > 0 else fx.sub(1, fx_)
		wy := fy if dy > 0 else fx.sub(1, fy)
		b := fx.mul(wx, wy)
		gap := fx.abs(fx.sub(component(s, "w"), t))
		same := fx.mul(
			fx.step(fx.abs(fx.sub(fx.floor(component(s, "z")), key)), 0.5),
			fx.step(gap, fx.add(0.05, fx.mul(t, 0.02))),
		)
		w := fx.mul(b, same)
		weights = w if k == 0 else fx.add(weights, w)
		for v, i in values {
			if v == nil {
				continue
			}
			if k == 0 {
				sum[i], plain[i] = fx.mul(v, w), fx.mul(v, b)
			} else {
				sum[i] = fx.add(sum[i], fx.mul(v, w))
				plain[i] = fx.add(plain[i], fx.mul(v, b))
			}
		}
	}
	matched := fx.step(1e-5, weights)
	result: [2]^fx.Node
	for i in 0 ..< 2 {
		if sum[i] != nil {
			result[i] = fx.mix(plain[i], fx.div(sum[i], fx.max(weights, 1e-5)), matched)
		}
	}
	return result[0], result[1]
}

// Where the point `pos` of scene object `number` was in the last frame: in the object's space
// now, then in the room as the object was (its record in the scene holds where it was and
// how it was turned, SCENE_RECORD)
carried_back :: proc(pos, number: ^fx.Node) -> ^fx.Node {
	c := fx.scene_record4(number, 0)
	local := to_object(
		fx.scene_record4(number, 4),
		fx.scene_record4(number, 8),
		fx.scene_record4(number, 12),
		fx.sub(pos, xyz(c)),
	)
	return fx.sum(
		fx.scene_record4(number, 20),
		fx.mul(fx.scene_record4(number, 24), component(local, "x")),
		fx.mul(fx.scene_record4(number, 28), component(local, "y")),
		fx.mul(fx.scene_record4(number, 32), component(local, "z")),
	)
}

// The objects' shadows and occlusion at this pixel of an object (object_look), from the
// half-resolution buffers: the shadows (with `shadows`) from the one object_shadow_look fills,
// the occlusion (with `occlusion`) from the G-buffer (object_gbuffer_look). Of the four buffer
// pixels around it, those that hold the same object (its number + 1, `place`) at about the
// same distance `t`, weighted as bilinear filtering weights them, so that another object's
// values or the room's don't bleed in at its outline; all four as they are if none does (a
// part thinner than a buffer pixel). nil for what isn't asked for.
buffered_surface :: proc(t, place: ^fx.Node, shadows, occlusion: bool) -> (shadow, sky: ^fx.Node) {
	if !shadows && !occlusion {
		return
	}
	texel := fx.mul(fx.px(), f32(OBJECT_SHADOW_DIVISOR)) // a buffer pixel, in virtual units
	u := fx.sub(fx.div(fx.world(), texel), 0.5)
	base := fx.floor(u)
	f := fx.sub(u, base)
	fx_, fy := component(f, "x"), component(f, "y")
	// Per pixel: the shadows (rgba) and the occlusion (x), weighted (sum) and as they are
	// (plain)
	sum, plain: [2]^fx.Node
	weights: ^fx.Node
	for k in 0 ..< 4 {
		dx, dy := f32(k & 1), f32(k >> 1)
		at := fx.mul(fx.add(base, [2]f32{dx + 0.5, dy + 0.5}), texel)
		g := fx.layer_sample(LAYER_OBJECT_GBUFFER, at)
		values: [2]^fx.Node
		if shadows {
			values[0] = fx.layer_sample(LAYER_OBJECT_SHADOWS, at)
		}
		if occlusion {
			values[1] = fx.div(fx.fract(component(g, "w")), GBUFFER_OCCLUSION)
		}
		wx := fx_ if dx > 0 else fx.sub(1, fx_)
		wy := fy if dy > 0 else fx.sub(1, fy)
		b := fx.mul(wx, wy)
		gap := fx.abs(fx.sub(component(g, "z"), t))
		same := fx.mul(
			fx.step(fx.abs(fx.sub(fx.floor(component(g, "w")), place)), 0.5),
			fx.step(gap, fx.add(0.05, fx.mul(t, 0.02))),
		)
		w := fx.mul(b, same)
		weights = w if k == 0 else fx.add(weights, w)
		for v, i in values {
			if v == nil {
				continue
			}
			if k == 0 {
				sum[i], plain[i] = fx.mul(v, w), fx.mul(v, b)
			} else {
				sum[i] = fx.add(sum[i], fx.mul(v, w))
				plain[i] = fx.add(plain[i], fx.mul(v, b))
			}
		}
	}
	matched := fx.step(1e-5, weights)
	result: [2]^fx.Node
	for i in 0 ..< 2 {
		if sum[i] != nil {
			result[i] = fx.mix(plain[i], fx.div(sum[i], fx.max(weights, 1e-5)), matched)
		}
	}
	return result[0], result[1]
}

// ---------------------------------------------------------------------------------------
// The logo: letters made of capsules (tubes with round ends) of radius LOGO_TUBE, so every
// edge and corner is round and a ray finds them in closed form. Joined end to end with the
// same radius, capsules make one smooth tube. Params: ca<k>/cb<k> = the ends of capsule k
// (w 0); `neighbors` = the NEIGHBORS nearest objects' occluding capsules.

// Where a ray (unit dir) comes closest to the segment a-b: how far along the ray (0 if the
// closest point is behind its origin) and how far apart they are there
segment_approach :: proc(origin, dir, a, b: ^fx.Node) -> (t, gap: ^fx.Node) {
	ba := fx.sub(b, a)
	oa := fx.sub(origin, a)
	baba := fx.dot(ba, ba)
	bard := fx.dot(ba, dir)
	rdoa := fx.dot(dir, oa)
	s := fx.saturate(
		fx.div(
			fx.sub(fx.dot(ba, oa), fx.mul(bard, rdoa)),
			fx.max(fx.sub(baba, fx.mul(bard, bard)), 1e-6),
		),
	)
	t = fx.max(fx.sub(fx.mul(bard, s), rdoa), 0)
	gap = fx.length(fx.sub(fx.add(oa, fx.mul(dir, t)), fx.mul(ba, s)))
	return
}

// Where a ray enters the capsule a-b of radius r (iquilezles.org/articles/intersectors): the
// infinite cylinder around the segment, and if it lands beyond either end, that end's
// sphere. hit is 1 if it does at all.
capsule_hit :: proc(ray: Ray, a, b: ^fx.Node, r: fx.Expr) -> (t, hit: ^fx.Node) {
	ba := fx.sub(b, a)
	oa := fx.sub(ray.origin, a)
	baba := fx.dot(ba, ba)
	bard := fx.dot(ba, ray.dir)
	baoa := fx.dot(ba, oa)
	qa := fx.max(fx.sub(baba, fx.mul(bard, bard)), 1e-6)
	qb := fx.sub(fx.mul(baba, fx.dot(ray.dir, oa)), fx.mul(baoa, bard))
	qc := fx.sub(fx.mul(baba, fx.sub(fx.dot(oa, oa), fx.mul(r, r))), fx.mul(baoa, baoa))
	h := fx.sub(fx.mul(qb, qb), fx.mul(qa, qc))
	body_t := fx.div(fx.sub(fx.neg(qb), fx.sqrt(h)), qa)
	along := fx.add(baoa, fx.mul(body_t, bard))
	on_body := fx.mul(fx.step(0, along), fx.step(along, baba))
	end := fx.sub(ray.origin, fx.mix(b, a, fx.step(along, 0)))
	eb := fx.dot(ray.dir, end)
	he := fx.sub(fx.mul(eb, eb), fx.sub(fx.dot(end, end), fx.mul(r, r)))
	t = fx.mix(fx.sub(fx.neg(eb), fx.sqrt(he)), body_t, on_body)
	hit = fx.mul(fx.step(0, h), fx.max(on_body, fx.step(0, he)))
	return
}

// What a shiny surface sees of the room along dir, softened into a gradient: the floor's
// tones below, the walls around (brightest at the horizon), the ceiling above, under an
// even ENV_LIGHT. Exact faces with hard edges between them would break up into blotches
// on crinkled foil; the lights themselves show as specular highlights.
room_env :: proc(dir: ^fx.Node) -> ^fx.Node {
	up := component(dir, "y")
	floor := fx.mix(linear(FLOOR_TILE_A), linear(FLOOR_TILE_B), 0.5)
	env := fx.mix(floor, linear(WALL), fx.smoothstep(-0.45, 0.05, up))
	env = fx.mix(env, linear(CEILING), fx.smoothstep(0.2, 0.8, up))
	horizon := fx.exp(fx.neg(fx.mul(fx.mul(up, up), 40)))
	return fx.mul(env, fx.mul(fx.add(1, fx.mul(horizon, 0.5)), ENV_LIGHT))
}

// A letter as a balloon of silver foil. The ray takes the nearest of the letter's capsules;
// where it enters none (edge pixels), the one it passes closest to, shaded at that closest
// point, coverage from the closest pass. The capsules' shading is smoothed across the
// joints of a line: at each end the surface is shaded as if the tube ran along the average
// direction of the two capsules meeting there (blended along the capsule), so a curve made
// of straight pieces shades as a curve. The free ends of a line keep their round caps. The
// foil mirrors the room (room_env), has small crinkles and a seam round its edge, where its
// front and back sheets meet (across `facing`). Params: ca<k>/cb<k> = the ends of capsule
// k (w 0), facing, pivot (the letter's middle, for the crinkles), `neighbors` = the
// NEIGHBORS nearest objects' occluding capsules. Its cables are cables_look's.
// With effects.deferred (and not `mirror`) the letter isn't traced: the G-buffer
// (letter_gbuffer_look) holds where the camera's rays meet it and its smooth normal there,
// at the pixels holding its key (param `key`), and the surface buffer its shadows and
// occlusion.
logo_look :: proc(capsules: []Capsule, effects: Effects, mirror := false) -> ^fx.Node {
	deferred := effects.deferred && !mirror
	ray := camera_ray()
	pos, smooth, shade_t, coverage: ^fx.Node
	key := fx.param("key", f32(LETTER_KEY))
	if deferred {
		g := fx.layer_sample(LAYER_OBJECT_GBUFFER, fx.world())
		shade_t = component(g, "z")
		pos = fx.add(ray.origin, fx.mul(ray.dir, shade_t))
		smooth = oct_decode(fx.swizzle(g, "xy"))
		coverage = fx.mul(
			fx.step(1e-4, shade_t),
			fx.step(fx.abs(fx.sub(component(g, "w"), key)), 0.5),
		)
	} else {
		pos, smooth, shade_t, coverage = letter_hit(capsules, ray)
	}
	// Crinkles: a few crossed, wavering ripples in the letter's own frame
	q := fx.sub(pos, fx.param("pivot", [4]f32{0, 0, 0, 0}))
	ripple :: proc(q: ^fx.Node, k, warp: [4]f32, amount: f32) -> ^fx.Node {
		return fx.sin(fx.add(fx.dot(q, k), fx.mul(fx.sin(fx.dot(q, warp)), amount)))
	}
	coarse := fx.rgba(
		ripple(q, {31, 17, 23, 0}, {11, -19, 7, 0}, 1.7),
		ripple(q, {-13, 29, 19, 0}, {17, 5, -23, 0}, 1.3),
		ripple(q, {19, -23, 31, 0}, {-7, 13, 11, 0}, 1.9),
		0,
	)
	fine := fx.rgba(
		ripple(q, {-67, 53, 41, 0}, {29, 37, -17, 0}, 2.1),
		ripple(q, {47, 61, -59, 0}, {-31, 23, 19, 0}, 1.6),
		ripple(q, {71, -43, 37, 0}, {13, -41, 27, 0}, 2.4),
		0,
	)
	// The seam: where the surface turns side-on to the letter's facing, the front and back
	// sheets welded together, a dark groove with a bright ridge along it; the foil bunches up
	// in crinkles towards it
	facing := fx.param("facing", [4]f32{0, 0, -1, 0})
	side := fx.abs(fx.dot(smooth, facing))
	seam := fx.sub(1, fx.smoothstep(0, 0.07, side))
	ridge := fx.mul(fx.smoothstep(0.05, 0.1, side), fx.sub(1, fx.smoothstep(0.1, 0.17, side)))
	bunch := fx.add(0.3, fx.mul(fx.sub(1, fx.smoothstep(0, 0.4, side)), 1.9))
	crinkle := fx.mul(fx.add(coarse, fx.mul(fine, 0.5)), fx.mul(bunch, FOIL_CRINKLE))
	normal := normalize3(fx.add(smooth, crinkle))
	silver := linear(FOIL)
	surface := Surface {
		pos       = pos,
		normal    = normal,
		view      = fx.neg(ray.dir),
		albedo    = fx.to_node(silver * FOIL_DIFFUSE),
		specular  = FOIL_SPECULAR,
		shininess = FOIL_SHININESS,
	}
	shadow: fx.Expr = [4]f32{1, 1, 1, 1}
	occlusion: ^fx.Node
	if deferred {
		held_shadow, held_sky := surface_values(shade_t, key, effects.shadows, effects.occlusion)
		if effects.shadows {
			shadow = held_shadow
		}
		if effects.occlusion {
			occlusion = fx.mul(held_sky, floor_contact(pos, normal))
		}
	} else {
		neighbors := fx.param_array("neighbors", NEIGHBORS * fx.CAPSULE3_STRIDE)
		if effects.shadows {
			shadow = fx.capsule_shadows(pos, lights_list(), neighbors, 0, NEIGHBORS, LIGHT_SIZE)
		}
		if effects.occlusion {
			occlusion = fx.mul(
				fx.capsule_occlusion(pos, normal, neighbors, 0, NEIGHBORS),
				floor_contact(pos, normal),
			)
		}
	}
	light := shade(surface, shadow, f32(-1), occlusion)
	// The foil mirrors the room
	d := ray.dir
	bounce := fx.sub(d, fx.mul(normal, fx.mul(fx.dot(d, normal), 2)))
	light = fx.add(light, fx.mul(room_env(bounce), silver * FOIL_MIRROR))
	light = fx.mul(light, fx.add(fx.sub(1, fx.mul(seam, 0.6)), fx.mul(ridge, 0.35)))
	return finish_object(light, coverage, ray, shade_t, effects, mirror)
}

// A letter in the objects' G-buffer (object_gbuffer_look), with effects.deferred: where the
// camera's rays meet it (letter_hit), as the objects' pixels have it, but its smooth normal
// (oct_encode) in place of the motion, and its key (param `key`: LETTER_KEY - its number),
// below 0.5 like the keys of objects outside the scene, so that the temporal layer takes it
// to stand still (it moves too little to matter)
letter_gbuffer_look :: proc(capsules: []Capsule) -> ^fx.Node {
	_, smooth, t, coverage := letter_hit(capsules, camera_ray())
	e := oct_encode(smooth)
	key := fx.param("key", f32(LETTER_KEY))
	values := fx.rgba(component(e, "x"), component(e, "y"), t, key)
	return fx.depth(values, t, fx.step(0.5, coverage))
}

// Where the ray meets a letter (its capsules: params ca<k>/cb<k>): the point to shade (the
// nearest tube's hit, or on a miss its closest pass), the tube's smooth normal there (taken
// across the direction blended between its joints, so that a curve of straight pieces
// shades smoothly), how far along the ray, and the pixel's coverage
letter_hit :: proc(capsules: []Capsule, ray: Ray) -> (pos, smooth, shade_t, coverage: ^fx.Node) {
	ends := make([][2]^fx.Node, len(capsules), context.temp_allocator)
	for k in 0 ..< len(capsules) {
		ends[k] = {
			fx.param(logo_a_names[k], [4]f32{0, 0, 0, 0}),
			fx.param(logo_b_names[k], [4]f32{0, 1, 0, 0}),
		}
	}
	// Besides its ends, the chosen one brings the far ends of its neighbors on the line (its
	// own where it has none), for the directions across its joints
	key: ^fx.Node
	seg_a, seg_b, before, after, free: ^fx.Node
	for c, k in capsules {
		a, b := ends[k][0], ends[k][1]
		k_before := ends[c.prev][0] if c.prev >= 0 else a
		k_after := ends[c.next][1] if c.next >= 0 else b
		k_free := fx.to_node([2]f32{1 if c.prev < 0 else 0, 1 if c.next < 0 else 0})
		k_key, k_t, cover := tube_approach(ray, a, b, LOGO_TUBE)
		if key == nil {
			key, shade_t, coverage = k_key, k_t, cover
			seg_a, seg_b, before, after, free = a, b, k_before, k_after, k_free
			continue
		}
		closer := fx.step(k_key, key)
		key = fx.min(key, k_key)
		shade_t = fx.mix(shade_t, k_t, closer)
		seg_a = fx.mix(seg_a, a, closer)
		seg_b = fx.mix(seg_b, b, closer)
		before = fx.mix(before, k_before, closer)
		after = fx.mix(after, k_after, closer)
		free = fx.mix(free, k_free, closer)
		coverage = fx.max(coverage, cover)
	}
	pos = fx.add(ray.origin, fx.mul(ray.dir, shade_t))
	ba := fx.sub(seg_b, seg_a)
	along := fx.div(fx.dot(fx.sub(pos, seg_a), ba), fx.dot(ba, ba))
	clamped := fx.saturate(along)
	out := fx.sub(pos, fx.add(seg_a, fx.mul(ba, clamped))) // from the center line
	// Taken across the direction blended between the joints' (each across its two
	// capsules), except on a free end's cap
	tangent := normalize3(
		fx.mix(normalize3(fx.sub(seg_b, before)), normalize3(fx.sub(after, seg_a)), clamped),
	)
	on_cap := fx.add(
		fx.mul(fx.step(along, 0), component(free, "x")),
		fx.mul(fx.step(1, along), component(free, "y")),
	)
	smooth = normalize3(
		fx.sub(out, fx.mul(tangent, fx.mul(fx.dot(out, tangent), fx.sub(1, on_cap)))),
	)
	return
}

// Thin cables (CABLE_RADIUS) holding the letters down, `count` of them in one entity (the
// letters' front cables, drawn after the letters, or their back cables, drawn before), so
// that a letter's quad needn't reach down to the floor. Shaded plainly, without shadows or
// occlusion: too thin to show them. Params: wa<k>/wb<k> = the ends of cable k.
cables_look :: proc(count: int, effects: Effects, mirror := false) -> ^fx.Node {
	ray := camera_ray()
	key, shade_t, coverage, seg_a, seg_b: ^fx.Node
	for k in 0 ..< count {
		a, b :=
			fx.param(cable_a_names[k], [4]f32{0, 1, 0, 0}),
			fx.param(cable_b_names[k], [4]f32{0, 0, 0, 0})
		k_key, k_t, cover := tube_approach(ray, a, b, CABLE_RADIUS)
		if key == nil {
			key, shade_t, coverage, seg_a, seg_b = k_key, k_t, cover, a, b
			continue
		}
		closer := fx.step(k_key, key)
		key = fx.min(key, k_key)
		shade_t = fx.mix(shade_t, k_t, closer)
		seg_a = fx.mix(seg_a, a, closer)
		seg_b = fx.mix(seg_b, b, closer)
		coverage = fx.max(coverage, cover)
	}
	pos := fx.add(ray.origin, fx.mul(ray.dir, shade_t))
	ba := fx.sub(seg_b, seg_a)
	out := fx.sub(
		pos,
		fx.add(
			seg_a,
			fx.mul(ba, fx.saturate(fx.div(fx.dot(fx.sub(pos, seg_a), ba), fx.dot(ba, ba)))),
		),
	)
	surface := Surface {
		pos       = pos,
		normal    = normalize3(out),
		view      = fx.neg(ray.dir),
		albedo    = fx.to_node(linear(CABLE)),
		specular  = 0.15,
		shininess = 12,
	}
	light := shade(surface, [4]f32{1, 1, 1, 1}, f32(-1), nil)
	return finish_object(light, coverage, ray, shade_t, effects, mirror)
}

// Of a tube a-b of radius r: the key that orders the tubes of a look (the distance to the
// ray's hit, or past 100 by how far it misses: hits come first), where to shade it (the
// hit, or on a miss the closest pass) and the pixel's coverage (from the closest pass)
tube_approach :: proc(ray: Ray, a, b: ^fx.Node, r: fx.Expr) -> (key, t, coverage: ^fx.Node) {
	hit_t, hit := capsule_hit(ray, a, b, r)
	near_t, gap := segment_approach(ray.origin, ray.dir, a, b)
	miss := fx.sub(gap, r)
	coverage = fx.saturate(fx.sub(0.5, fx.div(miss, fx.mul(fx.max(near_t, 0.1), camera_pixel()))))
	return fx.mix(fx.add(miss, 100), hit_t, hit), fx.mix(near_t, hit_t, hit), coverage
}

// The end of a letter's or cable's look: through the air, on the screen or in the
// reflection, only where it covers the pixel
finish_object :: proc(
	light: ^fx.Node,
	coverage: ^fx.Node,
	ray: Ray,
	t: ^fx.Node,
	effects: Effects,
	mirror: bool,
	loc := #caller_location,
) -> ^fx.Node {
	light := light
	if mirror {
		if effects.haze {
			light = fx.mul(light, haze_through(t)) // the air's own light is the room's
		}
		return fx.depth(
			reflected(fx.gate(coverage, light), coverage, ray, loc),
			t,
			coverage,
			loc = loc,
		)
	}
	if effects.haze {
		light = with_haze(light, ray, t)
	}
	return fx.depth(
		finish(fx.gate(coverage, with_water(light, ray, t)), coverage, loc),
		t,
		coverage,
		loc = loc,
	)
}

// ---------------------------------------------------------------------------------------
// A light's glowing core, drawn additively over everything; vis fades it where something
// stands between it and the camera. Params: glow = sRGB color, vis. With haze the air
// makes the halo, so the drawn one is fainter. In the reflection (mirror) it is light added
// to the layer's premultiplied image, covering nothing, as strong as the floor reflects
// where it shows (param reflect).

light_glow_look :: proc(effects: Effects, mirror := false) -> ^fx.Node {
	r := fx.div(fx.length(fx.coord()), fx.mul(component(fx.size(), "x"), 0.5))
	halo := fx.falloff(r, .Soft)
	core := fx.sub(1, fx.smoothstep(0.08, 0.16, r))
	color := fx.mix(fx.param("glow", [4]f32{1, 1, 1, 1}), [4]f32{1, 1, 1, 1}, core)
	halo_strength: f32 = 0.25 if effects.haze && !mirror else 0.55 // the reflection has no haze around the light
	strength := fx.mul(fx.add(fx.mul(halo, halo_strength), core), fx.param("vis", f32(1)))
	if mirror {
		// In the reflection's layer, below the tone map: the display light added over the
		// floor, as linear light (as_light)
		return as_light(
			fx.mul(color, fx.mul(strength, fx.param("reflect", f32(0.2)))),
			GLOW_FLOOR,
			fx.param("exposure", f32(1)),
		)
	}
	return fx.mask(color, strength)
}

// Black over the whole screen, as opaque as the param fade (0..1)
fade_look :: proc() -> ^fx.Node {
	return fx.rgba(0, 0, 0, fx.param("fade", f32(1)))
}
