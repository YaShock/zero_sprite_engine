package world

// 2026-12-16, the exposure compensation curve (the user: "build the curve", after the engines check;
// nme/LIGHT_CURVE.md, "The exposure compensation curve"): as Unreal's Exposure Compensation Curve and
// Unity HDRP's Curve Mapping: the metered scene brightness in, extra stops out, on top of the meter's
// 18% (so dusk shows darker than day, not as bright as noon as a plain meter does: Godot's). Its shape
// is Krawczyk, Myszkowski & Seidel 2005's key, key(La) = 1.03 - 2 / (2 + log10(La + 1)), relative
// to daylight (La 2000 cd/m², sun ~+40°): only its change is used, so the curve it was made for
// (Reinhard's) does not matter. Colour untouched.
// 2026-12-16, the night settled (the user: "no double darkening at night ... smoothly from day into a
// moonless night"): each model in its own range, split at CIE 191's photopic limit, 5 cd/m²: above
// it Krawczyk's key (photopic lightness) sets mid grey and the curve takes back what the night step
// does there; below it the curve holds its 5 cd/m² stops and the night step (W&M, measured for
// mesopic and scotopic vision) darkens further on its own. Mid grey shown: noon 18.3 cd/m², sunset
// ~14, a moonless night (airglow, ~0.0007 lux) ~0.85. ZSE_WORLD_EV_CURVE=off: no curve.

import eng ".."
import "core:math"

EV_CURVE_LA_DAY :: 2000 // cd/m²: the daylight the curve is relative to (0 at and above it)
EV_CURVE_LA_NIGHT :: 5 // cd/m²: CIE 191's photopic limit; below it the night step alone

krawczyk_key :: proc(la: f32) -> f32 {
	return 1.03 - 2 / (2 + math.log10(max(la, 0) + 1))
}

@(private = "file")
night_edge: f32 // the night step's own stops at mid grey for la = EV_CURVE_LA_NIGHT (made once)
@(private = "file")
night_edge_made: bool

// The curve's stops for a scene metered at la (cd/m²), the night step c made for it
ev_curve :: proc(la: f32, c: ^Display_Curve) -> f32 {
	if eng.env("ZSE_WORLD_EV_CURVE") == "off" || eng.env("ZSE_WORLD_EYE") == "agx" do return 0
	l := max(la, EV_CURVE_LA_NIGHT)
	k := min(0, math.log2(krawczyk_key(l) / krawczyk_key(EV_CURVE_LA_DAY)))
	wm: f32
	if la >= EV_CURVE_LA_NIGHT {
		wm = math.log2(display_at(c, la))
	} else {
		if !night_edge_made {
			dw, db := display_white()
			e := display_curve(EV_CURVE_LA_NIGHT, dw, db)
			night_edge = math.log2(display_at(&e, EV_CURVE_LA_NIGHT))
			night_edge_made = true
		}
		wm = night_edge
	}
	return min(0, k - wm) + day_white_ev(la)
}

// 2026-12-19 (the user: "the maximum realistically correct brightness back in the mid-day light",
// after the day's exposure was fixed at an 18% card on open ground): by day the brightest exposure
// that clips no real surface: a 90% white (the white card's albedo, about the whitest paint or paper)
// turned straight to the sun shows just under the top (~97%, AgX's shoulder). Measured at sun 40°
// (town_cycle_40): the flat card reaches 247/255 at +1.5 EV; a face turned to the sun has ~0.5 EV
// more light (its full sun against the card's sin 40° of it, less sky): +1 EV. Full in daylight
// (EV_CURVE_LA_DAY and up), gone by CIE 191's photopic limit (EV_CURVE_LA_NIGHT), log-linear between
// (the night untouched)
DAY_WHITE_EV :: 1.0

day_white_ev :: proc(la: f32) -> f32 {
	t :=
		math.log10(max(la, 1e-9) / EV_CURVE_LA_NIGHT) /
		math.log10(f32(EV_CURVE_LA_DAY) / EV_CURVE_LA_NIGHT)
	return DAY_WHITE_EV * clamp(t, 0, 1)
}
