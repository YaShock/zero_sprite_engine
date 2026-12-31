// The shape map (the shadow rework, 2026-12-23; in tiles since 2026-12-27): a light's shadows without searching the
// scene. A grid across the light (the sun or the moon) lists in each texel the whole shapes that can shadow through it:
// - empty: lit, one read;
// - closed: a shape covers the whole texel from `closed` down: dark below that height, one read;
// - listed: the shapes over part of it above that, each met exactly.
// So the shadows are exact and the texel's size is a matter of speed alone. NVIDIA's deep primitive maps (Story, GDC
// 2015) list triangles so; NME's shapes are thousands for a town, not millions.
//
// All in the map's frame (u, v across the light, h towards it): a ray to the light runs along h, so a
// plane a u + b v + c h <= w bounds it at h = A u + B v + C, from above (c > 0) or below (c < 0): one
// multiply-add a plane, no ray and no division (shaders/lib/shape_map.slang).
//
// Tiles: the grid is cut into tiles of 64 x 64 texels, in MAP_LEVELS levels round the viewer, each of twice the
// texel and reaching twice as far. Level 0 (10 cm) is exact, as far as such a texel's side is a pixel (`from`); beyond, a
// texel lists the topmost shape at each of four points in it, a pixel or less apart, still met exactly: the further, the
// fewer shapes, and the same number of tiles for each doubling of the distance. A tile nothing stands in takes no
// memory; one with something is a block of its own in one pool: its texels, its shapes' rows (counted from
// the tile's corner, so exact any distance from the world's middle), its lists. As the viewer moves, new tiles are made in the
// background (shape_map_follow); one not there yet is read from the next level. A jump makes them all at once.
//
// What moves or is added goes into a list of its own, made anew each frame something moves (shape_map_moves): a tile too,
// its 64 x 64 cells over the moving things alone. What leaves the map has its rows there blanked; so that this is
// enough, only prototypes' placements (houses) close texels, not the world's own boxes and props. A house gone: its
// tiles made again at once. More moving than there is room for: back to the rays (`on`).
package scene

import sh "../../shared/shape"
import eng "../gpu"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:sync"
import "core:thread"
import "core:time"

MAP_TEXEL :: f32(0.10) // m (counted 2026-12-23: 3 shapes a listed texel; at 0.2 m 8-10: no wall closes one)
MAP_STEEP :: f32(1e-4) // a plane along the light, its c no nearer 0
MAP_FAR :: f32(1e30)
MAP_LIFT :: f32(0.004) // m: `closed` this much deeper, for rounding

// An entry: its first row (22 bits), its planes' number (8), a round shape, a pane. A box is three rows, a pair of
// faces each (two reads fewer a pair than a plane a face); a convex shape's planes follow its box's; a round
// shape is two rows: an end and its radius, the other end. A shape that is a vfx look (looks.odin) is its box's
// rows, then LOOK_ROWS more (planes' number 255, MAP_LOOK): its centre and look units a metre, its three axes with
// its look's number and where its slots are (bits), its half sizes; the shaders sphere trace it within its box.
MAP_ROUND :: u32(1) << 30
MAP_PANE :: u32(1) << 31
MAP_LOOK :: u32(255) << 22
LOOK_ROWS :: 5

// The tiles (shaders/lib/shape_map.slang has the same numbers)
MAP_TILE :: 64 // texels a side
MAP_AROUND :: 64 // tiles a side a level can hold
MAP_LEVELS :: 8 // (at 90 m for the first: 11 km; a house there is a pixel)
MAP_PLAIN :: 3 // from this level on (a texel of 80 cm, some 400 m off) a thing casts by the shapes that stand out from it (Prototype.bold), not by what lies flat on its walls and roofs
MAP_UNIT :: 16 // bytes: the pool's
MAP_TABLE :: MAP_LEVELS * MAP_AROUND * MAP_AROUND // entries, at the pool's start: (first unit, its lists' first in uints); 0: empty; MAP_LATER: not made yet; MAP_FINER: the level before has it
MAP_LATER :: max(u32)
MAP_FINER :: MAP_LATER - 1
MAP_TEXELS :: MAP_TILE * MAP_TILE * 8 / MAP_UNIT // units a tile's texels take
MAP_POOL_LEAST :: 32 << 20 // bytes
MAP_SEND :: 2 << 20 // bytes a frame of tiles made in the background
MAP_JOB :: 128 // tiles a job

MOVE_CELL :: f32(0.25) // m, a cell no smaller
MOVE_REACH :: f32(100) // m: what moves further from the viewer casts nothing (2026-12-31: one grid holds them all, and a second gyrocopter 1.7 km off had made its cells metres wide: +1 to 3.6 ms)
MOVE_AGAIN :: f32(20) // m: with some left out, the list anew once the viewer went so far
MOVE_PLANES :: 1 << 15 // room
MOVE_IDS :: 1 << 16
MOVE_AT :: MAP_TABLE * 8 / MAP_UNIT // the moving things' tile, after the table
MAP_FIRST :: MOVE_AT + MAP_TEXELS + MOVE_PLANES + MOVE_IDS * 4 / MAP_UNIT
MAP_NOWHERE :: f32(-1e15) // a blanked plane: above nothing

Shape_Map_Head :: struct {
	// shaders/lib/shape_map.slang's
	u, v, h: [4]f32, // the axes; u.w: how far level 0 reaches (m)
	move:    [4]f32, // the moving grid: x cells a metre, zw its corner
	dims:    [4]u32, // x: whether anything moves
}

Shape_Map :: struct {
	viewer, left_at: [3]f32, // the viewer, now (sway.odin) and when the moving things' list was made
	left:            bool, // some were too far off for it
	on:              bool, // false: the rays
	made:            bool, // it holds the scene
	full:            bool, // no room for a tile: all again, in a larger pool
	moving:          int, // shapes, the last time
	head:            Shape_Map_Head,
	stood:           []Stood, // what stands in it (Instance.still: 1 + its number)
	glass:           []bool, // by material
	tiles:           []Tile, // by table entry
	table:           [][2]u32,
	middle:          [MAP_LEVELS][2]int, // the tile the viewer is in
	eye:             [3]f32,
	ready, waiting:  int, // tiles
	used, room:      int, // units
	free:            [dynamic][2]int, // the pool's free spans: first, units
	job:             ^Map_Job,
	ubo:             eng.Buffer,
	pool:            eng.Buffer, // the table; the moving things' tile; the tiles: texels R32G32_UINT (first of its list, 24 bits, and their number, 8; closed, f32 bits), rows R32G32B32A32_SFLOAT (a pair of faces A, B, C, D (h = A u + B v + C, D up and down); a plane A, B, C, its side (1 from above, -1 from below)), lists R32_UINT
}

Still :: struct {
	// (the lamps' maps': lamp_maps.odin)
	first, n: int, // its rows
	closes:   bool,
	gone:     bool,
}

@(private)
Stood :: struct {
	shapes: []sh.Shape,
	plain:  int, // the first of them are enough from MAP_PLAIN on
	at:     [3]f32,
	turn:   matrix[3, 3]f32,
	lo, hi: [2]f32, // its box's rectangle across the light
	closes: bool,
	gone:   bool,
}

@(private)
Tile :: struct {
	state:    enum u8 {
		None,
		Empty,
		Waiting,
		Making,
		Ready,
	},
	stale:    bool, // ready, but to be made again
	x, y:     i32, // which it is, counted from the world's middle
	first, n: int, // its units
	owners:   []Owner,
}

@(private)
Owner :: struct {
	stood:    int,
	first, n: int, // its rows in the tile
}

@(private)
Made_Tile :: struct {
	entry:  int, // in the table
	x, y:   i32,
	texels: [][2]u32,
	rows:   [dynamic][4]f32,
	ids:    [dynamic]u32,
	owners: [dynamic]Owner,
}

@(private)
Map_Job :: struct {
	head:    Shape_Map_Head,
	stood:   []Stood,
	glass:   []bool,
	which:   []Which, // the standing things to be cast, and by the same order
	casts:   []Cast,
	tiles:   []Made_Tile,
	threads: int,
	sent:    int,
	done:    bool,
	thread:  ^thread.Thread,
}

@(private)
Which :: struct {
	stood: int,
	plain: bool, // for the levels from MAP_PLAIN on
}

// A thing's shapes in the map's frame, counted from where it stands
@(private)
Cast :: struct {
	using which: Which,
	base:        [3]f64, // where that is
	casters:     [dynamic]Caster,
	planes:      [dynamic][4]f32, // a plane a face, for the making
	rows:        [dynamic][4]f32, // the shader's
}

@(private)
Caster :: struct {
	entry:       u32, // its row counted from the cast's first
	first:       int, // plane
	n:           int,
	row, n_rows: int,
	lo, hi:      [2]f32, // its rectangle
	top:         f32, // its highest h
	closes:      bool,
}

@(private = "file")
frame :: proc(p, u, v, h: [3]f32) -> [3]f32 {return {
		linalg.dot(p, u),
		linalg.dot(p, v),
		linalg.dot(p, h),
	}}

@(private = "file")
frame64 :: proc(p, u, v, h: [3]f32) -> (q: [3]f64) {
	for k in 0 ..< 3 do q += {f64(p[k]) * f64(u[k]), f64(p[k]) * f64(v[k]), f64(p[k]) * f64(h[k])}
	return
}

// A shape in the world: its planes (inside where dot(xyz, p) <= w), its axes' six first; or a round one's end
// and radius, then its other end
@(private)
Solid :: struct {
	entry:    u32, // MAP_ROUND, MAP_PANE, MAP_LOOK
	look:     [LOOK_ROWS][4]f32, // a look's shape: its rows (MAP_LOOK), in the world
	first, n: int,
	lo, hi:   [3]f32, // the box round it
	closes:   bool,
	whole:    int, // of a holder (Prototype.holder): 1 + its instance; else 0
}

// An instance's shapes that cast shadows, after what is in planes and out
@(private)
solids_of :: proc(s: ^Scene, inst: Instance, planes: ^[dynamic][4]f32, out: ^[dynamic]Solid) {
	solids_in(
		instance_shapes(s, inst),
		inst.at,
		inst.turn,
		closes(s, inst),
		glass_by_number(s),
		planes,
		out,
	)
}

// Whether its shapes may close the maps' texels: a house's, which stays where it is; not the world's own things', nor what is made to
// move (with parts that turn: the gyrocopter, 2026-12-30: its first metre had thrown the lamps' maps away for good)
@(private)
closes :: proc(s: ^Scene, inst: Instance) -> bool {return(
		inst.proto != 0 &&
		!machine(&s.protos[inst.proto]) \
	)}

@(private)
instance_shapes :: proc(s: ^Scene, inst: Instance) -> []sh.Shape {
	p := &s.protos[inst.proto]
	return p.shapes[inst.first:][:inst.count if inst.count >= 0 else len(p.shapes) - inst.first]
}

@(private)
glass_by_number :: proc(s: ^Scene, allocator := context.temp_allocator) -> []bool {
	glass := make([]bool, len(s.material_names), allocator)
	for name, i in s.material_names do glass[i] = glass_material(s, name)
	return glass
}

@(private)
solids_in :: proc(
	shapes: []sh.Shape,
	place: [3]f32,
	facing: matrix[3, 3]f32,
	closes: bool,
	glass: []bool,
	planes: ^[dynamic][4]f32,
	out: ^[dynamic]Solid,
) {
	for shape in shapes {
		if shape.fine do continue
		if shape.kind == .Capsule && shape.size == shape.center do continue // (of no length: lib/hit.slang draws none)
		so := Solid {
			first  = len(planes),
			closes = closes,
		}
		at := place + facing * shape.center
		#partial switch shape.kind {
		case .Sphere, .Capsule:
			end := at if shape.kind == .Sphere else place + facing * shape.size
			r := shape.size.x if shape.kind == .Sphere else shape.round
			append(planes, [4]f32{at.x, at.y, at.z, r}, [4]f32{end.x, end.y, end.z, 0})
			so.lo, so.hi = linalg.min(at, end) - r, linalg.max(at, end) + r
			so.entry = MAP_ROUND
		case:
			turn := facing * (shape.turn if shape.turn != {} else 1)
			half: [3]f32
			plane :: proc(planes: ^[dynamic][4]f32, n, at: [3]f32, w: f32) {append(
					planes,
					[4]f32{n.x, n.y, n.z, w + linalg.dot(n, at)},
				)}
			for k in 0 ..< 3 {
				axis := [3]f32{turn[0, k], turn[1, k], turn[2, k]}
				half += linalg.abs(axis) * shape.size[k]
				plane(planes, axis, at, shape.size[k]) // (a convex shape is its planes within its box, lib/hit.slang)
				plane(planes, -axis, at, shape.size[k])
			}
			for pl in shape.planes do plane(planes, turn * pl.xyz, at, pl.w)
			so.lo, so.hi = at - half, at + half
			if shape.look > 0 { 	// (never closes: its box isn't all of it)
				so.entry, so.closes = MAP_LOOK, false
				so.look = {
					{at.x, at.y, at.z, shape.look_scale},
					{turn[0, 0], turn[1, 0], turn[2, 0], transmute(f32)u32(shape.look - 1)},
					{turn[0, 1], turn[1, 1], turn[2, 1], transmute(f32)shape.look_first},
					{turn[0, 2], turn[1, 2], turn[2, 2], 0},
					{shape.size.x, shape.size.y, shape.size.z, 0},
				}
			} else if shape.kind == .Box && shape.material < len(glass) && glass[shape.material] do so.entry = MAP_PANE
		}
		so.n = len(planes) - so.first
		assert(so.first < 1 << 22 && so.n < 256)
		append(out, so)
	}
}

@(private = "file")
cast_make :: proc(
	c: ^Cast,
	shapes: []sh.Shape,
	at: [3]f32,
	turn: matrix[3, 3]f32,
	closes: bool,
	glass: []bool,
	head: ^Shape_Map_Head,
) {
	u, v, h := head.u.xyz, head.v.xyz, head.h.xyz
	c.base = frame64(at, u, v, h)
	planes: [dynamic][4]f32
	solids: [dynamic]Solid
	defer delete(planes)
	defer delete(solids)
	solids_in(shapes, 0, turn, closes, glass, &planes, &solids)
	reserve(&c.casters, len(solids))
	reserve(&c.planes, len(planes))
	reserve(&c.rows, len(planes))
	for so in solids {
		own := planes[so.first:][:so.n]
		k := Caster {
			first  = len(c.planes),
			n      = so.n,
			row    = len(c.rows),
			closes = so.closes,
		}
		if so.entry & MAP_ROUND != 0 {
			a, b, r := frame(own[0].xyz, u, v, h), frame(own[1].xyz, u, v, h), own[0].w
			append(&c.planes, [4]f32{a.x, a.y, a.z, r}, [4]f32{b.x, b.y, b.z, 0})
			append(&c.rows, ..c.planes[k.first:])
			k.lo, k.hi, k.top =
				linalg.min(a.xy, b.xy) - r, linalg.max(a.xy, b.xy) + r, max(a.z, b.z) + r
		} else {
			mid := frame((so.lo + so.hi) / 2, u, v, h)
			half: [3]f32
			for pl, i in own {
				n := frame(pl.xyz, u, v, h)
				if i < 6 && i % 2 == 0 do half += linalg.abs(n) * (pl.w + own[i + 1].w) / 2
				z := n.z if abs(n.z) >= MAP_STEEP else MAP_STEEP if n.z >= 0 else -MAP_STEEP
				face := [4]f32 {
					-n.x / z,
					-n.y / z,
					(pl.w - (n.z - z) * mid.z) / z,
					1 if z > 0 else -1,
				}
				append(&c.planes, face)
				if i < 6 && i % 2 == 0 do append(&c.rows, [4]f32{face.x, face.y, ((pl.w - own[i + 1].w) / 2 - (n.z - z) * mid.z) / z, (pl.w + own[i + 1].w) / 2 / abs(z)})
				if i >= 6 do append(&c.rows, face)
			}
			if so.entry & MAP_LOOK == MAP_LOOK { 	// its centre and axes in the map's frame
				l := so.look
				at := frame(l[0].xyz, u, v, h)
				append(&c.rows, [4]f32{at.x, at.y, at.z, l[0].w})
				for a in l[1:4] {
					axis := frame(a.xyz, u, v, h)
					append(&c.rows, [4]f32{axis.x, axis.y, axis.z, a.w})
				}
				append(&c.rows, l[4])
			}
			k.lo, k.hi, k.top = mid.xy - half.xy, mid.xy + half.xy, mid.z + half.z
		}
		k.n_rows = len(c.rows) - k.row
		k.entry = so.entry | u32(max(k.n - 6, 0)) << 22
		append(&c.casters, k)
	}
}

@(private = "file")
cast_delete :: proc(c: ^Cast) {
	delete(c.casters)
	delete(c.planes)
	delete(c.rows)
}

// An entry's rows counted from another corner (shift), into out: a look's own (MAP_LOOK) its centre alone
@(private = "file")
shift_rows :: proc(out: ^[dynamic][4]f32, rows: [][4]f32, entry: u32, by: [3]f32) {
	look := entry & MAP_LOOK == MAP_LOOK
	for row, i in rows {
		switch {
		case !look || i < 3:
			append(out, shift(row, entry & MAP_ROUND != 0, by))
		case i == 3:
			append(out, shift(row, true, by))
		case:
			append(out, row)
		}
	}
}

// A row or a plane counted from another corner: by how far the thing stands from it
@(private = "file")
shift :: proc(row: [4]f32, round: bool, by: [3]f32) -> [4]f32 {
	if round do return {row.x + by.x, row.y + by.y, row.z + by.z, row.w}
	return {row.x, row.y, row.z + by.z - row.x * by.x - row.y * by.y, row.w}
}

@(private = "file")
tile_size :: proc(level: int) -> f32 {return MAP_TILE * MAP_TEXEL * f32(int(1) << uint(level))}

@(private = "file")
tile_make :: proc(t: ^Made_Tile, casts: []Cast) {
	N :: MAP_TILE
	level := t.entry / (MAP_AROUND * MAP_AROUND)
	side := tile_size(level)
	size := side / N
	r := size * 0.7072
	Near :: struct {
		from, caster: int,
		using c:      Caster, // (its rectangle and its planes in the tile)
	}
	near: [dynamic]Near
	planes: [dynamic][4]f32
	defer delete(near)
	defer delete(planes)
	for &c, i in casts {
		by := [3]f32 {
			f32(c.base.x - f64(t.x) * f64(side)),
			f32(c.base.y - f64(t.y) * f64(side)),
			f32(c.base.z),
		}
		for k, j in c.casters {
			lo, hi := k.lo + by.xy, k.hi + by.xy
			if hi.x < -r || hi.y < -r || lo.x > side + r || lo.y > side + r do continue
			if level > 0 && k.entry & MAP_PANE != 0 do continue // (a pane alone casts next to nothing)
			n := Near{i, j, k}
			n.lo, n.hi, n.first = lo, hi, len(planes)
			for pl in c.planes[k.first:][:k.n if k.entry & MAP_ROUND == 0 else 2] do append(&planes, shift(pl, k.entry & MAP_ROUND != 0, by))
			append(&near, n)
		}
	}
	t.texels = make([][2]u32, N * N)
	closed := make([]f32, N * N)
	defer delete(closed)
	for &c in closed do c = -MAP_FAR
	span :: proc(c: Near, cell: f32, n: int) -> (x0, y0, x1, y1: int) {
		return clamp(
			int(math.floor(c.lo.x / cell)),
			0,
			n - 1,
		), clamp(int(math.floor(c.lo.y / cell)), 0, n - 1), clamp(int(math.floor(c.hi.x / cell)), 0, n - 1), clamp(int(math.floor(c.hi.y / cell)), 0, n - 1)
	}
	// the shape over a texel's disc, grown by it: its top; shrunk (the whole disc inside it): where that starts; at a point (r 0)
	over :: proc(planes: [][4]f32, c: Near, x, y, r: f32, grow: f32) -> (top: f32, ok: bool) {
		if c.entry & MAP_ROUND != 0 {
			p, q := planes[c.first], planes[c.first + 1]
			d := q.xy - p.xy
			t := clamp(linalg.dot([2]f32{x, y} - p.xy, d) / max(linalg.dot(d, d), 1e-12), 0, 1)
			far := linalg.length([2]f32{x, y} - p.xy - d * t)
			if grow > 0 do return max(p.z, q.z) + p.w, far < p.w + r
			inner := p.w - r
			return min(p.z, q.z), inner > 0 && far < inner
		}
		top = MAP_FAR
		bottom := -MAP_FAR
		for pl in planes[c.first:][:c.n] {
			z := pl.x * x + pl.y * y + pl.z
			tilt := grow * r * math.sqrt(1 + pl.x * pl.x + pl.y * pl.y)
			if pl.w > 0 do top = min(top, z + tilt)
			else do bottom = max(bottom, z - tilt)
		}
		return top, top > bottom
	}
	Pair :: struct {
		texel, near: i32,
	}
	pairs: [dynamic]Pair
	defer delete(pairs)
	if level == 0 {
		closer := make([]i32, N * N)
		defer delete(closer)
		for c, k in near do if c.closes && c.entry & MAP_PANE == 0 {
			x0, y0, x1, y1 := span(c, size, N)
			for y in y0 ..= y1 do for x in x0 ..= x1 {
				top, ok := over(planes[:], c, (f32(x) + 0.5) * size, (f32(y) + 0.5) * size, r, -1)
				if ok && top - MAP_LIFT > closed[y * N + x] do closed[y * N + x], closer[y * N + x] = top - MAP_LIFT, i32(k)
			}
		}
		for c, k in near {
			x0, y0, x1, y1 := span(c, size, N)
			for y in y0 ..= y1 do for x in x0 ..= x1 {
				i := y * N + x
				if closed[i] > -MAP_FAR && closer[i] == i32(k) do continue
				top, ok := over(planes[:], c, (f32(x) + 0.5) * size, (f32(y) + 0.5) * size, r, 1)
				if !ok || top <= closed[i] do continue
				append(&pairs, Pair{i32(i), i32(k)})
			}
		}
	} else { 	// the topmost at four points in a texel
		Top :: struct {
			z:    f32,
			near: i32,
		}
		M :: 2 * N
		tops := make([]Top, M * M)
		defer delete(tops)
		for &q in tops do q = {-MAP_FAR, -1}
		for c, k in near {
			x0, y0, x1, y1 := span(c, size / 2, M)
			for y in y0 ..= y1 do for x in x0 ..= x1 {
				q := &tops[y * M + x]
				top, ok := over(planes[:], c, (f32(x) + 0.5) * size / 2, (f32(y) + 0.5) * size / 2, 0, 1)
				if ok && top > q.z do q^ = {top, i32(k)}
			}
		}
		for y in 0 ..< N do for x in 0 ..< N {
			four := [4]i32{tops[2 * y * M + 2 * x].near, tops[2 * y * M + 2 * x + 1].near, tops[(2 * y + 1) * M + 2 * x].near, tops[(2 * y + 1) * M + 2 * x + 1].near}
			low := MAP_FAR
			for k, i in four {
				if k < 0 || !near[k].closes do low = -MAP_FAR
				if k < 0 || slice.contains(four[:i], k) do continue
				append(&pairs, Pair{i32(y * N + x), k})
				if low > -MAP_FAR { 	// the lowest its top gets in the texel, and a texel less
					c := near[k]
					z := planes[c.first].z if c.entry & MAP_ROUND != 0 else MAP_FAR
					if c.entry & MAP_ROUND == 0 do for pl in planes[c.first:][:c.n] do if pl.w > 0 do z = min(z, pl.x * (f32(x) + 0.5) * size + pl.y * (f32(y) + 0.5) * size + pl.z - r * math.sqrt(1 + pl.x * pl.x + pl.y * pl.y))
					low = min(low, z - size)
				}
			}
			closed[y * N + x] = low if low < MAP_FAR else -MAP_FAR
		}
	}

	rows := make([]i32, len(near)) // each one's first in the tile, -1: in no list
	defer delete(rows)
	for &q in rows do q = -1
	counts := make([]u32, N * N)
	defer delete(counts)
	for q in pairs do rows[q.near] = 0
	for c, k in near do if rows[k] == 0 {
		if n := len(t.owners); n == 0 || t.owners[n - 1].stood != casts[c.from].stood do append(&t.owners, Owner{casts[c.from].stood, len(t.rows), 0})
		rows[k] = i32(len(t.rows))
		from := &casts[c.from]
		by := [3]f32{f32(from.base.x - f64(t.x) * f64(side)), f32(from.base.y - f64(t.y) * f64(side)), f32(from.base.z)}
		shift_rows(&t.rows, from.rows[c.row:][:c.n_rows], c.entry, by)
		t.owners[len(t.owners) - 1].n = len(t.rows) - t.owners[len(t.owners) - 1].first
	}
	total: u32
	for q in pairs do counts[q.texel] = min(counts[q.texel] + 1, 255)
	for n, i in counts {
		t.texels[i] = {total | n << 24, transmute(u32)closed[i]}
		total += n
		counts[i] = 0
	}
	resize(&t.ids, int(total))
	for q in pairs {
		cell := t.texels[q.texel].x
		if counts[q.texel] == cell >> 24 do continue // (over 255: none seen yet)
		t.ids[cell & 0xffffff + counts[q.texel]] = near[q.near].entry | u32(rows[q.near])
		counts[q.texel] += 1
	}
	assert(len(t.rows) < 1 << 22 && total < 1 << 24)
	if len(pairs) == 0 { 	// its box reached in, its shapes don't (a closed texel has a shape)
		any_ := false
		for c in closed do if c > -MAP_FAR do any_ = true
		if !any_ {
			delete(t.texels)
			t.texels = nil
		}
	}
}

// n pieces of work on several threads
@(private)
on_threads :: proc(threads, n: int, data: rawptr, what: proc(data: rawptr, i: int)) {
	Work :: struct {
		n, next: int,
		data:    rawptr,
		what:    proc(data: rawptr, i: int),
	}
	w := Work{n, 0, data, what}
	run :: proc(w: ^Work) {
		for {
			i := sync.atomic_add(&w.next, 1)
			if i >= w.n do return
			w.what(w.data, i)
		}
	}
	more: [16]^thread.Thread
	few := clamp(min(threads, n) - 1, 0, len(more))
	for &t in more[:few] do t = thread.create_and_start_with_poly_data(&w, run)
	run(&w)
	for t in more[:few] {
		thread.join(t)
		thread.destroy(t)
	}
}

@(private = "file")
job_run :: proc(j: ^Map_Job) {
	on_threads(j.threads, len(j.casts), j, proc(data: rawptr, i: int) {
		j := (^Map_Job)(data)
		st := &j.stood[j.which[i].stood]
		j.casts[i].which = j.which[i]
		cast_make(
			&j.casts[i],
			st.shapes[:st.plain] if j.which[i].plain else st.shapes,
			st.at,
			st.turn,
			st.closes,
			j.glass,
			&j.head,
		)
	})
	on_threads(
		j.threads,
		len(j.tiles),
		j,
		proc(data: rawptr, i: int) {
			j := (^Map_Job)(data)
			t := &j.tiles[i]
			level := t.entry / (MAP_AROUND * MAP_AROUND)
			side := tile_size(level)
			lo := [2]f32{f32(t.x), f32(t.y)} * side
			over: [dynamic]Cast // (what stands over it)
			defer delete(over)
			for c in j.casts do if c.plain == (level >= MAP_PLAIN) {
				st := &j.stood[c.stood]
				if st.hi.x >= lo.x - side / 32 && st.hi.y >= lo.y - side / 32 && st.lo.x <= lo.x + side * 33 / 32 && st.lo.y <= lo.y + side * 33 / 32 do append(&over, c)
			}
			tile_make(t, over[:])
		},
	)
	for &c in j.casts do cast_delete(&c) // (here, not in the frame that takes the tiles: hundreds of MB to give back)
	delete(j.casts)
	j.casts = nil
	sync.atomic_store(&j.done, true)
}

@(private = "file")
job_delete :: proc(j: ^Map_Job) {
	if j.thread != nil {
		thread.join(j.thread)
		thread.destroy(j.thread)
	}
	for &t in j.tiles {
		delete(t.texels)
		delete(t.rows)
		delete(t.ids)
		delete(t.owners)
	}
	delete(j.which)
	delete(j.tiles)
	free(j)
}

// The tiles that wait (or are to be made again), up to most of them
@(private = "file")
job_make :: proc(m: ^Shape_Map, most, threads: int) -> (j: ^Map_Job) {
	entries := make([dynamic]int, context.temp_allocator)
	for level := MAP_LEVELS - 1; level >= 0; level -= 1 { 	// (the far ones stand in for the near)
		for &t, i in m.tiles[level * MAP_AROUND * MAP_AROUND:][:MAP_AROUND * MAP_AROUND] {
			if len(entries) >= most do break
			if t.state != .Waiting && !(t.state == .Ready && t.stale) do continue
			append(&entries, level * MAP_AROUND * MAP_AROUND + i)
		}
	}
	if len(entries) == 0 do return
	j = new(Map_Job)
	j.head, j.stood, j.glass, j.threads = m.head, m.stood, m.glass, threads
	j.tiles = make([]Made_Tile, len(entries))
	for e, i in entries {
		t := &m.tiles[e]
		if t.state == .Waiting do t.state = .Making
		t.stale = false
		j.tiles[i].entry, j.tiles[i].x, j.tiles[i].y = e, t.x, t.y
	}
	which := make([dynamic]Which, context.temp_allocator)
	for &st, k in m.stood do if !st.gone {
		found: [2]bool
		for t in j.tiles {
			level := t.entry / (MAP_AROUND * MAP_AROUND)
			plain := level >= MAP_PLAIN
			if found[int(plain)] do continue
			side := tile_size(level)
			lo := [2]f32{f32(t.x), f32(t.y)} * side
			if st.hi.x < lo.x - side / 32 || st.hi.y < lo.y - side / 32 || st.lo.x > lo.x + side * 33 / 32 || st.lo.y > lo.y + side * 33 / 32 do continue
			found[int(plain)] = true
			append(&which, Which{k, plain})
			if found[0] && found[1] do break
		}
	}
	j.which = slice.clone(which[:])
	j.casts = make([]Cast, len(which))
	return
}

// ---------------------------------------------------------------- the pool

@(private = "file")
pool_take :: proc(m: ^Shape_Map, n: int) -> (first: int, ok: bool) {
	for &f, i in m.free do if f[1] >= n {
		first = f[0]
		f = {f[0] + n, f[1] - n}
		if f[1] == 0 do ordered_remove(&m.free, i)
		m.used += n
		return first, true
	}
	return
}

@(private = "file")
pool_give :: proc(m: ^Shape_Map, first, n: int) {
	if n == 0 do return
	m.used -= n
	i := 0
	for i < len(m.free) && m.free[i][0] < first do i += 1
	inject_at(&m.free, i, [2]int{first, n})
	if i + 1 < len(m.free) && m.free[i][0] + m.free[i][1] == m.free[i + 1][0] {
		m.free[i][1] += m.free[i + 1][1]
		ordered_remove(&m.free, i + 1)
	}
	if i > 0 && m.free[i - 1][0] + m.free[i - 1][1] == m.free[i][0] {
		m.free[i - 1][1] += m.free[i][1]
		ordered_remove(&m.free, i)
	}
}

@(private = "file")
made_units :: proc(t: ^Made_Tile) -> int {return MAP_TEXELS + len(t.rows) + (len(t.ids) + 3) / 4}

@(private = "file")
tile_drop :: proc(m: ^Shape_Map, e: int) {
	t := &m.tiles[e]
	pool_give(m, t.first, t.n)
	delete(t.owners)
	t^ = {}
	m.table[e] = 0
}

// A made tile's place in the pool and the table; ok: to be written there (what left meanwhile is blanked)
@(private = "file")
tile_place :: proc(m: ^Shape_Map, made: ^Made_Tile) -> bool {
	t := &m.tiles[made.entry]
	if t.x != made.x || t.y != made.y || (t.state != .Making && t.state != .Ready) do return false // (the viewer went on)
	for o in made.owners do if m.stood[o.stood].gone {
		if m.stood[o.stood].closes {
			if t.state == .Making do t.state = .Waiting
			else do t.stale = true
			return false
		}
		for &row in made.rows[o.first:][:o.n] do row = {0, 0, MAP_NOWHERE, 1}
	}
	first, n := 0, 0
	if made.texels != nil {
		n = made_units(made)
		ok: bool
		if first, ok = pool_take(m, n); !ok {
			m.full = true
			return false
		}
	}
	pool_give(m, t.first, t.n)
	delete(t.owners)
	t.first, t.n = first, n
	t.owners = slice.clone(made.owners[:])
	t.state = .Ready if n > 0 else .Empty
	m.table[made.entry] =
		{u32(first), u32(first + MAP_TEXELS + len(made.rows)) * 4} if n > 0 else 0
	return n > 0
}

@(private = "file")
table_write :: proc(g: ^eng.Gpu, m: ^Shape_Map, levels: bit_set[0 ..< MAP_LEVELS]) {
	N :: MAP_AROUND * MAP_AROUND
	for level in levels do eng.buffer_write(g, &m.pool, level * N * 8, slice.to_bytes(m.table[level * N:][:N]))
}

// ---------------------------------------------------------------- the tiles round the viewer

// Which tiles each level should hold for a viewer there: those that left dropped, new ones empty or waiting
@(private = "file")
tiles_place :: proc(
	m: ^Shape_Map,
	eye: [3]f32,
	all: bool,
) -> (
	changed: bit_set[0 ..< MAP_LEVELS],
) {
	N :: MAP_AROUND
	q := frame64(eye, m.head.u.xyz, m.head.v.xyz, m.head.h.xyz)
	reach := m.head.u.w / tile_size(0) + 0.5 // tiles, the same at each level; half a one early
	far := int(math.ceil(reach)) + 1
	wanted :: proc(d: [2]int, reach: f32) -> bool {
		x, y := f32(max(abs(d.x) - 1, 0)), f32(max(abs(d.y) - 1, 0))
		return x * x + y * y <= reach * reach
	}
	inner :: proc(d: [2]int, reach: f32, level: int) -> bool { 	// well within the level before's: not read
		x, y := f32(abs(d.x) + 1), f32(abs(d.y) + 1)
		return level > 0 && x * x + y * y <= reach * reach * 0.14 // (three quarters of the way there; across the light: what lies along it from the viewer may be far off all the same, and reads the finer one)
	}
	for level in 0 ..< MAP_LEVELS {
		side := tile_size(level)
		mid := [2]int{int(math.floor(q.x / f64(side))), int(math.floor(q.y / f64(side)))}
		if !all && mid == m.middle[level] do continue
		m.middle[level] = mid
		changed += {level}
		own := m.tiles[level * N * N:][:N * N]
		for &t, i in own do if t.state != .None {
			d := [2]int{int(t.x), int(t.y)} - mid
			if !wanted(d, reach) || inner(d, reach, level) do tile_drop(m, level * N * N + i)
		}
		stands := make([]bool, N * N, context.temp_allocator)
		for st in m.stood do if !st.gone {
			x0, y0 := max(int(math.floor(st.lo.x / side - 1.0 / 32)), mid.x - far), max(int(math.floor(st.lo.y / side - 1.0 / 32)), mid.y - far)
			x1, y1 := min(int(math.floor(st.hi.x / side + 1.0 / 32)), mid.x + far), min(int(math.floor(st.hi.y / side + 1.0 / 32)), mid.y + far)
			for y in y0 ..= y1 do for x in x0 ..= x1 do stands[(y & (N - 1)) * N + (x & (N - 1))] = true
		}
		for dy in -far ..= far do for dx in -far ..= far {
			if !wanted({dx, dy}, reach) do continue
			x, y := mid.x + dx, mid.y + dy
			i := (y & (N - 1)) * N + (x & (N - 1))
			t := &own[i]
			if t.state != .None do continue
			if inner({dx, dy}, reach, level) {
				m.table[level * N * N + i] = {MAP_FINER, 0} if stands[i] else 0
				continue
			}
			t.x, t.y = i32(x), i32(y)
			t.state = .Waiting if stands[i] else .Empty
			m.table[level * N * N + i] = {MAP_LATER, 0} if stands[i] else 0
		}
	}
	return
}

// All the tiles for a viewer there, now; the pool made larger when it must be (grown: bind it again). The GPU idle, outside
// any command that uses it
@(private = "file")
tiles_all :: proc(g: ^eng.Gpu, m: ^Shape_Map, eye: [3]f32) -> (grown: bool) {
	start := time.tick_now()
	if m.job != nil {
		job_delete(m.job)
		m.job = nil
	}
	for i in 0 ..< len(m.tiles) do if m.tiles[i].state != .None do tile_drop(m, i)
	m.eye = eye
	m.full = false
	tiles_place(m, eye, true)
	j := job_make(m, max(int), 17)
	need := MAP_FIRST
	if j != nil {
		job_run(j)
		for &t in j.tiles do if t.texels != nil do need += made_units(&t)
	}
	if need + need / 8 > m.room {
		spare := (eng.card_left(g) + m.pool.taken) / MAP_UNIT - need // (what the card has beyond it: at most half of that)
		pool_make(g, m, need + clamp(spare / 2, need / 32, need / 3))
		grown = true
	}
	clear(&m.free)
	append(&m.free, [2]int{MAP_FIRST, m.room - MAP_FIRST})
	m.used = 0
	content := make([]byte, need * MAP_UNIT)
	defer delete(content)
	n, by_level := 0, [MAP_LEVELS]int{}
	if j != nil {
		for &t in j.tiles do if tile_place(m, &t) {
			at := m.tiles[t.entry].first * MAP_UNIT
			for part in ([][]byte{slice.to_bytes(t.texels), slice.to_bytes(t.rows[:]), slice.to_bytes(t.ids[:])}) {
				copy(content[at:], part)
				at += len(part)
			}
			n += 1
			by_level[t.entry / (MAP_AROUND * MAP_AROUND)] += 1
		}
		job_delete(j)
	}
	copy(content, slice.to_bytes(m.table))
	eng.buffer_upload(g, &m.pool, content)
	fmt.printfln(
		"shape map: %d things, exact to %.0f m; %d tiles %v, %.1f MB of %.0f, made in %.0f ms",
		len(m.stood),
		m.head.u.w,
		n,
		by_level,
		f32(m.used * MAP_UNIT) / (1 << 20),
		f32(m.room * MAP_UNIT) / (1 << 20),
		time.duration_milliseconds(time.tick_since(start)),
	)
	return
}

// What stands and an empty pool; the tiles with the first viewer (shape_map_lost). from: how far a texel of 10 cm is no less
// than a pixel (m), the exact level's reach
shape_map_build :: proc(
	g: ^eng.Gpu,
	s: ^Scene,
	to_light: [3]f32,
	from: f32,
	on: bool,
) -> (
	m: Shape_Map,
) {
	m.on, m.made = on, on
	m.ubo = eng.buffer_create(g, size_of(Shape_Map_Head), {.UNIFORM_BUFFER, .TRANSFER_DST})
	if !on {
		m.pool = eng.buffer_create(g, 256, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
		return
	}
	h := linalg.normalize(to_light)
	u := linalg.normalize(linalg.cross([3]f32{0, 1, 0} if abs(h.y) < 0.9 else [3]f32{1, 0, 0}, h))
	v := linalg.cross(h, u)
	reach := clamp(from, 30, (MAP_AROUND / 2 - 3) * tile_size(0))
	m.head = {
		u = {u.x, u.y, u.z, reach},
		v = {v.x, v.y, v.z, 0},
		h = {h.x, h.y, h.z, 0},
	}
	eng.buffer_upload(g, &m.ubo, ([^]byte)(&m.head)[:size_of(Shape_Map_Head)])
	m.glass = glass_by_number(s, context.allocator)
	m.tiles = make([]Tile, MAP_TABLE)
	m.table = make([][2]u32, MAP_TABLE)
	m.stood = make([]Stood, len(s.instances))
	for &inst, i in s.instances {
		if inst.limb do m.stood[i].gone = true // (never in the map)
		if inst.limb do continue
		inst.still = i + 1
		st := &m.stood[i]
		st.at, st.turn, st.closes = inst.at, inst.turn, closes(s, inst)
		st.shapes = instance_shapes(s, inst)
		st.plain =
			s.protos[inst.proto].bold if s.protos[inst.proto].bold > 0 && len(st.shapes) == len(s.protos[inst.proto].shapes) else len(st.shapes)
		if !st.closes { 	// (the world's own may be taken away while a job reads them)
			st.shapes = slice.clone(st.shapes)
			for &shape in st.shapes do shape.planes = slice.clone(shape.planes)
		}
		mid, half := frame((inst.lo + inst.hi) / 2, u, v, h), (inst.hi - inst.lo) / 2
		wide := [2]f32{linalg.dot(linalg.abs(u), half), linalg.dot(linalg.abs(v), half)}
		st.lo, st.hi = mid.xy - wide, mid.xy + wide
	}
	m.eye = MAP_FAR // (nowhere yet)
	pool_make(g, &m, MAP_POOL_LEAST / MAP_UNIT)
	return
}

@(private = "file")
pool_make :: proc(g: ^eng.Gpu, m: ^Shape_Map, room: int) {
	eng.buffer_destroy(g, &m.pool)
	m.pool = eng.buffer_create(g, room * MAP_UNIT, {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
	m.room = room
}

// Whether the viewer is so far from where the tiles are that they are made at once (shape_map_again), or the pool ran out
shape_map_lost :: proc(m: ^Shape_Map, eye: [3]f32) -> bool {
	return m.made && (m.full || linalg.length(eye - m.eye) > m.head.u.w / 2)
}

// The tiles for a viewer there. Outside the frame's commands that use it; grown: bind it again
shape_map_again :: proc(g: ^eng.Gpu, m: ^Shape_Map, eye: [3]f32) -> (grown: bool) {
	return tiles_all(g, m, eye)
}

// Each frame, within its commands: the tiles made in the background sent, those that left the viewer's reach dropped, the next begun
shape_map_follow :: proc(g: ^eng.Gpu, m: ^Shape_Map, eye: [3]f32) {
	if !m.made do return
	changed := tiles_place(m, eye, false)
	m.eye = eye
	j := m.job
	sends := j != nil && sync.atomic_load(&j.done)
	if changed != {} || sends {
		eng.writes_begin(g)
		if sends {
			sent := 0
			for j.sent < len(j.tiles) && sent < MAP_SEND {
				t := &j.tiles[j.sent]
				if tile_place(m, t) {
					if !tile_write(g, m, t) do break // (the frame's room for writes: the rest later)
					sent += made_units(t) * MAP_UNIT
				}
				changed += {t.entry / (MAP_AROUND * MAP_AROUND)}
				j.sent += 1
			}
			if j.sent == len(j.tiles) {
				job_delete(j)
				m.job = nil
			}
		}
		table_write(g, m, changed)
		eng.writes_end(g)
	}
	if m.job == nil {
		if m.job = job_make(m, MAP_JOB, 4); m.job != nil do m.job.thread = thread.create_and_start_with_poly_data(m.job, job_run)
	}
}

@(private = "file")
tile_write :: proc(g: ^eng.Gpu, m: ^Shape_Map, t: ^Made_Tile) -> bool {
	at := m.tiles[t.entry].first * MAP_UNIT
	for part in ([][]byte{slice.to_bytes(t.texels), slice.to_bytes(t.rows[:]), slice.to_bytes(t.ids[:])}) {
		if !eng.buffer_write(g, &m.pool, at, part) { 	// no room this frame: its place given back, it waits
			tile_drop_to_wait(m, t.entry)
			return false
		}
		at += len(part)
	}
	return true
}

@(private = "file")
tile_drop_to_wait :: proc(m: ^Shape_Map, e: int) {
	x, y := m.tiles[e].x, m.tiles[e].y
	tile_drop(m, e)
	m.tiles[e].x, m.tiles[e].y, m.tiles[e].state = x, y, .Making
	m.table[e] = {MAP_LATER, 0}
}

// Between eng.writes_begin and writes_end, when something moved, came or went: the moving things' list anew
shape_map_moves :: proc(g: ^eng.Gpu, m: ^Shape_Map, s: ^Scene) {
	if !m.made do return
	context.allocator = context.temp_allocator
	casts: [dynamic]Cast
	here := make([]bool, len(m.stood))
	glass: []bool
	n_casters, n_rows := 0, 0
	m.left, m.left_at = false, m.viewer
	for inst in s.instances {
		if inst.limb && !inst.casts do continue
		if inst.still > 0 {
			here[inst.still - 1] = true
			continue
		}
		inst := inst
		if inst.shade != {} do inst.at, inst.lo, inst.hi = inst.at + inst.shade, inst.lo + inst.shade, inst.hi + inst.shade
		if linalg.length(m.viewer - linalg.clamp(m.viewer, inst.lo, inst.hi)) > MOVE_REACH {
			m.left = true
			continue
		}
		if glass == nil do glass = glass_by_number(s)
		c: Cast
		cast_make(
			&c,
			instance_shapes(s, inst),
			inst.at,
			inst.turn,
			closes(s, inst),
			glass,
			&m.head,
		)
		n_casters += len(c.casters)
		n_rows += len(c.rows)
		append(&casts, c)
	}
	for &st, i in m.stood do if !st.gone && !here[i] {
		st.gone = true
		house := false
		for &t, e in m.tiles do if t.state == .Ready do for o in t.owners do if o.stood == i {
			if st.closes {
				t.stale, house = true, true
				continue
			}
			blank := make([][4]f32, o.n)
			for &pl in blank do pl = {0, 0, MAP_NOWHERE, 1}
			eng.buffer_write(g, &m.pool, (t.first + MAP_TEXELS + o.first) * MAP_UNIT, slice.to_bytes(blank))
			if e >= MAP_AROUND * MAP_AROUND do t.stale = true // (what it hid is in no list there)
		}
		if house do m.full = true // (all again, the next frame: shape_map_lost)
	}
	m.moving = n_casters
	m.head.dims.x = 0
	m.on = true
	if n_casters > 0 {
		lo, hi := [2]f64{1e30, 1e30}, [2]f64{-1e30, -1e30}
		for c in casts do for k in c.casters {
			lo = {min(lo.x, c.base.x + f64(k.lo.x)), min(lo.y, c.base.y + f64(k.lo.y))}
			hi = {max(hi.x, c.base.x + f64(k.hi.x)), max(hi.y, c.base.y + f64(k.hi.y))}
		}
		corner := [2]f32{f32(lo.x) - 0.01, f32(lo.y) - 0.01}
		size := max(f32(max(hi.x - lo.x, hi.y - lo.y) + 0.02) / (MAP_TILE - 0.01), MOVE_CELL)
		m.head.dims.x = 1
		m.head.move = {1 / size, 0, corner.x, corner.y}
		cells := make([][2]u32, MAP_TILE * MAP_TILE)
		tops := make([]f32, MAP_TILE * MAP_TILE)
		for &t in tops do t = -MAP_FAR
		span :: proc(k: Caster, by: [3]f32, size: f32) -> (a, b: [2]int) {
			for i in 0 ..< 2 do a[i], b[i] = clamp(int((k.lo[i] + by[i]) / size), 0, MAP_TILE - 1), clamp(int((k.hi[i] + by[i]) / size), 0, MAP_TILE - 1)
			return
		}
		away :: proc(c: ^Cast, corner: [2]f32) -> [3]f32 {return {
				f32(c.base.x - f64(corner.x)),
				f32(c.base.y - f64(corner.y)),
				f32(c.base.z),
			}}
		for &c in casts {
			by := away(&c, corner)
			for k in c.casters {
				p, q := span(k, by, size)
				for y in p.y ..= q.y do for x in p.x ..= q.x {
					i := y * MAP_TILE + x
					cells[i].x += 1
					tops[i] = max(tops[i], k.top + by.z)
				}
			}
		}
		total, most: u32
		counts := make([]u32, len(cells))
		for &c, i in cells {
			n := c.x
			most = max(most, n)
			c = {total | min(n, 255) << 24, transmute(u32)tops[i]}
			total += n
		}
		if n_rows > MOVE_PLANES || total > MOVE_IDS || most > 255 {
			m.on = false
			return
		}
		ids := make([]u32, total)
		rows := make([dynamic][4]f32, 0, n_rows)
		for &c in casts {
			by := away(&c, corner)
			for k in c.casters {
				at := u32(len(rows))
				shift_rows(&rows, c.rows[k.row:][:k.n_rows], k.entry, by)
				p, q := span(k, by, size)
				for y in p.y ..= q.y do for x in p.x ..= q.x {
					i := y * MAP_TILE + x
					ids[cells[i].x & 0xffffff + counts[i]] = k.entry | at
					counts[i] += 1
				}
			}
		}
		eng.buffer_write(g, &m.pool, MOVE_AT * MAP_UNIT, slice.to_bytes(cells))
		eng.buffer_write(g, &m.pool, (MOVE_AT + MAP_TEXELS) * MAP_UNIT, slice.to_bytes(rows[:]))
		eng.buffer_write(
			g,
			&m.pool,
			(MOVE_AT + MAP_TEXELS + MOVE_PLANES) * MAP_UNIT,
			slice.to_bytes(ids),
		)
	}
	eng.buffer_write(g, &m.ubo, 0, ([^]byte)(&m.head)[:size_of(Shape_Map_Head)])
}

shape_map_destroy :: proc(g: ^eng.Gpu, m: ^Shape_Map) {
	if m.job != nil do job_delete(m.job)
	m.job = nil
	for t in m.tiles do delete(t.owners)
	for st in m.stood do if !st.closes && st.shapes != nil {
		for shape in st.shapes do delete(shape.planes)
		delete(st.shapes)
	}
	delete(m.stood)
	delete(m.glass)
	delete(m.tiles)
	delete(m.table)
	delete(m.free)
	for b in ([]^eng.Buffer{&m.ubo, &m.pool}) do eng.buffer_destroy(g, b)
}
