// The glow in the air close round a light (2026-12-23, the user: the fog's glow round the fire "added a
// real feel of heat ... very subtle and only at close distance"): thin smoke round it, lit by it. In closed form
// (fire_march's smoke_glow, half resolution); a mist's density is taken off it first (lights_pack), so where the mist is
// thicker it costs and adds nothing. Another scattering air later: taken off in the same place.
package effect

import "core:encoding/json"

Glow_Params :: struct {
	pattern:     string,
	density:     f32, // 1/m: what the smoke takes of light a metre, at the light
	radius:      f32, // m: it thins to nothing there
	full_within: f32, // m from the eye to the light: all of it
	gone_at:     f32, // m: none (and no cost)
}

glow_parse :: proc(data: []byte) -> (p: Glow_Params, ok: bool) {
	if json.unmarshal(data, &p) != nil || p.pattern != "glow" do return
	p.density = max(p.density, 0)
	p.radius = max(p.radius, 0.1)
	p.gone_at = max(p.gone_at, p.full_within + 0.01)
	return p, true
}
