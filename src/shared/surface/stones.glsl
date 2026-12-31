// Stone masonry on a wall (2026-12-20, Shapeshifter pass 3: the user's "a proper, 3D looking stone
// pieces bump map" for House2's grey ground floor): roughly coursed rubble, stones of varied sizes
// in lime mortar, each its own rounded lump, lit by its own bumps and shadowing its neighbours at a
// low sun. Needs surface.glsl. Its numbers are a material's "stones" block (stones.json; stones.odin
// packs them into the Stones struct below).
//
// In the wall's plane, anchored to the world (x along the face's right, y its up: faces of one
// plane line up across shapes, and the courses keep their height round the corners). The caller
// takes x from stones_x: per face direction an offset (unwrap) runs the texture on round a
// volume's corners, so a stone at a corner is one stone on both faces, and on a rounded corner's
// facets the two faces' x are blended by the normal (the house fitter works the offsets out from
// the footprint; 0 = plain world anchoring):
//   courses  rows course.x high ± course.y (a share, under 0.3); in each row stones course.z long ± course.w
//   cells    the stones are the cells of a Voronoi diagram of points jittered within that brick-like
//            grid (along by course.w, up and down by mortar.w): irregular outlines that still keep to their rows
//   mortar   joint.x wide between the cells, sunk to joint.y below the stones' edges; its albedo
//            is mortar.rgb (linear)
//   protrude each stone stands out of the wall by its own amount, 0..joint.w (uneven: bigger ones
//            shadow the rest at a low sun)
//   lumps    each stone rises to relief.x at its middle over relief.y from its edge (rounded
//            arrises), its face rough (relief.z high, relief.w across; two octaves)
//   colour   each stone's brightness (± tone.x), warm/cool shift (± tone.y), a fine speckle (± tone.z),
//            darker towards the mortar (tone.w: dirt and occlusion)
//   shadow   march joint.z steps from the point towards the sun through the height field: the
//            stones' shadows on the mortar and on each other (sun_shade, as shingles.glsl)
//   rough    stone roughness rough.x, mortar rough.y
// Far away every detail fades out (surf_keep) into the mean of stone and mortar.

struct Stones {
	vec4 course; // row height (m), its variation (± share), stone length (m), its variation (± share)
	vec4 joint;  // mortar width (m), mortar depth below the stones' edges (m), shadow steps, protrusion (m: each stone stands out 0..this more)
	vec4 relief; // stone crown height (m), rounding width (m), face roughness height (m), its size (m)
	vec4 tone;   // brightness ±, warm/cool ±, speckle ±, edge darkness (×)
	vec4 mortar; // mortar albedo (linear rgb), up/down jitter (0..1 of a row)
	vec4 rough;  // stone roughness, mortar roughness, 0, 0
	vec4 unwrap; // x offsets (m) of the faces facing +x, -x, +z, -z (stones_unwrap)
};

// The texture's x at p (world) on a face with outward normal n: along the face's right (as
// surf_face_frame's: facing ±x it is (0, 0, ∓1), facing ±z (±1, 0, 0)) plus that direction's
// unwrap; between the two (a rounded corner's facets) both faces' x, blended by the normal
float stones_x(Stones k, vec3 p, vec3 n) {
	float xa = (n.x >= 0.0) ? -p.z + k.unwrap.x : p.z + k.unwrap.y;
	float xb = (n.z >= 0.0) ? p.x + k.unwrap.z : -p.x + k.unwrap.w;
	float a = n.x * n.x, b = n.z * n.z;
	return a + b > 1e-6 ? (a * xa + b * xb) / (a + b) : xb;
}

// The row of height y: its index, bottom and height (rows of varied height, from a hash per row
// band of the mean height; a row's height is mean × (1 ± var))
void stones_row(Stones k, float y, out float row, out float y0, out float rh) {
	float m = k.course.x;
	row = floor(y / m);
	// each band of the mean height splits at a moved boundary: rows stay in order
	float lo = row * m, hi = lo + m;
	float b0 = lo + m * k.course.y * (surf_lattice(vec2(row, 0.0), 11.0));
	float b1 = hi + m * k.course.y * (surf_lattice(vec2(row + 1.0, 0.0), 11.0));
	if (y < b0) { row -= 1.0; hi = lo; lo -= m; b1 = b0; b0 = lo + m * k.course.y * surf_lattice(vec2(row, 0.0), 11.0); }
	else if (y >= b1) { row += 1.0; lo = hi; b0 = b1; b1 = lo + m + m * k.course.y * surf_lattice(vec2(row + 1.0, 0.0), 11.0); }
	y0 = b0; rh = b1 - b0;
}

// A random state from a stone's id (its column and row)
uint stones_state(vec2 id) {
	return surf_hash(uint(int(id.x) + 65536) * 0x9e3779b1u ^ uint(int(id.y) + 65536) * 0x85ebca77u ^ 0x5bd1e995u);
}

// The stones' points round xw (the wall's plane, the outlines' wander in): in its row and the two
// next to it, the three nearest along it, in the space scaled by the stone's length and the row's
// height (2026-12-20, NME's port: found once a pixel, all the height's taps use them)
void stones_points(Stones k, vec2 xw, out vec2 pts[9], out vec2 cid[9]) {
	float row, y0, rh;
	stones_row(k, xw.y, row, y0, rh);
	vec2 S = vec2(k.course.z, k.course.x);
	for (int dr = -1; dr <= 1; dr++) {
		float r = row + float(dr), ry0, rrh;
		stones_row(k, y0 + 0.5 * rh + float(dr) * k.course.x, r, ry0, rrh);
		float len = k.course.z;
		float shift = 0.5 * len * fract(r * 0.618);
		float c = floor((xw.x - shift) / len);
		for (int dc = -1; dc <= 1; dc++) {
			int n = (dr + 1) * 3 + dc + 1;
			float ci = c + float(dc);
			// the point: jittered along the row (course.w: the stones' lengths vary) and a little up/down
			float jl = surf_lattice(vec2(ci, r), 3.0), jy = surf_lattice(vec2(ci, r), 5.0);
			pts[n] = vec2(shift + (ci + 0.5) * len + 0.5 * len * k.course.w * jl, ry0 + rrh * (0.5 + 0.25 * k.mortar.w * jy)) / S;
			cid[n] = vec2(ci, r);
		}
	}
}

// The outlines wander a little (worn, roughly dressed stones): x moved by a smooth noise
vec2 stones_wander(Stones k, vec2 x) {
	return x + 0.12 * k.course.x * vec2(surf_noise(x / (0.6 * k.course.x), 31.0), surf_noise(x / (0.6 * k.course.x), 37.0));
}

// The height (m) at x (the wall's plane) among the points pts (stones_points), the stone's id, and
// its edge distance (m; 0 in the mortar)
float stones_height_at(Stones k, vec2 x, vec2 pts[9], vec2 cid[9], float fp, out vec3 id, out float edge) {
	vec2 xw = stones_wander(k, x);
	// a Voronoi diagram in a space scaled by the stone's length and the row's height (S): its cells
	// are long; the edge distances are exact in metres (a bisector's distance over |dir / S|)
	vec2 S = vec2(k.course.z, k.course.x);
	float best = 1e9;
	vec2 bp = pts[0], bid = cid[0]; // the nearest (no index into the arrays: they stay in registers)
	for (int n = 0; n < 9; n++) {
		vec2 dlt = xw / S - pts[n];
		float dd = dot(dlt, dlt);
		if (dd < best) { best = dd; bp = pts[n]; bid = cid[n]; }
	}
	// the edge distance: a smooth minimum over the bisectors with every other point (no creases
	// where two bisectors meet, as a plain nearest-two distance gives; the nearest itself: no length)
	float hw = 0.5 * k.joint.x;
	float sm = max(0.25 * k.relief.y, 1e-4), acc = 0.0, emin = 1e9;
	for (int n = 0; n < 9; n++) {
		vec2 dir = pts[n] - bp;
		float l = length(dir);
		if (l < 1e-5) continue;
		dir /= l;
		float e = dot(0.5 * (bp + pts[n]) - xw / S, dir) / length(dir / S);
		emin = min(emin, e);
		acc += exp(-max(e, 0.0) / sm);
	}
	float e = min(emin, -sm * log(max(acc, 1e-30)));
	id = vec3(bid, 0.0);
	edge = max(e - hw, 0.0);
	// the lump: up from the edge over the rounding width, flat-ish on top, rough
	float t = clamp(edge / max(k.relief.y, 1e-4), 0.0, 1.0);
	float crown = k.relief.x * (1.0 - (1.0 - t) * (1.0 - t));
	float salt = fract(id.x * 0.137 + id.y * 0.731) * 50.0;
	float rough = k.relief.z * (surf_noise(x / k.relief.w, salt) + 0.5 * surf_noise(x / (0.4 * k.relief.w), salt + 7.0)) * surf_keep(k.relief.w, fp);
	// each stone a little tilted out of the wall (its own face)
	vec2 tilt = 0.08 * vec2(surf_lattice(id.xy, 13.0), surf_lattice(id.xy, 19.0));
	uint hs0 = stones_state(id.xy);
	float lift = k.joint.w * surf_next(hs0);
	float h = lift * smoothstep(0.0, 1.0, t) + crown + (rough + dot(x - bp * S, tilt) * 0.5) * t;
	// the mortar: sunk, lumpy; its edge soft over a pixel
	float aa = max(fp, 1e-4);
	float m = 1.0 - smoothstep(hw - 0.5 * aa, hw + 0.5 * aa, e);
	float mo = -k.joint.y + 0.3 * k.joint.y * surf_noise(x / 0.02, 41.0) * surf_keep(0.02, fp);
	return mix(h, mo, m);
}

// The height at x on its own (its points found there)
float stones_height(Stones k, vec2 x, float fp, out vec3 id, out float edge) {
	vec2 pts[9], cid[9];
	stones_points(k, stones_wander(k, x), pts, cid);
	return stones_height_at(k, x, pts, cid, fp, id, edge);
}

// x: the point in the wall's plane (m: stones_x, and up the face); sun_f: the sun in the face's frame
// (right, up, normal)
Surface stones_surface(Stones k, vec3 base, vec2 x, vec3 sun_f, float fp, out float sun_shade) {
	sun_shade = 1.0;
	Surface s;
	float keep = surf_keep(k.course.x * 0.5, fp);
	vec3 mortar = k.mortar.rgb;
	if (keep <= 0.0) {
		float share = clamp(k.joint.x * (1.0 / k.course.x + 1.0 / k.course.z), 0.0, 1.0);
		s.albedo = mix(base, mortar, share);
		s.roughness = mix(k.rough.x, k.rough.y, share);
		s.slope = vec2(0.0);
		return s;
	}
	vec3 id; float edge;
	vec2 pts[9], cid[9];
	stones_points(k, stones_wander(k, x), pts, cid);
	float h = stones_height_at(k, x, pts, cid, fp, id, edge);
	// the slope by differences over a little more than a pixel (the bump stays smooth when small)
	float e = max(0.6 * fp, 0.002);
	vec3 i2; float e2;
	float hx = stones_height_at(k, x + vec2(e, 0.0), pts, cid, fp, i2, e2), hy = stones_height_at(k, x + vec2(0.0, e), pts, cid, fp, i2, e2);
	vec2 slope = vec2(hx - h, hy - h) / e;
	float in_mortar = 1.0 - smoothstep(0.0, max(fp, 1e-4), edge);
	// the stone's colour
	uint hh = surf_hash(uint(int(id.x) + 65536) * 0x9e3779b1u ^ uint(int(id.y) + 65536) * 0x85ebca77u);
	float br = 1.0 + k.tone.x * (surf_next(hh) * 2.0 - 1.0);
	float wc = k.tone.y * (surf_next(hh) * 2.0 - 1.0);
	vec3 stone = base * br * vec3(1.0 + wc, 1.0, 1.0 - wc);
	stone *= 1.0 + k.tone.z * surf_noise(x / 0.004, 9.0) * surf_keep(0.008, fp);
	stone *= mix(k.tone.w, 1.0, smoothstep(0.0, k.relief.y, edge));
	vec3 mo = mortar * (1.0 + 0.5 * k.tone.z * surf_noise(x / 0.01, 2.0));
	s.albedo = mix(stone, mo, in_mortar);
	s.roughness = mix(k.rough.x, k.rough.y, in_mortar);
	s.slope = slope * keep;
	// the sun's shadow: march up towards it through the height field
	int steps = int(k.joint.z);
	if (steps > 0 && sun_f.z > 0.02) {
		vec2 dir = sun_f.xy / sun_f.z; // per metre of height
		float reach = k.relief.x + k.joint.y + k.joint.w;
		float lit = 1.0;
		for (int i = 1; i <= 16; i++) {
			if (i > steps) break;
			float dz = reach * float(i) / float(steps);
			vec3 j; float je;
			float hs = stones_height_at(k, x + dir * dz, pts, cid, fp, j, je);
			lit = min(lit, clamp(1.0 - (hs - (h + dz)) / max(0.25 * reach, 1e-4), 0.0, 1.0));
		}
		sun_shade = mix(1.0, lit, keep);
	}
	return s;
}
