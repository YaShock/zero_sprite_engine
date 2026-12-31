// fieldstone.glsl's numbers
package surface

FIELDSTONE_KIND :: 22

FieldStone_Params :: struct {
	pattern:                                     string,
	wear_size, wear_height, wear_contrast, edge: f32,
	brightness_variation, warm_cool, rust_share: f32,
	rust_albedo:                                 [3]f32, // sRGB
	rust:                                        f32,
	split_size, split_height, crack, crack_dark: f32,
}

@(private)
fieldstone_pack :: proc(p: FieldStone_Params) -> [4][4]f32 {
	return {
		{p.wear_size, p.wear_height, p.wear_contrast, p.edge},
		{p.brightness_variation, p.warm_cool, 0, p.rust_share},
		{srgb(p.rust_albedo.x), srgb(p.rust_albedo.y), srgb(p.rust_albedo.z), p.rust},
		{p.split_size, p.split_height, p.crack, p.crack_dark},
	}
}
