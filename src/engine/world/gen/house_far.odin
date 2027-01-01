// The house's far version (2026-12-20, the Shapeshifter Module's pass 3: "beams and frames
// painted on at a distance"): the near version's shapes, less the pieces that lie flat on a
// wall, which become rectangles painted on that wall instead (src/engine/surface/paint.glsl draws
// them, with their depth: a little parallax, their sides and their sun shadow). The engine draws
// this version beyond some distance (its own choice: the engines pick the level of detail).
package gen

import sh "../shape"
import "core:math"
import "core:math/linalg"

FAR_DEPTH :: 0.25 // metres: a piece standing out further keeps its shape

// A piece painted on a wall: a rectangle on one face of one core shape
House_Paint :: struct {
	shape:    int, // the wall's (or gable's) index in the far version's shapes
	material: int,
	center:   [3]f32, // on the wall's face
	axis:     [3]f32, // along the rectangle's long side (unit, in the face)
	normal:   [3]f32, // the face's outward normal
	half:     [2]f32, // half length (along axis), half width
	depth:    f32, // how far the piece stood out of the face
}

// How a piece is let go: it lies on or in a wall's or gable's face (its back within 3 cm of it
// or behind it, its front at most FAR_DEPTH out) and its outline there is a rectangle to 80%
// (bars, boards, frames; not brackets, steps or the balcony), all of it on the walls (not
// reaching past their outline). A piece hidden in the wall stays. `near` is house_generate's
// output for p: the core shapes first, then one shape a piece, in p.pieces' order.
house_far :: proc(
	p: House_Params,
	near: []sh.Shape,
	allocator := context.allocator,
) -> (
	shapes: [dynamic]sh.Shape,
	paint: [dynamic]House_Paint,
) {
	shapes = make([dynamic]sh.Shape, allocator)
	paint = make([dynamic]House_Paint, allocator)
	n_core := len(near) - len(p.pieces)
	n_walls := n_core - len(p.openings) // the panes come last among the core shapes
	keep := make([]bool, len(near), context.temp_allocator)
	for &k in keep do k = true
	pending := make([dynamic]House_Paint, context.temp_allocator)
	for k in n_core ..< len(near) {
		s := near[k]
		if s.kind != .Convex do continue
		pts := make([dynamic][3]f32, context.temp_allocator)
		for poly in shape_faces(s) do for q in poly do append(&pts, q)
		if len(pts) == 0 do continue
		mid: [3]f32
		for q in pts do mid += q
		mid /= f32(len(pts))
		// the wall faces it shows on: vertical faces it stands at most FAR_DEPTH out of, its back
		// touching or in the wall (beams are mostly set into the plaster); per direction the one
		// its front is nearest (a corner post shows on two walls)
		faces := make([dynamic][4]f32, context.temp_allocator)
		fronts := make([dynamic]f32, context.temp_allocator)
		for w in 0 ..< n_walls {
			for f in shape_world_planes(near[w]) {
				if abs(f.y) > 0.2 do continue
				front, back := -f32(math.F32_MAX), f32(math.F32_MAX)
				for q in pts {
					d := linalg.dot(f.xyz, q) - f.w
					front, back = max(front, d), min(back, d)
				}
				if front < -0.005 || front > FAR_DEPTH || back > 0.03 || back < -0.4 do continue
				on := mid - f.xyz * (linalg.dot(f.xyz, mid) - f.w)
				if core_distance(near[w], on - f.xyz * 0.005) > 0.01 do continue
				same := -1
				for g, i in faces do if linalg.dot(g.xyz, f.xyz) > 0.99 do same = i
				if same < 0 {
					append(&faces, f)
					append(&fronts, front)
				} else if abs(front) < abs(fronts[same]) {
					faces[same], fronts[same] = f, front
				}
			}
		}
		if len(faces) == 0 do continue
		mine := make([dynamic]House_Paint, context.temp_allocator)
		square := true
		for face, fi in faces {
			n := face.xyz
			t1 := linalg.normalize(linalg.cross([3]f32{0, 1, 0}, n))
			t2 := linalg.cross(n, t1)
			// its outline on the face: the rectangle round its points along their main direction
			c2: [2]f32
			for q in pts do c2 += {linalg.dot(q, t1), linalg.dot(q, t2)}
			c2 /= f32(len(pts))
			sxx, sxy, syy: f32
			for q in pts {
				u := [2]f32{linalg.dot(q, t1), linalg.dot(q, t2)} - c2
				sxx += u.x * u.x; sxy += u.x * u.y; syy += u.y * u.y
			}
			ang := 0.5 * math.atan2(2 * sxy, sxx - syy)
			ax := [2]f32{math.cos(ang), math.sin(ang)}
			ay := [2]f32{-ax.y, ax.x}
			lo, hi := [2]f32{math.F32_MAX, math.F32_MAX}, [2]f32{-math.F32_MAX, -math.F32_MAX}
			flat := make([dynamic][2]f32, context.temp_allocator)
			for q in pts {
				u := [2]f32{linalg.dot(q, t1), linalg.dot(q, t2)} - c2
				v := [2]f32{linalg.dot(u, ax), linalg.dot(u, ay)}
				lo, hi = linalg.min(lo, v), linalg.max(hi, v)
				append(&flat, v)
			}
			if hull_area_2d(flat[:]) < 0.8 * (hi.x - lo.x) * (hi.y - lo.y) {
				square = false
				break
			}
			cv := (lo + hi) / 2
			cc := c2 + ax * cv.x + ay * cv.y
			axis := t1 * ax.x + t2 * ax.y
			half := (hi - lo) / 2
			if half.x < half.y {
				axis = t1 * ay.x + t2 * ay.y
				half = {half.y, half.x}
			}
			// all of it on the walls: a piece reaching past their outline (a bargeboard over the
			// gable, a corner post past the corner) is part of the silhouette and keeps its shape
			p_c := t1 * cc.x + t2 * cc.y + n * face.w
			sd := linalg.cross(n, axis)
			inside := true
			for sx in ([2]f32{-1, 1}) {
				for sy in ([2]f32{-1, 1}) {
					// (at the corners a rail ends flush with the other wall's beams, a few cm past its
					// own wall: let the ends and sides overshoot that much)
					q :=
						p_c +
						axis * (sx * (half.x - min(0.5 * half.x, 0.08))) +
						sd * (sy * (half.y - min(0.5 * half.y, fronts[fi] + 0.015)))
					on := false
					for w in 0 ..< n_walls {
						for g in shape_world_planes(near[w]) {
							if linalg.dot(g.xyz, n) < 0.99 || abs(g.w - face.w) > 0.02 do continue
							if core_distance(near[w], q - n * 0.005) <= 0.01 do on = true
						}
					}
					inside = inside && on
				}
			}
			if !inside {
				square = false
				break
			}
			append(
				&mine,
				House_Paint {
					shape = -1,
					material = s.material,
					center = t1 * cc.x + t2 * cc.y + n * face.w,
					axis = axis,
					normal = n,
					half = half,
					depth = max(fronts[fi], 0),
				},
			)
		}
		if !square do continue
		keep[k] = false
		append(&pending, ..mine[:])
	}
	// the far shapes, and each paint on every wall shape whose face it crosses (a rail runs past
	// the walls' pieces round the openings): a copy for each, so a shape's list is all it needs
	index := make([]int, len(near), context.temp_allocator)
	for s, k in near {
		index[k] = -1
		if !keep[k] do continue
		index[k] = len(shapes)
		append(&shapes, s)
	}
	for pt in pending {
		for w in 0 ..< n_walls {
			hit := false
			for f in shape_world_planes(near[w]) {
				if linalg.dot(f.xyz, pt.normal) < 0.99 || abs(f.w - linalg.dot(f.xyz, pt.center)) > 0.02 do continue
				// near enough the shape: the rectangle's middle, ends or sides within it
				side := linalg.cross(pt.normal, pt.axis)
				for q in ([5][3]f32{pt.center, pt.center + pt.axis * pt.half.x, pt.center - pt.axis * pt.half.x, pt.center + side * pt.half.y, pt.center - side * pt.half.y}) {
					if core_distance(near[w], q - f.xyz * 0.005) <= 0.01 do hit = true
				}
			}
			if hit {
				q := pt
				q.shape = index[w]
				append(&paint, q)
			}
		}
	}
	return
}

// A core shape's faces as world planes (unit xyz; inside where dot(xyz, p) <= w)
@(private)
shape_world_planes :: proc(s: sh.Shape) -> [dynamic][4]f32 {
	out := make([dynamic][4]f32, context.temp_allocator)
	t := s.turn if s.turn != {} else linalg.MATRIX3F32_IDENTITY
	if s.kind == .Box {
		for k in 0 ..< 3 {
			a := [3]f32{t[0, k], t[1, k], t[2, k]}
			for sg in ([2]f32{1, -1}) {
				n := a * sg
				append(&out, [4]f32{n.x, n.y, n.z, linalg.dot(n, s.center) + s.size[k]})
			}
		}
	} else if s.kind == .Convex {
		for q in s.planes {
			n := t * q.xyz
			l := linalg.length(n)
			if l < 1e-6 do continue
			append(
				&out,
				[4]f32{n.x / l, n.y / l, n.z / l, (q.w + linalg.dot(t * q.xyz, s.center)) / l},
			)
		}
	}
	return out
}

@(private)
hull_area_2d :: proc(pts: [][2]f32) -> f32 {
	if len(pts) < 3 do return 0
	// gift wrapping (few points)
	start := 0
	for q, i in pts do if q.x < pts[start].x || (q.x == pts[start].x && q.y < pts[start].y) do start = i
	hull := make([dynamic][2]f32, context.temp_allocator)
	cur := start
	for _ in 0 ..< len(pts) + 1 {
		append(&hull, pts[cur])
		nxt := (cur + 1) % len(pts)
		for q, i in pts {
			a, b := pts[nxt] - pts[cur], q - pts[cur]
			cr := a.x * b.y - a.y * b.x
			if cr < 0 || (cr == 0 && linalg.length(b) > linalg.length(a)) do nxt = i
		}
		cur = nxt
		if cur == start do break
	}
	area := f32(0)
	for i in 0 ..< len(hull) {
		a, b := hull[i], hull[(i + 1) % len(hull)]
		area += a.x * b.y - a.y * b.x
	}
	return abs(area) / 2
}
