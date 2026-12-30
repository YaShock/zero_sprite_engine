package main

// Immediate-mode widgets for the editor's own interface. Tool chrome is drawn with the
// engine's plain 2D drawing (draw_rect, draw_label); only the preview goes through the vfx
// pipeline.

import eng "../../engine"
import "core:fmt"
import "core:strings"

FONT :: 20
LINE :: 24

// Interface colors
BACKGROUND :: eng.Color{0x12, 0x14, 0x1a, 0xff}
PANEL :: eng.Color{0x1a, 0x1d, 0x25, 0xff}
PANEL_EDGE :: eng.Color{0x2c, 0x31, 0x3d, 0xff}
EDITOR_BG :: eng.Color{0x15, 0x17, 0x1e, 0xff}
GUTTER_BG :: eng.Color{0x1b, 0x1e, 0x26, 0xff}
CURRENT_LINE_BG :: eng.Color{0x1e, 0x22, 0x2c, 0xff}
ERROR_LINE_BG :: eng.Color{0x4a, 0x1c, 0x22, 0xff}
SELECTION :: eng.Color{0x2e, 0x4a, 0x78, 0xff}
CARET :: eng.Color{0xf0, 0xf2, 0xf8, 0xff}
TEXT :: eng.Color{0xdc, 0xe0, 0xea, 0xff}
DIM :: eng.Color{0x7c, 0x84, 0x96, 0xff}
ACCENT :: eng.Color{0xff, 0xc8, 0x5a, 0xff}
ERROR :: eng.Color{0xff, 0x6a, 0x5c, 0xff}
SUCCESS :: eng.Color{0x7c, 0xe0, 0x8a, 0xff}
KEYWORD :: eng.Color{0xc8, 0x8c, 0xff, 0xff}
FUNCTION :: eng.Color{0x6c, 0xb8, 0xff, 0xff}
NUMBER :: eng.Color{0xff, 0xb0, 0x6a, 0xff}
COMMENT :: eng.Color{0x62, 0x6c, 0x7e, 0xff}
PUNCTUATION :: eng.Color{0x9a, 0xa2, 0xb4, 0xff}
BUTTON :: eng.Color{0x2a, 0x2f, 0x3b, 0xff}
BUTTON_HOVER :: eng.Color{0x38, 0x3f, 0x50, 0xff}
SLIDER_TRACK :: eng.Color{0x10, 0x12, 0x18, 0xff}
SLIDER_FILL :: eng.Color{0x3c, 0x6c, 0xb0, 0xff}
CHECKER_A :: eng.Color{0x24, 0x27, 0x2f, 0xff}
CHECKER_B :: eng.Color{0x1c, 0x1f, 0x26, 0xff}

fmt_int :: proc(n: int) -> string {
	return fmt.tprintf("%d", n)
}

text_width :: proc(s: string, size: f32 = FONT) -> f32 {
	return eng.label_width(s, size)
}

label :: proc(s: string, x, y: f32, color := TEXT, size: f32 = FONT) {
	eng.draw_label(s, {x, y}, size, color)
}

// Draws `s` cut to fit `width`, with an ellipsis when it doesn't.
label_clipped :: proc(s: string, x, y, width: f32, color := TEXT) {
	if text_width(s) <= width {
		label(s, x, y, color)
		return
	}
	n := len(s)
	for n > 0 && text_width(fmt.tprintf("%s...", s[:n])) > width {
		n -= 1
	}
	label(fmt.tprintf("%s...", s[:n]), x, y, color)
}

hovered :: proc(r: eng.Rectangle) -> bool {
	return eng.point_in_rect(eng.mouse_position(), r)
}

button :: proc(r: eng.Rectangle, text: string, active := false) -> bool {
	over := hovered(r)
	eng.draw_rect(r, BUTTON_HOVER if over || active else BUTTON)
	if active {
		eng.draw_rect_lines(r, 1, ACCENT)
	}
	label(
		text,
		r.x + (r.width - text_width(text)) / 2,
		r.y + (r.height - FONT) / 2,
		ACCENT if active else TEXT,
	)
	return over && eng.mouse_pressed(.LEFT)
}

// A row in a list; returns true when clicked.
list_item :: proc(r: eng.Rectangle, text: string, selected: bool) -> bool {
	over := hovered(r)
	if selected || over {
		eng.draw_rect(r, SELECTION if selected else BUTTON)
	}
	label_clipped(
		text,
		r.x + 10,
		r.y + (r.height - FONT) / 2,
		r.width - 14,
		ACCENT if selected else TEXT,
	)
	return over && eng.mouse_pressed(.LEFT)
}

// Slider state: which one is being dragged (by id), shared by all sliders.
@(private = "file")
active_slider: int = -1

// Horizontal slider; returns the (possibly dragged) value.
slider :: proc(id: int, r: eng.Rectangle, value, lo, hi: f32, fill := SLIDER_FILL) -> f32 {
	if hovered(r) && eng.mouse_pressed(.LEFT) {
		active_slider = id
	}
	if !eng.mouse_down(.LEFT) && active_slider == id {
		active_slider = -1
	}
	value := value
	if active_slider == id && hi > lo {
		t := clamp((eng.mouse_position().x - r.x) / r.width, 0, 1)
		value = lo + (hi - lo) * t
	}
	t := clamp((value - lo) / (hi - lo), 0, 1) if hi > lo else 0
	eng.draw_rect(r, SLIDER_TRACK)
	eng.draw_rect({r.x, r.y, r.width * t, r.height}, fill)
	eng.draw_rect({r.x + r.width * t - 2, r.y - 2, 4, r.height + 4}, TEXT)
	return value
}

slider_dragging :: proc() -> bool {
	return active_slider >= 0
}

panel :: proc(r: eng.Rectangle) {
	eng.draw_rect(r, PANEL)
	eng.draw_rect_lines(r, 1, PANEL_EDGE)
}
