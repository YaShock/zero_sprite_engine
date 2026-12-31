// banner.glsl's numbers (2026-12-24)
package surface

BANNER_KIND :: 21
BANNER_TALL :: f32(5.4) // m, from its top edge to the hem
BANNER_HALF :: f32(1.86) // m, half its width
BANNER_SIGNS :: 5 // hand print, skull, eye, claw marks, grin

Banner_Params :: struct {
	pattern:    string,
	sign:       f32, // which of them (0 on; the scene gives each camp its own)
	brightness: f32, // × the painted colours
	folds:      f32, // how deep
	roughness:  f32,
}

BANNER_DEFAULT :: Banner_Params {
	pattern    = "banner",
	brightness = 1,
	folds      = 1,
	roughness  = 0.95,
}

banner_pack :: proc(p: Banner_Params) -> [2][4]f32 {
	return {{p.sign, p.brightness, p.folds, p.roughness}, {BANNER_HALF, BANNER_TALL, 0, 0}}
}
