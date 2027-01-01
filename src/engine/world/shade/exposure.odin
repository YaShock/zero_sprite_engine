package shade

// E3c: the camera's exposure, as an adapted eye's, known before the first frame from the scene's
// light (no metering: nothing a frame). E3f: from the air's sky (atmosphere.odin's Sky_Map.ground_up:
// the sun's and the sky's light on level open ground); NME writes it beside the sky's picture for
// Cycles and Godot (world.sky_export), so this is its only copy.
//
// The units: a W/m² of the engines' is LUX_PER_UNIT lux (sun energy 1 was 100,000 lux on a surface
// facing it), and a light's file watt LUX_PER_UNIT lumens (a candle ~12.6 lm, a 60 W bulb ~800).
// The meter: that light as a light meter's EV100 for mid grey (log2(L × 100 / 12.5)); exposure 1
// is a 100,000 lux scene's (mid grey shown at 0.18), less what the eye leaves of the difference:
// the engines' exposure compensation curve.

import "core:math"

LUX_PER_UNIT :: 100000 / math.PI
EXPOSURE_CURVE := [][2]f32{{-4, -3.5}, {0, -3}, {8, -1.5}, {10, -0.75}, {12, 0}, {16, 0}} // scene EV100, stops
EXPOSURE_EV :: [2]f32{-4, 16} // what the camera adapts over
EYE_EV_LOWEST :: -13 // E3i (NME's eye): the eye adapts down to mid grey at ~1.5e-5 cd/m² (rods: a camera stops near -4)

// The EV100 of mid grey on a surface lit by e W/m² (luminance)
light_ev :: proc(e: f32) -> f32 {
	return math.log2(max(0.18 * e * LUX_PER_UNIT / math.PI * 100 / 12.5, 1e-6))
}

// The exposure for a scene's EV100, plus `stops` (a scene's own, e.g. one lit by its lamps); curve
// nil: EXPOSURE_CURVE. comp: the curve's stops. eye (E3i): followed down to EYE_EV_LOWEST (NME's eye
// shows absolute luminance through its display curve: nme/src/world/display.odin)
exposure :: proc(ev, stops: f32, curve: [][2]f32 = nil, eye := false) -> (x, comp: f32) {
	c := curve if len(curve) > 1 else EXPOSURE_CURVE
	e := clamp(ev, EYE_EV_LOWEST if eye else EXPOSURE_EV.x, EXPOSURE_EV.y)
	comp = c[0].y
	for i in 1 ..< len(c) {
		a, b := c[i - 1], c[i]
		if e >= a.x do comp = b.y if e >= b.x else a.y + (b.y - a.y) * (e - a.x) / (b.x - a.x)
	}
	return math.pow(2, light_ev(math.PI) - e + comp + stops), comp
}

// The sky's picture as a Radiance .hdr (flat RGBE), w × h, equirectangular: row 0 straight up, row
// h-1 straight down; column x looks along azimuth atan2(z, x) = (x + 0.5) / w × 2π - π
sky_write_hdr :: proc(m: ^Sky_Map, path: string, w, h: int) -> bool {
	buf := make([dynamic]u8, 0, w * h * 4 + 128)
	defer delete(buf)
	head := "#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n"
	append(&buf, ..transmute([]u8)head)
	dims := fmt_dims(h, w)
	append(&buf, ..transmute([]u8)dims)
	for y in 0 ..< h {
		e := (0.5 - (f32(y) + 0.5) / f32(h)) * math.PI
		for x in 0 ..< w {
			az := (f32(x) + 0.5) / f32(w) * 2 * math.PI - math.PI
			c := sky_map_radiance(
				m,
				{math.cos(e) * math.cos(az), math.sin(e), math.cos(e) * math.sin(az)},
			)
			top := max(c.x, c.y, c.z)
			if top < 1e-32 {
				append(&buf, 0, 0, 0, 0)
				continue
			}
			f, ex := math.frexp(top)
			s := f * 256 / top
			append(&buf, u8(c.x * s), u8(c.y * s), u8(c.z * s), u8(ex + 128))
		}
	}
	return write_all(path, buf[:])
}
