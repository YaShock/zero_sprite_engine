// The distance from q to the nearest object of the 3D scene (engine.set_scene_3d,
// vfx.scene_shape), written for each scene shape a look evaluates (codegen.odin's
// emit_scene): the generator replaces SCENE with the shape's number, and SCENE_PARAMS and
// SCENE_ARGS with the parameters of the object's function besides the point and the record
// (the parts of it that depend on neither). object_SCENE(q, o) is one object's distance,
// its record starting at scene_value(o).
//
// The scene's values (scene_value, scene_vec4): a header of 12 (the grid's origin xyz and
// cell size, its cells along x, y, z and the margin, the object count, the record length,
// where the objects start and the values per object), then per cell of the grid its first
// entry and count in the index list (in a cell that lists nothing, the first is instead 1 +
// the rings of cells around it that list nothing either), the index list (each entry an
// object's number), and per object, from a multiple of 4, its bounding sphere (center,
// radius) and record (from the next multiple of 4). Objects numbered skip.x to skip.y are
// left out (-1: none).
// An object is listed in every cell its sphere grown by the margin overlaps, so no object
// left out of a point's cell is nearer than the margin plus the distance to the cell's walls
// and the empty rings of cells around it (or to the grid, outside it): the distance is
// capped there, and is a true lower bound everywhere (sphere tracing never passes a
// surface), which grows with the empty space around. Objects whose sphere lies farther than
// the nearest distance so far are skipped.
float scene_SCENE(vec3 q, ivec2 skip SCENE_PARAMS) {
	vec4 h0 = scene_vec4(0);
	vec4 h1 = scene_vec4(4);
	vec4 h2 = scene_vec4(8);
	vec3 origin = h0.xyz;
	float cell = h0.w;
	ivec3 dims = ivec3(h1.xyz);
	float margin = h1.w;
	vec3 g = (q - origin) / cell;
	vec3 outside = max(max(-g, g - vec3(dims)), 0.0);
	if (dims.x == 0 || any(greaterThan(outside, vec3(0.0)))) {
		return margin + length(outside) * cell;
	}
	ivec3 c = min(ivec3(g), dims - 1);
	vec3 f = clamp(g - vec3(c), 0.0, 1.0);
	vec3 walls = min(f, 1.0 - f);
	int at = 12 + 2 * (c.x + dims.x * (c.y + dims.y * c.z));
	vec4 pair = scene_vec4(at & ~3);
	vec2 entries = (at & 2) != 0 ? pair.zw : pair.xy;
	int first = int(entries.x);
	int count = int(entries.y);
	float rings = count == 0 ? entries.x - 1.0 : 0.0;
	float d = margin + (rings + min(walls.x, min(walls.y, walls.z))) * cell;
	for (int i = 0; i < count; i++) {
		int k = int(scene_value(first + i));
		if (k >= skip.x && k <= skip.y) continue;
		int o = int(h2.z) + k * int(h2.w);
		vec4 sphere = scene_vec4(o);
		if (length(q - sphere.xyz) - sphere.w >= d) continue;
		d = min(d, object_SCENE(q, o + 4 SCENE_ARGS));
	}
	return d;
}
