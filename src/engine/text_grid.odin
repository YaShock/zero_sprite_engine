package engine

// Lines of text in columns over the scene, for statistics, help lines and simple menus, not for
// a game's interface: a program fills the lines it wants each frame (text_grid_line) and shows
// the grid in that frame (show_text_grid). Each character is centered in a cell of 6 × 12 dots of
// `scale` units, light on a band that darkens what is behind it to a quarter.

import "core:slice"

TEXT_GRID_CELL :: [2]int{6, 12} // a character's cell, in dots

@(private)
GRID_COLOR :: Color{255, 247, 224, 255}
@(private)
GRID_BAND :: Color{0, 0, 0, 191}

TextGrid :: struct {
	cells:      []u8, // a row after another; 0: empty
	cols, rows: int,
	scale:      int,
	bands:      []int, // the entities of each row: its band and its text
	lines:      []int,
}

// Entities of text grids: seen only in the frames that show them (hide_text_grids)
@(private)
grid_entities: [dynamic]int

// Makes a grid on layer `z_index`, shown by show_text_grid alone
// (clear_scene removes its entities, as all others: make the grid again after it)
add_text_grid :: proc(z_index: int, cols := 120, rows := 12, scale := 2) -> TextGrid {
	t := TextGrid {
		cols  = cols,
		rows  = rows,
		scale = scale,
		cells = make([]u8, cols * rows),
		bands = make([]int, rows),
		lines = make([]int, rows),
	}
	for r in 0 ..< rows {
		t.bands[r] = add_entity(GRID_BAND, {}, {1, 1}, {z_index = z_index})
		t.lines[r] = add_text(
			"",
			{},
			f32(10 * scale),
			GRID_COLOR,
			z_index,
			cell = f32(TEXT_GRID_CELL.x * scale),
		)
		for id in ([]int{t.bands[r], t.lines[r]}) {
			get_entity(id).visible = false
			append(&grid_entities, id)
		}
	}
	return t
}

remove_text_grid :: proc(t: ^TextGrid) {
	for r in 0 ..< t.rows {
		for id in ([]int{t.bands[r], t.lines[r]}) {
			if i, found := slice.linear_search(grid_entities[:], id); found {
				unordered_remove(&grid_entities, i)
			}
			remove_entity(id)
		}
	}
	delete(t.cells)
	delete(t.bands)
	delete(t.lines)
	t^ = {}
}

// Writes `text` into a row (from the top), replacing what it held; the font has ASCII alone
text_grid_line :: proc(t: ^TextGrid, row: int, text: string) {
	if row < 0 || row >= t.rows {
		return
	}
	line := t.cells[row * t.cols:][:t.cols]
	slice.zero(line)
	i := 0
	for r in text {
		if i >= t.cols {
			break
		}
		line[i] = u8(r) if r >= 32 && r < 127 else '?'
		i += 1
	}
}

// Shows the grid in this frame with its top left corner at `origin` (virtual coordinates), and
// empties it for the next. Call it between begin_frame and end_frame.
show_text_grid :: proc(t: ^TextGrid, origin := Vector2{8, 8}) {
	s := f32(t.scale)
	cell := Vector2{f32(TEXT_GRID_CELL.x), f32(TEXT_GRID_CELL.y)} * s
	for r in 0 ..< t.rows {
		line := t.cells[r * t.cols:][:t.cols]
		last := len(line)
		for last > 0 && line[last - 1] == 0 {
			last -= 1
		}
		if last == 0 {
			continue
		}
		top := origin + {0, f32(r) * cell.y}
		band := get_entity(t.bands[r])
		band.size = {f32(last) * cell.x + s, cell.y} // one dot past the last character
		band.pos = top + band.size / 2
		band.visible = true
		set_text(t.lines[r], string(line[:last]))
		text := get_entity(t.lines[r])
		text.pos = top + {s / 2, cell.y / 2} // its left edge, halfway down
		text.visible = true
	}
	slice.zero(t.cells)
}

// Hides every grid until it is shown again (begin_frame)
@(private)
hide_text_grids :: proc() {
	for id in grid_entities {
		get_entity(id).visible = false
	}
}
