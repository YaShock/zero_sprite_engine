package main

// NME_LOOKS=on (TOWN=<...> looks): the engine's looks in the world. The editor's shapes_3d look
// (a twisted, perforated column with a ring melted onto it), sphere traced per pixel along the
// rays of the world's camera, stands where three rays from the first view meet the world, its
// center on the surface: the engine draws it over the world's picture (eng.LOOKS_LAYER), behind
// the world's depth (nw.share_depth), so the half of it inside what it stands on is hidden.

import zse "../../engine"
import fx "../../engine/vfx"
import nw "../../engine/world"
import eng "../../engine/world/gpu"
import "core:math/linalg"

LOOK_SCALE :: 1.2 // m a unit of the shape (it spans about two)
LOOK_REACH :: 1.3 * LOOK_SCALE // m from its center: the sphere round it
LOOK_BASE :: zse.Color{208, 138, 72, 255}
LOOK_VEIN :: zse.Color{58, 106, 208, 255}

// Places the looks where rays from `eye` round `forward` meet the world (once, before the
// first frame is drawn)
looks_place :: proc(wd: ^nw.World, eye, forward: [3]f32) {
	nw.share_depth(wd, true)
	zse.set_layer_sorted(eng.LOOKS_LAYER, true)
	right := linalg.normalize(linalg.cross(forward, [3]f32{0, 1, 0}))
	for a in ([3]f32{-0.3, 0, 0.3}) {
		dir := linalg.normalize(forward + right * a + {0, -0.12, 0})
		hit := nw.ray(wd, eye, dir, 300)
		if !hit.ok do continue
		at := eye + dir * hit.t
		id := zse.add_entity(shape_look(at), {}, {1, 1}, {z_index = eng.LOOKS_LAYER})
		corners := zse.sphere_corners(at, LOOK_REACH)
		zse.set_bounds(id, corners[:], at)
	}
}

// The shape at `center` (world meters), turning, lit from `light` (a unit vector)
@(private = "file")
shape_look :: proc(center: [3]f32) -> fx.Expr {
	origin := fx.div(
		fx.sub(fx.camera_origin(), [4]f32{center.x, center.y, center.z, 0}),
		LOOK_SCALE,
	)
	dir := fx.camera_dir()
	pix := fx.camera_pixel()
	p := fx.rotate_y(fx.point3(), fx.mul(fx.time(), 0.6))
	box := fx.sd_box3(
		fx.rotate_y(p, fx.mul(fx.swizzle(p, "y"), 1.5)),
		[4]f32{0.32, 0.85, 0.32, 0},
		0.06,
	)
	column := fx.smooth_subtract(box, fx.sd_sphere(fx.repeat3(p, 0.3), 0.1), 0.03)
	ring := fx.sd_torus(fx.rotate_x(p, 1.1), 0.62, 0.12)
	body := fx.add(
		fx.smooth_union(column, ring, 0.15),
		fx.mul(fx.sub(fx.fbm(fx.mul(p, 5), 3), 0.5), 0.06),
	)
	shape := fx.mul(body, 0.6) // (bending and bumps stretch distances: no step may pass the surface)
	hit := fx.march(shape, origin, dir, 1.5, pix, 80)
	t := fx.swizzle(hit, "x")
	pos := fx.add(origin, fx.mul(dir, t))
	n := fx.shape_normal(shape, pos)
	light := [4]f32{0.55, 0.65, -0.52, 0}
	shadow := fx.shape_shadow(shape, fx.add(pos, fx.mul(n, 0.01)), light, 10, 1.5, 3, 32)
	diffuse := fx.mul(fx.saturate(fx.dot(n, light)), shadow)
	occlusion := fx.shape_occlusion(body, pos, n, 0.25)
	tint := fx.smoothstep(0.45, 0.62, fx.fbm(fx.mul(pos, 3), 4))
	color := fx.shade(
		fx.mix(LOOK_BASE, LOOK_VEIN, tint),
		fx.mul(fx.add(0.12, fx.mul(diffuse, 0.88)), fx.add(0.35, fx.mul(occlusion, 0.65))),
	)
	// the distance in meters along the world camera's ray, for the depth test against the world
	return fx.depth(color, fx.mul(t, LOOK_SCALE), fx.swizzle(hit, "y"))
}
