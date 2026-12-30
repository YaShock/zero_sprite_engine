package engine

// What the engine asks of the GPU besides the renderer boundary (gfx.odin): look draws from
// instance records, GPU timestamps for the profiler, checking the GLSL library, and the
// engine's own image shaders. The Vulkan backend carries them out (vk_*.odin).

import "core:fmt"
import "core:os"
import "core:strings"
import stbi "vendor:stb/image"
import "vfx"

gpu_renderer :: proc() -> string {
	return vk_renderer()
}

// The user's cache directory (temporary memory)
@(private)
cache_base_dir :: proc() -> string {
	base := os.get_env("LOCALAPPDATA", context.temp_allocator)
	if base == "" {
		base = os.get_env("XDG_CACHE_HOME", context.temp_allocator)
	}
	if base == "" {
		base = fmt.tprintf("%s/.cache", os.get_env("HOME", context.temp_allocator))
	}
	return base
}

// Compiles the GLSL library every look shader starts with (vfx/glsl/*.glsl) on its own, so a
// mistake in it is reported once instead of breaking every look.
check_glsl_library :: proc() -> (ok: bool, log: string) {
	if _, log, ok = compile_spirv(vfx.VERTEX_SHADER_VK, .Vertex); !ok {
		return
	}
	if _, log, ok = compile_spirv(vfx.VERTEX_INSTANCED_SHADER_VK, .Vertex); !ok {
		return
	}
	for source in ([]string {
			vfx.library_test_source(),
			vfx.batched_source(vfx.library_test_source(), context.temp_allocator),
		}) {
		_, fragment, generated := vfx.vulkan_sources(source, context.temp_allocator)
		if !generated {
			return false, "the library's test shader is not a look shader of this build"
		}
		if _, log, ok = compile_spirv(fragment, .Fragment); !ok {
			return
		}
	}
	return true, ""
}

// Writes RGBA pixels as an opaque PNG; `bottom_up` rows (GL's) are flipped
@(private)
write_png_rows :: proc(path: string, pixels: []u8, w, h: int, bottom_up: bool) {
	out := make([]u8, w * h * 4, context.temp_allocator)
	row := w * 4
	for y in 0 ..< h {
		from := (h - 1 - y) if bottom_up else y
		copy(out[y * row:][:row], pixels[from * row:][:row])
	}
	for i := 3; i < len(out); i += 4 {
		out[i] = 255
	}
	if stbi.write_png(
		   strings.clone_to_cstring(path, context.temp_allocator),
		   i32(w),
		   i32(h),
		   4,
		   raw_data(out),
		   i32(row),
	   ) ==
	   0 {
		fmt.eprintln("screenshot: could not write", path)
	}
}

// A separable Gaussian blur of a texture along u_step (one texel across or down) over ±4
// texels, its weights (u_weights, worked out once per pass in soften_image) by sigma. The image holds premultiplied color, so it is
// averaged as it is.
@(private)
SOFTEN_SHADER :: `#version 330
in vec2 fragTexCoord;
out vec4 finalColor;
uniform sampler2D texture0;
uniform vec2 u_step;
uniform float u_weights[5]; // for offsets 0..4 (the same on both sides), adding up to 1
void main() {
	vec4 sum = texture(texture0, fragTexCoord) * u_weights[0];
	for (int i = 1; i <= 4; i++) {
		sum += (texture(texture0, fragTexCoord + u_step * float(i)) + texture(texture0, fragTexCoord - u_step * float(i))) * u_weights[i];
	}
	finalColor = sum;
}
`

// Keeps what is brighter than u_threshold of a copy of the screen, shrinking it: four
// bilinear reads u_step apart (half the small pixel each way) each average 2 × 2 screen
// pixels, together the 4 × 4 under a small pixel at divisor 4
@(private)
BLOOM_SHADER :: `#version 330
in vec2 fragTexCoord;
out vec4 finalColor;
uniform sampler2D texture0;
uniform vec2 u_step;
uniform float u_threshold;
void main() {
	vec3 sum = vec3(0.0);
	for (int i = 0; i < 4; i++) {
		vec2 o = vec2(float(i & 1), float(i >> 1)) * 2.0 - 1.0;
		sum += max(texture(texture0, fragTexCoord + o * u_step).rgb - u_threshold, 0.0);
	}
	finalColor = vec4(sum / (4.0 * (1.0 - u_threshold)), 1.0);
}
`

// Linear light to display values, the copy of the screen drawn so far laid back over it
// (set_layer_tone_map): exposure (u_exposure), a soft shoulder instead of clipping at 1
// (1 - e^(-x)), then the display's gamma (1 / 2.2)
@(private)
TONE_MAP_SHADER :: `#version 330
in vec2 fragTexCoord;
out vec4 finalColor;
uniform sampler2D texture0;
uniform float u_exposure;
void main() {
	vec3 x = max(texture(texture0, fragTexCoord).rgb, 0.0);
	finalColor = vec4(pow(1.0 - exp(-x * u_exposure), vec3(1.0 / 2.2)), 1.0);
}
`

// Instance records of look draws (see vfx/glsl/vertex.glsl), in a uniform buffer: each draw
// call binds a 64 KB window of it as its shader's `Instances` block, starting at its first
// record: a call of one instance reads its parameters at constant indices, as cheaply as
// uniforms, and a batched call (the shader's batched variant) at its instance's offset,
// which costs some drivers a memory load per parameter (see vfx.batched_source). All records of
// a draw list are uploaded at once (vk_upload_instances), into the frame's ring.
INSTANCE_VEC4S :: 4096 // vec4s in the Instances block (64 KB, see vfx/glsl/header.glsl)

@(private)
Instances :: struct {
	align: int, // the GPU's minUniformBufferOffsetAlignment in vec4s: where a draw call's records may start
}

@(private)
instances: Instances

@(private)
upload_instances :: proc(records: [][4]f32) {
	vk_upload_instances(records)
}

// Issues a draw call of a look shader (see DrawCall) from the records last uploaded, with
// the uniforms and textures every look reads. Anything the 2D batch holds must have been
// flushed before.
@(private)
draw_instances :: proc(entry: ^ShaderEntry, program: ^LookProgram, call: DrawCall) {
	vk_draw_instances(entry, program, call)
}

// GPU timestamps: one pool of queries per frame in flight, read back a few frames later so
// the CPU never waits on the GPU.
@(private)
GPU_FRAMES_IN_FLIGHT :: 4

@(private)
GpuStamp :: struct {
	query:  u32, // its index in the frame's query pool
	shader: int, // whose draw ended at this stamp; -1 for anything else
	pixels: f32, // screen pixels covered by that draw
}

@(private)
GpuFrame :: struct {
	stamps: [dynamic]GpuStamp,
}

@(private)
GpuTimer :: struct {
	frames: [GPU_FRAMES_IN_FLIGHT]GpuFrame,
	frame:  int, // monotonically increasing frame counter
	active: bool, // stamping this frame
	dirty:  bool, // the 2D batch holds draws that no stamp accounts for yet
}

@(private)
gpu_timer: GpuTimer

@(private)
gpu_current :: proc() -> ^GpuFrame {
	return &gpu_timer.frames[gpu_timer.frame % GPU_FRAMES_IN_FLIGHT]
}

// Records a timestamp once everything submitted so far has been flushed to the GPU.
@(private)
gpu_stamp :: proc(shader: int, pixels: f32) {
	if !gpu_timer.active {
		return
	}
	f := gpu_current()
	i := len(f.stamps)
	// The query is the stamp's index in the frame's pool
	if vk_stamp(i) {
		append(&f.stamps, GpuStamp{u32(i), shader, pixels})
	}
	gpu_timer.dirty = false
}

// Attributes whatever the 2D batch drew since the last stamp (text, primitives) to "other".
@(private)
gpu_stamp_pending :: proc() {
	if gpu_timer.active && gpu_timer.dirty {
		gpu_stamp(-1, 0)
	}
}

@(private)
gpu_begin_frame :: proc(active: bool) {
	gpu_timer.frame += 1
	clear(&gpu_current().stamps)
	gpu_timer.active = active
	if active {
		vk_reset_stamps()
	}
	gpu_timer.dirty = false
	gpu_stamp(-1, 0)
}

@(private)
gpu_end_frame :: proc() {
	gpu_timer.dirty = true
	gpu_stamp_pending()
	gpu_timer.active = false
}

// The oldest frame in flight, if the GPU has finished it: nanoseconds between consecutive
// stamps, attributed to the stamp that closes each interval.
@(private)
gpu_read_finished :: proc() -> (stamps: []GpuStamp, durations: []u64, ok: bool) {
	if gpu_timer.frame < GPU_FRAMES_IN_FLIGHT {
		return
	}
	f := &gpu_timer.frames[(gpu_timer.frame + 1) % GPU_FRAMES_IN_FLIGHT]
	if len(f.stamps) < 2 {
		return
	}
	times := make([]u64, len(f.stamps), context.temp_allocator)
	if !vk_read_stamps(gpu_timer.frame + 1, times) {
		return
	}
	durations = make([]u64, len(f.stamps), context.temp_allocator)
	for i in 1 ..< len(times) {
		durations[i] = times[i] - times[i - 1]
	}
	stamps = f.stamps[:]
	clear(&f.stamps)
	return stamps, durations, true
}
