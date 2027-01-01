// What the program takes of the disk, for the profiler's report: a row "disk" beside the memory and the files read that the engine
// reports (2026-12-27, the user: "you never know"). Asked only when a report is made: it costs a frame nothing.
package world

import eng ".."
import "core:os"
import "store"

@(private)
disk_row :: proc() {
	program := disk_size(eng.cache_path("world/shaders"))
	if len(os.args) > 0 do if info, err := os.stat(os.args[0], context.temp_allocator); err == nil do program += int(info.size)
	mb :: proc(bytes: int) -> f64 {return f64(bytes) / (1024 * 1024)}
	eng.profile_report_row(
		"disk",
		{"program_mb", mb(program)}, // with its shaders
		{"assets_mb", mb(disk_size("assets"))}, // what comes with it
		{"made_mb", mb(disk_size(eng.cache_path("world/sky")) + disk_size(store.dir()))}, // what it made itself and can make again (the sky's tables, the store)
	)
}

// All files in a folder and below it (0: there is none)
@(private)
disk_size :: proc(dir: string) -> (size: int) {
	files, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil do return
	for f in files {
		if f.type == .Directory do size += disk_size(f.fullpath)
		else do size += int(f.size)
	}
	return
}
