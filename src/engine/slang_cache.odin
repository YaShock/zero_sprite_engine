package engine

// Slang shaders compiled the first time a program asks for them (slang_compile, in this process)
// and kept in a folder of the cache, under a hash of the source's path, the arguments and Slang's
// version, until the source or a file it includes is newer (the files Slang read are listed
// beside the SPIR-V, "<spv>.files"). precompile_slang compiles every stale one of a list at once
// on several cores, before the first frame.
//
// Which shaders there are, and how each is compiled, is the program's: the 3D world's are in
// src/engine/world/shaders/shaders.odin.

import "core:fmt"
import "core:hash/xxhash"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

// A shader to compile. Its strings aren't copied; those slang_shader makes are in temporary
// memory.
SlangShader :: struct {
	name:   string, // for messages
	source: string, // the file's path
	args:   []string, // slangc's, after the source
	out:    string, // the SPIR-V in the cache
	files:  string, // beside it: the files Slang read, one a line
	log:    string, // Slang's messages when it failed
	ok:     bool, // compiled
}

// At most this many threads compile at once: each holds a Slang session of about 230 MB, and
// more than 8 save little (the 3D world's 178 shaders on 20 cores: 17.8 s on one thread, 3.9 s
// on 8 with 2.1 GB, 3.6 s on 20 with 4.7 GB)
@(private = "file")
SLANG_THREADS :: 8

// A shader whose SPIR-V is kept in `dir` (cache_path)
slang_shader :: proc(dir, name, source: string, args: []string) -> SlangShader {
	parts := []string{source, strings.join(args, " ", context.temp_allocator), slang_version()}
	key := xxhash.XXH3_64(transmute([]byte)strings.join(parts, "|", context.temp_allocator))
	out := fmt.tprintf("%s/%s-%016x.spv", dir, name, key)
	return {
		name = name,
		source = source,
		args = args,
		out = out,
		files = fmt.tprintf("%s.files", out),
	}
}

// The files Slang read when it last compiled the shader (temporary memory); false if it hasn't
slang_files :: proc(s: SlangShader) -> (paths: []string, compiled: bool) {
	text, err := os.read_entire_file(s.files, context.temp_allocator)
	if err != nil {
		return nil, false
	}
	return strings.split_lines(string(text), context.temp_allocator), true
}

// Whether the shader's SPIR-V is missing or older than its source or anything it includes
slang_stale :: proc(s: SlangShader) -> bool {
	made, err := os.modification_time_by_path(s.out)
	if err != nil {
		return true
	}
	paths := slang_files(s) or_else nil
	if paths == nil {
		return true
	}
	for path in paths {
		if path == "" {
			continue
		}
		changed, file_err := os.modification_time_by_path(path)
		if file_err != nil || time.diff(made, changed) > 0 {
			return true
		}
	}
	return false
}

// Compiles the shader with the thread's Slang session; `keep` writes the SPIR-V and the list of
// the files read into the cache
@(private = "file")
compile_slang_shader :: proc(s: ^SlangShader, session: ^SlangSession, keep: bool) {
	out := slang_compile(session, s.source, s.args, context.temp_allocator)
	if !out.ok {
		s.log = strings.clone(out.log)
		return
	}
	if keep {
		files := strings.join(out.files, "\n", context.temp_allocator)
		if os.write_entire_file(s.files, transmute([]byte)files) != nil ||
		   !write_whole_file(s.out, out.spirv) {
			s.log = fmt.aprintf("cannot write %s", s.out)
			return
		}
	}
	s.ok = true
}

// Compiles the shaders on up to SLANG_THREADS cores, each thread with its own Slang session (they
// aren't thread-safe), and sets their `ok` and `log`; `keep` puts them in the cache. Returns how
// many failed.
compile_slang_shaders :: proc(shaders: []SlangShader, keep: bool) -> (failed: int) {
	if len(shaders) == 0 {
		return
	}
	Shared :: struct {
		shaders: []SlangShader,
		next:    int,
		keep:    bool,
	}
	shared := Shared{shaders, 0, keep}
	worker :: proc(shared: ^Shared) {
		session := slang_open()
		defer slang_close(&session)
		for {
			i := sync.atomic_add(&shared.next, 1)
			if i >= len(shared.shaders) {
				return
			}
			compile_slang_shader(&shared.shaders[i], &session, shared.keep)
			free_all(context.temp_allocator)
		}
	}
	threads := make([dynamic]^thread.Thread, context.temp_allocator)
	for _ in 0 ..< max(1, min(os.get_processor_core_count(), SLANG_THREADS, len(shaders))) {
		append(&threads, thread.create_and_start_with_poly_data(&shared, worker))
	}
	for t in threads {
		thread.join(t)
		thread.destroy(t)
	}
	for s in shaders {
		if !s.ok {
			failed += 1
		}
	}
	return
}

// Compiles every stale shader of `shaders` at once, on several cores (the first start, or after
// the sources changed); false if any doesn't compile. A failure is kept beside where the SPIR-V
// would be (<out>.fail, its log; ZSE_SHADER_LOG=on prints them), and slang_spirv gives the log
// to a program that asks for the shader.
precompile_slang :: proc(shaders: []SlangShader) -> bool {
	stale := make([dynamic]SlangShader, context.temp_allocator)
	for s in shaders {
		if !slang_stale(s) {
			continue
		}
		// One that failed before (and nobody asked for since): not again until its source changes
		if failed, err := os.modification_time_by_path(fmt.tprintf("%s.fail", s.out)); err == nil {
			if changed, source_err := os.modification_time_by_path(s.source);
			   source_err == nil && time.diff(changed, failed) > 0 {
				continue
			}
		}
		append(&stale, s)
	}
	if len(stale) == 0 {
		return true
	}
	start := time.now()
	failed := compile_slang_shaders(stale[:], true)
	for s in stale {
		if s.ok {
			continue
		}
		_ = os.write_entire_file(fmt.tprintf("%s.fail", s.out), transmute([]byte)s.log)
		if shader_log() {
			fmt.eprintfln("shader %s (%s) doesn't compile:\n%s", s.name, s.source, s.log)
		}
	}
	fmt.printfln(
		"shaders: %d compiled in %.1f s",
		len(stale) - failed,
		time.duration_seconds(time.since(start)),
	)
	return failed == 0
}

// The shader's SPIR-V, compiled first if it is stale; panics if it doesn't compile
slang_spirv :: proc(s: SlangShader, allocator := context.temp_allocator) -> []byte {
	s := s
	if slang_stale(s) {
		start := time.now()
		session := slang_open()
		compile_slang_shader(&s, &session, true)
		slang_close(&session)
		if !s.ok {
			fmt.panicf("shader %s (%s) doesn't compile:\n%s", s.name, s.source, s.log)
		}
		if shader_log() {
			ms := time.duration_milliseconds(time.since(start))
			fmt.printfln("shader %s compiled in %.0f ms", s.name, ms)
		}
	}
	code, err := os.read_entire_file(s.out, allocator)
	if err != nil {
		fmt.panicf("cannot read %s: %v", s.out, err)
	}
	return code
}

// ZSE_SHADER_LOG=on: how long shaders take to compile, and why they don't
@(private = "file")
shader_log :: proc() -> bool {
	return env("ZSE_SHADER_LOG") == "on"
}
