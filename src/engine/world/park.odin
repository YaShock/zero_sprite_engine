// Several worlds open at once, one of them drawn (a portal's two sides): park the one left, resume the other.
package world

import shade "shade"

// What sky_build leaves for the whole program (one world's): kept while another world is drawn
Sky_Kept :: struct {
	moon:      bool,
	moon_even: f32,
	tint:      [3]f32,
	real:      shade.Sky_Map,
	real_ok:   bool,
	la_anchor: f32,
}

park :: proc(w: ^World) {
	if w.sky_kept == nil do w.sky_kept = new(Sky_Kept)
	w.sky_kept^ = {
		sky_moon,
		night_moon_even,
		night_light_tint,
		night_real,
		night_real_ok,
		night_la_anchor,
	}
}

resume :: proc(w: ^World) {
	k := w.sky_kept
	if k == nil do return
	sky_moon, night_moon_even, night_light_tint, night_real, night_real_ok, night_la_anchor =
		k.moon, k.moon_even, k.tint, k.real, k.real_ok, k.la_anchor
	w.up.frame = 0 // (the upscaler's picture of when one was last here)
}
