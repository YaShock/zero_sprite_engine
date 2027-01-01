package engine

// Built-in profiler. F3 toggles the overlay and F4 writes a report (JSON, see Report; read
// with `python3 src/tools/benchmark.py show <file>`); ZSE_PROFILE=1 starts
// with the overlay on and writes a report on exit, ZSE_PROFILE_SECONDS=N also quits after
// N seconds (for repeatable benchmarks), after a warm-up of 5 s that the report leaves out
// (ZSE_PROFILE_WARMUP=N changes it). ZSE_PROFILE_OVERLAY=off keeps the overlay hidden while
// profiling, and ZSE_PROFILE_REPORT=<path> says where the report goes.
//
// What it measures:
// - CPU time per zone: the engine's frame phases plus any profile_scope() in game code
// - GPU time per look, from timestamp queries around every material draw
// - frame time consistency: percentiles, hitches and a frame graph
// - process memory (RSS), CPU usage and allocations per frame

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"

PROFILE_HISTORY :: 240 // frames in the overlay graph and rolling statistics
PROFILE_SMOOTHING :: 0.05 // weight of the newest frame in rolling averages
PROFILE_REPORT_DIR :: "profiles"

// A zone is identified by its name and its parent zone, so the zones form a call tree.
@(private)
Zone :: struct {
	name:      string,
	parent:    int, // -1 for top-level zones
	depth:     int,
	frame_ns:  i64,
	calls:     int,
	avg_ms:    f64,
	max_ms:    f64, // slowly decaying peak
	avg_calls: f64,
	total_ms:  f64,
	frames:    int,
	name_w:    i32, // the name's width in the overlay, measured once
}

@(private)
LookStats :: struct {
	frame_ms:     f64,
	frame_draws:  int,
	frame_pixels: f64,
	avg_ms:       f64,
	avg_draws:    f64,
	avg_pixels:   f64,
	total_ms:     f64,
	total_draws:  int,
	total_pixels: f64,
}

// Wraps an allocator to count allocations and bytes requested per frame.
@(private)
Counting :: struct {
	backing:     mem.Allocator,
	allocations: int,
	bytes:       int,
}

@(private)
counting_allocator_proc :: proc(
	data: rawptr,
	mode: mem.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> (
	[]byte,
	mem.Allocator_Error,
) {
	c := (^Counting)(data)
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		c.allocations += 1
		c.bytes += size
	case .Resize, .Resize_Non_Zeroed:
		c.allocations += 1
		c.bytes += max(size - old_size, 0)
	}
	return c.backing.procedure(c.backing.data, mode, size, alignment, old_memory, old_size, loc)
}

@(private)
counting_allocator :: proc(c: ^Counting) -> mem.Allocator {
	return {counting_allocator_proc, c}
}

@(private)
LateCompile :: struct {
	label: string, // owned
	ms:    f64,
}

@(private)
Profiler :: struct {
	active:          bool, // collecting zones, GPU timings and memory
	overlay:         bool,
	report_on_exit:  bool,
	quit_after:      f64,
	warmup:          f64, // seconds of benchmark warm-up still to run (from session_start)
	warmed_up:       f64, // seconds of warm-up that ran, for the report
	title:           string,
	session_start:   time.Tick,
	frame_start:     time.Tick,
	zones:           [dynamic]Zone,
	stack:           [32]struct {
		zone:  int,
		start: time.Tick,
	},
	depth:           int,
	// Frame times
	history:         [PROFILE_HISTORY]f32, // ms, ring
	gpu_history:     [PROFILE_HISTORY]f32,
	history_index:   int,
	frames:          [dynamic]f32, // whole profiled session, for percentiles
	presents:        [dynamic]f32, // time each of those frames spent in present
	avg_frame_ms:    f64,
	// GPU
	looks:           [dynamic]LookStats, // indexed like shader_cache.entries
	passes:          [dynamic]LookStats, // GPU passes of code beside the engine (gpu_pass), indexed like pass_names
	pass_names:      [dynamic]string,
	avg_gpu_ms:      f64,
	total_gpu_ms:    f64,
	gpu_frames:      int,
	frame_draws:     int,
	avg_draws:       f64,
	avg_overdraw:    f64,
	// Memory and CPU
	heap, temp:      Counting,
	avg_allocations: f64,
	avg_alloc_bytes: f64,
	avg_temp_bytes:  f64,
	total_allocs:    int,
	rss, rss_start:  int,
	rss_peak:        int,
	gpu_memory:      int, // gpu_memory_taken at the last sample: by the report, programs have freed theirs
	cpu_percent:     f64,
	cpu_sum:         f64,
	cpu_samples:     int,
	last_sample:     time.Tick,
	last_cpu_ticks:  int,
	max_entities:    int,
	// Shader work, counted whether or not profiling is active
	startup_ms:      f64, // from init_context to the end of the first frame
	first_frame:     bool, // still starting up: until the first frame has been drawn
	frames_begun:    int,
	materials:       int,
	compiles:        int,
	compile_ms:      f64,
	compile_max_ms:  f64,
	late_compiles:   [dynamic]LateCompile, // shaders first compiled after startup
	// Hitches spent almost entirely inside the buffer swap: the compositor or vsync held the
	// frame back (e.g. while the window isn't visible), not the game's own work.
	present_stalls:  int,
	game_rows:       [dynamic]GameRow, // profile_report_row
}

@(private)
profiler: Profiler

@(private)
init_profiler :: proc(title: string) {
	profiler.title = strings.clone(title)
	profiler.session_start = time.tick_now()
	profiler.frame_start = profiler.session_start
	profiler.first_frame = true
	if os.get_env("ZSE_PROFILE", context.temp_allocator) != "" {
		set_profiling(true)
		profiler.report_on_exit = true
	}
	if s := os.get_env("ZSE_PROFILE_SECONDS", context.temp_allocator); s != "" {
		profiler.quit_after = strconv.parse_f64(s) or_else 0
		profiler.warmup = 5
		if w := os.get_env("ZSE_PROFILE_WARMUP", context.temp_allocator); w != "" {
			profiler.warmup = strconv.parse_f64(w) or_else 0
		}
		profiler.report_on_exit = true
		set_profiling(true)
	}
	// Measuring without drawing the overlay, which costs a few tenths of a millisecond a frame
	if os.get_env("ZSE_PROFILE_OVERLAY", context.temp_allocator) == "off" {
		profiler.overlay = false
	}
}

// Whether the profiler is on (ZSE_PROFILE, ZSE_PROFILE_SECONDS, F3)
profiling :: proc() -> bool {
	return profiler.active
}

@(private)
set_profiling :: proc(on: bool) {
	profiler.overlay = on
	if on && !profiler.active {
		profiler.active = true
		profiler.session_start = time.tick_now()
		profiler.rss_start = read_rss()
	}
}

// Times the rest of the enclosing scope as a named zone (no-op while the profiler is off).
@(deferred_none = profile_end)
profile_scope :: proc(name: string) {
	profile_begin(name)
}

profile_begin :: proc(name: string) {
	if !profiler.active || profiler.depth >= len(profiler.stack) {
		return
	}
	parent := profiler.stack[profiler.depth - 1].zone if profiler.depth > 0 else -1
	index := -1
	for z, i in profiler.zones {
		if z.parent == parent && z.name == name {
			index = i
			break
		}
	}
	if index < 0 {
		append(
			&profiler.zones,
			Zone{name = strings.clone(name), parent = parent, depth = profiler.depth},
		)
		index = len(profiler.zones) - 1
	}
	profiler.stack[profiler.depth] = {index, time.tick_now()}
	profiler.depth += 1
}

profile_end :: proc() {
	if !profiler.active || profiler.depth == 0 {
		return
	}
	profiler.depth -= 1
	top := profiler.stack[profiler.depth]
	z := &profiler.zones[top.zone]
	z.frame_ns += i64(time.tick_diff(top.start, time.tick_now()))
	z.calls += 1
}

// Called once per frame before anything else: closes the previous frame's statistics.
@(private)
profiler_begin_frame :: proc() {
	now := time.tick_now()
	frame_ms := f32(time.duration_milliseconds(time.tick_diff(profiler.frame_start, now)))
	profiler.frame_start = now
	profiler.depth = 0
	profiler.frames_begun += 1
	if profiler.frames_begun <= 2 {
		// Everything up to the end of the first frame is startup, not gameplay: level setup,
		// shader compiles, and the driver's own work when each shader is first drawn. Zones
		// timed during it are discarded.
		profiler.first_frame = profiler.frames_begun < 2
		profiler.startup_ms += f64(frame_ms)
		profiler.session_start = now
		for &z in profiler.zones {
			z.frame_ns, z.calls = 0, 0
		}
		gpu_begin_frame(profiler.active)
		return
	}

	if profiler.warmup > 0 &&
	   time.duration_seconds(time.tick_diff(profiler.session_start, now)) >= profiler.warmup {
		discard_warmup(now)
	}
	if key_pressed(.F3) {
		set_profiling(!profiler.overlay)
	}
	if key_pressed(.F4) && profiler.active {
		write_report()
	}

	profiler.history_index = (profiler.history_index + 1) % PROFILE_HISTORY
	profiler.history[profiler.history_index] = frame_ms
	// Seed the average with the first real frame rather than letting it climb from zero.
	previous_avg := profiler.avg_frame_ms if profiler.avg_frame_ms > 0 else f64(frame_ms)
	profiler.avg_frame_ms = math.lerp(previous_avg, f64(frame_ms), PROFILE_SMOOTHING)

	if profiler.active {
		present: f32
		for z in profiler.zones {
			if z.parent == -1 && z.name == "present" {
				present = f32(f64(z.frame_ns) / 1e6)
			}
		}
		append(&profiler.frames, frame_ms)
		append(&profiler.presents, present)
		if is_present_stall(frame_ms, present, f32(previous_avg)) {
			profiler.present_stalls += 1
		}
		for &z in profiler.zones {
			ms := f64(z.frame_ns) / 1e6
			z.avg_ms = math.lerp(z.avg_ms, ms, PROFILE_SMOOTHING)
			z.max_ms = max(z.max_ms * 0.995, ms)
			z.avg_calls = math.lerp(z.avg_calls, f64(z.calls), PROFILE_SMOOTHING)
			z.total_ms += ms
			z.frames += 1
			z.frame_ns, z.calls = 0, 0
		}
		h, t := &profiler.heap, &profiler.temp
		profiler.avg_allocations = math.lerp(
			profiler.avg_allocations,
			f64(h.allocations),
			PROFILE_SMOOTHING,
		)
		profiler.avg_alloc_bytes = math.lerp(
			profiler.avg_alloc_bytes,
			f64(h.bytes),
			PROFILE_SMOOTHING,
		)
		profiler.avg_temp_bytes = math.lerp(
			profiler.avg_temp_bytes,
			f64(t.bytes),
			PROFILE_SMOOTHING,
		)
		profiler.total_allocs += h.allocations
		profiler.avg_draws = math.lerp(
			profiler.avg_draws,
			f64(profiler.frame_draws),
			PROFILE_SMOOTHING,
		)
		profiler.max_entities = max(profiler.max_entities, len(scene.entities))
		read_gpu_results()
		sample_process()
	}
	profiler.heap.allocations, profiler.heap.bytes = 0, 0
	profiler.temp.allocations, profiler.temp.bytes = 0, 0
	profiler.frame_draws = 0
	gpu_begin_frame(profiler.active)
}

// The benchmark's warm-up is over: what was recorded so far (window and mode switches, the
// first draws of each shader, caches filling) is left out of the report. Rolling averages
// carry on.
@(private)
discard_warmup :: proc(now: time.Tick) {
	profiler.warmed_up = profiler.warmup
	profiler.warmup = 0
	profiler.session_start = now
	clear(&profiler.frames)
	clear(&profiler.presents)
	for &z in profiler.zones {
		z.total_ms, z.frames, z.max_ms = 0, 0, 0
	}
	for &l in profiler.looks {
		l.total_ms, l.total_draws, l.total_pixels = 0, 0, 0
	}
	for &l in profiler.passes {
		l.total_ms, l.total_draws, l.total_pixels = 0, 0, 0
	}
	profiler.total_gpu_ms, profiler.gpu_frames = 0, 0
	profiler.total_allocs = 0
	profiler.cpu_sum, profiler.cpu_samples = 0, 0
	profiler.rss_peak = profiler.rss
	profiler.max_entities = 0
	profiler.present_stalls = 0
}

@(private)
profiler_should_quit :: proc() -> bool {
	return(
		profiler.quit_after > 0 &&
		profiler.warmup <= 0 &&
		time.duration_seconds(time.tick_diff(profiler.session_start, time.tick_now())) >=
			profiler.quit_after \
	)
}

@(private)
read_gpu_results :: proc() {
	stamps, durations, ok := gpu_read_finished()
	if !ok {
		return
	}
	for len(profiler.looks) < len(shader_cache.entries) {
		append(&profiler.looks, LookStats{})
	}
	total, pixels: f64
	for s, i in stamps {
		ms := f64(durations[i]) / 1e6
		total += ms
		if s.shader >= 0 && s.shader < len(profiler.looks) {
			l := &profiler.looks[s.shader]
			l.frame_ms += ms
			l.frame_draws += 1
			l.frame_pixels += f64(s.pixels)
			pixels += f64(s.pixels)
		} else if pass := -2 - s.shader; pass >= 0 && pass < len(profiler.passes) {
			l := &profiler.passes[pass]
			l.frame_ms += ms
			l.frame_draws += 1
		}
	}
	for &l in profiler.passes {
		l.avg_ms = math.lerp(l.avg_ms, l.frame_ms, PROFILE_SMOOTHING)
		l.avg_draws = math.lerp(l.avg_draws, f64(l.frame_draws), PROFILE_SMOOTHING)
		l.total_ms += l.frame_ms
		l.total_draws += l.frame_draws
		l.frame_ms, l.frame_draws = 0, 0
	}
	for &l in profiler.looks {
		l.avg_ms = math.lerp(l.avg_ms, l.frame_ms, PROFILE_SMOOTHING)
		l.avg_draws = math.lerp(l.avg_draws, f64(l.frame_draws), PROFILE_SMOOTHING)
		l.avg_pixels = math.lerp(l.avg_pixels, l.frame_pixels, PROFILE_SMOOTHING)
		l.total_ms += l.frame_ms
		l.total_draws += l.frame_draws
		l.total_pixels += l.frame_pixels
		l.frame_ms, l.frame_draws, l.frame_pixels = 0, 0, 0
	}
	render_w, render_h := gfx_render_size()
	screen := f64(render_w * render_h)
	profiler.avg_overdraw = math.lerp(
		profiler.avg_overdraw,
		pixels / max(screen, 1),
		PROFILE_SMOOTHING,
	)
	profiler.avg_gpu_ms = math.lerp(profiler.avg_gpu_ms, total, PROFILE_SMOOTHING)
	profiler.gpu_history[profiler.history_index] = f32(total)
	profiler.total_gpu_ms += total
	profiler.gpu_frames += 1
}

@(private)
sample_process :: proc() {
	now := time.tick_now()
	elapsed := time.duration_seconds(time.tick_diff(profiler.last_sample, now))
	if elapsed < 0.5 {
		return
	}
	ticks := read_cpu_ticks()
	if profiler.last_cpu_ticks > 0 {
		ticks_per_second := f64(cpu_ticks_per_second())
		profiler.cpu_percent =
			f64(ticks - profiler.last_cpu_ticks) / ticks_per_second / elapsed * 100
		profiler.cpu_sum += profiler.cpu_percent
		profiler.cpu_samples += 1
	}
	profiler.last_cpu_ticks = ticks
	profiler.last_sample = now
	profiler.rss = read_rss()
	profiler.rss_peak = max(profiler.rss_peak, profiler.rss)
	profiler.gpu_memory, _ = gpu_memory_taken()
}

// The render phase's batch flush, where some drivers wait for the display (see run).
FLUSH_ZONE :: "flush (may wait for display)"
// The images drawn before the scene (cached looks, out-of-focus layers): when there are
// any, they are the frame's first GPU work, and the wait moves there.
OFFSCREEN_ZONE :: "offscreen (may wait for display)"
// The overlay's own drawing, a top-level zone after `render` (only while it is shown)
OVERLAY_ZONE :: "profiler overlay"

// Rolling average of the zone `name` under the top-level zone `parent` ("" = top level).
@(private)
zone_avg :: proc(name: string, parent := "") -> f64 {
	parent_index := -1
	if parent != "" {
		parent_index = -2
		for z, i in profiler.zones {
			if z.parent == -1 && z.name == parent {
				parent_index = i
			}
		}
	}
	for z in profiler.zones {
		if z.parent == parent_index && z.name == name {
			return z.avg_ms
		}
	}
	return 0
}

// Zones that ran during the session, in call-tree order (depth first, siblings by first use).
@(private)
zone_tree :: proc() -> []int {
	order := make([dynamic]int, context.temp_allocator)
	visit :: proc(parent: int, order: ^[dynamic]int) {
		for z, i in profiler.zones {
			if z.parent == parent && z.total_ms > 0 {
				append(order, i)
				visit(i, order)
			}
		}
	}
	visit(-1, &order)
	return order[:]
}

// What limits the frame rate, judged from rolling averages.
@(private)
verdict :: proc() -> (text: string, color: Color) {
	cpu :=
		zone_avg("update") +
		zone_avg("render") -
		zone_avg(FLUSH_ZONE, "render") -
		zone_avg(OFFSCREEN_ZONE, "render") +
		zone_avg("cleanup")
	gpu := profiler.avg_gpu_ms
	frame := max(profiler.avg_frame_ms, 0.001)
	switch {
	case gpu > cpu && gpu > 0.75 * frame:
		return fmt.tprintf(
			"GPU-bound: %.1f ms shading per %.1f ms frame",
			gpu,
			frame,
		), {255, 120, 90, 255}
	case cpu > 0.75 * frame:
		return fmt.tprintf(
			"CPU-bound: %.1f ms work per %.1f ms frame",
			cpu,
			frame,
		), {255, 120, 90, 255}
	case engine.frame_budget == 0 && !engine.vsync_on && zone_avg("present") > 0.5 * frame:
		// Nothing caps the frame rate, yet most of the frame goes into the buffer swap.
		return fmt.tprintf(
			"Present-bound: %.1f ms of a %.1f ms frame in the buffer swap (driver/compositor)",
			zone_avg("present"),
			frame,
		), {255, 120, 90, 255}
	}
	return fmt.tprintf(
		"Headroom: CPU %.0f%%, GPU %.0f%% of frame (vsync/FPS cap)",
		cpu / frame * 100,
		gpu / frame * 100,
	), {140, 230, 140, 255}
}

// Percentile of a sorted slice.
@(private)
percentile :: proc(sorted: []f32, p: f64) -> f32 {
	if len(sorted) == 0 {
		return 0
	}
	return sorted[min(int(p * f64(len(sorted) - 1) + 0.5), len(sorted) - 1)]
}

// A hitch that went almost entirely into waiting in present: the compositor or vsync held the
// frame back, not the game's own work.
@(private)
is_present_stall :: proc(frame, present, typical: f32) -> bool {
	return frame > 2 * typical && present > 0.8 * frame
}

// Frames slower than twice the median count as hitches.
@(private)
frame_stats :: proc(frames: []f32) -> (p50, p90, p99, p999, worst: f32, hitches: int) {
	sorted := slice.clone(frames, context.temp_allocator)
	slice.sort(sorted)
	p50, p90, p99, p999 =
		percentile(sorted, 0.5),
		percentile(sorted, 0.9),
		percentile(sorted, 0.99),
		percentile(sorted, 0.999)
	worst = sorted[len(sorted) - 1] if len(sorted) > 0 else 0
	for f in frames {
		if f > 2 * p50 {
			hitches += 1
		}
	}
	return
}

@(private)
LookRow :: struct {
	name:                  string,
	ms, draws, megapixels: f64,
}

// GPU cost per look, most expensive first. `session` uses whole-session averages instead of
// rolling ones; `short` groups by the function that built the look, ignoring the call site.
@(private)
look_rows :: proc(session, short: bool) -> []LookRow {
	rows := make([dynamic]LookRow, context.temp_allocator)
	frames := f64(max(profiler.gpu_frames, 1))
	for l, i in all_gpu_rows() {
		row := LookRow{look_label(i), l.avg_ms, l.avg_draws, l.avg_pixels / 1e6}
		if session {
			row = {
				row.name,
				l.total_ms / frames,
				f64(l.total_draws) / frames,
				l.total_pixels / frames / 1e6,
			}
		}
		if row.draws < 0.01 {
			continue
		}
		if cut := strings.index(row.name, " ("); short && cut >= 0 {
			row.name = row.name[:cut]
		}
		merged := false
		for &r in rows {
			if r.name == row.name {
				r.ms, r.draws, r.megapixels =
					r.ms + row.ms, r.draws + row.draws, r.megapixels + row.megapixels
				merged = true
				break
			}
		}
		if !merged {
			append(&rows, row)
		}
	}
	slice.sort_by(rows[:], proc(a, b: LookRow) -> bool {return a.ms > b.ms})
	return rows[:]
}

// The looks' rows and then the passes' (look_label tells them apart by index)
@(private)
all_gpu_rows :: proc() -> []LookStats {
	rows := make(
		[dynamic]LookStats,
		0,
		len(profiler.looks) + len(profiler.passes),
		context.temp_allocator,
	)
	append(&rows, ..profiler.looks[:])
	append(&rows, ..profiler.passes[:])
	return rows[:]
}

@(private)
look_label :: proc(index: int) -> string {
	if pass := index - len(profiler.looks); pass >= 0 {
		return fmt.tprintf("%s (gpu pass)", profiler.pass_names[pass])
	}
	label := shader_cache.entries[index].label
	return label if label != "" else fmt.tprintf("shader %d", index)
}

@(private)
megabytes :: proc(bytes: int) -> f64 {
	return f64(bytes) / (1024 * 1024)
}

// ---------------------------------------------------------------------------------------
// Overlay

@(private)
draw_profiler_overlay :: proc() {
	if !profiler.overlay {
		return
	}
	FONT :: 20
	LINE :: 22
	INDENT :: 24 // per level of the zone tree
	x: i32 = 12
	y: i32 = 12
	text :: proc(s: string, x, y: i32, color := Color{230, 235, 245, 255}) {
		gfx_draw_text_simple(s, x, y, FONT, color)
	}
	text_width :: proc(s: string) -> i32 {
		return i32(gfx_measure_text(s, FONT, FONT / 10).x)
	}
	dim := Color{150, 160, 180, 255}
	header := Color{255, 210, 100, 255}

	zones := zone_tree()
	looks := look_rows(false, true)
	looks = looks[:min(len(looks), 8)]
	// The number columns start past the longest name: zones under the "frame" root are
	// indented by their depth, looks by nothing (cut to 26 characters)
	@(static) look_names_w: i32
	if look_names_w == 0 {
		look_names_w = text_width("mmmmmmmmmmmmmmmmmmmmmmmmmm")
	}
	column := look_names_w
	for index in zones {
		z := &profiler.zones[index]
		if z.name_w == 0 {
			z.name_w = text_width(z.name)
		}
		column = max(column, i32(z.depth + 1) * INDENT + z.name_w)
	}
	column += 16
	// Three number columns, each right-aligned (the font is proportional). Widths are added
	// up from each character's, measured once, which costs far less than measuring every
	// number of every row each frame.
	NUMBER_W :: 76
	numbers :: proc(x, y: i32, a, b, c: string, color := Color{230, 235, 245, 255}) {
		@(static) char_w: [128]i32
		@(static) spacing: i32
		if spacing == 0 {
			spacing = i32(FONT / 10)
			for i in 32 ..< 127 {
				char_w[i] = text_width(fmt.tprintf("%c", rune(i)))
			}
		}
		for s, i in ([3]string{a, b, c}) {
			w := -spacing
			for ch in transmute([]u8)s {
				w += char_w[ch & 127] + spacing
			}
			text(s, x + i32(i + 1) * NUMBER_W - w, y, color)
		}
	}
	width := max(PROFILE_HISTORY * 2 + 120, column + 3 * NUMBER_W)
	graph_h: i32 = 60
	extra_lines :=
		(1 if len(profiler.late_compiles) > 0 else 0) + (1 if profiler.present_stalls > 0 else 0)
	height := i32(LINE * (12 + len(zones) + len(looks) + extra_lines)) + graph_h + 24
	gfx_draw_rect(x - 6, y - 6, width + 12, height, {8, 10, 16, 215})

	text("PROFILER   F3 hide   F4 report", x, y, header)
	y += LINE
	text(gpu_renderer(), x, y, dim)
	y += LINE
	_, _, p99, _, worst, hitches := frame_stats(profiler.history[:])
	text(
		fmt.tprintf(
			"FPS %.0f   %.2f ms   p99 %.2f   max %.2f   hitches %d",
			1000 / max(profiler.avg_frame_ms, 0.001),
			profiler.avg_frame_ms,
			p99,
			worst,
			hitches,
		),
		x,
		y,
	)
	if profiler.present_stalls > 0 {
		y += LINE
		text(
			fmt.tprintf(
				"%d stalls waiting on the compositor in present (not game work)",
				profiler.present_stalls,
			),
			x,
			y,
			dim,
		)
	}
	y += LINE + 2

	// Frame graph: frame times as bars, GPU time as dots; lines at 60 and 30 FPS.
	scale := f32(graph_h) / 40 // 40 ms full height
	gfx_draw_rect(x, y, PROFILE_HISTORY * 2, graph_h, {20, 24, 34, 255})
	for i in 0 ..< PROFILE_HISTORY {
		k := (profiler.history_index + 1 + i) % PROFILE_HISTORY
		ms := profiler.history[k]
		h := i32(min(ms * scale, f32(graph_h)))
		color :=
			Color{90, 200, 120, 255} if ms < 17.5 else Color{240, 200, 80, 255} if ms < 34 else Color{240, 90, 80, 255}
		gfx_draw_rect(x + i32(i) * 2, y + graph_h - h, 2, h, color)
		if g := i32(min(profiler.gpu_history[k] * scale, f32(graph_h))); g > 0 {
			gfx_draw_rect(x + i32(i) * 2, y + graph_h - g, 2, 2, {120, 170, 255, 255})
		}
	}
	for ms in ([2]f32{16.67, 33.33}) {
		ly := y + graph_h - i32(ms * scale)
		gfx_draw_line(x, ly, x + PROFILE_HISTORY * 2, ly, {255, 255, 255, 70})
	}
	text("60 fps", x + PROFILE_HISTORY * 2 + 6, y + graph_h - i32(16.67 * scale) - 8, dim)
	text("30 fps", x + PROFILE_HISTORY * 2 + 6, y + graph_h - i32(33.33 * scale) - 8, dim)
	y += graph_h + 4
	text("bars: frame time   dots: GPU time", x, y, dim)
	y += LINE + 2

	v, vc := verdict()
	text(v, x, y, vc)
	y += LINE + 4

	text("CPU ZONE", x, y, header)
	numbers(x + column, y, "avg", "max", "calls", header)
	y += LINE
	// The call tree, drawn as `benchmark.py` prints it (├──, └──, │), with 1-pixel rectangles
	// for the connectors, which the default font has no glyphs for (rectangles, not lines, so
	// that raylib's 2D batch doesn't switch to drawing lines and back at every row)
	_, _, _, _, frame_worst, _ := frame_stats(profiler.history[:])
	text("frame", x, y)
	numbers(
		x + column,
		y,
		fmt.tprintf("%.2f", profiler.avg_frame_ms),
		fmt.tprintf("%.2f", frame_worst),
		"1.0",
	)
	branch := Color{110, 120, 140, 255}
	// Per parent (at its index in profiler.zones + 1; the root at 0): where its stem has been
	// drawn down to so far
	stem_end := make([]i32, len(profiler.zones) + 1, context.temp_allocator)
	stem_end[0] = y + FONT
	for index in zones {
		y += LINE
		z := profiler.zones[index]
		mid := y + FONT / 2
		stem := x + i32(z.depth) * INDENT + 6 // under the parent's name
		top := stem_end[z.parent + 1]
		gfx_draw_rect(stem, top, 1, mid - top, branch)
		gfx_draw_rect(stem, mid, i32(z.depth + 1) * INDENT - 4 - (stem - x), 1, branch)
		stem_end[z.parent + 1] = mid
		stem_end[index + 1] = y + FONT
		text(z.name, x + i32(z.depth + 1) * INDENT, y)
		numbers(
			x + column,
			y,
			fmt.tprintf("%.2f", z.avg_ms),
			fmt.tprintf("%.2f", z.max_ms),
			fmt.tprintf("%.1f", z.avg_calls),
		)
	}
	y += LINE
	y += 4
	text(fmt.tprintf("GPU %.2f ms", profiler.avg_gpu_ms), x, y, header)
	numbers(x + column, y, "ms", "share", "draws", header)
	y += LINE
	for r in looks {
		name := r.name[:min(len(r.name), 26)]
		text(name, x, y)
		numbers(
			x + column,
			y,
			fmt.tprintf("%.2f", r.ms),
			fmt.tprintf("%.1f%%", r.ms / max(profiler.avg_gpu_ms, 0.0001) * 100),
			fmt.tprintf("%.0f", r.draws),
		)
		y += LINE
	}
	y += 4
	text(
		fmt.tprintf(
			"RSS %.1f MB (peak %.1f)   CPU %.0f%%",
			megabytes(profiler.rss),
			megabytes(profiler.rss_peak),
			profiler.cpu_percent,
		),
		x,
		y,
	)
	y += LINE
	text(
		fmt.tprintf(
			"allocs/frame %.0f (%.1f KB)   temp %.1f KB/frame",
			profiler.avg_allocations,
			profiler.avg_alloc_bytes / 1024,
			profiler.avg_temp_bytes / 1024,
		),
		x,
		y,
	)
	y += LINE
	text(
		fmt.tprintf(
			"entities %d   draws %.0f   overdraw %.2fx",
			len(scene.entities),
			profiler.avg_draws,
			profiler.avg_overdraw,
		),
		x,
		y,
	)
	y += LINE
	text(
		fmt.tprintf(
			"shaders %d   compiling %.0f ms (max %.0f)   startup %.0f ms",
			len(shader_cache.entries),
			profiler.compile_ms,
			profiler.compile_max_ms,
			profiler.startup_ms,
		),
		x,
		y,
	)
	if n := len(profiler.late_compiles); n > 0 {
		y += LINE
		worst: f64
		for c in profiler.late_compiles {
			worst = max(worst, c.ms)
		}
		text(
			fmt.tprintf("%d shaders compiled mid-game (worst %.0f ms): precompile them", n, worst),
			x,
			y,
			{255, 120, 90, 255},
		)
	}
}

// ---------------------------------------------------------------------------------------
// Report

// A value in a row of the game's own numbers (profile_report_row).
ReportValue :: union {
	f64,
	int,
	string,
}

ReportField :: struct {
	key:   string,
	value: ReportValue,
}

@(private)
GameRow :: struct {
	section: string,
	fields:  []ReportField, // owned, with their keys and strings
}

// Adds a row of the game's own numbers to the report: an object of these fields, appended to
// the array `section` under "game" (e.g. the stress test's stages). Rows are kept whether or
// not the profiler is on, and are only written with a report.
profile_report_row :: proc(section: string, fields: ..ReportField) {
	row := GameRow{strings.clone(section), make([]ReportField, len(fields))}
	for f, i in fields {
		value := f.value
		if s, is_string := value.(string); is_string {
			value = strings.clone(s)
		}
		row.fields[i] = {strings.clone(f.key), value}
	}
	append(&profiler.game_rows, row)
}

// The report's JSON: format "zse-profile", read by src/tools/benchmark.py. Times are
// milliseconds, shares fractions of 1, counts per frame unless named otherwise.
@(private)
Report :: struct {
	format:      string,
	version:     int,
	title:       string,
	date:        string, // local time, ISO 8601
	gpu:         string,
	backend:     string,
	window:      [2]i32, // pixels drawn per frame
	duration_s:  f64,
	frames:      int,
	warmup_s:    f64, // seconds before the recording started (ZSE_PROFILE_WARMUP)
	frame_ms:    struct {
		average, median, p90, p99, p999, max: f64,
		fps, low_1pct_fps:                    f64, // the average, and over the slowest 1% of frames
		hitches:                              int, // frames over twice the median
		present_stalls:                       int, // of them, spent waiting in present (not game work)
		longest_stall:                        f64,
	},
	verdict:     string,
	zones:       []ReportZone, // the CPU zones' call tree, children in order of first use
	gpu_ms:      f64,
	gpu_frames:  int, // frames the GPU time was measured over
	draws:       f64,
	looks:       []ReportLook, // most expensive first
	memory:      struct {
		rss_start_mb, rss_end_mb, rss_peak_mb: f64,
		allocations_per_frame:                 f64,
		allocations:                           int,
		gpu_mb, gpu_peak_mb:                   f64, // of the GPU's, by images and buffers made with image_create and buffer_create
	},
	files:       struct {
		read_mb, written_mb: f64, // since the start
	},
	cpu_percent: f64, // of one core
	entities:    struct {
		now, peak: int,
	},
	shaders:     struct {
		startup_ms:          f64, // init to the end of the first frame
		manifest:            struct {
			count: int, // compiled ahead from the shader manifest
			ms:    f64,
			used:  int,
		},
		materials, compiled: int, // compiled: distinct shaders, after the manifest's
		compile_ms:          f64,
		compile_max_ms:      f64,
		late:                []LateCompile, // compiled mid-game, each a hitch
	},
	game:        json.Object, // profile_report_row: section -> array of objects
}

@(private)
ReportZone :: struct {
	name:        string,
	avg_ms:      f64,
	peak_ms:     f64,
	calls:       f64,
	frame_share: f64, // of the average frame
	children:    []ReportZone,
}

@(private)
ReportLook :: struct {
	look:       string, // the function that built it
	created:    string, // where it was made: calling procedure, file:line
	ms:         f64,
	share:      f64, // of the GPU time
	draws:      f64,
	megapixels: f64,
}

// Rounds for the report, so it holds 3.718 rather than 3.7179999999999998
@(private)
rounded :: proc(x: f64, places: int = 3) -> f64 {
	scale := math.pow(10, f64(places))
	return math.round(x * scale) / scale
}

// The zones under `parent` (-1: the top level) as a tree
@(private)
report_zones :: proc(parent: int, frame_ms: f64) -> []ReportZone {
	out := make([dynamic]ReportZone, context.temp_allocator)
	for z, i in profiler.zones {
		if z.parent != parent || z.total_ms <= 0 {
			continue
		}
		mean := z.total_ms / f64(max(z.frames, 1))
		append(
			&out,
			ReportZone {
				name = z.name,
				avg_ms = rounded(mean),
				peak_ms = rounded(z.max_ms, 2),
				calls = rounded(z.avg_calls, 1),
				frame_share = rounded(mean / frame_ms, 4),
				children = report_zones(i, frame_ms),
			},
		)
	}
	return out[:]
}

// Writes the session's statistics as JSON to ZSE_PROFILE_REPORT if set, otherwise to
// profiles/<title>-<date>.json.
@(private)
write_report :: proc() {
	if len(profiler.frames) == 0 {
		return
	}
	r: Report
	r.format, r.version, r.title = "zse-profile", 1, profiler.title
	now := time.now()
	year, month, day := time.date(now)
	hour, minute, second := time.clock(now)
	r.date = fmt.tprintf(
		"%04d-%02d-%02dT%02d:%02d:%02d",
		year,
		int(month),
		day,
		hour,
		minute,
		second,
	)
	r.gpu = gpu_renderer()
	r.backend = "vulkan"
	render_w, render_h := gfx_render_size()
	r.window = {render_w, render_h}
	r.duration_s = rounded(
		time.duration_seconds(time.tick_diff(profiler.session_start, time.tick_now())),
		2,
	)
	r.frames = len(profiler.frames)
	r.warmup_s = profiler.warmed_up

	p50, p90, p99, p999, worst, hitches := frame_stats(profiler.frames[:])
	total: f64
	for f in profiler.frames {
		total += f64(f)
	}
	avg := total / f64(r.frames)
	// 1% low: the average FPS over the slowest 1% of frames
	sorted := slice.clone(profiler.frames[:], context.temp_allocator)
	slice.sort(sorted)
	slowest := sorted[len(sorted) - max(len(sorted) / 100, 1):]
	slow_sum: f64
	for f in slowest {
		slow_sum += f64(f)
	}
	stalls, longest_stall := 0, f32(0)
	for f, i in profiler.frames {
		if is_present_stall(f, profiler.presents[i], p50) {
			stalls += 1
			longest_stall = max(longest_stall, f)
		}
	}
	r.frame_ms = {
		average        = rounded(avg),
		median         = rounded(f64(p50)),
		p90            = rounded(f64(p90)),
		p99            = rounded(f64(p99)),
		p999           = rounded(f64(p999)),
		max            = rounded(f64(worst)),
		fps            = rounded(1000 / avg, 1),
		low_1pct_fps   = rounded(1000 / (slow_sum / f64(len(slowest))), 1),
		hitches        = hitches,
		present_stalls = stalls,
		longest_stall  = rounded(f64(longest_stall), 1),
	}
	r.verdict, _ = verdict()
	r.zones = report_zones(-1, avg)

	gpu_avg := profiler.total_gpu_ms / f64(max(profiler.gpu_frames, 1))
	r.gpu_ms, r.gpu_frames = rounded(gpu_avg), profiler.gpu_frames
	looks := make([dynamic]ReportLook, context.temp_allocator)
	draws: f64
	for row in look_rows(true, false) {
		look, created := row.name, ""
		if cut := strings.index(row.name, " ("); cut >= 0 {
			look, created = row.name[:cut], strings.trim_suffix(row.name[cut + 2:], ")")
		}
		append(
			&looks,
			ReportLook {
				look = look,
				created = created,
				ms = rounded(row.ms),
				share = rounded(row.ms / max(gpu_avg, 0.0001), 4),
				draws = rounded(row.draws, 1),
				megapixels = rounded(row.megapixels),
			},
		)
		draws += row.draws
	}
	r.looks, r.draws = looks[:], rounded(draws, 1)

	_, gpu_most := gpu_memory_taken()
	r.memory = {
		rss_start_mb          = rounded(megabytes(profiler.rss_start), 1),
		rss_end_mb            = rounded(megabytes(read_rss()), 1),
		rss_peak_mb           = rounded(megabytes(profiler.rss_peak), 1),
		allocations_per_frame = rounded(f64(profiler.total_allocs) / f64(r.frames), 1),
		allocations           = profiler.total_allocs,
		gpu_mb                = rounded(megabytes(profiler.gpu_memory), 1),
		gpu_peak_mb           = rounded(megabytes(gpu_most), 1),
	}
	read, written := read_file_bytes()
	r.files = {rounded(megabytes(read), 1), rounded(megabytes(written), 1)}
	r.cpu_percent = rounded(profiler.cpu_sum / f64(max(profiler.cpu_samples, 1)), 1)
	r.entities = {len(scene.entities), profiler.max_entities}

	r.shaders.startup_ms = rounded(profiler.startup_ms, 1)
	used := 0
	for s in manifest.warm {
		used += 1 if s.taken else 0
	}
	r.shaders.manifest = {len(manifest.warm), rounded(manifest.ms, 1), used}
	r.shaders.materials, r.shaders.compiled = profiler.materials, profiler.compiles
	r.shaders.compile_ms = rounded(profiler.compile_ms, 1)
	r.shaders.compile_max_ms = rounded(profiler.compile_max_ms, 1)
	r.shaders.late = profiler.late_compiles[:]

	r.game = make(json.Object, context.temp_allocator)
	for row in profiler.game_rows {
		object := make(json.Object, context.temp_allocator)
		for f in row.fields {
			switch v in f.value {
			case f64:
				object[f.key] = json.Float(rounded(v, 4))
			case int:
				object[f.key] = json.Integer(v)
			case string:
				object[f.key] = json.String(v)
			}
		}
		section :=
			r.game[row.section].(json.Array) or_else make(json.Array, context.temp_allocator)
		append(&section, object)
		r.game[row.section] = section
	}

	data, err := json.marshal(
		r,
		{pretty = true, use_spaces = true, spaces = 2, sort_maps_by_key = true},
		context.temp_allocator,
	)
	if err != nil {
		fmt.eprintln("profiler: could not encode the report:", err)
		return
	}
	path := os.get_env("ZSE_PROFILE_REPORT", context.temp_allocator)
	if path == "" {
		_ = os.make_directory(PROFILE_REPORT_DIR)
		safe_title, _ := strings.replace_all(profiler.title, " ", "_", context.temp_allocator)
		path = fmt.tprintf(
			"%s/%s-%04d%02d%02d-%02d%02d%02d.json",
			PROFILE_REPORT_DIR,
			safe_title,
			year,
			int(month),
			day,
			hour,
			minute,
			second,
		)
	}
	if err := os.write_entire_file(path, data); err != nil {
		fmt.eprintln("profiler: could not write", path, err)
		return
	}
	fmt.println("profiler: report written to", path)
}
