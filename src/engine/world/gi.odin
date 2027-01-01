// Global illumination (S2c; rebuilt 2026-12-19 three times, the user's calls): the light kept on
// the objects in surface cells (lib/gi_cells.slang: squares of each instance's faces in its own
// frame, in a hash table; gi_cells traces the cells seen lately a few rays a frame, the settled ones seldom (gi_wake), their hits
// reading the cells there: the bounce), read back per quarter-res texel by gi_gather (the 4 cells
// round it, blended, × scene_ao for the darkening finer than the cells); scene_shade_gi reads the
// gather. The cells stay put as the eye moves: nothing is reprojected, so moving adds no noise (the
// screen probes it replaced showed their plain noise in motion: shelved/gi_screen_probes_2026-12-19;
// the probe grid before them: shelved/gi_grid_2026-12-19).
package world

import eng ".."
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "scene"
import "shaders"

GI_BOUNCE :: 1.0 // physical (ZSE's default; Godot's is 0.5)
GI_AO_STRENGTH :: 1.0 // scene_ao's hidden fraction as it is
GI_CELLS :: 262144 // the cells' table (lib/gi_cells.slang's GC_CAP; 512 x 512 threads)
GI_CELL_RAYS :: 1 // a seen cell's rays a frame once grown (ZSE_WORLD_GI_CELL_RAYS; 2 cost 0.53 ms more and measured no better with the long mean)
GI_CELL_YOUNG_RAYS :: 8 // while it holds fewer than 8 rays (gi_cells' GC_YOUNG)
GI_CELL_KEPT :: 1024 // rays in a settled cell's mean at most (its short mean, 32 rays, restarts it on a change)
GI_FILTER :: 2 // gi_filter's radius, texels each way (ZSE_WORLD_GI_FILTER; 4 until 2026-12-22: 0.2 ms more, no nearer the traced reference, still or walking)

// lib/gi_common.slang's Gi
Gi_Block :: struct {
	gains:   [4]f32, // the bounce, the sky's light
	ao:      [4]f32, // scene_ao (the day's) or sky_open (the night's): radius, strength; ZSE_WORLD_GI_REFERENCE's rays; the night's gather (1)
	cells:   [4]f32, // rays a seen cell a frame, rays kept at most, this frame's number, rays while young
	filter:  [4]f32, // gi_filter's radius
	wake:    [4]f32, // the spheres, 1: every cell, 1: settled cells sleep (ZSE_WORLD_GI_SLEEP=off: none does)
	spheres: [GI_WAKES][4]f32,
}
#assert(size_of(Gi_Block) == (5 + GI_WAKES) * 16)
GI_WAKES :: 16 // where the light changed, a frame at most (more: the nearest two as one)
GI_SHARE :: 0.005 // what a moved object may hide of what a cell sees before it wakes (the lights' LIGHT_FAINT_SHARE)

Gi :: struct {
	block:                                                                                       Gi_Block,
	frame:                                                                                       int,
	low:                                                                                         [2]u32,
	ubo,
	gather,
	gather_raw:                                                                     eng.Buffer,
	cell_keys,
	cell_light,
	cell_point,
	cell_asked,
	cell_meta,
	cell_smooth,
	cell_fast,
	cell_list: eng.Buffer, // lib/gi_cells.slang
	due_pass,
	cells_pass,
	smooth_pass,
	mark_pass,
	gather_pass,
	filter_pass:                      eng.GpuProgram,
	was:                                                                                         [dynamic][2][3]f32, // each instance's bounds, as the cells know them (gi_wake)
	night:                                                                                       bool, // E3j: only the gather, the sky's light × sky_open (world.odin's gi_night)
}

gi_create :: proc(
	gi: ^Gi,
	extent: [2]u32,
	bounce: f32,
	sky: f32,
	ao_radius: f32,
	lamps: ^scene.Lamp_Maps,
	scene_binds: []eng.Binding,
	lights: eng.Binding,
	sun: []eng.Binding,
) {
	gi.block.gains = {bounce, sky, 0, 0}
	ref: f32 = 0 // E3g: ZSE_WORLD_GI_REFERENCE=<rays>: gi_gather traces the light itself (a check, slow)
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_GI_REFERENCE")); ok do ref = v
	ao_strength: f32 = GI_AO_STRENGTH
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_AO_STRENGTH")); ok do ao_strength = v // fitting
	gi.block.ao = {ao_radius, ao_strength, ref, 0}
	rays, young, kept := f32(GI_CELL_RAYS), f32(GI_CELL_YOUNG_RAYS), f32(GI_CELL_KEPT)
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_GI_CELL_RAYS")); ok do rays = v // (tests)
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_GI_CELL_KEPT")); ok do kept = v
	gi.block.cells = {rays, kept, 0, max(young, rays)}
	radius := f32(GI_FILTER)
	if v, ok := strconv.parse_f32(eng.env("ZSE_WORLD_GI_FILTER")); ok do radius = v
	if ref > 0 do radius = 0 // (the check unsmoothed)
	gi.block.filter = {radius, 0, 0, 0}
	gi.block.wake.z = 0 if eng.env("ZSE_WORLD_GI_SLEEP") == "off" else 1
	gi.low = {(extent.x + 3) / 4, (extent.y + 3) / 4}
	gi.ubo = eng.buffer_create(size_of(Gi_Block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	gi.gather = eng.buffer_create(
		int(gi.low.x * gi.low.y) * 16,
		{.STORAGE_BUFFER, .UNIFORM_TEXEL_BUFFER},
	)
	gi.gather_raw = eng.buffer_create(
		int(gi.low.x * gi.low.y) * 16,
		{.STORAGE_BUFFER, .UNIFORM_TEXEL_BUFFER},
	)
	gi.cell_keys = eng.buffer_create(GI_CELLS * 4, {.STORAGE_BUFFER, .TRANSFER_DST})
	gi.cell_light = eng.buffer_create(GI_CELLS * 16, {.STORAGE_BUFFER, .TRANSFER_DST})
	gi.cell_point = eng.buffer_create(GI_CELLS * 16, {.STORAGE_BUFFER})
	gi.cell_asked = eng.buffer_create(GI_CELLS * 4, {.STORAGE_BUFFER, .TRANSFER_DST})
	gi.cell_meta = eng.buffer_create(GI_CELLS * 16, {.STORAGE_BUFFER})
	gi.cell_smooth = eng.buffer_create(GI_CELLS * 16, {.STORAGE_BUFFER, .TRANSFER_DST})
	gi.cell_fast = eng.buffer_create(GI_CELLS * 16, {.STORAGE_BUFFER})
	gi.cell_list = eng.buffer_create(
		(4 + GI_CELLS) * 4,
		{.STORAGE_BUFFER, .INDIRECT_BUFFER, .TRANSFER_DST},
	)
	// lib/gi_common.slang's bindings: 0 ubo, 1 gather, 2-9 the scene's, 10 lights, 11-14 the sun
	// lists and the sky, 15-18 the cells, 19 the gather before smoothing, 20-22 the cells' meta, smoothed light and short mean
	binds := make([dynamic]eng.Binding, context.temp_allocator)
	append(&binds, eng.Uniform{&gi.ubo}, &gi.gather)
	append(&binds, ..scene_binds)
	append(&binds, lights)
	append(&binds, ..sun)
	append(
		&binds,
		&gi.cell_keys,
		&gi.cell_light,
		&gi.cell_point,
		&gi.cell_asked,
		&gi.gather_raw,
		&gi.cell_meta,
		&gi.cell_smooth,
		&gi.cell_fast,
		eng.Texels{&gi.gather_raw, .R32G32B32A32_UINT},
		eng.Texels{&lamps.texels, .R32G32_UINT},
		eng.Texels{&lamps.ids, .R32G32_UINT},
		eng.Texels{&lamps.planes, .R32G32B32A32_SFLOAT},
		&gi.cell_list,
	) // (24-26: gi_gather's, the lamps' shape maps; 27: gi_cells_due's list)
	// (23: gi_filter's reads of gather_raw, through the texture cache)
	gi.due_pass = shaders.compute_create("gi_cells_due", binds[:], size_of(Push))
	gi.cells_pass = shaders.compute_create("gi_cells", binds[:], size_of(Push))
	gi.smooth_pass = shaders.compute_create("gi_cells_smooth", binds[:], size_of(Push))
	gi.gather_pass = shaders.compute_create("gi_gather", binds[:], size_of(Push))
	gi.mark_pass = shaders.compute_create("gi_gather_mark", binds[:], size_of(Push))
	gi.filter_pass = shaders.compute_create("gi_filter", binds[:], size_of(Push))
	fmt.printfln(
		"GI: surface cells (%g m near the eye, %d in the table), %g rays a seen cell a frame (%g while young), %g kept; darkening out to %g m%s",
		0.25,
		GI_CELLS,
		rays,
		gi.block.cells.w,
		kept,
		ao_radius,
		fmt.tprintf("; ZSE_WORLD_GI_REFERENCE: %g rays a texel", ref) if ref > 0 else "",
	)
}

gi_destroy :: proc(gi: ^Gi) {
	for c in ([]^eng.GpuProgram{&gi.due_pass, &gi.cells_pass, &gi.smooth_pass, &gi.mark_pass, &gi.gather_pass, &gi.filter_pass}) do eng.program_destroy(c)
	delete(gi.was)
	for b in ([]^eng.Buffer{&gi.ubo, &gi.gather, &gi.gather_raw, &gi.cell_keys, &gi.cell_light, &gi.cell_point, &gi.cell_asked, &gi.cell_meta, &gi.cell_smooth, &gi.cell_fast, &gi.cell_list}) do eng.buffer_destroy(b)
}

// 2026-12-24: settled cells sleep (lib/gi_cells.slang's gc_due): what changes the light wakes those it
// reaches the same frame. The sky, the sun or the look (relight): every cell; a light come, gone, moved or
// changed (a fire's flicker aside): twice its reach; an object come, gone or moved: as far as it hides
// GI_SHARE of what a cell sees, and its shadow
gi_wake_at :: proc(gi: ^Gi, at: [3]f32, radius: f32) {
	b := &gi.block
	n := int(b.wake.x)
	for s in b.spheres[:n] do if linalg.length(at - s.xyz) + radius <= s.w do return
	if n < GI_WAKES {
		b.spheres[n] = {at.x, at.y, at.z, radius}
		b.wake.x += 1
		return
	}
	near, best := 0, max(f32)
	for s, i in b.spheres do if d := linalg.length(at - s.xyz) + s.w; d < best do near, best = i, d
	s := &b.spheres[near]
	to := at - s.xyz
	d := linalg.length(to)
	if d + s.w <= radius {
		s^ = {at.x, at.y, at.z, radius}
		return
	}
	r := (d + s.w + radius) / 2
	s.xyz += to * ((r - s.w) / max(d, 1e-6))
	s.w = r
}

// The objects moved, come or gone since the cells last knew them (flush)
gi_wake_objects :: proc(w: ^World) {
	gi := &w.gi
	one :: proc(w: ^World, lo, hi: [3]f32) {
		mid, half := (lo + hi) / 2, linalg.length(hi - lo) / 2
		gi_wake_at(&w.gi, mid, min(half / math.sqrt(f32(GI_SHARE)), 15))
		if key := w.s.to_key; key.y > 0.02 { 	// its shadow on the ground
			long := min(hi.y * math.sqrt(1 - key.y * key.y) / key.y, 20)
			away := -linalg.normalize([3]f32{key.x, 0, key.z} + {1e-6, 0, 0})
			gi_wake_at(&w.gi, {mid.x, 0, mid.z} + away * (long / 2), long / 2 + 2 * half)
		}
	}
	for inst, i in w.s.instances {
		if i >= len(gi.was) {
			append(&gi.was, [2][3]f32{inst.lo, inst.hi})
			one(w, inst.lo, inst.hi)
			continue
		}
		o := gi.was[i]
		if m := linalg.max(linalg.abs(inst.lo - o[0]), linalg.abs(inst.hi - o[1])); max(m.x, m.y, m.z) < 0.01 do continue
		one(w, o[0], o[1])
		one(w, inst.lo, inst.hi)
		gi.was[i] = {inst.lo, inst.hi}
	}
	for len(gi.was) > len(w.s.instances) {
		o := pop(&gi.was)
		one(w, o[0], o[1])
	}
}

// The lights as this frame has them (after lights_pack)
gi_wake_lights :: proc(w: ^World) {
	weight := fire_look_weight(w)
	for &l, i in w.lights {
		if l.moving do continue // (gone before the cells have it)
		now: [4]f32
		if l.packed {
			now.xyz, now.w = l.at, light_top(l)
			if l.fire do for k in 0 ..< w.fires.n do if w.fires.light[k] == Light_Id(i) { 	// (its mean, where it stands)
				now.xyz, now.w = w.fires.foot[k], now.w * w.fires.power[k][0] / max(l.power, 1e-9) * weight
			}
		}
		was := l.woke
		if linalg.length(now.xyz - was.xyz) < 0.05 && abs(now.w - was.w) <= 0.1 * max(now.w, was.w) do continue
		l.woke = now
		reach := 2 * light_radius(l) + 2
		if was.w > 0 do gi_wake_at(&w.gi, was.xyz, reach)
		if now.w > 0 do gi_wake_at(&w.gi, now.xyz, reach)
	}
}

// A frame: the cells' update (the cells seen and asked for lately), then the gather from them (or
// the gather's check, ZSE_WORLD_GI_REFERENCE, or the night's sky light). The first frame starts from nothing.
gi_frame :: proc(gi: ^Gi, push: ^Push) {
	b := &gi.block
	low := [2]u32{(u32(push.size_time.x) + 3) / 4, (u32(push.size_time.y) + 3) / 4} // (gi.low or less: E5's smaller view)
	if gi.frame == 0 {
		eng.buffer_fill(&gi.cell_keys, 0, int(gi.cell_keys.size), 0)
		eng.buffer_fill(&gi.cell_light, 0, int(gi.cell_light.size), 0)
		eng.buffer_fill(&gi.cell_asked, 0, int(gi.cell_asked.size), 0)
		eng.buffer_fill(&gi.cell_smooth, 0, int(gi.cell_smooth.size), 0)
	}
	gi.frame += 1
	b.cells.z = f32(gi.frame)
	eng.buffer_update(&gi.ubo, ([^]byte)(b)[:size_of(Gi_Block)])
	b.wake.xy = 0 // (told; until the GI runs again they add up)
	if !gi.night {
		eng.compute_run(&gi.mark_pass, low.x, low.y, push)
		eng.buffer_fill(&gi.cell_list, 0, 16, 0)
		eng.compute_run(&gi.due_pass, 512, GI_CELLS / 512, push)
		eng.compute_run_indirect(&gi.cells_pass, &gi.cell_list, 0, push)
		eng.compute_run_indirect(&gi.smooth_pass, &gi.cell_list, 0, push)
	}
	eng.compute_run(&gi.gather_pass, low.x, low.y, push)
	eng.compute_run(&gi.filter_pass, low.x, low.y, push)
}
