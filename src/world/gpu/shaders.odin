// The world's shaders: Slang sources (src/world/shaders) compiled to SPIR-V by slangc (the flake's
// shader-slang; on the PATH, or ZSE_SLANGC) the first time a program asks for one, and kept in the
// cache (cache_path("shaders"), under a hash of the source and the options) until the source or
// a file it includes is newer (slangc's depfile). precompile_shaders compiles every stale one at
// once on all cores, before the first frame.
//
// A program asks for "<name>.spv" (compute) or "<name>.vert.spv" / "<name>.frag.spv" (raster: the
// entries vs_main and fs_main). The source is shaders/<name>.slang, shaders/raster/<name>.slang
// (raster), shaders/forest/<name>.slang, or for the test programs' "terrain_<n>" and "wood_<n>"
// shaders/terrain/<n>.slang and shaders/wood/<n>.slang; SHADER_RULES names the others and the
// defines they are compiled with (NME's build.bat, run_terrain.bat and run_wood.bat had them).
package gpu

import "core:fmt"
import "core:hash/xxhash"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

SHADER_SOURCE_DIR :: "src/world/shaders/"

@(private)
Shader_Rule :: struct {
	name:    string, // the program's name (without .spv, .vert.spv, .frag.spv)
	source:  string, // under SHADER_SOURCE_DIR
	defines: []string,
}

@(private)
SHADER_RULES := [?]Shader_Rule {
	// build.bat: the forest's and the meadow's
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
	// run_terrain.bat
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
	// run_wood.bat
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
	file:    string, // as asked: <name>.spv, <name>.vert.spv, <name>.frag.spv
	source:  string,
	args:    []string, // slangc's, after the source
	out:     string, // the SPIR-V in the cache
	depfile: string,
	log:     string, // slangc's output when it failed
	ok:      bool,
}

@(private)
shader_job :: proc(file: string) -> (job: Shader_Job) {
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
	job.args = args[:]
	key := xxhash.XXH3_64(
		transmute([]byte)strings.join(
			{job.source, strings.join(job.args, " ", context.temp_allocator)},
			"|",
			context.temp_allocator,
		),
	)
	dir := cache_path("shaders")
	job.out = fmt.tprintf("%s/%s-%016x.spv", dir, strings.trim_suffix(file, ".spv"), key)
	job.depfile = fmt.tprintf("%s.d", job.out)
	return
}

// Whether the job's SPIR-V is missing or older than its source or anything it includes
@(private)
shader_stale :: proc(job: ^Shader_Job) -> bool {
	made, err := os.modification_time_by_path(job.out)
	if err != nil do return true
	deps, derr := os.read_entire_file(job.depfile, context.temp_allocator)
	if derr != nil do return true
	// "out: dep dep \\\n dep ...": spaces in paths are written "\ "
	text := string(deps)
	if colon := strings.index(text, ": "); colon >= 0 do text = text[colon + 2:]
	text, _ = strings.replace_all(text, "\\\n", " ", context.temp_allocator)
	text, _ = strings.replace_all(text, "\\ ", "\x00", context.temp_allocator)
	for dep in strings.fields(text, context.temp_allocator) {
		path, _ := strings.replace_all(dep, "\x00", " ", context.temp_allocator)
		t, terr := os.modification_time_by_path(path)
		if terr != nil || time.diff(made, t) > 0 do return true
	}
	return false
}

@(private)
shader_compile :: proc(job: ^Shader_Job) {
	slangc := env("ZSE_SLANGC")
	if slangc == "" do slangc = "slangc"
	cmd := make([dynamic]string, context.temp_allocator)
	part := fmt.tprintf("%s.%d.part", job.out, os.get_pid())
	append(&cmd, slangc, job.source)
	append(&cmd, ..job.args)
	append(&cmd, "-o", part, "-depfile", job.depfile)
	state, stdout, stderr, err := os.process_exec({command = cmd[:]}, context.temp_allocator)
	if err != nil {
		job.log = fmt.aprintf(
			"cannot run %s: %v (the flake's shader-slang has it; ZSE_SLANGC names another)",
			slangc,
			err,
		)
		return
	}
	if !state.success || state.exit_code != 0 {
		job.log = fmt.aprintf("%s%s", string(stdout), string(stderr))
		os.remove(part)
		return
	}
	job.ok = os.rename(part, job.out) == nil
}

// The SPIR-V of a world shader (compiled first if it is stale); panics if it doesn't compile
shader_spirv :: proc(file: string, allocator := context.temp_allocator) -> []byte {
	job := shader_job(file)
	if shader_stale(&job) {
		start := time.now()
		shader_compile(&job)
		if !job.ok do fmt.panicf("shader %s (%s) doesn't compile:\n%s", file, job.source, job.log)
		if env("NME_SHADER_LOG") == "on" do fmt.printfln("shader %s compiled in %.0f ms", file, time.duration_milliseconds(time.since(start)))
	}
	code, err := os.read_entire_file(job.out, allocator)
	if err != nil do fmt.panicf("cannot read %s: %v", job.out, err)
	return code
}

// Compiles every stale shader of `files` at once, on all cores (the first start, or after the
// sources changed); false if any doesn't compile. A failure is kept beside where its SPIR-V would
// be (<out>.fail, its log; NME_SHADER_LOG=on prints them), as `files` may name variants that
// compile only with defines; a program that asks for one gets the log from shader_spirv.
precompile_shaders :: proc(files: []string) -> bool {
	jobs := make([dynamic]Shader_Job, context.temp_allocator)
	for f in files {
		job := shader_job(f)
		if !shader_stale(&job) do continue
		// a variant that failed here before (and nobody asked for since): not again until its
		// source changes
		if failed, err := os.modification_time_by_path(fmt.tprintf("%s.fail", job.out));
		   err == nil {
			if source, serr := os.modification_time_by_path(job.source); serr == nil && time.diff(source, failed) > 0 do continue
		}
		append(&jobs, job)
	}
	if len(jobs) == 0 do return true
	start := time.now()
	Shared :: struct {
		jobs: []Shader_Job,
		next: int,
	}
	shared := Shared{jobs[:], 0}
	worker :: proc(t: ^thread.Thread) {
		s := (^Shared)(t.data)
		for {
			i := sync.atomic_add(&s.next, 1)
			if i >= len(s.jobs) do return
			shader_compile(&s.jobs[i])
		}
	}
	threads := make([dynamic]^thread.Thread, context.temp_allocator)
	for _ in 0 ..< max(1, min(os.get_processor_core_count(), len(jobs))) {
		t := thread.create(worker)
		t.data = &shared
		thread.start(t)
		append(&threads, t)
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
	failed := 0
	for &j in jobs {
		if !j.ok {
			_ = os.write_entire_file(fmt.tprintf("%s.fail", j.out), transmute([]byte)j.log)
			failed += 1
		}
	}
	fmt.printfln(
		"shaders: %d compiled in %.1f s",
		len(jobs) - failed,
		time.duration_seconds(time.since(start)),
	)
	if failed > 0 && env("NME_SHADER_LOG") == "on" {
		for &j in jobs do if !j.ok do fmt.eprintfln("shader %s (%s) doesn't compile on its own:\n%s", j.file, j.source, j.log)
	}
	return failed == 0
}

// Every world shader there is a source for: each compute source as <name>.spv and each raster
// one as both stages, under the names SHADER_RULES and the folders give them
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
