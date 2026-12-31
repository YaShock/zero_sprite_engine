// On-screen text (E1, 2026-12-12): a grid of characters a program fills each frame (text_line),
// drawn over the frame before the blit by shaders/text.slang in NME's own 5x7 pixel font
// (upper and lower case; a character is 6 x 12 dots, each dot `scale` pixels). For
// stats and short help lines, not for a game's UI.
package gpu

Text :: struct {
	pass:       Compute,
	chars:      Buffer,
	grid:       []u32,
	cols, rows: int,
	scale:      int,
	used:       bool, // a line was written this frame
}

text_create :: proc(g: ^Gpu, frame: ^Image, cols := 120, rows := 12, scale := 2) -> (t: Text) {
	t.cols, t.rows, t.scale = cols, rows, scale
	t.grid = make([]u32, cols * rows)
	t.chars = buffer_create(g, cols * rows * 4, {.STORAGE_BUFFER, .TRANSFER_DST})
	t.pass = compute_create(g, "text", []Binding{frame, &t.chars}, 32)
	return
}

text_destroy :: proc(g: ^Gpu, t: ^Text) {
	compute_destroy(g, &t.pass)
	buffer_destroy(g, &t.chars)
	delete(t.grid)
}

// Writes s into row (from the top), replacing what the row held.
text_line :: proc(t: ^Text, row: int, s: string) {
	if row < 0 || row >= t.rows do return
	line := t.grid[row * t.cols:][:t.cols]
	for &c in line do c = 0
	i := 0
	for r in s {
		if i >= t.cols do break
		line[i] = u32(r) if r >= 32 && r < 127 else u32('?')
		i += 1
	}
	t.used = true
}

// Draws the grid at origin (the frame's pixels; default the top-left corner) and clears it for the next frame. Call after the
// passes that draw the picture, before frame_end.
text_draw :: proc(g: ^Gpu, t: ^Text, origin := [2]i32{8, 8}) {
	if !t.used do return
	writes_begin(g)
	buffer_write(g, &t.chars, 0, ([^]byte)(raw_data(t.grid))[:len(t.grid) * 4])
	writes_end(g)
	push := [8]i32{i32(t.cols), i32(t.rows), i32(t.scale), 0, origin.x, origin.y, 0, 0}
	compute_run(g, &t.pass, u32((t.cols * 6 + 1) * t.scale), u32(t.rows * 12 * t.scale), &push)
	for &c in t.grid do c = 0
	t.used = false
}
