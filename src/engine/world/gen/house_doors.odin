package gen

// An open door (NME's E6, step 3, 2026-12-23): a house's opening swung into the room about its
// edge at u[0]. house_door_cut before house_generate (the wall, and the beams that ran across
// behind the shut door, make way); house_door_swing after it (the leaf and its knob turn).

import sh "../shape"
import "core:math"
import "core:math/linalg"

DOOR_LEAF :: 0.04 // m: an open door's thickness (shut, only its face is seen: House_Params.pane)
DOOR_HINGE :: 0.05 // m: the leaf's middle off the jamb, past the post beside it

house_door_cut :: proc(p: ^House_Params, k: int, allocator := context.allocator) {
	o := &p.openings[k]
	o.open = true
	pieces := make([dynamic]House_Piece, 0, len(p.pieces) + 4, allocator)
	for pc in p.pieces {
		if pc.kind != "" ||
		   pc.anchor > 0 ||
		   pc.frame != "" ||
		   pc.volume != o.volume ||
		   pc.storey != o.storey ||
		   pc.side != o.side {
			append(&pieces, pc)
			continue
		}
		lo, hi := [3]f32{1e9, 1e9, 1e9}, [3]f32{-1e9, -1e9, -1e9}
		for c in pc.corners do lo, hi = linalg.min(lo, c), linalg.max(hi, c)
		// more than a tenth of the doorway across and up (its posts and lintel reach a little into it)
		if min(hi.x, o.u[1]) - max(lo.x, o.u[0]) < 0.1 * (o.u[1] - o.u[0]) ||
		   min(hi.y, o.v[1]) - max(lo.y, o.v[0]) < 0.06 * (o.v[1] - o.v[0]) {
			append(&pieces, pc)
			continue
		}
		for side in 0 ..< 2 { 	// what is left of it on each side
			sg, at := f32(1), o.u[0]
			if side == 1 do sg, at = -1, o.u[1]
			corners := make([dynamic][3]f32, allocator)
			for a, i in pc.corners {
				da := sg * (a.x - at)
				if da <= 0 do append(&corners, a)
				for b in pc.corners[i + 1:] {
					db := sg * (b.x - at)
					if da * db < 0 do append(&corners, a + (b - a) * (da / (da - db)))
				}
			}
			if len(corners) < 4 do continue
			planes := make([][4]f32, len(pc.planes) + 1, allocator)
			copy(planes, pc.planes)
			planes[len(pc.planes)] = {sg, 0, 0, sg * at}
			part := pc
			part.planes, part.corners = planes, corners[:]
			append(&pieces, part)
		}
	}
	p.pieces = pieces[:]
}

// shapes: house_generate's of p (cut by house_door_cut)
house_door_swing :: proc(p: House_Params, shapes: []sh.Shape, k: int, degrees: f32) {
	o := p.openings[k]
	f := facade_frame(storey_boxes(p.volumes[o.volume])[o.storey], o.side)
	n_core := len(shapes) - len(p.pieces)
	pivot := f.o + f.along * (f.length * o.u[0]) + f.out * o.out
	sg := f32(1) if linalg.cross(f.out, f.along).y > 0 else -1
	r := linalg.matrix3_rotate_f32(math.to_radians(degrees) * sg, {0, 1, 0})
	at := pivot + f.along * DOOR_HINGE
	leaf := &shapes[n_core - len(p.openings) + k]
	leaf.size += linalg.abs(f.out) * (DOOR_LEAF - p.pane) / 2
	leaf.center = at + r * (leaf.center - pivot)
	leaf.turn = r
	for pc, i in p.pieces { 	// its knob
		if pc.kind != "capsule" || pc.volume != o.volume || pc.storey != o.storey || pc.side != o.side do continue
		if c := pc.corners[0]; c.x < o.u[0] || c.x > o.u[1] || c.y < o.v[0] || c.y > o.v[1] do continue
		s := &shapes[n_core + i]
		s.center = at + r * (s.center - pivot)
		s.size = at + r * (s.size - pivot)
	}
}

// A window's frame as House2 has it: one board right behind the pane (NME's E6, step 4: no light and
// no view came through it). house_window_board finds opening k's (-1: none); house_window_frame cuts
// it into its two stiles and two rails, in material member. The first takes the board's place, the
// others go last (the other pieces keep their numbers).
FRAME_LAP :: 0.008 // m: the frame reaches this far in behind the pane's edge

house_window_board :: proc(p: House_Params, k: int) -> int {
	o := p.openings[k]
	for pc, i in p.pieces {
		if pc.kind != "" || pc.anchor > 0 || pc.frame != "" || pc.volume != o.volume || pc.storey != o.storey || pc.side != o.side || len(pc.planes) != 6 do continue
		lo, hi := piece_span(pc)
		if lo.x <= o.u[0] && hi.x >= o.u[1] && lo.y <= o.v[0] && hi.y >= o.v[1] && hi.z <= o.out && hi.z > o.out - 0.05 do return i
	}
	return -1
}

house_window_frame :: proc(
	p: ^House_Params,
	k, board, member: int,
	allocator := context.allocator,
) {
	o := p.openings[k]
	f := facade_frame(storey_boxes(p.volumes[o.volume])[o.storey], o.side)
	lo, hi := piece_span(p.pieces[board])
	lu, lv := FRAME_LAP / f.length, FRAME_LAP / f.height
	u0, u1, v0, v1 := o.u[0] + lu, o.u[1] - lu, o.v[0] + lv, o.v[1] - lv
	parts := [4][2][3]f32 {
		{lo, {u0, hi.y, hi.z}},
		{{u1, lo.y, lo.z}, hi},
		{{u0, lo.y, lo.z}, {u1, v0, hi.z}},
		{{u0, v1, lo.z}, {u1, hi.y, hi.z}},
	}
	pieces := make([dynamic]House_Piece, 0, len(p.pieces) + 3, allocator)
	append(&pieces, ..p.pieces)
	for q, i in parts {
		pc := p.pieces[board]
		pc.material, pc.core, pc.core_planes = member, 0, nil
		pc.planes = make([][4]f32, 6, allocator)
		pc.corners = make([][3]f32, 8, allocator)
		for a in 0 ..< 3 {
			n: [4]f32
			n[a], n.w = 1, q[1][a]
			pc.planes[2 * a] = n
			n[a], n.w = -1, -q[0][a]
			pc.planes[2 * a + 1] = n
		}
		for &c, j in pc.corners do for a in 0 ..< 3 do c[a] = q[j >> uint(a) & 1][a]
		if i == 0 do pieces[board] = pc
		else do append(&pieces, pc)
	}
	p.pieces = pieces[:]
}

@(private)
piece_span :: proc(pc: House_Piece) -> (lo, hi: [3]f32) {
	lo, hi = {1e9, 1e9, 1e9}, {-1e9, -1e9, -1e9}
	for c in pc.corners do lo, hi = linalg.min(lo, c), linalg.max(hi, c)
	return
}
