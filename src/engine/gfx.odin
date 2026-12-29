package engine

// The renderer boundary: every window, drawing and texture call the engine makes goes through
// these procedures, so that it can run on either backend (Backend). They follow raylib's
// immediate-mode calls, which the OpenGL backend forwards to; the Vulkan backend (vk_*.odin)
// reproduces them on its own command buffers. Look shaders are drawn apart (material.odin,
// gpu.odin), as are their instance records.

import "core:strings"
import rl "vendor:raylib"

Backend :: enum {
	OpenGL, // raylib's window and batch, plus direct GL for looks (gpu.odin)
	Vulkan, // GLFW's window, Vulkan for everything (vk_*.odin); not on Windows yet
}

// Whether this build has the Vulkan backend: on Windows raylib bundles its own GLFW, which
// would clash with the one the Vulkan backend opens its window with.
VULKAN_BUILD :: ODIN_OS != .Windows

// ---------------------------------------------------------------------------------------
// Window and frame

@(private)
gfx_open_window :: proc(init: InitOptions) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_open_window(init); return}}
	flags: rl.ConfigFlags = {.VSYNC_HINT} if engine.vsync_on else {}
	if init.resizable {
		flags += {.WINDOW_RESIZABLE}
	}
	rl.SetConfigFlags(flags)
	rl.SetTraceLogLevel(.WARNING)
	rl.InitWindow(
		init.width,
		init.height,
		strings.clone_to_cstring(init.title, context.temp_allocator),
	)
	// raylib's own frame limiter busy-waits; vsync paces frames and run() sleeps when it
	// doesn't (see limit_frame_rate).
	rl.SetTargetFPS(0)
	rl.SetExitKey(.KEY_NULL)
	init_gpu()
}

@(private)
gfx_close_window :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_close_window(); return}}
	rl.CloseWindow()
}

@(private)
gfx_window_should_close :: proc() -> bool {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_window_should_close()}}
	return rl.WindowShouldClose()
}

// Seconds the last frame took
@(private)
gfx_frame_time :: proc() -> f32 {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_frame_time()}}
	return rl.GetFrameTime()
}

// The window's size in screen coordinates, which mouse positions use
@(private)
gfx_screen_size :: proc() -> Vector2 {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_screen_size()}}
	return {f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight())}
}

// The window's size in pixels
@(private)
gfx_render_size :: proc() -> (w, h: i32) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_render_size()}}
	return rl.GetRenderWidth(), rl.GetRenderHeight()
}

@(private)
gfx_begin_drawing :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_begin_drawing(); return}}
	rl.BeginDrawing()
}

// Presents the frame (waiting for the display with vsync)
@(private)
gfx_end_drawing :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_end_drawing(); return}}
	rl.EndDrawing()
}

// Clears the whole current target
@(private)
gfx_clear :: proc(color: Color) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_clear(color); return}}
	rl.ClearBackground(color)
}

// Limits drawing to a rectangle of the screen, in pixels from its top left corner
@(private)
gfx_begin_scissor :: proc(x, y, w, h: i32) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_begin_scissor(x, y, w, h); return}}
	rl.BeginScissorMode(x, y, w, h)
}

@(private)
gfx_end_scissor :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_end_scissor(); return}}
	rl.EndScissorMode()
}

@(private)
gfx_begin_mode2d :: proc(camera: rl.Camera2D) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_begin_mode2d(camera); return}}
	rl.BeginMode2D(camera)
}

@(private)
gfx_end_mode2d :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_end_mode2d(); return}}
	rl.EndMode2D()
}

// Hands over whatever has been batched (text, textures, rectangles) before other drawing
@(private)
gfx_flush :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_flush(); return}}
	rlDrawRenderBatchActive()
}

// Turns blending off (the drawn colors replace the target's) or back on
@(private)
gfx_color_blend :: proc(on: bool) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_color_blend(on); return}}
	if on {
		rlEnableColorBlend()
	} else {
		rlDisableColorBlend()
	}
}

// ---------------------------------------------------------------------------------------
// Render targets and textures. On both backends a target's image is upside down, as GL's
// render textures are: it's drawn with the screen's projection, whose y points down, onto
// rows that count up. Drawing it back takes a flipped source rectangle (negative height).

// A color target of w × h pixels, filtered bilinearly: 8-bit, or half-float with `float`
// (light that adds up without rounding to 1/255, values beyond 0..1)
@(private)
gfx_load_target :: proc(w, h: i32, float: bool) -> rl.RenderTexture2D {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_load_target(w, h, float)}}
	if float {
		return load_float_target(w, h)
	}
	target := rl.LoadRenderTexture(w, h)
	rl.SetTextureFilter(target.texture, .BILINEAR)
	return target
}

@(private)
gfx_unload_target :: proc(t: rl.RenderTexture2D) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_unload_target(t); return}}
	rl.UnloadRenderTexture(t)
}

// Draws into the target until gfx_end_target, with its own projection and no camera
@(private)
gfx_begin_target :: proc(t: rl.RenderTexture2D) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_begin_target(t); return}}
	rl.BeginTextureMode(t)
}

@(private)
gfx_end_target :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_end_target(); return}}
	rl.EndTextureMode()
}

// A float texture (4 values per texel) of w × h texels holding `data`, read with texelFetch
@(private)
gfx_load_data_texture :: proc(data: []f32, w, h: i32) -> rl.Texture2D {
	when VULKAN_BUILD {if engine.backend == .Vulkan {return vk_load_data_texture(data, w, h)}}
	image := rl.Image{raw_data(data), w, h, 1, .UNCOMPRESSED_R32G32B32A32}
	return rl.LoadTextureFromImage(image)
}

// Replaces rows first ..< first + count of a data texture with `values` (4 per texel)
@(private)
gfx_update_data_rows :: proc(t: rl.Texture2D, first, count: i32, values: []f32) {
	when VULKAN_BUILD {if engine.backend ==
		   .Vulkan {vk_update_data_rows(t, first, count, values); return}}
	rl.UpdateTextureRec(t, {0, f32(first), f32(t.width), f32(count)}, raw_data(values))
}

@(private)
gfx_unload_texture :: proc(t: rl.Texture2D) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_unload_texture(t); return}}
	rl.UnloadTexture(t)
}

// Draws the `source` part of a texture into `dest`, turned by `rotation` degrees around
// `origin` (relative to dest's corner) and multiplied by `tint`. A negative source height
// flips it vertically.
@(private)
gfx_draw_texture_pro :: proc(
	t: rl.Texture2D,
	source, dest: rl.Rectangle,
	origin: Vector2,
	rotation: f32,
	tint: Color,
) {
	when VULKAN_BUILD {if engine.backend ==
		   .Vulkan {vk_draw_texture_pro(t, source, dest, origin, rotation, tint); return}}
	rl.DrawTexturePro(t, source, dest, origin, rotation, tint)
}

// Copies a rectangle of the screen as drawn so far into a target of its size. x, y count
// from the screen's bottom left corner (GL's window coordinates), as the target's rows do.
@(private)
gfx_copy_screen :: proc(to: rl.RenderTexture2D, x, y, w, h: i32) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_copy_screen(to, x, y, w, h); return}}
	copy_screen_gl(to, x, y, w, h)
}

// ---------------------------------------------------------------------------------------
// Shapes and text, for text entities, the profiler's overlay and tool UIs

@(private)
gfx_draw_rect :: proc(x, y, w, h: i32, color: Color) {
	when VULKAN_BUILD {if engine.backend ==
		   .Vulkan {vk_draw_rect({f32(x), f32(y), f32(w), f32(h)}, color); return}}
	rl.DrawRectangle(x, y, w, h, color)
}

@(private)
gfx_draw_line :: proc(x0, y0, x1, y1: i32, color: Color) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_draw_line(x0, y0, x1, y1, color); return}}
	rl.DrawLine(x0, y0, x1, y1, color)
}

// Text in the default font (raylib's) at `pos`, its top left corner
@(private)
gfx_draw_text :: proc(text: string, pos: Vector2, font_size, spacing: f32, color: Color) {
	when VULKAN_BUILD {if engine.backend ==
		   .Vulkan {draw_text_glyphs(text, pos, font_size, spacing, color); return}}
	rl.DrawTextEx(
		rl.GetFontDefault(),
		strings.clone_to_cstring(text, context.temp_allocator),
		pos,
		font_size,
		spacing,
		color,
	)
}

// The size gfx_draw_text covers
@(private)
gfx_measure_text :: proc(text: string, font_size, spacing: f32) -> Vector2 {
	when VULKAN_BUILD {if engine.backend ==
		   .Vulkan {return measure_text(text, font_size, spacing)}}
	return rl.MeasureTextEx(
		rl.GetFontDefault(),
		strings.clone_to_cstring(text, context.temp_allocator),
		font_size,
		spacing,
	)
}

// raylib's DrawText: whole pixels, at least 10 high, spacing of a tenth of the size
@(private)
gfx_draw_text_simple :: proc(text: string, x, y, font_size: i32, color: Color) {
	size := max(font_size, 10)
	gfx_draw_text(text, {f32(x), f32(y)}, f32(size), f32(size / 10), color)
}

// ---------------------------------------------------------------------------------------
// Blending and the engine's own image shaders

@(private)
gfx_begin_blend :: proc(blend: BlendMode) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_begin_blend(blend); return}}
	switch blend {
	case .Alpha:
	case .Additive:
		rl.BeginBlendMode(.ADDITIVE)
	case .Premultiplied:
		rl.BeginBlendMode(.ALPHA_PREMULTIPLY)
	case .Max:
		// raylib has no max mode: its additive mode, with the equation switched to max
		rl.BeginBlendMode(.ADDITIVE)
		set_blend_max_gl(true)
	}
}

@(private)
gfx_end_blend :: proc(blend: BlendMode) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_end_blend(blend); return}}
	if blend == .Max {
		set_blend_max_gl(false)
	}
	if blend != .Alpha {
		rl.EndBlendMode()
	}
}

// The engine's image shaders, applied to the textures drawn until gfx_end_image_shader
@(private)
ImageShader :: enum {
	None,
	Soften, // one pass of a separable Gaussian blur (see SOFTEN_SHADER)
	Bloom, // the bright parts of the screen, shrunk (see BLOOM_SHADER)
}

@(private)
ImageShaderParams :: struct {
	step:      [2]f32, // one texel across or down (Soften), half a small pixel (Bloom)
	weights:   [5]f32, // Soften's, for offsets 0..4
	threshold: f32, // Bloom's
}

@(private)
gfx_begin_image_shader :: proc(shader: ImageShader, params: ImageShaderParams) {
	when VULKAN_BUILD {if engine.backend ==
		   .Vulkan {vk_begin_image_shader(shader, params); return}}
	begin_image_shader_gl(shader, params)
}

@(private)
gfx_end_image_shader :: proc() {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_end_image_shader(); return}}
	rl.EndShaderMode()
}

// Frees a look shader's program (material.odin)
@(private)
gfx_unload_look_shader :: proc(shader: rl.Shader) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_unload_program(shader.id); return}}
	rl.UnloadShader(shader)
}

// Saves what has been drawn of the frame so far as a PNG (opaque, as raylib's TakeScreenshot,
// which can't take a path outside the working directory)
save_screenshot :: proc(path: string) {
	when VULKAN_BUILD {if engine.backend == .Vulkan {vk_save_screenshot(path); return}}
	save_screenshot_gl(path)
}
