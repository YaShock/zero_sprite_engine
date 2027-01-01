// 2026-12-25 (the user: "Share the buffers"): the buffers and images of the screen's size (what each pixel shows,
// its light, the picture, the upscaler's memory), one set for all worlds open: only the one drawn uses them. The
// first world makes each as it needs it, the others take the same; the last one closed frees them. A world made with
// `screen` set to another's shares its set (the town's portals); else it has its own. What they remember from frame to
// frame is the upscaler's alone, and it starts afresh when a world is taken up again (portal.odin's resume).
package world

import eng "gpu"
import vk "vendor:vulkan"

SCREEN_PIXEL :: 135 // bytes a pixel of the window takes in all of these (measured 2026-12-28)
CARD_LATER :: 200e6 // bytes the rest takes after the bricks: the tables, the shadows' tiles, a land

Screen_Slot :: enum {
	Frame,
	Hdr,
	Low,
	Ids,
	Depth,
	Fires,
	Note_0,
	Note_1,
	Info,
	State_0,
	State_1,
	Built_0,
	Built_1,
	Distance, // images
	Vis,
	Faces,
	Glass_List,
	Tile_Lists,
	Light_Mask,
	Lights_Half,
	Light_Edges,
	Edges,
	Eye_Tmp, // buffers
}

Screen :: struct {
	users:       int,
	images:      [Screen_Slot]eng.Image,
	buffers:     [Screen_Slot]eng.Buffer,
	old_images:  [dynamic]eng.Image, // grown out of, but a world open may still use them
	old_buffers: [dynamic]eng.Buffer,
}

@(private)
screen_open :: proc(w: ^World) {
	if w.screen == nil do w.screen = new(Screen)
	w.screen.users += 1
}

@(private)
screen_close :: proc(w: ^World) {
	sc := w.screen
	w.screen = nil
	sc.users -= 1
	if sc.users > 0 do return
	for &i in sc.images do if i.image != 0 do eng.image_destroy(w.g, &i)
	for &b in sc.buffers do if b.buffer != 0 do eng.buffer_destroy(w.g, &b)
	for &i in sc.old_images do eng.image_destroy(w.g, &i)
	for &b in sc.old_buffers do eng.buffer_destroy(w.g, &b)
	delete(sc.old_images)
	delete(sc.old_buffers)
	free(sc)
}

@(private)
screen_image :: proc(
	w: ^World,
	slot: Screen_Slot,
	x, y: u32,
	format: vk.Format,
	usage: vk.ImageUsageFlags,
	general := true,
) -> eng.Image {
	i := &w.screen.images[slot]
	if i.image != 0 {
		if i.extent == {x, y} do return i^
		append(&w.screen.old_images, i^)
	}
	i^ = eng.image_create(w.g, x, y, format, usage)
	if general do eng.image_general(w.g, i)
	return i^
}

@(private)
screen_buffer :: proc(
	w: ^World,
	slot: Screen_Slot,
	size: int,
	usage: vk.BufferUsageFlags,
) -> eng.Buffer {
	b := &w.screen.buffers[slot]
	if b.buffer != 0 {
		if b.size >= size do return b^
		append(&w.screen.old_buffers, b^)
	}
	b^ = eng.buffer_create(w.g, size, usage)
	return b^
}
