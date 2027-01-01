package gen

// Clay roof tiles (2026-12-25, the user), each a solid of its own, on any sloping face: flat plain tiles with rounded
// tails, laid half a tile over in every row, or barrel tiles (the covers of a "monk and nun" roof; the face under them
// shows between them as the channel tiles). Nothing here knows of houses.

import sh "../shape"
import "core:math"
import "core:math/linalg"

Tiles :: struct {
	kind:      string, // "flat" or "barrel" ("": none)
	width:     f32, // from tile to tile, m
	row:       f32, // what of a tile shows up the slope, m
	thick:     f32, // flat: its thickness at the tail; barrel: its height there
	gap:       f32, // m between two (at the tail)
	tail:      f32, // flat: how far its rounded tail reaches
	taper:     f32, // barrel: how much narrower its upper end is (a share)
	uneven:    f32, // 0..1: how unevenly they lie
	materials: []string,
	roofs:     []struct {
		roof:      string,
		materials: []string,
	}, 	// other tiles for the roofs of these materials (several houses in one, 2026-12-25)
}

@(private)
clip_poly :: proc(poly: [dynamic][2]f32, n: [2]f32, d: f32) -> [dynamic][2]f32 {
	out := make([dynamic][2]f32, context.temp_allocator)
	for a, i in poly {
		b := poly[(i + 1) % len(poly)]
		da, db := linalg.dot(n, a) - d, linalg.dot(n, b) - d
		if da <= 0 do append(&out, a)
		if da * db < 0 do append(&out, a + (b - a) * (da / (da - db)))
	}
	return out
}

// Tiles over the convex face `poly` (its corners in order) with outward normal n. over: how far the lowest row hangs past
// its lower edge. scale: of the tiles (a small roof's).
tiles_lay :: proc(
	out: ^[dynamic]sh.Shape,
	t: Tiles,
	materials: []int,
	poly: [][3]f32,
	n: [3]f32,
	over, scale: f32,
	seed: u32,
	allocator := context.allocator,
) {
	k := sh.pcg(seed + 1)
	r := linalg.normalize(linalg.cross([3]f32{0, 1, 0}, n))
	u := linalg.cross(n, r)
	at := linalg.dot(poly[0], n)
	face := make([dynamic][2]f32, context.temp_allocator)
	lo, hi := [2]f32{1e9, 1e9}, [2]f32{-1e9, -1e9}
	for p in poly {
		q := [2]f32{linalg.dot(p, r), linalg.dot(p, u)}
		append(&face, q)
		lo, hi = linalg.min(lo, q), linalg.max(hi, q)
	}
	mid: [2]f32
	for q in face do mid += q / f32(len(face))
	Edge :: struct {
		n: [2]f32,
		d: f32,
	}
	edges := make([dynamic]Edge, context.temp_allocator)
	for a, i in face {
		b := face[(i + 1) % len(face)]
		if linalg.length(b - a) < 1e-3 do continue
		e := linalg.normalize([2]f32{b.y - a.y, a.x - b.x})
		if linalg.dot(e, mid - a) > 0 do e = -e
		append(&edges, Edge{e, linalg.dot(e, a) + (over if e.y < -0.99 else 0)})
	}
	lo.y -= over
	rows := max(1, int(math.round((hi.y - lo.y) / (t.row * scale))))
	cols := max(1, int(math.round((hi.x - lo.x) / (t.width * scale))))
	dy, dx := (hi.y - lo.y) / f32(rows), (hi.x - lo.x) / f32(cols)
	flat := t.kind == "flat"
	tail := t.tail * scale
	for j in 0 ..< rows do for i in -1 ..= cols {
		y := lo.y + f32(j) * dy + (rnd_in(&k, -0.05, 0.05) * dy * t.uneven if j > 0 else 0)
		x := lo.x + (f32(i) + 0.5 + (0.5 if flat && j % 2 == 1 else 0)) * dx + rnd_in(&k, -0.03, 0.03) * dx * t.uneven
		long := dy + (tail + 0.02 if flat else 0.05 * scale)
		w := dx - t.gap
		a := rnd_in(&k, -0.05, 0.05) * t.uneven // turned a little
		er, eu := [2]f32{math.cos(a), math.sin(a)}, [2]f32{-math.sin(a), math.cos(a)}
		foot := [2]f32{x, y}
		rect := make([dynamic][2]f32, context.temp_allocator)
		append(&rect, foot - er * w / 2, foot + er * w / 2, foot + er * w / 2 + eu * long, foot - er * w / 2 + eu * long)
		whole := rect[:]
		p := rect
		for e in edges do p = clip_poly(p, e.n, e.d)
		if len(p) < 3 do continue
		// what is left of it, from its tail's middle along its own axes
		a0, a1 := [2]f32{1e9, 1e9}, [2]f32{-1e9, -1e9}
		for q in p {
			l := [2]f32{linalg.dot(q - foot, er), linalg.dot(q - foot, eu)}
			a0, a1 = linalg.min(a0, l), linalg.max(a1, l)
		}
		if a1.x - a0.x < 0.03 || a1.y - a0.y < (tail * 1.3 if flat else 0.04) do continue
		high := t.thick * scale * (1 + rnd(&k) * 0.25 * t.uneven)
		c := [3]f32{(a0.x + a1.x) / 2, (a0.y + a1.y) / 2, high / 2}
		// its planes: only those its box is not already (a flat tile's 4 of 9, a barrel's 7 of 10): the box is tested first, a plane more is
		// paid at every pixel of the box
		planes := make([dynamic][4]f32, 0, 14, allocator)
		add :: proc(planes: ^[dynamic][4]f32, n: [3]f32, on, c: [3]f32) { 	// the plane through `on`, its own frame's origin at c
			l := linalg.normalize(n)
			append(planes, [4]f32{l.x, l.y, l.z, linalg.dot(l, on - c)})
		}
		if flat {
			for s in ([2]f32{-1, 1}) {
				b, d, e := [2]f32{0, 0}, [2]f32{0.3 * w, 0.28 * tail}, [2]f32{0.5 * w, tail} // the tail's right half
				add(&planes, {s * (d.y - b.y), -(d.x - b.x), 0}, {0, 0, 0}, c)
				add(&planes, {s * (e.y - d.y), -(e.x - d.x), 0}, {s * d.x, d.y, 0}, c)
			}
		} else {
			for q in 0 ..= 6 { 	// half a round, seven facets
				phi := f32(q) * math.PI / 6
				g := [2]f32{math.cos(phi), math.sin(phi)}
				d := math.sqrt((w / 2 * g.x) * (w / 2 * g.x) + (high * g.y) * (high * g.y))
				add(&planes, {g.x, d * t.taper / long, g.y}, {g.x * d, 0, g.y * d}, c)
			}
		}
		for e in edges { 	// cut where it runs past the face's edge
			past := false
			for q in whole do if linalg.dot(e.n, q) > e.d + 1e-5 do past = true
			if past do add(&planes, {linalg.dot(e.n, er), linalg.dot(e.n, eu), 0}, {-(linalg.dot(e.n, foot) - e.d) * linalg.dot(e.n, er), -(linalg.dot(e.n, foot) - e.d) * linalg.dot(e.n, eu), 0}, c)
		}
		ax := r * er.x + u * er.y
		ay := r * eu.x + u * eu.y
		s := sh.Shape {
			kind   = .Convex,
			relief = true,
			planes = planes[:],
		}
		s.material = materials[int(rnd(&k) * f32(len(materials))) % len(materials)]
		s.core = s.material
		s.center = r * foot.x + u * foot.y + n * at + ax * c.x + ay * c.y + n * c.z
		s.size = {(a1.x - a0.x) / 2, (a1.y - a0.y) / 2, high / 2 + 0.004}
		up := n
		if flat { 	// the slab itself leans: its top is its box's
			lean := math.atan2(high - 0.007 * scale, long)
			ay, up = ay * math.cos(lean) - n * math.sin(lean), n * math.cos(lean) + ay * math.sin(lean)
			s.center = r * foot.x + u * foot.y + n * (at + high) + ax * c.x + ay * c.y - up * s.size.z
		}
		s.turn = matrix[3, 3]f32{
			ax.x, ay.x, up.x,
			ax.y, ay.y, up.y,
			ax.z, ay.z, up.z,
		}
		append(out, s)
	}
}
