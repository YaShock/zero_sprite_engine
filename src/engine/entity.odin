package engine

import "core:fmt"
import "core:math"
import "core:mem"
import "core:slice"
import "core:strings"
import "vfx"

BlendMode :: enum {
	Alpha,
	Additive,
	// The look returns premultiplied color: rgb already multiplied by its alpha, plus any
	// light to add. It covers what is behind by its alpha and adds the rest, so one look can
	// draw solid shapes and the glow around them.
	Premultiplied,
	// Each channel keeps the larger of the look's and what is there: where shapes overlap,
	// the strongest wins instead of adding up (e.g. the glow of the nearest of many pieces).
	// Meant for an out-of-focus layer's image (set_layer_resolution), which starts empty.
	Max,
	// The look's values replace what is there, alpha too, unblended: for a buffer layer
	// (set_layer_buffer) whose channels hold values other than color, e.g. a surface's
	// distance and number, where the nearest is kept by depth (set_layer_depth, vfx.depth).
	Replace,
}

TextAlign :: enum {
	Left,
	Center,
	Right,
}

Text :: struct {
	text:      string, // owned
	font_size: f32,
	color:     Color,
	align:     TextAlign,
	cell:      f32, // > 0: each character centered in a cell this wide (columns)
}

Drawable :: union {
	Material,
	Text,
}

Entity :: struct {
	id:         int,
	pos:        Vector2, // center
	size:       Vector2, // logical size; the look's coord() spans ±size/2
	pad:        f32, // extra drawn margin around size, for glows and flying debris
	rotation:   f32, // degrees, around the center
	z_index:    int,
	layer_idx:  int,
	visible:    bool,
	culled:     bool, // out of its layer's camera's view this frame (set_bounds), not drawn
	blend:      BlendMode,
	drawable:   Drawable,
	collider:   Collider,
	spawn_time: f64,
	lifetime:   f32, // seconds of scene time until auto-removal; 0 = forever
	sort_key:   f32, // in a sorted layer (set_layer_sorted), higher keys draw first
	cache:      LookCache,
}

// A still look rendered once into a texture and redrawn from it (SpawnOptions.cache).
LookCache :: struct {
	enabled: bool,
	texture: RenderTarget,
	scale:   f32, // viewport scale it was rendered at
	dirty:   bool, // a param changed since
}

@(private)
Layer :: struct {
	entity_ids:     [dynamic]int,
	y_sorted:       bool,
	sorted:         bool, // by Entity.sort_key, highest first (set_layer_sorted)
	divisor:        int, // > 1: drawn into an image this many times smaller, then stretched (see set_layer_resolution)
	opacity:        f32,
	image:          RenderTarget,
	soften:         f32, // Gaussian blur of the small image before stretching, its sigma in small-image pixels
	scratch:        RenderTarget, // the blur's first pass
	empty:          bool, // nothing visible this frame: the image is neither drawn nor laid over the screen
	buffer:         bool, // drawn into `image` for looks to read (set_layer_buffer), never shown
	cleared:        bool, // a buffer's image holds nothing (it was empty and has been cleared)
	precise:        bool, // half-float image (set_layer_resolution)
	float32:        bool, // a buffer's image is 32-bit float (set_layer_buffer)
	bloom:          bool, // the screen so far, its bright parts blurred and added back (set_layer_bloom)
	threshold:      f32, // the bloom's: how bright a part must be
	capture:        RenderTarget, // the bloom's copy of the screen
	camera:         int, // the 3D camera its looks see through (set_layer_camera)
	depth:          bool, // its draws test and write depth (set_layer_depth)
	samples:        int, // > 1: drawn into a multisampled image (`multi`), resolved into `image` (set_layer_samples)
	multi:          RenderTarget,
	tone_map:       bool, // the screen so far, linear light, made display values (set_layer_tone_map)
	exposure:       f32, // the tone map's
	linear:         bool, // below a tone map: its images are half-float
	history:        bool, // a buffer that keeps its previous frame's image (set_layer_history)
	previous:       RenderTarget, // that image: the one `image` was last frame, swapped every frame
	temporal:       bool, // the screen so far, blended with its history (set_layer_temporal); its history is `image` and `previous`
	weight:         f32, // the temporal layer's: how much of each frame goes into the history
	motion:         int, // the temporal layer's motion buffer layer, -1 if none
	hard:           bool, // below a temporal layer: its vfx.depth looks have hard edges
	picture:        bool, // shows `image`, which code beside the engine writes (set_layer_picture, vulkan.odin)
	distance:       Texture, // a picture layer's distances (layer_picture_depth), for its depth
	distance_frame: int, // the frame they were last written in
}

@(private)
Scene :: struct {
	entities: map[int]Entity,
	bounds:   map[int]Bounds, // entities placed from 3D bounds (set_bounds), by id
	records:  map[int]Records3D, // instanced looks whose records are placed in 3D (set_instances_3d)
	layers:   [dynamic]Layer,
	next_id:  int,
	tone_map: int, // the tone map's layer (set_layer_tone_map), -1 if none
	temporal: int, // the temporal layer (set_layer_temporal), -1 if none
}

@(private)
scene: Scene

@(private)
init_scene :: proc(num_layers: int) {
	scene.layers = make([dynamic]Layer, max(num_layers, 1))
	scene.tone_map = -1
	scene.temporal = -1
}

// Draws the layer's entities ordered by the bottom edge of their logical size, so that in
// top-down / three-quarter views whatever stands further down the screen is in front.
set_layer_y_sorted :: proc(z_index: int, y_sorted: bool) {
	scene.layers[z_index].y_sorted = y_sorted
}

// Draws the layer's entities by their sort key (set_sort_key), highest first: e.g. the
// distance from a 3D camera, so that nearer things cover farther ones.
set_layer_sorted :: proc(z_index: int, sorted: bool) {
	scene.layers[z_index].sorted = sorted
}

// Draws the layer with a depth buffer: a look built with vfx.depth writes the distance of
// what it shows, and every draw of the layer shows only where nothing nearer was drawn
// before it, so surfaces that cross each other are cut where they meet. Its depth is shared
// by every depth layer drawn into the same image (the screen, or the layer's own image if
// it is drawn small), cleared with it every frame. Blended edges still need back-to-front
// order (set_layer_sorted): an edge drawn first hides what is drawn behind it later.
set_layer_depth :: proc(z_index: int, on: bool) {
	scene.layers[z_index].depth = on
}

set_sort_key :: proc(id: int, key: f32) {
	get_entity(id).sort_key = key
}

// Draws the layer out of focus: its entities go into an image `divisor` times smaller than
// the screen, which is then stretched over it (the stretching blurs it, like a lens focused
// elsewhere; shading the small image also costs divisor² times less). The image starts
// transparent and is laid over the scene with premultiplied blending at `opacity`, so
// light (premultiplied looks with zero alpha) adds and solid shapes cover. divisor <= 1
// draws the layer normally. `soften` > 0 first blurs the small image (a Gaussian of that
// sigma, in its pixels), which keeps thin lines from showing as stretched stair steps.
// The image is 8-bit, so each draw into it clips at 1 like the screen; `precise` makes it
// half-float, for many faint overlapping draws (e.g. light splats) that would otherwise
// each round to 1/255 (nothing is clipped then until it is laid over the screen).
set_layer_resolution :: proc(
	z_index: int,
	divisor: int,
	opacity: f32 = 1,
	soften: f32 = 0,
	precise := false,
) {
	layer := &scene.layers[z_index]
	layer.divisor, layer.opacity, layer.soften, layer.precise = divisor, opacity, soften, precise
}

// A layer's image (or the blur's scratch image) of w × h pixels
@(private)
load_layer_target :: proc(layer: ^Layer, w, h: i32, samples := 1) -> RenderTarget {
	return gfx_load_target(
		w,
		h,
		layer.buffer || layer.precise || layer.linear,
		samples,
		layer.buffer && layer.float32,
	)
}

// Draws the layer multisampled (`samples` per pixel: 2, 4 or 8, as many as the GPU supports
// up to it; <= 1 turns it off), for depth layers (set_layer_depth) whose looks end in
// vfx.depth: each such look covers the samples its coverage reaches, as if it covered the
// whole pixel there, and depth is tested per sample, so their edges come out right whatever
// order they're drawn in, and the layer needs no sorting for them. Other looks blend into
// every sample as before, so translucent ones still go back to front, after what they show.
// The layer is drawn into an image like an out-of-focus one (set_layer_resolution, whose
// divisor it can have too): starting transparent, resolved (each pixel the average of its
// samples) and laid over the scene with premultiplied blending. Its depth is its own.
set_layer_samples :: proc(z_index: int, samples: int) {
	layer := &scene.layers[z_index]
	layer.samples = gfx_target_samples(samples) if samples > 1 else 1
	if layer.divisor <= 1 {
		layer.opacity = 1 // laid over as it is (set_layer_resolution sets it otherwise)
	}
}

// Whether a depth layer's vfx.depth looks come out right in whatever order they're drawn:
// it is multisampled (set_layer_samples) or below a temporal layer (set_layer_temporal),
// so it needs no sorting for them
layer_any_order :: proc(z_index: int) -> bool {
	layer := &scene.layers[z_index]
	return layer.depth && (layer.samples > 1 || layer.hard)
}

// The samples per pixel a layer is drawn with (set_layer_samples; 1 if it isn't
// multisampled, or the GPU can't)
layer_samples :: proc(z_index: int) -> int {
	return max(scene.layers[z_index].samples, 1)
}

// Makes a layer a buffer: its entities are drawn into an image (`divisor` times smaller than
// the screen, half-float color, starting at 0) that is never shown; looks read it with
// vfx.layer_sample. For values that many draws add up before a look uses them, e.g. a
// metaball field splatted blob by blob (premultiplied looks with zero alpha add). With
// `float32` the image is 32-bit float instead, for values that need more than half floats'
// 11 bits (a distance along a ray, an object's number): it is read without filtering (the
// nearest pixel) and its looks must draw with BlendMode.Replace (no blending).
set_layer_buffer :: proc(z_index: int, divisor := 1, float32 := false) {
	layer := &scene.layers[z_index]
	layer.divisor, layer.buffer, layer.float32 = math.max(divisor, 1), true, float32
}

// Gives a buffer layer (set_layer_buffer) a history: the image it was drawn into in the
// previous frame is kept, and its looks (and later layers') can read it with
// vfx.layer_history where vfx.previous_screen puts a point, e.g. to do part of the work each
// frame and take the rest from the last (Light Room traces two of four lights' shadows a
// frame), or to blend what they draw with what the layer held, so that samples add up over
// frames. The two images take turns. The previous image starts transparent, also after the
// window changes size; the buffer is drawn into every frame, even with nothing visible (it
// is then cleared).
set_layer_history :: proc(z_index: int) {
	layer := &scene.layers[z_index]
	assert(layer.buffer, "set_layer_history: the layer must be a buffer (set_layer_buffer)")
	layer.history = true
}

// Makes a layer a bloom: where it comes in the drawing order, the screen as drawn so far is
// copied, the parts brighter than `threshold` (0..1, the screen's own values) are kept,
// shrunk `divisor` times and blurred (`soften`, sigma in small pixels), and the result is
// added back over the screen at `strength`, so bright lights and highlights bleed a soft
// glow. The layer's own entities are not drawn. strength <= 0 turns it off.
set_layer_bloom :: proc(
	z_index: int,
	threshold: f32 = 0.75,
	strength: f32 = 0.6,
	divisor := 4,
	soften: f32 = 2,
) {
	layer := &scene.layers[z_index]
	layer.bloom, layer.threshold, layer.opacity = strength > 0, threshold, strength
	layer.divisor, layer.soften, layer.precise =
		math.max(divisor, 1) if layer.bloom else 1, soften, true
}

// Makes a layer a tone map, for scenes lit in linear light (light that adds up past 1, as a
// renderer's sums of lights do): where it comes in the drawing order, the screen as drawn so
// far becomes display values through Blender's AgX, as the 3D world's eye has it by day
// (TONE_MAP_SHADER, the table agx_table): the light times the exposure, mid grey at 0.18, a
// soft shoulder instead of clipping (white at about 4) and colors brought towards white as
// they brighten, then sRGB's encoding. Looks below it return linear
// light; the screen and the images of the layers below it (out-of-focus, multisampled, a
// bloom's) are half-float, so light adds up past 1 and blends, blurs and blooms in linear
// light. Layers above it (a HUD, text) draw display colors as usual. The layer's own
// entities are not drawn. Set it before the first frame (the screen becomes half-float
// from then on); set_exposure changes the exposure at any time.
set_layer_tone_map :: proc(z_index: int, exposure: f32 = 1) {
	assert(scene.tone_map < 0 || scene.tone_map == z_index, "only one layer can be a tone map")
	scene.tone_map = z_index
	scene.layers[z_index].tone_map = true
	scene.layers[z_index].exposure = exposure
	for &layer in scene.layers[:z_index] {
		layer.linear = true
	}
	gfx_set_screen_float(true)
}

// The AgX curve's table (the 3D world's, src/world/data: Blender's AgX Base with the world's
// look, contrast 1.25 and white 1.2; 57³ nodes of r, g, b, red fastest), as a float texture
// of 57 × 57 nodes a row (agx_table); in the binary, so that it needs no file at runtime
@(private)
AGX_TABLE := #load("../world/data/agx_c125_w1.2.bin")
AGX_NODES :: 57

@(private)
agx_texture: Texture

@(private)
agx_table :: proc() -> Texture {
	if agx_texture.id != 0 {
		return agx_texture
	}
	N :: AGX_NODES
	assert(len(AGX_TABLE) == N * N * N * 12, "tone map: the AgX table has the wrong size")
	rgb := make([]f32, N * N * N * 3, context.temp_allocator) // aligned for f32
	mem.copy(raw_data(rgb), raw_data(AGX_TABLE), len(AGX_TABLE))
	rgba := make([]f32, N * N * N * 4, context.temp_allocator)
	for i in 0 ..< N * N * N {
		rgba[i * 4 + 0], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] =
			rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2], 1
	}
	agx_texture = vk_load_data_texture(rgba, N * N, N)
	return agx_texture
}

// Makes a layer temporal anti-aliasing, for 3D looks: from the next frame, every 3D camera
// moves by a different fraction of a pixel each frame (a Halton sequence over 8 frames), and
// where the layer comes in the drawing order the screen as drawn so far is blended with what
// the layer made of the last frame, moved to where each pixel's point was then, `weight` of
// this frame to the rest from the history; so edges and fine detail, sampled at a different
// place each frame, add up over the frames as if each pixel were sampled 1 / weight times.
// Where each pixel's point lies comes from the screen's depth image, along the ray of the
// layer's camera (set_layer_camera): looks that cover the screen should write depth there
// (vfx.depth, on depth layers drawn into the screen, set_layer_depth); where none did, the
// point counts as far away. The history is kept within what the pixel's neighbors show this
// frame, so what moved on its own (which the depth can't tell) leaves no trail. Depth layers
// below it get hard edges: a vfx.depth look covers a pixel if it covers half of it, so their
// edges come out right in any order, as on multisampled layers (layer_any_order). The
// layer's own entities are not drawn. Put it below the tone map, if there is one, so that
// it blends linear light.
//
// For what moves on its own, `motion` names a buffer layer (set_layer_buffer, drawn before
// it) whose looks tell how their pixels moved: where they draw (alpha > 0.5), rg is where
// the pixel's point was on the virtual screen in the last frame minus where it is drawn now
// (both as drawn, through the jittered cameras: e.g. vfx.previous_screen of the point
// carried back along its object's motion, minus vfx.world()), and b the point's distance
// along the camera's ray. The four buffer pixels around a screen pixel whose distance is the
// screen's depth there (within 5 cm + 2%) give its motion, bilinearly weighted; where none
// does, the point is taken to have stood still. The buffer can be smaller than the
// screen (its divisor), and half-float holds the motion to a fraction of a pixel.
set_layer_temporal :: proc(z_index: int, weight: f32 = 0.1, motion := -1) {
	assert(scene.temporal < 0 || scene.temporal == z_index, "only one layer can be temporal")
	assert(
		motion < 0 || (motion < z_index && scene.layers[motion].buffer),
		"set_layer_temporal: motion must be a buffer layer below it",
	)
	scene.temporal = z_index
	scene.layers[z_index].temporal = true
	scene.layers[z_index].weight = clamp(weight, 0.01, 1)
	scene.layers[z_index].motion = motion
	for &layer in scene.layers[:z_index] {
		layer.hard = true
	}
}

// The camera jitter of frame `frame` (set_layer_temporal), in virtual units: points of the
// Halton sequence of bases 2 and 3, in turn, each within a pixel of the center
@(private)
temporal_jitter :: proc(frame: int, scale: f32) -> Vector2 {
	halton :: proc(i, base: int) -> f32 {
		f, r := f32(1), f32(0)
		for i := i; i > 0; i /= base {
			f /= f32(base)
			r += f * f32(i % base)
		}
		return r
	}
	i := frame % 8 + 1
	return (Vector2{halton(i, 2), halton(i, 3)} - 0.5) / scale
}

// The tone map's exposure (set_layer_tone_map): what linear light is multiplied by before
// the curve, e.g. lower when more lights are on, to keep a scene about as bright
set_exposure :: proc(exposure: f32) {
	if scene.tone_map >= 0 {
		scene.layers[scene.tone_map].exposure = exposure
	}
}

// The image a buffer layer was drawn into this frame (see vfx.layer_sample), or, for
// z_index + vfx.LAYER_HISTORY, the one it was drawn into in the previous frame
// (vfx.layer_history)
@(private)
layer_texture :: proc(z_index: int) -> Texture {
	if z_index >= vfx.LAYER_HISTORY {
		return scene.layers[z_index - vfx.LAYER_HISTORY].previous.texture
	}
	return scene.layers[z_index].image.texture
}

// Renders the out-of-focus and buffer layers into their images. Runs before the frame is
// drawn, as render textures can't be used inside the scene's camera mode.
@(private)
render_layer_images :: proc(camera: Camera2D) {
	for &layer, z in scene.layers {
		if (layer.divisor <= 1 && layer.samples <= 1 && !layer.buffer) ||
		   layer.bloom ||
		   layer.tone_map ||
		   layer.temporal {
			continue
		}
		// A layer with nothing visible would only add a cleared image
		layer.empty = true
		for id in layer.entity_ids {
			if e := &scene.entities[id]; e.visible && !e.culled {
				layer.empty = false
				break
			}
		}
		if layer.empty && (!layer.buffer || layer.cleared) && !layer.history {
			continue // a buffer that is read must at least be cleared
		}
		div := f32(max(layer.divisor, 1))
		w := i32(math.ceil(engine.width * engine.viewport.scale / div))
		h := i32(math.ceil(engine.height * engine.viewport.scale / div))
		if layer.history {
			// Last frame's image becomes the previous one, and the previous one is drawn over
			layer.image, layer.previous = layer.previous, layer.image
			if layer.previous.id == 0 ||
			   layer.previous.texture.width != w ||
			   layer.previous.texture.height != h {
				if layer.previous.id != 0 {
					gfx_unload_target(layer.previous)
				}
				layer.previous = load_layer_target(&layer, w, h)
				gfx_begin_target(layer.previous)
				gfx_clear({0, 0, 0, 0})
				gfx_end_target()
			}
		}
		if layer.image.id == 0 ||
		   layer.image.texture.width != w ||
		   layer.image.texture.height != h {
			if layer.image.id != 0 {
				gfx_unload_target(layer.image)
			}
			layer.image = load_layer_target(&layer, w, h)
		}
		target := layer.image
		if layer.samples > 1 && !layer.empty {
			if layer.multi.id == 0 ||
			   layer.multi.texture.width != w ||
			   layer.multi.texture.height != h {
				if layer.multi.id != 0 {
					gfx_unload_target(layer.multi)
				}
				layer.multi = load_layer_target(&layer, w, h, layer.samples)
			}
			target = layer.multi
		}
		gfx_begin_target(target)
		gfx_clear({0, 0, 0, 0})
		layer.cleared = layer.empty
		if layer.empty {
			gfx_end_target()
			continue
		}
		// The scene's camera, shrunk to the image (the image covers the virtual screen)
		small := Camera2D {
			offset = (camera.offset - engine.viewport.offset) / div,
			zoom   = camera.zoom / div,
		}
		gfx_begin_mode2d(small)
		engine.px_factor, engine.hard_edges = div, layer.hard
		begin_batching(&scene_batcher)
		batch_layer(&scene_batcher, z)
		flush_batches()
		engine.px_factor, engine.hard_edges = 1, false
		gfx_end_mode2d()
		gfx_end_target()
		if target.id != layer.image.id {
			gfx_resolve_target(target, layer.image)
		}
		if layer.soften > 0 {
			soften_image(&layer)
		}
	}
}

// Blurs a layer's small image (a separable Gaussian blur over ±4 texels, see SOFTEN_SHADER):
// across into its scratch image, then down back into it
@(private)
soften_image :: proc(layer: ^Layer) {
	w, h := layer.image.texture.width, layer.image.texture.height
	if layer.scratch.id == 0 ||
	   layer.scratch.texture.width != w ||
	   layer.scratch.texture.height != h {
		if layer.scratch.id != 0 {
			gfx_unload_target(layer.scratch)
		}
		layer.scratch = load_layer_target(layer, w, h)
	}
	// The Gaussian's weights at 0..4 texels, normalized over -4..4
	weights: [5]f32
	total: f32
	for &w, i in weights {
		w = math.exp(-f32(i * i) / (2 * layer.soften * layer.soften))
		total += w if i == 0 else 2 * w
	}
	for &w in weights {
		w /= total
	}
	pass :: proc(from, to: RenderTarget, step: [2]f32, weights: [5]f32) {
		gfx_begin_target(to)
		gfx_clear({0, 0, 0, 0})
		gfx_color_blend(false) // replace, not blend over the cleared image
		gfx_begin_image_shader(.Soften, {step = step, weights = weights})
		texture := from.texture
		// Targets are upside down: the flipped source keeps the image the right way up
		w, h := f32(texture.width), f32(texture.height)
		gfx_draw_texture_pro(texture, {0, 0, w, -h}, {0, 0, w, h}, {}, 0, WHITE)
		gfx_end_image_shader()
		gfx_color_blend(true)
		gfx_end_target()
	}
	pass(layer.image, layer.scratch, {1 / f32(w), 0}, weights)
	pass(layer.scratch, layer.image, {0, 1 / f32(h)}, weights)
}

// A bloom layer (set_layer_bloom), drawn in the scene's camera mode: leaves it to copy the
// screen and make the small blurred image of its bright parts (see BLOOM_SHADER), then adds
// that over the screen
@(private)
draw_bloom :: proc(layer: ^Layer, camera: Camera2D) {
	vp := engine.viewport
	w, h := i32(engine.width * vp.scale), i32(engine.height * vp.scale)
	if layer.capture.id == 0 ||
	   layer.capture.texture.width != w ||
	   layer.capture.texture.height != h {
		if layer.capture.id != 0 {
			gfx_unload_target(layer.capture)
		}
		layer.capture = gfx_load_target(w, h, gfx_screen_float())
	}
	div := f32(layer.divisor)
	sw, sh := i32(math.ceil(f32(w) / div)), i32(math.ceil(f32(h) / div))
	if layer.image.id == 0 || layer.image.texture.width != sw || layer.image.texture.height != sh {
		if layer.image.id != 0 {
			gfx_unload_target(layer.image)
		}
		layer.image = load_layer_target(layer, sw, sh)
	}
	gfx_end_mode2d()
	gfx_end_scissor()
	gfx_flush()
	// The screen so far (its rows count up from the bottom, as a target's do)
	_, render_h := gfx_render_size()
	x0, y0 := i32(vp.offset.x), render_h - i32(vp.offset.y) - h
	gfx_copy_screen(layer.capture, x0, y0, w, h)
	// Its bright parts, shrunk, then blurred
	gfx_begin_target(layer.image)
	gfx_color_blend(false) // replace
	gfx_begin_image_shader(
		.Bloom,
		{step = {div / 4 / f32(w), div / 4 / f32(h)}, threshold = layer.threshold},
	)
	source := Rectangle{0, 0, f32(w), -f32(h)} // targets are upside down
	gfx_draw_texture_pro(layer.capture.texture, source, {0, 0, f32(sw), f32(sh)}, {}, 0, WHITE)
	gfx_end_image_shader()
	gfx_color_blend(true)
	gfx_end_target()
	if layer.soften > 0 {
		soften_image(layer)
	}
	// Back to the scene, and added over it
	gfx_begin_scissor(x0, i32(vp.offset.y), w, h)
	gfx_begin_mode2d(camera)
	k := u8(clamp(layer.opacity, 0, 1) * 255)
	gfx_begin_blend(.Additive)
	texture := layer.image.texture
	gfx_draw_texture_pro(
		texture,
		{0, 0, f32(texture.width), -f32(texture.height)},
		{0, 0, engine.width, engine.height},
		{},
		0,
		{255, 255, 255, k},
	)
	gfx_end_blend(.Additive)
	gpu_timer.dirty = true
}

// A tone map layer (set_layer_tone_map), drawn in the scene's camera mode: copies the screen
// so far and draws it back over itself through TONE_MAP_SHADER; or draws `source` instead,
// an image of the screen so far (a temporal layer's result, draw_temporal)
@(private)
draw_tone_map :: proc(layer: ^Layer, camera: Camera2D, source: Texture = {}) {
	vp := engine.viewport
	w, h := i32(engine.width * vp.scale), i32(engine.height * vp.scale)
	gfx_end_mode2d()
	gfx_end_scissor()
	gfx_flush()
	_, render_h := gfx_render_size()
	x0, y0 := i32(vp.offset.x), render_h - i32(vp.offset.y) - h
	texture := source
	if texture.id == 0 {
		if layer.capture.id == 0 ||
		   layer.capture.texture.width != w ||
		   layer.capture.texture.height != h {
			if layer.capture.id != 0 {
				gfx_unload_target(layer.capture)
			}
			layer.capture = gfx_load_target(w, h, true)
		}
		gfx_copy_screen(layer.capture, x0, y0, w, h)
		texture = layer.capture.texture
	}
	gfx_begin_scissor(x0, i32(vp.offset.y), w, h)
	gfx_begin_mode2d(camera)
	gfx_color_blend(false) // replace
	gfx_begin_image_shader(.ToneMap, {exposure = layer.exposure, history = agx_table().id})
	gfx_draw_texture_pro(
		texture,
		{0, 0, f32(texture.width), -f32(texture.height)}, // targets are upside down
		{0, 0, engine.width, engine.height},
		{},
		0,
		WHITE,
	)
	gfx_end_image_shader()
	gfx_color_blend(true)
	gpu_timer.dirty = true
}

// A temporal layer (set_layer_temporal), drawn in the scene's camera mode: blends the screen
// so far with the history into the history's other image (TEMPORAL_SHADER), which becomes
// the history, and draws that back over the screen (with `draw_back`; else a tone map
// right after it reads it)
@(private)
draw_temporal :: proc(layer: ^Layer, camera: Camera2D, draw_back: bool) {
	vp := engine.viewport
	w, h := i32(engine.width * vp.scale), i32(engine.height * vp.scale)
	// Last frame's result becomes the history, and is drawn over; none at first or after the
	// window changed size
	layer.image, layer.previous = layer.previous, layer.image
	fresh := false
	for target in ([2]^RenderTarget{&layer.image, &layer.previous}) {
		if target.id == 0 || target.texture.width != w || target.texture.height != h {
			if target.id != 0 {
				gfx_unload_target(target^)
			}
			target^ = gfx_load_target(w, h, gfx_screen_float())
			fresh = true
		}
	}
	gfx_end_mode2d()
	gfx_end_scissor()
	gfx_flush()
	_, render_h := gfx_render_size()
	x0, y0 := i32(vp.offset.x), render_h - i32(vp.offset.y) - h
	gfx_begin_target(layer.image)
	gfx_color_blend(false) // replace
	gfx_begin_image_shader(
		.Temporal,
		{
			jitter = engine.jitter,
			previous = engine.last_jitter,
			weight = 1 if fresh || !engine.previous_set else layer.weight,
			camera = layer.camera,
			origin = {f32(x0), f32(y0)},
			scale = vp.scale,
			history = layer.previous.texture.id,
			depth = gfx_screen_depth(),
			motion = layer_texture(layer.motion).id if layer.motion >= 0 else 0,
		},
	)
	// The shader reads the screen itself, from `origin` on (TEMPORAL_SHADER)
	source := Rectangle{0, 0, f32(w), -f32(h)} // targets are upside down
	gfx_draw_texture_pro(gfx_screen_texture(), source, {0, 0, f32(w), f32(h)}, {}, 0, WHITE)
	gfx_end_image_shader()
	gfx_end_target()
	// Back to the screen
	gfx_begin_scissor(x0, i32(vp.offset.y), w, h)
	gfx_begin_mode2d(camera)
	if draw_back {
		texture := layer.image.texture
		gfx_draw_texture_pro(texture, source, {0, 0, engine.width, engine.height}, {}, 0, WHITE)
	}
	gfx_color_blend(true)
	gpu_timer.dirty = true
}

// Lays an out-of-focus layer's image over the virtual screen
@(private)
draw_layer_image :: proc(layer: ^Layer) {
	texture := layer.image.texture
	source := Rectangle{0, 0, f32(texture.width), -f32(texture.height)} // targets are upside down
	k := u8(clamp(layer.opacity, 0, 1) * 255)
	gfx_begin_blend(.Premultiplied)
	gfx_draw_texture_pro(texture, source, {0, 0, engine.width, engine.height}, {}, 0, {k, k, k, k})
	gfx_end_blend(.Premultiplied)
	gpu_timer.dirty = true
}

SpawnOptions :: struct {
	z_index:  int,
	pad:      f32,
	lifetime: f32,
	blend:    BlendMode,
	rotation: f32,
	// Render the look once into a texture and redraw that, re-rendering when the window
	// scale or a param changes. For still, expensive looks; ignored if the look reads time()
	// or age().
	cache:    bool,
}

// Adds an entity whose appearance is the shader compiled from `look`.
add_entity :: proc(
	look: vfx.Expr,
	pos, size: Vector2,
	opts := SpawnOptions{},
	loc := #caller_location,
) -> int {
	id := add_drawable(make_material(look, loc), pos, size, opts.z_index)
	e := get_entity(id)
	e.pad = opts.pad
	e.lifetime = opts.lifetime
	e.blend = opts.blend
	e.rotation = opts.rotation
	e.cache.enabled =
		opts.cache && !shader_cache.entries[e.drawable.(Material).shader].program.animated
	return id
}

add_text :: proc(
	text: string,
	pos: Vector2,
	font_size: f32,
	color: Color,
	z_index := 0,
	align := TextAlign.Left,
	cell: f32 = 0, // > 0: each character centered in a cell this wide, for columns of text
) -> int {
	t := Text {
		text      = strings.clone(text),
		font_size = font_size,
		color     = color,
		align     = align,
		cell      = cell,
	}
	return add_drawable(t, pos, {}, z_index)
}

set_text :: proc(id: int, text: string) {
	t := &get_entity(id).drawable.(Text)
	if t.text != text {
		delete(t.text)
		t.text = strings.clone(text)
	}
}

set_text_color :: proc(id: int, color: Color) {
	(&get_entity(id).drawable.(Text)).color = color
}

@(private)
add_drawable :: proc(drawable: Drawable, pos, size: Vector2, z_index: int) -> int {
	assert(
		z_index >= 0 && z_index < len(scene.layers),
		fmt.tprintf("Invalid layer index: %d", z_index),
	)
	id := scene.next_id
	scene.next_id += 1
	layer := &scene.layers[z_index]
	scene.entities[id] = Entity {
		id         = id,
		pos        = pos,
		size       = size,
		z_index    = z_index,
		layer_idx  = len(layer.entity_ids),
		visible    = true,
		drawable   = drawable,
		spawn_time = engine.time,
	}
	append(&layer.entity_ids, id)
	return id
}

get_entity :: proc(id: int) -> ^Entity {
	e, ok := &scene.entities[id]
	assert(ok, fmt.tprintf("Unknown entity: %d", id))
	return e
}

entity_exists :: proc(id: int) -> bool {
	return id in scene.entities
}

set_collider :: proc(id: int, collider: Collider) {
	get_entity(id).collider = collider
}

remove_entity :: proc(id: int) {
	e, ok := scene.entities[id]
	if !ok {
		return
	}
	// Swap-remove from the layer, fixing up the moved entity's index.
	layer := &scene.layers[e.z_index]
	last_id := layer.entity_ids[len(layer.entity_ids) - 1]
	layer.entity_ids[e.layer_idx] = last_id
	(&scene.entities[last_id]).layer_idx = e.layer_idx
	pop(&layer.entity_ids)

	switch d in e.drawable {
	case Material:
		delete_material(d)
	case Text:
		delete(d.text)
	}
	if e.cache.texture.id != 0 {
		gfx_unload_target(e.cache.texture)
	}
	delete_key(&scene.entities, id)
	delete_key(&scene.bounds, id)
	clear_records_3d(id)
}

clear_scene :: proc() {
	for &layer in scene.layers {
		for len(layer.entity_ids) > 0 {
			remove_entity(layer.entity_ids[0])
		}
	}
}

@(private)
remove_expired_entities :: proc() {
	expired := make([dynamic]int, context.temp_allocator)
	for id, e in scene.entities {
		if e.lifetime > 0 && engine.time - e.spawn_time >= f64(e.lifetime) {
			append(&expired, id)
		}
	}
	for id in expired {
		remove_entity(id)
	}
}

@(private)
render_entities :: proc(camera: Camera2D) {
	begin_batching(&scene_batcher)
	engine.hard_edges = scene.temporal >= 0 // until the temporal layer
	for &layer, z in scene.layers {
		switch {
		case layer.buffer:
		// Only read by looks
		case layer.picture:
			// Covers the whole screen, as an image layer does
			flush_batches()
			draw_layer_picture(&layer)
			begin_batching(&scene_batcher)
		case layer.temporal:
			// Works on the screen as drawn so far; a tone map right after it reads its result
			// instead of the screen
			flush_batches()
			engine.hard_edges = false
			draw_temporal(&layer, camera, scene.tone_map != z + 1)
			begin_batching(&scene_batcher)
		case layer.bloom:
			// Works on the screen as drawn so far
			flush_batches()
			draw_bloom(&layer, camera)
			begin_batching(&scene_batcher)
		case layer.tone_map:
			// The same
			flush_batches()
			source: Texture
			if scene.temporal >= 0 && scene.temporal == z - 1 {
				source = scene.layers[z - 1].image.texture
			}
			draw_tone_map(&layer, camera, source)
			begin_batching(&scene_batcher)
		case layer.divisor > 1 || layer.samples > 1:
			// Drawn before the frame (render_layer_images); it covers the whole screen, so
			// nothing drawn after it could join a group before it anyway
			if layer.image.id != 0 && !layer.empty {
				flush_batches()
				draw_layer_image(&layer)
				begin_batching(&scene_batcher)
			}
		case:
			batch_layer(&scene_batcher, z)
		}
	}
	flush_batches()
	engine.hard_edges = false
}

// Draws what was batched since begin_batching.
@(private)
flush_batches :: proc() {
	{
		profile_scope("batch")
		emit_batches(&scene_batcher, &scene_draws)
	}
	submit_draws(&scene_draws)
}

// Adds a layer's visible entities to the batcher, in the layer's order.
@(private)
batch_layer :: proc(b: ^Batcher, z: int) {
	profile_scope("batch")
	layer := &scene.layers[z]
	b.camera = layer.camera
	b.depth = layer.depth
	ids := layer.entity_ids[:]
	if layer.y_sorted {
		ids = slice.clone(ids, context.temp_allocator)
		slice.sort_by(ids, proc(a, b: int) -> bool {
			ea, eb := &scene.entities[a], &scene.entities[b]
			return ea.pos.y + ea.size.y / 2 < eb.pos.y + eb.size.y / 2
		})
	} else if layer.sorted {
		ids = slice.clone(ids, context.temp_allocator)
		slice.stable_sort_by(
			ids,
			proc(a, b: int) -> bool {return(
					scene.entities[a].sort_key >
					scene.entities[b].sort_key \
				)},
		)
		if layer_any_order(z) {
			// The looks that write depth first: their edges come out right in any order
			// (set_layer_samples, set_layer_temporal), and the rest, back to front, show what
			// lies behind them
			slice.stable_sort_by(
				ids,
				proc(a, b: int) -> bool {return writes_depth(a) && !writes_depth(b)},
			)
		}
	}
	for id in ids {
		e := &scene.entities[id]
		if !e.visible || e.culled {
			continue
		}
		assert(e.drawable != nil, "Entity drawable cannot be nil!")
		batch_entity(b, e)
	}
}

// Whether an entity's look writes depth on a depth layer (vfx.depth with write)
@(private)
writes_depth :: proc(id: int) -> bool {
	m, ok := scene.entities[id].drawable.(Material)
	return ok && shader_cache.entries[m.shader].program.depth == .Write
}

@(private)
draw_text :: proc(e: ^Entity, t: Text) {
	pos, _ := text_rect(e, t)
	gfx_draw_text(t.text, pos, t.font_size, t.font_size / 10, t.color, t.cell)
	gpu_timer.dirty = true
}

// Where a text entity is drawn: its top left corner and size.
@(private)
text_rect :: proc(e: ^Entity, t: Text) -> (pos, dims: Vector2) {
	dims = gfx_measure_text(t.text, t.font_size, t.font_size / 10, t.cell)
	pos = e.pos - {0, dims.y / 2}
	switch t.align {
	case .Left:
	case .Center:
		pos.x -= dims.x / 2
	case .Right:
		pos.x -= dims.x
	}
	return
}
