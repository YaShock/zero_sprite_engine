// What the program takes of the computer besides the card's memory (Card_Memory, resources.odin): its RAM and its place on the disk
// (2026-12-27, the user: "you never know"; every timing report prints them). Asked only when a report is made: it costs a frame nothing.
package gpu

import "core:fmt"
import "core:os"

Usage :: struct {
	ram, ram_most:       int, // bytes in the computer's memory: now, and the most since the start (0: not known on this system)
	read, written:       int, // bytes from and to files since the start
	program, data, made: int, // bytes on the disk: the program and its shaders; what comes with it; what it made itself and can make again (the sky's tables, the store)
}

usage :: proc() -> (u: Usage) {
	usage_system(&u)
	if len(os.args) > 0 do if info, err := os.stat(os.args[0], context.temp_allocator); err == nil do u.program = int(info.size)
	u.program += disk_size(cache_path("shaders"))
	u.made = disk_size(cache_path("sky")) + disk_size(store_dir())
	u.data = disk_size("src/world/data") + disk_size("scenes")
	return
}

@(private)
usage_text :: proc() -> string {
	u := usage()
	mb :: proc(n: int) -> f64 {return f64(n) / 1e6}
	return fmt.tprintf(
		"RAM: %.0f MB, at most %.0f since the start\ndisk: %.0f MB (program and shaders %.1f, data %.1f, made by itself and kept %.1f); read %.1f MB, written %.1f since the start\n",
		mb(u.ram),
		mb(u.ram_most),
		mb(u.program + u.data + u.made),
		mb(u.program),
		mb(u.data),
		mb(u.made),
		mb(u.read),
		mb(u.written),
	)
}

// All files in a folder and below it (0: there is none)
disk_size :: proc(dir: string) -> (size: int) {
	files, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	for f in files {
		if f.type == .Directory do size += disk_size(f.fullpath)
		else do size += int(f.size)
	}
	return
}
