// The world's shaders: Slang sources (src/engine/world/shaders) compiled to SPIR-V by the engine
// (eng.slang_compile: libslang in this process, given slangc's arguments) the first time a program
// asks for one, and kept in the cache (cache_path("shaders"), under a hash of the source, the
// options and Slang's version) until the source or a file it includes is newer (the files Slang
// read, listed beside it). precompile_shaders compiles every stale one at once on several cores,
// before the first frame; check_shaders compiles every one there is, for the editor's --check.
//
// A program asks for "<name>.spv" (compute) or "<name>.vert.spv" / "<name>.frag.spv" (raster: the
// entries vs_main and fs_main). The source is shaders/<name>.slang, shaders/raster/<name>.slang
// (raster), shaders/forest/<name>.slang, or for the test programs' "terrain_<n>" and "wood_<n>"
// shaders/terrain/<n>.slang and shaders/wood/<n>.slang; SHADER_RULES names the others and the
// defines they are compiled with (NME's build.bat, run_terrain.bat and run_wood.bat had them).
// A few sources (GENERATED_SOURCES) include a file the program writes (generated_folder: the
// world materials' looks), found through the folder it is in (shader_spirv's `include`). Every
// shader that includes lib/scene.slang includes shapes.slang, the shapes of looks: a stand-in
// (SHAPES_STAND_IN) that defines none, or the scene's own (set_shapes_folder), for the shaders
// that read it.
package gpu

import eng "../.."
import "core:fmt"
import "core:hash/xxhash"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import vk "vendor:vulkan"

SHADER_SOURCE_DIR :: "src/engine/world/shaders/"

@(private)
Shader_Rule :: struct {
	name:    string, // the program's name (without .spv, .vert.spv, .frag.spv)
	source:  string, // under SHADER_SOURCE_DIR
	defines: []string,
}

@(private)
SHADER_RULES := [?]Shader_Rule {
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
	// terrain's tests (NME_T)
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

// Where the engine keeps what it makes and can make again: $XDG_CACHE_HOME (or ~/.cache;
// %LOCALAPPDATA% on Windows) /zero_sprite_engine/world/<sub>, made if it isn't there
cache_path :: proc(sub: string, allocator := context.temp_allocator) -> string {
	base := env("XDG_CACHE_HOME")
	when ODIN_OS == .Windows {
		if base == "" do base = env("LOCALAPPDATA")
	}
	if base == "" do base = fmt.tprintf("%s/.cache", env("HOME"))
	dir := fmt.aprintf("%s/zero_sprite_engine/world/%s", base, sub, allocator = allocator)
	os.make_directory_all(dir)
	return dir
}

// A shader's job: what to compile and where it goes
@(private)
Shader_Job :: struct {
	file:   string, // as asked: <name>.spv, <name>.vert.spv, <name>.frag.spv
	source: string,
	args:   []string, // slangc's, after the source
	out:    string, // the SPIR-V in the cache
	files:  string, // beside it: the files Slang read, one a line
	log:    string, // Slang's diagnostics when it failed
	ok:     bool,
}

@(private)
shader_job :: proc(file: string, include := "", shapes := "") -> (job: Shader_Job) {
	job.file = file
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
	for r in SHADER_RULES {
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
			if os.exists(fmt.tprintf("%s%s", SHADER_SOURCE_DIR, c)) {
				source = c
				break
			}
		}
		if source == "" do fmt.panicf("shader %s: no source for it under %s", file, SHADER_SOURCE_DIR)
	}
	job.source = fmt.tprintf("%s%s", SHADER_SOURCE_DIR, source)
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
	job.args = args[:]
	job_paths(&job)
	folder := shapes
	if folder == "" && shapes_folder != "" && reads_shapes(&job) do folder = shapes_folder
	if folder != "" {
		args[n + 1] = folder
		job_paths(&job)
	}
	return
}

// The job's SPIR-V and list of files in the cache, named by a hash of its source, arguments and
// Slang's version
@(private)
job_paths :: proc(job: ^Shader_Job) {
	key := xxhash.XXH3_64(
		transmute([]byte)strings.join(
			{job.source, strings.join(job.args, " ", context.temp_allocator), eng.slang_version()},
			"|",
			context.temp_allocator,
		),
	)
	dir := cache_path("shaders")
	job.out = fmt.tprintf("%s/%s-%016x.spv", dir, strings.trim_suffix(job.file, ".spv"), key)
	job.files = fmt.tprintf("%s.files", job.out)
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

// Whether the job (with the stand-in) read shapes.slang when it was compiled: true too if it
// hasn't been, so a shader that includes lib/scene.slang always gets the scene's shapes
@(private)
reads_shapes :: proc(job: ^Shader_Job) -> bool {
	files, err := os.read_entire_file(job.files, context.temp_allocator)
	if err != nil do return true
	for path in strings.split_lines(string(files), context.temp_allocator) {
		dir := filepath.dir(path)
		if filepath.base(path) == "shapes.slang" && filepath.base(dir) == "shapes" do return true
	}
	return false
}

// Whether the job's SPIR-V is missing or older than its source or anything it includes
@(private)
shader_stale :: proc(job: ^Shader_Job) -> bool {
	made, err := os.modification_time_by_path(job.out)
	if err != nil do return true
	files, ferr := os.read_entire_file(job.files, context.temp_allocator)
	if ferr != nil do return true
	for path in strings.split_lines(string(files), context.temp_allocator) {
		if path == "" do continue
		t, terr := os.modification_time_by_path(path)
		if terr != nil || time.diff(made, t) > 0 do return true
	}
	return false
}

// Compiles the job with the thread's Slang session; `keep` writes the SPIR-V and the list of the
// files read into the cache
@(private)
shader_compile :: proc(job: ^Shader_Job, session: ^eng.SlangSession, keep: bool) {
	out := eng.slang_compile(session, job.source, job.args, context.temp_allocator)
	if !out.ok {
		job.log = strings.clone(out.log)
		return
	}
	if !keep {
		job.ok = true
		return
	}
	part := fmt.tprintf("%s.%d.part", job.out, os.get_pid())
	files := strings.join(out.files, "\n", context.temp_allocator)
	if os.write_entire_file(part, out.spirv) != nil ||
	   os.write_entire_file(job.files, transmute([]byte)files) != nil {
		job.log = fmt.aprintf("cannot write %s", part)
		os.remove(part)
		return
	}
	job.ok = os.rename(part, job.out) == nil
}

// A compute program of a world shader, named as it (`include`: as shader_spirv's)
compute_create :: proc(
	name: string,
	bindings: []eng.Binding,
	push_size: u32 = 0,
	include := "",
) -> eng.GpuProgram {
	spirv := shader_spirv(fmt.tprintf("%s.spv", name), include)
	return eng.compute_create(name, spirv, bindings, push_size)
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
		shader_spirv(fmt.tprintf("%s.vert.spv", name)),
		shader_spirv(fmt.tprintf("%s.frag.spv", name)),
		bindings,
		push_size,
		color_format,
		depth_format,
		mix,
	)
}

// The SPIR-V of a world shader (compiled first if it is stale), its includes looked for in
// `include` too (a generated_folder: its own SPIR-V); panics if it doesn't compile
shader_spirv :: proc(file: string, include := "", allocator := context.temp_allocator) -> []byte {
	job := shader_job(file, include)
	if shader_stale(&job) {
		start := time.now()
		session := eng.slang_open()
		shader_compile(&job, &session, true)
		eng.slang_close(&session)
		if !job.ok do fmt.panicf("shader %s (%s) doesn't compile:\n%s", file, job.source, job.log)
		if env("NME_SHADER_LOG") == "on" do fmt.printfln("shader %s compiled in %.0f ms", file, time.duration_milliseconds(time.since(start)))
	}
	code, err := os.read_entire_file(job.out, allocator)
	if err != nil do fmt.panicf("cannot read %s: %v", job.out, err)
	return code
}

// At most this many threads compile at once: each holds a Slang session of about 230 MB, and
// more than 8 save little (all 178 shaders on 20 cores: 17.8 s on one thread, 3.9 s on 8 with
// 2.1 GB, 3.6 s on 20 with 4.7 GB)
@(private)
SHADER_THREADS :: 8

// Compiles the jobs on up to SHADER_THREADS cores, each thread with its own Slang session (they
// aren't thread-safe); `keep` as in shader_compile. Returns how many failed.
@(private)
shader_compile_all :: proc(jobs: []Shader_Job, keep: bool) -> (failed: int) {
	if len(jobs) == 0 do return
	Shared :: struct {
		jobs: []Shader_Job,
		next: int,
		keep: bool,
	}
	shared := Shared{jobs, 0, keep}
	worker :: proc(t: ^thread.Thread) {
		s := (^Shared)(t.data)
		session := eng.slang_open()
		defer eng.slang_close(&session)
		for {
			i := sync.atomic_add(&s.next, 1)
			if i >= len(s.jobs) do return
			shader_compile(&s.jobs[i], &session, s.keep)
			free_all(context.temp_allocator)
		}
	}
	threads := make([dynamic]^thread.Thread, context.temp_allocator)
	for _ in 0 ..< max(1, min(os.get_processor_core_count(), SHADER_THREADS, len(jobs))) {
		t := thread.create(worker)
		t.data = &shared
		thread.start(t)
		append(&threads, t)
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
	for j in jobs do if !j.ok do failed += 1
	return
}

// Compiles every stale shader of `files` at once, on several cores (the first start, or after the
// sources changed); false if any doesn't compile. A failure is kept beside where its SPIR-V would
// be (<out>.fail, its log; NME_SHADER_LOG=on prints them), and a program that asks for the
// shader gets the log from shader_spirv.
precompile_shaders :: proc(files: []string) -> bool {
	jobs := make([dynamic]Shader_Job, context.temp_allocator)
	for f in files {
		job := shader_job(f)
		if !shader_stale(&job) do continue
		// one that failed here before (and nobody asked for since): not again until its source
		// changes
		if failed, err := os.modification_time_by_path(fmt.tprintf("%s.fail", job.out));
		   err == nil {
			if source, serr := os.modification_time_by_path(job.source); serr == nil && time.diff(source, failed) > 0 do continue
		}
		append(&jobs, job)
	}
	if len(jobs) == 0 do return true
	start := time.now()
	failed := shader_compile_all(jobs[:], true)
	for &j in jobs {
		if !j.ok do _ = os.write_entire_file(fmt.tprintf("%s.fail", j.out), transmute([]byte)j.log)
	}
	fmt.printfln(
		"shaders: %d compiled in %.1f s",
		len(jobs) - failed,
		time.duration_seconds(time.since(start)),
	)
	if failed > 0 && env("NME_SHADER_LOG") == "on" {
		for &j in jobs do if !j.ok do fmt.eprintfln("shader %s (%s) doesn't compile:\n%s", j.file, j.source, j.log)
	}
	return failed == 0
}

// A folder of the cache holding one generated file, `name` with `text` in it, for a shader that
// includes it (shader_spirv's `include`): one folder for each text (by its hash), so that each
// gets SPIR-V of its own and none is compiled again when a program goes back to it
generated_folder :: proc(name, text: string, allocator := context.temp_allocator) -> string {
	key := xxhash.XXH3_64(transmute([]byte)text)
	dir := fmt.aprintf("%s/%016x", cache_path("generated"), key, allocator = allocator)
	path := fmt.tprintf("%s/%s", dir, name)
	if old, err := os.read_entire_file(path, context.temp_allocator); err == nil && string(old) == text do return dir
	os.make_directory_all(dir)
	part := fmt.tprintf("%s.%d.part", path, os.get_pid())
	if os.write_entire_file(part, transmute([]byte)text) != nil || os.rename(part, path) != nil {
		fmt.panicf("cannot write %s", path)
	}
	return dir
}

// The sources that include a file a program generates (generated_folder), which all_shader_files
// leaves out: check_shader compiles them with one
@(private)
GENERATED_SOURCES := [?]string{"scene_faces_look.slang"}

// Compiles one world shader afresh with a generated folder (`include`, and `shapes` for its
// shapes.slang; "": none), keeping nothing: Slang's log if it doesn't compile ("" if it does;
// temporary allocator)
check_shader :: proc(file, include: string, shapes := "") -> string {
	job := shader_job(file, include, shapes)
	session := eng.slang_open()
	defer eng.slang_close(&session)
	shader_compile(&job, &session, false)
	return "" if job.ok else fmt.tprintf("%s (%s):\n%s\n", file, job.source, job.log)
}

// Compiles every world shader there is (all_shader_files) afresh, keeping nothing: how many
// there are, and the names, sources and logs of those that don't compile (in the temporary
// allocator; empty if all do)
check_shaders :: proc() -> (count: int, failures: string) {
	files := all_shader_files()
	jobs := make([]Shader_Job, len(files), context.temp_allocator)
	for f, i in files do jobs[i] = shader_job(f)
	shader_compile_all(jobs, false)
	b := strings.builder_make(context.temp_allocator)
	for j in jobs {
		if !j.ok do fmt.sbprintf(&b, "%s (%s):\n%s\n", j.file, j.source, j.log)
	}
	return len(jobs), strings.to_string(b)
}

// Every world shader there is a source for: each compute source as <name>.spv and each raster
// one as both stages, under the names SHADER_RULES and the folders give them. A source that a
// rule compiles with a value (PARTS=2) is listed only through its rules: it needs one.
all_shader_files :: proc() -> []string {
	files := make([dynamic]string, context.temp_allocator)
	list :: proc(files: ^[dynamic]string, dir, prefix: string, raster: bool) {
		entries, err := os.read_all_directory_by_path(
			fmt.tprintf("%s%s", SHADER_SOURCE_DIR, dir),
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
	for r in SHADER_RULES {
		if source_kind(fmt.tprintf("%s%s", SHADER_SOURCE_DIR, r.source)) == .Raster {
			append(&files, fmt.tprintf("%s.vert.spv", r.name), fmt.tprintf("%s.frag.spv", r.name))
		} else {
			append(&files, fmt.tprintf("%s.spv", r.name))
		}
	}
	return files[:]
}

// Whether a rule compiles `source` (under SHADER_SOURCE_DIR) with a define that has a value
@(private)
needs_value :: proc(source: string) -> bool {
	for r in SHADER_RULES {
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

@(private)
source_kind :: proc(path: string) -> Source_Kind {
	text, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return .Library
	switch {
	case strings.contains(string(text), "vs_main"):
		return .Raster
	case strings.contains(string(text), "numthreads"):
		return .Compute
	}
	return .Library
}
