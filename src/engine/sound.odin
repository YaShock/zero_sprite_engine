package engine

// The sound's way out: the computer's default output through miniaudio (WASAPI, PulseAudio,
// ALSA, ...), stereo, SOUND_RATE frames a second. The engine has no recordings either: a
// program computes its sound, for example from the building blocks of the package `sound`.
//
//   ZSE_SOUND=off          none
//   ZSE_SOUND=<file.wav>   into a file instead of the loudspeakers, by the frames' time steps
//                          (for checks, with ZSE_FIXED_DT)

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "sound"
import ma "vendor:miniaudio"

SOUND_RATE :: sound.RATE

// Adds the next frames of a program's sound, left and right, -1 to 1, to `out`, which comes
// silent
SoundFill :: proc(user: rawptr, out: [][2]f32)

@(private)
SoundOutput :: struct {
	on:     bool,
	fill:   SoundFill,
	user:   rawptr,
	ctx:    runtime.Context,
	device: ma.device,
	// For a file
	path:   string, // "": the loudspeakers
	kept:   [dynamic][2]i16,
	owed:   f64, // frames of sound the picture is ahead
}

@(private)
sound_output: SoundOutput

// Whether ZSE_SOUND turns the sound off
sound_off :: proc() -> bool {
	return os.get_env("ZSE_SOUND", context.temp_allocator) == "off"
}

// Begins to play what `fill` computes, called on a thread of its own some 10 ms of sound at a
// time (so it guards what it shares with the program), until close_sound. Without an output, or
// with the sound turned off, it is never called.
open_sound :: proc(fill: SoundFill, user: rawptr = nil) {
	s := &sound_output
	if s.on || sound_off() {
		return
	}
	s^ = {
		fill = fill,
		user = user,
		ctx  = context,
	}
	to := os.get_env("ZSE_SOUND", context.temp_allocator)
	if strings.has_suffix(to, ".wav") {
		s.path, s.on = strings.clone(to), true
		return
	}
	config := ma.device_config_init(.playback)
	config.playback.format, config.playback.channels = .f32, 2
	config.sampleRate, config.dataCallback, config.pUserData = SOUND_RATE, sound_asked, s
	if r := ma.device_init(nil, &config, &s.device); r != .SUCCESS {
		fmt.eprintln("No sound: no output device opened:", r)
		return
	}
	if r := ma.device_start(&s.device); r != .SUCCESS {
		fmt.eprintln("No sound: the output device did not start:", r)
		ma.device_uninit(&s.device)
		return
	}
	s.on = true
}

@(private = "file")
sound_asked :: proc "c" (device: ^ma.device, output, input: rawptr, count: u32) {
	s := (^SoundOutput)(device.pUserData)
	context = s.ctx
	out := mem.slice_ptr((^[2]f32)(output), int(count)) // (silent when it comes)
	s.fill(s.user, out)
	for &f in out {
		f = {clamp(f.x, -1, 1), clamp(f.y, -1, 1)}
	}
}

// A frame of sound in 16 bits
@(private)
sound_sample :: proc(f: [2]f32) -> [2]i16 {
	return {i16(clamp(f.x, -1, 1) * 32767), i16(clamp(f.y, -1, 1) * 32767)}
}

// Keeps the sound of a frame that took `seconds`, if it goes into a file (end_frame)
@(private)
keep_sound :: proc(seconds: f32) {
	s := &sound_output
	if !s.on || s.path == "" {
		return
	}
	s.owed += f64(seconds) * SOUND_RATE
	part: [256][2]f32
	for s.owed >= len(part) {
		s.owed -= len(part)
		part = {}
		s.fill(s.user, part[:])
		for f in part {
			append(&s.kept, sound_sample(f))
		}
	}
}

// Ends the sound: before what `fill` reads goes away, or else with close_context
close_sound :: proc() {
	s := &sound_output
	if !s.on {
		return
	}
	s.on = false
	if s.path == "" {
		ma.device_uninit(&s.device)
		return
	}
	WavHeader :: struct #packed {
		riff:             [4]u8,
		size:             u32,
		wave, format:     [4]u8,
		format_size:      u32,
		kind, channels:   u16,
		rate, per_second: u32,
		per_frame, bits:  u16,
		data:             [4]u8,
		bytes:            u32,
	}
	bytes := u32(len(s.kept) * size_of(s.kept[0]))
	header := WavHeader {
		riff        = "RIFF",
		size        = 36 + bytes,
		wave        = "WAVE",
		format      = "fmt ",
		format_size = 16,
		kind        = 1, // whole numbers
		channels    = 2,
		rate        = SOUND_RATE,
		per_second  = SOUND_RATE * 4,
		per_frame   = 4,
		bits        = 16,
		data        = "data",
		bytes       = bytes,
	}
	file := make([dynamic]u8, context.temp_allocator)
	append(&file, ..mem.ptr_to_bytes(&header))
	append(&file, ..mem.slice_to_bytes(s.kept[:]))
	if err := os.write_entire_file(s.path, file[:]); err != nil {
		fmt.eprintln("Sound not written:", s.path, err)
	}
	delete(s.kept)
	delete(s.path)
}
