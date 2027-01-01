package gen

// The house generator (v0, 2026-12-10; docs/PROCEDURAL_OBJECTS.md, M2): parameters in, scene
// shapes out (shape.Shape, convex or boxes, each with its material's number in
// House_Params.materials). The same parameters always give the same shapes.
//
// A house is volumes (blocks with a gable roof) of storeys. Each storey's walls are slabs
// `wall` thick inside its outline (rooms stay empty, so a door can open onto an inside later),
// cut round the openings whose pane lies in the wall; storeys above the first have a floor
// band below them, the top one gable walls up to its ridge and a roof of two slabs. Openings
// are panes. Everything else on the house (beams, frames, chimney, stair ...) is a list of
// convex pieces, each on the facade of a storey it sits on and kept in that facade's own frame
// (u along it 0..1, v up the storey 0..1, w metres out of the wall's face), so it moves and
// stretches with its wall when a volume changes; a piece with no side is in the house's frame.
//
// Frames: ZSE's (y up), metres; volumes' x and z are their ground storey's outer faces.
// Facades: "x0" is the face at the volume's lowest x, "x1" its highest, "z0", "z1" likewise;
// u runs along +z on x faces and +x on z faces, from the storey's lowest corner.
//
// Pieces have other frames too (M4, so a mutated house keeps them in place; house_piece_frame):
// "gable" (on a gable facade above the eaves: v over the gable's rise, so they follow its pitch),
// "roof" (under or on a volume's roof: u along the ridge, v over the roof's rise from its top at
// the walls' faces, w across from the ridge over the half span), or an anchor (whole objects
// such as a stair or a chimney: rigid, at a facade's end or a point on the roof).
//
// house_mutate varies a house within the ranges its parameters declare (House_Mutation), from a
// seed: the same seed, the same house. house_check lists what is wrong with one.
//
// The parameters of House2 (Medieval House Pack) are fitted by courtyard/house/fit/fit_house.py,
// whose frames must stay as here (storey_boxes, facade_frame, house_piece_frame).

import sh "../shape"
import "core:encoding/json"
import "core:math"
import "core:math/linalg"
import "core:os"

House_Params :: struct {
	materials: []string, // names; every number below is an index into this
	wall:      f32, // wall slabs' thickness
	pane:      f32, // panes' thickness
	floor:     int, // the floor bands' material
	volumes:   []House_Volume,
	openings:  []House_Opening,
	anchors:   []House_Anchor,
	pieces:    []House_Piece,
	mutation:  House_Mutation,
	trace:     House_Trace,
	// recipes and variants (2026-12-25; house_recipes.odin)
	tiles:     Tiles,
	masonry:   House_Masonry,
	brickwork: Brickwork, // (brickwork.odin)
	variants:  []House_Choice,
	picked:    map[string]string,
	joints:    []House_Joint, // what turns on it (2026-12-30, the gyrocopter)
	pilot:     House_Pilot, // who sits on it
	seat:      House_Seat, // where one sits on it (2026-12-30)
	source:    ^House_Params `json:"-"`, // as its file says, before any choice
}

// A part that turns, of a file of its own (as this one's form; its middle its turning point), and what is seen of it when it is
// too fast to be seen itself (src/demos/town/rotors.odin). Two blades, opposite each other
House_Joint :: struct {
	name:    string,
	params:  string, // from this file's folder
	at:      [3]f32, // its middle here
	axis:    [3]f32, // it turns about, unit
	along:   [3]f32, // the first blade's way outwards as its file has it, unit, square to the axis
	full:    f32, // turns a second at full speed
	seconds: f32, // from standing to that
	lift:    f32, // the blades' height over its middle, along the axis
	rise:    f32, // and by how much they rise a metre outwards
	thick:   f32, // their thickness
	bands:   []House_Band, // from the middle outwards; a later one lies over an earlier one (at most 4)
	steers:  f32, // degrees: no rotor but turned with the steering, this far at full steer (then name, params, at and axis alone count)
}

House_Seat :: struct {
	eye, forward: [3]f32, // its eyes, and the way it looks, unit ({}: no seat)
}

// A goblin on it (goblin.odin), held to it at these places of its own frame (src/demos/town/goblins.odin)
House_Pilot :: struct {
	goblins: string, // the goblins' file, from this file's folder (none: nobody)
	kind:    int,
	size:    f32, // times the kind's own
	yaw:     f32, // degrees: it faces (sin, cos) of it in plan
	hips:    [3]f32,
	hands:   [2][3]f32, // the middle of each grip, on a bar across its way; the first on the side its own x points to
	feet:    [2][3]f32, // its ankles
	lean:    f32, // degrees, forwards
	toes:    f32, // degrees, up
	pivot:   [3]f32, // what its grips' bar turns about, steering (a joint that `steers`)
	axis:    [3]f32,
	bar:     f32, // degrees, at full steer: the bar
	head:    f32, // and the head
}

House_Band :: struct {
	material: int, // the part's file's
	from, to: f32, // m from the middle
	wide:     [2]f32, // half its width at each
	second:   f32, // where the second blade's ends (0: as the first)
}

// Which pieces the traced passes may leave out (sh.Shape): a piece is fine (the camera's only) when
// it is small (its middle size under small: handles, hinges, log ends), relief (shadow rays meet it,
// GI and AO rays don't) when none of its corners stands further than relief off the house's walls,
// roofs and panes (beams in a wall, frames). 0 takes the default, below 0 none.
House_Trace :: struct {
	relief: f32, // metres (default 0.08)
	small:  f32, // metres (default 0.05)
}

// What house_mutate may change, as ranges (low, high) at amount 1; ranges left 0 mean no change
House_Mutation :: struct {
	width:  [2]f32, // the footprint's scale along x (about its middle)
	depth:  [2]f32, // and along z
	storey: [2]f32, // every storey's height, as a scale
	jetty:  [2]f32, // how far upper storeys jut out, as a scale
	pitch:  [2]f32, // degrees added to every gable's and roof's pitch
	eaves:  [2]f32, // the roofs' overhangs, as a scale
	ground: []string, // materials a ground storey's walls may take (added to materials if new)
	upper:  []string, // and an upper storey's
}

// Where an object's pieces are kept, rigid: "wall": a facade's point at u (0..1) on the storey's
// foot, pieces' along and out in metres and up in the storey's heights; "roof": the point of an
// eaves facade at u, d metres in from its face, on the roof's top, pieces in metres
House_Anchor :: struct {
	name:   string,
	kind:   string,
	volume: int,
	storey: int,
	side:   string,
	u, d:   f32,
}

House_Volume :: struct {
	x, z:    [2]f32, // the ground storey's outer faces
	storeys: []House_Storey, // from the ground up
	ridge:   string, // "x" or "z": the ridge's axis
	pitch:   f32, // degrees: the gable walls' slope
	roof:    House_Roof,
}

House_Storey :: struct {
	height:   f32, // its walls (the top one's to the eaves)
	gap:      f32, // the floor band below it (the first: how high it stands)
	out:      [4]f32, // how far it juts out past the storey below: x0, x1, z0, z1
	material: int,
}

House_Roof :: struct {
	material:  int,
	pitch:     f32, // degrees
	lift:      f32, // its top over the walls' outer edge at the eaves
	eaves:     f32, // how far it runs past the eaves' walls
	ends:      [2]f32, // how far it runs past each end along the ridge (lowest, highest), at the eaves
	thickness: f32,
	sag:       [2]f32, // how far its top drops at mid-length (a parabola along it): at the ridge, at the eaves
	lean:      f32, // how much further each end runs out at the ridge than at the eaves
}

House_Opening :: struct {
	name:     string,
	material: int,
	volume:   int,
	storey:   int,
	side:     string,
	u, v:     [2]f32, // the pane's rectangle in its facade's frame
	out:      f32, // how far the pane stands out of the wall (below 0: in it, which cuts a hole)
	hole:     [4]f32, // the hole's u0, u1, v0, v1 where it isn't the pane's (all 0: the pane's)
	open:     bool, // the wall is cut behind it though it stands out of it (NME, 2026-12-23: see-through glass; set by the engine)
}

House_Piece :: struct {
	name:        string,
	material:    int,
	volume:      int,
	storey:      int,
	side:        string, // "": the house's frame (unless frame or anchor say otherwise)
	frame:       string, // "": the facade's; "gable", "roof" (see the top)
	anchor:      int, // 1-based into anchors; 0: none
	planes:      [][4]f32, // inside where dot(xyz, (u, v, w)) <= w
	corners:     [][3]f32,
	// "": convex (planes and corners); "capsule" (pass 2, 2026-12-19: chimney pipes): corners are
	// its two ends in the frame, radius in metres, no planes
	kind:        string,
	radius:      f32,
	// pass 3 (2026-12-20): the planes (indices into planes) that take the material core instead,
	// e.g. a beam's or a plank's sawn ends (end grain) or a shutter's front (its painted knob).
	// They become the shape's inner planes (Shape.inner, Shape.core), placed after the others.
	core:        int,
	core_planes: []int,
	// made by a recipe (house_recipes.odin): its shape, in the house's frame
	made:        bool `json:"-"`,
	shape:       sh.Shape `json:"-"`,
}

house_load :: proc(path: string, allocator := context.allocator) -> (p: House_Params, ok: bool) {
	data, err := os.read_entire_file(path, allocator)
	if err != nil {
		return
	}
	if json.unmarshal(data, &p, allocator = allocator) != nil do return
	source := new_clone(p, allocator)
	p = house_choose(source, allocator = allocator)
	if len(p.masonry.walls) > 0 && (p.masonry.stone.x <= 0 || len(p.masonry.materials) == 0) do return p, false // half a recipe is a mistake in the file
	if p.tiles.kind != "" && (p.tiles.width <= 0 || p.tiles.row <= 0 || len(p.tiles.materials) == 0) do return p, false
	if len(p.brickwork.stacks) > 0 && (p.brickwork.brick.x <= 0 || p.brickwork.brick.y <= 0 || len(p.brickwork.materials) == 0) do return p, false
	if len(p.brickwork.walls) > 0 && (p.brickwork.brick.x <= 0 || p.brickwork.brick.y <= 0 || len(p.brickwork.materials) == 0) do return p, false
	for w in p.brickwork.walls do if w.volume < 0 || w.volume >= len(p.volumes) || (w.old > 0 && (w.brick.x <= 0 || w.brick.y <= 0 || len(w.materials) == 0)) do return p, false
	for s in p.brickwork.stacks do if len(s.levels) < 2 || s.volume < 0 || s.volume >= len(p.volumes) do return p, false
	house_expand(&p, allocator)
	return p, true
}

// A storey's walls' outer faces (lo, hi corners) and, for the top storey, its gable's top
storey_boxes :: proc(v: House_Volume, allocator := context.temp_allocator) -> []Storey_Box {
	out := make([]Storey_Box, len(v.storeys), allocator)
	lo := [3]f32{v.x[0], 0, v.z[0]}
	hi := [3]f32{v.x[1], 0, v.z[1]}
	base: f32
	for s, i in v.storeys {
		base += s.gap
		lo -= {s.out[0], 0, s.out[2]}
		hi += {s.out[1], 0, s.out[3]}
		lo.y, hi.y = base, base + s.height
		gable := hi.y
		if i == len(v.storeys) - 1 {
			gable += half_span(v, lo, hi) * math.tan(math.to_radians(v.pitch))
		}
		out[i] = {lo, hi, gable}
		base = hi.y
	}
	return out
}

Storey_Box :: struct {
	lo, hi: [3]f32,
	gable:  f32,
}

Facade :: struct {
	o, along, out:  [3]f32,
	length, height: f32,
}

facade_frame :: proc(b: Storey_Box, side: string) -> Facade {
	h := b.hi.y - b.lo.y
	switch side {
	case "x0":
		return {{b.lo.x, b.lo.y, b.lo.z}, {0, 0, 1}, {-1, 0, 0}, b.hi.z - b.lo.z, h}
	case "x1":
		return {{b.hi.x, b.lo.y, b.lo.z}, {0, 0, 1}, {1, 0, 0}, b.hi.z - b.lo.z, h}
	case "z0":
		return {{b.lo.x, b.lo.y, b.lo.z}, {1, 0, 0}, {0, 0, -1}, b.hi.x - b.lo.x, h}
	case "z1":
		return {{b.lo.x, b.lo.y, b.hi.z}, {1, 0, 0}, {0, 0, 1}, b.hi.x - b.lo.x, h}
	}
	panic("house: a side is x0, x1, z0 or z1")
}

@(private)
half_span :: proc(v: House_Volume, lo, hi: [3]f32) -> f32 {
	return (hi.z - lo.z) / 2 if v.ridge == "x" else (hi.x - lo.x) / 2
}

@(private)
SIDES := [4]string{"x0", "x1", "z0", "z1"}

// The house's shapes, in the house's frame (move them with house_place). Planes are allocated
// with allocator and must live as long as the shapes do (engine.field_add keeps them).
house_generate :: proc(p: House_Params, allocator := context.allocator) -> [dynamic]sh.Shape {
	shapes := make([dynamic]sh.Shape, allocator)
	for v, vi in p.volumes {
		boxes := storey_boxes(v)
		for b, si in boxes {
			s := v.storeys[si]
			if si > 0 && s.gap > 0 { 	// the floor band: under the whole storey, jetty included
				append(&shapes, box(b.lo - {0, s.gap, 0}, {b.hi.x, b.lo.y, b.hi.z}, p.floor))
			}
			for side in SIDES {
				f := facade_frame(b, side)
				walls(&shapes, p, f, vi, si, side, s.material)
			}
			if si == len(boxes) - 1 {
				if v.pitch > 0 do gables(&shapes, p, v, b, s.material, allocator) // (0: no gables, its roof is among the pieces)
				if v.roof.thickness > 0 do roof(&shapes, p, v, b, allocator)
			}
		}
	}
	for o in p.openings {
		f := facade_frame(storey_boxes(p.volumes[o.volume])[o.storey], o.side)
		a :=
			f.o +
			f.along * (f.length * o.u[0]) +
			{0, f.height * o.v[0], 0} +
			f.out * (o.out - p.pane / 2)
		b :=
			f.o +
			f.along * (f.length * o.u[1]) +
			{0, f.height * o.v[1], 0} +
			f.out * (o.out + p.pane / 2)
		append(&shapes, box(linalg.min(a, b), linalg.max(a, b), o.material))
	}
	n_core := len(shapes) // walls, roofs, panes: what the pieces' relief is measured from
	relief := p.trace.relief if p.trace.relief != 0 else 0.08
	small := p.trace.small if p.trace.small != 0 else 0.05
	for pc in p.pieces {
		if pc.made {
			append(&shapes, pc.shape)
			continue
		}
		planes := make([][4]f32, len(pc.planes), allocator)
		corners := make([][3]f32, len(pc.corners), context.temp_allocator)
		fr := house_piece_frame(p, pc)
		for c, i in pc.corners {
			corners[i] = fr.o + fr.axes[0] * c.x + fr.axes[1] * c.y + fr.axes[2] * c.z
		}
		shallow := relief > 0
		for c in corners {
			if !shallow do break
			near := f32(math.F32_MAX)
			for s in shapes[:n_core] do near = min(near, core_distance(s, c))
			shallow = near <= relief
		}
		if pc.kind == "capsule" {
			s := sh.Shape {
				kind     = .Capsule,
				material = pc.material,
				core     = pc.material,
				center   = corners[0],
				size     = corners[1],
				round    = pc.radius,
			}
			s.fine = small > 0 && 2 * pc.radius < small
			s.relief = shallow && !s.fine
			append(&shapes, s)
			continue
		}
		for q, i in pc.planes {
			n: [3]f32
			for a in 0 ..< 3 {
				n += fr.axes[a] * (q[a] / linalg.dot(fr.axes[a], fr.axes[a]))
			}
			planes[i] = {n.x, n.y, n.z, q.w + linalg.dot(n, fr.o)}
		}
		inner: []bool
		if len(pc.core_planes) > 0 { 	// the core planes last (NME: the first `outer` planes are own faces)
			is_core := make([]bool, len(planes), context.temp_allocator)
			for i in pc.core_planes do if i >= 0 && i < len(planes) do is_core[i] = true
			ordered := make([][4]f32, len(planes), allocator)
			inner = make([]bool, len(planes), allocator)
			k := 0
			for pass in ([]bool{false, true}) {
				for q, i in planes {
					if is_core[i] == pass {
						ordered[k], inner[k] = q, pass
						k += 1
					}
				}
			}
			planes = ordered
		}
		s := convex(planes, corners, pc.material)
		if inner != nil {
			s.core, s.inner = pc.core, inner
		}
		e := s.size
		mid := max(min(e.x, e.y), min(max(e.x, e.y), e.z)) * 2 // the middle of its three sizes
		s.fine = small > 0 && mid < small
		s.relief = shallow && !s.fine
		if inner == nil do s = lean(s, allocator) // (inner faces are counted by their planes: those keep them all)
		append(&shapes, s)
	}
	return shapes
}

@(private)
// The same solid without the planes its box already is (2026-12-25): a shape is its planes WITHIN its box, everywhere in NME, and the
// box is tested first, so those were tested twice. A plain beam: none of its 6 left, a box. Its box is made exact for it.
lean :: proc(s: sh.Shape, allocator := context.allocator) -> sh.Shape {
	h := s.size - 1e-3
	kept := make([dynamic][4]f32, 0, len(s.planes), allocator)
	next: for q in s.planes {
		for a in 0 ..< 3 do if abs(q[a]) > 0.99995 && abs(q.w - h[a]) < 5e-4 do continue next
		for o in kept do if linalg.dot(o.xyz, q.xyz) > 0.99999 && abs(o.w - q.w) < 5e-4 do continue next
		append(&kept, q)
	}
	r := s
	r.size, r.planes = h, kept[:]
	if len(kept) == 0 do r.kind = .Box
	return r
}

// A convex piece's shape in the house's frame
@(private)
piece_shape :: proc(p: House_Params, pc: House_Piece, allocator := context.allocator) -> sh.Shape {
	fr := house_piece_frame(p, pc)
	planes := make([][4]f32, len(pc.planes), allocator)
	corners := make([][3]f32, len(pc.corners), context.temp_allocator)
	for c, i in pc.corners do corners[i] = fr.o + fr.axes[0] * c.x + fr.axes[1] * c.y + fr.axes[2] * c.z
	for q, i in pc.planes {
		n: [3]f32
		for a in 0 ..< 3 do n += fr.axes[a] * (q[a] / linalg.dot(fr.axes[a], fr.axes[a]))
		planes[i] = {n.x, n.y, n.z, q.w + linalg.dot(n, fr.o)}
	}
	return convex(planes, corners, pc.material)
}

// How far p lies outside a wall, roof or pane shape (boxes exactly; convex shapes by their
// farthest plane, which is never more than the distance)
@(private)
core_distance :: proc(s: sh.Shape, p: [3]f32) -> f32 {
	t := s.turn if s.turn != {} else linalg.MATRIX3F32_IDENTITY
	l := linalg.transpose(t) * (p - s.center)
	if s.kind == .Convex {
		d := -f32(math.F32_MAX)
		for q in s.planes do d = max(d, linalg.dot(q.xyz, l) - q.w)
		return d
	}
	q := linalg.abs(l) - s.size
	return linalg.length(linalg.max(q, 0)) + min(max(q.x, q.y, q.z), 0)
}

// A piece's frame: its points are o + axes[0] u + axes[1] v + axes[2] w (axes at right angles)
Piece_Frame :: struct {
	o:    [3]f32,
	axes: [3][3]f32,
}

house_piece_frame :: proc(p: House_Params, pc: House_Piece) -> Piece_Frame {
	up := [3]f32{0, 1, 0}
	if pc.anchor > 0 {
		a := p.anchors[pc.anchor - 1]
		v := p.volumes[a.volume]
		b := storey_boxes(v)[a.storey]
		f := facade_frame(b, a.side)
		o := f.o + f.along * (f.length * a.u)
		if a.kind == "roof" {
			o -= f.out * a.d
			o.y = b.hi.y + v.roof.lift + a.d * math.tan(math.to_radians(v.roof.pitch))
			return {o, {f.along, up, f.out}}
		}
		return {o, {f.along, up * f.height, f.out}}
	}
	if pc.side == "" && pc.frame == "" {
		return {{}, {{1, 0, 0}, up, {0, 0, 1}}}
	}
	v := p.volumes[pc.volume]
	b := storey_boxes(v)[pc.storey]
	if pc.frame == "roof" {
		along := [3]f32{1, 0, 0} if v.ridge == "x" else {0, 0, 1}
		across := [3]f32{0, 0, 1} if v.ridge == "x" else {1, 0, 0}
		half := half_span(v, b.lo, b.hi)
		mid := (b.lo + b.hi) / 2
		o :=
			along * linalg.dot(b.lo, along) +
			across * linalg.dot(mid, across) +
			up * (b.hi.y + v.roof.lift)
		rise := half * math.tan(math.to_radians(v.roof.pitch))
		return {o, {along * linalg.dot(b.hi - b.lo, along), up * rise, across * half}}
	}
	f := facade_frame(b, pc.side)
	if pc.frame == "gable" {
		return {f.o + up * f.height, {f.along * f.length, up * (b.gable - b.hi.y), f.out}}
	}
	return {f.o, {f.along * f.length, up * f.height, f.out}}
}

// Moves and turns shapes made in the house's frame: about the vertical by yaw (degrees), then
// by offset
house_place :: proc(shapes: []sh.Shape, offset: [3]f32, yaw: f32) {
	r := linalg.matrix3_rotate_f32(math.to_radians(yaw), {0, 1, 0})
	for &s in shapes {
		s.center = r * s.center + offset
		s.turn = r * (s.turn if s.turn != {} else linalg.MATRIX3F32_IDENTITY)
	}
}

// An axis-aligned box from its corners
@(private)
box :: proc(lo, hi: [3]f32, material: int) -> sh.Shape {
	return {
		kind = .Box,
		material = material,
		core = material,
		center = (lo + hi) / 2,
		size = (hi - lo) / 2,
	}
}

// A convex shape from world planes (inside where dot(xyz, p) <= w; normalized here, in place)
// and its corners: turned to the tightest box round them along two of its faces' normals (a
// diagonal brace's box lies along it: as an upright box round it, it had drawn the shape map's
// quads several times larger than the brace), its planes in those axes
@(private)
convex :: proc(planes: [][4]f32, corners: [][3]f32, material: int) -> sh.Shape {
	for &q in planes {
		q /= linalg.length(q.xyz)
	}
	best := linalg.MATRIX3F32_IDENTITY
	best_v := f32(math.F32_MAX)
	lo_b, hi_b: [3]f32
	try :: proc(axes: matrix[3, 3]f32, corners: [][3]f32) -> (lo, hi: [3]f32) {
		lo = {math.F32_MAX, math.F32_MAX, math.F32_MAX}
		hi = -lo
		for q in corners {
			l := linalg.transpose(axes) * q
			lo, hi = linalg.min(lo, l), linalg.max(hi, l)
		}
		return
	}
	{
		lo, hi := try(best, corners)
		e := hi - lo
		best_v, lo_b, hi_b = e.x * e.y * e.z * 0.999, lo, hi // upright when it is as tight
	}
	for i in 0 ..< len(planes) {
		for j in i + 1 ..< len(planes) {
			a := planes[i].xyz
			b := planes[j].xyz - a * linalg.dot(planes[j].xyz, a)
			if linalg.length(b) < 1e-3 do continue
			b = linalg.normalize(b)
			c := linalg.cross(a, b)
			axes := matrix[3, 3]f32{
				a.x, b.x, c.x,
				a.y, b.y, c.y,
				a.z, b.z, c.z,
			}
			lo, hi := try(axes, corners)
			e := hi - lo
			if v := e.x * e.y * e.z; v < best_v {
				best, best_v, lo_b, hi_b = axes, v, lo, hi
			}
		}
	}
	c := best * ((lo_b + hi_b) / 2)
	for &q in planes {
		q.w -= linalg.dot(q.xyz, c)
		q.xyz = linalg.transpose(best) * q.xyz
	}
	return {
		kind = .Convex,
		material = material,
		core = material,
		center = c,
		size = (hi_b - lo_b) / 2 + 1e-3,
		turn = best,
		planes = planes,
	}
}

// A storey's wall on one side: a slab inside the outline, in pieces round the openings whose
// pane lies in it
@(private)
walls :: proc(
	shapes: ^[dynamic]sh.Shape,
	p: House_Params,
	f: Facade,
	vi, si: int,
	side: string,
	material: int,
) {
	holes := make([dynamic][4]f32, context.temp_allocator) // u0, u1, v0, v1
	for o in p.openings {
		if o.volume == vi &&
		   o.storey == si &&
		   o.side == side &&
		   (o.out < 0 && o.out > -p.wall || o.open) {
			append(&holes, o.hole if o.hole != {} else [4]f32{o.u[0], o.u[1], o.v[0], o.v[1]})
		}
	}
	// by u (few: insertion sort)
	for i in 1 ..< len(holes) {
		for j := i; j > 0 && holes[j].x < holes[j - 1].x; j -= 1 {
			holes[j], holes[j - 1] = holes[j - 1], holes[j]
		}
	}
	slab :: proc(
		shapes: ^[dynamic]sh.Shape,
		p: House_Params,
		f: Facade,
		u0, u1, v0, v1: f32,
		material: int,
	) {
		if u1 - u0 < 1e-4 || v1 - v0 < 1e-4 {
			return
		}
		a := f.o + f.along * (f.length * u0) + {0, f.height * v0, 0}
		b := f.o + f.along * (f.length * u1) + {0, f.height * v1, 0} - f.out * p.wall
		append(shapes, box(linalg.min(a, b), linalg.max(a, b), material))
	}
	// x faces' walls run between the z faces' (overlapping, the end of one lay in the other's
	// face: Cycles' rays leaving one met the other at once, a dark strip by every corner)
	end := p.wall / f.length if side == "x0" || side == "x1" else 0
	u := end
	for h in holes {
		slab(shapes, p, f, u, max(h.x, end), 0, 1, material)
		slab(shapes, p, f, max(h.x, end), min(h.y, 1 - end), 0, h.z, material)
		slab(shapes, p, f, max(h.x, end), min(h.y, 1 - end), h.w, 1, material)
		u = min(h.y, 1 - end)
	}
	slab(shapes, p, f, u, 1 - end, 0, 1, material)
}

// The top storey's two gable walls: triangles from the eaves to the ridge, wall thick
@(private)
gables :: proc(
	shapes: ^[dynamic]sh.Shape,
	p: House_Params,
	v: House_Volume,
	b: Storey_Box,
	material: int,
	allocator := context.allocator,
) {
	ends := [2]string{"x0", "x1"} if v.ridge == "x" else [2]string{"z0", "z1"}
	k := math.tan(math.to_radians(v.pitch))
	for side in ends {
		f := facade_frame(b, side)
		up := [3]f32{0, 1, 0}
		mid := f.o + f.along * (f.length / 2)
		planes := make([][4]f32, 5, allocator)
		planes[0] = plane(f.out, mid) // outer face
		planes[1] = plane(-f.out, mid - f.out * p.wall)
		planes[2] = plane(-up, {0, b.hi.y, 0}) // above the eaves
		apex := mid + up * (b.gable - b.lo.y)
		planes[3] = plane(up + f.along * k, apex) // the two slopes
		planes[4] = plane(up - f.along * k, apex)
		corners := [6][3]f32{}
		for d, i in ([2]f32{0, p.wall}) {
			corners[3 * i] = f.o + up * (b.hi.y - b.lo.y) - f.out * d
			corners[3 * i + 1] = corners[3 * i] + f.along * f.length
			corners[3 * i + 2] = apex - f.out * d
		}
		append(shapes, convex(planes, corners[:], material))
	}
}

// The roof: two slabs meeting at the ridge, cut square at the eaves and the ends (upright, leaning
// out towards the ridge by lean: still one plane each, 2026-12-19); one that sags (2026-12-12:
// House2's roof is a warped sheet) as ROOF_SEGMENTS pieces along it
@(private)
roof :: proc(
	shapes: ^[dynamic]sh.Shape,
	p: House_Params,
	v: House_Volume,
	b: Storey_Box,
	allocator := context.allocator,
) {
	r := v.roof
	if r.sag != {} {
		warped_roof(shapes, v, b, allocator)
		return
	}
	along := [3]f32{1, 0, 0} if v.ridge == "x" else {0, 0, 1}
	across := [3]f32{0, 0, 1} if v.ridge == "x" else {1, 0, 0}
	up := [3]f32{0, 1, 0}
	half := half_span(v, b.lo, b.hi)
	mid := (b.lo + b.hi) / 2
	k := math.tan(math.to_radians(r.pitch))
	top := b.hi.y + r.lift + half * k // the top surface's ridge
	a0 := linalg.dot(b.lo, along) - r.ends[0]
	a1 := linalg.dot(b.hi, along) + r.ends[1]
	reach := half + r.eaves
	drop := r.thickness * math.sqrt(1 + k * k) // the slab's thickness, measured upright
	for s in ([2]f32{-1, 1}) {
		dir := across * s // down the slope, in plan
		ridge := mid * (1 - along - up) + up * top // on the ridge line (along: any)
		line := ridge * (1 - along - up)
		planes := make([][4]f32, 6, allocator)
		planes[0] = plane(up + dir * k, ridge) // top
		planes[1] = plane(-(up + dir * k), ridge - up * drop) // underside
		planes[2] = plane(-dir, ridge) // the ridge's upright plane
		planes[3] = plane(dir, ridge + dir * reach) // the eaves, cut upright
		planes[4] = plane(-along + dir * (r.lean / reach), line + along * (a0 - r.lean))
		planes[5] = plane(along + dir * (r.lean / reach), line + along * (a1 + r.lean))
		corners: [8][3]f32
		for i in 0 ..< 8 {
			d := reach if i & 2 != 0 else 0
			x := (a1 + r.lean * (1 - d / reach)) if i & 1 != 0 else (a0 - r.lean * (1 - d / reach))
			y := top - d * k - (drop if i & 4 != 0 else 0)
			corners[i] = ridge * (1 - along - up) + along * x + dir * d + up * y
		}
		append(shapes, convex(planes, corners[:], r.material))
	}
}

ROOF_SEGMENTS :: 4

@(private)
warped_roof :: proc(
	shapes: ^[dynamic]sh.Shape,
	v: House_Volume,
	b: Storey_Box,
	allocator := context.allocator,
) {
	r := v.roof
	along := [3]f32{1, 0, 0} if v.ridge == "x" else {0, 0, 1}
	across := [3]f32{0, 0, 1} if v.ridge == "x" else {1, 0, 0}
	up := [3]f32{0, 1, 0}
	half := half_span(v, b.lo, b.hi)
	mid := (b.lo + b.hi) / 2
	k := math.tan(math.to_radians(r.pitch))
	top := b.hi.y + r.lift + half * k
	a0 := linalg.dot(b.lo, along) - r.ends[0]
	a1 := linalg.dot(b.hi, along) + r.ends[1]
	reach := half + r.eaves
	drop := r.thickness * math.sqrt(1 + k * k)
	line := mid * (1 - along - up) // the ridge's line in plan (along and up: 0)
	for s in ([2]f32{-1, 1}) {
		dir := across * s
		R, E: [ROOF_SEGMENTS + 1][3]f32 // on the ridge, on the eaves
		for i in 0 ..= ROOF_SEGMENTS {
			f := f32(i) / ROOF_SEGMENTS
			w := 1 - (2 * f - 1) * (2 * f - 1)
			R[i] =
				line + along * math.lerp(a0 - r.lean, a1 + r.lean, f) + up * (top - r.sag[0] * w)
			E[i] =
				line +
				along * math.lerp(a0, a1, f) +
				dir * reach +
				up * (top - reach * k - r.sag[1] * w)
		}
		// a segment between two cross-lines is one piece (as two triangles each its box was twice
		// its area: NME's GI rays and shadows took 0.65 ms more): its twisted top folded along the
		// higher diagonal (below both its triangles' planes), its underside the same corners
		// dropped, folded along the lower one, so the pieces meet exactly at the cross-lines
		for i in 0 ..< ROOF_SEGMENTS {
			q := [4][3]f32{R[i], R[i + 1], E[i + 1], E[i]}
			up_diag := (q[0].y + q[2].y) >= (q[1].y + q[3].y) // the diagonal 0-2 is the higher
			hi_t := up_diag ? [2][3]int{{0, 1, 2}, {0, 2, 3}} : [2][3]int{{0, 1, 3}, {1, 2, 3}}
			lo_t := up_diag ? [2][3]int{{0, 1, 3}, {1, 2, 3}} : [2][3]int{{0, 1, 2}, {0, 2, 3}}
			planes := make([][4]f32, 8, allocator)
			for t, j in hi_t {
				n := linalg.cross(q[t[1]] - q[t[0]], q[t[2]] - q[t[0]])
				planes[j] = plane(n if n.y > 0 else -n, q[t[0]]) // top
			}
			for t, j in lo_t {
				n := linalg.cross(q[t[1]] - q[t[0]], q[t[2]] - q[t[0]])
				planes[2 + j] = plane(-n if n.y > 0 else n, q[t[0]] - up * drop) // underside
			}
			c := (q[0] + q[1] + q[2] + q[3]) / 4
			for j in 0 ..< 4 { 	// upright sides through each edge
				a, b := q[j], q[(j + 1) % 4]
				m := linalg.cross(b - a, up)
				if linalg.dot(m, c - a) > 0 {
					m = -m
				}
				planes[4 + j] = plane(m, a)
			}
			corners: [8][3]f32
			for j in 0 ..< 4 {
				corners[j], corners[4 + j] = q[j], q[j] - up * drop
			}
			append(shapes, convex(planes, corners[:], r.material))
		}
	}
}

// The plane through point q facing n (inside where dot(n, p) <= dot(n, q))
@(private)
plane :: proc(n, q: [3]f32) -> [4]f32 {
	return {n.x, n.y, n.z, linalg.dot(n, q)}
}
