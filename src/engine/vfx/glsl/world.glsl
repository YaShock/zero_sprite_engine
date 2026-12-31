// What the prelude reads, for looks compiled as the 3D world's materials (vfx.world_source):
// in place of header.glsl, Slang after `import glsl;`, in a compute shader of the world's
// (src/world/shaders/scene_faces_look.slang). A world material's look is a function of the
// point on a face; the caller sets the values below before calling look_color. There is no
// screen, camera, layer or light here: what reads them sees zeros (world_function turns down
// the looks that would need them). The includer defines LOOK_BLOCK(i), the material's vec4
// number i (its slots), before this.

static float u_time = 0.0;   // the world's time (s)
static float u_px = 1.0;     // look units across the pixel's footprint on the face
static float px_scale = 1.0; // (vfx.surface: the pixel size of the look it calls)
#define LOOK_PX (u_px * px_scale)
static float u_age = 0.0;
static float u_rot = 0.0;
static vec2 u_size = vec2(160.0); // the look script's size
static vec2 u_extent = vec2(160.0);
static vec2 u_origin = vec2(0.0);

static const int MAX_LIGHTS = 8;
static const int u_light_count = 0;
static const vec4 u_light_pos[MAX_LIGHTS] = { vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0) };
static const vec4 u_light_color[MAX_LIGHTS] = { vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0), vec4(0.0) };
static const vec3 u_ambient = vec3(0.0);
static const int MAX_CAMERAS = 4;
static vec4 u_cameras[MAX_CAMERAS * 4];
static vec4 u_previous_cameras[MAX_CAMERAS * 4];
static const int u_camera = 0;
static const vec4 u_frame = vec4(0.0);
static const int u_samples = 1;
static const int u_premultiplied = 0;
static const int u_hard = 0;
static const int MAX_LIGHTS_3D = 32;
static vec4 u_lights3d[MAX_LIGHTS_3D * 2];
static int look_sample_mask[1];

// Parameter slots from the material's blocks; no derivatives in a compute shader, no textures
#define u_p(i) LOOK_BLOCK(i)
#define gl_SampleMask look_sample_mask
#define dFdxFine(x) ((x) * 0.0)
#define dFdyFine(x) ((x) * 0.0)
#define texelFetch(s, c, l) vec4(0.0)
float scene_value(int i) {
	return 0.0;
}
vec4 scene_vec4(int i) {
	return vec4(0.0);
}
