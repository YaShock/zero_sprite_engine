// The world's depth for the engine's looks over it (step 4 of "Merging NME", docs/3D_TRANSITION.md):
// each frame the world gives the engine its camera (draw: gpu.set_camera, camera slot 0) and, when
// a program asks (share_depth), the distance to what each pixel of the frame shows
// (picture_distance.slang, from the view's hits), which the engine writes as the picture layer's
// depth (gpu.picture_distance). Looks on gpu.LOOKS_LAYER that write their depth (vfx.depth) then
// hide behind the world and the world behind them.
package world

import eng ".."
import "gpu"

// Whether the world shares its distances with the engine every frame (a pass over the frame
// and a copy of 4 bytes a pixel)
share_depth :: proc(w: ^World, on: bool) {
	w.depth_shared = on
	if !on || w.distance_pass.pipeline != 0 do return
	f := w.frame.extent
	w.distance = screen_image(
		w,
		.Distance,
		f.width,
		f.height,
		.R32_SFLOAT,
		{.STORAGE, .TRANSFER_SRC},
	)
	w.distance_pass = gpu.compute_create(
		"picture_distance",
		[]eng.Binding{&w.vis, &w.distance},
		16,
	)
}

@(private)
depth_frame :: proc(w: ^World, view: [2]u32) {
	if !w.depth_shared || w.distance_pass.pipeline == 0 do return
	size := [4]u32{view.x, view.y, w.distance.extent.width, w.distance.extent.height}
	eng.compute_run(&w.distance_pass, size.z, size.w, &size)
	gpu.picture_distance(w.g, &w.distance)
}
