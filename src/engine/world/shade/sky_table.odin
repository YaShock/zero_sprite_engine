package shade

// 2026-12-15 (the user: "can we not compute a look up table once and for all?"): the spectral sky
// (atmosphere.odin) over the sun's height, for one weather (haze, ground albedo, the eye's height):
// a sky-view map and the sun's light at the eye every 0.25° from -20° to +15° (twilight and low
// sun: the light changes fastest there) and every 1° to 90°, baked once on every core (~seconds),
// cached as a file (SKY_TABLE_DIR) and in memory. sky_build blends the two maps round a height
// (geometrically: the light falls off exponentially with it) and turns them to the sun's way (the
// sky is the same all round the sun's azimuth); the moon's sky is the sun's at the moon's height,
// times the moon's light. The night glow and the ground's share below the horizon (no sun in them)
// are kept once.

import "core:fmt"
import "core:math"
import "core:os"
import "core:sync"
import "core:thread"
import "core:time"

SKY_TABLE_DIR := "" // the cache's folder; "": $XDG_CACHE_HOME (or ~/.cache) /zero_sprite_engine/world/sky (sky_table_dir)
// The folder SKY_TABLE_DIR names, else the engine's cache's
sky_table_dir :: proc() -> string {
	if SKY_TABLE_DIR != "" do return SKY_TABLE_DIR
	base := os.get_env("XDG_CACHE_HOME", context.temp_allocator)
	when ODIN_OS == .Windows {
		if base == "" do base = os.get_env("LOCALAPPDATA", context.temp_allocator)
	}
	if base == "" do base = fmt.tprintf("%s/.cache", os.get_env("HOME", context.temp_allocator))
	return fmt.tprintf("%s/zero_sprite_engine/world/sky", base)
}

SKY_TABLE_VERSION :: 2 // bump when the model changes: old cache files are then baked again (2: the finer many-times scattering table)

@(private)
Sky_Table :: struct {
	haze, albedo, height: f64,
	elev:                 []f64, // degrees
	maps:                 [][3]f32, // len(elev) maps of SKY_EL × SKY_AZ, the sun along azimuth 0 (origin 0)
	sun:                  [][3]f32, // the sun's light at the eye (facing it) a height
	glow:                 [][3]f32, // the night glow a texel
	w:                    []f32, // the ground's share a texel (below the horizon)
	sun_top:              f64, // the sun's luminance above the air (engine W/m²)
	sp:                   Spectra, // the weather's bands (the moon's colour: moon_tint)
}

@(private = "file")
tables_cache: [dynamic]^Sky_Table

@(private = "file")
elevations :: proc() -> []f64 {
	e: [dynamic]f64
	for x := -20.0; x < 15.0 - 1e-9; x += 0.25 do append(&e, x)
	for x := 15.0; x <= 90.0 + 1e-9; x += 1 do append(&e, x)
	return e[:]
}

@(private)
sky_table_get :: proc(haze, albedo, height: f64) -> ^Sky_Table {
	for t in tables_cache do if t.haze == haze && t.albedo == albedo && t.height == height do return t
	t := new(Sky_Table)
	t.haze, t.albedo, t.height = haze, albedo, height
	sp := spectra_make(haze)
	t.sun_top = sp.sun_top
	t.sp = sp
	path := fmt.tprintf(
		"%s/sky_table_haze%.4g_albedo%.4g_eye%.4gm_v%d.bin",
		sky_table_dir(),
		haze,
		albedo,
		height,
		SKY_TABLE_VERSION,
	)
	if !table_read(t, path) {
		table_bake(t, &sp)
		table_write(t, path)
	}
	append(&tables_cache, t)
	return t
}

// The blended map at e degrees (allocated: the caller deletes it)
@(private)
sky_table_map :: proc(t: ^Sky_Table, e: f64) -> [][3]f32 {
	i, f := table_at(t, e)
	N :: SKY_EL * SKY_AZ
	a, b := t.maps[i * N:][:N], t.maps[(i + 1) * N:][:N]
	out := make([][3]f32, N)
	for k in 0 ..< N do for c in 0 ..< 3 do out[k][c] = blend(a[k][c], b[k][c], f)
	return out
}

@(private)
sky_table_sun :: proc(t: ^Sky_Table, e: f64) -> Vec3 {
	i, f := table_at(t, e)
	a, b := t.sun[i], t.sun[i + 1]
	return {blend(a.x, b.x, f), blend(a.y, b.y, f), blend(a.z, b.z, f)}
}

@(private = "file")
table_at :: proc(t: ^Sky_Table, e: f64) -> (i: int, f: f32) {
	n := len(t.elev)
	e := clamp(e, t.elev[0], t.elev[n - 1])
	for i = 0; i < n - 2 && t.elev[i + 1] < e; i += 1 {}
	f = f32((e - t.elev[i]) / (t.elev[i + 1] - t.elev[i]))
	return
}

// Geometric where both are lit (the light falls off exponentially with the sun's height), else linear
@(private = "file")
blend :: proc(a, b, f: f32) -> f32 {
	if a > 1e-30 && b > 1e-30 do return math.exp(math.lerp(math.ln(a), math.ln(b), f))
	return math.lerp(a, b, f)
}

@(private = "file")
Bake :: struct {
	t:     ^Sky_Table,
	sp:    ^Spectra,
	tb:    ^Tables,
	r0:    f64,
	next:  int,
	n:     int,
	stage: int, // 0 the transmittance rows, 1 the many-times scattering rows, 2 the sun heights
}

@(private = "file")
bake_worker :: proc(b: ^Bake) {
	N :: SKY_EL * SKY_AZ
	for {
		i := sync.atomic_add(&b.next, 1)
		if i >= b.n do break
		switch b.stage {
		case 0:
			trans_row(b.tb, b.sp, i)
		case 1:
			ms_row(b.tb, b.sp, b.t.albedo, i)
		case 2:
			b.t.sun[i] = sun_sky(
				b.tb,
				b.sp,
				b.t.elev[i] * math.RAD_PER_DEG,
				b.r0,
				b.t.albedo,
				b.t.maps[i * N:][:N],
			)
		}
	}
}

@(private = "file")
run :: proc(b: ^Bake, stage, n: int) {
	b.stage, b.n, b.next = stage, n, 0
	nt := clamp(os.get_processor_core_count(), 1, 64)
	threads: [64]^thread.Thread
	for k in 0 ..< nt do threads[k] = thread.create_and_start_with_poly_data(b, bake_worker)
	for k in 0 ..< nt {
		thread.join(threads[k])
		thread.destroy(threads[k])
	}
}

@(private = "file")
table_bake :: proc(t: ^Sky_Table, sp: ^Spectra) {
	start := time.tick_now()
	N :: SKY_EL * SKY_AZ
	t.elev = elevations()
	n := len(t.elev)
	t.maps = make([][3]f32, n * N)
	t.sun = make([][3]f32, n)
	t.glow = make([][3]f32, N)
	t.w = make([]f32, N)
	tb := new(Tables)
	defer free(tb)
	b := Bake {
		t  = t,
		sp = sp,
		tb = tb,
		r0 = 6360e3 + t.height,
	}
	run(&b, 0, T_H)
	t_trans := time.duration_seconds(time.tick_since(start))
	run(&b, 1, MS_H)
	t_ms := time.duration_seconds(time.tick_since(start)) - t_trans
	sky_base(tb, sp, b.r0, t.albedo, t.glow, t.w)
	run(&b, 2, n)
	fmt.printfln(
		"sky: the table baked (%d sun heights, %d bands) in %.1f s (transmittance %.1f s, many-times scattering %.1f s)",
		n,
		NW,
		time.duration_seconds(time.tick_since(start)),
		t_trans,
		t_ms,
	)
}

// The cache file: f64 header {version, haze, albedo, height, heights, SKY_EL, SKY_AZ, sun_top}, the
// heights (f64), then f32: the sun's light, the glow, the ground's share, the maps
@(private = "file")
table_write :: proc(t: ^Sky_Table, path: string) {
	os.make_directory_all(sky_table_dir())
	n := len(t.elev)
	head := [8]f64 {
		SKY_TABLE_VERSION,
		t.haze,
		t.albedo,
		t.height,
		f64(n),
		SKY_EL,
		SKY_AZ,
		t.sun_top,
	}
	data: [dynamic]byte
	defer delete(data)
	add :: proc(d: ^[dynamic]byte, p: rawptr, size: int) {append(d, ..([^]byte)(p)[:size])}
	add(&data, &head, size_of(head))
	add(&data, raw_data(t.elev), n * 8)
	add(&data, raw_data(t.sun), n * 12)
	add(&data, raw_data(t.glow), len(t.glow) * 12)
	add(&data, raw_data(t.w), len(t.w) * 4)
	add(&data, raw_data(t.maps), len(t.maps) * 12)
	if os.write_entire_file(path, data[:]) != nil do fmt.eprintfln("sky: could not write %s", path)
	else do fmt.printfln("sky: the table cached in %s (%.1f MB)", path, f64(len(data)) / 1e6)
}

@(private = "file")
table_read :: proc(t: ^Sky_Table, path: string) -> bool {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return false
	N :: SKY_EL * SKY_AZ
	head := (^[8]f64)(raw_data(data))^
	n := int(head[4])
	if len(data) < 64 ||
	   head[0] != SKY_TABLE_VERSION ||
	   int(head[5]) != SKY_EL ||
	   int(head[6]) != SKY_AZ ||
	   len(data) != 64 + n * 8 + n * 12 + N * 12 + N * 4 + n * N * 12 {
		delete(data)
		return false
	}
	p := 64
	take :: proc(data: []byte, p: ^int, size: int) -> rawptr {
		r := raw_data(data[p^:])
		p^ += size
		return r
	}
	t.sun_top = head[7]
	t.elev = ([^]f64)(take(data, &p, n * 8))[:n]
	t.sun = ([^][3]f32)(take(data, &p, n * 12))[:n]
	t.glow = ([^][3]f32)(take(data, &p, N * 12))[:N]
	t.w = ([^]f32)(take(data, &p, N * 4))[:N]
	t.maps = ([^][3]f32)(take(data, &p, n * N * 12))[:n * N]
	fmt.printfln("sky: the table read from %s", path)
	return true
}
