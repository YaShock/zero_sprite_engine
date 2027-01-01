package engine

// Films: a picture a program's passes write (an Image, as show_picture takes) as an mp4, 60
// frames a second at the picture's size, encoded by ffmpeg (on the PATH, or where ZSE_FFMPEG
// says) on the processor's spare cores, so that no encoder of one GPU's maker is needed.
//
//   start_film     begins videos/<title>-<UTC time>.mp4
//   film_frame     every frame, once the picture is done and before anything that should stay
//                  off the film
//   film_sound     the same frame's sound, if the film has any
//   stop_film      ends it (so does close_context)
//
// While a film is made, every frame drawn is one of its frames: scene time goes on by 1/60 s a
// frame (set_fixed_step) and begin_frame waits for the frame's time, so the film never skips or
// doubles one. Where a frame takes longer than that the program runs slower instead, which the
// film doesn't show.
//
// The GPU turns the picture into NV12 (FILM_SHADER: 1.5 bytes a pixel, not 4) and copies it to
// memory the CPU reads; a thread feeds ffmpeg. The sound goes into a file of its own beside the
// film's (.pcm; the picture's is .part.mp4), since ffmpeg takes one stream alone from a pipe;
// once both are whole, ffmpeg joins them on a thread, the picture as it is, and both parts go.

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import vk "vendor:vulkan"

FILM_RATE :: 60 // frames a second
FILM_SOUND :: SOUND_RATE / FILM_RATE // frames of sound with each

@(private = "file")
FILM_QUALITY :: 16 // x264's crf: lower is better and larger
@(private = "file")
FILM_SPEED :: "veryfast" // x264's preset
@(private = "file")
SLOTS :: 8 // frames on their way to ffmpeg

@(private)
Film :: struct {
	on:          bool,
	frames:      int,
	path:        string,
	step_before: f32, // the program's own fixed step
	next_at:     f64, // when the next frame is due (get_time)
	size:        [2]u32,
	// The GPU's part
	source:      ^Image, // what `program` reads
	program:     GpuProgram, // FILM_SHADER
	converted:   Buffer, // the frame's bytes, on the GPU
	slots:       [SLOTS]Buffer, // and where the CPU reads them
	copied:      [FRAMES_IN_FLIGHT]bool, // a frame slot's copy still to be handed on
	// The feeding thread's
	feeder:      ^thread.Thread,
	free, full:  sync.Sema, // slots
	length:      int, // the film's frames, once it is over (-1: not yet)
	failed:      bool,
	feed:        ^os.File,
	// ffmpeg
	encoder:     string,
	encoding:    os.Process,
	sound:       ^os.File, // nil: none
	joining:     ^thread.Thread, // the last film's sound and picture (join_film)
}

@(private)
film: Film

// Begins a film of `picture`, whose size it takes, named after `title`. Returns "", or what is
// wrong.
start_film :: proc(picture: ^Image, title: string) -> (problem: string) {
	if film.on {
		return ""
	}
	finish_film()
	film = {
		size        = {picture.extent.width &~ 3, picture.extent.height &~ 1}, // (as FILM_SHADER needs it)
		length      = -1,
		step_before = engine.fixed_dt,
	}
	take, feed, pipe_err := film_pipe()
	if pipe_err != nil {
		return "No pipe to ffmpeg"
	}
	os.make_directory("videos")
	now := time.now()
	year, month, day := time.date(now)
	hour, minute, second := time.clock(now)
	film.path = fmt.aprintf(
		"videos/%s-%04d%02d%02d-%02d%02d%02d.mp4",
		title,
		year,
		int(month),
		day,
		hour,
		minute,
		second,
	)
	film.encoder = os.get_env("ZSE_FFMPEG", context.allocator)
	if film.encoder == "" {
		film.encoder = strings.clone("ffmpeg")
	}
	COLORS :: "-color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709"
	options := fmt.tprintf(
		"-loglevel error -y -f rawvideo -pixel_format nv12 -video_size %dx%d -framerate %d " +
		COLORS +
		" -i - -c:v libx264 -preset %s -crf %d " +
		COLORS,
		film.size.x,
		film.size.y,
		FILM_RATE,
		FILM_SPEED,
		FILM_QUALITY,
	)
	command := make([dynamic]string, context.temp_allocator)
	append(&command, film.encoder)
	append(&command, ..strings.fields(options, context.temp_allocator))
	append(&command, fmt.tprintf("%s.part.mp4", film.path))
	encoding, start_err := os.process_start(
		{command = command[:], stdin = take, stderr = os.stderr},
	)
	os.close(take)
	if start_err != nil {
		os.close(feed)
		delete(film.path)
		delete(film.encoder)
		return "Filming needs ffmpeg on the PATH (or its path in ZSE_FFMPEG)"
	}
	film.feed, film.encoding = feed, encoding
	if file, err := os.create(fmt.tprintf("%s.pcm", film.path)); err == nil {
		film.sound = file
	}
	bytes := int(film.size.x * film.size.y) * 3 / 2
	film.converted = buffer_create(bytes, {.STORAGE_BUFFER, .TRANSFER_SRC})
	for &slot in film.slots {
		slot = buffer_create(bytes, {.TRANSFER_DST}, host = true, cached = true)
	}
	sync.sema_post(&film.free, SLOTS)
	film.feeder = thread.create_and_start(feed_film)
	film.on, film.next_at = true, get_time()
	set_fixed_step(1.0 / FILM_RATE)
	return ""
}

// Whether a film is being made
filming :: proc() -> bool {
	return film.on
}

// How long the film being made is so far
film_seconds :: proc() -> f32 {
	return f32(film.frames) / FILM_RATE
}

// Whether the film being made can't go on (ffmpeg ended): stop it then
film_failed :: proc() -> bool {
	return film.on && sync.atomic_load(&film.failed)
}

// Hands the slots that are full to ffmpeg, in order
@(private = "file")
feed_film :: proc() {
	for i := 0;; i += 1 {
		sync.sema_wait(&film.full)
		if length := sync.atomic_load(&film.length); length >= 0 && i >= length {
			return
		}
		slot := &film.slots[i % SLOTS]
		data := ([^]byte)(slot.mapped)[:slot.size]
		for len(data) > 0 && !sync.atomic_load(&film.failed) {
			n, err := os.write(film.feed, data)
			if err != nil || n <= 0 {
				sync.atomic_store(&film.failed, true)
			} else {
				data = data[n:]
			}
		}
		sync.sema_post(&film.free)
	}
}

// Waits for the next film frame's time (begin_frame)
@(private)
pace_film :: proc() {
	if !film.on {
		return
	}
	now := get_time()
	if wait := film.next_at - now; wait > 0 {
		precise_sleep(time.Duration(wait * f64(time.Second)))
	}
	film.next_at = max(film.next_at, now) + 1.0 / FILM_RATE
}

// The film's next frame: `picture` as the passes recorded so far leave it
film_frame :: proc(picture: ^Image) {
	if !film.on {
		return
	}
	if film.source != picture { 	// (the first frame, or another picture of the same size)
		if film.source != nil {
			wait_idle()
			program_destroy(&film.program)
		}
		film.source = picture
		film.program = film_program(picture, &film.converted)
	}
	slot := frame_slot()
	if film.copied[slot] {
		sync.sema_post(&film.full) // (begin_frame waited for this frame slot's last frame)
	}
	film.copied[slot] = true
	sync.sema_wait(&film.free) // (ffmpeg is behind: the program waits for it)
	size, cmd := film.size, frame_commands()
	// The last frame's copy is done with the bytes
	memory_barrier(cmd, {.COPY}, {.TRANSFER_READ}, {.COMPUTE_SHADER}, {.SHADER_STORAGE_WRITE})
	compute_run(&film.program, size.x / 4, size.y / 2, &size)
	memory_barrier(cmd, {.COMPUTE_SHADER}, {.SHADER_STORAGE_WRITE}, {.COPY}, {.TRANSFER_READ})
	region := vk.BufferCopy {
		size = vk.DeviceSize(film.converted.size),
	}
	to := film.slots[film.frames % SLOTS].buffer
	vk.CmdCopyBuffer(cmd, film.converted.buffer, to, 1, &region)
	memory_barrier(cmd, {.COPY}, {.TRANSFER_WRITE}, {.HOST}, {.HOST_READ})
	gpu_pass("film copy")
	film.frames += 1
}

// The sound of the film's next frame: FILM_SOUND frames of left and right, -1 to 1
film_sound :: proc(frames: [][2]f32) {
	if !film.on || film.sound == nil {
		return
	}
	assert(len(frames) == FILM_SOUND)
	samples: [FILM_SOUND][2]i16
	for f, i in frames {
		samples[i] = sound_sample(f)
	}
	if _, err := os.write(film.sound, mem.slice_to_bytes(samples[:])); err != nil {
		// A full disk: the film goes on without
		os.close(film.sound)
		film.sound = nil
	}
}

// Ends the film and returns what to say of it; its file is whole a moment later
stop_film :: proc() -> string {
	if !film.on {
		return ""
	}
	wait_idle()
	for copied in film.copied {
		if copied {
			sync.sema_post(&film.full)
		}
	}
	sync.atomic_store(&film.length, film.frames)
	sync.sema_post(&film.full)
	thread.join(film.feeder)
	thread.destroy(film.feeder)
	os.close(film.feed)
	if film.source != nil {
		program_destroy(&film.program)
	}
	buffer_destroy(&film.converted)
	for &slot in film.slots {
		buffer_destroy(&slot)
	}
	film.on = false
	set_fixed_step(film.step_before)
	said := fmt.tprintf("Saved %s, %.1f s", film.path, film_seconds())
	if film.failed {
		said = fmt.tprintf("FILMING FAILED: %s", film.path)
	}
	if film.sound != nil {
		os.close(film.sound)
	}
	join := new(FilmJoin)
	join^ = {film.path, film.encoder, film.encoding, film.sound != nil}
	film.joining = thread.create_and_start_with_poly_data(join, join_film)
	return said
}

// Waits until the last film's file is whole (close_context, and before the next film)
@(private)
finish_film :: proc() {
	if film.joining == nil {
		return
	}
	thread.join(film.joining)
	thread.destroy(film.joining)
	film.joining = nil
}

// What is left to do for a film that is over; the strings are its own
@(private = "file")
FilmJoin :: struct {
	path, encoder: string,
	encoding:      os.Process,
	sound:         bool,
}

@(private = "file")
join_film :: proc(join: ^FilmJoin) {
	defer {
		delete(join.path)
		delete(join.encoder)
		free(join)
	}
	picture, sound := fmt.tprintf("%s.part.mp4", join.path), fmt.tprintf("%s.pcm", join.path)
	_, _ = os.process_wait(join.encoding)
	joined := false
	if join.sound {
		command := make([dynamic]string, context.temp_allocator)
		append(&command, join.encoder, "-loglevel", "error", "-y", "-i", picture)
		append(&command, "-f", "s16le", "-ar", fmt.tprint(SOUND_RATE), "-ac", "2", "-i", sound)
		append(&command, "-map", "0:v", "-map", "1:a", "-c:v", "copy", "-c:a", "aac")
		append(&command, "-b:a", "192k", "-movflags", "+faststart", join.path)
		process, err := os.process_start({command = command[:], stderr = os.stderr})
		if err == nil {
			state, wait_err := os.process_wait(process)
			joined = wait_err == nil && state.exit_code == 0
		}
	}
	if joined {
		os.remove(picture)
	} else { 	// the picture alone is a film too
		os.remove(join.path)
		os.rename(picture, join.path)
	}
	os.remove(sound)
}

@(private = "file")
film_program :: proc(picture: ^Image, bytes: ^Buffer) -> GpuProgram {
	spirv, err, ok := compile_spirv(FILM_SHADER, .Compute)
	if !ok {
		fmt.panicf("the film shader doesn't compile:\n%s", err)
	}
	return compute_create("film", mem.slice_to_bytes(spirv), []Binding{picture, bytes}, 8)
}

// The picture as video wants it: NV12, a byte of light a pixel, then two of color for each 2 × 2
// of them; BT.709, 16 to 235. An invocation does 4 × 2 pixels, so every word it writes is its own.
@(private)
FILM_SHADER :: `#version 450
layout(local_size_x = 8, local_size_y = 8) in;
layout(push_constant) uniform Push { uvec2 size; }; // a multiple of 4 wide, even high
layout(binding = 0, rgba8) uniform readonly image2D picture;
layout(binding = 1, std430) writeonly buffer Bytes { uint bytes[]; };

void main() {
	uvec2 id = gl_GlobalInvocationID.xy;
	uvec2 at = id * uvec2(4, 2);
	if (any(greaterThanEqual(at, size))) return;
	uint light[2] = uint[2](0u, 0u), color = 0u, row = size.x / 4u;
	for (uint side = 0u; side < 2u; side++) {
		vec3 sum = vec3(0.0);
		for (uint k = 0u; k < 4u; k++) {
			uvec2 q = uvec2(side * 2u + (k & 1u), k >> 1u);
			vec3 c = clamp(imageLoad(picture, ivec2(at + q)).rgb, 0.0, 1.0);
			sum += c;
			light[q.y] |= uint(16.5 + 219.0 * dot(c, vec3(0.2126, 0.7152, 0.0722))) << (8u * q.x);
		}
		sum *= 0.25;
		float y = dot(sum, vec3(0.2126, 0.7152, 0.0722));
		uint blue = uint(128.5 + 224.0 * (sum.b - y) / 1.8556);
		uint red = uint(128.5 + 224.0 * (sum.r - y) / 1.5748);
		color |= (blue | red << 8u) << (16u * side);
	}
	bytes[at.y * row + id.x] = light[0];
	bytes[(at.y + 1u) * row + id.x] = light[1];
	bytes[(size.y + id.y) * row + id.x] = color;
}
`
