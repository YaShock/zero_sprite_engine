package engine

// Slang to SPIR-V in the engine's process, for the 3D world's shaders (src/engine/world/shaders, compiled
// and cached by src/engine/world/gpu/shaders.odin): libslang's C API, given the arguments slangc takes, so
// a shader compiles exactly as `slangc <source> <args>` would, without a process per shader.
//
// A session (Slang's global session, with its core module and GLSL's: about 230 MB) is not
// thread-safe: each thread that compiles opens its own and closes it when done.

import "core:c"
import "core:fmt"
import "core:strings"

when ODIN_OS == .Windows {
	// From Slang's release (lib/slang.lib, with bin/slang.dll and its slang-*.dll next to the game)
	foreign import slang_lib "system:slang.lib"
} else {
	foreign import slang_lib "system:slang"
}

when ODIN_OS == .Linux {
	foreign import libc "system:c"
	@(private, default_calling_convention = "c")
	foreign libc {
		malloc_trim :: proc(pad: c.size_t) -> c.int ---
	}
}

@(private)
SlangSessionHandle :: distinct rawptr
@(private)
SlangRequest :: distinct rawptr

// Slang's SlangGlobalSessionDesc
@(private)
SlangGlobalSessionDesc :: struct {
	structure_size:       u32,
	api_version:          u32,
	min_language_version: u32,
	enable_glsl:          bool, // for `import glsl` (the world's GLSL-style sources)
	reserved:             [16]u32,
}

// ISlangBlob, a COM object: its vtable's IUnknown, then the buffer
@(private)
SlangBlob :: struct {
	vtable: ^struct {
		query_interface: rawptr,
		add_ref:         proc "c" (blob: ^SlangBlob) -> u32,
		release:         proc "c" (blob: ^SlangBlob) -> u32,
		buffer:          proc "c" (blob: ^SlangBlob) -> rawptr,
		size:            proc "c" (blob: ^SlangBlob) -> c.size_t,
	},
}

@(private, default_calling_convention = "c")
foreign slang_lib {
	slang_createGlobalSession2 :: proc(desc: ^SlangGlobalSessionDesc, session: ^SlangSessionHandle) -> i32 ---
	spDestroySession :: proc(session: SlangSessionHandle) ---
	spGetBuildTagString :: proc() -> cstring ---
	spCreateCompileRequest :: proc(session: SlangSessionHandle) -> SlangRequest ---
	spDestroyCompileRequest :: proc(request: SlangRequest) ---
	spProcessCommandLineArguments :: proc(request: SlangRequest, args: [^]cstring, count: c.int) -> i32 ---
	spCompile :: proc(request: SlangRequest) -> i32 ---
	spGetDiagnosticOutput :: proc(request: SlangRequest) -> cstring ---
	spGetDependencyFileCount :: proc(request: SlangRequest) -> c.int ---
	spGetDependencyFilePath :: proc(request: SlangRequest, index: c.int) -> cstring ---
	spGetTargetCodeBlob :: proc(request: SlangRequest, target: c.int, blob: ^^SlangBlob) -> i32 ---
}

// A thread's Slang compiler
SlangSession :: struct {
	handle: SlangSessionHandle,
}

// What a compile gives: the SPIR-V of the entry point, the files it read (the source and what it
// includes or imports from disk) and Slang's diagnostics (warnings too), all in `allocator`
SlangOutput :: struct {
	spirv: []byte,
	files: []string,
	log:   string,
	ok:    bool,
}

// Slang's version ("2026.21"), for keys of compiled code
slang_version :: proc() -> string {
	return string(spGetBuildTagString())
}

slang_open :: proc() -> (s: SlangSession) {
	desc := SlangGlobalSessionDesc {
		structure_size       = size_of(SlangGlobalSessionDesc),
		min_language_version = 2025,
		enable_glsl          = true,
	}
	if slang_createGlobalSession2(&desc, &s.handle) < 0 do s.handle = nil
	return
}

// Closes the session and gives the memory it held back to the system: glibc keeps what Slang
// frees in its arenas (8 sessions: 1.66 GB resident, 1.33 GB after closing them, 46 MB trimmed)
slang_close :: proc(s: ^SlangSession) {
	if s.handle != nil do spDestroySession(s.handle)
	s.handle = nil
	when ODIN_OS == .Linux do malloc_trim(0)
}

// Compiles `source` (a file) with slangc's arguments `args` (target, profile, entry, stage,
// defines, ...; not -o or -depfile: the output stays in memory)
slang_compile :: proc(
	s: ^SlangSession,
	source: string,
	args: []string,
	allocator := context.allocator,
) -> (
	out: SlangOutput,
) {
	if s.handle == nil {
		out.log = strings.clone("Slang didn't open a session", allocator)
		return
	}
	request := spCreateCompileRequest(s.handle)
	defer spDestroyCompileRequest(request)
	argv := make([]cstring, len(args) + 1, context.temp_allocator)
	argv[0] = strings.clone_to_cstring(source, context.temp_allocator)
	for a, i in args do argv[i + 1] = strings.clone_to_cstring(a, context.temp_allocator)
	if spProcessCommandLineArguments(request, raw_data(argv), c.int(len(argv))) < 0 {
		out.log = fmt.aprintf(
			"Slang refused the arguments %v:\n%s",
			args,
			spGetDiagnosticOutput(request),
			allocator = allocator,
		)
		return
	}
	failed := spCompile(request) < 0
	out.log = strings.clone(string(spGetDiagnosticOutput(request)), allocator)
	if failed do return
	// the target's code: the one entry point the arguments name (spGetEntryPointCodeBlob crashes
	// on a request set up from arguments)
	blob: ^SlangBlob
	if spGetTargetCodeBlob(request, 0, &blob) < 0 do blob = nil
	if blob == nil {
		out.log = fmt.aprintf("%sSlang wrote no code", out.log, allocator = allocator)
		return
	}
	defer blob.vtable.release(blob)
	size := int(blob.vtable.size(blob))
	out.spirv = make([]byte, size, allocator)
	copy(out.spirv, ([^]byte)(blob.vtable.buffer(blob))[:size])
	files := make([]string, int(spGetDependencyFileCount(request)), allocator)
	for &f, i in files do f = strings.clone(string(spGetDependencyFilePath(request, c.int(i))), allocator)
	out.files = files
	out.ok = true
	return
}
