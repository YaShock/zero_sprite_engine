package world

// E2 (2026-12-12): debris, rigid convex pieces (a broken wall's cells: breakable.odin's
// cell_piece) thrown and left to fall. The solver is ZSE's courtyard's (its debris.odin, rung 6b),
// on NME's CPU queries (query.odin) instead of ZSE's scene field:
// - DEBRIS_SUBSTEPS a frame: gravity, then each corner of the piece against the solid world
//   (distance): impulses at the corners that are in, with restitution and Coulomb friction, the
//   piece pushed out by the deepest;
// - pieces in flight against each other: each one's corners against the other's planes;
// - a piece slow for DEBRIS_SLEEP_TIME freezes: solid from then on (pieces pile up on it).
// Each piece is a convex object of the world, so every pass (camera, shadow, GI, AO) sees it;
// while in flight it is moved every frame and left out of the queries (it would meet itself).

import gen "../shared/gen"
import "core:math"
import "core:math/linalg"
import "core:time"
import "scene"

DEBRIS_SUBSTEPS :: 4
DEBRIS_SLEEP_SPEED :: 0.1 // m/s
DEBRIS_SLEEP_SPIN :: 0.5 // rad/s
DEBRIS_SLEEP_TIME :: 0.3 // seconds slow before freezing
DEBRIS_MAX_SPIN :: 30.0

Debris :: struct {
	pieces:    [dynamic]Piece,
	params:    scene.Debris_Params,
	solver_ms: f64, // the last step's
	flying:    int,
}

Piece :: struct {
	id:          Id,
	planes:      [dynamic][4]f32, // own axes, about the centre of mass
	points:      [dynamic][3]f32, // corners, likewise
	radius:      f32, // of a ball round the corners
	mass:        f32,
	inv_inertia: [3]f32, // own axes (its box's)
	x:           [3]f32, // centre of mass, world
	q:           quaternion128,
	v, w:        [3]f32,
	still:       f32,
	frozen:      bool,
}

// Throws a piece (com: its centre of mass, world; planes and corners about it, the box's own faces
// first: gen.Piece_Shape, copied) at velocity v, spinning at spin (rad/s, world), its own faces in
// material and the rest in core (scene numbers). The world's debris params (the scene file's
// destruction.debris) give its density and how it bounces.
debris_add :: proc(w: ^World, p: ^gen.Piece_Shape, v, spin: [3]f32, material, core: int) -> bool {
	d := &w.debris.params
	piece := Piece {
		x    = p.com,
		q    = 1,
		v    = v,
		w    = spin,
		mass = max(d.density, 1) * p.volume,
	}
	piece.id = convex(
		w,
		p.com,
		linalg.MATRIX3F32_IDENTITY,
		p.planes[:],
		p.outer,
		p.lo,
		p.hi,
		material,
		core,
	)
	if piece.id == NO_ID do return false
	solid(w, piece.id, false)
	append(&piece.planes, ..p.planes[:])
	append(&piece.points, ..p.points[:])
	for c in p.points do piece.radius = max(piece.radius, linalg.length(c))
	e := p.hi - p.lo
	m := piece.mass / 12
	piece.inv_inertia =
		1 /
		([3]f32 {
					m * (e.y * e.y + e.z * e.z),
					m * (e.x * e.x + e.z * e.z),
					m * (e.x * e.x + e.y * e.y),
				})
	append(&w.debris.pieces, piece)
	return true
}

// One frame of the solver (dt seconds); the pieces in flight are moved
debris_step :: proc(w: ^World, dt: f32) {
	w.debris.solver_ms = 0
	if len(w.debris.pieces) == 0 do return
	start := time.tick_now()
	d := w.debris.params
	h := dt / DEBRIS_SUBSTEPS
	for _ in 0 ..< DEBRIS_SUBSTEPS {
		for &p in w.debris.pieces {
			if p.frozen do continue
			p.v.y -= d.gravity * h
			p.x += p.v * h
			spin := quaternion(w = 0, x = p.w.x, y = p.w.y, z = p.w.z) * p.q
			p.q = linalg.normalize(p.q + spin * quaternion128(0.5 * h))
			debris_contacts(w, &p, d.restitution, d.friction)
		}
		debris_pairs(w, d.friction)
	}
	w.debris.flying = 0
	for &p in w.debris.pieces {
		if p.frozen do continue
		if linalg.length(p.v) < DEBRIS_SLEEP_SPEED && linalg.length(p.w) < DEBRIS_SLEEP_SPIN do p.still += dt
		else do p.still = 0
		move_turned(w, p.id, p.x, linalg.matrix3_from_quaternion(p.q))
		if p.still >= DEBRIS_SLEEP_TIME {
			p.frozen = true
			p.v, p.w = {}, {}
			solid(w, p.id, true)
		} else {
			w.debris.flying += 1
		}
	}
	w.debris.solver_ms = time.duration_milliseconds(time.tick_since(start))
}

// Removes every piece
debris_clear :: proc(w: ^World) {
	for &p in w.debris.pieces {
		remove(w, p.id)
		delete(p.planes)
		delete(p.points)
	}
	clear(&w.debris.pieces)
	w.debris.flying = 0
}

@(private)
debris_contacts :: proc(w: ^World, p: ^Piece, restitution, friction: f32) {
	if dc, _ := distance(w, p.x); dc > p.radius + 0.02 do return // nothing within its reach
	R := linalg.matrix3_from_quaternion(p.q)
	diag := matrix[3, 3]f32{
		p.inv_inertia.x, 0, 0,
		0, p.inv_inertia.y, 0,
		0, 0, p.inv_inertia.z,
	}
	inv := R * diag * linalg.transpose(R)
	deepest: f32 = 0
	push: [3]f32
	for lp in p.points {
		r := R * lp
		at := p.x + r
		dist, _ := distance(w, at)
		if dist >= 0 do continue
		n := distance_normal(w, at)
		u := p.v + linalg.cross(p.w, r)
		vn := linalg.dot(u, n)
		if vn < 0 {
			e := restitution if vn < -1 else 0
			rn := linalg.cross(r, n)
			k := 1 / p.mass + linalg.dot(n, linalg.cross(inv * rn, r))
			j := -(1 + e) * vn / k
			p.v += n * (j / p.mass)
			p.w += inv * (rn * j)
			u = p.v + linalg.cross(p.w, r)
			vt := u - n * linalg.dot(u, n)
			lt := linalg.length(vt)
			if lt > 1e-6 {
				t := vt / lt
				rt := linalg.cross(r, t)
				kt := 1 / p.mass + linalg.dot(t, linalg.cross(inv * rt, r))
				jt := min(lt / kt, friction * j)
				p.v -= t * (jt / p.mass)
				p.w -= inv * (rt * jt)
			}
		}
		if -dist > deepest {
			deepest = -dist
			push = n
		}
	}
	if deepest > 0 {
		p.x += push * deepest * 0.8
		p.w *= 0.98 // rolling resistance, so pieces settle
	}
	if s := linalg.length(p.w); s > DEBRIS_MAX_SPIN do p.w *= DEBRIS_MAX_SPIN / s
}

@(private)
debris_pairs :: proc(w: ^World, friction: f32) {
	pieces := w.debris.pieces[:]
	for i in 0 ..< len(pieces) {
		a := &pieces[i]
		if a.frozen do continue
		for j in i + 1 ..< len(pieces) {
			b := &pieces[j]
			if b.frozen || linalg.length(b.x - a.x) >= a.radius + b.radius do continue
			debris_corners_in(a, b, friction)
			debris_corners_in(b, a, friction)
		}
	}
}

// a's corners inside b: pushed apart along b's face they are least deep under, with an impulse at
// the corner (no bounce) and friction
@(private)
debris_corners_in :: proc(a, b: ^Piece, friction: f32) {
	Ra := linalg.matrix3_from_quaternion(a.q)
	Rb := linalg.matrix3_from_quaternion(b.q)
	ia := Ra * matrix[3, 3]f32{
				a.inv_inertia.x, 0, 0,
				0, a.inv_inertia.y, 0,
				0, 0, a.inv_inertia.z,
			} * linalg.transpose(Ra)
	ib := Rb * matrix[3, 3]f32{
				b.inv_inertia.x, 0, 0,
				0, b.inv_inertia.y, 0,
				0, 0, b.inv_inertia.z,
			} * linalg.transpose(Rb)
	for lp in a.points {
		at := a.x + Ra * lp
		q := linalg.transpose(Rb) * (at - b.x)
		depth := f32(math.F32_MAX)
		normal: [3]f32
		for pl in b.planes {
			sd := linalg.dot(pl.xyz, q) - pl.w
			if sd >= 0 {
				depth = -1
				break // outside this face: not inside b
			}
			if -sd < depth {
				depth = -sd
				normal = pl.xyz
			}
		}
		if depth <= 0 do continue
		nw := Rb * normal // out of b, towards a
		ra, rb := at - a.x, at - b.x
		u := (a.v + linalg.cross(a.w, ra)) - (b.v + linalg.cross(b.w, rb))
		vn := linalg.dot(u, nw)
		k :=
			1 / a.mass +
			1 / b.mass +
			linalg.dot(
				nw,
				linalg.cross(ia * linalg.cross(ra, nw), ra) +
				linalg.cross(ib * linalg.cross(rb, nw), rb),
			)
		if vn < 0 {
			j := -vn / k
			imp := nw * j
			a.v += imp / a.mass
			a.w += ia * linalg.cross(ra, imp)
			b.v -= imp / b.mass
			b.w -= ib * linalg.cross(rb, imp)
			u = (a.v + linalg.cross(a.w, ra)) - (b.v + linalg.cross(b.w, rb))
			vt := u - nw * linalg.dot(u, nw)
			lt := linalg.length(vt)
			if lt > 1e-6 {
				t := vt / lt
				kt :=
					1 / a.mass +
					1 / b.mass +
					linalg.dot(
						t,
						linalg.cross(ia * linalg.cross(ra, t), ra) +
						linalg.cross(ib * linalg.cross(rb, t), rb),
					)
				jt := min(lt / kt, friction * j)
				a.v -= t * (jt / a.mass)
				a.w -= ia * linalg.cross(ra, t * jt)
				b.v += t * (jt / b.mass)
				b.w += ib * linalg.cross(rb, t * jt)
			}
		}
		wa, wb := 1 / a.mass, 1 / b.mass
		move := nw * (0.8 * depth / (wa + wb))
		a.x += move * wa
		b.x -= move * wb
	}
}
