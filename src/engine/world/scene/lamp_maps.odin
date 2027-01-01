// The lamps' shape maps (the shadow rework, 2026-12-23): shape_map.odin's lists seen from a point. A map of the
// ways round a light (an octahedron unfolded, LAMP_SIDE texels a side) lists in each texel the whole shapes that
// can stand between the light and what lies that way, within its reach: none: lit; `closed`: a house's shape
// covers the texel from that distance on: dark beyond; else each is met exactly.
//
// A flame's light moves (up and down, `sway`): a texel lists what can shadow it from anywhere on that way, and
// the test runs to where the light is now. A texel is a cone: at t along its middle it is t tan(half angle)
// wide, so a shape grown by it (its planes moved out: linear in t) is met by the cone's middle as the shape is
// by the cone; shrunk by it, the whole cone is inside (scene_shadow_soft's way).
//
// Its own holder casts none: what stands in the flame (Lamp_In.top, .thick), or round a glowing thing's middle.
//
// What moves or is added: a list a lamp of the moving shapes within its reach, anew each frame something moves
// (lamp_maps_moves). A house moved: back to the rays (`made`).
package scene

import eng "../gpu"
import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:mem"
import "core:slice"
import "core:time"

LAMP_SIDE :: 128 // about 1.6 degrees a texel: 9 cm at 3 m
LAMP_MAPS :: 32
LAMP_MOVE_PLANES :: 1 << 14 // room
LAMP_MOVE_IDS :: 2048 * LAMP_MAPS
LAMP_MOVE_SIDE :: 32 // 2026-12-24: a pixel tries only the moving shapes that lie its way, and nearer than it (2026-12-25: 16 until then)

Lamp_In :: struct {
	at:        [3]f32, // the light's middle place
	sway:      f32, // m: how far up and down from there it moves
	reach:     f32, // m
	foot, top: [3]f32, // the flame it comes from, and how thick (0: no flame): what stands in it is its holder
	thick:     f32,
}

Lamp :: struct {
	using _: Lamp_In,
	texel:   int, // its first in texels
	movers:  u32, // the moving shapes near it: 1 + their table's place in ids (LAMP_MOVE_SIDE² lists by the way they lie; 0: none)
}

Lamp_Maps :: struct {
	made:            bool,
	n:               int,
	lamps:           [LAMP_MAPS]Lamp,
	stills:          []Still, // by Instance.still
	n_planes, n_ids: int,
	texels:          eng.Buffer, // R32G32_UINT: first entry (24 bits), their number; closed (m)
	ids:             eng.Buffer, // R32G32_UINT: shape_map.odin's entries, from how far off (m) each stands in the way: nearest first
	planes:          eng.Buffer, // R32G32B32A32_SFLOAT rows: a pair of faces (between them where |dot(xyz, p) + w| <= 1); a plane (inside where dot(xyz, p) <= w); a round shape's two
}

// octahedron: a texel's place (0..1) to the way it looks (shaders/lib/lamp_maps.slang's lamp_uv undone)
@(private = "file")
lamp_way :: proc(x, y: f32) -> [3]f32 {
	p := [2]f32{x, y} * 2 - 1
	d := [3]f32{p.x, p.y, 1 - abs(p.x) - abs(p.y)}
	if d.z < 0 do d.xy = {(1 - abs(p.y)) * (1 if p.x >= 0 else -1), (1 - abs(p.x)) * (1 if p.y >= 0 else -1)}
	return linalg.normalize(d)
}

@(private = "file")
near_box :: proc(p, lo, hi: [3]f32) -> f32 { 	// m from p to the box
	d := linalg.max(linalg.max(lo - p, p - hi), [3]f32{})
	return linalg.length(d)
}

@(private = "file")
round_dist :: proc(p: [3]f32, a, b: [4]f32) -> f32 {
	d := b.xyz - a.xyz
	t := clamp(linalg.dot(p - a.xyz, d) / max(linalg.dot(d, d), 1e-12), 0, 1)
	return linalg.length(p - a.xyz - d * t) - a.w
}

// Whether a shape stands in the lamp's flame (or its glowing thing)
@(private = "file")
holds :: proc(l: Lamp_In, so: Solid, planes: [][4]f32) -> bool {
	STEPS :: 16
	for i in 0 ..= STEPS {
		p := linalg.lerp(l.foot, l.top, f32(i) / STEPS)
		if so.entry & MAP_ROUND != 0 {
			if round_dist(p, planes[so.first], planes[so.first + 1]) <= l.thick do return true
			continue
		}
		in_ := true
		for pl in planes[so.first:][:so.n] do if linalg.dot(pl.xyz, p) - pl.w > l.thick do in_ = false
		if in_ do return true
	}
	return false
}

// The solids' rows for the shader, their entries counted from base
@(private = "file")
rows_of :: proc(solids: []Solid, planes: [][4]f32, base: int, rows: ^[dynamic][4]f32) {
	for &so in solids {
		own := planes[so.first:][:so.n]
		so.entry |= u32(base + len(rows)) | u32(max(so.n - 6, 0)) << 22
		if so.entry & MAP_ROUND != 0 {
			append(rows, ..own)
			continue
		}
		for k in 0 ..< 3 {
			a, b := own[2 * k], own[2 * k + 1]
			size := max((a.w + b.w) / 2, 1e-5)
			append(rows, [4]f32{a.x / size, a.y / size, a.z / size, (b.w - a.w) / 2 / size})
		}
		append(rows, ..own[6:])
		if so.entry & MAP_LOOK == MAP_LOOK do append(rows, ..so.look[:]) // (a look's shape: shape_map.odin)
	}
}

lamp_maps_build :: proc(g: ^eng.Gpu, s: ^Scene, lamps: []Lamp_In) -> (m: Lamp_Maps) {
	start := time.tick_now()
	m.stills = make([]Still, len(s.instances))
	context.allocator = context.temp_allocator
	m.n = min(len(lamps), LAMP_MAPS)
	m.made = m.n > 0
	planes: [dynamic][4]f32
	solids: [dynamic]Solid
	rows: [dynamic][4]f32
	for &inst, i in s.instances {
		if inst.limb do continue
		inst.still = i + 1
		m.stills[i].first, m.stills[i].closes = len(rows), closes(s, inst)
		own := len(solids)
		near := false
		for l in lamps[:m.n] do if near_box(l.at, inst.lo, inst.hi) <= l.reach + l.sway do near = true
		if near do solids_of(s, inst, &planes, &solids)
		if s.protos[inst.proto].holder do for &so in solids[own:] do so.whole = i + 1
		rows_of(solids[own:], planes[:], 0, &rows)
		m.stills[i].n = len(rows) - m.stills[i].first
	}
	N :: LAMP_SIDE * LAMP_SIDE
	texels := make([][2]u32, max(N * m.n, 1))
	ids: [dynamic][2]u32
	for l, li in lamps[:m.n] {
		m.lamps[li] = {l, N * li, 0}
		Near :: struct {
			so:        Solid,
			dir:       [3]f32,
			dist, rad: f32,
		}
		near: [dynamic]Near
		held, whole: int
		for so in solids do if so.whole > 0 && near_box(l.at, so.lo, so.hi) <= l.reach + l.sway && holds(l, so, planes[:]) do whole = so.whole
		for so in solids {
			if near_box(l.at, so.lo, so.hi) > l.reach + l.sway do continue
			if whole > 0 && so.whole == whole || holds(l, so, planes[:]) {
				held += 1
				continue
			}
			to := (so.lo + so.hi) / 2 - l.at
			append(
				&near,
				Near {
					so,
					linalg.normalize(to + {0, 1e-6, 0}),
					linalg.length(to),
					linalg.length(so.hi - so.lo) / 2 + l.sway,
				},
			)
		}
		listed, dark, most, first := 0, 0, 0, len(ids)
		Row :: struct {
			// of texels: each made by itself, on every core
			ids:                [dynamic][2]u32,
			listed, dark, most: int,
		}
		Work :: struct {
			l:      Lamp_In,
			near:   []Near,
			planes: [][4]f32,
			texels: [][2]u32,
			rows:   [LAMP_SIDE]Row,
		}
		work := Work {
			l      = l,
			near   = near[:],
			planes = planes[:],
			texels = texels[N * li:][:N],
		}
		on_threads(
			17,
			LAMP_SIDE,
			&work,
			proc(data: rawptr, y: int) {
				w := (^Work)(data)
				l, near, planes := w.l, w.near, w.planes
				row := &w.rows[y]
				ids := make([dynamic][2]u32, 0, 1024, runtime.heap_allocator())
				for x in 0 ..< LAMP_SIDE {
					d := lamp_way((f32(x) + 0.5) / LAMP_SIDE, (f32(y) + 0.5) / LAMP_SIDE)
					c: f32 = 1
					for k in 0 ..< 9 do c = min(c, linalg.dot(d, lamp_way((f32(x) + f32(k % 3) / 2) / LAMP_SIDE, (f32(y) + f32(k / 3) / 2) / LAMP_SIDE)))
					half := math.acos(min(c, 1)) * 1.05 + 1e-4
					wide, long := math.tan(half), 1 / math.cos(half)
					// where the cone's middle is in the shape grown (grow 1) or shrunk (-1) by the cone and the light's way
					met :: proc(
						l: Lamp_In,
						so: Solid,
						planes: [][4]f32,
						d: [3]f32,
						wide, grow: f32,
					) -> (
						t0, t1: f32,
					) {
						t0, t1 = 0, l.reach + l.sway
						for pl in planes[so.first:][:so.n] {
							f := linalg.dot(pl.xyz, l.at) - pl.w - grow * l.sway * abs(pl.y)
							k := linalg.dot(pl.xyz, d) - grow * wide
							if k > 1e-9 do t1 = min(t1, -f / k)
							else if k < -1e-9 do t0 = max(t0, -f / k)
							else if f > 0 do return 1, 0
						}
						return
					}
					closed, closer := MAP_FAR, -1
					cone: [dynamic; 256]int
					for n, i in near {
						if n.dist > n.rad && linalg.dot(d, n.dir) < math.cos(min(half + math.asin(n.rad / n.dist), math.PI)) do continue
						if len(cone) == 256 do fmt.panicf("lamp map: more than 256 shapes one way")
						append(&cone, i)
						if !n.so.closes || n.so.entry & (MAP_ROUND | MAP_PANE) != 0 do continue
						if t0, t1 := met(l, n.so, planes, d, wide, -1); t0 < t1 && t0 > l.sway && t0 * long + MAP_LIFT < closed do closed, closer = t0 * long + MAP_LIFT, i
					}
					at := len(ids)
					for i in cone {
						n := near[i]
						if i == closer do continue
						from := n.dist - n.rad
						if n.so.entry & MAP_ROUND == 0 {
							t0, t1 := met(l, n.so, planes, d, wide, 1)
							if t0 >= t1 || t0 > closed do continue
							from = t0
						} else if from > closed do continue
						append(&ids, [2]u32{n.so.entry, transmute(u32)max(from - MAP_LIFT, 0)})
					}
					slice.sort_by(
						ids[at:],
						proc(a, b: [2]u32) -> bool {return transmute(f32)a.y < transmute(f32)b.y},
					)
					count := len(ids) - at
					assert(count < 256)
					w.texels[y * LAMP_SIDE + x] = {
						u32(at) | u32(count) << 24,
						transmute(u32)closed,
					}
					row.most = max(row.most, count)
					if count > 0 do row.listed += 1
					else if closer >= 0 do row.dark += 1
				}
				row.ids = ids
			},
		)
		for &row, y in work.rows { 	// one after another
			for &t in work.texels[y * LAMP_SIDE:][:LAMP_SIDE] do t.x += u32(len(ids))
			append(&ids, ..row.ids[:])
			delete(row.ids)
			listed, dark, most = listed + row.listed, dark + row.dark, max(most, row.most)
		}
		fmt.printfln(
			"lamp map: reach %.2f m, moves %.0f cm; %d shapes near, %d its holder's; empty %.0f%%, closed %.0f%%, listed %.0f%% (%.1f on average, %d at most)",
			l.reach,
			l.sway * 100,
			len(near),
			held,
			100 * f32(N - listed - dark) / N,
			100 * f32(dark) / N,
			100 * f32(listed) / N,
			f32(len(ids) - first) / f32(max(listed, 1)),
			most,
		)
	}
	m.n_planes, m.n_ids = len(rows), len(ids)
	assert(len(ids) + LAMP_MOVE_IDS < 1 << 24 && len(rows) + LAMP_MOVE_PLANES < 1 << 22)
	put :: proc(g: ^eng.Gpu, data: []byte, room: int) -> (b: eng.Buffer) {
		b = eng.buffer_create(g, len(data) + max(room, 16), {.UNIFORM_TEXEL_BUFFER, .TRANSFER_DST})
		if len(data) > 0 do eng.buffer_upload(g, &b, data)
		return
	}
	m.texels = put(g, mem.slice_to_bytes(texels), 0)
	m.ids = put(g, mem.slice_to_bytes(ids[:]), LAMP_MOVE_IDS * 8 if m.made else 0)
	m.planes = put(g, mem.slice_to_bytes(rows[:]), LAMP_MOVE_PLANES * 16 if m.made else 0)
	if m.made do fmt.printfln("lamp maps: %d, %.1f MB, made in %.0f ms", m.n, f32(len(texels) * 8 + len(ids) * 8 + len(rows) * 16) / (1 << 20), time.duration_milliseconds(time.tick_since(start)))
	return
}

// As shape_map_moves
// now: where each lamp is this frame, when these lists are for this frame alone; else they hold wherever it sways
lamp_maps_moves :: proc(g: ^eng.Gpu, m: ^Lamp_Maps, s: ^Scene, now: [][3]f32 = nil) {
	if !m.made do return
	context.allocator = context.temp_allocator
	planes: [dynamic][4]f32
	solids: [dynamic]Solid
	here := make([]bool, len(m.stills))
	for inst in s.instances {
		if inst.limb && !inst.casts do continue
		if inst.still > 0 {
			here[inst.still - 1] = true
			continue
		}
		inst := inst
		if inst.shade != {} do inst.at, inst.lo, inst.hi = inst.at + inst.shade, inst.lo + inst.shade, inst.hi + inst.shade
		near := false
		for l in m.lamps[:m.n] do if near_box(l.at, inst.lo, inst.hi) <= l.reach + l.sway do near = true
		if near do solids_of(s, inst, &planes, &solids)
	}
	for &st, i in m.stills do if !st.gone && !here[i] {
		st.gone = true
		if st.n == 0 do continue
		if st.closes {
			m.made = false
			return
		}
		blank := make([][4]f32, st.n)
		for &pl in blank do pl = {0, 0, 0, MAP_NOWHERE}
		eng.buffer_write(g, &m.planes, st.first * 16, mem.slice_to_bytes(blank))
	}
	rows: [dynamic][4]f32
	rows_of(solids[:], planes[:], m.n_planes, &rows)
	ids: [dynamic][2]u32
	S :: LAMP_MOVE_SIDE
	Way :: struct {
		d:          [3]f32,
		wide, thin: f32, // the cosine and sine of its half angle
	}
	// each part of the ways round (made once), and first each four of them together
	@(static) ways: [S * S]Way
	@(static) fours: [S * S / 4]Way
	ways_make :: proc(ways: []Way, S: int) {for &q, i in ways {
			d := lamp_way((f32(i % S) + 0.5) / f32(S), (f32(i / S) + 0.5) / f32(S))
			c: f32 = 1
			for k in 0 ..< 9 do c = min(c, linalg.dot(d, lamp_way((f32(i % S) + f32(k % 3) / 2) / f32(S), (f32(i / S) + f32(k / 3) / 2) / f32(S))))
			half := math.acos(clamp(c, -1, 1)) * 1.05 + 1e-3
			q = {d, math.cos(half), math.sin(half)}
		}}
	if ways[0].wide == 0 {
		ways_make(ways[:], S)
		ways_make(fours[:], S / 2)
	}
	meets :: proc(q, n: Way) -> bool {return(
			n.wide < 0 ||
			linalg.dot(q.d, n.d) >= q.wide * n.wide - q.thin * n.thin \
		)}
	Near :: struct {
		using _: Way, // to its middle
		from:    f32,
		entry:   u32,
	}
	near, some: [dynamic]Near
	for &l, li in m.lamps[:m.n] {
		clear(&near)
		at, sway := l.at, l.sway // (2026-12-25: a fire's 22 cm had each limb of the goblins round it in twice the lists)
		if len(now) > 0 do at, sway = now[li], 0.002
		for so in solids do if near_box(at, so.lo, so.hi) <= l.reach + sway && !holds(l, so, planes[:]) {
			to := (so.lo + so.hi) / 2 - at
			dist, rad := linalg.length(to), linalg.length(so.hi - so.lo) / 2 + sway
			to /= max(dist, 1e-6)
			sine := min(rad / max(dist, 1e-6), 1)
			append(&near, Near{{to, math.sqrt(1 - sine * sine) if sine < 1 else -1, sine if sine < 1 else 0}, max(dist - rad - MAP_LIFT, 0), so.entry})
		}
		slice.sort_by(near[:], proc(a, b: Near) -> bool {return a.from < b.from})
		l.movers = 0
		if len(near) == 0 do continue
		table := len(ids)
		l.movers = u32(m.n_ids + table) + 1
		resize(&ids, table + S * S)
		for four, f in fours {
			clear(&some)
			for n in near do if meets(four, n) do append(&some, n)
			for k in 0 ..< 4 {
				i := (f / (S / 2) * 2 + k / 2) * S + f % (S / 2) * 2 + k % 2
				first := len(ids)
				for n in some do if meets(ways[i], n) do append(&ids, [2]u32{n.entry, transmute(u32)n.from})
				ids[table + i] = {u32(m.n_ids + first) | u32(min(len(ids) - first, 255)) << 24, 0}
				if len(ids) - first > 255 do m.made = false
			}
		}
	}
	if len(rows) > LAMP_MOVE_PLANES || len(ids) > LAMP_MOVE_IDS do m.made = false
	if !m.made do return
	eng.buffer_write(g, &m.ids, m.n_ids * 8, mem.slice_to_bytes(ids[:]))
	eng.buffer_write(g, &m.planes, m.n_planes * 16, mem.slice_to_bytes(rows[:]))
}

lamp_maps_destroy :: proc(g: ^eng.Gpu, m: ^Lamp_Maps) {
	delete(m.stills)
	for b in ([]^eng.Buffer{&m.texels, &m.ids, &m.planes}) do eng.buffer_destroy(g, b)
}
