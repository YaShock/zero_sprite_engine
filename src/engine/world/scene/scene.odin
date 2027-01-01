// The benchmark scenes' file (../courtyard/*.json, shared with ZSE and Godot) read into
// NME's two levels: prototypes (shapes in their own frame) and instances (a prototype placed
// in the world). Every house entry with the same parameters (and the same variant, if any) is
// generated once and placed as many times as the file names it: 18 identical houses are one
// prototype of ~1,000 shapes and 18 instances, not 18,000 shapes.
//
// Prototype 0 is the world: the file's boxes and props, in world coordinates, placed once.
// The ground is not a shape: a plane at y = 0 of the file's size, met exactly; or a land (ground.land, ../land): hills over any distance.
package scene

import surface "../../surface"
import gen "../gen"
import "../land"
import sh "../shape"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

Material :: struct {
	albedo:            [3]f32,
	roughness:         f32,
	metallic:          f32,
	no_specular:       bool,
	ior:               f32, // E3f: its refractive index (0: 1.5, 4% straight on): its reflectance (lib/pbr.glsl's f0)
	surface:           string, // a shared-library surface (faces.odin: with set, under, ground, mirror, on any shape)
	emission:          [3]f32, // E3: its glow's colour (sRGB) and strength (radiance, as Blender's Emission Strength)
	emission_strength: f32,
	light_strength:    f32, // E3i: its glow light's strength, if not emission_strength's (a lit window: the glass shows a fire-lit room, its light the fire's)
	emission_as_flame: bool, // 2026-12-24: a portal's light: its strength real, shown at the flames' own exposure and reaching by their rule
	emission_unlit:    bool, // E3: no light of its own (world/lights.odin's glow lights): its glow reaches the scene only through the GI
	light_range:       f32, // E3: where its glow light ends (m; 0: world/lights.odin's LIGHT_RADIUS; no further than its 0.01 lux)
}

// E3: a point or spot light, as Blender's: power in watts (a point light sends power / 4π W/sr every
// way; a spot is one masked by its cone)
Light_Ref :: struct {
	name:  string,
	kind:  string, // point (default) or spot
	at:    [3]f32,
	color: [3]f32, // sRGB (default white)
	power: f32, // W
	range: f32, // m; 0: world/lights.odin's LIGHT_RADIUS, 10 m (no further than its 0.01 lux)
	aim:   [3]f32, // a spot: the point it shines at
	size:  f32, // a spot: its cone, degrees across (Blender's Spot Size)
	blend: f32, // a spot: Blender's Spot Blend
	orbit: Orbit, // moving: round a circle (radius 0: still at `at`)
}

// E4 (2026-12-19): a fire: its flames on the ground at `at` (its foot the parameters' base_height
// above), drawn and lit by a shared-library effect (params: its file, from the scene file's folder,
// assets/effects/fire.json's form); seed: its own flames' pattern
Fire_Ref :: struct {
	name:   string,
	at:     [3]f32,
	params: string,
	seed:   int,
	sparks: string, // their parameters file (assets/effects/sparks.json); none: no sparks
	glow:   string, // the glow in the air close round it (assets/effects/glow.json); none: none
	smoke:  string, // the stream of smoke over it (assets/effects/smoke.json); none: none
}

Orbit :: struct {
	center:  [3]f32, // the circle's middle (and the light's height)
	radius:  f32,
	seconds: f32, // a turn (below 0: the other way)
	phase:   f32, // degrees at t = 0, from +x towards +z
}

// Where an orbiting light is at time t (s)
orbit_at :: proc(o: Orbit, t: f32) -> [3]f32 {
	a := o.phase * math.RAD_PER_DEG + (2 * math.PI * t / o.seconds if o.seconds != 0 else 0)
	return o.center + {o.radius * math.cos(a), 0, o.radius * math.sin(a)}
}

Box_Ref :: struct {
	name:     string,
	center:   [3]f32,
	size:     [3]f32, // whole size
	material: string,
}

Prop_Ref :: struct {
	name:        string,
	shape:       string, // sphere, capsule (upright, height caps included), box (size, yaw), look (size, yaw: looks.odin)
	center:      [3]f32,
	radius:      f32,
	height:      f32,
	size:        [3]f32,
	yaw:         f32,
	material:    string,
	facing:      [3]f32, // E3b: a glowing panel (a lit window) shines this way only (0: both ways)
	// 2026-12-20 (the campfire's wood and stones): a capsule given from and to lies between them
	// (radius); a stick is a split piece of wood from `from` to `to`, width × depth across, turned
	// roll degrees round its length, its four long edges cut off by chamfer (shares of the smaller side)
	from, to:    [3]f32,
	width:       f32,
	depth:       f32,
	roll:        f32,
	chamfer:     [4]f32,
	lights_pass: bool, // the point lights' shadow rays pass it (a fire's own wood: its flame's light comes from all round)
	// 2026-12-20: a rock is a box of size (its half sizes' double) turned yaw then tilted roll degrees
	// round its length, its 12 edges and 8 corners cut off at random (seed) by up to cut (a share of
	// its smaller half size); a disc is a low prism of `sides` sides, radius across, height high, its
	// top bevelled into a low mound (an ash bed)
	seed:        u32,
	cut:         f32,
	sides:       int,
	group:       string, // props next to each other in the file with the same group are one instance (one stone of two capsules; a fire's wood): a ray tests their box once
	// 2026-12-31: a shape that is a vfx look (looks.odin): its script (a name in assets/looks or a .look file from the
	// file's folder), look units a metre (1), and its params changed
	look:        string,
	scale:       f32,
	set:         json.Value,
}

// 2026-12-24: cliffs of basalt along a maze's walls (src/engine/world/gen/basalt.odin)
Cliff_Ref :: struct {
	params:  string, // from the file's folder
	at:      [3]f32, // the map's corner
	camp:    string, // what stands in the middle of each plaza (an object's file: Object_Ref); none: nothing
	goblins: string, // the goblins round those (assets/objects/goblins.json); none: none
	banner:  string, // the material (surface: banner) of the goblins' banners round the camps; none: no banners
	torch:   string, // the torches' flames (assets/effects/torch.json); none: no torches. Their materials: torch_iron, torch_wood, torch_head
}

// 2026-12-24: a ready-made object placed (assets/objects/campfire.json): a file of materials, props
// and fires round its own 0 (Inside's form; its paths from its own folder), which become the scene's
Object_Ref :: struct {
	params: string, // from the file's folder
	at:     [3]f32,
	yaw:    f32,
}

// 2026-12-24: a way to another scene (src/demos/town/portals.odin): an object placed, and where it leads
Portal_Ref :: struct {
	params: string, // the object (Object_Ref's)
	at:     [3]f32,
	yaw:    f32, // it faces along z before
	to:     string, // the other scene's file, from this file's folder; one there leads back
	wide:   f32, // m: its opening
}

House_Ref :: struct {
	params: string, // from the file's folder
	at:     [3]f32,
	yaw:    f32,
	seed:   u32, // with amount > 0: a variant (gen.house_mutate)
	amount: f32,
	vacant: bool, // its pilot is away until someone boards it (src/demos/town/gyro.odin)
	inside: string, // from the file's folder: its open doors and furniture (Inside, E6 step 3; none: shut and empty)
}

// A house's inside (../courtyard/house/fit/house2_inside.json): part of its own prototype, so it is
// seen through its panes too. Its "materials" as a scene file's (faces.odin)
Inside :: struct {
	doors: map[string]f32, // an opening's name: degrees it is swung into the room (gen.house_door_swing)
	props: []Prop_Ref, // in the house's frame
	fires: []Fire_Ref, // (a torch: assets/effects/torch.json)
}

View :: struct {
	name:      string,
	eye:       [3]f32,
	look_at:   [3]f32,
	walk_time: f32, // instead of eye and look_at: the walk's camera at this time (s)
	time:      f32, // E3: the clock held at this (s) while the view is shot (0: running), e.g. for moving lights
}

Walk :: struct {
	center:     [2]f32,
	radius:     f32,
	eye_height: f32,
	seconds:    f32,
	turn_in:    f32,
	pitch:      f32,
	look_up:    f32, // E3i: degrees more, now and then: pitch + look_up × max(0, sin(2π t / look_every))²
	look_every: f32, // E3i: seconds (0: 10)
}

File :: struct {
	materials:           map[string]Material,
	ground:              struct {
		size:          [2]f32,
		material:      string,
		land:          land.Recipe, // 2026-12-27: heights by a recipe; `size` is then where one can walk, and every height in the file counts from the ground under it
		forest:        string, // 2026-12-28: a tree's recipe: a forest on the land, by rule (world/forest.odin; FOREST.md)
		forest_under:  []string, // what grows under them: a fern, a low shrub, a bush, a young tree of each kind, in this order
		paved:         struct {
			at:       [2]f32,
			half:     f32,
			material: string,
		}, // on a land: a square of paving, so far each way from its middle (a town's)
		grass:         string, // on its open ground, with a forest: assets/objects/grass.json (GRASS.md)
		forest_second: string, // another kind of tree, in groups among the first and along the edges
	},
	boxes:               []Box_Ref,
	props:               []Prop_Ref,
	houses:              []House_Ref,
	cliffs:              []Cliff_Ref,
	objects:             []Object_Ref,
	portals:             []Portal_Ref,
	sun:                 struct {
		to_sun:       [3]f32,
		color:        [3]f32,
		energy:       f32,
		angular_size: f32, // degrees across (0: a point, hard shadows)
	},
	moon:                struct {
		// E3h: towards the moon (none: no moon); its phase from its angle to the sun
		to_moon: [3]f32,
		off:     bool, // not out until it is switched on (ZSE_WORLD_MOON=on, the menu)
	},
	tonemap:             string, // filmic or linear
	// E3f: the air (src/engine/world/shade/atmosphere.odin): NME's sky, the sun's colour and strength from it
	// (the file's sun color and energy, and sky, are ZSE's and Godot's own)
	atmosphere:          struct {
		haze:          f32, // 0: 1 (a clear day)
		ground_albedo: f32, // 0: 0.2
	},
	// E3b: the camera's exposure, from the sun's and sky's light (world.light_block): `fixed` keeps
	// 1 (as before); `stops` is added; `curve` maps the scene's EV100 to stops (world's EXPOSURE_CURVE)
	exposure:            struct {
		fixed: bool,
		stops: f32,
		curve: [][2]f32,
	},
	// E3k: the look past the eye model (world's eye; tuned to the user's reference game shots), each
	// night part fading in with the night; LOOK_DEFAULT where the file leaves a value out. The town
	// demo reads it again when the file changes (live tuning)
	look:                Look,
	fog:                 Fog, // 2026-12-22: haze and mist (world/fog.odin; none left out). Read again when the file changes
	sky:                 struct {
		energy: f32, // E3: ZSE's and Godot's procedural sky's energy multiplier (0: 1); NME: unused (its sky is the air's, E3f)
	},
	global_illumination: struct {
		enabled:  bool,
		cascades: int, // (ZSE's courtyard's probe grids; unused since 2026-12-19: NME's GI has no grid)
	},
	ambient_occlusion:   struct {
		radius: f32, // metres (S2d; the GI's darkening finer than its surface cells)
	},
	// E2: a breakable wall (rung 6a/6b, courtyard.json; ../courtyard/fracture/fracture.py has the
	// definition): its cells, the hits (times with live), and how the pieces fly off
	destruction:         Destruction,
	camera:              struct {
		fov_y: f32,
		near:  f32,
		far:   f32,
	},
	walk:                Walk,
	views:               []View,
	lights:              []Light_Ref, // E3
	fires:               []Fire_Ref, // E4 (world/fire.odin)
}

// Haze and mist: how far one sees in each (metres, at the ground; 0: none) and the height at which it
// has thinned to 37% (0: 60 m the haze, 1.5 m the mist)
Fog :: struct {
	haze_visibility: f32,
	haze_height:     f32,
	mist_visibility: f32,
	mist_height:     f32,
	mist_valley:     f32, // on a large land: only in valleys this deep (m; 0: in every low place)
	mist_away:       f32, // and only from this far off (m; 0: near too)
}

Look :: struct {
	moon_drawn: f32, // degrees: the moon as drawn (the real one 0.52°; the reference's ~5% of the view's height)
	star_gain:  f32, // the stars' and the Milky Way's light by night, on top of sky_gain
	sky_gain:   f32, // 2026-12-18 (the user: to play with, live): the drawn night sky's, the stars' and the Milky Way's gain over their real light (world.odin's NIGHT_SKY_GAIN its default)
}

// (removed 2026-12-17, the user: moon_halo, the drawn moon halo, only the air's; moon_grey, the disc
// 30% greyed; night_lights, unused since; the shelved moving adaptation's adapt_up, adapt_down, meter)
LOOK_DEFAULT :: Look{3.5, 1.25, 2} // 2026-12-19: star gain 1.25 (the user's menu pick 2026-12-19, debug/town-20261219-012352); 2026-12-18, the user's menu picks (debug/town-20261218-003920): the moon drawn 3.5°, star gain 1, sky gain 2 (were 3.8, 2.5, 8.41)

// E3k: the file's look again (the town demo's live tuning), defaults where it leaves a value out
look_read :: proc(path: string) -> (look: Look, fog: Fog, ok: bool) {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return
	part: struct {
		look: Look,
		fog:  Fog,
	}
	part.look = LOOK_DEFAULT
	if jerr := json.unmarshal(data, &part, allocator = context.temp_allocator); jerr != nil {
		fmt.eprintfln("scene: %s: %v", path, jerr)
		return
	}
	return part.look, part.fog, true
}

Destruction :: struct {
	wall:   string, // the box's name
	cell:   f32,
	layers: int,
	jitter: f32,
	seed:   u32,
	core:   string, // the broken faces' material
	live:   bool, // the hits land at their times in the walk's loop (else all at the start)
	hits:   []struct {
		center: [3]f32,
		radius: f32,
		time:   f32,
	},
	debris: Debris_Params,
}

Debris_Params :: struct {
	direction:                               [3]f32,
	speed, spread, lift, spin:               f32,
	density, restitution, friction, gravity: f32,
}

Prototype :: struct {
	name:   string,
	shapes: [dynamic]sh.Shape, // in the prototype's frame; materials are scene numbers
	lo, hi: [3]f32, // bounds in its frame
	// the shapes in the order: lit, then shadow-only, then the camera's only (sh.Shape fine, relief)
	traced: int, // the first traced shapes are in the shadow rays' bricks
	lit:    int, // the first lit ones in the GI's and AO's (lit <= traced)
	bold:   int, // the first bold ones stand out from its walls and roofs, the rest lie on them (sh.Shape relief, fine): enough for a far shadow (0: all)
	holder: bool, // it holds a flame: that flame's light passes all of it (2026-12-24: a torch's thin iron 30 cm under a 38 cm flame drew one hard stripe down the wall; a real flame's size washes it out)
	voxel:  f32, // m: its bricks' (0: the world's): a cell is 8 across (2026-12-24: a big plain thing needs no fine ones, its shapes are met exactly)
	exact:  bool, // E0: no bricks; each instance holds a few shapes, met exactly (the world's)
	fires:  []Fire_Ref, // its inside's, in its frame
	rooms:  [dynamic][2][3]f32, // E6 step 4: its rooms with an open door (to the walls' outer faces, in its frame)
	wears:  []int, // a part with joints' materials: the file's to the scene's
	joints: []gen.House_Joint, // what turns on it (src/demos/town/rotors.odin)
	pilot:  gen.House_Pilot, // who sits on it (its file's name from here)
	seat:   gen.House_Seat, // and from where it looks
	lit_by: [dynamic]Room, // and each one's doorway and window sizes (E6 step 5; the doorway in its frame)
}

Goblin_Ref :: struct {
	using _: gen.Goblin,
	first:   int, // its parts' first instance (gen.Goblin_Part's order)
	on:      int, // the object's instance it sits on, whose frame it is in (-1: none)
	away:    bool, // it isn't there now: nothing of it is seen (a vacant object's pilot)
}

// 2026-12-30: what turns on an object (src/demos/town/rotors.odin)
Rotor_Ref :: struct {
	joint:      gen.House_Joint,
	body, part: int, // the object's instance and its own
	wears:      []int, // its bands' materials, the scene's numbers
}

Instance :: struct {
	proto:        int,
	first, count: int, // its shapes: the prototype's [first, first + count) (count -1: all)
	at:           [3]f32,
	turn:         matrix[3, 3]f32, // world from prototype (columns)
	lo, hi:       [3]f32, // world bounds
	hangs:        f32, // m: it hangs that far from its top edge and moves in the air (world/sway.odin; 0: it doesn't)
	rest:         [3]f32, // where it was placed, and its yaw (degrees)
	yaw:          f32,
	hinge:        [3]f32, // a loose end of it: turning about here too, in the same frame
	loose:        bool,
	bend:         f32, // and by how much now (its tangent, outwards)
	let_go:       bool, // it stands and then moves close by: the upscaler lets go of its edges (world/upscale.odin's left_where)
	limb:         bool, // a part of what moves by itself all the time (src/demos/town/goblins.odin): never in the lights' maps nor met by rays
	casts:        bool, // it, among the moving things there now
	shade:        [3]f32, // and its shadow stands that far from it (what is put out of its own viewer's sight: src/demos/town/goblins.odin)
	still:        int, // 1 + its number in the shape map (shape_map.odin); 0: moved since or new (instance_make's)
}

Scene :: struct {
	file:            File,
	path:            string,
	reads:           [dynamic]Read_File, // the files it was read from, the scene file first (reload.odin)
	rest:            u64, // the file's content but its look and fog (rest_sum)
	material_names:  [dynamic]string, // scene material numbers
	ground_material: int,
	land_edits:      []land.Edit, // the land's levelled places
	surfaces:        map[string]Material_Blocks, // the materials with a library surface, by name (faces.odin)
	looks:           [dynamic]Scene_Look, // the look scripts its materials wear, by number (looks.odin)
	shape_looks:     [dynamic]Scene_Look, // the look scripts its shapes are, by number (looks.odin)
	placed_as:       []int, // the file's boxes, then its props: each one's instance (-1: none; a group's share one)
	goblins:         [dynamic]Goblin_Ref,
	rotors:          [dynamic]Rotor_Ref,
	lights_pass:     [dynamic]bool, // 2026-12-20: per world shape (prototype 0), its prop's lights_pass
	face_materials:  int, // the shapes given a face surface (world's scene_faces pass runs with any)
	protos:          [dynamic]Prototype,
	instances:       [dynamic]Instance,
	rooms:           [dynamic]Room, // E6 step 4: the rooms with an open door
	to_key:          [3]f32, // E3h: towards the key light, the one casting shadows (the sun, or the moon by night; world sets it from the sky)
}

// A room one can walk into, in the world: inside where |dot(rows[i].xyz, x) + rows[i].w| <= 1
Room :: struct {
	rows:   [3][4]f32,
	middle: [3]f32,
	radius: f32,
	house:  int, // its house's instance
	door:   [2][3]f32, // its open doorway's corners (low at one jamb, high at the other)
	open:   f32, // m² of doorway
	panes:  f32, // m² of window glass
	area:   f32, // m² of its walls, floor and ceiling
}

load :: proc(path: string) -> (s: Scene, ok: bool) {
	s.path = path
	noted(&s, path)
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("scene: cannot read %s: %v", path, err)
		return
	}
	if !json.is_valid(data) { 	// (json_error: the parser itself may crash on a mistake)
		fmt.eprintln("scene:", json_error(path))
		return
	}
	s.rest = rest_sum(data)
	s.file.look = LOOK_DEFAULT
	s.file.ground.land = land.HILLS
	if jerr := json.unmarshal(data, &s.file); jerr != nil {
		fmt.eprintfln("scene: %s: %v", path, jerr)
		return
	}
	s.ground_material = material(&s, s.file.ground.material)
	if s.file.ground.paved.half > 0 do material(&s, s.file.ground.paved.material)
	if has_land(&s) do onto_land(&s)
	scene_surfaces(&s, data) // faces.odin

	// the objects placed, a cliffs' plazas' among them: their props and fires onto the scene's own
	objects := slice.to_dynamic(s.file.objects, context.temp_allocator)
	for c in s.file.cliffs do if c.camp != "" {
		full, _ := filepath.join({filepath.dir(path), c.params}, context.temp_allocator)
		cp := gen.basalt_load(full) or_continue // (reported below)
		for spot, i in gen.basalt_camps(cp, gen.maze_generate(cp.nodes, cp.plazas, cp.loops, cp.seed, context.temp_allocator)) {
			append(&objects, Object_Ref{c.camp, c.at + {spot.x, 0, spot.y}, f32(i) * 137.5})
		}
	}
	for r in s.file.portals do append(&objects, Object_Ref{r.params, r.at, r.yaw})
	for o in objects do object_place(&s, path, o) or_return

	// prototype 0: the world's boxes and props
	world := Prototype {
		name = "world",
	}
	for b in s.file.boxes {
		append(
			&world.shapes,
			sh.Shape {
				kind = .Box,
				center = b.center,
				size = b.size / 2,
				material = material(&s, b.material),
			},
		)
	}
	resize(&s.lights_pass, len(world.shapes))
	groups := make([dynamic]string, len(world.shapes), context.temp_allocator)
	s.placed_as = make([]int, len(s.file.boxes) + len(s.file.props)) // (first the shape's number)
	for &q, i in s.placed_as do q = i if i < len(world.shapes) else -1
	for p, i in s.file.props {
		// E6: a window's light panel, unlit: left out (it stood behind the glass, which is see-through now)
		if pm, pok := s.file.materials[p.material]; pok && p.facing != {} && pm.emission_strength == 0 && pm.light_strength == 0 do continue
		m := material(&s, p.material)
		defer if len(s.lights_pass) < len(world.shapes) {
			append(&s.lights_pass, p.lights_pass)
			append(&groups, p.group)
		}
		shape: sh.Shape
		sok: bool
		if p.shape == "look" do shape, sok = look_shape(&s, path, p, m)
		else do shape, sok = prop_shape(p, m)
		if sok {
			s.placed_as[len(s.file.boxes) + i] = len(world.shapes)
			append(&world.shapes, shape)
		}
	}
	// E0 (2026-12-12): the file's boxes and props are met exactly, each its own instance (its box
	// the shape's own, so the sun lists, tile lists and AO lists pick it alone); no bricks (30
	// boxes had taken 359 MB of them at 4 cm, and the rays walked their empty cells)
	world.traced, world.lit = len(world.shapes), len(world.shapes)
	world.exact = os.get_env("ZSE_WORLD_OBJECTS", context.temp_allocator) != "bricks" // ZSE_WORLD_OBJECTS=bricks: S0-S3's bricked world, one instance
	// E1: each exact shape is kept about its own middle and its instance placed there, so moving an
	// object (world.move) means the same for the file's boxes as for those a program adds
	middles := make([][3]f32, len(world.shapes), context.temp_allocator)
	if world.exact {
		for &shape, k in world.shapes {
			m := shape.center
			if shape.kind == .Capsule {
				m = (shape.center + shape.size) / 2
				shape.size -= m
			}
			shape.center -= m
			middles[k] = m
		}
	}
	add_proto(&s, world)
	if world.exact {
		// 2026-12-20: a run of props of one group is one instance about their mean middle
		shapes := s.protos[0].shapes[:]
		for k := 0; k < len(shapes); {
			n := 1
			if groups[k] != "" do for k + n < len(shapes) && groups[k + n] == groups[k] do n += 1
			if n == 1 {
				add_instance(&s, 0, middles[k], 0, k, 1)
				k += 1
				continue
			}
			gm: [3]f32
			for j in k ..< k + n do gm += middles[j] / f32(n)
			for j in k ..< k + n {
				dm := middles[j] - gm
				shapes[j].center += dm
				if shapes[j].kind == .Capsule do shapes[j].size += dm
			}
			add_instance(&s, 0, gm, 0, k, n)
			k += n
		}
	} else {
		add_instance(&s, 0, {}, 0)
	}
	of := make([]int, len(s.protos[0].shapes), context.temp_allocator)
	for inst, i in s.instances do for k in 0 ..< inst.count do of[inst.first + k] = i
	for &q in s.placed_as do if q >= 0 do q = of[q]

	for c in s.file.cliffs {
		full, _ := filepath.join({filepath.dir(path), c.params}, context.temp_allocator)
		noted(&s, full)
		cp, cok := gen.basalt_load(full)
		if !cok {
			fmt.eprintfln("scene: cannot read the cliffs %s", full)
			return
		}
		p := Prototype {
			name  = fmt.aprintf("%s", filepath.stem(c.params)),
			voxel = CLIFF_VOXEL,
		}
		m := gen.maze_generate(cp.nodes, cp.plazas, cp.loops, cp.seed, context.temp_allocator)
		p.shapes, p.lit = gen.basalt_generate(cp, m) // (the bounce's rays meet the columns alone)
		if c.camp != "" do gen.basalt_clear(&p.shapes, p.lit, gen.basalt_camps(cp, m), gen.CAMP_BARE)
		for r in s.file.portals do gen.basalt_clear(&p.shapes, p.lit, {(r.at - c.at).xz}, PORTAL_BARE)
		pack := make([dynamic]gen.Goblin, context.temp_allocator)
		if c.goblins != "" {
			goblins_load(&s, path, c, gen.basalt_camps(cp, m), &pack) or_return
			feet := make([dynamic][2]f32, context.temp_allocator)
			for g in pack do append(&feet, (g.at - c.at).xz)
			gen.basalt_clear(&p.shapes, p.lit, feet[:], GOBLIN_BARE)
		}
		defer goblins_place(&s, pack[:], nil)
		p.traced = len(p.shapes)
		names := [2]int{material(&s, cp.material), material(&s, cp.rubble_material)}
		for &shape in p.shapes do shape.material, shape.core = names[shape.material], names[shape.material]
		add_instance(&s, add_proto(&s, p), c.at, 0)
		spots := gen.basalt_torches(cp, m, p.shapes[:], p.lit) if c.torch != "" else nil
		defer delete(spots)
		banners: []gen.Banner
		if c.banner != "" {
			clear_of := make([dynamic][2]f32, context.temp_allocator)
			for spot in spots do append(&clear_of, spot.at.xz)
			for r in s.file.portals do append(&clear_of, (r.at - c.at).xz)
			from := time.tick_now()
			defer fmt.printfln(
				"banners: hung in %.0f ms",
				time.duration_milliseconds(time.tick_since(from)),
			)
			banners = gen.basalt_banners(
				cp,
				p.shapes[:p.lit],
				gen.basalt_camps(cp, m),
				clear_of[:],
			)
			for b in banners {
				rag := Prototype {
					name  = "banner",
					voxel = CLIFF_VOXEL,
				}
				cloth, ends, flaps := gen.banner_shapes(b, context.temp_allocator)
				m := material(&s, banner_material(&s, c.banner, b.sign))
				for part in ([2][]sh.Shape{cloth, ends}) do for &shape in part {
					shape.planes = slice.clone(shape.planes)
					shape.material, shape.core = m, m
				}
				append(&rag.shapes, ..cloth)
				loose := s.protos[0].exact // (its ends: shapes of the world, each with a record of its own, in the banner's frame)
				if !loose do append(&rag.shapes, ..ends)
				rag.lit, rag.traced = len(rag.shapes), len(rag.shapes)
				yaw := math.atan2(b.out.x, b.out.y) * math.DEG_PER_RAD
				add_instance(&s, add_proto(&s, rag), c.at + b.at, yaw)
				s.instances[len(s.instances) - 1].hangs = gen.BANNER_TALL
				if loose do for f in flaps {
					world := &s.protos[0]
					first := len(world.shapes)
					append(&world.shapes, ..ends[f.first:][:f.n])
					resize(&s.lights_pass, len(world.shapes))
					world.traced, world.lit = len(world.shapes), len(world.shapes)
					add_instance(&s, 0, c.at + b.at, yaw, first, f.n)
					end := &s.instances[len(s.instances) - 1]
					end.hangs, end.hinge, end.loose = gen.BANNER_TALL, f.hinge, true
				}
				fmt.printfln(
					"banner: sign %d at %.1f, %.1f, %.1f facing %.0f, %.0f: %d strips, %d loose ends",
					b.sign,
					c.at.x + b.at.x,
					b.at.y,
					c.at.z + b.at.z,
					b.out.x,
					b.out.y,
					len(cloth),
					len(flaps),
				)
			}
		}
		if c.torch == "" do continue
		gen.basalt_torches_free(cp, m, p.shapes[:], p.lit, spots, banners)
		t := Prototype {
			name   = "torch",
			holder = true,
		}
		append(&t.shapes, ..gen.torch_shapes(context.temp_allocator))
		t.lit, t.traced = len(t.shapes), len(t.shapes)
		of := [gen.Torch_Material]int {
			.Iron = material(&s, "torch_iron"),
			.Wood = material(&s, "torch_wood"),
			.Head = material(&s, "torch_head"),
		}
		for &shape in t.shapes do shape.material, shape.core = of[gen.Torch_Material(shape.material)], of[gen.Torch_Material(shape.material)]
		idx := add_proto(&s, t)
		fires := slice.to_dynamic(s.file.fires)
		for spot, i in spots {
			yaw := math.atan2(spot.out.x, spot.out.y) * math.DEG_PER_RAD
			add_instance(&s, idx, c.at + spot.at, yaw)
			foot := gen.TORCH_FLAME_AT
			append(
				&fires,
				Fire_Ref {
					name = "torch",
					params = c.torch,
					seed = i + 1,
					at = c.at + spot.at + {spot.out.x * foot.z, foot.y, spot.out.y * foot.z},
				},
			)
		}
		s.file.fires = fires[:]
	}

	// houses: one prototype per distinct (params, seed, amount)
	Key :: struct {
		params: string,
		seed:   u32,
		amount: f32,
		inside: string,
	}
	made := make(map[Key]int, context.temp_allocator)
	own := own_materials(&s)
	Placed :: struct {
		using _: House_Ref,
		joint:   Maybe(gen.House_Joint), // a part that turns on
		body:    int, // this instance
	}
	todo := make([dynamic]Placed, context.temp_allocator)
	pilots, piloted, away :=
		make([dynamic]gen.Goblin, context.temp_allocator),
		make([dynamic]int, context.temp_allocator),
		make([dynamic]bool, context.temp_allocator)
	for h in s.file.houses do append(&todo, Placed{h, nil, 0})
	for at := 0; at < len(todo); at += 1 {
		h := todo[at]
		key := Key {
			h.params,
			h.seed if h.amount > 0 else 0,
			h.amount if h.amount > 0 else 0,
			h.inside,
		}
		idx, found := made[key]
		if !found {
			full, _ := filepath.join({filepath.dir(path), h.params}, context.temp_allocator)
			noted(&s, full)
			room: virtual.Arena // (the house's own, but for what the scene keeps)
			defer virtual.arena_destroy(&room)
			hp, hok := house_read(full, key.seed, key.amount, &room)
			if !hok {
				fmt.eprintfln("scene: cannot read the house %s", full)
				return
			}
			for &m in hp.materials do m = strings.clone(m) // (the scene holds on to its names)
			p := Prototype {
				name = fmt.aprintf("%s#%d", filepath.stem(h.params), key.seed),
			}
			hp.materials = house_looks(&s, &own, full, hp.materials[:]) // 2026-12-20: its looks block (faces.odin)
			names := slice.to_dynamic(hp.materials)
			for &o, k in hp.openings {
				o.open = o.out < GLASS_OUT && glass_material(&s, hp.materials[o.material]) // E6: a room behind every pane
				if board := gen.house_window_board(hp, k) if o.open else -1; board >= 0 { 	// and a frame round it, not a board behind
					name := frame_member(&s, names[hp.pieces[board].material])
					m, known := slice.linear_search(names[:], name)
					if !known {
						m = len(names)
						append(&names, name)
					}
					gen.house_window_frame(&hp, k, board, m)
				}
			}
			hp.materials = names[:]
			inside: Inside
			if h.inside != "" do inside = inside_load(&s, path, h.inside, &own) or_return
			p.fires = inside.fires
			for name in inside.doors do if k := opening_named(hp, name); k >= 0 {
				gen.house_door_cut(&hp, k)
				b := gen.storey_boxes(hp.volumes[hp.openings[k].volume])[hp.openings[k].storey]
				append(&p.rooms, [2][3]f32{b.lo, b.hi}) // (to the walls' outer faces: the windows' and the door's reveals are the room's)
				lit: Room
				for o, j in hp.openings do if o.volume == hp.openings[k].volume && o.storey == hp.openings[k].storey {
					f := gen.facade_frame(b, o.side)
					size := (o.u[1] - o.u[0]) * f.length * (o.v[1] - o.v[0]) * f.height
					if j == k {
						lit.open = size
						for q in 0 ..< 2 do lit.door[q] = f.o + f.along * (f.length * o.u[q]) + {0, f.height * o.v[q], 0}
					} else if o.open do lit.panes += size
				}
				append(&p.lit_by, lit)
			}
			p.shapes = shapes_keep(gen.house_generate(hp, virtual.arena_allocator(&room))[:])
			for name, degrees in inside.doors do if k := opening_named(hp, name); k >= 0 do gen.house_door_swing(hp, p.shapes[:], k, degrees)
			core := len(p.shapes) - len(hp.pieces)
			p.joints = joints_keep(hp.joints)
			if hp.pilot.goblins != "" {
				p.pilot, p.seat = hp.pilot, hp.seat
				p.pilot.goblins, _ = filepath.join(
					{filepath.dir(full), hp.pilot.goblins},
					context.allocator,
				)
			}
			if h.joint != nil {
				p.wears = make([]int, len(hp.materials))
				for m, k in hp.materials do p.wears[k] = material(&s, m)
			}
			for &shape in p.shapes do shape.material = material(&s, hp.materials[shape.material])
			furniture := len(p.shapes)
			for q in inside.props do if shape, sok := prop_shape(q, material(&s, q.material)); sok do append(&p.shapes, shape)
			p.traced, p.lit, p.bold = trace_order(
				p.shapes[:],
				core,
				furniture,
				indoors(&s, p.shapes[:], p.rooms[:]),
			)
			if machine(&p) do p.lit = p.bold // (its pieces are its body, no trim on a wall: they keep the sky's light off what is under them)
			idx = add_proto(&s, p)
			made[key] = idx
		}
		add_instance(&s, idx, h.at, h.yaw)
		if j, turns := h.joint.?; turns {
			s.instances[len(s.instances) - 1].limb = true
			s.instances[len(s.instances) - 1].let_go = j.steers != 0
			wears := make([]int, len(j.bands))
			for b, k in j.bands do wears[k] = s.protos[idx].wears[b.material]
			append(&s.rotors, Rotor_Ref{j, h.body, len(s.instances) - 1, wears})
			continue
		}
		if pilot := s.protos[idx].pilot; pilot.goblins != "" {
			params := goblins_read(&s, pilot.goblins) or_return
			append(&pilots, gen.goblin_pilot(params, pilot))
			append(&piloted, len(s.instances) - 1)
			append(&away, h.vacant)
		}
		for j in s.protos[idx].joints {
			part, _ := filepath.join({filepath.dir(h.params), j.params}, context.allocator)
			append(
				&todo,
				Placed{House_Ref{params = part, at = h.at, yaw = h.yaw}, j, len(s.instances) - 1},
			)
		}
		t := yaw_turn(h.yaw)
		if n := len(s.protos[idx].fires); n > 0 {
			fires := slice.to_dynamic(s.file.fires)
			for f in s.protos[idx].fires {
				f := f
				f.at = h.at + t * f.at
				append(&fires, f)
			}
			s.file.fires = fires[:]
		}
		for r, ri in s.protos[idx].rooms {
			mid, half := (r[0] + r[1]) / 2, (r[1] - r[0]) / 2
			room := Room {
				middle = h.at + t * mid,
				radius = linalg.length(half),
				house  = len(s.instances) - 1,
			}
			lit := s.protos[idx].lit_by[ri]
			room.open, room.panes = lit.open, lit.panes
			for q in 0 ..< 2 do room.door[q] = h.at + t * lit.door[q]
			d := (half - {0.2, 0, 0.2}) * 2 // (the walls' thickness)
			room.area = 2 * (d.x * d.y + d.y * d.z + d.z * d.x)
			for a in 0 ..< 3 {
				n := [3]f32{t[0, a], t[1, a], t[2, a]} / half[a]
				room.rows[a] = {n.x, n.y, n.z, -linalg.dot(n, room.middle)}
			}
			append(&s.rooms, room)
		}
	}
	goblins_place(&s, pilots[:], piloted[:])
	if n := len(s.goblins) - len(away); n >= 0 do for a, k in away do s.goblins[n + k].away = a
	return s, true
}

// Made to move (with parts that turn on it: the gyrocopter), though its file is a house's: no building to the shadow maps, the bounced light or the grass
machine :: proc(p: ^Prototype) -> bool {return len(p.joints) > 0}

// The joints out of the house's own memory
@(private)
joints_keep :: proc(from: []gen.House_Joint) -> []gen.House_Joint {
	out := slice.clone(from)
	for &j in out do j.name, j.params, j.bands = strings.clone(j.name), strings.clone(j.params), slice.clone(j.bands)
	return out
}

has_land :: proc(s: ^Scene) -> bool {return s.file.ground.land.kind != ""}

// The ground's height at a place, from the file alone
ground_at :: proc(s: ^Scene, p: [2]f32) -> f32 {return(
		land.rest_height(&s.file.ground.land, s.land_edits, p) if has_land(s) else 0 \
	)}

// The file's heights from the ground under each thing to the world's
@(private)
onto_land :: proc(s: ^Scene) {
	f := &s.file
	s.land_edits = land.recipe_edits(&f.ground.land)
	up :: proc(s: ^Scene, p: ^[3]f32) {p.y += ground_at(s, p.xz)}
	for &b in f.boxes do up(s, &b.center)
	for &p in f.props {
		if p.from != p.to {
			h := ground_at(s, (p.from.xz + p.to.xz) / 2)
			p.from.y += h
			p.to.y += h
		}
		up(s, &p.center)
	}
	for &h in f.houses do up(s, &h.at)
	for &o in f.objects do up(s, &o.at)
	for &p in f.portals do up(s, &p.at)
	for &c in f.cliffs do up(s, &c.at)
	for &x in f.fires do up(s, &x.at)
	for &l in f.lights {
		up(s, &l.at)
		up(s, &l.aim)
		up(s, &l.orbit.center)
	}
	for &v in f.views do if v.eye != v.look_at {
		up(s, &v.eye)
		up(s, &v.look_at)
	}
}

// Orders the shapes walls/roofs/panes, other pieces, relief, fine (each in its order) and gives
// how many the shadow rays meet (all but fine) and the GI's and AO's: only the walls, roofs and panes
// (E3b, 2026-12-12: the 1,121 fitted pieces had cost the dusk town's 6° sun 1 ms of GI rays; no
// further from Cycles at dusk, the day's look 0.4-1.4 levels brighter on average).
// ZSE_WORLD_TRACED_PIECES=all: every ray meets every shape; ZSE_WORLD_TRACED_PIECES_GI=all|pieces: the GI's and AO's rays meet
// every shape the shadow's do, or the pieces too but not relief or fine (before E3b).
@(private)
// Which shapes the bounce light and the lamps indoors must meet too: a post or a stone standing into a
// room one can walk into, and its windows' frames (without them light passed all round a pane)
indoors :: proc(s: ^Scene, shapes: []sh.Shape, rooms: [][2][3]f32) -> []bool {
	out := make([]bool, len(shapes), context.temp_allocator)
	for shape, i in shapes do for r in rooms {
		in_ := [3]f32{} if strings.has_suffix(s.material_names[shape.material], FRAME_MEMBER) else {0.205, 0, 0.205} // (past the walls)
		lo, hi := shape_bounds(shape)
		a, b := r[0] + in_, r[1] - in_
		if lo.x < b.x && hi.x > a.x && lo.y < b.y && hi.y > a.y && lo.z < b.z && hi.z > a.z do out[i] = true
	}
	return out
}

trace_order :: proc(
	shapes: []sh.Shape,
	core: int,
	furniture := max(int),
	indoor: []bool = nil,
) -> (
	traced, lit, bold: int,
) {
	if os.get_env("ZSE_WORLD_TRACED_PIECES", context.temp_allocator) == "all" do return len(shapes), len(shapes), len(shapes)
	gi := os.get_env("ZSE_WORLD_TRACED_PIECES_GI", context.temp_allocator)
	groups: [4][dynamic]sh.Shape
	for &g in groups do g = make([dynamic]sh.Shape, 0, len(shapes), context.temp_allocator)
	for shape, i in shapes {
		k := 0 if i < core || i >= furniture else 3 if shape.fine else 2 if shape.relief else 1
		if i < len(indoor) && indoor[i] do k = 0
		append(&groups[k], shape)
	}
	n := 0
	for g in groups {
		copy(shapes[n:], g[:])
		n += len(g)
	}
	traced = len(shapes) - len(groups[3])
	lit = len(groups[0])
	bold = lit + len(groups[1])
	if gi == "all" do lit = traced
	if gi == "pieces" do lit = len(groups[0]) + len(groups[1])
	return
}

// A prop's shape (material number m)
@(private)
prop_shape :: proc(p: Prop_Ref, m: int) -> (shape: sh.Shape, ok: bool) {
	switch p.shape {
	case "sphere":
		return {kind = .Sphere, center = p.center, size = {p.radius, 0, 0}, material = m}, true
	case "capsule":
		if p.from != p.to do return {kind = .Capsule, center = p.from, size = p.to, round = p.radius, material = m}, true
		half := max(p.height / 2 - p.radius, 0)
		return {
				kind = .Capsule,
				center = p.center - {0, half, 0},
				size = p.center + {0, half, 0},
				round = p.radius,
				material = m,
			},
			true
	case "stick":
		return stick_shape(p, m), true
	case "rock":
		return rock_shape(p, m), true
	case "disc":
		return disc_shape(p, m), true
	case "box":
		return {
				kind = .Box,
				center = p.center,
				size = p.size / 2,
				turn = yaw_turn(p.yaw),
				material = m,
			},
			true
	}
	fmt.eprintfln("scene: prop %s: unknown shape %q, left out", p.name, p.shape)
	return
}

// An object's props and fires, placed (its fires' files as the scene's own: from the scene file's folder)
@(private)
object_place :: proc(s: ^Scene, scene_path: string, o: Object_Ref) -> (ok: bool) {
	full, _ := filepath.join({filepath.dir(scene_path), o.params}, context.temp_allocator)
	own: struct {
		materials: map[string]Material,
	}
	if data, err := os.read_entire_file(full, context.allocator);
	   err == nil && json.unmarshal(data, &own) == nil {
		for name, m in own.materials do if name not_in s.file.materials do s.file.materials[name] = m // (inside_load adds their surfaces)
	}
	it := inside_load(s, scene_path, o.params) or_return
	turn := yaw_turn(o.yaw)
	props, fires := slice.to_dynamic(s.file.props), slice.to_dynamic(s.file.fires)
	for p in it.props {
		q := p
		q.center, q.from, q.to = o.at + turn * p.center, o.at + turn * p.from, o.at + turn * p.to
		q.yaw += o.yaw
		append(&props, q)
	}
	for f in it.fires {
		q := f
		q.at = o.at + turn * f.at
		for file in ([]^string{&q.params, &q.sparks, &q.glow, &q.smoke}) do if file^ != "" {
			file^, _ = filepath.join({filepath.dir(o.params), file^})
		}
		q.seed += len(fires)
		append(&fires, q)
	}
	s.file.props, s.file.fires = props[:], fires[:]
	return true
}

// A house's inside file (from the scene file's folder), its materials onto the scene's
@(private)
inside_load :: proc(
	s: ^Scene,
	scene_path, name: string,
	own: ^Own_Materials = nil,
) -> (
	inside: Inside,
	ok: bool,
) {
	full, _ := filepath.join({filepath.dir(scene_path), name}, context.temp_allocator)
	noted(s, full)
	data, err := os.read_entire_file(full, context.allocator)
	if err != nil {
		fmt.eprintfln("scene: cannot read the inside %s", full)
		return
	}
	if jerr := json.unmarshal(data, &inside); jerr != nil {
		fmt.eprintfln("scene: %s: %v", full, jerr)
		return
	}
	v, perr := json.parse(data, allocator = context.temp_allocator)
	if perr != nil do return
	root := v.(json.Object) or_else nil
	entries := root["materials"].(json.Object) or_else nil
	for m in entries {
		if own == nil do material_apply(s, full, entries, m)
		else if as, _ := material_own(s, own, full, entries, m); as != m do for &p in inside.props do if p.material == m do p.material = as
	}
	return inside, true
}

@(private)
opening_named :: proc(hp: gen.House_Params, name: string) -> int {
	for o, i in hp.openings do if o.name == name do return i
	fmt.eprintfln("scene: the house has no opening %s", name)
	return -1
}

GOBLIN_BARE :: f32(0.3) // m: no rubble this close to a goblin's feet

// The goblins of a cliff's camps, from their file; its materials into the scene
@(private)
goblins_load :: proc(
	s: ^Scene,
	scene_path: string,
	c: Cliff_Ref,
	camps: [][2]f32,
	out: ^[dynamic]gen.Goblin,
) -> (
	ok: bool,
) {
	full, _ := filepath.join({filepath.dir(scene_path), c.goblins}, context.temp_allocator)
	params := goblins_read(s, full) or_return
	for at, i in camps {
		gen.goblin_pack(params, c.at + {at.x, 0, at.y}, i, out)
		fmt.printfln("goblins: a pack at %.1f, %.1f", c.at.x + at.x, c.at.z + at.y)
	}
	return true
}

@(private)
goblins_read :: proc(s: ^Scene, full: string) -> (params: gen.Goblin_Params, ok: bool) {
	noted(s, full)
	file: struct {
		materials: map[string]Material,
	}
	data, err := os.read_entire_file(full, context.allocator)
	if err != nil || json.unmarshal(data, &file) != nil || json.unmarshal(data, &params) != nil {
		fmt.eprintfln("scene: cannot read the goblins %s", full)
		return
	}
	for name, m in file.materials do if name not_in s.file.materials do s.file.materials[name] = m
	return params, true
}

// Their parts, each an instance of shapes of the world's own (what town's goblins.odin then moves); on: what each sits on (nil: nothing)
@(private)
goblins_place :: proc(s: ^Scene, pack: []gen.Goblin, on: []int) {
	if len(pack) == 0 || !s.protos[0].exact do return
	names: [gen.Goblin_Material]int
	for &n, m in names do n = material(s, fmt.aprintf("goblin_%s", strings.to_lower(fmt.tprint(m), context.temp_allocator)))
	for g, i in pack {
		skin := fmt.aprintf("goblin_skin_%d", len(s.goblins))
		own := s.file.materials["goblin_skin"]
		own.albedo = g.skin
		s.file.materials[skin] = own
		names[.Skin] = material(s, skin)
		append(&s.goblins, Goblin_Ref{g, len(s.instances), on[i] if on != nil else -1, false})
		pose := gen.goblin_pose(g, 0)
		if on != nil do for &q in pose do q = {s.instances[on[i]].at + s.instances[on[i]].turn * q.at, s.instances[on[i]].turn * q.turn}
		world := &s.protos[0]
		for q, part in pose {
			first := len(world.shapes)
			append(&world.shapes, ..gen.goblin_shapes(g, part, context.temp_allocator))
			for &shape in world.shapes[first:] {
				shape.material = names[gen.Goblin_Material(shape.material)]
				shape.core = shape.material
				shape.bones = slice.clone(shape.bones)
			}
			inst := instance_make(s, 0, q.at, q.turn, first, len(world.shapes) - first)
			inst.limb = true
			inst.let_go = on != nil
			append(&s.instances, inst)
		}
		resize(&s.lights_pass, len(world.shapes))
		world.traced, world.lit = len(world.shapes), len(world.shapes)
	}
	fmt.printfln("goblins: %d, %d parts", len(pack), len(pack) * gen.GOBLIN_PARTS)
}

PORTAL_BARE :: f32(1.7) // m: no rubble this close to a portal
CLIFF_VOXEL :: f32(0.09) // m: 0.72 m cells (2026-12-25: 1 m until then, a dozen columns in many: the light's rays met them all, 2.0 ms -> 1.05 by day; 0.5 m: 1.5 and 1.3 GB, 0.32 m: 0.6 and 4 GB)
GLASS_OUT :: 0.3 // m: a pane further out of its wall than this has its own small room (a bay)

// The scene number of a material name (added if new).
material :: proc(s: ^Scene, name: string) -> int {
	if face_material(s, name) do s.face_materials += 1
	for n, i in s.material_names do if n == name do return i
	append(&s.material_names, name)
	return len(s.material_names) - 1
}

// A stick prop (2026-12-20): a box from `from` to `to`, width × depth across, rolled, its long
// edges chamfered: a convex shape (its planes in its own axes: x along it)
stick_shape :: proc(p: Prop_Ref, m: int) -> sh.Shape {
	axis := p.to - p.from
	l := linalg.length(axis)
	a := axis / l
	w := [3]f32{0, 1, 0} if abs(a.y) < 0.9 else [3]f32{1, 0, 0}
	b := linalg.normalize(linalg.cross(w, a))
	c := linalg.cross(a, b)
	r := math.to_radians(p.roll)
	b, c = b * math.cos(r) + c * math.sin(r), c * math.cos(r) - b * math.sin(r)
	hw, hd := p.width / 2, p.depth / 2
	planes := make([][4]f32, 4)
	k := 0
	for sy in ([2]f32{-1, 1}) do for sz in ([2]f32{-1, 1}) {
		cut := p.chamfer[k] * min(hw, hd) * 2
		planes[k] = {0, sy / math.SQRT_TWO, sz / math.SQRT_TWO, (hw + hd - cut) / math.SQRT_TWO}
		k += 1
	}
	turn: matrix[3, 3]f32
	turn[0, 0], turn[1, 0], turn[2, 0] = a.x, a.y, a.z
	turn[0, 1], turn[1, 1], turn[2, 1] = b.x, b.y, b.z
	turn[0, 2], turn[1, 2], turn[2, 2] = c.x, c.y, c.z
	return {
		kind = .Convex,
		material = m,
		core = m,
		center = (p.from + p.to) / 2,
		size = {l / 2, hw, hd},
		turn = turn,
		planes = planes,
	}
}

// A rock prop (2026-12-20): a box with its edges and corners cut off at random: blocky, irregular
rock_shape :: proc(p: Prop_Ref, m: int) -> sh.Shape {
	h := p.size / 2
	state := p.seed * 2654435761 + 1
	rnd :: proc(state: ^u32) -> f32 {
		state^ = sh.pcg(state^)
		return f32(state^ >> 8) / 16777216
	}
	c := p.cut * min(h.x, min(h.y, h.z)) * 2
	planes := make([][4]f32, 20)
	k := 0
	for a in 0 ..< 3 {
		b := (a + 1) % 3
		for sa in ([2]f32{-1, 1}) do for sb in ([2]f32{-1, 1}) {
			// cut back ca along a and cb along b from the edge: the plane through both points
			ca, cb := c * (0.25 + 0.75 * rnd(&state)), c * (0.25 + 0.75 * rnd(&state))
			n: [3]f32
			n[a], n[b] = sa * cb, sb * ca
			n = linalg.normalize(n)
			q: [3]f32
			q[a], q[b] = sa * (h[a] - ca), sb * h[b]
			planes[k] = {n.x, n.y, n.z, linalg.dot(n, q)}
			k += 1
		}
	}
	for sx in ([2]f32{-1, 1}) do for sy in ([2]f32{-1, 1}) do for sz in ([2]f32{-1, 1}) {
		n := linalg.normalize([3]f32{sx * (0.6 + 0.8 * rnd(&state)), sy * (0.6 + 0.8 * rnd(&state)), sz * (0.6 + 0.8 * rnd(&state))})
		corner := [3]f32{sx, sy, sz} * h
		planes[k] = {n.x, n.y, n.z, linalg.dot(n, corner) - c * (0.8 + 0.9 * rnd(&state))}
		k += 1
	}
	turn := yaw_turn(p.yaw) * linalg.matrix3_rotate_f32(math.to_radians(p.roll), {1, 0, 0})
	return {
		kind = .Convex,
		material = m,
		core = m,
		center = p.center,
		size = h + 1e-3,
		turn = turn,
		planes = planes,
	}
}

// A disc prop (2026-12-20): a low prism of p.sides sides round p.center, p.radius across, p.height
// high; with cut > 0 its top bevelled from a fifth of its height at the rim to full height at 0.4 of the radius
disc_shape :: proc(p: Prop_Ref, m: int) -> sh.Shape {
	n := max(p.sides, 3)
	r, hh := p.radius, p.height / 2
	bevel := p.cut > 0 // (2026-12-20: a plain flat patch without)
	planes := make([][4]f32, 2 * n if bevel else n)
	// the bevel in the (radial, up) plane: through (r, -hh + 0.4 hh) and (0.4 r, hh)
	nr, ny := 2 * hh - 0.4 * hh, r - 0.4 * r
	l := math.sqrt(nr * nr + ny * ny)
	nr, ny = nr / l, ny / l
	wb := nr * r + ny * (-hh + 0.4 * hh)
	for i in 0 ..< n {
		t := 2 * math.PI * f32(i) / f32(n)
		ct, st := math.cos(t), math.sin(t)
		if !bevel {
			planes[i] = {ct, 0, st, r}
			continue
		}
		planes[2 * i] = {ct, 0, st, r}
		planes[2 * i + 1] = {nr * ct, ny, nr * st, wb}
	}
	return {
		kind = .Convex,
		material = m,
		core = m,
		center = p.center,
		size = {r, hh, r} + 1e-3,
		turn = yaw_turn(0),
		planes = planes,
	}
}

yaw_turn :: proc(yaw_degrees: f32) -> matrix[3, 3]f32 {
	return linalg.matrix3_rotate_f32(math.to_radians(yaw_degrees), {0, 1, 0})
}

// A shape's bounds in its prototype's frame.
shape_bounds :: proc(s: sh.Shape) -> (lo, hi: [3]f32) {
	switch s.kind {
	case .Sphere:
		r := [3]f32{s.size.x, s.size.x, s.size.x}
		return s.center - r, s.center + r
	case .Capsule:
		if len(s.bones) > 0 { 	// (a pressed bone's radius along the press is less: its box a little big)
			lo, hi = {max(f32), max(f32), max(f32)}, {-max(f32), -max(f32), -max(f32)}
			melt: f32
			for i := 0; i < len(s.bones); i += 3 {
				a, d, c := s.bones[i], s.bones[i + 1], s.bones[i + 2]
				if a.w < 0 do continue
				press := 1 + linalg.dot(c.xyz, c.xyz)
				b := a.xyz + d.xyz - c.xyz * (linalg.dot(d.xyz, c.xyz) / press) // (out of the pressed space)
				thin: [3]f32 = 1
				for k in 0 ..< 3 do if c[k] * c[k] > 0.99 * (press - 1) && press > 1 do thin[k] = 1 / press
				lo, hi =
					linalg.min(lo, a.xyz - a.w * thin, b - d.w * thin),
					linalg.max(hi, a.xyz + a.w * thin, b + d.w * thin)
				if i > 0 do melt = max(melt, c.w / 4)
			}
			return lo - melt, hi + melt
		}
		r := [3]f32{s.round, s.round, s.round}
		return linalg.min(s.center, s.size) - r, linalg.max(s.center, s.size) + r
	case .Box, .Convex:
		t := s.turn if s.turn != {} else linalg.MATRIX3F32_IDENTITY
		e: [3]f32
		for k in 0 ..< 3 do e[k] = abs(t[k, 0]) * s.size.x + abs(t[k, 1]) * s.size.y + abs(t[k, 2]) * s.size.z
		return s.center - e, s.center + e
	}
	return
}

@(private)
add_proto :: proc(s: ^Scene, p: Prototype) -> int {
	p := p
	p.lo, p.hi = {max(f32), max(f32), max(f32)}, {-max(f32), -max(f32), -max(f32)}
	for shape in p.shapes {
		lo, hi := shape_bounds(shape)
		p.lo, p.hi = linalg.min(p.lo, lo), linalg.max(p.hi, hi)
	}
	append(&s.protos, p)
	return len(s.protos) - 1
}

add_instance :: proc(s: ^Scene, proto: int, at: [3]f32, yaw: f32, first := 0, count := -1) {
	inst := instance_make(s, proto, at, yaw_turn(yaw), first, count)
	inst.rest, inst.yaw = at, yaw
	append(&s.instances, inst)
}

// An instance of prototype proto placed at `at`, turned by turn (world from prototype), holding the
// prototype's shapes [first, first + count) (count -1: all of them), with its world bounds.
instance_make :: proc(
	s: ^Scene,
	proto: int,
	at: [3]f32,
	turn: matrix[3, 3]f32,
	first := 0,
	count := -1,
) -> Instance {
	p := s.protos[proto]
	inst := Instance {
		proto = proto,
		first = first,
		count = count if count >= 0 else len(p.shapes),
		at    = at,
		turn  = turn,
	}
	plo, phi := p.lo, p.hi
	if count >= 0 {
		plo, phi = {max(f32), max(f32), max(f32)}, {-max(f32), -max(f32), -max(f32)}
		for shape in p.shapes[first:][:count] {
			lo, hi := shape_bounds(shape)
			plo, phi = linalg.min(plo, lo), linalg.max(phi, hi)
		}
	}
	inst.lo, inst.hi = {max(f32), max(f32), max(f32)}, {-max(f32), -max(f32), -max(f32)}
	for corner in 0 ..< 8 {
		c := [3]f32 {
			phi.x if corner & 1 != 0 else plo.x,
			phi.y if corner & 2 != 0 else plo.y,
			phi.z if corner & 4 != 0 else plo.z,
		}
		w := turn * c + at
		inst.lo, inst.hi = linalg.min(inst.lo, w), linalg.max(inst.hi, w)
	}
	return inst
}

// Shapes stored (in prototypes) and placed (what a flat list, as ZSE's, would hold).
counts :: proc(s: ^Scene) -> (stored, placed: int) {
	for p in s.protos do stored += len(p.shapes)
	for i in s.instances do placed += i.count
	return
}

// The camera of a named view.
view_camera :: proc(s: ^Scene, name: string) -> (eye, look_at: [3]f32, ok: bool) {
	for v in s.file.views do if v.name == name do return v.eye, v.look_at, true
	return
}

// The walk's camera at time t (the file's formula, as ZSE and Godot use it).
walk_camera :: proc(s: ^Scene, t: f32) -> (eye, forward: [3]f32) {
	w := s.file.walk
	a := math.to_radians(360 * t / max(w.seconds, 1e-3))
	eye = {w.center.x + w.radius * math.cos(a), w.eye_height, w.center.y + w.radius * math.sin(a)}
	eye.y += ground_at(s, eye.xz)
	// as ZSE's courtyard.odin walk_camera: a negative pitch looks down
	out := [3]f32{math.cos(a), 0, math.sin(a)}
	along := [3]f32{-math.sin(a), 0, math.cos(a)}
	turn := math.to_radians(w.turn_in)
	dir := along * math.cos(turn) - out * math.sin(turn)
	pitch := math.to_radians(w.pitch)
	if w.look_up > 0 { 	// E3i: the sky now and then
		up := max(0, math.sin(2 * math.PI * t / (w.look_every if w.look_every > 0 else 10)))
		pitch += math.to_radians(w.look_up) * up * up
	}
	forward = linalg.normalize(dir * math.cos(pitch) + [3]f32{0, math.sin(pitch), 0})
	return
}
