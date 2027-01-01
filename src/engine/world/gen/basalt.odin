// Cliffs of basalt columns along a maze's walls (2026-12-24): parameters in, shapes out. The pattern is
// ZSE's (rooms/cliffs-bake.glsl: a jittered power diagram, wider, unequal and squarer in patches; the
// walls bent and bulging; the front row broken away or off low in places; heaps of broken pieces at
// the foot), but every column and piece is a solid of its own, met exactly, not a texture of the plan
// marched through. Its frame: the map's corner at 0, x and z 0 .. basalt_size, y up.
// ZSE's right hand lies the other way (looking along z, its right is x, here it is -x): laid out by its numbers the
// maze came out as in a mirror (the user saw it). All is worked out in ZSE's plan and handed out with x turned round
// (mirrored): the columns, the torches' places, the camps. The columns given back to it are the turned ones.
package gen

import sh "../shape"
import "core:encoding/json"
import "core:math"
import "core:math/linalg"
import "core:math/rand"
import "core:os"
import "core:slice"

Basalt_Params :: struct {
	seed:                      u64, // the maze's (the pattern of the columns stays the same)
	nodes:                     int,
	plazas:                    int,
	loops:                     f32, // the share of the walls left that are opened too
	node, wall:                f32, // m: a node's width, a wall's
	border:                    f32, // m: rock round it all
	column:                    f32, // m: a column's width, centre to centre
	jitter:                    f32, // how irregular (0: perfect hexagons)
	joint:                     f32, // m: the gap between two columns
	merge:                     f32, // the most of the sites that may be left out (wider columns), a third at 1
	unequal:                   f32, // m²: a column's weight at most
	square:                    f32, // how far the rows line up where most square
	missing:                   f32, // the share of the front columns broken away (one or two rows)
	stumps:                    f32, // and broken off low
	block:                     f32, // m: a stump's blocks
	wander, warp, bulge:       f32, // m: how far the walls wander, bend and bulge
	top, top_var, cleft:       f32, // m: the height, how much more in places, how deep the clefts
	rim_top, rim_var:          f32, // m: the same round the edge
	rubble_cell:               f32, // m: the pieces' cells (0: none)
	torches, torches_spread:   int, // how many on the walls, give or take
	torch_height:              f32, // m: their heads'
	material, rubble_material: string,
}

BASALT_DEFAULT :: Basalt_Params {
	seed            = 1,
	nodes           = 8,
	plazas          = 3,
	loops           = 0.12,
	node            = 6,
	wall            = 3.5,
	border          = 0.25,
	column          = 0.85,
	jitter          = 0.32,
	joint           = 0.044,
	merge           = 0.9,
	unequal         = 0.2,
	square          = 1,
	missing         = 0.3,
	stumps          = 0.22,
	block           = 1.3,
	wander          = 0.8,
	warp            = 3.5,
	bulge           = 1.4,
	top             = 5.6,
	top_var         = 6,
	cleft           = 3.2,
	rim_top         = 12,
	rim_var         = 12,
	rubble_cell     = 0.62,
	torch_height    = 1.9,
	material        = "basalt",
	rubble_material = "basalt",
}

BASALT_CORE :: f32(1.2) // m: columns this deep in the rock always stand (no holes through a wall)
BASALT_RIM :: f32(9.5) // m: the rim's width
RUBBLE_GAP :: f32(0.04)
RUBBLE_MAX :: f32(1.8)

basalt_load :: proc(path: string, allocator := context.allocator) -> (p: Basalt_Params, ok: bool) {
	p = BASALT_DEFAULT
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return
	ok = json.unmarshal(data, &p, allocator = allocator) == nil
	return
}

basalt_size :: proc(p: Basalt_Params) -> f32 {return(
		2 * p.border +
		f32(p.nodes) * (p.node + p.wall) +
		p.wall \
	)}

// A place in ZSE's plan, here (and back)
mirrored :: proc(p: Basalt_Params, x: [2]f32) -> [2]f32 {return {basalt_size(p) - x.x, x.y}}

// The middle of node (i, j) in ZSE's plan, before the walls' bend (basalt_bent: after it, near enough)
basalt_node :: proc(p: Basalt_Params, i, j: int) -> [2]f32 {
	return p.border + [2]f32{f32(i), f32(j)} * (p.node + p.wall) + p.wall + p.node / 2
}
basalt_bent :: proc(p: Basalt_Params, at: [2]f32) -> [2]f32 {
	x := at
	for _ in 0 ..< 8 do x = at - warp(p, x)
	return x
}

// How far x (the plan) is out from the cliffs' front (negative: in the rock)
basalt_away :: proc(p: Basalt_Params, m: Maze, x: [2]f32) -> f32 {
	wander := p.wander * (1.4 * (noise2(x * 0.13) - 0.5) + 0.6 * (noise2(x * 0.41 + 5) - 0.5))
	bulge := p.bulge * step(0.35, 0.85, noise2(x * 0.06 + {29, 11}))
	return maze_distance(p, m, x + warp(p, x)) - wander - bulge
}

// The columns (material 0), then the rubble (material 1; from the count given on)
basalt_generate :: proc(p: Basalt_Params, m: Maze) -> (shapes: [dynamic]sh.Shape, columns: int) {
	defer for &s in shapes { 	// (its own axes turned along: still a right hand's)
		s.center.xz = mirrored(p, s.center.xz)
		flip := matrix[3, 3]f32{
			-1, 0, 0,
			0, 1, 0,
			0, 0, 1,
		}
		s.turn = flip * s.turn * flip
		for &pl in s.planes do pl.x = -pl.x
	}
	size := basalt_size(p)
	row := p.column * 0.8660254
	// the sites: a margin of three round the map
	b := Bed {
		p    = p,
		m    = m,
		nx   = int(math.ceil(size / p.column)) + 6,
		nz   = int(math.ceil(size / row)) + 6,
		row  = row,
		size = size,
	}
	b.sites = make([]Site, b.nx * b.nz, context.temp_allocator)
	for r in 0 ..< b.nz do for i in 0 ..< b.nx do b.sites[r * b.nx + i] = site_make(&b, i - 3, r - 3)

	corners := make([dynamic][3]f32, context.temp_allocator)
	for r in 2 ..< b.nz - 2 do for i in 2 ..< b.nx - 2 {
		s := &b.sites[r * b.nx + i]
		if !s.stands do continue
		poly := polygon(s.at, 2.5 * p.column)
		for dr in -2 ..= 2 do for di in -2 ..= 2 {
			o := &b.sites[(r + dr) * b.nx + i + di]
			if o == s || !o.here do continue
			d := o.at - s.at
			l := linalg.length(d)
			clip(&poly, d / l, linalg.dot((s.at + o.at) / 2, d / l) + (s.weight - o.weight) / (2 * l) - p.joint / 2)
		}
		if poly.n < 3 do continue
		planes := make([]([4]f32), poly.n + 1)
		clear(&corners)
		for k in 0 ..< poly.n {
			e := poly.sides[k]
			planes[k] = {e.x, 0, e.y, e.z}
			append(&corners, [3]f32{poly.at[k].x, -0.05, poly.at[k].y}, [3]f32{poly.at[k].x, s.top, poly.at[k].y})
		}
		planes[poly.n] = {0, 1, 0, s.top}
		append(&shapes, convex(planes, corners[:], 0))
	}
	columns = len(shapes)
	if p.rubble_cell <= 0 do return

	n := int(math.ceil(size / p.rubble_cell))
	for r in 0 ..< n do for i in 0 ..< n {
		id := [2]f32{f32(i), f32(r)}
		c := rubble_centre(p, id)
		h1, h2 := hash2(id * 3.17 + {1, 2}), hash2(id * 7.41 + {9, 4})
		away := basalt_away(p, m, c)
		lot := 1 - step(-0.3, 1 + 0.9 * noise1(linalg.dot(c, [2]f32{0.7, 0.53}) + 3), away) // 1 at the foot
		if h1.x >= 0.05 + 0.95 * math.sqrt(lot) do continue
		inset := RUBBLE_GAP + 0.1 * h1.y * h1.y
		top := (0.1 + 0.3 * h2.x) * (0.45 + 0.55 * lot) + lot * lot * (0.5 + 0.5 * h2.y)
		slope := 0.7 * (hash2(id * 5.9 + {2, 8}) - 0.5)
		poly := polygon(c, 2.5 * p.rubble_cell)
		for dr in -2 ..= 2 do for di in -2 ..= 2 {
			if dr == 0 && di == 0 do continue
			o := rubble_centre(p, id + {f32(di), f32(dr)})
			d := linalg.normalize(o - c)
			clip(&poly, d, linalg.dot((c + o) / 2, d) - inset)
		}
		if poly.n < 3 do continue
		buried := hidden(&b, c, top)
		clear(&corners)
		planes := make([][4]f32, poly.n + 1)
		for k in 0 ..< poly.n {
			q := poly.at[k]
			y := clamp(top + linalg.dot(q - c, slope), 0.02, RUBBLE_MAX)
			buried &&= hidden(&b, q, y)
			e := poly.sides[k]
			planes[k] = {e.x, 0, e.y, e.z}
			append(&corners, [3]f32{q.x, -0.05, q.y}, [3]f32{q.x, y, q.y})
		}
		if buried {
			delete(planes)
			continue
		}
		planes[poly.n] = {-slope.x, 1, -slope.y, top - linalg.dot(c, slope)}
		append(&shapes, convex(planes, corners[:], 1))
	}
	return
}

// ---------------------------------------------------------------- the columns' sites

@(private = "file")
Site :: struct {
	at:     [2]f32,
	weight: f32,
	here:   bool, // a column's place (not left out: its cell shared out among those round it)
	stands: bool,
	top:    f32,
}

@(private = "file")
Bed :: struct {
	p:         Basalt_Params,
	m:         Maze,
	sites:     []Site,
	nx, nz:    int,
	row, size: f32,
}

@(private = "file")
site_make :: proc(b: ^Bed, i, r: int) -> (s: Site) {
	p := &b.p
	id := [2]f32{f32(i), f32(r)}
	// the mix's patches: how many sites are left out, how unequal, how square
	g := id * {p.column, b.row}
	left := step(0.4, 0.7, noise2(g * 0.07 + {7, 1}))
	uneven := step(0.35, 0.7, noise2(g * 0.06 + {2, 13}))
	square := step(0.55, 0.8, noise2(g * 0.06 + {19, 4}))
	h := hash2(id + {11, 3})
	shift := 0.5 * wrap(id.y, 2) * (1 - p.square * square)
	s.at = {
		(id.x + shift + 0.5 + p.jitter * (h.x - 0.5)) * p.column,
		(id.y + 0.5 + p.jitter * (h.y - 0.5)) * b.row,
	}
	s.weight = p.unequal * uneven * (2 * hash1(id + {31, 7}) - 1)
	may := wrap(id.x - math.floor(0.5 * id.y) - id.y, 3) == 0 // (no two left out side by side)
	s.here = !(may && hash1(id + {23, 57}) < p.merge * left * (1 - square))
	if !s.here || s.at.x < 0 || s.at.y < 0 || s.at.x > b.size || s.at.y > b.size do return
	// the front row broken away in places
	away := basalt_away(p^, b.m, s.at)
	h = hash2(id + {41, 17})
	recess := b.row * (1 + math.floor(2 * h.y)) if h.x < p.missing else 0
	s.stands = away + recess < 0 || away < -BASALT_CORE - 0.3
	if !s.stands do return
	// its top: the cliff's, lower towards the face, groups together, its own few dozen cm
	h = hash2(id + {5, 91})
	into := -(away + recess)
	height :=
		cliff_height(b, s.at) -
		1.8 * (1 - step(0, 4.5, into)) +
		1.5 * (noise2(s.at * 0.45 + {17, 3}) - 0.5) +
		0.5 * (h.x - 0.5)
	s.top = max(height, 3.5)
	if into > b.row do return
	if h.y < p.stumps {
		seed := hash2((linalg.floor(s.at * 128 + 0.5) / 128) * 5.31 + {3, 77})
		k := 1 + math.floor(4 * h.y / p.stumps)
		s.top = (k + 0.36 * (hash1(seed * 917 + {k, 3.1}) - 0.5)) * p.block * (0.6 + 0.9 * seed.y)
		return
	}
	s.top -= 1.2 * h.x * h.x
	return
}

@(private = "file")
cliff_height :: proc(b: ^Bed, c: [2]f32) -> f32 {
	p := &b.p
	broad :=
		0.55 * noise2(c * 0.035 + 3) +
		0.3 * noise2(c * 0.11 + {8, 2}) +
		0.15 * noise2(c * 0.23 + {2, 41})
	cleft := 1 - step(0, 0.07, abs(noise2(c * 0.05 + {31, 5}) - 0.5))
	h := p.top + p.top_var * step(0.15, 0.85, broad) - p.cleft * cleft
	border := min(c.x, c.y, b.size - c.x, b.size - c.y)
	rim := 1 - step(3.5, BASALT_RIM - 0.5, border)
	if rim <= 0 do return h
	rb :=
		0.55 * noise2(c * 0.035 + {57, 19}) +
		0.3 * noise2(c * 0.11 + {23, 67}) +
		0.15 * noise2(c * 0.23 + {91, 13})
	rc := 1 - step(0, 0.07, abs(noise2(c * 0.05 + {7, 83}) - 0.5))
	up := p.rim_var * step(0.15, 0.85, rb)
	return math.lerp(h, p.rim_top + up - min(1.5 * p.cleft, up) * rc, rim)
}

// Whether a column covers the point at height y
@(private = "file")
hidden :: proc(b: ^Bed, x: [2]f32, y: f32) -> bool {
	r0 := int(math.floor(x.y / b.row))
	best := f32(1e9)
	s: ^Site
	for r in r0 - 2 ..= r0 + 2 {
		i0 := int(math.floor(x.x / b.p.column))
		for i in i0 - 3 ..= i0 + 2 {
			if r < -3 || i < -3 || r + 3 >= b.nz || i + 3 >= b.nx do continue
			o := &b.sites[(r + 3) * b.nx + i + 3]
			if !o.here do continue
			d := o.at - x
			if q := linalg.dot(d, d) - o.weight; q < best do best, s = q, o
		}
	}
	return s != nil && s.stands && s.top > y
}

// ---------------------------------------------------------------- the plan

@(private = "file")
warp :: proc(p: Basalt_Params, c: [2]f32) -> [2]f32 {
	return p.warp * 2 * ([2]f32{noise2(c * 0.034 + {17, 3}), noise2(c * 0.034 + {5, 41})} - 0.5)
}

// Signed distance to the maze's rock, unbent (negative inside, down to -4 m)
@(private = "file")
maze_distance :: proc(p: Basalt_Params, m: Maze, x: [2]f32) -> f32 {
	period := p.node + p.wall
	t: [2]int
	for k in 0 ..< 2 {
		g := x[k] - p.border
		c := math.floor(g / period)
		t[k] = 2 * int(c) + (1 if g - c * period >= p.wall else 0)
	}
	to_rock, to_open := f32(1e9), f32(4)
	for j in -1 ..= 1 do for i in -1 ..= 1 {
		q := t + {i, j}
		out: [2]f32
		for k in 0 ..< 2 {
			odd := q[k] & 1 == 1
			half := (p.node if odd else p.wall) / 2
			mid := p.border + f32(q[k] >> 1) * period + (p.wall if odd else 0) + half
			out[k] = max(abs(x[k] - mid) - half, 0)
		}
		d := linalg.length(out)
		if maze_rock(m, q.x, q.y) do to_rock = min(to_rock, d)
		else do to_open = min(to_open, d)
	}
	return to_rock if to_rock > 0 else -to_open
}

@(private = "file")
rubble_centre :: proc(p: Basalt_Params, id: [2]f32) -> [2]f32 {
	return (id + 0.5 + 0.8 * (hash2(id * 1.37 + {19, 5}) - 0.5)) * p.rubble_cell
}

// ---------------------------------------------------------------- a convex polygon cut by lines

@(private = "file")
Polygon :: struct {
	at:    [24][2]f32, // corners in turn
	sides: [24][3]f32, // side k from corner k to k + 1: outward normal, offset
	n:     int,
}

@(private = "file")
polygon :: proc(c: [2]f32, r: f32) -> (g: Polygon) {
	g.n = 4
	g.at[0], g.at[1], g.at[2], g.at[3] = c + {-r, -r}, c + {r, -r}, c + {r, r}, c + {-r, r}
	g.sides[0], g.sides[1], g.sides[2], g.sides[3] =
		{0, -1, -(c.y - r)}, {1, 0, c.x + r}, {0, 1, c.y + r}, {-1, 0, -(c.x - r)}
	return
}

// Keeps what lies at dot(n, x) <= w
@(private = "file")
clip :: proc(g: ^Polygon, n: [2]f32, w: f32) {
	out: Polygon
	for k in 0 ..< g.n {
		a, b := g.at[k], g.at[(k + 1) % g.n]
		da, db := linalg.dot(n, a) - w, linalg.dot(n, b) - w
		if da <= 0 {
			out.at[out.n], out.sides[out.n] = a, g.sides[k]
			out.n += 1
			if db > 0 { 	// leaves here: the new side starts
				out.at[out.n], out.sides[out.n] = a + (b - a) * (da / (da - db)), {n.x, n.y, w}
				out.n += 1
			}
		} else if db <= 0 { 	// comes back
			out.at[out.n], out.sides[out.n] = a + (b - a) * (da / (da - db)), g.sides[k]
			out.n += 1
		}
	}
	// a side under a centimetre: none
	g.n = 0
	for k in 0 ..< out.n {
		if linalg.length(out.at[(k + 1) % out.n] - out.at[k]) < 0.01 do continue
		g.at[g.n], g.sides[g.n] = out.at[k], out.sides[k]
		g.n += 1
	}
}

// ---------------------------------------------------------------- noise (as cliffs-common.glsl's)

@(private = "file")
fract :: proc(x: f32) -> f32 {return x - math.floor(x)}
@(private = "file")
wrap :: proc(x, y: f32) -> f32 {return x - y * math.floor(x / y)}
@(private = "file")
step :: proc(a, b, x: f32) -> f32 {
	t := clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
}
@(private = "file")
hash3 :: proc(p: [2]f32, k: [3]f32) -> [3]f32 {
	q := [3]f32{fract(p.x * k.x), fract(p.y * k.y), fract(p.x * k.z)}
	return q + linalg.dot(q, q.yzx + 33.33)
}
@(private = "file")
hash1 :: proc(p: [2]f32) -> f32 {
	q := hash3(p, {0.1031, 0.1031, 0.1031})
	return fract((q.x + q.y) * q.z)
}
@(private = "file")
hash2 :: proc(p: [2]f32) -> [2]f32 {
	q := hash3(p, {0.1031, 0.1030, 0.0973})
	return {fract((q.x + q.y) * q.z), fract((q.x + q.z) * q.y)}
}
@(private = "file")
noise1 :: proc(x: f32) -> f32 {
	i := math.floor(x)
	f := x - i
	return math.lerp(hash1({i, 7.1}), hash1({i + 1, 7.1}), f * f * (3 - 2 * f))
}
@(private = "file")
noise2 :: proc(x: [2]f32) -> f32 {
	i := linalg.floor(x)
	f := x - i
	f = f * f * (3 - 2 * f)
	return math.lerp(
		math.lerp(hash1(i), hash1(i + {1, 0}), f.x),
		math.lerp(hash1(i + {0, 1}), hash1(i + {1, 1}), f.x),
		f.y,
	)
}

// ---------------------------------------------------------------- torches on the cliffs

Torch_Spot :: struct {
	at:  [3]f32, // on the wall's face, the head's height
	out: [2]f32, // the way it faces (x, z)
}

// Where the torches hang: `torches` give or take `torches_spread` nodes in random order, each on one
// of its walls, flat on the middle of a column's side (ZSE's choice, cliffs.odin: the same draws; its
// torches faced along the axes, these as the column does)
basalt_torches :: proc(
	p: Basalt_Params,
	m: Maze,
	shapes: []sh.Shape,
	columns: int,
) -> []Torch_Spot {
	out: [dynamic]Torch_Spot
	if p.torches <= 0 do return out[:]
	state, many := rand.create(p.seed + 2), rand.create(p.seed + 3)
	g := rand.default_random_generator(&state)
	for j in 0 ..< p.nodes do for i in 0 ..< p.nodes { 	// (draws of an older count of ZSE's, kept there for the order after them)
		if rand.float32(g) > 0.55 do continue
		_ = rand.float32(g)
		if maze_rock(m, 2 * i, 2 * j + 1) || maze_rock(m, 2 * i + 2, 2 * j + 1) do _ = rand.float32_range(0, 100, g)
	}
	count :=
		p.torches -
		p.torches_spread +
		rand.int_max(2 * p.torches_spread + 1, rand.default_random_generator(&many))
	nodes := make([dynamic][2]int, context.temp_allocator)
	for j in 0 ..< p.nodes do for i in 0 ..< p.nodes do append(&nodes, [2]int{i, j})
	rand.shuffle(nodes[:], g)
	next: for n in nodes {
		if len(out) >= count do break
		ways := [4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}
		rand.shuffle(ways[:], g)
		c := basalt_node(p, n.x, n.y)
		for w in ways {
			if !maze_rock(m, 2 * n.x + 1 + w.x, 2 * n.y + 1 + w.y) do continue
			d := [2]f32{f32(w.x), f32(w.y)}
			for off in ([5]f32{0, 1, -1, 1.8, -1.8}) {
				_ = rand.float32_range(0, 100, g)
				if spot, ok := torch_spot(
					p,
					shapes,
					columns,
					mirrored(p, c + {abs(d.y), abs(d.x)} * off),
					{-d.x, d.y},
				); ok {
					append(&out, spot)
					continue next
				}
			}
		}
	}
	return out[:]
}

TORCH_LIGHT :: f32(2.7) // m: how far a torch lights (its rule: assets/effects/torch.json)
@(private = "file")
TORCH_FLAME :: [2]f32{0.225, 0.1} // m: its flame's middle out from the wall and over the head
@(private = "file")
TORCH_APART :: f32(3) // m between two moved ones

// The torches where their light gets out (2026-12-24, the user): one with rock standing in its light (in a recess, on a
// column's side turned to its neighbour) goes to the nearest column side that looks out freely, on its own wall if there is
// one, else on another of its node's; the rest stay. And one hanging by a banner goes close enough to light it.
basalt_torches_free :: proc(
	p: Basalt_Params,
	m: Maze,
	shapes: []sh.Shape,
	columns: int,
	spots: []Torch_Spot,
	banners: []Banner,
) {
	lights := make([]bool, len(spots), context.temp_allocator) // a banner: it stays by it
	for b in banners {
		along := [2]f32{b.out.y, -b.out.x}
		near, by := f32(8), -1
		for s, i in spots {
			d := s.at.xz - b.at.xz
			if !lights[i] && linalg.dot(s.out, b.out) > 0.3 && abs(linalg.dot(d, b.out)) < 1.5 && linalg.length(d) < near do near, by = linalg.length(d), i
		}
		if by < 0 do continue
		side := math.sign(linalg.dot(spots[by].at.xz - b.at.xz, along))
		best: Torch_Spot
		most := f32(0)
		for s in ([2]f32{side, -side}) do for k in 0 ..< 20 {
			spot := torch_spot(p, shapes, columns, b.at.xz + along * s * (BANNER_HALF + 0.4 + 0.1 * f32(k)) + b.out * 2.5, -b.out) or_continue
			open := torch_open(shapes, spot)
			if v := torch_lights(shapes, spot, b, along) * open * open * open * open; v > most do best, most = spot, v
		}
		if most > 0 do spots[by], lights[by] = best, true
	}
	for &s, i in spots {
		if lights[i] || torch_open(shapes, s) >= 1 do continue
		node: [2]int // its node: the nearest it hangs in front of
		near := f32(1e9)
		for j in 0 ..< p.nodes do for k in 0 ..< p.nodes {
			if d := linalg.length(mirrored(p, basalt_node(p, k, j)) - (s.at.xz + s.out * 3)); d < near do near, node = d, {k, j}
		}
		c := basalt_node(p, node.x, node.y)
		own := [2]f32{-s.out.x, s.out.y} // its wall's way in ZSE's plan
		ways := [4][2]int{{-1, 0}, {1, 0}, {0, -1}, {0, 1}}
		slice.sort_by_with_data(ways[:], proc(a, b: [2]int, data: rawptr) -> bool {
				o := (^[2]f32)(data)^
				return(
					linalg.dot([2]f32{f32(a.x), f32(a.y)}, o) <
					linalg.dot([2]f32{f32(b.x), f32(b.y)}, o) \
				)
			}, &own)
		best, most := s, torch_open(shapes, s)
		look: for w in ways {
			if !maze_rock(m, 2 * node.x + 1 + w.x, 2 * node.y + 1 + w.y) do continue
			d := [2]f32{f32(-w.x), f32(w.y)}
			middle := mirrored(p, c)
			at := clamp(linalg.dot(s.at.xz - middle, [2]f32{d.y, d.x}), -3, 3)
			for k in 0 ..< 91 { 	// from where it hangs outwards, either way in turn
				off := at + f32((k + 1) / 2) * 0.1 * (1 if k & 1 == 0 else -1)
				if abs(off) > 4.5 do continue
				spot := torch_spot(
					p,
					shapes,
					columns,
					middle + [2]f32{d.y, d.x} * off,
					d,
				) or_continue
				taken := false
				for o, j in spots do if j != i && linalg.length(o.at - spot.at) < TORCH_APART do taken = true
				for b in banners { 	// (not over one)
					q := spot.at.xz - b.at.xz
					if abs(linalg.dot(q, b.out)) < 1.5 && abs(linalg.dot(q, [2]f32{b.out.y, -b.out.x})) < BANNER_HALF + 0.4 do taken = true
				}
				if taken do continue
				open := torch_open(shapes, spot)
				if open > most do best, most = spot, open
				if open >= 1 do break look
			}
			if most > 0.93 do break // (good enough on its own wall)
		}
		if most > torch_open(shapes, s) + 0.03 do s = best
	}
}

// How much of a torch's light at `spot` falls on the banner's cloth
@(private = "file")
torch_lights :: proc(
	shapes: []sh.Shape,
	spot: Torch_Spot,
	b: Banner,
	along: [2]f32,
) -> (
	light: f32,
) {
	o := spot.at + {spot.out.x * TORCH_FLAME.x, TORCH_FLAME.y, spot.out.y * TORCH_FLAME.x}
	for i in 0 ..< b.n - 1 {
		e, f := b.edges[i], b.edges[i + 1]
		x, side :=
			b.at.xz +
			along * ((e.x + f.x) / 2) +
			b.out * ((e.y + f.y) / 2 + 0.03),
			linalg.normalize(along * (f.x - e.x) + b.out * (f.y - e.y))
		n := side.yx * {-1, 1}
		if linalg.dot(n, b.out) < 0 do n = -n
		for y in ([2]f32{1.5, 2.4}) {
			way := o - [3]f32{x.x, y, x.y}
			l := linalg.length(way)
			facing := linalg.dot(way.xz, n) / l
			if l > 0.9 * TORCH_LIGHT || facing <= 0 || torch_reach(shapes, o, -way / l) < l do continue
			light += (f.x - e.x) * facing / (l * l)
		}
	}
	return
}

// How much of a torch's light gets out: 1 where no rock stands in it within 70 degrees either way of straight out
@(private = "file")
torch_open :: proc(shapes: []sh.Shape, spot: Torch_Spot) -> (open: f32) {
	o := spot.at + {spot.out.x * TORCH_FLAME.x, TORCH_FLAME.y, spot.out.y * TORCH_FLAME.x}
	WAYS :: 15
	for k in 0 ..< WAYS {
		c, s :=
			math.cos(f32(k - WAYS / 2) * 10 * math.RAD_PER_DEG),
			math.sin(f32(k - WAYS / 2) * 10 * math.RAD_PER_DEG)
		open += min(
			torch_reach(
				shapes,
				o,
				{spot.out.x * c - spot.out.y * s, 0, spot.out.x * s + spot.out.y * c},
			) /
			(0.9 * TORCH_LIGHT),
			1,
		)
	}
	return 1 if open > WAYS - 1e-3 else open / WAYS
}

// m from o along d (unit) to the first rock, at most TORCH_LIGHT
@(private = "file")
torch_reach :: proc(shapes: []sh.Shape, o, d: [3]f32) -> (t: f32) {
	t = TORCH_LIGHT
	for s in shapes {
		v := s.center.xz - o.xz
		if linalg.dot(v, v) > 25 do continue
		t0, t1 := f32(0), t
		for pl in s.planes {
			n := s.turn * pl.xyz
			f, w := linalg.dot(n, o - s.center) - pl.w, linalg.dot(n, d)
			if abs(w) < 1e-9 {
				if f > 0 do t1 = -1
			} else if w < 0 do t0 = max(t0, -f / w)
			else do t1 = min(t1, -f / w)
			if t0 >= t1 do break
		}
		if t0 < t1 do t = t0
	}
	return
}

// The first column met from `from` along d within 7 m: the middle of the side met, if it stands high
// enough, faces back, and nothing else is in the torch's way
@(private = "file")
torch_spot :: proc(
	p: Basalt_Params,
	shapes: []sh.Shape,
	columns: int,
	from, d: [2]f32,
) -> (
	spot: Torch_Spot,
	ok: bool,
) {
	o, dir := [3]f32{from.x, 0.3, from.y}, [3]f32{d.x, 0, d.y}
	best := f32(7)
	hit, side: int = -1, -1
	for s, i in shapes[:columns] {
		t0, t1, k := f32(-1e9), f32(1e9), -1
		for pl, j in s.planes {
			n := s.turn * pl.xyz
			f, v := linalg.dot(n, o - s.center) - pl.w, linalg.dot(n, dir)
			if abs(v) < 1e-9 {
				if f > 0 do t1 = -1e9
			} else if v < 0 {
				if t := -f / v; t > t0 do t0, k = t, j
			} else do t1 = min(t1, -f / v)
		}
		if t0 < t1 && t0 > 0 && t0 < best do best, hit, side = t0, i, k
	}
	if hit < 0 do return
	s := shapes[hit]
	n := s.turn * s.planes[side].xyz
	top :=
		s.center.y +
		abs(s.turn[1, 0]) * s.size.x +
		abs(s.turn[1, 1]) * s.size.y +
		abs(s.turn[1, 2]) * s.size.z
	if top < 3 || abs(n.y) > 0.1 || linalg.dot(n, dir) > -0.6 do return
	// the side's middle
	x, along := o + dir * best, [3]f32{-n.z, 0, n.x}
	a, b := f32(-9), f32(9)
	for pl, j in s.planes {
		if j == side do continue
		q := s.turn * pl.xyz
		if abs(q.y) > 0.5 do continue
		f, v := pl.w - linalg.dot(q, x - s.center), linalg.dot(q, along)
		if v > 1e-6 do b = min(b, f / v)
		else if v < -1e-6 do a = max(a, f / v)
	}
	if b - a < 0.25 do return
	x += along * ((a + b) / 2)
	x.y = p.torch_height
	for other, i in shapes { 	// the flame and the stick clear of the rest
		if i == hit || linalg.length((other.center - x).xz) > 2 do continue
		for y in ([4]f32{-TORCH_LOW, -0.2, 0.15, 0.5}) {
			c := x + n * 0.2 + {0, y, 0}
			far := f32(-1e9)
			for pl in other.planes do far = max(far, linalg.dot(other.turn * pl.xyz, c - other.center) - pl.w)
			if far < 0.15 do return
		}
	}
	return {x, n.xz}, true
}

// ---------------------------------------------------------------- camps in the plazas

CAMP_CLEAR :: f32(3.4) // m: a camp's fire is this far from the rock at least
CAMP_APART :: f32(12) // m between two camps at least (ZSE's: a plaza that joins another's gets none)
CAMP_BARE :: f32(1.1) // m: no rubble this close to it (basalt_clear)

// A spot for a fire in each plaza: the clearest within 2.5 m of its middle (ZSE's choice, camps.odin)
basalt_camps :: proc(p: Basalt_Params, m: Maze, allocator := context.temp_allocator) -> [][2]f32 {
	room :: proc(p: Basalt_Params, m: Maze, at: [2]f32) -> f32 {
		for r := f32(0.25); r < 6; r += 0.25 do for k in 0 ..< 24 {
			a := math.TAU * f32(k) / 24
			if basalt_away(p, m, at + r * [2]f32{math.cos(a), math.sin(a)}) < 0.3 do return r
		}
		return 6
	}
	out := make([dynamic][2]f32, allocator)
	for z in m.plazas {
		c := (basalt_node(p, z.x, z.y) + basalt_node(p, z.x + 1, z.y + 1)) / 2
		at, best := c, f32(-1e9)
		for j in -5 ..= 5 do for i in -5 ..= 5 {
			q := c + 0.5 * [2]f32{f32(i), f32(j)}
			if r := room(p, m, q) - 0.05 * linalg.length(q - c); r > best do at, best = q, r
		}
		if room(p, m, at) < CAMP_CLEAR do continue
		at = mirrored(p, at)
		near := false
		for o in out do near ||= linalg.length(o - at) < CAMP_APART
		if !near do append(&out, at)
	}
	return out[:]
}

// The rubble (the shapes from `columns` on) within `bare` of these places taken out
basalt_clear :: proc(shapes: ^[dynamic]sh.Shape, columns: int, places: [][2]f32, bare: f32) {
	n := columns
	next: for s in shapes[columns:] {
		for c in places do if linalg.length(s.center.xz - c) < bare + linalg.length(s.size.xz) do continue next
		shapes[n] = s
		n += 1
	}
	resize(shapes, n)
}
