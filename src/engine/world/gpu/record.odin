// 2026-12-31 (the user: "a video record button R, so we can prepare showcase videos"): the picture as an mp4, 60 frames a second at the
// window's size, by ffmpeg (on the PATH; NME_FFMPEG says where else) on the processor's spare cores: no encoder of one card's maker.
//
//   record_start, record_stop   videos/<title>-<UTC time>.mp4
//   record_pace                 before frame_begin
//   record_frame                once the picture is done and before any text, which so stays off the film
//   record_sound                the same frame's 1/60 s of sound (RECORD_SOUND frames)
//   record_close                at the end of the program: waits for the last film's file
//
// The card turns the picture into NV12 (record_nv12.slang: 1.5 bytes a pixel, not 4) and copies it to memory the CPU reads; a thread feeds
// ffmpeg. While it records every frame drawn is one of the film's: the clock goes on by 1/60 s a frame and frames wait for their time, so the
// film never skips or doubles one. Where a frame takes longer than that the game runs slower instead; the film doesn't show it.
//
// The sound goes into a file of its own next to the film's (.pcm; the picture's: .part.mp4), as ffmpeg takes one stream alone from us; once
// both are whole it joins them, the picture as it is, on a thread, and both parts go.
package gpu

import eng "../.."
import "core:fmt"
import "core:mem"
import "core:os"
import "core:sync"
import "core:thread"
import "core:time"
import "vendor:glfw"
import vk "vendor:vulkan"

RECORD_RATE :: 60
RECORD_QUALITY :: "16" // x264's crf: lower is better and larger
RECORD_SPEED :: "veryfast"
RECORD_SOUND :: SOUND_RATE / RECORD_RATE
@(private = "file")
SLOTS :: 8 // frames on their way to ffmpeg

Record :: struct {
	on:      bool,
	frames:  int,
	path:    string,
	was:     f64, // the clock's own step
	size:    [2]u32,
	target:  ^eng.Image,
	pass:    eng.GpuProgram,
	made:    eng.Buffer, // the frame's bytes, on the card
	slots:   [SLOTS]eng.Buffer, // and where the CPU reads them
	copied:  [FRAMES_IN_FLIGHT]bool, // a frame slot's copy still to be handed on
	free:    sync.Sema,
	full:    sync.Sema,
	left:    int, // the film's frames, once it is over (-1: not yet)
	failed:  bool,
	next_at: f64,
	feed:    ^os.File,
	feeder:  ^thread.Thread,
	coder:   string,
	coding:  os.Process,
	sound:   ^os.File, // nil: none
	joining: ^thread.Thread, // the film before
}

@(private = "file")
Join :: struct {
	path, coder: string, // its own
	coding:      os.Process,
	sound:       bool,
}

// "" or what is wrong
record_start :: proc(g: ^Gpu, r: ^Record, c: ^Clock, target: ^eng.Image, title: string) -> string {
	if r.on do return ""
	record_close(r)
	r^ = {
		size = {target.extent.width &~ 3, target.extent.height &~ 1},
		left = -1,
		was  = c.fixed,
	}
	os.make_directory("videos")
	now := time.now()
	y, mo, d := time.date(now)
	h, mi, sec := time.clock(now)
	r.path = fmt.aprintf(
		"videos/%s-%04d%02d%02d-%02d%02d%02d.mp4",
		title,
		y,
		int(mo),
		d,
		h,
		mi,
		sec,
	)
	take, feed, err := feed_pipe()
	if err != nil do return "no pipe to ffmpeg"
	coder := env("NME_FFMPEG")
	if coder == "" do coder = "ffmpeg"
	C :: "bt709"
	coding, bad := os.process_start(
		{
			command = {
				coder,
				"-loglevel",
				"error",
				"-y",
				"-f",
				"rawvideo",
				"-pixel_format",
				"nv12",
				"-video_size",
				fmt.tprintf("%dx%d", r.size.x, r.size.y),
				"-framerate",
				fmt.tprint(RECORD_RATE),
				"-color_range",
				"tv",
				"-colorspace",
				C,
				"-color_primaries",
				C,
				"-color_trc",
				C,
				"-i",
				"-",
				"-c:v",
				"libx264",
				"-preset",
				RECORD_SPEED,
				"-crf",
				RECORD_QUALITY,
				"-color_range",
				"tv",
				"-colorspace",
				C,
				"-color_primaries",
				C,
				"-color_trc",
				C,
				fmt.tprintf("%s.part.mp4", r.path),
			},
			stdin = take,
			stderr = os.stderr,
		},
	)
	os.close(take)
	if bad != nil {
		os.close(feed)
		delete(r.path)
		return "Recording needs ffmpeg (winget install Gyan.FFmpeg)"
	}
	r.feed, r.coding, r.coder = feed, coding, coder
	if f, serr := os.create(fmt.tprintf("%s.pcm", r.path)); serr == nil do r.sound = f
	bytes := int(r.size.x * r.size.y) * 3 / 2
	r.made = eng.buffer_create(bytes, {.STORAGE_BUFFER, .TRANSFER_SRC})
	for &b in r.slots do b = eng.buffer_create(bytes, {.TRANSFER_DST}, host = true, cached = true)
	sync.sema_post(&r.free, SLOTS)
	r.feeder = thread.create_and_start_with_poly_data(r, record_feed)
	r.on, c.fixed, r.next_at = true, 1.0 / RECORD_RATE, glfw.GetTime()
	return ""
}

@(private = "file")
record_feed :: proc(r: ^Record) {
	for k := 0;; k += 1 {
		sync.sema_wait(&r.full)
		if left := sync.atomic_load(&r.left); left >= 0 && k >= left do return
		b := &r.slots[k % SLOTS]
		data := ([^]byte)(b.mapped)[:b.size]
		for len(data) > 0 && !sync.atomic_load(&r.failed) {
			n, err := os.write(r.feed, data)
			if err != nil || n <= 0 do sync.atomic_store(&r.failed, true)
			else do data = data[n:]
		}
		sync.sema_post(&r.free)
	}
}

record_pace :: proc(r: ^Record) {
	if !r.on do return
	now := glfw.GetTime()
	if wait := r.next_at - now; wait > 0 do time.accurate_sleep(time.Duration(wait * 1e9))
	r.next_at = max(r.next_at, now) + 1.0 / RECORD_RATE
}

record_frame :: proc(g: ^Gpu, r: ^Record, target: ^eng.Image) {
	if !r.on do return
	if r.target != target { 	// (the first, or another world's through a portal)
		if r.target != nil {
			eng.wait_idle()
			eng.program_destroy(&r.pass)
		}
		r.target = target
		r.pass = compute_create("record_nv12", []eng.Binding{target, &r.made}, 8)
	}
	if r.copied[g.slot] do sync.sema_post(&r.full) // (this slot's last frame is done: frame_begin waited for it)
	r.copied[g.slot] = true
	sync.sema_wait(&r.free) // (ffmpeg behind: the game waits for it)
	size := r.size
	eng.memory_barrier(
		g.cmd,
		{.COPY},
		{.TRANSFER_READ},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
	) // (the frame before's copy)
	eng.compute_run(&r.pass, size.x / 4, size.y / 2, &size)
	eng.memory_barrier(
		g.cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.COPY},
		{.TRANSFER_READ},
	)
	region := vk.BufferCopy {
		size = vk.DeviceSize(r.made.size),
	}
	vk.CmdCopyBuffer(g.cmd, r.made.buffer, r.slots[r.frames % SLOTS].buffer, 1, &region)
	eng.memory_barrier(g.cmd, {.COPY}, {.TRANSFER_WRITE}, {.HOST}, {.HOST_READ})
	eng.gpu_pass("record_copy")
	r.frames += 1
}

record_sound :: proc(r: ^Record, part: ^[RECORD_SOUND][2]f32) {
	if !r.on || r.sound == nil do return
	small: [RECORD_SOUND][2]i16
	for f, i in part do small[i] = {i16(clamp(f.x, -1, 1) * 32767), i16(clamp(f.y, -1, 1) * 32767)}
	if _, err := os.write(r.sound, mem.slice_to_bytes(small[:])); err != nil { 	// (a full disk: the film goes on without)
		os.close(r.sound)
		r.sound = nil
	}
}

@(private = "file")
record_join :: proc(j: ^Join) {
	defer free(j)
	defer delete(j.path)
	seen, heard := fmt.tprintf("%s.part.mp4", j.path), fmt.tprintf("%s.pcm", j.path)
	_, _ = os.process_wait(j.coding)
	whole := false
	if j.sound {
		p, err := os.process_start(
			{
				command = {
					j.coder,
					"-loglevel",
					"error",
					"-y",
					"-i",
					seen,
					"-f",
					"s16le",
					"-ar",
					fmt.tprint(SOUND_RATE),
					"-ac",
					"2",
					"-i",
					heard,
					"-map",
					"0:v",
					"-map",
					"1:a",
					"-c:v",
					"copy",
					"-c:a",
					"aac",
					"-b:a",
					"192k",
					"-movflags",
					"+faststart",
					j.path,
				},
				stderr = os.stderr,
			},
		)
		if err == nil {
			state, werr := os.process_wait(p)
			whole = werr == nil && state.exit_code == 0
		}
	}
	if whole do os.remove(seen)
	else { 	// the picture alone is a film too
		os.remove(j.path)
		os.rename(seen, j.path)
	}
	os.remove(heard)
}

record_close :: proc(r: ^Record) {
	if r.joining == nil do return
	thread.join(r.joining)
	thread.destroy(r.joining)
	r.joining = nil
}

// What to say of it. The file is whole a moment later
record_stop :: proc(g: ^Gpu, r: ^Record, c: ^Clock) -> string {
	if !r.on do return ""
	eng.wait_idle()
	for on in r.copied do if on do sync.sema_post(&r.full)
	sync.atomic_store(&r.left, r.frames)
	sync.sema_post(&r.full)
	thread.join(r.feeder)
	thread.destroy(r.feeder)
	os.close(r.feed)
	if r.target != nil do eng.program_destroy(&r.pass)
	eng.buffer_destroy(&r.made)
	for &b in r.slots do eng.buffer_destroy(&b)
	c.fixed, r.on = r.was, false
	c.last = glfw.GetTime()
	said :=
		fmt.tprintf("RECORDING FAILED: %s", r.path) if r.failed else fmt.tprintf("Saved %s, %.1f s", r.path, f64(r.frames) / RECORD_RATE)
	if r.sound != nil do os.close(r.sound)
	j := new(Join)
	j^ = {r.path, r.coder, r.coding, r.sound != nil} // (the path is its now)
	r.joining = thread.create_and_start_with_poly_data(j, record_join)
	return said
}
