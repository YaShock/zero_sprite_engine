package engine

// 3D cameras, for looks that cast a ray through each pixel (vfx.camera_origin, camera_dir,
// camera_pixel). Positions are in world units with x right, y up and z away from the viewer
// at rest. A camera sits in one of MAX_CAMERAS slots (set_camera), and each layer draws
// through one of them (set_layer_camera, slot 0 by default): its looks read that camera's
// rays from uniforms, so moving it changes no entity, and the batching keeps entities of
// different cameras in separate draw calls.

import "core:math"
import "core:math/linalg"
import "core:slice"

import "vfx"

Vec3 :: [3]f32

MAX_CAMERAS :: 4 // matching vfx/glsl/header.glsl

Camera3D :: struct {
	pos, right, up, fwd: Vec3, // position and an orthonormal frame: right, up, view direction
	focal:               f32, // distance from the eye to the screen, in virtual units
	center:              Vector2, // where the view direction meets the screen, virtual units
}

// A camera at `pos` looking at `aim`, upright (no roll), `fov` degrees high, centered on the
// virtual screen
camera_looking :: proc(pos, aim: Vec3, fov: f32) -> (c: Camera3D) {
	screen := screen_size()
	c.pos = pos
	c.fwd = linalg.normalize(aim - c.pos)
	c.right = linalg.normalize(linalg.cross(Vec3{0, 1, 0}, c.fwd))
	c.up = linalg.cross(c.fwd, c.right)
	c.focal = screen.y / 2 / math.tan(fov * math.RAD_PER_DEG / 2)
	c.center = {screen.x / 2, screen.y / 2}
	return
}

// Screen position of a point (virtual units) and its depth along the view direction
project :: proc(c: Camera3D, p: Vec3) -> (screen: Vector2, depth: f32) {
	v := p - c.pos
	depth = linalg.dot(v, c.fwd)
	screen = c.center + c.focal / depth * Vector2{linalg.dot(v, c.right), -linalg.dot(v, c.up)}
	return
}

// The quad a look drawing what lies within these points needs: their screen rectangle
// clipped to the screen (+ 2 pixels each side for anti-aliasing), the whole screen if some
// of them lie behind the camera (what they bound reaches round it), ok = false if nothing
// of it is in view. NEAR_DEPTH is how close in front of the eye a point counts as behind.
screen_quad :: proc(c: Camera3D, points: []Vec3) -> (center, size: Vector2, ok: bool) {
	NEAR_DEPTH :: 0.05
	screen := screen_size()
	lo := Vector2{math.F32_MAX, math.F32_MAX}
	hi := -lo
	behind, ahead := false, false
	for p in points {
		s, depth := project(c, p)
		if depth < NEAR_DEPTH {
			behind = true
			continue
		}
		ahead = true
		lo = linalg.min(lo, s)
		hi = linalg.max(hi, s)
	}
	if !ahead {
		return
	}
	if behind {
		lo, hi = {0, 0}, screen
	}
	lo, hi = linalg.max(lo - 2, 0), linalg.min(hi + 2, screen)
	if hi.x <= lo.x || hi.y <= lo.y {
		return
	}
	return (lo + hi) / 2, hi - lo, true
}

// The corners of the axis-aligned box from lo to hi (bit 0 of the index picks x, 1 y, 2 z)
box_corners :: proc(lo, hi: Vec3) -> (corners: [8]Vec3) {
	for i in 0 ..< 8 {
		corners[i] = {
			lo.x if i & 1 == 0 else hi.x,
			lo.y if i & 2 == 0 else hi.y,
			lo.z if i & 4 == 0 else hi.z,
		}
	}
	return
}

// The corners of the cube around a sphere
sphere_corners :: proc(center: Vec3, r: f32) -> [8]Vec3 {
	return box_corners(center - r, center + r)
}

// 3D entities: an entity given bounds in the world (set_bounds) is placed by the engine
// when the frame is drawn, through the camera its layer draws with (as set by then): its
// quad becomes the screen rectangle of the bounds (screen_quad), it is culled when they
// are out of view, and, given a point to sort from, its sort key becomes that point's
// distance from the camera (for set_layer_sorted, farthest first). Culling is separate
// from Entity.visible, which stays the game's.

MAX_BOUND_POINTS :: 24

@(private)
Bounds :: struct {
	points:    [MAX_BOUND_POINTS]Vec3,
	count:     int,
	sort_from: Maybe(Vec3),
}

// Gives the entity 3D bounds: the points what it draws lies within (box_corners,
// sphere_corners, or up to MAX_BOUND_POINTS of a curved shape), and optionally the point
// whose distance from the camera is its sort key
set_bounds :: proc(id: int, points: []Vec3, sort_from: Maybe(Vec3) = nil) {
	assert(len(points) <= MAX_BOUND_POINTS)
	assert(id in scene.entities)
	b := Bounds {
		count     = len(points),
		sort_from = sort_from,
	}
	copy(b.points[:], points)
	scene.bounds[id] = b
}

// Makes the entity a 2D one again, placed by the game
clear_bounds :: proc(id: int) {
	delete_key(&scene.bounds, id)
	if e, ok := &scene.entities[id]; ok {
		e.culled = false
	}
}

@(private)
place_3d_entities :: proc() {
	for id, &b in scene.bounds {
		e := &scene.entities[id]
		cam := engine.cameras[scene.layers[e.z_index].camera]
		center, size, ok := screen_quad(cam, b.points[:b.count])
		e.pos, e.size, e.culled = center, size, !ok
		if p, sorts := b.sort_from.?; sorts {
			e.sort_key = linalg.distance(p, cam.pos)
		}
	}
	place_3d_records()
}

// Instanced records in 3D: an instanced look's records (vfx.instances) given a sphere in the
// world each (set_instances_3d) are placed by the engine when the frame is drawn, through the
// camera of the entity's layer, as 3D entities are: the first four values of each record
// become its quad on screen (center, half size), and those out of view are left out or drawn
// empty. The engine keeps the records and places them again in every frame until they are
// replaced.

Sphere :: struct {
	center: Vec3,
	radius: f32,
}

RecordOrder :: enum {
	Far_To_Near, // farthest first, by the distance of their sphere's center; those out of view left out
	Kept, // as given, so that arrays read by vfx.instance_index beside them still match; those out of view as empty quads
}

@(private)
Records3D :: struct {
	slot:    vfx.ParamSlot, // the instances array
	stride:  int, // values per record
	records: [dynamic]f32,
	spheres: [dynamic]Sphere,
	order:   RecordOrder,
}

// Sets the records of an instanced look's vfx.instances array, with a sphere in the world
// around what each draws, for the engine to place in 3D. The first four values of each record
// are left for the engine (its quad).
set_instances_3d :: proc(
	id: int,
	name: string,
	records: []f32,
	spheres: []Sphere,
	order := RecordOrder.Far_To_Near,
) {
	_, slot := find_param(id, name)
	m := &get_entity(id).drawable.(Material)
	stride := shader_cache.entries[m.shader].program.instances[1]
	assert(stride > 0, "set_instances_3d: not an instanced look")
	assert(len(records) == len(spheres) * stride, "set_instances_3d: a sphere per record")
	if id not_in scene.records {
		scene.records[id] = {}
	}
	r := &scene.records[id]
	r.slot, r.stride, r.order = slot, stride, order
	clear(&r.records)
	clear(&r.spheres)
	append(&r.records, ..records)
	append(&r.spheres, ..spheres)
}

@(private)
clear_records_3d :: proc(id: int) {
	if r, ok := scene.records[id]; ok {
		delete(r.records)
		delete(r.spheres)
		delete_key(&scene.records, id)
	}
}

@(private)
place_3d_records :: proc() {
	Placed :: struct {
		distance:     f32,
		index:        int,
		center, size: Vector2,
	}
	for id, &r in scene.records {
		e := &scene.entities[id]
		if !e.visible {
			continue
		}
		m := &e.drawable.(Material)
		cam := engine.cameras[scene.layers[e.z_index].camera]
		n := min(len(r.spheres), r.slot.count / r.stride)
		placed := make([dynamic]Placed, 0, n, context.temp_allocator)
		for s, i in r.spheres[:n] {
			corners := sphere_corners(s.center, s.radius)
			center, size, ok := screen_quad(cam, corners[:])
			if ok || r.order == .Kept {
				append(&placed, Placed{linalg.distance(s.center, cam.pos), i, center, size})
			}
		}
		if r.order == .Far_To_Near {
			slice.sort_by(placed[:], proc(a, b: Placed) -> bool {return a.distance > b.distance})
		}
		out := make([]f32, len(placed) * r.stride, context.temp_allocator)
		for p, k in placed {
			rec := out[k * r.stride:][:r.stride]
			copy(rec, r.records[p.index * r.stride:][:r.stride])
			rec[0], rec[1], rec[2], rec[3] = p.center.x, p.center.y, p.size.x / 2, p.size.y / 2
		}
		write_array(m, r.slot, out)
		m.instances = len(placed)
	}
}

// Puts a camera in slot `index` (0 ..< MAX_CAMERAS), for the layers that draw through it
set_camera :: proc(index: int, c: Camera3D) {
	engine.cameras[index] = c
}

get_camera :: proc(index: int) -> Camera3D {
	return engine.cameras[index]
}

// Makes the layer's looks see through the camera in slot `index` (0 by default)
set_layer_camera :: proc(z_index: int, index: int) {
	assert(index >= 0 && index < MAX_CAMERAS)
	scene.layers[z_index].camera = index
}

// The cameras as the shaders read them (u_cameras in vfx/glsl/header.glsl): per camera its
// position with w = 1 / focal, then the direction of the ray through the virtual screen's
// origin and its change per virtual unit right and down (w 0). A ray's direction at screen
// position (x, y) is a + r·x + d·y, unnormalized.
@(private)
camera_uniforms :: proc() -> (u: [MAX_CAMERAS * 4][4]f32) {
	for c, i in engine.cameras {
		if c.focal == 0 {
			continue // never set
		}
		// Moved by the frame's jitter under a temporal layer (set_layer_temporal)
		center := c.center + engine.jitter
		a := c.fwd * c.focal - c.right * center.x + c.up * center.y
		u[i * 4 + 0] = {c.pos.x, c.pos.y, c.pos.z, 1 / c.focal}
		u[i * 4 + 1] = {a.x, a.y, a.z, 0}
		u[i * 4 + 2] = {c.right.x, c.right.y, c.right.z, 0}
		u[i * 4 + 3] = {-c.up.x, -c.up.y, -c.up.z, 0}
	}
	return
}
