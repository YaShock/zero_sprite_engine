package engine

// GLSL to SPIR-V for the Vulkan backend, with shaderc (the Vulkan SDK's glslang behind a C
// API), at runtime: looks are generated while the game runs. Compiled modules are kept on
// disk (under the user's cache directory, see cache_base_dir), keyed by their source, so
// a look compiled once costs only the driver's pipeline compile next time.

import "core:c"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:strings"

when ODIN_OS == .Windows {
	// From the Vulkan SDK (Lib/shaderc_shared.lib, with Bin/shaderc_shared.dll next to the game)
	foreign import shaderc_lib "system:shaderc_shared.lib"
} else {
	foreign import shaderc_lib "system:shaderc_shared"
}

@(private)
ShadercCompiler :: distinct rawptr
@(private)
ShadercOptions :: distinct rawptr
@(private)
ShadercResult :: distinct rawptr

@(private)
ShadercKind :: enum c.int {
	Vertex   = 0,
	Fragment = 1,
	Compute  = 2,
}

@(private)
SHADERC_TARGET_ENV_VULKAN :: 0
@(private)
SHADERC_ENV_VULKAN_1_3 :: (1 << 22) | (3 << 12)
@(private)
SHADERC_OPTIMIZE_ZERO :: 0
@(private)
SHADERC_OPTIMIZE_PERFORMANCE :: 2

@(private, default_calling_convention = "c")
foreign shaderc_lib {
	shaderc_compiler_initialize :: proc() -> ShadercCompiler ---
	shaderc_compiler_release :: proc(compiler: ShadercCompiler) ---
	shaderc_compile_options_initialize :: proc() -> ShadercOptions ---
	shaderc_compile_options_release :: proc(options: ShadercOptions) ---
	shaderc_compile_options_set_optimization_level :: proc(options: ShadercOptions, level: c.int) ---
	shaderc_compile_options_set_target_env :: proc(options: ShadercOptions, target: c.int, version: u32) ---
	shaderc_compile_into_spv :: proc(compiler: ShadercCompiler, source: [^]u8, size: c.size_t, kind: ShadercKind, input_file_name: cstring, entry_point_name: cstring, options: ShadercOptions) -> ShadercResult ---
	shaderc_result_release :: proc(result: ShadercResult) ---
	shaderc_result_get_length :: proc(result: ShadercResult) -> c.size_t ---
	shaderc_result_get_compilation_status :: proc(result: ShadercResult) -> c.int ---
	shaderc_result_get_bytes :: proc(result: ShadercResult) -> [^]u8 ---
	shaderc_result_get_error_message :: proc(result: ShadercResult) -> cstring ---
}

@(private)
Shaderc :: struct {
	compiler: ShadercCompiler,
	options:  ShadercOptions,
	dir:      string, // the SPIR-V cache; "" = off
}

@(private)
shaderc: Shaderc

@(private)
init_shaderc :: proc() {
	shaderc.compiler = shaderc_compiler_initialize()
	shaderc.options = shaderc_compile_options_initialize()
	shaderc_compile_options_set_target_env(
		shaderc.options,
		SHADERC_TARGET_ENV_VULKAN,
		SHADERC_ENV_VULKAN_1_3,
	)
	// The drivers optimize anyway; spirv-opt would only make the first compile slower.
	shaderc_compile_options_set_optimization_level(shaderc.options, SHADERC_OPTIMIZE_ZERO)
	if os.get_env("ZSE_SHADER_CACHE", context.temp_allocator) == "off" {
		return
	}
	dir := fmt.aprintf("%s/zero_sprite_engine/spirv", cache_base_dir())
	if os.make_directory_all(dir) != nil && !os.exists(dir) {
		delete(dir)
		return
	}
	shaderc.dir = dir
}

@(private)
close_shaderc :: proc() {
	shaderc_compile_options_release(shaderc.options)
	shaderc_compiler_release(shaderc.compiler)
	delete(shaderc.dir)
	shaderc = {}
}

// SPIR-V of a GLSL 450 shader, in temporary memory; or the compiler's errors
@(private)
compile_spirv :: proc(source: string, kind: ShadercKind) -> (spirv: []u32, err: string, ok: bool) {
	path: string
	if shaderc.dir != "" {
		key := transmute([]u8)source
		a, b := hash.fnv64a(key), hash.fnv64a(key, 0x84222325cbf29ce4)
		path = fmt.tprintf("%s/%016x%016x-%d.spv", shaderc.dir, a, b, int(kind))
		if data, read_err := os.read_entire_file(path, context.temp_allocator);
		   read_err == nil && len(data) >= 20 && len(data) % 4 == 0 {
			return ([^]u32)(raw_data(data))[:len(data) / 4], "", true
		}
	}
	names := [ShadercKind]cstring {
		.Vertex   = "look.vert",
		.Fragment = "look.frag",
		.Compute  = "engine.comp",
	}
	result := shaderc_compile_into_spv(
		shaderc.compiler,
		raw_data(source),
		len(source),
		kind,
		names[kind],
		"main",
		shaderc.options,
	)
	defer shaderc_result_release(result)
	if shaderc_result_get_compilation_status(result) != 0 {
		return nil,
			strings.clone(
				string(shaderc_result_get_error_message(result)),
				context.temp_allocator,
			),
			false
	}
	n := int(shaderc_result_get_length(result))
	bytes := make([]u8, n, context.temp_allocator)
	copy(bytes, shaderc_result_get_bytes(result)[:n])
	if path != "" {
		_ = os.write_entire_file(path, bytes)
	}
	return ([^]u32)(raw_data(bytes))[:n / 4], "", true
}
