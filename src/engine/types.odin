package engine

// The engine's basic types and the color helpers games use. They keep raylib's layouts and
// names (the engine was built on raylib), so game code reads the same.

import "core:math"
import fx "vfx"

Vector2 :: [2]f32
Color :: fx.Color // 8-bit RGBA; looks take it as a constant (vfx.Expr)

Rectangle :: struct {
	x, y:          f32, // top left corner
	width, height: f32,
}

WHITE :: Color{255, 255, 255, 255}
BLACK :: Color{0, 0, 0, 255}
BLANK :: Color{0, 0, 0, 0}

// The 2D view of the screen: virtual coordinates are moved by -target, turned by `rotation`
// degrees and scaled by `zoom` around it, then moved by `offset` (in pixels)
Camera2D :: struct {
	offset:   Vector2,
	target:   Vector2,
	rotation: f32,
	zoom:     f32,
}

// A texture on the GPU: its id is the backend's (vk_device.odin)
Texture :: struct {
	id:            u32,
	width, height: i32,
}

// A texture that can be drawn into (gfx_begin_target)
RenderTarget :: struct {
	id:      u32,
	texture: Texture,
}

// A color from hue (degrees), saturation and value (0..1), as raylib's ColorFromHSV
color_from_hsv :: proc(hue, saturation, value: f32) -> Color {
	channel :: proc(n, hue, saturation, value: f32) -> u8 {
		k := math.mod(n + hue / 60, 6)
		k = clamp(min(k, 4 - k), 0, 1)
		return u8((value - value * saturation * k) * 255)
	}
	return {
		channel(5, hue, saturation, value),
		channel(3, hue, saturation, value),
		channel(1, hue, saturation, value),
		255,
	}
}

// A color from channels in 0..1, as raylib's ColorFromNormalized
color_from_normalized :: proc(c: [4]f32) -> Color {
	return {u8(c.r * 255), u8(c.g * 255), u8(c.b * 255), u8(c.a * 255)}
}

// Darker (factor < 0, down to -1 for black) or lighter (> 0, up to 1 for white), as raylib's
// ColorBrightness
color_brightness :: proc(color: Color, factor: f32) -> Color {
	f := clamp(factor, -1, 1)
	rgb := [3]f32{f32(color.r), f32(color.g), f32(color.b)}
	if f < 0 {
		rgb *= 1 + f
	} else {
		rgb = (255 - rgb) * f + rgb
	}
	return {u8(rgb.r), u8(rgb.g), u8(rgb.b), color.a}
}

// Whether a point lies in a rectangle (edges at the right and bottom excluded)
point_in_rect :: proc(p: Vector2, r: Rectangle) -> bool {
	return p.x >= r.x && p.x < r.x + r.width && p.y >= r.y && p.y < r.y + r.height
}

// The camera's transform as a column-major matrix, as raylib's GetCameraMatrix2D
@(private)
camera_matrix :: proc(c: Camera2D) -> [16]f32 {
	s, co := math.sincos(c.rotation * math.RAD_PER_DEG)
	z := c.zoom
	return {
		z * co,
		z * s,
		0,
		0,
		-z * s,
		z * co,
		0,
		0,
		0,
		0,
		1,
		0,
		c.offset.x - z * (co * c.target.x - s * c.target.y),
		c.offset.y - z * (s * c.target.x + co * c.target.y),
		0,
		1,
	}
}
