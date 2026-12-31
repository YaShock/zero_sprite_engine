package gpu

import "core:os"
import "core:strconv"
import "core:strings"

@(private)
usage_system :: proc(u: ^Usage) {
	number :: proc(path, name: string) -> int { 	// of "name:  1234 kB"
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil do return 0
		text := string(data)
		for line in strings.split_lines_iterator(&text) do if strings.has_prefix(line, name) {
			f := strings.fields(line[len(name):], context.temp_allocator)
			if len(f) > 0 do return strconv.parse_int(f[0]) or_else 0
		}
		return 0
	}
	u.ram, u.ram_most =
		number("/proc/self/status", "VmRSS:") * 1024, number("/proc/self/status", "VmHWM:") * 1024
	u.read, u.written = number("/proc/self/io", "rchar:"), number("/proc/self/io", "wchar:")
}
