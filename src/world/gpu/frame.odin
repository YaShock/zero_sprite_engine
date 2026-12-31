// The frame loop, GPU pass timers, the benchmark profile, clock and screenshots.
//
// Every compute_run writes a timestamp named after its program, so a pass's
// time is from the previous stamp to its own. Settings come from env vars:
//   NME_PROFILE_SECONDS=10 NME_PROFILE_WARMUP=2  benchmark, report in profiles/
//   NME_FIXED_DT=0.016667                         fixed clock (repeatable runs)
//   NME_SHOT=file.png NME_SHOT_FRAMES=30          save one frame and quit
package gpu

import zse "../../engine"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "vendor:glfw"
import stbi "vendor:stb/image"
import vk "vendor:vulkan"

// Starts a frame (zse.begin_frame): collects the timings of the frame that last used this slot,
// takes the engine's command buffer and reads the input. `target` is the image the frame's
// passes write (discarded: they write all of it). Returns false when the window should close
// (or Esc, or the engine's benchmark is over).
frame_begin :: proc(g: ^Gpu, target: ^Image) -> bool {
	if zse.key_down(.ESCAPE) do return false
	if _, ok := zse.begin_frame(); !ok do return false
	zse.profile_begin("update") // (the world's work for the frame, until frame_end, as a game's update)
	g.cmd, g.slot = zse.vulkan_frame()
	f := g.slot
	read_stamps(g, f)
	g.staged = 0 // this slot's staging buffer is free again
	g.pace.began = glfw.GetTime()
	input_frame(g)
	texts_hide(g)
	g.distance = nil
	vk.CmdResetQueryPool(g.cmd, g.queries, u32(f * MAX_STAMPS), MAX_STAMPS)
	clear(&g.stamps[f])
	stamp(g, "start")
	frame_target(g, target)
	return true
}

// Another target for the frame begun (a portal's other world): give it to frame_end too
frame_target :: proc(g: ^Gpu, target: ^Image) {
	image_barrier(
		g.cmd,
		target.image,
		.UNDEFINED,
		.GENERAL,
		{.BLIT},
		{},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
	)
}

// Ends a frame: copies `target` (scaled if needed) onto the engine's picture layer, then the
// engine draws its layers and shows the frame (zse.end_frame). `target` is left in
// TRANSFER_SRC_OPTIMAL layout (image_save_png).
frame_end :: proc(g: ^Gpu, target: ^Image) {
	cmd := g.cmd
	picture := zse.layer_picture(PICTURE_LAYER, i32(g.extent.width), i32(g.extent.height))
	image_barrier(
		cmd,
		target.image,
		.GENERAL,
		.TRANSFER_SRC_OPTIMAL,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.BLIT},
		{.TRANSFER_READ},
	)
	layers := vk.ImageSubresourceLayers {
		aspectMask = {.COLOR},
		layerCount = 1,
	}
	blit := vk.ImageBlit {
		srcSubresource = layers,
		srcOffsets     = {{}, {i32(target.extent.width), i32(target.extent.height), 1}},
		dstSubresource = layers,
		dstOffsets     = {{}, {i32(g.extent.width), i32(g.extent.height), 1}},
	}
	same := target.extent == g.extent
	vk.CmdBlitImage(
		cmd,
		target.image,
		.TRANSFER_SRC_OPTIMAL,
		picture,
		.TRANSFER_DST_OPTIMAL,
		1,
		&blit,
		.NEAREST if same else .LINEAR,
	)
	if d := g.distance; d != nil {
		depth := zse.layer_picture_depth(PICTURE_LAYER, i32(d.extent.width), i32(d.extent.height))
		image_barrier(
			cmd,
			d.image,
			.GENERAL,
			.TRANSFER_SRC_OPTIMAL,
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
			{.COPY},
			{.TRANSFER_READ},
		)
		region := vk.ImageCopy {
			srcSubresource = layers,
			dstSubresource = layers,
			extent         = {d.extent.width, d.extent.height, 1},
		}
		vk.CmdCopyImage(
			cmd,
			d.image,
			.TRANSFER_SRC_OPTIMAL,
			depth,
			.TRANSFER_DST_OPTIMAL,
			1,
			&region,
		)
		image_barrier(
			cmd,
			d.image,
			.TRANSFER_SRC_OPTIMAL,
			.GENERAL,
			{.COPY},
			{.TRANSFER_READ},
			{.COMPUTE_SHADER},
			{.SHADER_STORAGE_WRITE},
		)
	}
	stamp(g, "picture")
	zse.profile_end()
	g.pace.submitted = glfw.GetTime()
	zse.end_frame()
}

// Shares the frame's distances with the engine (frame_end copies them to the picture layer's
// depth): `d` is an R32_SFLOAT image of the frame's size, in GENERAL layout, written by the
// frame's passes: per pixel the distance along the camera's ray to what the picture shows, 1e30
// where nothing. Then the engine's looks on LOOKS_LAYER hide behind the world.
picture_distance :: proc(g: ^Gpu, d: ^Image) {
	g.distance = d
}

// The world's camera, for the engine's looks over it (camera slot 0): at `eye`, an orthonormal
// frame, and `focal` as the world's (1 / tan of half the view's height), centered on the frame
set_camera :: proc(g: ^Gpu, eye, forward, right, up: [3]f32, focal: f32) {
	w, h := f32(g.extent.width), f32(g.extent.height)
	zse.set_camera(
		0,
		{
			pos = eye,
			right = right,
			up = up,
			fwd = forward,
			focal = focal * h / 2,
			center = {w / 2, h / 2},
		},
	)
}

// Marks the end of a timed section named `name` (from the previous stamp).
stamp :: proc(g: ^Gpu, name: string) {
	f := g.slot
	i := len(g.stamps[f])
	if i >= MAX_STAMPS do return
	vk.CmdWriteTimestamp2(g.cmd, {.ALL_COMMANDS}, g.queries, u32(f * MAX_STAMPS + i))
	append(&g.stamps[f], name)
	if name != "start" do zse.gpu_pass(name) // (the engine's profiler, while it runs: its overlay and report)
}

@(private)
read_stamps :: proc(g: ^Gpu, f: int) {
	n := len(g.stamps[f])
	if n < 2 do return
	ticks: [MAX_STAMPS]u64
	r := vk.GetQueryPoolResults(
		g.device,
		g.queries,
		u32(f * MAX_STAMPS),
		u32(n),
		n * 8,
		&ticks[0],
		8,
		{._64},
	)
	if r != .SUCCESS do return
	ms: [MAX_STAMPS]f64
	for i in 1 ..< n do ms[i] = f64(ticks[i] - ticks[i - 1]) * g.timestamp_ns / 1e6
	g.gpu_ms = f64(ticks[n - 1] - ticks[0]) * g.timestamp_ns / 1e6
	if g.on_timings != nil do g.on_timings(g, g.stamps[f][1:n], ms[1:n])
}

// ---------------------------------------------------------------- clock

Clock :: struct {
	fixed: f64, // > 0: every frame advances by this many seconds
	t:     f64,
	last:  f64,
}

clock_start :: proc() -> (c: Clock) {
	if v, ok := strconv.parse_f64(env("NME_FIXED_DT")); ok do c.fixed = v
	c.last = glfw.GetTime()
	return
}

// Returns the scene time for this frame. step: it goes on by that, where known (pace.odin: whole refreshes, so what moves moves evenly)
clock_tick :: proc(c: ^Clock, step: f64 = 0) -> f64 {
	now := glfw.GetTime()
	c.t += c.fixed if c.fixed > 0 else step if step > 0 && step < 0.1 else now - c.last
	c.last = now
	return c.t
}

// ---------------------------------------------------------------- profile

Profile :: struct {
	title:      string,
	enabled:    bool,
	warmup:     f64,
	seconds:    f64,
	start:      f64,
	measuring:  bool,
	last:       f64,
	frame_ms:   [dynamic]f64,
	gpu_names:  [dynamic]string,
	gpu_sum:    [dynamic]f64,
	gpu_total:  f64,
	gpu_frames: int,
}

profile_start :: proc(p: ^Profile, g: ^Gpu, title: string) {
	p.title = title
	if v, ok := strconv.parse_f64(env("NME_PROFILE_SECONDS")); ok && v > 0 {
		p.enabled = true
		p.seconds = v
		p.warmup = 2
		if w, ok := strconv.parse_f64(env("NME_PROFILE_WARMUP")); ok do p.warmup = w
	}
	p.start = glfw.GetTime()
	p.last = p.start
	g.user = p
	g.on_timings = proc(g: ^Gpu, names: []string, ms: []f64) {
		p := (^Profile)(g.user)
		if !p.measuring do return
		total := 0.0
		for name, i in names {
			total += ms[i]
			idx, found := slice.linear_search(p.gpu_names[:], name)
			if !found {
				append(&p.gpu_names, name)
				append(&p.gpu_sum, 0)
				idx = len(p.gpu_names) - 1
			}
			p.gpu_sum[idx] += ms[i]
		}
		p.gpu_total += total
		p.gpu_frames += 1
	}
}

// Call once per frame after frame_end. Returns false when the benchmark is over.
profile_frame :: proc(p: ^Profile, g: ^Gpu) -> bool {
	now := glfw.GetTime()
	dt := now - p.last
	p.last = now
	if !p.enabled do return true
	elapsed := now - p.start
	if !p.measuring {
		if elapsed >= p.warmup do p.measuring = true
		return true
	}
	append(&p.frame_ms, dt * 1000)
	if elapsed < p.warmup + p.seconds do return true
	profile_report(p, g)
	return false
}

profile_report :: proc(p: ^Profile, g: ^Gpu) {
	b := strings.builder_make(context.temp_allocator)
	sorted := slice.clone(p.frame_ms[:], context.temp_allocator)
	slice.sort(sorted)
	n := len(sorted)
	sum := 0.0
	for v in sorted do sum += v
	avg := sum / f64(max(n, 1))
	pct :: proc(s: []f64, q: f64) -> f64 {return(
			s[min(len(s) - 1, int(q * f64(len(s))))] if len(s) > 0 else 0 \
		)}
	fmt.sbprintf(&b, "NME profile: %s\n", p.title)
	fmt.sbprintf(
		&b,
		"device: %s, %dx%d, %s\n",
		g.device_name,
		g.extent.width,
		g.extent.height,
		"Vsync" if g.vsync else "no Vsync",
	)
	fmt.sbprintf(&b, "measured %.1f s after %.1f s warm-up, %d frames\n", p.seconds, p.warmup, n)
	fmt.sbprintf(
		&b,
		"frame ms (CPU wall): avg %.3f  p50 %.3f  p99 %.3f  (%.0f fps)\n",
		avg,
		pct(sorted, 0.5),
		pct(sorted, 0.99),
		1000 / max(avg, 1e-6),
	)
	fmt.sbprintf(
		&b,
		"card memory: %.0f MB, at most %.0f since the start\n",
		f64(card_memory.now) / 1e6,
		f64(card_memory.most) / 1e6,
	)
	strings.write_string(&b, usage_text())
	gf := f64(max(p.gpu_frames, 1))
	fmt.sbprintf(&b, "GPU ms per frame (timestamps, %d frames):\n", p.gpu_frames)
	// Odin pads a width-given float with zeros, so only the names are padded.
	fmt.sbprintf(&b, "  %-24s %.3f\n", "total", p.gpu_total / gf)
	for name, i in p.gpu_names do fmt.sbprintf(&b, "  %-24s %.3f\n", name, p.gpu_sum[i] / gf)
	report := strings.to_string(b)
	fmt.print(report)

	os.make_directory("profiles")
	t := time.now()
	y, mo, d := time.date(t)
	h, mi, s := time.clock(t)
	path := fmt.tprintf(
		"profiles/%s-%04d%02d%02d-%02d%02d%02d.txt",
		p.title,
		y,
		int(mo),
		d,
		h,
		mi,
		s,
	)
	if err := os.write_entire_file(path, transmute([]byte)report); err != nil {
		fmt.eprintln("could not write", path, err)
	} else {
		fmt.println("report:", path)
	}
}

// ---------------------------------------------------------------- screenshots

// Shot settings from NME_SHOT / NME_SHOT_FRAMES: returns the path once the frame
// count is reached, else "".
shot_due :: proc(frame: int) -> string {
	path := env("NME_SHOT")
	if path == "" do return ""
	n := 30
	if v, ok := strconv.parse_int(env("NME_SHOT_FRAMES")); ok do n = v
	return path if frame + 1 >= n else ""
}

// Saves an RGBA8 image as PNG. Call after frame_end (the image is then in
// TRANSFER_SRC_OPTIMAL layout). Blocks until the GPU is idle.
image_save_png :: proc(g: ^Gpu, img: ^Image, path: string) -> bool {
	vk.DeviceWaitIdle(g.device)
	w, h := img.extent.width, img.extent.height
	buf := buffer_create(g, int(w * h * 4), {.TRANSFER_DST}, host = true)
	defer buffer_destroy(g, &buf)
	Copy :: struct {
		img: ^Image,
		buf: ^Buffer,
	}
	c := Copy{img, &buf}
	once(g, proc(cmd: vk.CommandBuffer, user: rawptr) {
			c := (^Copy)(user)
			region := vk.BufferImageCopy {
				imageSubresource = {aspectMask = {.COLOR}, layerCount = 1},
				imageExtent = {c.img.extent.width, c.img.extent.height, 1},
			}
			vk.CmdCopyImageToBuffer(
				cmd,
				c.img.image,
				.TRANSFER_SRC_OPTIMAL,
				c.buf.buffer,
				1,
				&region,
			)
		}, &c)
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	pixels := make([]byte, int(w * h * 4)) // the writer reads each byte many times, and the GPU's buffer is slow to read (2026-12-24: a 1440p shot had taken 19 s)
	defer delete(pixels)
	mem.copy(raw_data(pixels), buf.mapped, len(pixels))
	if strings.has_suffix(path, ".bmp") do return stbi.write_bmp(cpath, i32(w), i32(h), 4, raw_data(pixels)) != 0 // (many frames one after another: no packing)
	return stbi.write_png(cpath, i32(w), i32(h), 4, raw_data(pixels), auto_cast (w * 4)) != 0
}
