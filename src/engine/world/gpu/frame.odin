// The world's frame on the engine's (eng.begin_frame, eng.end_frame): its input and its text, its
// picture shown on the engine's picture layer, and the camera for the engine's looks over it.
//
// The clock is the engine's scene time (eng.time), the passes' times are eng.pass_times and
// eng.passes_ms. Settings come from env vars:
//   NME_SHOT=file.png NME_SHOT_FRAMES=30   save one frame and quit
package gpu

import eng "../.."
import "core:strconv"

// Starts a frame (eng.begin_frame), times its passes and reads the input. `target` is the image
// the frame's passes write (discarded: they write all of it). Returns false when the window
// should close (or Esc, or the engine's benchmark is over).
frame_begin :: proc(g: ^Gpu, target: ^eng.Image) -> bool {
	if eng.key_down(.ESCAPE) do return false
	if _, ok := eng.begin_frame(); !ok do return false
	eng.profile_begin("update") // (the world's work for the frame, until frame_end, as a game's update)
	eng.time_passes()
	input_frame(g)
	texts_hide(g)
	g.distance = nil
	frame_target(target)
	return true
}

// Another target for the frame begun (a portal's other world): give it to frame_end too
frame_target :: proc(target: ^eng.Image) {
	eng.image_barrier(
		eng.frame_commands(),
		target.image,
		.UNDEFINED,
		.GENERAL,
		{.BLIT},
		{},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
	)
}

// Ends a frame: shows `target` on the engine's picture layer (eng.show_picture; eng.image_save
// may save it then), and the engine draws its layers and shows the frame (eng.end_frame)
frame_end :: proc(g: ^Gpu, target: ^eng.Image) {
	eng.show_picture(PICTURE_LAYER, target, i32(g.extent.width), i32(g.extent.height), g.distance)
	eng.profile_end()
	eng.end_frame()
}

// Shares the frame's distances with the engine (frame_end gives them to the picture layer): `d`
// is an R32_SFLOAT image of the frame's size, in GENERAL layout, written by the frame's passes:
// per pixel the distance along the camera's ray to what the picture shows, 1e30 where nothing.
// Then the engine's looks on LOOKS_LAYER hide behind the world.
picture_distance :: proc(g: ^Gpu, d: ^eng.Image) {
	g.distance = d
}

// The world's camera, for the engine's looks over it (camera slot 0): at `eye`, an orthonormal
// frame, and `focal` as the world's (1 / tan of half the view's height), centered on the frame
set_camera :: proc(g: ^Gpu, eye, forward, right, up: [3]f32, focal: f32) {
	w, h := f32(g.extent.width), f32(g.extent.height)
	eng.set_camera(
		0,
		{
			pos = eye,
			right = right,
			up = up,
			fwd = forward,
			focal = focal * h / 2,
			center = {w / 2, h / 2},
		},
	)
}

// Shot settings from NME_SHOT / NME_SHOT_FRAMES: returns the path once the frame
// count is reached, else "".
shot_due :: proc(frame: int) -> string {
	path := env("NME_SHOT")
	if path == "" do return ""
	n := 30
	if v, ok := strconv.parse_int(env("NME_SHOT_FRAMES")); ok do n = v
	return path if frame + 1 >= n else ""
}
