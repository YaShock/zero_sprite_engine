package engine

// The renderer boundary: every window, drawing and texture call the engine makes goes through
// these procedures. They follow raylib's immediate-mode calls (the engine was built on raylib),
// and the Vulkan backend (vk_*.odin) carries them out on its own command buffers. Look shaders
// are drawn apart (material.odin, gpu.odin), as are their instance records.

// ---------------------------------------------------------------------------------------
// Window and frame

@(private)
gfx_open_window :: proc(init: InitOptions) {
	vk_open_window(init)
}

@(private)
gfx_close_window :: proc() {
	vk_close_window()
}

@(private)
gfx_window_should_close :: proc() -> bool {
	return vk_window_should_close()
}

// Seconds the last frame took
@(private)
gfx_frame_time :: proc() -> f32 {
	return vk_frame_time()
}

// The window's size in screen coordinates, which mouse positions use
@(private)
gfx_screen_size :: proc() -> Vector2 {
	return vk_screen_size()
}

// The window's size in pixels
@(private)
gfx_render_size :: proc() -> (w, h: i32) {
	return vk_render_size()
}

@(private)
gfx_begin_drawing :: proc() {
	vk_begin_drawing()
}

// Presents the frame (waiting for the display with vsync)
@(private)
gfx_end_drawing :: proc() {
	vk_end_drawing()
}

// Clears the whole current target
@(private)
gfx_clear :: proc(color: Color) {
	vk_clear(color)
}

// Limits drawing to a rectangle of the screen, in pixels from its top left corner
@(private)
gfx_begin_scissor :: proc(x, y, w, h: i32) {
	vk_begin_scissor(x, y, w, h)
}

@(private)
gfx_end_scissor :: proc() {
	vk_end_scissor()
}

@(private)
gfx_begin_mode2d :: proc(camera: Camera2D) {
	vk_begin_mode2d(camera)
}

@(private)
gfx_end_mode2d :: proc() {
	vk_end_mode2d()
}

// Hands over whatever has been batched (text, textures, rectangles) before other drawing
@(private)
gfx_flush :: proc() {
	vk_flush()
}

// Turns blending off (the drawn colors replace the target's) or back on
@(private)
gfx_color_blend :: proc(on: bool) {
	vk_color_blend(on)
}

// ---------------------------------------------------------------------------------------
// Render targets and textures. A target's image is upside down, as GL's render textures were
// (see vk_device.odin): it's drawn with the screen's projection, whose y points down, onto
// rows that count up. Drawing it back takes a flipped source rectangle (negative height).

// A color target of w × h pixels, filtered bilinearly: 8-bit, or half-float with `float`
// (light that adds up without rounding to 1/255, values beyond 0..1); or 32-bit float with
// `float32`, read without filtering and drawn into without blending (neither is supported
// everywhere for that format)
@(private)
gfx_load_target :: proc(w, h: i32, float: bool, samples := 1, float32 := false) -> RenderTarget {
	return vk_load_target(w, h, float, u8(samples), float32)
}

// Each pixel of a multisampled target, the average of its samples, into a target of its size
@(private)
gfx_resolve_target :: proc(from, to: RenderTarget) {
	vk_resolve_target(from, to)
}

// The samples per pixel targets get when `wanted` are asked for: the most the GPU supports
// up to it (2, 4 or 8), 1 if none
@(private)
gfx_target_samples :: proc(wanted: int) -> int {
	return int(vk_target_samples(wanted))
}

@(private)
gfx_unload_target :: proc(t: RenderTarget) {
	vk_unload_target(t)
}

// Draws into the target until gfx_end_target, with its own projection and no camera
@(private)
gfx_begin_target :: proc(t: RenderTarget) {
	vk_begin_target(t)
}

@(private)
gfx_end_target :: proc() {
	vk_end_target()
}

// A float texture (4 values per texel) of w × h texels holding `data`, read with texelFetch
@(private)
gfx_load_data_texture :: proc(data: []f32, w, h: i32) -> Texture {
	return vk_load_data_texture(data, w, h)
}

// Replaces rows first ..< first + count of a data texture with `values` (4 per texel)
@(private)
gfx_update_data_rows :: proc(t: Texture, first, count: i32, values: []f32) {
	vk_update_data_rows(t, first, count, values)
}

@(private)
gfx_unload_texture :: proc(t: Texture) {
	vk_unload_texture(t)
}

// Draws the `source` part of a texture into `dest`, turned by `rotation` degrees around
// `origin` (relative to dest's corner) and multiplied by `tint`. A negative source height
// flips it vertically.
@(private)
gfx_draw_texture_pro :: proc(
	t: Texture,
	source, dest: Rectangle,
	origin: Vector2,
	rotation: f32,
	tint: Color,
) {
	vk_draw_texture_pro(t, source, dest, origin, rotation, tint)
}

// Makes the screen image half-float (from the next frame), for a scene drawn in linear light
// and tone mapped (set_layer_tone_map)
@(private)
gfx_set_screen_float :: proc(on: bool) {
	vkx.screen_float = on
}

// Whether the screen image is half-float
@(private)
gfx_screen_float :: proc() -> bool {
	return vkx.screen_float
}

// The screen image, for an image shader that reads it with texelFetch (TEMPORAL_SHADER)
@(private)
gfx_screen_texture :: proc() -> Texture {
	img := vkx.images[vkx.screen - 1]
	return {id = u32(vkx.screen), width = img.width, height = img.height}
}

// The screen's depth image, as the depth layers drew it this frame (0 if none did)
@(private)
gfx_screen_depth :: proc() -> u32 {
	return u32(vk_screen_depth())
}

// Copies a rectangle of the screen as drawn so far into a target of its size. x, y count
// from the screen's bottom left corner (GL's window coordinates), as the target's rows do.
@(private)
gfx_copy_screen :: proc(to: RenderTarget, x, y, w, h: i32) {
	vk_copy_screen(to, x, y, w, h)
}

// ---------------------------------------------------------------------------------------
// Shapes and text, for text entities, the profiler's overlay and tool UIs

@(private)
gfx_draw_rect :: proc(x, y, w, h: i32, color: Color) {
	vk_draw_rect({f32(x), f32(y), f32(w), f32(h)}, color)
}

@(private)
gfx_draw_line :: proc(x0, y0, x1, y1: i32, color: Color) {
	vk_draw_line(x0, y0, x1, y1, color)
}

// Text in the default font (raylib's) at `pos`, its top left corner; with `cell` > 0 each
// character centered in a cell that wide instead (columns, as in a fixed-width font)
@(private)
gfx_draw_text :: proc(
	text: string,
	pos: Vector2,
	font_size, spacing: f32,
	color: Color,
	cell: f32 = 0,
) {
	draw_text_glyphs(text, pos, font_size, spacing, color, cell)
}

// The size gfx_draw_text covers
@(private)
gfx_measure_text :: proc(text: string, font_size, spacing: f32, cell: f32 = 0) -> Vector2 {
	return measure_text(text, font_size, spacing, cell)
}

// raylib's DrawText: whole pixels, at least 10 high, spacing of a tenth of the size
@(private)
gfx_draw_text_simple :: proc(text: string, x, y, font_size: i32, color: Color) {
	size := max(font_size, 10)
	gfx_draw_text(text, {f32(x), f32(y)}, f32(size), f32(size / 10), color)
}

// ---------------------------------------------------------------------------------------
// Blending and the engine's own image shaders

// Depth testing for the draws that follow (see set_layer_depth)
@(private)
gfx_set_depth :: proc(on: bool) {
	vk_set_depth(on)
}

@(private)
gfx_begin_blend :: proc(blend: BlendMode) {
	vk_begin_blend(blend)
}

@(private)
gfx_end_blend :: proc(blend: BlendMode) {
	vk_end_blend(blend)
}

// The engine's image shaders, applied to the textures drawn until gfx_end_image_shader
@(private)
ImageShader :: enum {
	None,
	Soften, // one pass of a separable Gaussian blur (see SOFTEN_SHADER)
	Bloom, // the bright parts of the screen, shrunk (see BLOOM_SHADER)
	ToneMap, // linear light to display values (see TONE_MAP_SHADER)
	Temporal, // this frame blended with the reprojected history (see TEMPORAL_SHADER)
	Picture, // a picture layer with its depth (see PICTURE_SHADER)
}

@(private)
ImageShaderParams :: struct {
	step:      [2]f32, // one texel across or down (Soften), half a small pixel (Bloom)
	weights:   [5]f32, // Soften's, for offsets 0..4
	threshold: f32, // Bloom's
	exposure:  f32, // ToneMap's (whose AgX table is in `history`)
	// Temporal's: this frame's and the last frame's camera jitter (virtual units), how much
	// of this frame goes into the history, the camera slot, where the virtual screen starts
	// in the screen's image, the viewport's scale, and the history, depth and motion images
	// (motion 0: none); Picture's distances are in `history`
	jitter:    [2]f32,
	previous:  [2]f32,
	weight:    f32,
	camera:    int,
	origin:    [2]f32,
	scale:     f32,
	history:   u32,
	depth:     u32,
	motion:    u32,
}

@(private)
gfx_begin_image_shader :: proc(shader: ImageShader, params: ImageShaderParams) {
	vk_begin_image_shader(shader, params)
}

@(private)
gfx_end_image_shader :: proc() {
	vk_end_image_shader()
}

// Frees a look shader's program (material.odin)
@(private)
gfx_unload_look_shader :: proc(shader: Shader) {
	vk_unload_program(shader.id)
}

// Saves what has been drawn of the frame so far as a PNG (opaque, as raylib's TakeScreenshot,
// which can't take a path outside the working directory)
save_screenshot :: proc(path: string) {
	vk_save_screenshot(path)
}
