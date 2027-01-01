// portal.glsl's numbers
package surface

Portal_Params :: struct {
	pattern:     string,
	veil_size:   f32, // m
	veil_height: f32, // × veil_size
	veil_sharp:  f32,
	darkest:     f32,
	rise:        f32, // m/s
	change:      f32, // 1/s
	bend:        f32,
	white:       f32,
}

@(private)
portal_pack :: proc(p: Portal_Params) -> [2][4]f32 {
	return {
		{p.veil_size, p.veil_height, p.veil_sharp, p.darkest},
		{p.rise, p.change, p.bend, p.white},
	}
}
