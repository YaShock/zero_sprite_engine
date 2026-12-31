// 2026-12-31 (the user: "Vsync enabled, with minimum input lag", for a TV of 60 Hz): Vsync with a late start (NME_VSYNC=late).
//
// Plain Vsync draws as early as it can, and finished pictures wait in a row for the screen: the input in them is two or three refreshes old.
// NME began a frame only once the last one was on the screen, and then as late as it could to be ready for the next refresh
// (VK_KHR_present_wait). Since the world draws on the engine's device, the engine presents, and it has no late start yet:
// NME_VSYNC=late is plain Vsync, and `step` stays 0 (the clock takes the time measured). Bringing it back means the engine's
// present waiting for the picture before the next frame (docs/3D_TRANSITION.md, "Merging NME").
package gpu

import "core:math"
import "vendor:glfw"

Pace :: struct {
	late:      bool,
	can:       bool, // the driver tells when a picture is shown (never, for now)
	refresh:   f64, // s, from the screen's own number
	every:     int, // refreshes a frame
	began:     f64, // when the frame's input was read
	submitted: f64,
	step:      f64, // s: from the last picture to this one, whole refreshes (0: not known)
	lag:       f64, // s: from the input to the screen, smoothed
}

@(private)
pace_open :: proc(g: ^Gpu) {
	p := &g.pace
	hz := f64(glfw.GetVideoMode(glfw.GetPrimaryMonitor()).refresh_rate)
	if hz < 20 do hz = 60
	p.refresh, p.every = 1 / hz, max(int(math.round(hz / 60)), 1)
}
