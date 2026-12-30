package engine

// Plain 2D drawing for tool interfaces and debug drawing, from an overlay (set_overlay), in
// virtual coordinates: rectangles and text in the default font, batched with the rest of the
// frame's 2D drawing. Not for game visuals, which are looks.

// A filled rectangle
draw_rect :: proc(r: Rectangle, color: Color) {
	vk_draw_rect(r, color)
}

// A rectangle's outline, `thickness` wide inside its edges
draw_rect_lines :: proc(r: Rectangle, thickness: f32, color: Color) {
	t := thickness
	vk_draw_rect({r.x, r.y, r.width, t}, color)
	vk_draw_rect({r.x, r.y + r.height - t, r.width, t}, color)
	vk_draw_rect({r.x, r.y + t, t, r.height - 2 * t}, color)
	vk_draw_rect({r.x + r.width - t, r.y + t, t, r.height - 2 * t}, color)
}

// Text in the default font with its top left corner at `pos`, `size` units high
draw_label :: proc(text: string, pos: Vector2, size: f32, color: Color) {
	gfx_draw_text(text, pos, size, size / 10, color)
}

// How wide draw_label draws `text`
label_width :: proc(text: string, size: f32) -> f32 {
	return gfx_measure_text(text, size, size / 10).x
}

// Draws only inside a rectangle (virtual coordinates) until end_clip
begin_clip :: proc(r: Rectangle) {
	vp := engine.viewport
	gfx_begin_scissor(
		i32(vp.offset.x + r.x * vp.scale),
		i32(vp.offset.y + r.y * vp.scale),
		i32(r.width * vp.scale),
		i32(r.height * vp.scale),
	)
}

// Back to drawing anywhere on the virtual screen
end_clip :: proc() {
	viewport_scissor()
}
