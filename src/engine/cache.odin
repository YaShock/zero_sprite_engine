package engine

// The user's cache: what the engine and its programs make and can make again, kept between runs

import "core:fmt"
import "core:hash/xxhash"
import "core:os"

// A variable of the environment, "" if it isn't set (temporary memory)
env :: proc(name: string) -> string {
	return os.get_env(name, context.temp_allocator)
}

// The folder `sub` of the engine's cache, made if it isn't there: $XDG_CACHE_HOME (or ~/.cache;
// %LOCALAPPDATA% on Windows) /zero_sprite_engine/<sub>
cache_path :: proc(sub: string, allocator := context.temp_allocator) -> string {
	base := env("LOCALAPPDATA")
	if base == "" {
		base = env("XDG_CACHE_HOME")
	}
	if base == "" {
		base = fmt.tprintf("%s/.cache", env("HOME"))
	}
	dir := fmt.aprintf("%s/zero_sprite_engine/%s", base, sub, allocator = allocator)
	os.make_directory_all(dir)
	return dir
}

// A folder in `dir` holding one generated file, `name` with `text` in it, for a shader that
// includes it: a folder for each text (by its hash), so that each gets SPIR-V of its own and
// none is compiled again when a program goes back to it. Panics if it can't be written.
generated_folder :: proc(dir, name, text: string, allocator := context.temp_allocator) -> string {
	key := xxhash.XXH3_64(transmute([]byte)text)
	folder := fmt.aprintf("%s/%016x", dir, key, allocator = allocator)
	path := fmt.tprintf("%s/%s", folder, name)
	if old, err := os.read_entire_file(path, context.temp_allocator);
	   err == nil && string(old) == text {
		return folder
	}
	os.make_directory_all(folder)
	if !write_whole_file(path, transmute([]byte)text) {
		fmt.panicf("cannot write %s", path)
	}
	return folder
}

// Writes a file under another name until it is whole, so that a program stopped meanwhile, or
// two at once, leave nothing half written
write_whole_file :: proc(path: string, data: []byte) -> bool {
	part := fmt.tprintf("%s.%d.part", path, os.get_pid())
	if os.write_entire_file(part, data) != nil || os.rename(part, path) != nil {
		os.remove(part)
		return false
	}
	return true
}
