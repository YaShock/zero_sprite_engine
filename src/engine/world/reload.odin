// E8 (2026-12-24): the live scene. A program calls watch once a frame, before frame_begin; when
// the scene file, or a house, inside or surface file it was read from, is saved, the world is made again
// from it in place (reload). Its look and fog alone are taken over without that. A file with a mistake
// leaves the world as it was. (Fires watch their own files: fire.odin.)
//
// Everything a program holds of the world (ids, what was made on w.frame) is gone after a reload.
package world

import "core:fmt"
import "core:os"
import "core:time"
import "scene"
import vk "vendor:vulkan"

Watch :: struct {
	stamps: [dynamic]time.Time, // of w.s.reads
	at:     int, // the file looked at next: one each 50 ms, so no frame pays for all
	last:   time.Time,
}

Watch_Result :: enum {
	Nothing,
	Look, // the look or the fog changed
	Changed, // a file the world is made of: reload
}

watch_start :: proc(w: ^World, wt: ^Watch) {
	clear(&wt.stamps)
	for r in w.s.reads {
		append(&wt.stamps, r.saved)
	}
	wt.at = 0
}

watch :: proc(w: ^World, wt: ^Watch) -> Watch_Result {
	if len(wt.stamps) == 0 || time.since(wt.last) < 50 * time.Millisecond do return .Nothing
	wt.last = time.now()
	i := wt.at
	wt.at = (i + 1) % len(wt.stamps)
	st, err := os.modification_time_by_path(w.s.reads[i].path)
	if err != nil || st == wt.stamps[i] do return .Nothing // (gone for a moment: some editors save by replacing)
	wt.stamps[i] = st
	if i > 0 do return .Changed // (reads[0] is the scene file)
	data, derr := os.read_entire_file(w.s.path, context.temp_allocator)
	if derr != nil do return .Changed
	if sum := scene.rest_sum(data); sum == 0 || sum != w.s.rest do return .Changed
	if look, fog, ok := scene.look_read(w.s.path); ok {
		set_look(w, look)
		set_fog(w, fog)
	}
	return .Look
}

// The world made again from its files. What was set while it ran stays: the upscaler, the moon off,
// the GI switch, the far pictures, day or night. Returns what is wrong if it can't be (temp allocator), the world then untouched.
reload :: proc(w: ^World) -> (problem: string) {
	for r in w.s.reads do if problem = scene.json_error(r.path); problem != "" do return
	path := w.s.path
	s, ok := scene.load(path)
	if !ok do return fmt.tprintf("%s: cannot be loaded (the console says why)", path)
	if over := scene.over_limits(&s); over != "" do return fmt.tprintf("%s: %s", path, over)
	g := w.g
	pictures := w.pictures.on || len(w.pictures.kinds) == 0
	mode, sharpness, scale, moon_off := w.up.mode, w.up.sharpness, w.scale, w.moon_off
	linked, day, hooks := w.linked, w.day, w.hooks
	screen := w.screen if w.screen.users > 1 else nil // (another world's too: kept)
	gi_on, gi_switched := w.gi_on, w.gi_on != w.gi_at_open
	vk.DeviceWaitIdle(g.device)
	close(w)
	w^ = {
		linked = linked,
		day    = day,
		screen = screen,
		hooks  = hooks,
	}
	open_scene(w, g, path, s, moon_off)
	w.up.mode, w.up.sharpness, w.scale = mode, sharpness, scale
	if gi_switched do gi_set(w, gi_on)
	if !pictures do pictures_set(w, false)
	return ""
}
