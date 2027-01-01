// The world's shaders, the Slang sources in this folder, and how each is compiled
// (eng.slang_shader: the first time a program asks for one, and again when it changed).
//
// A program asks for "<name>.spv" (compute) or "<name>.vert.spv" / "<name>.frag.spv" (raster: the
// entries vs_main and fs_main). The source is <name>.slang, raster/<name>.slang (raster),
// forest/<name>.slang, or for the test programs' "terrain_<n>" and "wood_<n>" terrain/<n>.slang
// and wood/<n>.slang; RULES names the others and the defines they are compiled with (NME's
// build.bat, run_terrain.bat and run_wood.bat had them). A few sources (GENERATED_SOURCES)
// include a file the program writes (generated_folder: the world materials' looks), found through
// the folder it is in (spirv's `include`). Every shader that includes lib/scene.slang includes
// shapes.slang, the shapes of looks: a stand-in (SHAPES_STAND_IN) that defines none, or the
// scene's own (set_shapes_folder), for the shaders that read it.
package shaders

import eng "../.."
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import vk "vendor:vulkan"

SOURCE_DIR :: "src/engine/world/shaders/"

@(private)
Rule :: struct {
	name:    string, // the program's name (without .spv, .vert.spv, .frag.spv)
	source:  string, // under SOURCE_DIR
	defines: []string,
}

@(private)
RULES := [?]Rule {
	// the forest's and the meadow's (town, terrain)
	{"forest_trunks", "forest/forest_limbs.slang", {"TRUNK"}},
	{"shade_crowns", "forest/shade_draw.slang", nil},
	{"shade_trunks", "forest/shade_draw.slang", {"TRUNK"}},
	{"forest_grass2", "forest/grass.slang", {"PARTS=2"}},
	{"forest_grass3", "forest/grass.slang", {"PARTS=3"}},
	{"grass_grow", "wood/tile_grow.slang", {"HILLS"}},
	{"grass_make", "wood/map_make.slang", {"HILLS"}},
	{"grass_mean", "wood/map_mean.slang", {"HILLS"}},
	{"grass_see", "wood/tile_draw.slang", {"HILLS", "PARTS=2"}},
	{"grass_place", "forest/grass_pick.slang", {"PLACES"}},
	// terrain's tests (TERRAIN_MODE)
	{"terrain_march_a", "terrain/march.slang", {"LID"}},
	{"terrain_march_b", "terrain/march.slang", nil},
	{"terrain_count_a", "terrain/march.slang", {"LID", "COUNT"}},
	{"terrain_count_b", "terrain/march.slang", {"COUNT"}},
	{"terrain_add", "terrain/calm.slang", {"ADD"}},
	{"terrain_flicker", "terrain/calm.slang", nil},
	{"terrain_live_exact", "terrain/exact.slang", {"LIVE"}},
	{"terrain_live_check", "terrain/check.slang", {"LIVE"}},
	{"terrain_live_listed", "terrain/live_things.slang", {"LIST"}},
	{"terrain_far_add", "terrain/live_far_check.slang", {"ADD"}},
	{"terrain_far_mask", "terrain/live_far_check.slang", {"MASK"}},
	{"terrain_far_check", "terrain/live_far_check.slang", nil},
	{"terrain_forest_grid", "terrain/live_grid.slang", {"FOREST"}},
	// wood's
	{"wood_trunks", "wood/limbs.slang", {"TRUNK"}},
	{"wood_grass1", "wood/grass.slang", {"PARTS=1"}},
	{"wood_grass2", "wood/grass.slang", {"PARTS=2"}},
	{"wood_grass3", "wood/grass.slang", {"PARTS=3"}},
	{"wood_meadow1", "wood/meadow.slang", {"PARTS=1"}},
	{"wood_meadow2", "wood/meadow.slang", {"PARTS=2"}},
	{"wood_meadow3", "wood/meadow.slang", {"PARTS=3"}},
	{"wood_tile_draw", "wood/tile_draw.slang", {"PARTS=2"}},
	{"wood_tile_near2", "wood/tile_near.slang", {"PARTS=2"}},
	{"wood_tile_near3", "wood/tile_near.slang", {"PARTS=3"}},
	{"wood_map_near2", "wood/map_near.slang", {"PARTS=2"}},
	{"wood_map_near3", "wood/map_near.slang", {"PARTS=3"}},
}

// The shader of a file asked for: <name>.spv, <name>.vert.spv or <name>.frag.spv; `include` and
// `shapes` as in check
@(private)
shader :: proc(file: string, include := "", shapes := "") -> (job: eng.SlangShader) {
	name, stage, entry := file, "compute", "main"
	switch {
	case strings.has_suffix(file, ".vert.spv"):
		name, stage, entry = file[:len(file) - len(".vert.spv")], "vertex", "vs_main"
	case strings.has_suffix(file, ".frag.spv"):
		name, stage, entry = file[:len(file) - len(".frag.spv")], "fragment", "fs_main"
	case strings.has_suffix(file, ".spv"):
		name = file[:len(file) - len(".spv")]
	}
	raster := stage != "compute"
	defines: []string
	source := ""
	for r in RULES {
		if r.name == name {
			source, defines = r.source, r.defines
			break
		}
	}
	if source == "" {
		candidates := make([dynamic]string, context.temp_allocator)
		switch {
		case strings.has_prefix(name, "terrain_"):
			append(&candidates, fmt.tprintf("terrain/%s.slang", name[len("terrain_"):]))
		case strings.has_prefix(name, "wood_"):
			append(&candidates, fmt.tprintf("wood/%s.slang", name[len("wood_"):]))
		}
		if raster do append(&candidates, fmt.tprintf("raster/%s.slang", name))
		append(&candidates, fmt.tprintf("%s.slang", name), fmt.tprintf("forest/%s.slang", name))
		for c in candidates {
			if os.exists(fmt.tprintf("%s%s", SOURCE_DIR, c)) {
				source = c
				break
			}
		}
		if source == "" do fmt.panicf("shader %s: no source for it under %s", file, SOURCE_DIR)
	}
	source = fmt.tprintf("%s%s", SOURCE_DIR, source)
	dir, short := eng.cache_path("world/shaders"), strings.trim_suffix(file, ".spv")
	args := make([dynamic]string, context.temp_allocator)
	append(
		&args,
		"-target",
		"spirv",
		"-profile",
		"spirv_1_5",
		"-warnings-disable",
		"41012,39001,41024",
		"-entry",
		entry,
		"-stage",
		stage,
	)
	for d in defines do append(&args, fmt.tprintf("-D%s", d))
	if include != "" do append(&args, "-I", include)
	// lib/scene.slang's shapes.slang: the stand-in, unless the scene has shapes of looks and the
	// shader reads them (its SPIR-V with the stand-in read shapes.slang; or that isn't there yet)
	n := len(args)
	append(&args, "-I", SHAPES_STAND_IN)
	job = eng.slang_shader(dir, short, source, args[:])
	folder := shapes
	if folder == "" && shapes_folder != "" && reads_shapes(job) do folder = shapes_folder
	if folder != "" {
		args[n + 1] = folder
		job = eng.slang_shader(dir, short, source, args[:])
	}
	return
}

// The folder Slang finds lib/scene.slang's shapes.slang in when the scene has no shapes of looks:
// a stand-in that defines none
SHAPES_STAND_IN :: "src/engine/world/shaders/shapes"

// The folder of the scene's shapes.slang (set_shapes_folder; "": the stand-in's)
@(private)
shapes_folder := ""

// The shaders asked for from now on read the shapes of looks from shapes.slang in `dir` (a
// generated_folder; "" for none: the stand-in). Kept, not copied: the caller keeps it alive.
set_shapes_folder :: proc(dir: string) {
	shapes_folder = dir
}

// Whether the shader (with the stand-in) read shapes.slang when it was compiled: true too if it
// hasn't been, so a shader that includes lib/scene.slang always gets the scene's shapes
@(private)
reads_shapes :: proc(s: eng.SlangShader) -> bool {
	paths, compiled := eng.slang_files(s)
	if !compiled do return true
	for path in paths {
		dir := filepath.dir(path)
		if filepath.base(path) == "shapes.slang" && filepath.base(dir) == "shapes" do return true
	}
	return false
}

// A compute program of a world shader, named as it (`include`: as spirv's)
compute_create :: proc(
	name: string,
	bindings: []eng.Binding,
	push_size: u32 = 0,
	include := "",
) -> eng.GpuProgram {
	code := spirv(fmt.tprintf("%s.spv", name), include)
	return eng.compute_create(name, code, bindings, push_size)
}

// A raster program of a world shader's two stages
raster_create :: proc(
	name: string,
	bindings: []eng.Binding,
	push_size: u32,
	color_format, depth_format: vk.Format,
	mix := eng.RasterMix.Last,
) -> eng.GpuProgram {
	return eng.raster_create(
		name,
		spirv(fmt.tprintf("%s.vert.spv", name)),
		spirv(fmt.tprintf("%s.frag.spv", name)),
		bindings,
		push_size,
		color_format,
		depth_format,
		mix,
	)
}

// The SPIR-V of a world shader (compiled first if it is stale), its includes looked for in
// `include` too (a generated_folder: its own SPIR-V); panics if it doesn't compile
spirv :: proc(file: string, include := "", allocator := context.temp_allocator) -> []byte {
	return eng.slang_spirv(shader(file, include), allocator)
}

// Compiles every stale shader at once, on several cores (eng.precompile_slang)
precompile :: proc() {
	files := all_files()
	jobs := make([]eng.SlangShader, len(files), context.temp_allocator)
	for f, i in files do jobs[i] = shader(f)
	eng.precompile_slang(jobs)
}

// A folder of the cache with one generated file in it, for a shader that includes it
// (eng.generated_folder)
generated_folder :: proc(name, text: string, allocator := context.temp_allocator) -> string {
	return eng.generated_folder(eng.cache_path("world/generated"), name, text, allocator)
}

// The sources that include a file a program generates (generated_folder), which all_files
// leaves out: check compiles them with one
@(private)
GENERATED_SOURCES := [?]string{"scene_faces_look.slang"}

// Compiles one world shader afresh with a generated folder (`include`, and `shapes` for its
// shapes.slang; "": none), keeping nothing: Slang's log if it doesn't compile ("" if it does;
// temporary allocator)
check :: proc(file, include: string, shapes := "") -> string {
	jobs := []eng.SlangShader{shader(file, include, shapes)}
	eng.compile_slang_shaders(jobs, false)
	return failure(jobs[0])
}

// Compiles every world shader there is (all_files) afresh, keeping nothing: how many there are,
// and the names, sources and logs of those that don't compile (temporary allocator; "" if all do)
check_all :: proc() -> (count: int, failures: string) {
	files := all_files()
	jobs := make([]eng.SlangShader, len(files), context.temp_allocator)
	for f, i in files do jobs[i] = shader(f)
	eng.compile_slang_shaders(jobs, false)
	b := strings.builder_make(context.temp_allocator)
	for j in jobs do strings.write_string(&b, failure(j))
	return len(jobs), strings.to_string(b)
}

@(private)
failure :: proc(s: eng.SlangShader) -> string {
	return "" if s.ok else fmt.tprintf("%s (%s):\n%s\n", s.name, s.source, s.log)
}

// Every world shader there is a source for: each compute source as <name>.spv and each raster
// one as both stages, under the names RULES and the folders give them. A source that a
// rule compiles with a value (PARTS=2) is listed only through its rules: it needs one.
all_files :: proc() -> []string {
	files := make([dynamic]string, context.temp_allocator)
	list :: proc(files: ^[dynamic]string, dir, prefix: string, raster: bool) {
		entries, err := os.read_all_directory_by_path(
			fmt.tprintf("%s%s", SOURCE_DIR, dir),
			context.temp_allocator,
		)
		if err != nil do return
		for e in entries {
			if e.type == .Directory || filepath.ext(e.name) != ".slang" do continue
			source := fmt.tprintf("%s%s", dir == "" ? "" : fmt.tprintf("%s/", dir), e.name)
			if needs_value(source) || slice.contains(GENERATED_SOURCES[:], source) do continue
			name := fmt.tprintf("%s%s", prefix, strings.trim_suffix(e.name, ".slang"))
			kind := source_kind(e.fullpath)
			if kind == .Raster || (raster && kind != .Library) {
				append(files, fmt.tprintf("%s.vert.spv", name), fmt.tprintf("%s.frag.spv", name))
			} else if kind == .Compute {
				append(files, fmt.tprintf("%s.spv", name))
			}
		}
	}
	list(&files, "", "", false)
	list(&files, "raster", "", true)
	list(&files, "forest", "", false)
	list(&files, "terrain", "terrain_", false)
	list(&files, "wood", "wood_", false)
	for r in RULES {
		if source_kind(fmt.tprintf("%s%s", SOURCE_DIR, r.source)) == .Raster {
			append(&files, fmt.tprintf("%s.vert.spv", r.name), fmt.tprintf("%s.frag.spv", r.name))
		} else {
			append(&files, fmt.tprintf("%s.spv", r.name))
		}
	}
	return files[:]
}

// Whether a rule compiles `source` (under SOURCE_DIR) with a define that has a value
@(private)
needs_value :: proc(source: string) -> bool {
	for r in RULES {
		if r.source != source do continue
		for d in r.defines do if strings.contains(d, "=") do return true
	}
	return false
}

@(private)
Source_Kind :: enum {
	Library, // included by others
	Compute, // [numthreads] main
	Raster, // vs_main and fs_main
}

// What a source is for: by its own entry or, for a variant that only defines something and
// includes another source (scene_shade_land), by that one's
@(private)
source_kind :: proc(path: string) -> Source_Kind {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return .Library
	text := string(data)
	switch {
	case strings.contains(text, "vs_main"):
		return .Raster
	case strings.contains(text, "numthreads"):
		return .Compute
	}
	for line in strings.split_lines_iterator(&text) {
		if !strings.has_prefix(line, "#include \"") do continue
		name, _, _ := strings.partition(line[len("#include \""):], "\"")
		kind := source_kind(fmt.tprintf("%s/%s", filepath.dir(path), name))
		if kind != .Library do return kind
	}
	return .Library
}
