package gen

// Scene shapes written as a Wavefront OBJ (with its .mtl of the material names), so other
// renderers draw exactly the shapes ZSE draws: Blender's Cycles (the judge) and Godot. Boxes and
// convex shapes become their faces (each plane's polygon cut by the others), capsules (the house's
// chimney pipes since 2026-12-19) a mesh of CAPSULE_SIDES round; spheres are left out (no generator
// makes them yet). The frame is ZSE's (y up), as OBJ's own.

import sh "../shape"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"

// extra: lines written at the end (house_far's paint, as comments)
shapes_to_obj :: proc(shapes: []sh.Shape, materials: []string, path: string, extra := "") -> bool {
	b := strings.builder_make(context.temp_allocator)
	mtl := fmt.tprintf("%s.mtl", strings.trim_suffix(path, ".obj"))
	name := mtl
	if i := strings.last_index_any(mtl, "/\\"); i >= 0 {
		name = mtl[i + 1:]
	}
	fmt.sbprintfln(&b, "# scene shapes written by engine/gen (shapes_to_obj)\nmtllib %s", name)
	n := 0
	last := -1
	for s, k in shapes {
		if s.kind != .Box && s.kind != .Convex && s.kind != .Capsule {
			continue
		}
		fmt.sbprintfln(&b, "o shape_%d", k)
		// the shape's own frame, for previews that draw a surface in it (a comment: OBJ readers skip it)
		t := s.turn if s.turn != {} else linalg.MATRIX3F32_IDENTITY
		fmt.sbprintfln(
			&b,
			"# frame %.5f %.5f %.5f  %.5f %.5f %.5f  %.5f %.5f %.5f  %.5f %.5f %.5f  %.5f %.5f %.5f",
			s.center.x,
			s.center.y,
			s.center.z,
			t[0, 0],
			t[1, 0],
			t[2, 0],
			t[0, 1],
			t[1, 1],
			t[2, 1],
			t[0, 2],
			t[1, 2],
			t[2, 2],
			s.size.x,
			s.size.y,
			s.size.z,
		)
		planes := make([dynamic]int, context.temp_allocator)
		polys := capsule_faces(s) if s.kind == .Capsule else shape_faces(s, plane_of = &planes)
		for poly, fi in polys {
			m := s.material
			if s.kind == .Convex && s.inner != nil && fi < len(planes) && planes[fi] < len(s.inner) && s.inner[planes[fi]] do m = s.core
			if m != last {
				fmt.sbprintfln(&b, "usemtl %s", materials[m])
				last = m
			}
			for p in poly {
				fmt.sbprintfln(&b, "v %.5f %.5f %.5f", p.x, p.y, p.z)
			}
			strings.write_string(&b, "f")
			for i in 0 ..< len(poly) {
				fmt.sbprintf(&b, " %d", n + i + 1)
			}
			strings.write_byte(&b, '\n')
			n += len(poly)
		}
	}
	strings.write_string(&b, extra)
	m := strings.builder_make(context.temp_allocator)
	for name in materials {
		fmt.sbprintfln(&m, "newmtl %s\nKd 0.5 0.5 0.5\n", name)
	}
	return(
		os.write_entire_file(path, b.buf[:]) == nil &&
		os.write_entire_file(mtl, m.buf[:]) == nil \
	)
}

// A box's or convex shape's faces in the world, each counter-clockwise seen from outside
shape_faces :: proc(
	s: sh.Shape,
	allocator := context.temp_allocator,
	plane_of: ^[dynamic]int = nil,
) -> [][][3]f32 {
	// a convex shape is its planes within its box (2026-12-25: planes the box already is are left out: house.odin's lean): the box's
	// come after its own
	own := len(s.planes) if s.kind == .Convex else 0
	planes := make([][4]f32, own + 6, context.temp_allocator)
	copy(planes, s.planes[:own])
	for k in 0 ..< 3 {
		e: [3]f32
		e[k] = 1
		planes[own + 2 * k] = {e.x, e.y, e.z, s.size[k]}
		planes[own + 2 * k + 1] = {-e.x, -e.y, -e.z, s.size[k]}
	}
	turn := s.turn if s.turn != {} else linalg.MATRIX3F32_IDENTITY
	reach := 2 * linalg.length(s.size) + 1
	faces := make([dynamic][][3]f32, allocator)
	for q, i in planes {
		n := q.xyz
		t1 := linalg.normalize(linalg.cross(n, [3]f32{0, 1, 0} if abs(n.y) < 0.9 else {1, 0, 0}))
		t2 := linalg.cross(n, t1)
		o := n * q.w
		poly := make([dynamic][3]f32, context.temp_allocator)
		append(
			&poly,
			o + (t1 + t2) * reach,
			o + (-t1 + t2) * reach,
			o + (-t1 - t2) * reach,
			o + (t1 - t2) * reach,
		)
		for r, j in planes {
			if j == i || len(poly) < 3 {
				continue
			}
			// Sutherland-Hodgman: keep where dot(r.xyz, p) <= r.w
			next := make([dynamic][3]f32, context.temp_allocator)
			for a, k in poly {
				b := poly[(k + 1) % len(poly)]
				da := linalg.dot(r.xyz, a) - r.w
				db := linalg.dot(r.xyz, b) - r.w
				if da <= 1e-6 {
					append(&next, a)
				}
				if (da < -1e-6 && db > 1e-6) || (da > 1e-6 && db < -1e-6) {
					append(&next, a + (b - a) * (da / (da - db)))
				}
			}
			poly = next
		}
		if len(poly) < 3 {
			continue
		}
		out := make([][3]f32, len(poly), allocator)
		for p, k in poly {
			out[k] = s.center + turn * p
		}
		append(&faces, out)
		if plane_of != nil do append(plane_of, i)
	}
	return faces[:]
}

CAPSULE_SIDES :: 12

// A capsule's surface as quads (triangles at the poles), counter-clockwise seen from outside: rings
// round its axis, CAPSULE_SIDES a ring, CAPSULE_SIDES / 4 rings a cap
capsule_faces :: proc(s: sh.Shape, allocator := context.temp_allocator) -> [][][3]f32 {
	a, b, r := s.center, s.size, s.round
	ax := b - a
	if linalg.length(ax) < 1e-6 do ax = {0, 1, 0}
	ax = linalg.normalize(ax)
	t1 := linalg.normalize(linalg.cross(ax, [3]f32{1, 0, 0} if abs(ax.x) < 0.9 else {0, 0, 1}))
	t2 := linalg.cross(ax, t1)
	q := CAPSULE_SIDES / 4
	// rings from a's pole to b's: latitude angle -90..90 degrees, a's half then b's
	rings := make([dynamic][3]f32, context.temp_allocator) // per ring: centre offset along ax (from a), cos, sin
	for i in 0 ..= q do append(&rings, [3]f32{0, math.cos(f32(i - q) * math.PI / 2 / f32(q)), math.sin(f32(i - q) * math.PI / 2 / f32(q))})
	for i in 0 ..= q do append(&rings, [3]f32{1, math.cos(f32(i) * math.PI / 2 / f32(q)), math.sin(f32(i) * math.PI / 2 / f32(q))})
	point :: proc(a, b, ax, t1, t2: [3]f32, r: f32, ring: [3]f32, j: int) -> [3]f32 {
		phi := f32(j) * 2 * math.PI / CAPSULE_SIDES
		base := b if ring.x > 0 else a
		return base + (t1 * math.cos(phi) + t2 * math.sin(phi)) * (r * ring.y) + ax * (r * ring.z)
	}
	faces := make([dynamic][][3]f32, allocator)
	for i in 0 ..< len(rings) - 1 {
		for j in 0 ..< CAPSULE_SIDES {
			p00 := point(a, b, ax, t1, t2, r, rings[i], j)
			p01 := point(a, b, ax, t1, t2, r, rings[i], j + 1)
			p10 := point(a, b, ax, t1, t2, r, rings[i + 1], j)
			p11 := point(a, b, ax, t1, t2, r, rings[i + 1], j + 1)
			poly := make([dynamic][3]f32, allocator)
			append(&poly, p00, p01)
			if rings[i + 1].y > 1e-4 do append(&poly, p11)
			append(&poly, p10)
			if rings[i].y < 1e-4 do ordered_remove(&poly, 0) // a's pole: one corner
			if len(poly) >= 3 && linalg.length(poly[1] - poly[0]) + linalg.length(poly[2] - poly[1]) > 1e-6 do append(&faces, poly[:])
		}
	}
	return faces[:]
}
