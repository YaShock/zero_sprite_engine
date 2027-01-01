// FOREST.md, stage 2: a small pine wood, 30 x 30 m, close up, to judge the tree before anything is built on it, and what its twigs cost.
// The tree is assets/objects/pine.json, grown by src/engine/world/gen/pine.odin; saved, it grows anew.
//   odin run src/demos/wood (NME_W_TREE=under|birch|meadow|field|soft): the mouse looks, W A S D, Shift fast, F walk or fly, V the next view, T the sun's height, B the wood's size
//   1 twigs by formula, 2 twigs from the engine's picture of them   F12 a picture into debug/wood   Esc
//   NME_W=test: the views both ways: pictures into debug/wood, then what each costs
package main

import gen "../../engine/world/gen"
import eng "../../engine/world/gpu"
import "../../engine/world/land"
import shade "../../engine/world/shade"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "vendor:glfw"

FULL :: [2]u32{2176, 1224} // 1440p at 85%
FOCAL_UP :: f32(35.25) // half the view, up and down
PLACE :: f32(5) // m (the forest's rule: shaders/terrain/forest.slang)
RECIPES := []string{"assets/objects/pine.json"} // NME_W_TREE=birch: that one; under: pines and birches, and what grows under them
UNDER := []string {
	"assets/objects/pine.json",
	"assets/objects/birch.json",
	"assets/objects/fern.json",
	"assets/objects/bilberry.json",
	"assets/objects/hazel.json",
	"assets/objects/pine_young.json",
	"assets/objects/birch_young.json",
}
KINDS :: 8 // at most (wood.slang)
GRASS := "assets/objects/grass.json" // (NME_W_GRASS: another file) NME_W_TREE=meadow: that, over the whole patch (M: the wood of `under` there instead)
MOST_BLADES := 1 << 18 // of either kind (wood.slang)
MEADOWS := [2]string{"assets/objects/meadow.json", "assets/objects/meadow_soft.json"} // NME_W_TREE=field, soft
MEADOW_SUN :: 8192
MEADOW_CLOSE, MEADOW_ALL :: 1 << 20, 3 << 24 // blades (meadow.slang)
TILE :: f32(6.4) // m, the piece that goes round (lib/meadow_tile.slang)
TILE_ROWS, TILE_ROUND, TILE_SIDE, TILE_SUN, TILE_BLADES, TILE_CELLS, CELLS_MOST, TILE_LOOKS ::
	7, 16, 512, 2048, 48, 1024, 16384, 8
MAP_SIDE, MAP_LEVELS, MAP_LOOKS :: 1024, 7, 8 // (lib/meadow_map.slang)
Grass_Way :: enum {
	Map,
	Tile,
	Meadow,
	Whole,
	Whole_Bent,
	Engine,
	Bare,
} // tile: that, near blades and else pictures of a piece of it; meadow: the one for any angle, every blade and its shadow; the others of the first grass: whole: every blade there is, however far, as wide as it is, nothing in their stead (widened to a pixel the dry tops hide the rest: far too pale); the far ones too in three parts; as in the hills; only the ground's tone
SCENE :: "assets/scenes/hills.json" // its sun and air
MOST_TREES, MOST_LIST :: 1 << 15, 1 << 21
SHOWN :: gen.PINE_TWIG_SHOWN // texels a twig (wood.slang)
SHADOW :: 2048
SUNS := [?][2]f32{{-1, 0}, {12, 0}, {30, 75}, {60, 150}} // degrees up, turned; the first: the scene's
SIDES := [?]f32{30, 60, 120, 200} // the last: the open ground of the hamlet in the hills, for the meadow only

Push :: struct {
	size_time, eye, forward, right, up: [4]f32,
	more:                               [4]i32,
}
Kind :: struct {
	// wood.slang's
	needles, through, bark_low, bark_high, more, sheet: [4]f32,
	alone, among:                                       [32]f32,
}
Block :: struct {
	// wood.slang's Wood
	sun_right, sun_up, sun_ahead, middle: [4]f32,
	litter, moss:                         [4]f32,
	kinds:                                [KINDS]Kind,
	grass:                                gen.Grass_Block,
	meadow:                               gen.Meadow_Block,
}
Light_Block :: struct {
	// lib/light.slang's Light
	sun:                                                          [4]f32,
	sh:                                                           [shade.SH_VALUES]f32,
	sun_light, display, sun_disc, sun_seen, moon_disc, moon_seen: [4]f32,
	night_sky, glass:                                             [4]f32,
	room:                                                         [3][4]f32,
	night_look:                                                   [4]f32,
}
Tree :: struct {
	at, turn: [4]f32,
	what:     [4]u32,
}
Twig :: struct {
	at, along, face: [4]f32,
}
View :: struct {
	name:         string,
	eye, forward: [3]f32,
}
Air :: struct {
	sun:        struct {
		to_sun: [3]f32,
	},
	atmosphere: struct {
		haze, ground_albedo: f32,
	},
	exposure:   struct {
		stops: f32,
		curve: [][2]f32,
	},
}

App :: struct {
	g:                                                                eng.Gpu,
	size:                                                             [2]u32,
	samples:                                                          int,
	further:                                                          f32, // a check: grass as from so many metres further, the camera the same
	what, depth, frame, sun_deep, sun_depth, picture:                 eng.Image,
	block, light, trees, twigs, limbs, shoots, sky, mats, list, sums: eng.Buffer,
	twig_pass, limb_pass, trunk_pass, shade_pass:                     eng.Compute,
	text:                                                             eng.Text,
	params:                                                           []gen.Pine_Params,
	of:                                                               [][2]int, // each kind's plants: the first, how many
	pines:                                                            []gen.Pine, // of all kinds, one after another
	meadow, field:                                                    bool, // grass instead of the trees; from the start
	grass_way:                                                        Grass_Way,
	meadow_new:                                                       bool, // the one for any angle is there
	map_near:                                                         [2]eng.Compute, // three parts, two
	map_cells, map_make, map_mean, map_field:                         eng.Compute, // the meadow from one map (lib/meadow_map.slang)
	map_pictures:                                                     eng.Pictures,
	map_what, map_deep:                                               eng.Image,
	map_sums, map_means:                                              eng.Buffer,
	map_due, mean_due:                                                bool,
	meadow_block:                                                     gen.Meadow_Block,
	soft:                                                             int, // which of MEADOWS
	meadow_blades:                                                    eng.Buffer,
	meadow_sun:                                                       [2]eng.Image, // near, far
	meadow_sun_depth:                                                 eng.Image,
	meadow_pick, meadow_shade:                                        eng.Compute,
	meadow_draw:                                                      [3]eng.Compute,
	tile_blades, tile_near_cells, tile_sums:                          eng.Buffer,
	tile_pictures:                                                    eng.Pictures,
	tile_what, tile_deep, tile_sun, tile_sun_deep:                    eng.Image,
	tile_grow, tile_shade, tile_cells, tile_field:                    eng.Compute,
	tile_draw:                                                        eng.Compute,
	tile_near:                                                        [2]eng.Compute, // three parts, two
	tile_due:                                                         int, // pictures still to take: 113 .. 1; -1: its blades and the sun's first
	meadow_sun_at:                                                    [3]f32, // the eye when they were drawn
	meadow_sun_due:                                                   bool,
	first:                                                            int, // samples the picture has already (the camera stands still)
	live:                                                             bool,
	grass:                                                            gen.Grass_Block,
	args, blades:                                                     eng.Buffer,
	grass_pick, grass_three, grass_two, grass_one:                    eng.Compute,
	under:                                                            bool, // what grows under the trees is shown
	first_twig, first_limb:                                           []u32,
	standing:                                                         []Tree,
	kinds:                                                            []int, // each tree's pine
	b:                                                                Block,
	air:                                                              Air,
	sky_map:                                                          ^shade.Sky_Map,
	to_sun:                                                           [3]f32,
	sun, side:                                                        int,
	by_formula:                                                       bool,
	shadow_due:                                                       bool,
	counts:                                                           [3]u32, // twigs, branches, trunks in the list
	grown:                                                            f64, // ms
}
app: App
names: [dynamic]string
sums_ms: [dynamic]f64
timed := -1

main :: proc() {
	a := &app
	rising := eng.env("NME_W") == "rise"
	test := eng.env("NME_W") == "test" || rising
	if name := eng.env("NME_W_TREE"); name != "" {
		a.field = name == "meadow" || name == "whole" || name == "field" || name == "soft"
		a.meadow = a.field
		if name == "whole" do MOST_BLADES = 1 << 25
		a.meadow_new = name == "field" || name == "soft"
		a.soft = 1 if name == "soft" else 0
		a.grass_way =
			.Tile if name == "field" else .Map if name == "soft" else .Whole if name == "whole" else .Engine
		if name == "under" || a.field do RECIPES = UNDER
		if name != "under" && !a.field do RECIPES = slice.clone([]string{fmt.aprintf("assets/objects/%s.json", name)})
	}
	if file := eng.env("NME_W_GRASS"); file != "" do GRASS = file
	a.under = eng.env("NME_W_UNDER") != "off"
	a.size = FULL if test else {2560, 1440}
	a.samples = 1 if test else 4
	a.further, _ = strconv.parse_f32(eng.env("NME_W_FURTHER"))
	eng.init(
		&a.g,
		{title = "NME pine wood", width = 1280, height = 720, borderless = !test, vsync = !test},
	)
	defer eng.shutdown(&a.g)
	g := &a.g
	if data, err := os.read_entire_file(SCENE, context.allocator); err == nil do json.unmarshal(data, &a.air)
	S := [2]u32{SHADOW, SHADOW}
	a.what = eng.image_create(g, a.size.x, a.size.y, .R32_UINT, {.STORAGE, .COLOR_ATTACHMENT})
	a.depth = eng.image_create(
		g,
		a.size.x,
		a.size.y,
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT, .SAMPLED},
	)
	a.frame = eng.image_create(g, a.size.x, a.size.y, .R8G8B8A8_UNORM, {.STORAGE, .TRANSFER_SRC})
	a.sun_deep = eng.image_create(g, S.x, S.y, .R32_UINT, {.STORAGE, .COLOR_ATTACHMENT})
	a.sun_depth = eng.image_create(g, S.x, S.y, .D32_SFLOAT, {.DEPTH_STENCIL_ATTACHMENT})
	a.picture = eng.image_create(
		g,
		4 * SHOWN,
		u32(2 * SHOWN * len(RECIPES)),
		.R8G8B8A8_UNORM,
		{.SAMPLED, .TRANSFER_DST},
	)
	eng.image_general(
		g,
		&a.what,
	); eng.image_general(g, &a.sun_deep); eng.image_general(g, &a.picture)
	store :: proc(g: ^eng.Gpu, size: int) -> eng.Buffer {return eng.buffer_create(
			g,
			size,
			{.STORAGE_BUFFER, .TRANSFER_DST},
		)}
	a.block = eng.buffer_create(g, size_of(Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	a.light = eng.buffer_create(g, size_of(Light_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	a.trees, a.twigs, a.limbs =
		store(g, MOST_TREES * size_of(Tree)),
		store(g, 16 * 4096 * size_of(Twig)),
		store(g, 16 * 8192 * size_of(gen.Pine_Limb))
	a.shoots, a.sky, a.mats =
		store(g, KINDS * gen.PINE_TWIG_KINDS * gen.PINE_SHOOTS * 16),
		store(g, size_of(a.sky_map.texels)),
		store(g, 64)
	a.list, a.sums = store(g, MOST_LIST * 4), store(g, int(a.size.x * a.size.y) * 16)
	a.text = eng.text_create(g, &a.frame, rows = 4)
	a.sky_map = new(shade.Sky_Map)
	pic := eng.Sampled{&a.picture, eng.sampler_create(g)}
	common := []eng.Binding {
		eng.Uniform{&a.block},
		&a.trees,
		&a.twigs,
		&a.limbs,
		&a.shoots,
		pic,
		&a.list,
	}
	a.twig_pass = eng.raster_create(g, "wood_twigs", common, size_of(Push), .R32_UINT, .D32_SFLOAT)
	a.limb_pass = eng.raster_create(g, "wood_limbs", common, size_of(Push), .R32_UINT, .D32_SFLOAT)
	a.trunk_pass = eng.raster_create(
		g,
		"wood_trunks",
		common,
		size_of(Push),
		.R32_UINT,
		.D32_SFLOAT,
	)
	a.shade_pass = eng.compute_create(
		g,
		"wood_shade",
		[]eng.Binding {
			eng.Uniform{&a.block},
			&a.trees,
			&a.twigs,
			&a.limbs,
			&a.shoots,
			pic,
			eng.Uniform{&a.light},
			&a.sky,
			&a.mats,
			&a.what,
			eng.Sampled{&a.depth, pic.sampler},
			&a.sun_deep,
			&a.sums,
			&a.frame,
		},
		size_of(Push),
	)
	a.args = eng.buffer_create(
		g,
		64,
		{.STORAGE_BUFFER, .TRANSFER_DST, .TRANSFER_SRC, .INDIRECT_BUFFER},
	)
	a.blades = store(g, 3 * MOST_BLADES * 16)
	a.grass_pick = eng.compute_create(
		g,
		"wood_grass_pick",
		[]eng.Binding {
			eng.Uniform{&a.block},
			&a.trees,
			&a.twigs,
			&a.limbs,
			&a.shoots,
			pic,
			&a.args,
			&a.blades,
		},
		size_of(Push),
	)
	common[6] = &a.blades
	a.grass_three = eng.raster_create(
		g,
		"wood_grass3",
		common,
		size_of(Push),
		.R32_UINT,
		.D32_SFLOAT,
	)
	a.grass_two = eng.raster_create(
		g,
		"wood_grass2",
		common,
		size_of(Push),
		.R32_UINT,
		.D32_SFLOAT,
	)
	a.grass_one = eng.raster_create(
		g,
		"wood_grass1",
		common,
		size_of(Push),
		.R32_UINT,
		.D32_SFLOAT,
	)
	if a.meadow_new {
		a.meadow_blades = store(g, (2 * MEADOW_CLOSE + MEADOW_ALL) * 16)
		for &i in a.meadow_sun {i = eng.image_create(g, MEADOW_SUN, MEADOW_SUN, .R32_UINT, {.STORAGE, .COLOR_ATTACHMENT}); eng.image_general(g, &i)}
		a.meadow_sun_depth = eng.image_create(
			g,
			MEADOW_SUN,
			MEADOW_SUN,
			.D32_SFLOAT,
			{.DEPTH_STENCIL_ATTACHMENT},
		)
		a.meadow_pick = eng.compute_create(
			g,
			"wood_meadow_pick",
			[]eng.Binding {
				eng.Uniform{&a.block},
				&a.trees,
				&a.twigs,
				&a.limbs,
				&a.shoots,
				pic,
				&a.args,
				&a.meadow_blades,
			},
			size_of(Push),
		)
		common[6] = &a.meadow_blades
		for name, i in ([]string{"wood_meadow3", "wood_meadow2", "wood_meadow1"}) do a.meadow_draw[i] = eng.raster_create(g, name, common, size_of(Push), .R32_UINT, .D32_SFLOAT)
		a.meadow_shade = eng.compute_create(
			g,
			"wood_meadow_shade",
			[]eng.Binding {
				eng.Uniform{&a.block},
				&a.trees,
				&a.twigs,
				&a.limbs,
				&a.shoots,
				pic,
				eng.Uniform{&a.light},
				&a.sky,
				&a.mats,
				&a.what,
				eng.Sampled{&a.depth, pic.sampler},
				&a.meadow_sun[0],
				&a.sums,
				&a.frame,
				&a.meadow_sun[1],
			},
			size_of(Push),
		)
	}
	if a.meadow_new {tile_create(a, pic, store); map_create(a, pic, store)}
	g.on_timings = proc(g: ^eng.Gpu, n: []string, ms: []f64) {
		if timed < 0 do return
		for name, i in n {
			k, found := slice.linear_search(names[:], name)
			if !found {append(&names, name); append(&sums_ms, 0); k = len(names) - 1}
			sums_ms[k] += ms[i]
		}
		timed += 1
	}
	a.side =
		0 if eng.env("NME_W_SIDE") == "30" else 3 if eng.env("NME_W_TREE") == "whole" || a.meadow_new else 1
	grass_read(a)
	if !grow(a) do return
	sun_set(a)
	if rising do rise(a)
	else if test do measure(a)
	else do walk(a)
}

grass_read :: proc(a: ^App) {
	data, err := os.read_entire_file(GRASS, context.temp_allocator)
	b, ok := gen.grass_parse(data)
	if err == nil && ok do a.grass = b
	else do fmt.eprintln("wood: can't read", GRASS, "(kept the last)")
	if !a.meadow_new do return
	from, bad := os.read_entire_file(MEADOWS[a.soft], context.temp_allocator)
	m, fine := gen.meadow_parse(from)
	if bad == nil && fine do a.meadow_block = m
	else do fmt.eprintln("wood: can't read", MEADOWS[a.soft], "(kept the last)")
	a.meadow_sun_due, a.tile_due, a.map_due = true, -1, true
}

// The piece of the meadow that goes round, and its pictures
tile_create :: proc(a: ^App, pic: eng.Sampled, store: proc(g: ^eng.Gpu, size: int) -> eng.Buffer) {
	g := &a.g
	a.tile_blades = store(g, TILE_CELLS * TILE_BLADES * 16)
	a.tile_near_cells = store(g, 3 * CELLS_MOST * 16) // (map_cells: MAP_LIST_ALL)
	a.tile_sums = store(g, TILE_SIDE * TILE_SIDE * 16)
	a.tile_pictures = eng.pictures_create(g, TILE_SIDE, TILE_ROWS * TILE_ROUND + 1)
	a.tile_what = eng.image_create(
		g,
		TILE_SIDE,
		TILE_SIDE,
		.R32_UINT,
		{.STORAGE, .COLOR_ATTACHMENT},
	)
	a.tile_deep = eng.image_create(
		g,
		TILE_SIDE,
		TILE_SIDE,
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT, .SAMPLED},
	)
	a.tile_sun = eng.image_create(g, TILE_SUN, TILE_SUN, .R32_UINT, {.STORAGE, .COLOR_ATTACHMENT})
	a.tile_sun_deep = eng.image_create(
		g,
		TILE_SUN,
		TILE_SUN,
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT},
	)
	eng.image_general(g, &a.tile_what); eng.image_general(g, &a.tile_sun)
	with :: proc(a: ^App, pic: eng.Sampled, more: ..eng.Binding) -> []eng.Binding {
		all := make([dynamic]eng.Binding, context.temp_allocator)
		append(&all, eng.Uniform{&a.block}, &a.trees, &a.twigs, &a.limbs, &a.shoots, pic)
		append(&all, ..more)
		return all[:]
	}
	a.tile_grow = eng.compute_create(
		g,
		"wood_tile_grow",
		with(a, pic, &a.tile_blades),
		size_of(Push),
	)
	a.tile_draw = eng.raster_create(
		g,
		"wood_tile_draw",
		with(a, pic, &a.tile_blades),
		size_of(Push),
		.R32_UINT,
		.D32_SFLOAT,
	)
	for name, i in ([]string{"wood_tile_near3", "wood_tile_near2"}) do a.tile_near[i] = eng.raster_create(g, name, with(a, pic, &a.tile_blades, &a.tile_near_cells), size_of(Push), .R32_UINT, .D32_SFLOAT)
	a.tile_cells = eng.compute_create(
		g,
		"wood_tile_cells",
		with(a, pic, &a.args, &a.tile_near_cells),
		size_of(Push),
	)
	a.tile_shade = eng.compute_create(
		g,
		"wood_tile_shade",
		with(
			a,
			pic,
			eng.Uniform{&a.light},
			&a.sky,
			&a.mats,
			&a.tile_what,
			eng.Sampled{&a.tile_deep, pic.sampler},
			&a.tile_sun,
			&a.tile_sums,
			&a.tile_pictures.made,
		),
		size_of(Push),
	)
	a.tile_field = eng.compute_create(
		g,
		"wood_tile_field",
		with(
			a,
			pic,
			eng.Uniform{&a.light},
			&a.sky,
			&a.mats,
			&a.what,
			eng.Sampled{&a.depth, pic.sampler},
			&a.tile_sun,
			&a.sums,
			&a.frame,
			eng.Sampled{&a.tile_pictures.seen, eng.sampler_slanted(g)},
		),
		size_of(Push),
	)
	a.tile_due = -1
}

// The piece seen along one direction, laid on a level plane
tile_see :: proc(a: ^App, p: ^Push, way: [2]f32, side: f32, plane: f32, to, depth: ^eng.Image) {
	HIGH :: 0.85 // m, no blade is higher
	// a copy shows where some of it, 0 .. HIGH up, falls on the piece's place on the plane
	lo, hi: [2]f32
	for i in 0 ..< 2 {
		s0, s1 := -way[i] * plane, way[i] * (HIGH - plane)
		lo[i], hi[i] =
			math.floor((-max(s0, s1) - 0.6) / TILE), math.ceil((TILE - min(s0, s1) + 0.6) / TILE)
	}
	n := max(int(hi.x - lo.x), int(hi.y - lo.y))
	p.eye = {way.x, way.y, plane, side}
	p.more.x, p.more.y, p.more.z = i32(lo.x), i32(lo.y), i32(n)
	eng.raster_draw(
		&a.g,
		&a.tile_draw,
		to,
		depth,
		{},
		TILE_CELLS * TILE_BLADES * 9,
		u32(n * n),
		p,
		keep_depth = true,
	)
}

// The meadow from one map of its piece: no light in it, so only a new recipe draws it anew
map_create :: proc(a: ^App, pic: eng.Sampled, store: proc(g: ^eng.Gpu, size: int) -> eng.Buffer) {
	g := &a.g
	a.map_pictures = eng.pictures_create(g, MAP_SIDE, 2)
	a.map_what = eng.image_create(g, MAP_SIDE, MAP_SIDE, .R32_UINT, {.STORAGE, .COLOR_ATTACHMENT})
	a.map_deep = eng.image_create(
		g,
		MAP_SIDE,
		MAP_SIDE,
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT, .SAMPLED},
	)
	eng.image_general(g, &a.map_what)
	a.map_sums, a.map_means =
		store(g, MAP_SIDE * MAP_SIDE * 32),
		store(g, 2 * MAP_LEVELS * (TILE_ROWS + 1) * TILE_ROUND * 16)
	seen := eng.Sampled{&a.map_pictures.seen, eng.sampler_slanted(g)}
	common := []eng.Binding{eng.Uniform{&a.block}, &a.trees, &a.twigs, &a.limbs, &a.shoots, pic}
	with :: proc(
		common: []eng.Binding,
		more: ..eng.Binding,
	) -> []eng.Binding {return slice.concatenate(
			[][]eng.Binding{common, more},
			context.temp_allocator,
		)}
	a.map_make = eng.compute_create(
		g,
		"wood_map_make",
		with(
			common,
			&a.map_what,
			eng.Sampled{&a.map_deep, pic.sampler},
			&a.map_sums,
			&a.map_pictures.made,
		),
		size_of(Push),
	)
	a.map_mean = eng.compute_create(
		g,
		"wood_map_mean",
		with(common, eng.Uniform{&a.light}, &a.sky, &a.mats, seen, &a.map_means),
		size_of(Push),
	)
	a.map_field = eng.compute_create(
		g,
		"wood_map_field",
		with(
			common,
			eng.Uniform{&a.light},
			&a.sky,
			&a.mats,
			&a.what,
			eng.Sampled{&a.depth, pic.sampler},
			&a.sums,
			&a.frame,
			seen,
			&a.map_means,
		),
		size_of(Push),
	)
	a.map_cells = eng.compute_create(
		g,
		"wood_map_cells",
		with(common, &a.args, &a.tile_near_cells, seen),
		size_of(Push),
	)
	for name, i in ([]string{"wood_map_near3", "wood_map_near2"}) do a.map_near[i] = eng.raster_create(g, name, with(common, &a.tile_blades, &a.tile_near_cells), size_of(Push), .R32_UINT, .D32_SFLOAT)
	a.map_due, a.mean_due = true, true
}
map_take :: proc(a: ^App) {
	g := &a.g
	if a.map_due {
		p: Push
		eng.compute_run(g, &a.tile_grow, 32, 32, &p)
		p.size_time.w = MAP_LOOKS
		for n in 0 ..< MAP_LOOKS {
			p.right.w, p.up.w =
				math.mod(0.7548777 * f32(n + 1), 1) -
				0.5,
				math.mod(0.5698403 * f32(n + 1), 1) -
				0.5
			tile_see(a, &p, 0, MAP_SIDE, 0.25, &a.map_what, &a.map_deep)
			eng.depth_to_read(g, &a.map_deep)
			q := p
			q.more.z = i32(n)
			eng.compute_run(g, &a.map_make, MAP_SIDE, MAP_SIDE, &q)
		}
		eng.pictures_shrink(g, &a.map_pictures, 0)
		eng.pictures_shrink(g, &a.map_pictures, 1)
	}
	p: Push
	eng.compute_run(g, &a.map_mean, TILE_ROUND, (TILE_ROWS + 1) * MAP_LEVELS, &p)
	p.more.w = 1
	eng.compute_run(g, &a.map_mean, TILE_ROUND, (TILE_ROWS + 1) * MAP_LEVELS, &p)
	a.map_due, a.mean_due = false, false
	a.tile_due = -1 // (its blades are of this recipe now)
	eng.stamp(g, "(map)")
}

// Takes the pictures still due, so many of them now
tile_take :: proc(a: ^App, most: int) {
	g := &a.g
	if a.tile_due == -1 {
		p: Push
		eng.compute_run(g, &a.tile_grow, 32, 32, &p)
		p.more.w = 2
		tile_see(
			a,
			&p,
			{-a.to_sun.x, -a.to_sun.z} / a.to_sun.y,
			TILE_SUN,
			0,
			&a.tile_sun,
			&a.tile_sun_deep,
		)
		a.tile_due = TILE_ROWS * TILE_ROUND + 1
	}
	for _ in 0 ..< min(most, a.tile_due) {
		a.tile_due -= 1
		row, k := a.tile_due / TILE_ROUND, a.tile_due % TILE_ROUND
		up, turn :=
			math.to_radians(4 * math.pow(f32(1.6), f32(row)) if row < TILE_ROWS else 90),
			f32(k) *
			math.TAU /
			TILE_ROUND
		flat := math.cos(up) if row < TILE_ROWS else 0
		p: Push
		p.forward = {flat * math.cos(turn), -math.sin(up), flat * math.sin(turn), 0}
		p.size_time = {f32(a.tile_due), 0, 0, TILE_LOOKS}
		for n in 0 ..< TILE_LOOKS {
			p.right.w, p.up.w =
				math.mod(0.7548777 * f32(n + 1), 1) -
				0.5,
				math.mod(0.5698403 * f32(n + 1), 1) -
				0.5
			tile_see(
				a,
				&p,
				{p.forward.x, p.forward.z} / -p.forward.y,
				TILE_SIDE,
				0.25,
				&a.tile_what,
				&a.tile_deep,
			)
			eng.depth_to_read(g, &a.tile_deep)
			q := p
			q.more.z = i32(n)
			eng.compute_run(g, &a.tile_shade, TILE_SIDE, TILE_SIDE, &q)
		}
		eng.pictures_shrink(g, &a.tile_pictures, u32(a.tile_due))
	}
	eng.stamp(g, "(pictures)")
}

bytes_of :: proc(x: []$T) -> []byte {return slice.to_bytes(x)}

// The plants from their files, their twigs' pictures, and the wood
grow :: proc(a: ^App) -> bool {
	g := &a.g
	params := make([]gen.Pine_Params, len(RECIPES))
	count := 0
	for path, k in RECIPES {
		data, err := os.read_entire_file(path, context.temp_allocator)
		p, ok := gen.pine_parse(data)
		if err != nil || !ok {
			fmt.eprintln("wood: can't read", path, "(kept the last)")
			delete(params)
			return false
		}
		p.differing = clamp(p.differing, 1, 16)
		params[k] = p
		count += p.differing
	}
	from := time.tick_now()
	eng.wait_idle(g)
	for &t in a.pines {delete(t.trunk); delete(t.limbs); delete(t.twigs)}
	delete(a.params); delete(a.of); delete(a.pines); delete(a.first_twig); delete(a.first_limb)
	a.params, a.of = params, make([][2]int, len(params))
	a.pines, a.first_twig, a.first_limb =
		make([]gen.Pine, count), make([]u32, count), make([]u32, count)
	twigs := make([dynamic]Twig, context.temp_allocator)
	limbs := make([dynamic]gen.Pine_Limb, context.temp_allocator)
	pictures := make([dynamic]u32, context.temp_allocator)
	shoots: [KINDS * gen.PINE_TWIG_KINDS * gen.PINE_SHOOTS]gen.Pine_Shoot
	four :: proc(v: [3]f32, w: f32) -> [4]f32 {return {v.x, v.y, v.z, w}}
	b := &a.b
	b.kinds = {}
	i := 0
	for p, kind in params {
		K := &b.kinds[kind]
		a.of[kind] = {i, p.differing}
		first, limb := len(twigs), len(limbs)
		for j in 0 ..< p.differing {
			t := &a.pines[i]
			t^ = gen.pine_grow(p, j)
			a.first_twig[i], a.first_limb[i] = u32(len(twigs)), u32(len(limbs))
			for w in t.twigs do append(&twigs, Twig{{w.at.x, w.at.y, w.at.z, w.shade}, {w.along.x, w.along.y, w.along.z, f32(w.kind)}, {w.face.x, w.face.y, w.face.z, min(w.alone, 0.999) + math.floor(w.among * 1000)}})
			append(&limbs, ..t.trunk[:]); append(&limbs, ..t.limbs[:])
			for h in 0 ..< 32 {K.alone[h] += t.alone[h] / f32(p.differing); K.among[h] += t.among[h] / f32(p.differing)}
			i += 1
		}
		for k in 0 ..< gen.PINE_TWIG_KINDS {
			s, _ := gen.pine_shoots(p, k)
			copy(shoots[(kind * gen.PINE_TWIG_KINDS + k) * gen.PINE_SHOOTS:], s[:])
		}
		// a kind's sheet under the last one's; what is small shows its twigs in half as many texels
		shown := SHOWN if p.twig.size > 0.5 || kind == 0 else SHOWN / 2
		sheet := gen.pine_twig_picture(p, shown = shown)
		for y in 0 ..< 2 * SHOWN do for x in 0 ..< 4 * SHOWN do append(&pictures, sheet[y * 4 * shown + x] if x < 4 * shown && y < 2 * shown else 0)
		c, leaves, under := p.colours, p.leaf.long > 0, len(RECIPES) > 1 && kind > 1
		K.needles, K.through =
			four(c.needles, p.twig.size),
			four(c.through, 0.28 * p.leaf.wide if leaves else p.twig.needle_wide)
		K.bark_low, K.bark_high =
			four(c.bark_low, p.twig.needles_per_m), four(c.bark_high, p.twig.needle_long)
		K.more = {
			1 if leaves else 0,
			1 if under else 0,
			f32(kind * gen.PINE_TWIG_KINDS * gen.PINE_SHOOTS),
			0,
		}
		K.sheet = {0, f32(kind * 2 * SHOWN), f32(shown), 0}
		if kind == 0 do b.litter, b.moss = four(c.litter, 0), four(c.moss, 0)
		fmt.printfln(
			"wood: %s: %d differ, %d twigs, %d branch pieces each",
			RECIPES[kind],
			p.differing,
			(len(twigs) - first) / p.differing,
			(len(limbs) - limb) / p.differing,
		)
	}
	assert(
		len(twigs) <= a.twigs.size / size_of(Twig) &&
		len(limbs) <= a.limbs.size / size_of(gen.Pine_Limb),
	)
	eng.buffer_upload(g, &a.twigs, bytes_of(twigs[:]))
	eng.buffer_upload(g, &a.limbs, bytes_of(limbs[:]))
	eng.buffer_upload(g, &a.shoots, bytes_of(shoots[:]))
	land.image_upload(g, &a.picture, slice.reinterpret([]f32, pictures[:]))
	plant(a)
	a.grown = time.duration_milliseconds(time.tick_since(from))
	fmt.printfln(
		"wood: grown and the pictures taken in %.0f ms; sky seen at the ground %.2f",
		a.grown,
		b.kinds[0].among[0],
	)
	return true
}

// Where the trees stand: a place every 5 m, moved by chance, a few left out
plant :: proc(a: ^App) {
	side := SIDES[a.side]
	n := int(side / PLACE)
	delete(a.standing); delete(a.kinds)
	trees := make([dynamic]Tree); kinds := make([dynamic]int)
	hash :: proc(x, y, k: int) -> f32 {
		v := u32(x * 73856093) ~ u32(y * 19349663) ~ u32(k * 83492791)
		v = (v ~ (v >> 13)) * 1274126177; v ~= v >> 16; v *= 2654435761; v ~= v >> 15
		return f32(v >> 8) / 16777216
	}
	slow :: proc(x: [2]f32, k: int) -> f32 { 	// smooth chance, 0 .. 1
		c := [2]int{int(math.floor(x.x)), int(math.floor(x.y))}
		f := x - {f32(c.x), f32(c.y)}
		u := f * f * (3 - 2 * f)
		return math.lerp(
			math.lerp(hash(c.x, c.y, k), hash(c.x + 1, c.y, k), u.x),
			math.lerp(hash(c.x, c.y + 1, k), hash(c.x + 1, c.y + 1, k), u.x),
			u.y,
		)
	}
	stand :: proc(
		a: ^App,
		trees: ^[dynamic]Tree,
		kinds: ^[dynamic]int,
		at: [2]f32,
		kind: int,
		one, scale, turned, about: f32,
		tint: u32,
	) {
		k := a.of[kind][0] + int(one * f32(a.of[kind][1])) % a.of[kind][1]
		turn := turned * math.TAU
		append(
			trees,
			Tree {
				{at.x, 0, at.y, scale},
				{math.cos(turn), math.sin(turn), about, a.pines[k].tall},
				{a.first_twig[k], a.first_limb[k], tint, u32(kind)},
			},
		)
		append(kinds, k)
	}
	here :: proc(x, y, n: int) -> bool {return(
			x >= 0 &&
			y >= 0 &&
			x < n &&
			y < n &&
			hash(x - n / 2, y - n / 2, 1) > 0.08 \
		)}
	mixed := len(RECIPES) > 1
	for y in 0 ..< n do for x in 0 ..< n {
		if a.meadow do break
		if !here(x, y, n) do continue
		wx, wy := x - n / 2, y - n / 2
		at := [2]f32{f32(wx) + 0.5 + 0.7 * (hash(wx, wy, 2) - 0.5), f32(wy) + 0.5 + 0.7 * (hash(wx, wy, 3) - 0.5)} * PLACE
		about := f32(0)
		for dy in -1 ..= 1 do for dx in -1 ..= 1 do if (dx != 0 || dy != 0) && here(x + dx, y + dy, n) do about += 1.0 / 8
		kind := 1 if mixed && slow(at / 18, 8) + 0.35 * (1 - about) > 0.62 else 0
		stand(a, &trees, &kinds, at, kind, hash(wx, wy, 4), 0.92 + 0.16 * hash(wx, wy, 6), hash(wx, wy, 5), about, u32(hash(wx, wy, 7) * 8))
	}
	if mixed && a.under && !a.meadow { 	// under them: a place every 0.8 m; ferns and bilberries in patches of their own, bushes and young trees where the wood is thin
		STEP :: f32(0.8)
		m := int((side + 12) / STEP)
		stood := len(trees)
		for y in 0 ..< m do for x in 0 ..< m {
			wx, wy := x - m / 2, y - m / 2
			at := [2]f32{f32(wx) + hash(wx, wy, 12), f32(wy) + hash(wx, wy, 13)} * STEP
			inside := side / 2 - max(abs(at.x), abs(at.y)) // m from the edge
			away := f32(99) // from the next trunk
			for t in trees[:stood] do away = min(away, linalg.length(t.at.xz - at))
			if away < 0.35 do continue
			lot, about := hash(wx, wy, 14), math.smoothstep(f32(-3), f32(6), inside)
			fern := math.smoothstep(f32(0.52), f32(0.7), slow(at / 7, 21) * 0.75 + slow(at / 2.1, 22) * 0.25) * math.smoothstep(f32(-3), f32(1), inside)
			berry := math.smoothstep(f32(0.42), f32(0.6), slow(at / 9, 23) * 0.7 + slow(at / 2.4, 24) * 0.3) * math.smoothstep(f32(-1), f32(4), inside)
			edge := math.smoothstep(f32(-4), f32(-1), inside) * (1 - math.smoothstep(f32(1), f32(5), inside))
			gap := math.smoothstep(f32(2.0), f32(3.2), away)
			kind := -1
			switch {
			case lot < 0.012 * gap + 0.05 * edge:
				kind = 4
			case lot < 0.03 * gap + 0.07 * edge:
				kind = 5 if hash(wx, wy, 15) < 0.5 else 6
			case lot < 0.1 + 0.55 * fern && fern > 0.05:
				kind = 2
			case lot > 1 - 0.9 * berry:
				kind = 3
			}
			if kind < 0 || len(trees) >= MOST_TREES do continue
			stand(a, &trees, &kinds, at, kind, hash(wx, wy, 16), 0.75 + 0.45 * hash(wx, wy, 17), hash(wx, wy, 18), about, u32(hash(wx, wy, 19) * 8))
		}
	}
	assert(len(trees) <= MOST_TREES)
	a.standing, a.kinds = trees[:], kinds[:]
	if len(trees) > 0 do eng.buffer_upload(&a.g, &a.trees, bytes_of(a.standing))
	a.b.litter.w = side / 2
	a.shadow_due = true
}

sun_set :: proc(a: ^App) {
	g := &a.g
	eng.wait_idle(g)
	s := SUNS[a.sun]
	to := linalg.normalize(a.air.sun.to_sun)
	if s[0] > 0 {
		up, t := math.to_radians(s[0]), math.to_radians(s[1]) + math.atan2(to.z, to.x)
		to = {math.cos(t) * math.cos(up), math.sin(up), math.sin(t) * math.cos(up)}
	}
	a.to_sun = to
	m := a.sky_map
	shade.sky_build(
		m,
		{to_sun = to},
		{haze = a.air.atmosphere.haze, ground_albedo = a.air.atmosphere.ground_albedo},
	)
	l: Light_Block
	l.sun = {m.to_key.x, m.to_key.y, m.to_key.z, m.origin}
	l.sh = m.sh
	l.sun_light = {m.key.x, m.key.y, m.key.z, 1}
	x, _ := shade.exposure(shade.light_ev(m.ground_up), a.air.exposure.stops, a.air.exposure.curve)
	l.display = {2, x, 0, 1}
	eng.buffer_upload(g, &a.light, slice.bytes_from_ptr(&l, size_of(l)))
	eng.buffer_upload(g, &a.sky, slice.bytes_from_ptr(&m.texels, size_of(m.texels)))
	a.shadow_due, a.meadow_sun_due, a.tile_due, a.mean_due = true, true, -1, true
}

// ---------------------------------------------------------------- a frame

draw :: proc(a: ^App, v: View) {
	g := &a.g
	right := linalg.normalize(linalg.cross(v.forward, [3]f32{0, 1, 0}))
	up := linalg.cross(right, v.forward)
	p: Push
	p.size_time = {f32(a.size.x), f32(a.size.y), a.further, f32(a.first + a.samples)}
	p.eye = {v.eye.x, v.eye.y, v.eye.z, 0}
	p.forward = {v.forward.x, v.forward.y, v.forward.z, 1 / math.tan(math.to_radians(FOCAL_UP))}
	p.right, p.up = {right.x, right.y, right.z, 0}, {up.x, up.y, up.z, 0}
	// the trees in view, nearest first
	Near :: struct {
		i: int,
		d: f32,
	}
	near := make([dynamic]Near, context.temp_allocator)
	all := a.shadow_due
	for t, i in a.standing {
		o := t.at.xyz + {0, 0.5 * t.turn.w, 0} - v.eye
		r := 0.55 * t.turn.w + 1.5
		if !all && linalg.dot(o, v.forward) < -r do continue
		append(&near, Near{i, linalg.length(o)})
	}
	slice.sort_by(near[:], proc(a, b: Near) -> bool {return a.d < b.d})
	list := make([dynamic]u32, 0, 1 << 20, context.temp_allocator)
	for n in near do for k in 0 ..< len(a.pines[a.kinds[n.i]].twigs) do append(&list, u32(n.i) << 14 | u32(k))
	a.counts[0] = u32(len(list))
	p.more.x = i32(len(list))
	for n in near do for k in 0 ..< len(a.pines[a.kinds[n.i]].limbs) do append(&list, u32(n.i) << 14 | u32(k + len(a.pines[a.kinds[n.i]].trunk)))
	a.counts[1] = u32(len(list)) - a.counts[0]
	p.more.y = i32(len(list))
	for n in near do for k in 0 ..< len(a.pines[a.kinds[n.i]].trunk) do append(&list, u32(n.i) << 14 | u32(k))
	a.counts[2] = u32(len(list)) - u32(p.more.y)
	assert(len(list) <= MOST_LIST)
	b := &a.b
	if a.shadow_due { 	// the sun's picture frames the whole wood
		tall := f32(0)
		for t in a.pines do tall = max(tall, t.tall * 1.1)
		half := a.b.litter.w + 3
		ahead := -a.to_sun
		r := linalg.normalize(linalg.cross(ahead, [3]f32{0.01, 1, 0}))
		u := linalg.cross(r, ahead)
		reach := linalg.length([3]f32{half * 1.4142, tall / 2, 0})
		b.sun_right, b.sun_up, b.sun_ahead, b.middle =
			{r.x, r.y, r.z, 0},
			{u.x, u.y, u.z, 0},
			{ahead.x, ahead.y, ahead.z, reach},
			{0, tall / 2, 0, reach}
	}
	b.grass = a.grass if a.meadow else {}
	b.sun_right.w = f32(MOST_BLADES)
	sun_now :=
		a.grass_way == .Meadow &&
		(a.meadow_sun_due || linalg.length(v.eye - a.meadow_sun_at) > 0.2 * a.meadow_block.near.w)
	if sun_now { 	// a picture from the sun about what one looks at close by, and one of all
		level := linalg.normalize([3]f32{v.forward.x, 0, v.forward.z})
		wide := clamp(3 * v.eye.y, 12, b.litter.w * 1.4142 + 2)
		at := [3]f32{v.eye.x, 0.2, v.eye.z} + level * (0.75 * wide)
		a.meadow_block.near, a.meadow_block.far =
			{at.x, at.y, at.z, wide}, {0, 0.2, 0, b.litter.w * 1.4142 + 2}
		a.meadow_sun_at = v.eye
	}
	b.meadow = a.meadow_block
	if a.meadow do switch a.grass_way {
	case .Map, .Tile, .Meadow:
	case .Engine:
	case .Bare:
		b.grass.ends.x = 1e6; b.grass.tufts.yzw = 0
	case .Whole, .Whole_Bent:
		b.grass.place.z, b.grass.ends.x = 1e6, 1e-3
		b.grass.tufts.yzw = 0
		b.grass.ends.z = 0
		if a.grass_way == .Whole_Bent do b.grass.ends.w = 1e6
	}
	eng.writes_begin(g)
	eng.buffer_write(g, &a.list, 0, bytes_of(list[:]))
	eng.buffer_write(g, &a.block, 0, slice.bytes_from_ptr(b, size_of(Block)))
	eng.writes_end(g)
	eng.stamp(g, "(list)")
	way := i32(0 if a.by_formula else 1)
	passes :: proc(a: ^App, to, depth: ^eng.Image, p: ^Push) {
		g := &a.g
		eng.raster_draw(
			g,
			&a.trunk_pass,
			to,
			depth,
			{},
			72,
			a.counts[2],
			p,
			keep_depth = true,
			more = {{&a.limb_pass, a.counts[1], 6}},
		)
		eng.depth_to_read(g, depth)
		eng.raster_draw(
			g,
			&a.twig_pass,
			to,
			depth,
			{},
			6,
			a.counts[0],
			p,
			keep_depth = true,
			onto = true,
		)
		eng.depth_to_read(g, depth)
	}
	if a.shadow_due {
		p.more.w = way | 2
		passes(a, &a.sun_deep, &a.sun_depth, &p)
		a.shadow_due = false
	}
	// every blade in the picture, or in one from the sun (2, 6)
	meadow :: proc(a: ^App, to, depth: ^eng.Image, p: Push, from: i32, lo, hi: [2]f32) {
		g, step := &a.g, a.meadow_block.blade.z
		q := p
		q.more = {
			i32(math.floor(lo.x / step)),
			i32(math.floor(lo.y / step)),
			i32(math.ceil((hi.x - lo.x) / step)) + 1,
			from,
		}
		tall := i32(math.ceil((hi.y - lo.y) / step)) + 1
		q.size_time.z = f32(tall)
		start := [16]u32{0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0}
		eng.buffer_update(g, &a.args, slice.to_bytes(start[:]))
		eng.compute_run(g, &a.meadow_pick, u32(q.more.z), u32(tall), &q)
		r := p
		r.more.w = from
		for &pass, i in a.meadow_draw {
			eng.raster_draw(
				g,
				&pass,
				to,
				depth,
				{},
				0,
				0,
				&r,
				args = &a.args,
				args_at = 16 * i,
				keep_depth = true,
				onto = i > 0,
			)
			if from == 0 do eng.depth_to_read(g, depth)
		}
	}
	all_ := [2]f32{b.litter.w, b.litter.w}
	if sun_now {
		meadow(a, &a.meadow_sun[0], &a.meadow_sun_depth, p, 2, -all_, all_)
		meadow(a, &a.meadow_sun[1], &a.meadow_sun_depth, p, 6, -all_, all_)
		a.meadow_sun_due = false
	}
	if a.grass_way == .Tile && a.tile_due != 0 do tile_take(a, 8)
	if a.meadow_new && a.grass_way == .Map && (a.map_due || a.mean_due) do map_take(a)
	p.more.w = way
	for at in 0 ..< a.samples {
		k := a.first + at
		if a.live do p.right.w, p.up.w = math.mod(0.7548777 * f32(k + 1), 1) - 0.5, math.mod(0.5698403 * f32(k + 1), 1) - 0.5
		else if a.samples > 1 {
			AT := [4][2]f32{{-0.125, -0.375}, {0.375, -0.125}, {0.125, 0.375}, {-0.375, 0.125}}
			p.right.w, p.up.w = AT[k % 4].x, AT[k % 4].y
			if a.samples > 4 do p.right.w, p.up.w = math.mod(0.7548777 * f32(k + 1), 1) - 0.5, math.mod(0.5698403 * f32(k + 1), 1) - 0.5
		}
		p.more.z = i32(k)
		if a.meadow && (a.grass_way == .Tile || a.grass_way == .Map) {
			q := p
			end := a.meadow_block.ends.y
			q.more = {
				i32(math.floor((v.eye.x - end) / a.meadow_block.blade.z)),
				i32(math.floor((v.eye.z - end) / a.meadow_block.blade.z)),
				i32(math.ceil(2 * end / a.meadow_block.blade.z)) + 1,
				0,
			}
			start := [16]u32{0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0}
			eng.buffer_update(g, &a.args, slice.to_bytes(start[:]))
			if v.eye.y - 0.8 < min(end, 11) do eng.compute_run(g, &a.map_cells if a.grass_way == .Map else &a.tile_cells, u32(q.more.z), u32(q.more.z), &q)
			r := p
			r.more.w = 0
			for &pass, i in (&a.map_near if a.grass_way == .Map else &a.tile_near) {
				eng.raster_draw(
					g,
					&pass,
					&a.what,
					&a.depth,
					{},
					0,
					0,
					&r,
					args = &a.args,
					args_at = 16 * i,
					keep_depth = true,
					onto = i > 0,
				)
				eng.depth_to_read(g, &a.depth)
			}
			eng.compute_run(
				g,
				&a.map_field if a.grass_way == .Map else &a.tile_field,
				a.size.x,
				a.size.y,
				&p,
			)
			continue
		}
		if a.meadow && a.grass_way == .Meadow {
			meadow(a, &a.what, &a.depth, p, 0, -all_, all_)
			eng.compute_run(g, &a.meadow_shade, a.size.x, a.size.y, &p)
			continue
		}
		if a.meadow {
			q := p // the cells round the eye, of those the ones inside the patch
			step := a.grass.place.x
			end := 1.4 * 0.5 * p.forward.w * f32(a.size.y) * a.grass.blade.y / b.grass.ends.x // (1.4: grass.slang's FADE_TO)
			lo, hi := [2]f32{v.eye.x - end, v.eye.z - end}, [2]f32{v.eye.x + end, v.eye.z + end}
			for i in 0 ..< 2 do lo[i], hi[i] = clamp(lo[i], -b.litter.w, b.litter.w), clamp(hi[i], -b.litter.w, b.litter.w)
			q.more = {
				i32(math.floor(lo.x / step)),
				i32(math.floor(lo.y / step)),
				i32(math.ceil((hi.x - lo.x) / step)) + 1,
				i32(math.ceil((hi.y - lo.y) / step)) + 1,
			}
			start := [16]u32{0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0}
			eng.buffer_update(g, &a.args, slice.to_bytes(start[:]))
			eng.compute_run(g, &a.grass_pick, u32(q.more.z), u32(q.more.w), &q)
			for pass, i in ([]^eng.Compute{&a.grass_three, &a.grass_two, &a.grass_one}) {
				eng.raster_draw(
					g,
					pass,
					&a.what,
					&a.depth,
					{},
					0,
					0,
					&p,
					args = &a.args,
					args_at = 16 * i,
					keep_depth = true,
					onto = i > 0,
				)
				eng.depth_to_read(g, &a.depth)
			}
		} else do passes(a, &a.what, &a.depth, &p)
		eng.compute_run(g, &a.shade_pass, a.size.x, a.size.y, &p)
	}
}

// from the edge of the patch, looking at its middle (walking: ahead)
rise_view :: proc(a: ^App, high: f32) -> View {
	eye := [3]f32{0, high, -a.b.litter.w + 6}
	return {"", eye, linalg.normalize([3]f32{0, -0.12, 1} if high < 5 else -eye)}
}

views :: proc(a: ^App) -> [4]View {
	n :: linalg.normalize
	half := a.b.litter.w
	// before a crown at the wood's edge, from the sun's side: a low twig that reaches out
	best, at := f32(-1e9), [3]f32{}
	out := n([3]f32{a.to_sun.x, 0, a.to_sun.z})
	for t, i in a.standing do for w in a.pines[a.kinds[i]].twigs {
		o := w.at + w.along * 0.5
		q := t.at.xyz + t.at.w * [3]f32{o.x * t.turn.x - o.z * t.turn.y, o.y, o.x * t.turn.y + o.z * t.turn.x}
		if s := linalg.dot(q, out) - 0.6 * q.y; s > best do best, at = s, q
	}
	if a.meadow_new do return {rise_view(a, 1.6), rise_view(a, 10), rise_view(a, 25), rise_view(a, 100)}
	if a.field do return {{"stand", {0, 1.6, 0}, n([3]f32{0.35, -0.16, 0.9})}, {"rim", {3, 1.6, -half - 5}, n([3]f32{0.12, -0.12, 1})}, {"low", {-6, 0.55, 7}, n([3]f32{-0.6, -0.12, -0.7})}, {"above", {-14, 27, -half - 16}, n([3]f32{0.35, -0.48, 1})}}
	if len(RECIPES) > 1 do return {{"floor", {0, 1.6, 0}, n([3]f32{0.35, -0.16, 0.9})}, {"rim", {3, 1.6, -half - 9}, n([3]f32{0.12, -0.02, 1})}, {"low", {-6, 0.75, 7}, n([3]f32{-0.6, -0.2, -0.7})}, {"above", {-14, 27, -half - 16}, n([3]f32{0.35, -0.48, 1})}}
	return {
		{"inside", {0, 1.6, 0}, n([3]f32{0.35, 0.14, 0.9})},
		{"edge", {2, 1.6, -half - 11}, n([3]f32{-0.05, 0.3, 1})},
		{"twig", at + 1.2 * out + {0, 0.25, 0}, n(-out + {0, -0.12, 0})},
		{"above", {-14, 27, -half - 16}, n([3]f32{0.35, -0.48, 1})},
	}
}

// ---------------------------------------------------------------- the walk, the test

walk :: proc(a: ^App) {
	g := &a.g
	eye: [3]f32
	yaw, pitch: f32
	stand :: proc(v: View, eye: ^[3]f32, yaw, pitch: ^f32) {
		eye^ = v.eye
		yaw^, pitch^ =
			math.to_degrees(math.atan2(v.forward.x, -v.forward.z)),
			math.to_degrees(math.asin(v.forward.y))
	}
	spot, fly := 0, false
	stand(views(a)[0], &eye, &yaw, &pitch)
	newest :: proc() -> (t: i64) { 	// of the recipes
		if st, err := os.modification_time_by_path(GRASS); err == nil do t = time.time_to_unix_nano(st)
		for r in MEADOWS do if st, err := os.modification_time_by_path(r); err == nil do t = max(t, time.time_to_unix_nano(st))
		for r in RECIPES do if st, err := os.modification_time_by_path(r); err == nil do t = max(t, time.time_to_unix_nano(st))
		return
	}
	stamp := newest()
	last, looked := time.tick_now(), time.tick_now()
	was: [4][3]f32
	auto, n := eng.env("NME_W_AUTO") != "", 0
	compared := a.soft == 1 // G: from the map, every blade of it, the grass of the hills
	eng.mouse_capture(g, true)
	for {
		if time.tick_since(looked) > 250 * time.Millisecond {
			looked = time.tick_now()
			if st := newest(); st != stamp {stamp = st; if a.meadow do grass_read(a)
				else do grow(a)}
		}
		if !eng.frame_begin(g, &a.frame) do break
		n += 1
		dt := min(f32(time.duration_seconds(time.tick_since(last))), 0.05)
		last = time.tick_now()
		m := eng.mouse_moved(g)
		if !auto {yaw += m.x * 0.06; pitch = clamp(pitch - m.y * 0.06, -89, 89)}
		if eng.key_pressed(g, glfw.KEY_1) && !a.by_formula do a.by_formula, a.shadow_due = true, true
		if eng.key_pressed(g, glfw.KEY_2) && a.by_formula do a.by_formula, a.shadow_due = false, true
		if eng.key_pressed(g, glfw.KEY_F) do fly = !fly
		if eng.key_pressed(g, glfw.KEY_V) || auto && n % 40 == 0 {
			spot = (spot + 1) % 4
			stand(views(a)[spot], &eye, &yaw, &pitch)
			fly = spot >= (1 if a.meadow_new else 2)
		}
		if eng.key_pressed(g, glfw.KEY_T) ||
		   auto && n == 90 {a.sun = (a.sun + 1) % len(SUNS); sun_due = true}
		if eng.key_pressed(
			g,
			glfw.KEY_M,
		) {a.meadow = !a.meadow; wood_due = true; if a.side == 3 do a.side = 1}
		if eng.key_pressed(g, glfw.KEY_G) && compared {
			a.grass_way =
				.Meadow if a.grass_way == .Map else .Engine if a.grass_way == .Meadow else .Map
		} else if eng.key_pressed(g, glfw.KEY_G) && a.meadow_new do a.grass_way = .Meadow if a.grass_way == .Tile else .Engine if a.grass_way == .Meadow else .Tile
		if eng.key_pressed(g, glfw.KEY_G) && MOST_BLADES > 1 << 18 do a.grass_way = .Engine if a.grass_way == .Whole else .Whole
		if eng.key_pressed(g, glfw.KEY_U) {a.under = !a.under; wood_due = true}
		if eng.key_pressed(g, glfw.KEY_B) && !a.meadow_new ||
		   auto &&
			   n ==
				   130 {a.side = (a.side + 1) % (4 if a.meadow && MOST_BLADES > 1 << 18 else 3); wood_due = true}
		y, q := math.to_radians(yaw), math.to_radians(pitch)
		f := [3]f32{math.sin(y) * math.cos(q), math.sin(q), -math.cos(y) * math.cos(q)}
		right, level := [3]f32{math.cos(y), 0, math.sin(y)}, [3]f32{math.sin(y), 0, -math.cos(y)}
		ahead := f if fly else level
		move: [3]f32
		if eng.key_down(g, glfw.KEY_W) do move += ahead
		if eng.key_down(g, glfw.KEY_S) do move -= ahead
		if eng.key_down(g, glfw.KEY_D) do move += right
		if eng.key_down(g, glfw.KEY_A) do move -= right
		if move != {} do eye += linalg.normalize(move) * (f32(6) if eng.key_down(g, glfw.KEY_LEFT_SHIFT) else f32(3)) * (2 if fly else 1) * dt
		eye.y = max(eye.y, 0.3) if fly else 1.6
		if a.meadow_new && a.grass_way == .Meadow { 	// one sample a frame; standing still the picture gathers them
			now := [4][3]f32{eye, f, a.to_sun, {f32(a.meadow_sun_due ? 1 : 0), 0, 0}}
			a.live, a.samples = true, 1
			a.first = a.first + 1 if now == was && !a.meadow_sun_due && a.first < 4000 else 0
			was = now
		} else do a.live, a.samples, a.first = false, 4, 0
		draw(a, {"", eye, f})
		eng.text_line(
			&a.text,
			0,
			fmt.tprintf(
				"twigs %s (1, 2)   sun %.0f degrees up (T)   wood %.0f m wide, %d plants (B)   U: undergrowth",
				"by formula" if a.by_formula else "from their picture",
				math.to_degrees(math.asin(a.to_sun.y)),
				SIDES[a.side],
				len(a.standing),
			),
		)
		if a.meadow && MOST_BLADES > 1 << 18 do eng.text_line(&a.text, 0, fmt.tprintf("grass: %s (G)   %.0f m wide   %.1f m up   sun (T)", "EVERY BLADE" if a.grass_way == .Whole else "as in the hills", SIDES[a.side], eye.y))
		if a.meadow_new do eng.text_line(&a.text, 0, fmt.tprintf("%s (G)   %.0f m wide   %.1f m up   sun (T)%s", "THE COMBINED GRASS, CHEAP" if a.grass_way == .Map else "THE NEW MEADOW" if a.grass_way == .Tile else "THE COMBINED GRASS, EVERY BLADE" if a.grass_way == .Meadow && a.soft == 1 else "the new meadow, EVERY BLADE" if a.grass_way == .Meadow else "the grass of the hills", SIDES[a.side], eye.y, "   EVERY BLADE: stand still, the picture clears up" if a.grass_way == .Meadow else ""))
		eng.text_line(
			&a.text,
			1,
			"W A S D, Shift fast, F walk/fly, V next view, F12 picture, Esc; the recipe grows anew when saved",
		)
		eng.text_line(
			&a.text,
			2,
			fmt.tprintf(
				"GPU %.1f ms (4 samples a pixel; no upscaler here)   %d twigs drawn",
				g.gpu_ms,
				a.counts[0],
			),
		)
		eng.text_draw(g, &a.text)
		eng.frame_end(g, &a.frame)
		if eng.key_pressed(g, glfw.KEY_F12) {
			os.make_directory_all("debug/wood")
			eng.image_save_png(
				g,
				&a.frame,
				fmt.tprintf("debug/wood/wood-%d.png", time.time_to_unix(time.now())),
			)
			last = time.tick_now()
		}
		if path := eng.shot_due(n - 1); path != "" {eng.image_save_png(g, &a.frame, path); break}
		if sun_due {sun_due = false; sun_set(a)}
		if wood_due {wood_due = false; eng.wait_idle(g); plant(a)}
		if auto && n > 200 do break
		free_all(context.temp_allocator)
	}
}
sun_due, wood_due: bool

// Up from the edge of the patch, all of it in the picture: pictures, blades drawn, what each costs
rise :: proc(a: ^App) {
	g := &a.g
	into := strings.clone(eng.env("NME_W_INTO") if eng.env("NME_W_INTO") != "" else "debug/wood")
	if film := eng.env("NME_W_FILM"); film != "" { 	// x, up, ahead cm a frame, from so high: 24 frames of four samples
		n: [4]f32
		for part, i in strings.split(film, ",", context.temp_allocator) do if i < 4 do n[i], _ = strconv.parse_f32(part)
		v := rise_view(a, n.w)
		if eng.env("NME_W_DOWN") != "" do v.eye.z, v.forward = 0, linalg.normalize([3]f32{0, -1, 0.01}) // a top-down game
		if one := eng.env("NME_W_SUN");
		   one != "" {a.sun = clamp(int(one[0]) - 48, 0, len(SUNS) - 1); sun_set(a)}
		a.grass_way, a.samples =
			.Meadow if eng.env("NME_W_WAY") == "Meadow" else .Map if eng.env("NME_W_WAY") == "Map" else .Tile,
			4
		ahead := linalg.normalize([3]f32{v.forward.x, 0, v.forward.z})
		for k in 0 ..< 45 {
			if !eng.frame_begin(g, &a.frame) do return
			draw(a, v)
			eng.frame_end(g, &a.frame)
			if k < 21 do continue
			eng.image_save_png(g, &a.frame, fmt.tprintf("%s/f%02d.png", into, k - 21))
			v.eye += {n.x, n.y, 0} * 0.01 + ahead * n.z * 0.01
		}
		return
	}
	for high in ([?]f32{0, 1.6, 4, 10, 25, 50, 100, 200}) do for way in Grass_Way { 	// 0: standing in the middle
		if a.meadow_new != (way == .Map || way == .Tile || way == .Meadow) || eng.env("NME_W_WAY") != "" && eng.env("NME_W_WAY") != fmt.tprint(way) || a.meadow_new && high != 1.6 && high != 10 && high != 25 && high != 100 do continue
		if way == .Whole_Bent && high != 1.6 && high != 25 do continue
		a.grass_way = way
		v := rise_view(a, high)
		if high == 0 do v = views(a)[0]
		a.samples = 1
		for way == .Tile && a.tile_due != 0 {
			if !eng.frame_begin(g, &a.frame) do return
			draw(a, v)
			eng.frame_end(g, &a.frame)
			free_all(context.temp_allocator)
		}
		a.samples = 16
		if !eng.frame_begin(g, &a.frame) do return
		draw(a, v)
		eng.frame_end(g, &a.frame)
		eng.image_save_png(g, &a.frame, fmt.tprintf("%s/%v_%v.png", into, high, way))
		held: [16]u32
		eng.buffer_read(g, &a.args, bytes_of(held[:]))
		a.samples = 1
		clear(&names); clear(&sums_ms)
		for n in 0 ..< 50 {
			if n == 15 do timed = 0
			if !eng.frame_begin(g, &a.frame) do return
			draw(a, v)
			eng.frame_end(g, &a.frame)
			free_all(context.temp_allocator)
		}
		n := f64(timed)
		timed = -1
		fmt.printf("%6.1f m %-10v blades %5.2f M (3 parts %d, 2 parts %d)", high, way, f64(held[12] + held[13] + held[14]) / 1e6, held[12], held[13])
		for name, i in names do if len(name) > 5 && name[:5] == "wood_" do fmt.printf(" %s %.2f", name[5:], sums_ms[i] / n)
		fmt.println()
	}
}

measure :: proc(a: ^App) {
	g := &a.g
	os.make_directory_all("debug/wood")
	into := strings.clone(eng.env("NME_W_INTO") if eng.env("NME_W_INTO") != "" else "debug/wood") // (the frames below empty what eng.env gives)
	defer delete(into)
	meadow := a.meadow
	if film := eng.env("NME_W_FILM"); film != "" { 	// so many cm to the right, ahead a frame: 16 frames of the first view
		step: [2]f32
		if k := strings.index(film, ",");
		   k >
		   0 {step.x, _ = strconv.parse_f32(film[:k]); step.y, _ = strconv.parse_f32(film[k + 1:])}
		v := views(a)[0]
		right := linalg.normalize(linalg.cross(v.forward, [3]f32{0, 1, 0}))
		ahead := linalg.cross([3]f32{0, 1, 0}, right)
		a.by_formula, a.samples = false, 4
		for n in 0 ..< 16 {
			if !eng.frame_begin(g, &a.frame) do return
			draw(a, v)
			eng.frame_end(g, &a.frame)
			eng.image_save_png(g, &a.frame, fmt.tprintf("%s/f%02d.png", into, n))
			v.eye += (right * step.x + ahead * step.y) * 0.01
		}
		return
	}
	for v in views(a) do for formula in ([2]bool{true, false}) {
		a.by_formula, a.shadow_due = formula, true
		if meadow { 	// the patch as a wood, then as a meadow
			a.by_formula, a.meadow = false, !formula
			eng.wait_idle(g)
			plant(a)
		} else if len(RECIPES) > 1 { 	// both from pictures: first the wood without its undergrowth, then with
			a.by_formula, a.under = false, !formula
			eng.wait_idle(g)
			plant(a)
		}
		a.samples = 4
		if !eng.frame_begin(g, &a.frame) do return
		draw(a, v)
		eng.frame_end(g, &a.frame)
		eng.image_save_png(g, &a.frame, fmt.tprintf("%s/%s_%s.png", into, v.name, ("wood" if formula else "meadow") if meadow else ("formula" if formula else "picture")))
		if eng.env("NME_W_SHORT") != "" do continue
		a.samples = 1
		clear(&names); clear(&sums_ms)
		for n in 0 ..< 200 {
			if n == 60 do timed = 0
			if !eng.frame_begin(g, &a.frame) do return
			draw(a, v)
			eng.frame_end(g, &a.frame)
			free_all(context.temp_allocator)
		}
		n := f64(timed)
		timed = -1
		fmt.printf("%-7s %-8s", v.name, ("wood" if formula else "meadow") if meadow else ("formula" if formula else "picture"))
		for name, i in names do if len(name) > 5 && name[:5] == "wood_" do fmt.printf(" %s %.3f", name[5:], sums_ms[i] / n)
		fmt.printfln("   twigs %d", a.counts[0])
	}
	fmt.println("card memory:", eng.card_memory.now / 1000000, "MB")
}
