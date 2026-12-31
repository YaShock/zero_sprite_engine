// The sound's way out (2026-12-31): the computer's default output by miniaudio (comes with Odin; WASAPI, PulseAudio, ALSA...), stereo,
// 48,000 frames a second. The device asks for frames on a thread of its own, some 10 ms at a time; `fill` adds to a silent buffer.
//   NME_SOUND=off          none
//   NME_SOUND=<file.wav>   into a file, a frame of the picture at a time, instead of the loudspeakers (checks; the clock: NME_FIXED_DT)
package gpu

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import ma "vendor:miniaudio"

SOUND_RATE :: 48000
Sound_Fill :: proc(user: rawptr, out: [][2]f32)

Sound :: struct {
	on:     bool,
	device: ma.device,
	fill:   Sound_Fill,
	user:   rawptr,
	ctx:    runtime.Context,
	path:   string, // a file's
	kept:   [dynamic][2]i16,
	owed:   f64, // frames
}

// `s` stays where it is from here on
sound_open :: proc(s: ^Sound, fill: Sound_Fill, user: rawptr) {
	to := env("NME_SOUND")
	if to == "off" do return
	s.fill, s.user, s.ctx = fill, user, context
	if strings.has_suffix(to, ".wav") {
		s.path, s.on = to, true
		return
	}
	c := ma.device_config_init(.playback)
	c.playback.format, c.playback.channels = .f32, 2
	c.sampleRate, c.dataCallback, c.pUserData = SOUND_RATE, sound_asked, s
	if r := ma.device_init(nil, &c, &s.device); r != .SUCCESS {
		fmt.println("No sound: no output device opened:", r)
		return
	}
	if r := ma.device_start(&s.device); r != .SUCCESS {
		fmt.println("No sound: the output device did not start:", r)
		ma.device_uninit(&s.device)
		return
	}
	s.on = true
}

@(private = "file")
sound_asked :: proc "c" (device: ^ma.device, output, input: rawptr, count: u32) {
	s := (^Sound)(device.pUserData)
	context = s.ctx
	out := mem.slice_ptr((^[2]f32)(output), int(count)) // (silent when it comes)
	s.fill(s.user, out)
	for &f in out do for &x in f do x = clamp(x, -1, 1)
}

// Once a frame of the picture: into the file, if it goes to one
sound_frame :: proc(s: ^Sound, dt: f32) {
	if s.path == "" do return
	s.owed += f64(dt) * SOUND_RATE
	part: [256][2]f32
	for s.owed >= len(part) {
		s.owed -= len(part)
		part = {}
		s.fill(s.user, part[:])
		for f in part do append(&s.kept, [2]i16{i16(clamp(f.x, -1, 1) * 32767), i16(clamp(f.y, -1, 1) * 32767)})
	}
}

sound_close :: proc(s: ^Sound) {
	if !s.on do return
	s.on = false
	if s.path == "" {
		ma.device_uninit(&s.device)
		return
	}
	bytes := u32(len(s.kept) * 4)
	head := struct #packed {
		riff:             [4]u8,
		size:             u32,
		wave, fmt_:       [4]u8,
		n:                u32,
		kind, channels:   u16,
		rate, per_second: u32,
		per_frame, bits:  u16,
		data:             [4]u8,
		bytes:            u32,
	} {
		"RIFF",
		36 + bytes,
		"WAVE",
		"fmt ",
		16,
		1,
		2,
		SOUND_RATE,
		SOUND_RATE * 4,
		4,
		16,
		"data",
		bytes,
	}
	all := make([dynamic]u8, context.temp_allocator)
	append(&all, ..mem.ptr_to_bytes(&head))
	append(&all, ..mem.slice_to_bytes(s.kept[:]))
	if err := os.write_entire_file(s.path, all[:]); err != nil do fmt.println("Sound not written:", s.path, err)
	delete(s.kept)
}
