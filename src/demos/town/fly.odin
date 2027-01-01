// 2026-12-25: a flight along a path from a file (TOWN_FLY), the same every time: to look at a scene and to time it
// (first for the maze against ZSE's, ../courtyard/maze/flyby.txt). A row a moment: seconds, the eye, the way it looks.
package main

import "core:fmt"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"

Flight :: struct {
	rows: [dynamic][7]f32,
	log:  strings.Builder, // TOWN_FLY_LOG: each frame's second and milliseconds
}

flight_load :: proc(f: ^Flight, path: string) -> bool {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return false
	defer delete(data)
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		if line == "" || line[0] == '#' do continue
		row: [7]f32
		parts := strings.fields(line, context.temp_allocator)
		if len(parts) != 7 do return false
		for p, i in parts do row[i] = strconv.parse_f32(p) or_return
		append(&f.rows, row)
	}
	return len(f.rows) > 1
}

// Where it is at second t (round again after its last row)
flight_at :: proc(f: ^Flight, t: f32) -> (eye, forward: [3]f32) {
	last := f.rows[len(f.rows) - 1][0]
	t := t - last * f32(int(t / last))
	i := 1
	for i < len(f.rows) - 1 && f.rows[i][0] < t do i += 1
	a, b := f.rows[i - 1], f.rows[i]
	r := a + (b - a) * clamp((t - a[0]) / max(b[0] - a[0], 1e-6), 0, 1)
	return {r[1], r[2], r[3]}, linalg.normalize([3]f32{r[4], r[5], r[6]})
}

flight_end :: proc(f: ^Flight, log: string) {
	if log != "" do if err := os.write_entire_file(log, f.log.buf[:]); err != nil do fmt.eprintln("cannot write", log)
	strings.builder_destroy(&f.log)
	delete(f.rows)
}
