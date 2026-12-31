// A forest on a land (FOREST.md, stage 3): the scene file's ground.forest names a tree's recipe (../../../shared/object/pine.json), and the rule
// (shaders/lib/forest_rule.slang) says where trees stand. The rule is asked on the card every frame, no tree is listed here and none is an
// object of the scene. The same trees are drawn in three ways, by how large they are in the picture:
//   near    from the pine's own twigs, branches and trunk (../../../shared/gen/pine.odin)
//   middle  one square a tree with that pine's picture, taken by the card from those twigs when the world opens: 8 trees (4 of each, if there are two kinds: ground.forest_second), 8 sides, 5 heights
//   far     a raised layer of the land; its light is measured through the pictures (forest_mean)
// They are drawn after the shapes and the ground, onto them; what light a tree's pixel gives back is worked out in scene_resolve_forest and lit in
// scene_shade_forest. Programs of their own: a scene without a forest runs what it ran before.
// Their shadows (stage 4): near the eye drawn as the sun sees them (shade_frame), once, and again when the eye has moved on; further off a mean by
// height and density.
package world

import "../shared/gen"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import eng "gpu"
import "land"
import vk "vendor:vulkan"

FOREST_STEP :: f32(4) // m, forest_rule.slang's
FOREST_TOP :: f32(20) // m: the layer's highest (forest.slang's HIGHEST)
FOREST_PLACES :: 1024 // places kept each way about the eye
FOREST_FIRST :: 3 // the first of the land's rings with a layer
FOREST_NEAR :: 4096 // trees drawn from twigs, at most
FOREST_MIDDLE :: 131072 // from pictures
FOREST_CLEAR :: 128
FOREST_BARE :: 64 // things on the ground without blades in them, the nearest
FOREST_TALL, FOREST_LOW :: 4096, 16384 // what grows under the trees, drawn at most: bushes and young trees, ferns and bilberries
FOREST_THIN :: 4096 // under a high eye, from half their twigs (forest.slang's MOST_THIN)
FOREST_LOW_STEP :: f32(0.8) // m (forest.slang's LOW_STEP)
UNDER :: [7]int{3, 3, 3, 2, 2, 0, 3} // so many different of each (forest_low.slang): fern, low shrub, bush, young trees; the young fir takes two of the trees' places (FIR); dead wood
FIR, FIR_KIND, FIR_K :: 6, 7, 5
// It ends where it is so many pixels tall, half of it at half that distance: the low, the tall. NME_UNDER=low,tall: other numbers; off: none grows
FOREST_LOW_PX, FOREST_TALL_PX :: f32(8), f32(20)
FOREST_CELL :: [2]u32{80, 208} // a picture's texels
FOREST_FINE :: 4 // it is drawn so many times finer
FOREST_SIDES, FOREST_UPS :: 8, 5
FOREST_SHADE :: 1024 // texels across a level of the shade
FOREST_SHADE_FINE :: f32(0.08) // m: its finest texel, about what the sun's own width blurs over 9 m
SHADE_LEVELS :: 5
FOREST_WIND :: [2]f32{0.16, 0.012} // m: a tree's top in a gust; a branch, a metre out (by the square of it)
FOREST_RAYS, FOREST_RAYS_FIRST :: 768, 16 // the far forest's mean light: rays a direction, one a frame (some 3 ms on a GTX 1070); shown from so many on, at a start all of these in the first frame
@(private = "file")
UPS := [FOREST_UPS]f32{0, 0.25, 0.6, 1.05, math.PI / 2} // radians (forest.slang's UP_AT)

// NME_FOREST=near,far: other numbers, for tests
FOREST_GREEN :: [2]f32{0.72, 0.3} // what grows under the trees, as a colour of the floor: so much of its leaves' own; so much of the floor on the whole
// Looked at from above the trees, the layer lies under their tops too, so high (share of its height): between them one sees crowns, not the ground (NME_FOREST_SEA=off: not)
FOREST_SEA :: f32(0.48)
// In the wood one sees 15 to 25 m: young trees fill the room between the trunks, and right behind them the layer rises (from .. to m) to nearly the trees'
// height, the more solid part of that wall: what lies beyond is hidden and not drawn (the user, 2026-12-28). NME_WALL=from,to,height
FOREST_WALL :: [3]f32{38, 55, 0.85}
// How large a tree is where it is drawn in another way: pixels a metre (at most: a picture's texel is about a pixel; at least: a tree 15 m tall has 16)
FOREST_NEAR_PX :: f32(14)
FOREST_FAR_PX :: f32(1.08)
// Under the eye trees are drawn from their twigs further off, as far round as so many times the eye's height over them (NME_FOREST_BELOW)
FOREST_BELOW :: f32(0.7)

Forest_Kind :: struct {
	// forest.slang's Kind
	needles, through, bark_low, bark_high, crown, more: [4]f32,
	holds:                                              [4][4]f32, // of each twig picture the part that holds anything: from, to along (0..1), from, to across
	alone, among:                                       [32]f32,
	phase:                                              [32][4]f32,
}
Forest_Block :: struct {
	// forest.slang's
	litter, moss:      [4]f32,
	green, low:        [4]f32,
	kinds:             [9]Forest_Kind,
	steps, frame, sea: [4]f32,
	pines, has:        [24][4]f32,
	clear:             [FOREST_CLEAR][4]f32,
	shade:             [SHADE_LEVELS][4]f32,
	shaded:            [4]f32,
	wind, blown:       [4]f32,
	grass:             gen.Meadow_Block,
	bare:              [FOREST_BARE][2][4]f32,
	bare_n:            [4]f32,
}
@(private = "file")
Twig :: struct {
	at, along, face: [4]f32,
}

World_Forest :: struct {
	on:                                                 bool,
	b:                                                  Forest_Block,
	block:                                              eng.Buffer,
	twigs, limbs, near, middle, args:                   eng.Buffer,
	needles, pictures, ways, mean, canopy, places, low: eng.Image, // ways: how the pictures' needles go
	what, deep:                                         eng.Image, // a picture being taken
	place, make_, seen, picture, levels, mean_pass:     eng.Compute,
	draw_twigs, draw_limbs, draw_trunks, draw_middle:   eng.Compute,
	most_twigs, most_limbs, most_trunk:                 u32,
	closed:                                             f32, // 1: the layer under the tops
	wall:                                               [3]f32,
	under:                                              bool, // something grows under them
	place_low, seen_low, shade_low, shade_twigs:        eng.Compute,
	low_at:                                             [2]int, // the middle its places were made for
	most_under:                                         [2][2]u32, // the tall, the low: twigs, branches
	made:                                               [land.RINGS][2]int, // the rings' middles the layer was made for
	places_at:                                          [2]int,
	ready, taken:                                       bool, // the maps made once; the pictures taken
	sun:                                                f32, // its height the mean light was measured for
	rays:                                               int, // of it done
	sums:                                               eng.Buffer, // its rays' sums, and where the CPU reads them once they are all in
	sums_back:                                          eng.Buffer,
	back_in:                                            int, // frames until they are there; 0: none on the way
	made_of:                                            u128, // all it is made from but the sun
	key:                                                u128, // that and the sun's height: its name in the store
	edits:                                              int, // of the land's, so many are known here
	shade, shade_drawn:                                 eng.Image, // its levels one under the other; one being drawn
	shade_seen, shade_crowns, shade_trunks, shade_keep: eng.Compute,
	shade_made:                                         [SHADE_LEVELS]bool,
	shade_sun:                                          [3]f32,
	gale:                                               f32, // how strong the wind is, 1: a light one (NME_WIND=1), 0: none
	px:                                                 [2]f32, // pixels a metre at the two changes
	meadow:                                             Meadow, // on its open ground (grass.odin)
	stand:                                              [dynamic][2][4]f32, // what stands on the ground (forest.slang's Bare)
	below:                                              f32, // under the eye twigs so far round, times its height
}

@(private)
forest_open :: proc(w: ^World) {
	f, g, path := &w.forest, w.g, w.s.file.ground.forest
	if path == "" || !w.land.on do return
	from, taken := time.tick_now(), eng.card_memory.now
	recipes: [2]gen.Pine_Params
	paths, kinds := [2]string{path, w.s.file.ground.forest_second}, 1
	for name, k in paths {
		if name == "" do continue
		data, err := os.read_entire_file(name, context.temp_allocator)
		p, ok := gen.pine_parse(data)
		if err != nil || !ok {
			fmt.eprintln("forest: can't read", name)
			if k == 0 do return
			continue
		}
		recipes[k], kinds = p, k + 1
	}
	f.px = {FOREST_NEAR_PX, FOREST_FAR_PX}
	f.below = FOREST_BELOW
	if v, fine := strconv.parse_f32(eng.env("NME_FOREST_BELOW")); fine do f.below = v
	for s, i in strings.split(eng.env("NME_FOREST"), ",", context.temp_allocator) do if v, fine := strconv.parse_f32(s); fine && i < 2 do f.px[i] = v
	twigs := make([dynamic]Twig, context.temp_allocator)
	limbs := make([dynamic]gen.Pine_Limb, context.temp_allocator)
	b := &f.b
	b^ = {}
	own_reach: [8]f32
	each := 8 / kinds // of the eight pictures' trees, so many a kind: a second one takes no more room
	for p, kind in recipes[:kinds] {
		K := &b.kinds[kind]
		n_differ := clamp(p.differing, 1, each)
		reach, low, high, hangs: f32 = 0, 1, 0, 1
		area := gen.pine_twig_area(p) // a twig's needles seen from a side
		wide := make([dynamic]f32, context.temp_allocator)
		first := len(twigs)
		for j in 0 ..< each {
			i := kind * each + j
			if j >= n_differ {
				b.pines[i], b.has[i] = b.pines[i - n_differ], b.has[i - n_differ]
				continue
			}
			t := gen.pine_grow(p, j, context.temp_allocator)
			b.pines[i] = {t.tall, f32(len(twigs)), f32(len(limbs)), f32(len(t.trunk))}
			b.has[i] = {
				f32(len(t.twigs)),
				f32(len(t.trunk) + len(t.limbs)),
				f32(kind),
				p.forms[j % len(p.forms)].begins if len(p.forms) > 0 else p.crown.begins,
			}
			f.most_twigs, f.most_limbs, f.most_trunk =
				max(f.most_twigs, u32(len(t.twigs))),
				max(f.most_limbs, u32(len(t.limbs))),
				max(f.most_trunk, u32(len(t.trunk)))
			far_out: f32
			for q in t.twigs {
				append(
					&twigs,
					Twig {
						{q.at.x, q.at.y, q.at.z, q.shade},
						{
							q.along.x,
							q.along.y,
							q.along.z,
							f32(q.kind + kind * gen.PINE_TWIG_KINDS),
						},
						{
							q.face.x,
							q.face.y,
							q.face.z,
							min(q.alone, 0.999) + math.floor(q.among * 1000),
						},
					},
				)
				end := q.at + q.along * p.twig.size
				append(&wide, linalg.length(end.xz))
				far_out = max(far_out, linalg.length(end.xz) + 0.1)
				reach = max(reach, far_out)
				low, high, hangs =
					min(low, q.at.y / t.tall),
					max(high, end.y / t.tall),
					min(hangs, end.y / t.tall)
			}
			own_reach[i] = far_out
			append(&limbs, ..t.trunk[:]); append(&limbs, ..t.limbs[:])
			for h in 0 ..< 32 {K.alone[h] += t.alone[h] / f32(n_differ); K.among[h] += t.among[h] / f32(n_differ)}
		}
		for j in 0 ..< each do b.has[kind * each + j].w += math.ceil(100 * own_reach[kind * each + j % n_differ] / reach)
		slice.sort(wide[:])
		c := p.colours
		leaves := p.leaf.long > 0
		high = max(high, 1)
		K.needles, K.through =
			four(c.needles, p.twig.size), four(c.through, 0.012 if leaves else p.twig.needle_wide)
		K.bark_low, K.bark_high = four(c.bark_low, high - 1), four(c.bark_high, reach)
		if kind == 0 do b.litter, b.moss = four(c.litter, 0), four(c.moss, 0)
		// the crown as a ball: nine tenths of its twigs' tips lie in its width; its needles' area over its room, the tufts standing one behind another (0.11: forest.slang's others_sun)
		ball := wide[len(wide) * 9 / 10]
		half := (high - low) / 2
		tall := (p.tall[0] + p.tall[1]) / 2
		K.crown = {
			(low + high) / 2,
			half,
			ball,
			0.11 *
			area *
			f32(len(twigs) - first) /
			f32(n_differ) /
			(4.0 / 3 * math.PI * ball * ball * half * tall),
		}
		K.more = {1 if leaves else 0, min(low, hangs, 0.5), 0, f32(1024 * kind)}
		for &v, i in K.phase do v = forest_phase(math.PI * f32(i) / 31)
		fmt.printfln(
			"forest: %s: %d trees, %d twigs each, crowns %.1f m wide, from %.2f to %.2f of the height, %.2f a metre",
			paths[kind],
			n_differ,
			(len(twigs) - first) / n_differ,
			2 * ball,
			low,
			high,
			K.crown.w,
		)
	}
	under := w.s.file.ground.forest_under
	sheets := make([dynamic]gen.Pine_Params, context.temp_allocator)
	if len(under) == len(UNDER) && eng.env("NME_UNDER") != "off" {
		next := 8
		green: [3]f32
		for count, k in UNDER {
			data, err := os.read_entire_file(under[k], context.temp_allocator)
			p, ok := gen.pine_parse(data)
			if err != nil || !ok {
				fmt.eprintln("forest: can't read", under[k], "(nothing grows under the trees)")
				clear(&sheets)
				break
			}
			append(&sheets, p)
			K := &b.kinds[2 + k]
			c := p.colours
			if k == FIR_K { 	// a tree among the trees: with pictures of its own, instead of two of the second kind's
				reach, low, high: f32 = 0, 1, 1
				wide := make([dynamic]f32, context.temp_allocator)
				first := len(twigs)
				of_wood :: proc(K: ^Forest_Kind, y, tall: f32) -> f32 {return(
						K.among[clamp(int(y / tall * 32), 0, 31)] \
					)} 	// the sky the trees over it leave
				pines_ := (recipes[0].tall[0] + recipes[0].tall[1]) / 2
				for j in 0 ..< 2 {
					t := gen.pine_grow(p, j, context.temp_allocator)
					b.pines[FIR + j] = {
						t.tall,
						f32(len(twigs)),
						f32(len(limbs)),
						f32(len(t.trunk)),
					}
					b.has[FIR + j] = {
						f32(len(t.twigs)),
						f32(len(t.trunk) + len(t.limbs)),
						FIR_KIND,
						100,
					}
					f.most_twigs, f.most_limbs, f.most_trunk =
						max(f.most_twigs, u32(len(t.twigs))),
						max(f.most_limbs, u32(len(t.limbs))),
						max(f.most_trunk, u32(len(t.trunk)))
					for q in t.twigs {
						open := of_wood(&b.kinds[0], q.at.y, pines_)
						append(
							&twigs,
							Twig {
								{q.at.x, q.at.y, q.at.z, q.shade},
								{
									q.along.x,
									q.along.y,
									q.along.z,
									f32(q.kind + FIR_KIND * gen.PINE_TWIG_KINDS),
								},
								{
									q.face.x,
									q.face.y,
									q.face.z,
									min(q.alone, 0.999) + math.floor(q.alone * open * 1000),
								},
							},
						)
						end := q.at + q.along * p.twig.size
						append(&wide, linalg.length(end.xz))
						reach = max(reach, linalg.length(end.xz) + 0.05)
						low, high =
							min(low, q.at.y / t.tall, end.y / t.tall), max(high, end.y / t.tall)
					}
					append(&limbs, ..t.trunk[:]); append(&limbs, ..t.limbs[:])
					for h in 0 ..< 32 {
						K.alone[h] += t.alone[h] / 2
						K.among[h] +=
							t.alone[h] /
							2 *
							of_wood(&b.kinds[0], (f32(h) + 0.5) / 32 * t.tall, pines_)
					}
				}
				slice.sort(wide[:])
				ball, half := wide[len(wide) * 9 / 10], (high - low) / 2
				K.needles, K.through =
					four(c.needles, p.twig.size), four(c.through, p.twig.needle_wide)
				K.bark_low, K.bark_high = four(c.bark_low, high - 1), four(c.bark_high, reach)
				K.crown = {
					(low + high) / 2,
					half,
					ball,
					0.11 *
					gen.pine_twig_area(p) *
					f32(len(twigs) - first) /
					2 /
					(4.0 / 3 * math.PI * ball * ball * half * (p.tall[0] + p.tall[1]) / 2),
				}
				K.more = {
					0,
					clamp(low, 0, 0.5),
					f32(k % 2) * 1024,
					f32(1024 * kinds + k / 2 * 512),
				}
				for &v, i in K.phase do v = forest_phase(math.PI * f32(i) / 31)
				fmt.printfln(
					"forest: %s: %d twigs each, %.1f m wide",
					under[k],
					(len(twigs) - first) / 2,
					2 * ball,
				)
				continue
			}
			for j in 0 ..< count {
				t := gen.pine_grow(p, j % p.differing, context.temp_allocator)
				b.pines[next] = {t.tall, f32(len(twigs)), f32(len(limbs)), 0} // (no trunk: a strip as its branches)
				b.has[next] = {f32(len(t.twigs)), f32(len(t.trunk) + len(t.limbs)), f32(2 + k), 0}
				for l in t.limbs do b.has[next].w = max(b.has[next].w, linalg.length(l.b.xz))
				m := &f.most_under[1 if k < 2 else 0]
				m^ = {max(m[0], u32(len(t.twigs))), max(m[1], u32(len(t.trunk) + len(t.limbs)))}
				for q in t.twigs do append(&twigs, Twig{{q.at.x, q.at.y, q.at.z, q.shade}, {q.along.x, q.along.y, q.along.z, f32(q.kind + (2 + k) * gen.PINE_TWIG_KINDS)}, {q.face.x, q.face.y, q.face.z, min(q.alone, 0.999)}})
				append(&limbs, ..t.trunk[:]); append(&limbs, ..t.limbs[:])
				for h in 0 ..< 32 do K.alone[h] += t.alone[h] / f32(count)
				next += 1
			}
			K.among = K.alone
			leaves := p.leaf.long > 0
			K.needles, K.through =
				four(c.needles, p.twig.size),
				four(c.through, 0.28 * p.leaf.wide if leaves else p.twig.needle_wide)
			K.bark_low, K.bark_high = four(c.bark_low, 0), four(c.bark_high, 1)
			K.crown = {0.5, 0.5, 1, 0}
			K.more = {1 if leaves else 0, 0, f32(k % 2) * 1024, f32(1024 * kinds + k / 2 * 512)}
			if k < 2 do green += (c.needles + 0.4 * c.through) * 0.5 * ([3]f32{1.5, 0.81, 0.85} if k == 0 else 1) // (half the ferns are brown: forest_resolve)
		}
		f.under = len(sheets) == len(UNDER)
		if f.under do b.green = four(green * FOREST_GREEN.x, FOREST_GREEN.y)
	}
	sheet_high := u32(1024 * kinds + (1536 if f.under else 0))
	b.low = {FOREST_LOW_PX, FOREST_TALL_PX, 0, f32(sheet_high)}
	for s, i in strings.split(eng.env("NME_UNDER"), ",", context.temp_allocator) do if v, fine := strconv.parse_f32(s); fine && i < 2 do b.low[i] = v
	assert(f.most_twigs < 2048 && f.most_limbs + f.most_trunk < 2048, "a tree of too many pieces")
	four :: proc(v: [3]f32, w: f32) -> [4]f32 {return {v.x, v.y, v.z, w}}
	f.gale = 0 // (off: branches in the middle and fallen trunks moved too, and it added little; to be tuned later, the user, 2026-12-29)
	if v, fine := strconv.parse_f32(eng.env("NME_WIND")); fine do f.gale = max(v, 0)
	b.wind.xy = linalg.normalize([2]f32{1, 0.35})
	f.closed = 0 if eng.env("NME_FOREST_SEA") == "off" else 1
	f.wall = FOREST_WALL
	for s, i in strings.split(eng.env("NME_WALL"), ",", context.temp_allocator) do if v, fine := strconv.parse_f32(s); fine && i < 3 do f.wall[i] = v
	b.frame = {0, f32(kinds - 1), 0, f32(f.most_twigs)}
	if len(w.land.edits) > FOREST_CLEAR do fmt.printfln("forest: %d places to keep clear, only %d can be", len(w.land.edits), FOREST_CLEAR)

	store :: proc(
		g: ^eng.Gpu,
		size: int,
		more: vk.BufferUsageFlags = {},
	) -> eng.Buffer {return eng.buffer_create(g, size, {.STORAGE_BUFFER, .TRANSFER_DST} + more)}
	f.block = eng.buffer_create(g, size_of(Forest_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	f.twigs, f.limbs =
		store(g, len(twigs) * size_of(Twig)), store(g, len(limbs) * size_of(gen.Pine_Limb))
	eng.buffer_upload(g, &f.twigs, slice.to_bytes(twigs[:]))
	eng.buffer_upload(g, &f.limbs, slice.to_bytes(limbs[:]))
	f.near, f.middle =
		store(g, (FOREST_NEAR + FOREST_TALL + FOREST_LOW + FOREST_THIN) * 16),
		store(g, FOREST_MIDDLE * 16)
	f.args = store(g, 160, {.INDIRECT_BUFFER, .TRANSFER_SRC})
	image :: proc(
		g: ^eng.Gpu,
		i: ^eng.Image,
		x, y: u32,
		format: vk.Format,
		usage: vk.ImageUsageFlags,
		z: u32 = 0,
	) {
		i^ = eng.image_create(g, x, y, format, usage, z)
		eng.image_general(g, i)
	}
	image(g, &f.needles, 2048, sheet_high, .R8G8B8A8_UNORM, {.SAMPLED, .TRANSFER_DST})
	twig_pictures := make([dynamic]u32, context.temp_allocator) // one kind's under the other's
	for p in recipes[:kinds] do append(&twig_pictures, ..gen.pine_twig_picture(p))
	if f.under { 	// and what grows under them two side by side, half as fine
		first := len(twig_pictures)
		resize(&twig_pictures, first + 2048 * 1536)
		for p, k in sheets[:6] {
			sheet := gen.pine_twig_picture(p, shown = 256)
			for y in 0 ..< 512 do copy(twig_pictures[first + (k / 2 * 512 + y) * 2048 + k % 2 * 1024:], sheet[y * 1024:][:1024])
		}
	}
	for &K, k in b.kinds[:8 if f.under else kinds] {
		side := 512 if k < 2 else 256
		x0, y0 := int(K.more.z), int(K.more.w)
		for &h, j in K.holds {
			lo, hi := [2]int{side, side}, [2]int{0, 0}
			for y in 0 ..< side do for x in 0 ..< side do if twig_pictures[(y0 + y) * 2048 + x0 + j * side + x] >> 24 > 2 {
				lo, hi = linalg.min(lo, [2]int{x, y}), linalg.max(hi, [2]int{x + 1, y + 1})
			}
			s := f32(side)
			h = {f32(lo.x) / s, f32(hi.x) / s, f32(lo.y) / s, f32(hi.y) / s}
		}
	}
	land.image_upload(g, &f.needles, slice.reinterpret([]f32, twig_pictures[:]))
	image(
		g,
		&f.pictures,
		48 * FOREST_CELL.x,
		10 * FOREST_CELL.y,
		.R8G8B8A8_UNORM,
		{.SAMPLED, .STORAGE},
	)
	image(
		g,
		&f.ways,
		48 * FOREST_CELL.x,
		10 * FOREST_CELL.y,
		.R8G8B8A8_UNORM,
		{.SAMPLED, .STORAGE},
	)
	image(
		g,
		&f.shade,
		FOREST_SHADE,
		SHADE_LEVELS * FOREST_SHADE,
		.R16G16B16A16_UNORM,
		{.SAMPLED, .STORAGE},
	)
	image(
		g,
		&f.shade_drawn,
		FOREST_SHADE,
		FOREST_SHADE,
		.R16G16B16A16_UNORM,
		{.SAMPLED, .COLOR_ATTACHMENT},
	)
	image(g, &f.mean, 32, 16, .R16G16B16A16_SFLOAT, {.SAMPLED, .STORAGE}, u32(16 * kinds))
	image(
		g,
		&f.canopy,
		land.N,
		(land.RINGS - FOREST_FIRST) * land.N,
		.R32_UINT,
		{.SAMPLED, .STORAGE},
	)
	image(g, &f.places, FOREST_PLACES, FOREST_PLACES, .R32_UINT, {.SAMPLED, .STORAGE})
	image(
		g,
		&f.what,
		FOREST_CELL.x * FOREST_FINE,
		FOREST_CELL.y * FOREST_FINE,
		.R32G32_UINT,
		{.COLOR_ATTACHMENT, .STORAGE},
	)
	f.deep = eng.image_create(
		g,
		FOREST_CELL.x * FOREST_FINE,
		FOREST_CELL.y * FOREST_FINE,
		.D32_SFLOAT,
		{.DEPTH_STENCIL_ATTACHMENT},
	)

	if f.under do image(g, &f.low, FOREST_PLACES, FOREST_PLACES, .R32_UINT, {.SAMPLED, .STORAGE})

	S :: size_of(Push)
	s := w.bricks.sampler
	block, heights, ground :=
		eng.Uniform{&f.block}, eng.Sampled{&w.land.image, s}, eng.Uniform{&w.land.block}
	f.place = eng.compute_create(
		g,
		"forest_place",
		[]eng.Binding{block, heights, ground, &f.places},
		S,
	)
	f.make_ = eng.compute_create(
		g,
		"forest_make",
		[]eng.Binding{block, heights, ground, &f.canopy},
		S,
	)
	f.picture = eng.compute_create(
		g,
		"forest_picture",
		[]eng.Binding{block, &f.twigs, &f.what, &f.pictures, eng.Sampled{&f.needles, s}, &f.ways},
		S,
	)
	f.levels = eng.compute_create(
		g,
		"forest_levels",
		[]eng.Binding{block, &f.pictures, &f.ways},
		S,
	)
	f.sums = store(g, 256 * 16 * kinds * 32, {.TRANSFER_SRC})
	f.sums_back = eng.buffer_create(g, f.sums.size, {.TRANSFER_DST}, host = true, cached = true)
	f.made_of = mean_made_of(
		f,
		slice.to_bytes(twigs[:]),
		slice.to_bytes(limbs[:]),
		slice.to_bytes(twig_pictures[:]),
	)
	f.mean_pass = eng.compute_create(
		g,
		"forest_mean",
		[]eng.Binding{block, eng.Sampled{&f.pictures, s}, &f.mean, &f.sums},
		S,
	)
	f.shade_seen = eng.compute_create(
		g,
		"shade_seen",
		[]eng.Binding {
			block,
			heights,
			ground,
			eng.Sampled{&f.canopy, s},
			eng.Sampled{&f.places, s},
			&f.args,
			&f.middle,
		},
		S,
	)
	f.shade_crowns = eng.raster_create(
		g,
		"shade_crowns",
		[]eng.Binding{block, eng.Sampled{&f.pictures, s}, &f.middle, &f.limbs},
		S,
		.R16G16B16A16_UNORM,
		.UNDEFINED,
		.Over_Highest,
	)
	f.shade_trunks = eng.raster_create(
		g,
		"shade_trunks",
		[]eng.Binding{block, eng.Sampled{&f.pictures, s}, &f.middle, &f.limbs},
		S,
		.R16G16B16A16_UNORM,
		.UNDEFINED,
		.Highest,
	)
	f.shade_keep = eng.compute_create(
		g,
		"shade_keep",
		[]eng.Binding{eng.Sampled{&f.shade_drawn, s}, &f.shade},
		S,
	)
	if f.under {
		f.place_low = eng.compute_create(
			g,
			"forest_low",
			[]eng.Binding{block, heights, ground, &f.low},
			S,
		)
		f.shade_low = eng.compute_create(
			g,
			"shade_low",
			[]eng.Binding{block, heights, ground, eng.Sampled{&f.low, s}, &f.args, &f.middle},
			S,
		)
		f.shade_twigs = eng.raster_create(
			g,
			"shade_twigs",
			[]eng.Binding{block, eng.Sampled{&f.needles, s}, &f.middle, &f.twigs},
			S,
			.R16G16B16A16_UNORM,
			.UNDEFINED,
			.Highest,
		)
	}
	draw :: proc(
		w: ^World,
		name: string,
		binds: []eng.Binding,
	) -> eng.Compute {return eng.raster_create(w.g, name, binds, S, .R32G32_UINT, .D32_SFLOAT)}
	f.draw_twigs = draw(w, "forest_twigs", {block, eng.Sampled{&f.needles, s}, &f.near, &f.twigs})
	f.draw_limbs = draw(w, "forest_limbs", {block, eng.Sampled{&f.needles, s}, &f.near, &f.limbs})
	f.draw_trunks = draw(
		w,
		"forest_trunks",
		{block, eng.Sampled{&f.needles, s}, &f.near, &f.limbs},
	)
	f.draw_middle = draw(w, "forest_middle", {block, eng.Sampled{&f.pictures, s}, &f.middle})
	grass_open(w)
	// the ground raised by the layer, instead of the bare one
	eng.compute_destroy(g, &w.land.draw)
	w.land.draw = draw(
		w,
		"land_forest",
		{
			heights,
			eng.Texels{&w.land.tiles, .R32G32B32A32_SINT},
			ground,
			block,
			eng.Sampled{&f.canopy, s},
		},
	)
	w.land.over = FOREST_TOP
	f.on = true
	fmt.printfln(
		"forest: %.0f MB on the card, made in %.0f ms",
		f32(eng.card_memory.now - taken) / 1e6,
		time.duration_milliseconds(time.tick_since(from)),
	)
}

@(private)
forest_close :: proc(w: ^World) {
	f, g := &w.forest, w.g
	if !f.on do return
	grass_close(w)
	delete(f.stand)
	for c in ([]^eng.Compute{&f.place, &f.make_, &f.seen, &f.picture, &f.levels, &f.mean_pass, &f.shade_seen, &f.shade_crowns, &f.shade_trunks, &f.shade_keep, &f.place_low, &f.seen_low, &f.shade_low, &f.shade_twigs, &f.draw_twigs, &f.draw_limbs, &f.draw_trunks, &f.draw_middle}) do if c.pipeline != 0 do eng.compute_destroy(g, c)
	for b in ([]^eng.Buffer{&f.block, &f.twigs, &f.limbs, &f.near, &f.middle, &f.args, &f.sums, &f.sums_back}) do eng.buffer_destroy(g, b)
	for i in ([]^eng.Image{&f.needles, &f.pictures, &f.ways, &f.mean, &f.canopy, &f.places, &f.what, &f.deep, &f.shade, &f.shade_drawn}) do eng.image_destroy(g, i)
	if f.under do eng.image_destroy(g, &f.low)
	f^ = {}
}

// It asks the tiles of what hides (unseen.odin's), made anew with the room for shapes
@(private)
forest_seen_make :: proc(w: ^World) {
	f, g := &w.forest, w.g
	if !f.on do return
	if f.seen.pipeline != 0 do eng.compute_destroy(g, &f.seen)
	s := w.bricks.sampler
	f.seen = eng.compute_create(
		g,
		"forest_seen",
		[]eng.Binding {
			eng.Uniform{&f.block},
			eng.Sampled{&w.land.image, s},
			eng.Uniform{&w.land.block},
			eng.Sampled{&f.canopy, s},
			eng.Sampled{&f.places, s},
			&w.unseen.tiles,
			&f.args,
			&f.near,
			&f.middle,
		},
		size_of(Push),
	)
	grass_seen_make(w)
	if !f.under do return
	if f.seen_low.pipeline != 0 do eng.compute_destroy(g, &f.seen_low)
	f.seen_low = eng.compute_create(
		g,
		"forest_seen_low",
		[]eng.Binding {
			eng.Uniform{&f.block},
			eng.Sampled{&w.land.image, s},
			eng.Uniform{&w.land.block},
			eng.Sampled{&f.canopy, s},
			eng.Sampled{&f.low, s},
			&w.unseen.tiles,
			&f.args,
			&f.near,
		},
		size_of(Push),
	)
}

// scene_resolve_forest's own bindings, after the land's
@(private)
forest_binds :: proc(w: ^World, binds: []eng.Binding, faces: bool) -> []eng.Binding {
	f, s := &w.forest, w.bricks.sampler
	if !f.on do return binds
	out := append_to(
		binds,
		[]eng.Binding {
			eng.Uniform{&f.block},
			eng.Sampled{&f.needles, s},
			eng.Sampled{&f.pictures, s},
			eng.Sampled{&f.mean, s},
			eng.Sampled{&f.canopy, s},
			&f.near,
			&f.middle,
			&f.twigs,
			&f.limbs,
			eng.Sampled{&f.ways, s},
			eng.Sampled{&f.shade, s},
		},
	)
	return append_to(out, []eng.Binding{&w.faces}) if faces else out
}

// Light off a tuft and through it, needles standing every way, by the angle between sun and eye: each needle a round matte thread
@(private = "file")
forest_phase :: proc(angle: f32) -> (v: [4]f32) {
	N :: 24
	L, E := [3]f32{0, 0, 1}, [3]f32{math.sin(angle), 0, math.cos(angle)}
	for i in 0 ..< N do for j in 0 ..< 2 * N {
		z := (f32(i) + 0.5) / N * 2 - 1
		a := (f32(j) + 0.5) / (2 * N) * math.TAU
		way := [3]f32{math.sqrt(1 - z * z) * math.cos(a), math.sqrt(1 - z * z) * math.sin(a), z}
		l, e := L - way * linalg.dot(L, way), E - way * linalg.dot(E, way)
		sl, se := linalg.length(l), linalg.length(e)
		c := linalg.dot(l, e) / max(sl * se, 1e-5)
		lit :: proc(c: f32) -> f32 {a := math.acos(clamp(c, -1, 1)); return 0.25 * ((math.PI - a) * c + math.sin(a))}
		v.x += sl * se * lit(c); v.y += sl * se * lit(-c); v.z += se // (a needle seen end on covers less)
	}
	return {v.x / v.z, v.y / v.z, 0, 0}
}

FOREST_LAST :: 1980 // m: no tree stands out of the layer beyond (forest.slang's LAST)

// Before the shapes: its numbers, and what of the maps the eye has moved on to. The first frame takes the pictures too
@(private)
forest_frame :: proc(w: ^World, push: ^Push) {
	f, g := &w.forest, w.g
	if !f.on do return
	l := &w.land
	metre := push.forward.w * push.size_time.y / 2 // pixels a metre has at a metre
	near := metre / f.px.x
	far := clamp(metre / f.px.y, 350, 1200) // (the maps reach 2,500 m: twice the end of the change)
	f.b.steps = {near, near * 1.25, far, min(far * 1.4, 1250)}
	high := push.eye.y - ground_height(w, push.eye.xz)
	over := math.smoothstep(f32(14), f32(30), high) // the eye is over the trees: a cone down to the ground stays open, no wider than this
	inside := math.smoothstep(f32(0.1), f32(0.6), dense_about(f, push.eye.xz)) // from a meadow the layer lies low behind the first trees; it rises to the wall as the eye comes in among them
	f.b.sea = {
		f.closed,
		math.lerp(FOREST_SEA, f.wall[2], inside * (1 - over)),
		math.lerp(f.wall[0], 24, over),
		math.lerp(f.wall[1], 36, over),
	}
	f.b.low.z = 0.75 * metre * 0.55 / f.b.low.x
	f.b.frame.x = f32(w.up.frame % 64) if push.counts.z & 768 != 0 else 0
	first := f.edits
	f.edits = min(len(l.edits), FOREST_CLEAR)
	for e, i in l.edits[:f.edits] {
		c := &f.b.clear[i]
		switch e.kind {
		case .Pad:
			c^ = {e.at.x, e.at.y, 0.6 * e.r + 14, 0.6 * e.r + 68} // (a village has its meadow, and the wood thins out towards it)
		case .Crater:
			c^ = {e.at.x, e.at.y, e.r * 1.3, e.r * 2}
		case .Volcano:
			c^ = {e.at.x, e.at.y, e.r * 0.8, e.r}
		}
	}
	f.b.wind.z, f.b.wind.w = FOREST_WIND.x * f.gale, FOREST_WIND.y * f.gale
	f.b.blown = {push.size_time.z, f.b.blown.x if f.taken else push.size_time.z, 1 - over, f.below}
	f.b.frame.z = f32(f.edits)
	if f.meadow.on do grass_near(w, push)
	again := shade_moved(w, push, f.edits != first)
	eng.writes_begin(g)
	eng.buffer_write(g, &f.block, 0, slice.bytes_from_ptr(&f.b, size_of(f.b)))
	eng.writes_end(g)
	eng.stamp(g, "(forest)")

	some := false
	part :: proc(w: ^World, push: ^Push, ring: int, lo, hi: [2]int) { 	// ring -1: the places, -2: those of what grows under the trees
		if lo.x >= hi.x || lo.y >= hi.y do return
		q := push^
		n := [2]u32{u32(hi.x - lo.x), u32(hi.y - lo.y)}
		q.counts = {u32(i32(lo.x)), u32(i32(lo.y)), n.x if ring < 0 else u32(ring) | n.x << 8, n.y}
		eng.compute_run(
			w.g,
			&w.forest.place_low if ring == -2 else &w.forest.place if ring < 0 else &w.forest.make_,
			n.x,
			n.y,
			&q,
		)
	}
	follow :: proc(
		w: ^World,
		push: ^Push,
		ring: int,
		at: ^[2]int,
		to: [2]int,
		all: bool,
	) -> bool { 	// its middle goes to: the strips new to it
		H :: 512
		if !all && to == at^ do return false
		lo, hi, d, o := to - H, to + H, to - at^, at^
		at^ = to
		if all || abs(d.x) >= 2 * H || abs(d.y) >= 2 * H {
			part(w, push, ring, lo, hi)
			return true
		}
		if d.x != 0 do part(w, push, ring, {o.x + H if d.x > 0 else lo.x, lo.y}, {hi.x if d.x > 0 else o.x - H, hi.y})
		if d.y != 0 do part(w, push, ring, {lo.x, o.y + H if d.y > 0 else lo.y}, {hi.x, hi.y if d.y > 0 else o.y - H})
		return true
	}
	#assert(land.N == 1024 && FOREST_PLACES == 1024)
	for r in FOREST_FIRST ..< land.RINGS do some |= follow(w, push, r, &f.made[r], l.centre[r], !f.ready)
	step := FOREST_STEP * 16
	middle := [2]int{int(math.floor(push.eye.x / step)), int(math.floor(push.eye.z / step))} * 16
	some |= follow(w, push, -1, &f.places_at, middle, !f.ready)
	if f.under {
		step := FOREST_LOW_STEP * 16
		some |= follow(
			w,
			push,
			-2,
			&f.low_at,
			[2]int{int(math.floor(push.eye.x / step)), int(math.floor(push.eye.z / step))} * 16,
			!f.ready,
		)
	}
	if f.ready do for i in first ..< f.edits { 	// the ground changed: its trees go, near and far
		c := f.b.clear[i]
		around :: proc(c: [4]f32, side: f32, middle: [2]int) -> (lo, hi: [2]int) {
			lo = {int(math.floor((c.x - c.w) / side)) - 1, int(math.floor((c.y - c.w) / side)) - 1}
			hi = {int(math.ceil((c.x + c.w) / side)) + 2, int(math.ceil((c.y + c.w) / side)) + 2}
			return {max(lo.x, middle.x - 512), max(lo.y, middle.y - 512)}, {min(hi.x, middle.x + 512), min(hi.y, middle.y + 512)}
		}
		for r in FOREST_FIRST ..< land.RINGS {
			lo, hi := around(c, land.spacing(r), f.made[r])
			part(w, push, r, lo, hi)
		}
		lo, hi := around(c, FOREST_STEP, f.places_at)
		part(w, push, -1, lo, hi)
		if f.under {
			lo, hi = around(c, FOREST_LOW_STEP, f.low_at)
			part(w, push, -2, lo, hi)
		}
		some = true
	}
	f.ready = true
	if some do eng.memory_barrier(g.cmd, {.COMPUTE_SHADER}, {.SHADER_STORAGE_WRITE}, {.VERTEX_SHADER, .COMPUTE_SHADER}, {.SHADER_SAMPLED_READ})

	if !f.taken do forest_pictures(w)
	grass_frame(w)
	mean_frame(w, push)
	f.taken = true
	for l in 0 ..< SHADE_LEVELS do if again[l] do shade_draw(w, push, l)
}

// What the far forest's mean light is made from: the trees, their pictures and the programs that take and read them
@(private = "file")
mean_made_of :: proc(f: ^World_Forest, twigs, limbs, sheet: []byte) -> u128 {
	parts := make([dynamic]u128, context.temp_allocator)
	append(
		&parts,
		u128(#load_hash("forest.odin", "fnv64a")),
		eng.store_key(slice.bytes_from_ptr(&f.b, size_of(f.b))),
		u128(transmute(u32)f.gale),
	)
	append(&parts, eng.store_key(twigs), eng.store_key(limbs), eng.store_key(sheet))
	for name in ([]string{"forest_mean", "forest_picture", "forest_levels", "forest_twigs.vert", "forest_twigs.frag", "forest_limbs.vert", "forest_limbs.frag", "forest_trunks.vert", "forest_trunks.frag"}) {
		program := eng.shader_spirv(fmt.tprintf("%s.spv", name))
		append(&parts, eng.store_key(program))
	}
	return eng.store_key(slice.to_bytes(parts[:]))
}

// The mean light for the sun's height: from the store, or a ray more of it a frame, and into the store once it is whole
@(private = "file")
mean_frame :: proc(w: ^World, push: ^Push) {
	f, g := &w.forest, w.g
	if f.back_in > 0 {
		f.back_in -= 1
		if f.back_in == 0 do eng.store_write("forest", f.key, ([^]byte)(f.sums_back.mapped)[:f.sums_back.size])
	}
	q := push^
	q.sun.y = max(push.sun.y, 0.02)
	add := 0
	if !f.taken || abs(q.sun.y - f.sun) > 1e-3 {
		f.sun, f.rays, f.back_in = q.sun.y, 0, 0
		made := [2]u128{f.made_of, u128(transmute(u32)f.sun)}
		f.key = eng.store_key(slice.to_bytes(made[:]))
		if data, whole, ok := eng.store_read("forest", f.key); ok {
			if len(data) == f.sums.size {
				eng.writes_begin(g)
				if eng.buffer_write(g, &f.sums, 0, data) do f.rays = FOREST_RAYS
				eng.writes_end(g)
			}
			delete(whole)
		}
		if f.rays == 0 do add = 1 if f.taken else FOREST_RAYS_FIRST // (another sun: the old light stays for the first few frames)
	} else if f.rays < FOREST_RAYS {
		add = 1 if eng.env("NME_SHOT") == "" else FOREST_RAYS_FIRST // (a picture for a check: soon finished)
	} else do return
	add = min(add, FOREST_RAYS - f.rays)
	q.counts = {u32(f.rays), u32(add), 1 if f.rays + add >= FOREST_RAYS_FIRST else 0, 0}
	eng.compute_run(g, &f.mean_pass, 256, 16 * (1 + u32(f.b.frame.y)), &q)
	f.rays += add
	if add > 0 && f.rays == FOREST_RAYS { 	// whole: back to the CPU, without waiting for it
		eng.memory_barrier(
			g.cmd,
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
			{.COPY},
			{.TRANSFER_READ},
		)
		region := vk.BufferCopy {
			size = vk.DeviceSize(f.sums.size),
		}
		vk.CmdCopyBuffer(g.cmd, f.sums.buffer, f.sums_back.buffer, 1, &region)
		eng.memory_barrier(g.cmd, {.COPY}, {.TRANSFER_WRITE}, {.HOST}, {.HOST_READ})
		f.back_in = eng.FRAMES_IN_FLIGHT + 1
	}
}

// Which levels of the trees' shade the eye has left the middle of (or the sun, or the ground changed): one a frame, all when none is right any more
@(private = "file")
shade_moved :: proc(w: ^World, push: ^Push, all: bool) -> (again: [SHADE_LEVELS]bool) {
	f, L := &w.forest, push.sun.xyz
	f.b.shaded = {
		L.x / max(L.y, 0.01),
		L.z / max(L.y, 0.01),
		L.y,
		1 if L.y > 0.12 && eng.env("NME_FOREST_SHADE") != "off" else 0,
	} // (lower: too long to follow)
	if f.b.shaded.w == 0 do return
	if all || linalg.length(L - f.shade_sun) > 1e-4 do f.shade_made = {}
	f.shade_sun = L
	under := land.height_at(&w.land.l, push.eye.xz)
	q := push.eye.xz - f.b.shaded.xy * under
	for l in 0 ..< SHADE_LEVELS {
		texel := FOREST_SHADE_FINE * f32(int(1) << uint(l))
		wide := texel * FOREST_SHADE
		off := linalg.abs(q - f.b.shade[l].xy - wide / 2)
		if f.shade_made[l] && max(off.x, off.y) < wide / 16 do continue
		first := !f.shade_made[l]
		corner := q - wide / 2
		f.b.shade[l] = {
			math.round(corner.x / texel) * texel,
			math.round(corner.y / texel) * texel,
			texel,
			math.round(under / 16) * 16,
		}
		again[l], f.shade_made[l] = true, true
		if !first do break
	}
	return
}

@(private = "file")
shade_draw :: proc(w: ^World, push: ^Push, l: int) {
	f, g := &w.forest, w.g
	args := [16]u32{6, 0, 0, 0, 6 * f.most_trunk, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
	eng.buffer_update(g, &f.args, slice.to_bytes(args[:]))
	q := push^
	q.ground = {f32(l), 0, 0, 0}
	// the places whose trees may reach it: its own width, a shadow's length, and what slopes put aside
	half := (f.b.shade[l].z * FOREST_SHADE / 2 + 17 * linalg.length(f.b.shaded.xy)) * 1.6 + 10
	kept := [2]f32{f32(f.places_at.x), f32(f.places_at.y)} * FOREST_STEP
	lo, hi :=
		linalg.max(push.eye.xz - half, kept - 512 * FOREST_STEP),
		linalg.min(push.eye.xz + half, kept + 511 * FOREST_STEP)
	n := [2]u32 {
		u32(max((hi.x - lo.x) / FOREST_STEP, 0)) + 1,
		u32(max((hi.y - lo.y) / FOREST_STEP, 0)) + 1,
	}
	q.counts = {
		u32(i32(math.floor(lo.x / FOREST_STEP))),
		u32(i32(math.floor(lo.y / FOREST_STEP))),
		n.x,
		n.y,
	}
	eng.compute_run(g, &f.shade_seen, n.x, n.y, &q)
	eng.raster_draw(g, &f.shade_crowns, &f.shade_drawn, nil, {}, 0, 0, &q, args = &f.args)
	eng.raster_draw(
		g,
		&f.shade_trunks,
		&f.shade_drawn,
		nil,
		{},
		0,
		0,
		&q,
		args = &f.args,
		args_at = 16,
		onto = true,
	)
	if f.under && l < 3 { 	// what grows under them
		args = {
			6 * f.most_under[0][0],
			0,
			0,
			0,
			6 * f.most_under[1][0],
			0,
			0,
			0,
			0,
			0,
			0,
			0,
			0,
			0,
			0,
			0,
		}
		eng.buffer_update(g, &f.args, slice.to_bytes(args[:]))
		half := f.b.shade[l].z * FOREST_SHADE / 2 * 1.1 + 6
		lo, hi := places_in(push.eye.xz - half, push.eye.xz + half, f.low_at, FOREST_LOW_STEP)
		q.counts = {u32(i32(lo.x)), u32(i32(lo.y)), u32(hi.x - lo.x), u32(hi.y - lo.y)}
		eng.compute_run(g, &f.shade_low, q.counts.z, q.counts.w, &q)
		for first, i in ([2]u32{FOREST_NEAR, FOREST_NEAR + FOREST_TALL}) {
			if i == 1 && l > 0 do break
			q.counts.w = first
			eng.raster_draw(
				g,
				&f.shade_twigs,
				&f.shade_drawn,
				nil,
				{},
				0,
				0,
				&q,
				args = &f.args,
				args_at = 16 * i,
				onto = true,
			)
		}
	}
	eng.compute_run(g, &f.shade_keep, FOREST_SHADE, FOREST_SHADE, &q)
}

// How dense the forest is about a place, by its pattern and the places kept clear (forest_rule.slang's pattern, land_ask.slang's dense_at)
@(private = "file")
dense_about :: proc(f: ^World_Forest, at: [2]f32) -> f32 {
	mix2 :: proc(v: [2]u32) -> [2]u32 {
		v := v * 1664525 + 1013904223
		v.x += v.y * 1664525; v.y += v.x * 1664525
		v ~= {v.x >> 16, v.y >> 16}
		v.x += v.y * 1664525; v.y += v.x * 1664525
		return v ~ {v.x >> 16, v.y >> 16}
	}
	slow :: proc(x: [2]f32) -> f32 {
		c := [2]f32{math.floor(x.x), math.floor(x.y)}
		k, t := [2]u32{u32(i32(c.x)), u32(i32(c.y))}, x - c
		u := t * t * (3 - 2 * t)
		one :: proc(k: [2]u32) -> f32 {return f32(mix2(k).x >> 8) / 16777216}
		return(
			math.lerp(
				math.lerp(one(k), one(k + {1, 0}), u.x),
				math.lerp(one(k + {0, 1}), one(k + 1), u.x),
				u.y,
			) *
				2 -
			1 \
		)
	}
	d := math.smoothstep(f32(-0.9), f32(-0.5), slow(at / 700) + 0.35 * slow(at / 110 + 31.7))
	for i in 0 ..< f.edits {
		c := f.b.clear[i]
		d *= math.smoothstep(
			c.z,
			c.w,
			linalg.distance(at, c.xy) + 0.3 * (c.w - c.z) * slow(at / 21 + 5.3),
		)
	}
	return d
}

@(private)
looked_at :: proc(push: ^Push, reach, more: f32) -> (lo, hi: [2]f32, aside: f32) { 	// aside: how far to a side for each metre ahead (0: all round); a box round what the picture shows of the circle so far about the eye, by its four corners (looking down they lie further round than its sides)
	eye, forward := push.eye.xz, push.forward.xyz
	tall := 1 / push.forward.w
	wide := tall * push.size_time.x / push.size_time.y
	ahead, side: f32 = math.atan2(forward.z, forward.x), 0
	round := math.hypot(forward.x, forward.z) < 0.1
	for k in 0 ..< 4 {
		d :=
			forward +
			push.right.xyz * (wide if k % 2 == 0 else -wide) +
			push.up.xyz * (tall if k < 2 else -tall)
		if d.x * forward.x + d.z * forward.z <= 0.05 do round = true // (past straight down: all round)
		off := math.atan2(d.z, d.x) - ahead
		side = max(side, abs(math.atan2(math.sin(off), math.cos(off))))
	}
	if round do return eye - reach - more, eye + reach + more, 0
	side = min(side + math.to_radians(f32(2)), math.PI / 2)
	lo, hi = eye, eye
	for k in 0 ..= 4 {
		t := ahead + f32(k - 2) * side / 2
		q := eye + reach / math.cos(side / 4) * [2]f32{math.cos(t), math.sin(t)}
		lo, hi = linalg.min(lo, q), linalg.max(hi, q)
	}
	return lo - more, hi + more, math.tan(min(side, 1.55))
}

@(private = "file")
places_in :: proc(a, b: [2]f32, middle: [2]int, step: f32) -> (lo, hi: [2]int) { 	// the places of a map between two corners, of those it keeps
	lo = {
		max(int(math.floor(a.x / step)), middle.x - 512),
		max(int(math.floor(a.y / step)), middle.y - 512),
	}
	hi = {
		min(int(math.floor(b.x / step)) + 1, middle.x + 512),
		min(int(math.floor(b.y / step)) + 1, middle.y + 512),
	}
	return lo, {max(hi.x, lo.x), max(hi.y, lo.y)}
}

// Each pine from each side, once
@(private = "file")
forest_pictures :: proc(w: ^World) {
	f, g := &w.forest, w.g
	fine := [2]u32{FOREST_CELL.x * FOREST_FINE, FOREST_CELL.y * FOREST_FINE}
	p: Push
	for pine in 0 ..< 8 do for side in 0 ..< FOREST_SIDES do for up, i in UPS {
		K := &f.b.kinds[int(f.b.has[pine].z)]
		tall, reach := f.b.pines[pine].x, K.bark_high.w
		s, c := math.sin(up), math.cos(up)
		a := f32(side) / FOREST_SIDES * math.TAU
		v := [3]f32{math.cos(a) * c, s, math.sin(a) * c} // towards the eye
		right := [3]f32{math.sin(a), 0, -math.cos(a)} // (not from v: that is none from straight above)
		over := linalg.cross(v, right)
		p.size_time = {f32(fine.x), f32(fine.y), 0, 1}
		p.eye.xyz = {0, tall / 2, 0}
		p.forward.xyz, p.right.xyz, p.up.xyz = -v, right, over
		p.ground = {reach, (0.5 + K.bark_low.w) * tall * c + reach * s, reach * c + 0.5 * tall * s, 1}
		p.counts = {u32(pine), u32(side), u32(i), 0}
		eng.raster_draw(g, &f.draw_trunks, &f.what, &f.deep, {0xffffffff, 0, 0, 0}, 72 * f.most_trunk, 1, &p, more = []eng.Raster_More{{&f.draw_limbs, 1, 6 * f.most_limbs}, {&f.draw_twigs, 1, 6 * f.most_twigs}})
		eng.compute_run(g, &f.picture, FOREST_CELL.x, FOREST_CELL.y, &p)
	}
	for l in 1 ..< 5 {
		p.counts.x = u32(l)
		eng.compute_run(
			g,
			&f.levels,
			32 * FOREST_CELL.x >> u32(l),
			10 * FOREST_CELL.y >> u32(l),
			&p,
		)
	}
	eng.memory_barrier(
		g.cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.FRAGMENT_SHADER, .COMPUTE_SHADER},
		{.SHADER_SAMPLED_READ},
	)
}

// The trees in the picture, onto the shapes and the ground (whose depth raster_draw kept)
@(private)
forest_draw :: proc(w: ^World, push: ^Push, view: [2]u32) {
	f, g, u := &w.forest, w.g, &w.unseen
	if !f.on do return
	U := f.most_under
	args := [40]u32 {
		6 * f.most_twigs,
		0,
		0,
		0,
		6 * f.most_limbs,
		0,
		0,
		0,
		72 * f.most_trunk,
		0,
		0,
		0,
		12,
		0,
		0,
		0,
		6 * U[0][0],
		0,
		0,
		0,
		6 * U[0][1],
		0,
		0,
		0,
		6 * U[1][0],
		0,
		0,
		0,
		6 * U[1][1],
		0,
		0,
		0,
		6 * ((f.most_twigs + 1) / 2),
		0,
		0,
		0,
		72 * f.most_trunk,
		0,
		0,
		0,
	}
	eng.buffer_update(g, &f.args, slice.to_bytes(args[:]))
	eng.depth_to_read(g, &w.depth)
	size := [4]f32 {
		f32(view.x),
		f32(view.y),
		1 / f32(w.depth.extent.width),
		1 / f32(w.depth.extent.height),
	}
	eng.compute_run(g, &u.measure, (view.x + 31) / 32 * 8, (view.y + 31) / 32 * 8, &size)
	// the places that may be in the picture: a box round the part of the circle looked at
	lo, hi, aside := looked_at(push, min(2 * f.b.steps.w, FOREST_LAST) + 2 * FOREST_STEP, 20)
	kept := [2]f32{f32(f.places_at.x), f32(f.places_at.y)} * FOREST_STEP
	lo, hi = linalg.max(lo, kept - 512 * FOREST_STEP), linalg.min(hi, kept + 511 * FOREST_STEP)
	q := push^
	n := [2]u32 {
		u32(max((hi.x - lo.x) / FOREST_STEP, 0)) + 1,
		u32(max((hi.y - lo.y) / FOREST_STEP, 0)) + 1,
	}
	q.counts = {
		u32(i32(math.floor(lo.x / FOREST_STEP))),
		u32(i32(math.floor(lo.y / FOREST_STEP))),
		n.x,
		n.y,
	}
	q.ground.w, q.ground.x = 0, aside
	eng.compute_run(g, &f.seen, n.x, n.y, &q)
	if f.under { 	// what grows under them: as far as the largest of it is drawn, ahead
		reach := f.b.low.z / 0.75 / 0.55 * f.b.low.x * max(3.6 / f.b.low.y, 0.9 / f.b.low.x)
		a, b, _ := looked_at(push, reach, 3)
		first, last := places_in(a, b, f.low_at, FOREST_LOW_STEP)
		q.counts = {
			u32(i32(first.x)),
			u32(i32(first.y)),
			u32(last.x - first.x),
			u32(last.y - first.y),
		}
		eng.compute_run(g, &f.seen_low, q.counts.z, q.counts.w, &q)
	}
	Draw :: struct {
		pass:  ^eng.Compute,
		first: u32,
		args:  int,
	} 	// where in the list, which of the args
	draws := []Draw {
		{&f.draw_trunks, 0, 2},
		{&f.draw_twigs, FOREST_NEAR + FOREST_TALL, 6},
		{&f.draw_limbs, FOREST_NEAR + FOREST_TALL, 7},
		{&f.draw_twigs, FOREST_NEAR, 4},
		{&f.draw_limbs, FOREST_NEAR, 5},
		{&f.draw_twigs, 0, 0},
		{&f.draw_limbs, 0, 1},
		{&f.draw_trunks, FOREST_NEAR + FOREST_TALL + FOREST_LOW, 9},
		{&f.draw_twigs, FOREST_NEAR + FOREST_TALL + FOREST_LOW, 8},
		{&f.draw_middle, 0, 3},
	} // about from the nearest to the furthest
	for d, i in draws {
		q.counts.w = d.first
		if !f.under && d.args > 3 && d.args < 8 do continue
		eng.raster_draw(
			g,
			d.pass,
			&w.ids,
			&w.depth,
			{},
			0,
			0,
			&q,
			view,
			args = &f.args,
			args_at = d.args * 16,
			keep_depth = true,
			onto = true,
		)
		if i < len(draws) - 1 do eng.depth_to_read(g, &w.depth)
	}
	grass_draw(w, push, view)
}
