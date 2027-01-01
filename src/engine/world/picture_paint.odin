// What an object's pictures show is painted by the surfaces' own code (shaders/scene_faces*.slang), run once for each picture at making:
// joints, moss, grain and relief come out as they do close up, for any surface there is or will be. (2026-12-27: with each material's
// base colour alone stone was up to 39% too light, brick and timber up to 22%.) Glass and plain materials keep scene/pictures.odin's.
package world

import "core:math/linalg"
import "core:sync"
import eng "gpu"
import "scene"

@(private = "file")
AWAY :: 8000 // m: the camera so far off that its rays are as good as parallel (1 cm over a house, put back onto the surface)
@(private = "file")
PIXELS :: scene.PICTURE_FINE_SIDE * scene.PICTURE_FINE_SIDE

Picture_Painter :: struct {
	w:      ^World,
	inst:   scene.Instance,
	number: u32, // the instance's
	desks:  [scene.PICTURE_THREADS]Picture_Desk, // one a thread, opened when it first paints
	lock:   sync.Mutex, // the graphics card is one
}
Picture_Desk :: struct {
	vis, faces, list:       eng.Buffer,
	faces_pass, stone_pass: eng.Compute,
	look_pass:              eng.Compute, // (the world's has looks)
}

@(private)
desk_open :: proc(w: ^World, p: ^Picture_Desk) {
	g, gs := w.g, &w.gs
	p.vis = eng.buffer_create(g, PIXELS * 16, {.STORAGE_BUFFER}, host = true, cached = true)
	p.faces = eng.buffer_create(g, PIXELS * 16, {.STORAGE_BUFFER}, host = true, cached = true)
	p.list = eng.buffer_create(g, (8 + PIXELS) * 4, {.STORAGE_BUFFER}, host = true, cached = true)
	reads := []eng.Binding {
		&p.vis,
		&gs.materials,
		eng.Table{&w.bricks.top, &w.gs.instances},
		eng.Texels{&gs.shapes, .R32G32B32A32_UINT},
		&p.faces,
		eng.Texels{&gs.planes, .R32G32B32A32_SFLOAT},
		&p.list,
	}
	p.faces_pass = eng.compute_create(g, "scene_faces", reads, size_of(Push))
	if w.stone_pass.pipeline != 0 do p.stone_pass = eng.compute_create(g, "scene_faces_stone", []eng.Binding{reads[0], reads[1], reads[2], reads[3], reads[4], reads[5], &p.list}, size_of(Push))
	if w.look_pass.pipeline != 0 do p.look_pass = eng.compute_create(g, "scene_faces_look", reads[:6], size_of(Push), w.looks_folder)
}

@(private)
painter_close :: proc(p: ^Picture_Painter) {
	g := p.w.g
	for &k in p.desks do if k.faces_pass.pipeline != 0 {
		eng.compute_destroy(g, &k.faces_pass)
		if k.stone_pass.pipeline != 0 do eng.compute_destroy(g, &k.stone_pass)
		if k.look_pass.pipeline != 0 do eng.compute_destroy(g, &k.look_pass)
		for b in ([]^eng.Buffer{&k.vis, &k.faces, &k.list}) do eng.buffer_destroy(g, b)
	}
}

@(private = "file")
normal_pack :: proc(n: [3]f32) -> u32 { 	// lib/scene.slang's pack_normal and back
	n := n / (abs(n.x) + abs(n.y) + abs(n.z))
	e := n.xy
	if n.z < 0 do e = {(1 - abs(n.y)) * (1 if n.x >= 0 else -1), (1 - abs(n.x)) * (1 if n.y >= 0 else -1)}
	part :: proc(v: f32) -> u32 {return u32(clamp(v * 0.5 + 0.5, 0, 1) * 65535 + 0.5)}
	return part(e.x) | part(e.y) << 16
}
@(private = "file")
normal_unpack :: proc(v: u32) -> [3]f32 {
	e := [2]f32{f32(v & 0xffff), f32(v >> 16)} / 65535 * 2 - 1
	n := [3]f32{e.x, e.y, 1 - abs(e.x) - abs(e.y)}
	if n.z < 0 do n.x, n.y = (1 - abs(e.y)) * (1 if e.x >= 0 else -1), (1 - abs(e.x)) * (1 if e.y >= 0 else -1)
	return linalg.normalize(n)
}

// One picture's rays (scene.Picture_Paint)
@(private)
picture_paint :: proc(
	user: rawptr,
	worker: int,
	proto: ^scene.Prototype,
	v: scene.Picture_Rays,
	out: []scene.Painted,
) {
	p := (^Picture_Painter)(user)
	g := p.w.g
	n := v.w * v.h
	if n > PIXELS do return
	desk := &p.desks[worker]
	if desk.faces_pass.pipeline == 0 {
		sync.mutex_lock(&p.lock)
		desk_open(p.w, desk)
		sync.mutex_unlock(&p.lock)
	}
	mid := v.u * (v.corner.x + f32(v.w) / 2 * v.step) + v.v * (v.corner.y + f32(v.h) / 2 * v.step)
	eye := mid + v.d * AWAY
	focal := f32(AWAY) / (f32(v.h) * v.step / 2)
	turn := p.inst.turn
	push: Push
	push.size_time = {f32(v.w), f32(v.h), 0, 1}
	push.eye.xyz = p.inst.at + turn * eye
	push.forward.xyz, push.forward.w = turn * -v.d, focal
	push.right.xyz, push.up.xyz = turn * v.u, turn * -v.v
	push.sun.xyz = turn * v.sun
	vis, faces := ([^][4]u32)(desk.vis.mapped)[:n], ([^][4]u32)(desk.faces.mapped)[:n]
	for q, i in v.rays {
		faces[i] = 0xffffffff
		if q.shape < 0 {
			vis[i] = 0xffffffff // (the sky)
			continue
		}
		uv :=
			(2 * [2]f32{f32(i % v.w) + 0.5, f32(i / v.w) + 0.5} - {f32(v.w), f32(v.h)}) / f32(v.h)
		way := linalg.normalize(-v.d * focal + v.u * uv.x + v.v * uv.y)
		hit :=
			v.u * (v.corner.x + (f32(i % v.w) + 0.5) * v.step) +
			v.v * (v.corner.y + (f32(i / v.w) + 0.5) * v.step) +
			v.d * (v.back - q.t)
		across := linalg.dot(way, q.n)
		t :=
			linalg.dot(hit - eye, q.n) / across if abs(across) > 0.1 else linalg.dot(hit - eye, way) // (on the surface itself)
		seen := scene.seen_pack(p.number, u32(proto.shapes[q.shape].material), u32(q.shape))
		vis[i] = {transmute(u32)t, seen.x, seen.y, normal_pack(turn * q.n)}
	}
	list := ([^]u32)(desk.list.mapped)
	for k in 0 ..< 8 do list[k] = 0
	sync.mutex_lock(&p.lock)
	eng.compute_once(g, &desk.faces_pass, {u32(v.w + 7) / 8, u32(v.h + 7) / 8, 1}, &push)
	if desk.stone_pass.pipeline != 0 && list[7] > 0 do eng.compute_once(g, &desk.stone_pass, {(list[7] + 63) / 64, 1, 1}, &push)
	if desk.look_pass.pipeline != 0 do eng.compute_once(g, &desk.look_pass, {u32(v.w + 7) / 8, u32(v.h + 7) / 8, 1}, &push)
	sync.mutex_unlock(&p.lock)
	back := linalg.transpose(turn)
	for q, i in v.rays {
		f := faces[i]
		if q.shape < 0 || f == 0xffffffff || f.w >> 16 != 0 do continue // (nothing, a plain material, glass)
		half :: proc(v: u32) -> f32 {return f32(transmute(f16)u16(v & 0xffff))}
		out[i] = {
			{half(f.x), half(f.x >> 16), half(f.y)},
			back * normal_unpack(f.z),
			abs(half(f.y >> 16)),
			half(f.w),
		}
	}
}
