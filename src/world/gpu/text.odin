// On-screen text (E1, 2026-12-12): a grid of characters a program fills each frame (text_line),
// drawn by the engine over the world's picture (TEXT_LAYER) in its font, each character
// centered in a cell of 6 x 12 dots of `scale` pixels, light on a band that darkens the
// picture to a quarter behind every line that has text (as NME's own text pass drew it in its
// 5x7 pixel font). For stats and short help lines, not for a game's UI. The world's own
// picture (NME_SHOT, films) doesn't have it; the engine's screenshot (ZSE_SHOT) does.
package gpu

import zse "../../engine"
import "core:strings"

TEXT_CELL :: [2]int{6, 12} // a character's cell, in dots
TEXT_COLOR :: zse.Color{255, 247, 224, 255}
TEXT_BAND :: zse.Color{0, 0, 0, 191} // over the picture: a quarter of it left

Text :: struct {
	grid:       []u32,
	cols, rows: int,
	scale:      int,
	used:       bool, // a line was written this frame
	bands:      []int, // the engine's entities: a row's band and its line
	lines:      []int,
}

text_create :: proc(g: ^Gpu, frame: ^Image, cols := 120, rows := 12, scale := 2) -> (t: Text) {
	t.cols, t.rows, t.scale = cols, rows, scale
	t.grid = make([]u32, cols * rows)
	t.bands = make([]int, rows)
	t.lines = make([]int, rows)
	for r in 0 ..< rows {
		t.bands[r] = zse.add_entity(TEXT_BAND, {}, {1, 1}, {z_index = TEXT_LAYER})
		t.lines[r] = zse.add_text(
			"",
			{},
			f32(10 * scale),
			TEXT_COLOR,
			TEXT_LAYER,
			cell = f32(TEXT_CELL.x * scale),
		)
		append(&g.texts, t.bands[r], t.lines[r])
		zse.get_entity(t.bands[r]).visible = false
		zse.get_entity(t.lines[r]).visible = false
	}
	return
}

text_destroy :: proc(g: ^Gpu, t: ^Text) {
	for r in 0 ..< t.rows {
		for id in ([]int{t.bands[r], t.lines[r]}) {
			if i, found := find_int(g.texts[:], id); found do unordered_remove(&g.texts, i)
			zse.remove_entity(id)
		}
	}
	delete(t.grid)
	delete(t.bands)
	delete(t.lines)
}

@(private)
find_int :: proc(list: []int, v: int) -> (int, bool) {
	for x, i in list do if x == v do return i, true
	return -1, false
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

// Shows the grid this frame at origin (the frame's pixels; default the top-left corner) and
// clears it for the next frame. Call before frame_end; a grid not shown in a frame isn't seen
// in it (frame_begin hides them all).
text_draw :: proc(g: ^Gpu, t: ^Text, origin := [2]i32{8, 8}) {
	if !t.used do return
	s := f32(t.scale)
	cell := [2]f32{f32(TEXT_CELL.x), f32(TEXT_CELL.y)} * s
	b := strings.builder_make(context.temp_allocator)
	for r in 0 ..< t.rows {
		line := t.grid[r * t.cols:][:t.cols]
		last := 0 // a line's band runs to its last character (and one dot past it)
		for c, k in line do if c != 0 do last = k + 1
		if last == 0 do continue
		strings.builder_reset(&b)
		for c in line[:last] do strings.write_rune(&b, rune(c) if c != 0 else ' ')
		top := [2]f32{f32(origin.x), f32(origin.y) + f32(r) * cell.y}
		band := zse.get_entity(t.bands[r])
		band.size = {f32(last) * cell.x + s, cell.y}
		band.pos = top + band.size / 2
		band.visible = true
		zse.set_text(t.lines[r], strings.to_string(b))
		text := zse.get_entity(t.lines[r])
		text.pos = top + {s / 2, cell.y / 2} // (its left edge, halfway down: a gap above, as NME's)
		text.visible = true
	}
	for &c in t.grid do c = 0
	t.used = false
}

// Hides every text grid (frame_begin): each is seen only in the frames that show it
@(private)
texts_hide :: proc(g: ^Gpu) {
	for id in g.texts do zse.get_entity(id).visible = false
}
