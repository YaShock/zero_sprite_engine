// The shared library's face surfaces in a look (vfx.library_surface; written after the prelude,
// the shared files and src/shared/surface/faces.glsl, only into the looks that call it). The
// material's blocks are the look's param array from surface_slot on (faces.glsl's
// SURFACE_BLOCK, defined before the shared files).

struct LibrarySurface {
	vec4 color;   // albedo (linear), roughness
	vec4 normal;  // the normal bent by the relief, how much the relief lets the sun in
	vec4 through; // what a glass lets through
};

// The surface of kind `kind` (under it, of kind `under`) whose blocks start at slot `slot`, on
// the face with the outward normal n of the box of half sizes `size` centered at the origin, at
// its point p
LibrarySurface library_surface(int kind, int under, int slot, vec3 base, vec3 p, vec3 n, vec3 size, vec3 sun, vec3 view, float fp, float seed) {
	surface_slot = slot;
	vec3 right, up, through;
	float sun_shade;
	Surface s = face_surface_of(kind, under, 0u, base, p, n, vec3(0.0), mat3(1.0), size, sun, view, fp,
		surf_hash(uint(int(seed))), right, up, sun_shade, through);
	LibrarySurface o;
	o.color = vec4(s.albedo, s.roughness);
	o.normal = vec4(normalize(n - s.slope.x * right - s.slope.y * up), sun_shade);
	o.through = vec4(through, 0.0);
	return o;
}
