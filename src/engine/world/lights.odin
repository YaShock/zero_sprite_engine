// E3: point and spot lights. The file's (scene.Light_Ref, orbiting ones moved by draw's clock) and
// a program's (add_point_light, add_spot_light), any number of them; at every draw the MAX_LIGHTS that
// matter most for the view go to the shaders' Lights block (shaders/lib/lights.slang): lights_pack.
// Their shadows: scene_lights*.slang.
package world

import eng ".."
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "effect"
import "scene"
import shade "shade"

MAX_LIGHTS :: 32 // a frame's, lib/lights.slang's (a pixel's lights are the bits of one u32)
LIGHTS_MOST :: 4096 // the world's
LIGHT_GI_REACH :: 24 // m: a light this much beyond its range from the eye still lights what the GI's probes see
// 2026-12-14 (nme/README's to-do 7): a light's reach as the big engines have it: a radius in metres,
// its own (the file's range) or LIGHT_RADIUS (Unreal's Attenuation Radius 1000 cm, Unity's Range 10),
// inverse-square inside, Karis's window to zero at it (lib/lights.slang); and no further than where it
// falls to LIGHT_CAP_LUX (~4% of a full moon's 0.25 lux on the ground, about the least step the eye
// sees there: a dim light ends where it is no longer seen). Nothing of the scene or the eye in it (the
// cut it replaces followed the sky's light: a fire's light crept onto a wall 10 m off as the eye moved).
// 2026-12-23 (the user: lights "a global, ready to use setup", a scene's own values only after it): one rule for
// every light in place of that 10 m: its direct light ends where it falls to LIGHT_EDGE_LUX, the bounced light
// alone beyond. That is the campfire's 6 m (the user's photos, at its 12 cd as shown), a torch's 3.2 (measured
// 2.5-3.0, Medina-Alcaide et al. 2021), a hearth's 3.0 (3.3). A light's own range, where given, stands.
LIGHT_EDGE_LUX :: f32(1.0 / 3)
// The flames (2026-12-23, the user: "what counts for us is the visible reflected light ... 6 m at best for that
// flame size", "use one rule"): from their real strength, one edge for all, as seen beside the campfire, at its
// exposure. 10 lux (2026-12-24, the user's pick; before it 19.4, the campfire's 700 cd at 6 m): the campfire 8.4 m,
// a torch of 73 cd 2.7, a candle 0.31
FIRE_EDGE_LUX :: f32(10)
LIGHT_RADIUS_MOST :: 30 // m
light_radius_most: f32 = LIGHT_RADIUS_MOST // ZSE_WORLD_LIGHT_RADIUS=<m> (tests: the lights cut back without changing the scene's level)

// A flame's strong light ends here (m)
fire_radius :: proc(l: Light) -> f32 {return math.sqrt(l.fire_cd / FIRE_EDGE_LUX)}

// Light l's radius (m)
light_radius :: proc(l: Light) -> f32 {
	if l.range > 0 do return min(l.range, light_radius_most)
	cd :=
		shade.luminance(l.color) *
		l.power /
		(4 * math.PI) *
		(2 if l.reach > 0 else 1) *
		shade.LUX_PER_UNIT // (a panel: on its axis)
	if l.fire do return min(fire_radius(l), light_radius_most)
	return min(math.sqrt(max(cd, 0) / LIGHT_EDGE_LUX), light_radius_most)
}

Light_Kind :: enum {
	Point,
	Spot,
}

Light :: struct {
	kind:        Light_Kind,
	at, axis:    [3]f32, // axis: a spot's, unit
	color:       [3]f32, // linear
	power:       f32, // W
	range:       f32, // m (0: light_radius's own)
	size, blend: f32, // a spot's cone (degrees across) and its blend
	alive:       bool,
	orbit:       scene.Orbit, // the file's moving lights (radius 0: still)
	aim:         [3]f32, // and where an orbiting spot shines
	aims:        bool,
	// a glowing object's light (lights_from_glow): its size² (lib/lights.slang), how far short of
	// it shadow rays stop, the object it follows
	soft, skip:  f32,
	faint:       bool, // 2026-12-19: skipped, its light under a display level against the eye's (light_faint)
	follows:     Id,
	lamp:        int, // 1 + its shape map (scene/lamp_maps.odin; 0: none, its shadows by rays)
	glow:        bool,
	// a thin glowing box (a lit window): a panel, its light falling as |cos| of the angle off
	// facing (unit), its half thickness in skip; reach: its half diagonal; one_way: only along facing
	facing:      [3]f32,
	reach:       f32,
	one_way:     bool,
	fire:        bool, // 2026-12-20: a fire's (fire.odin): the block's count.y marks it (eye_apply: no W&M on its light)
	fire_cd:     f32, // its real strength (light_radius)
	moving:      bool, // it flies about (flying_fires.odin): no shape map and no shadows
	packed:      bool, // among this frame's (lights_pack)
	woke:        [4]f32, // where and how strong the GI's cells know it (gi_wake_lights)
	air:         effect.Glow_Params, // 2026-12-23: the glow in the air close round it (density 0: none)
}

Light_Id :: distinct int
NO_LIGHT :: Light_Id(-1)

// lib/lights.slang's Lights
Lights_Block :: struct {
	count:      [4]u32, // x lights, y the fires' among them (bits), z those with a glow in the air now (bits), w 1 with mist
	at:         [MAX_LIGHTS][4]f32,
	power:      [MAX_LIGHTS][4]f32,
	axis:       [MAX_LIGHTS][4]f32,
	facing:     [MAX_LIGHTS][4]f32,
	glow_was:   [4]f32, // E5: the light with the strongest glow the last frame (upscale_fires)
	glow_light: [4]u32, // x its number; y (f32 bits) the bounced light of the fire in the room: its flicker x its fade with the distance (room_fires; 0: no fire there); z the room's house + 1 (its instance; 0: no room; its top bit: no other object reaches into the room; the next: its lights too faint for a shadow), w the lights in the room (bits)
	room:       [3][4]f32, // the room with an open door (scene.Room's rows)
	air:        [MAX_LIGHTS][4]f32, // x the smoke's density round it, y 1 / its radius², z its glow's exposure against the scene's
	maps:       [MAX_LIGHTS][4]u32, // its shape map: 1 + its first texel (0: none), the moving shapes near it, 1 for a flying light (no shadows), its layer in light_map (fog.odin's glow_maps)
	map_at:     [MAX_LIGHTS][4]f32, // and the place it was made for; w: not its own: the k-th light whose light_map is traced this frame
	flames:     [4]f32, // the part of the picture with flames in it (fires_seen; pixels)
}

// A point light at `at`, colour sRGB, power in watts (as Blender's)
add_point_light :: proc(
	w: ^World,
	at: [3]f32,
	color: [3]f32 = {1, 1, 1},
	power: f32 = 100,
	range: f32 = 0,
) -> Light_Id {
	return light_add(
		w,
		{
			kind = .Point,
			at = at,
			color = shade.linear(color),
			power = power,
			range = range,
			alive = true,
		},
	)
}

// A spot at `at` shining along `axis`, its cone `size` degrees across, softened by `blend` (Blender's)
add_spot_light :: proc(
	w: ^World,
	at, axis: [3]f32,
	size: f32 = 45,
	blend: f32 = 0.15,
	color: [3]f32 = {1, 1, 1},
	power: f32 = 100,
	range: f32 = 0,
) -> Light_Id {
	return light_add(
		w,
		{
			kind = .Spot,
			at = at,
			axis = linalg.normalize(axis),
			size = size,
			blend = blend,
			color = shade.linear(color),
			power = power,
			range = range,
			alive = true,
		},
	)
}

move_light :: proc(w: ^World, id: Light_Id, at: [3]f32, axis: Maybe([3]f32) = nil) {
	if !light_ok(w, id) do return
	l := &w.lights[id]
	l.at = at
	if a, ok := axis.?; ok do l.axis = linalg.normalize(a)
}

remove_light :: proc(w: ^World, id: Light_Id) {
	if light_ok(w, id) do w.lights[id].alive = false
}

// What the lights' shape maps are made from (at open): every light shining all round that stays where it is
@(private)
lamps_in :: proc(w: ^World) -> []scene.Lamp_In {
	out := make([dynamic]scene.Lamp_In, context.temp_allocator)
	for &l, i in w.lights {
		if !l.alive || l.kind != .Point || l.reach > 0 || l.orbit.radius != 0 || l.moving || len(out) == scene.LAMP_MAPS do continue
		in_ := scene.Lamp_In {
			at    = l.at,
			reach = light_radius(l),
			foot  = l.at,
			top   = l.at,
			thick = 0 if l.glow else -1,
		}
		f := &w.fires
		for k in 0 ..< f.n do if f.light[k] == Light_Id(i) { 	// the flame: what stands in its middle half is its holder
			in_.foot = f.foot[k]
			switch f.kind[k] {
			case .Campfire:
				p := f.camp[k]
				up := p.light_height * p.height
				in_.at, in_.sway = f.foot[k] + {0, up, 0}, up * (p.flicker + p.flutter)
				in_.top, in_.thick = f.foot[k] + {0, p.height, 0}, p.radius / 2
			case .Sourced:
				in_.top, in_.thick = f.foot[k] + {0, f.params[k].flame_height, 0}, f.params[k].diameter / 4
			case .Fireball, .Off:
			}
		}
		if l.fire && len(w.s.rooms) > 0 { 	// in the room its light goes on to the walls, in the GI (gi_gather's room_fires_direct)
			inside := true
			for row in w.s.rooms[0].rows do if abs(linalg.dot(row.xyz, in_.at) + row.w) > 1 do inside = false
			if inside do in_.reach = max(in_.reach, 2 * w.s.rooms[0].radius)
		}
		append(&out, in_)
		l.lamp = len(out)
	}
	return out[:]
}

// The light's power (W) and colour (sRGB) changed, e.g. switched off with 0
set_light :: proc(w: ^World, id: Light_Id, power: f32, color: Maybe([3]f32) = nil) {
	if !light_ok(w, id) do return
	w.lights[id].power = power
	if c, ok := color.?; ok do w.lights[id].color = shade.linear(c)
}

@(private)
light_ok :: proc(w: ^World, id: Light_Id) -> bool {
	return id >= 0 && int(id) < len(w.lights) && w.lights[id].alive
}

@(private)
light_add :: proc(w: ^World, l: Light) -> Light_Id {
	for &o, i in w.lights do if !o.alive {o = l; return Light_Id(i)}
	if len(w.lights) >= LIGHTS_MOST do return NO_LIGHT
	append(&w.lights, l)
	return Light_Id(len(w.lights) - 1)
}

// The file's lights (at open)
@(private)
lights_from_file :: proc(w: ^World) {
	for r in w.s.file.lights {
		color := r.color if r.color != {} else {1, 1, 1}
		at := r.at if r.orbit.radius == 0 else scene.orbit_at(r.orbit, 0)
		id: Light_Id
		if r.kind == "spot" {
			id = add_spot_light(
				w,
				at,
				r.aim - at,
				r.size if r.size > 0 else 45,
				r.blend,
				color,
				r.power,
				r.range,
			)
		} else {
			id = add_point_light(w, at, color, r.power, r.range)
		}
		if id == NO_LIGHT do continue
		w.lights[id].orbit = r.orbit
		w.lights[id].aim = r.aim
		w.lights[id].aims = r.kind == "spot"
	}
}

// E3: every file box and prop in a glowing material (unless emission_unlit) gets a point light at its
// middle sending what its surface sends: π × radiance × area W (a Lambertian emitter; its intensity
// averaged over the ways), no brighter than the surface close by (size² = area / 4π: I / (d² + size²)
// is π × radiance at its middle), its shadow rays stopping half its diagonal short. The probes' rays
// then leave that glow to the light (gi_rays): the probes, 2 m apart, missed the light it throws
// round itself (Cycles' lantern lit the wall it hangs on; NME's GI alone left it dark).
@(private)
lights_from_glow :: proc(w: ^World) {
	glow :: proc(w: ^World, name, material: string, area, half_diagonal: f32) -> Light_Id {
		m, ok := w.s.file.materials[material]
		strength := m.light_strength if m.light_strength > 0 else m.emission_strength // E3i: a window's light, not its glass's
		if !ok || strength <= 0 || m.emission_unlit do return NO_LIGHT
		id := find(w, name)
		if id == NO_ID do return NO_LIGHT
		e := shade.linear(m.emission) * strength
		top := max(e.x, e.y, e.z)
		if top <= 0 do return NO_LIGHT
		return light_add(
			w,
			{
				kind = .Point,
				at = position(w, id),
				color = e / top,
				power = math.PI * top * area,
				range = m.light_range,
				alive = true,
				soft = area / (4 * math.PI),
				skip = half_diagonal,
				follows = id,
				glow = true,
			},
		)
	}
	// A box thinner than a tenth of its next side is a panel: both big faces glow (area 2A), sending
	// radiance × A × |cos| W/sr; no brighter than the face close by (on its axis, exactly as a disc's
	// I / (d² + A/π)); its shadow rays stop where they reach its face
	box :: proc(w: ^World, name, material: string, s: [3]f32, yaw: f32, facing: [3]f32 = {}) {
		k := 0 if s.x <= s.y && s.x <= s.z else 1 if s.y <= s.z else 2
		a, b := s[(k + 1) % 3], s[(k + 2) % 3]
		if m := w.s.file.materials[material]; m.emission_as_flame { 	// a portal: shown and reaching as the flames, from its middle
			if l := glow(w, name, material, 2 * a * b, linalg.length(s) / 2); l != NO_LIGHT {
				o := &w.lights[l]
				o.fire, o.fire_cd =
					true, shade.luminance(o.color) * o.power / (4 * math.PI) * shade.LUX_PER_UNIT
			}
			return
		}
		if s[k] >= 0.1 * min(a, b) {
			glow(w, name, material, 2 * (s.x * s.y + s.y * s.z + s.z * s.x), linalg.length(s) / 2)
			return
		}
		l := glow(w, name, material, 2 * a * b, linalg.length(s) / 2)
		if l == NO_LIGHT do return
		n: [3]f32
		n[k] = 1
		w.lights[l].facing = scene.yaw_turn(yaw) * n
		if facing != {} { 	// E3b: one way (a window's inside face lit the house's inside: rays nobody sees)
			w.lights[l].facing = linalg.normalize(facing)
			w.lights[l].one_way = true
			w.lights[l].power /= 2 // E3h: one face's light (it was both faces': the night town's windows 2.3x Cycles')
		}
		w.lights[l].soft = a * b / math.PI
		w.lights[l].reach = linalg.length(s) / 2
		w.lights[l].skip = s[k] / 2
	}
	for b in w.s.file.boxes do box(w, b.name, b.material, b.size, 0)
	for p in w.s.file.props {
		switch p.shape {
		case "box":
			box(w, p.name, p.material, p.size, p.yaw, p.facing)
		case "sphere":
			glow(w, p.name, p.material, 4 * math.PI * p.radius * p.radius, p.radius)
		case "capsule":
			glow(
				w,
				p.name,
				p.material,
				2 * math.PI * p.radius * max(p.height - 2 * p.radius, 0) +
				4 * math.PI * p.radius * p.radius,
				p.height / 2,
			)
		}
	}
}

// E3b: the block the shaders read, the orbiting lights where they are at t. Of the lights whose reach
// meets the view (a cone round its diagonal) or comes within LIGHT_GI_REACH of the eye (out of view
// they light only what the GI sees: a quarter the weight), the MAX_LIGHTS brightest for the eye
// (their intensity over the distance²). The cap is the frame's, not the scene's: a town's windows
// all lit, a street sees a few. Past it the faintest drop out (their glow stays, the material's).
@(private)
lights_pack :: proc(w: ^World, t: f32, eye, forward: [3]f32, aspect: f32) -> (b: Lights_Block) {
	Pick :: struct {
		light: int,
		score: f32,
	}
	picks := make([dynamic]Pick, 0, len(w.lights), context.temp_allocator)
	fov := w.s.file.camera.fov_y if w.s.file.camera.fov_y > 0 else CAMERA_FOV_Y
	ty := math.tan(fov / 2 * math.RAD_PER_DEG)
	half := math.atan(ty * math.sqrt(1 + aspect * aspect))
	ch, sh := math.cos(half), math.sin(half)
	f := linalg.normalize(forward)
	for &l, i in w.lights {
		if l.orbit.radius != 0 {
			l.at = scene.orbit_at(l.orbit, t)
			if l.aims do l.axis = linalg.normalize(l.aim - l.at)
		}
		if l.glow && l.alive {
			if index(w, l.follows) >= 0 do l.at = position(w, l.follows)
			else do l.alive = false // its object is gone
		}
		if !l.alive || l.power <= 0 do continue
		if light_faint(w, &l) do continue
		top := light_top(l)
		r := light_radius(l)
		d := l.at - eye
		dist := linalg.length(d)
		z := linalg.dot(d, f)
		in_view := math.sqrt(max(dist * dist - z * z, 0)) * ch - z * sh <= r
		if !in_view && dist > r + LIGHT_GI_REACH do continue
		append(&picks, Pick{i, top / max(dist * dist, 1) * (1 if in_view else 0.25)})
	}
	if len(picks) > MAX_LIGHTS {
		slice.sort_by(picks[:], proc(a, b: Pick) -> bool {return a.score > b.score})
		resize(&picks, MAX_LIGHTS)
	}
	w.lights_used = len(picks)
	for &l in w.lights do l.packed = false
	for pk, i in picks do w.lights[pk.light].packed, w.lights_seen[i] = true, pk.light
	own: f32 = 1 // the fires' own exposure against the scene's (eye_apply's)
	if la := fire_shown_la(w); la > 0 && w.eye_push.eye.w > 0.5 do own = min(1, math.pow(10, w.eye_push.adapt.x) / (w.eye_push.eye.x if w.eye_push.eye.x > 0 else 1) / la)
	weight := fire_look_weight(w)
	for pk, i in picks {
		l := w.lights[pk.light]
		intensity := l.color * (l.power / (4 * math.PI)) // W/sr (a panel: on its axis)
		if l.reach > 0 do intensity *= 2
		if l.fire do intensity *= weight
		b.at[i] = {l.at.x, l.at.y, l.at.z, light_radius(l)}
		b.power[i] = {intensity.x, intensity.y, intensity.z, -1}
		if l.lamp > 0 && w.lamp_maps.made { 	// while it is where its map was made for
			m := w.lamp_maps.lamps[l.lamp - 1]
			if d := linalg.abs(l.at - m.at);
			   max(d.x, d.z) < 1e-3 && d.y <= m.sway + 1e-3 && b.at[i].w <= m.reach + 1e-3 {
				b.maps[i] = {u32(m.texel) + 1, m.movers, 0, 0}
				b.map_at[i].xyz = m.at
			}
		}
		if l.moving do b.maps[i].z = 1
		if l.fire do b.count.y |= 1 << u32(i)
		if l.air.density > 0 { 	// its glow in the air, near the eye only; where the mist is thicker the mist's alone
			x := clamp(
				(l.air.gone_at - linalg.length(l.at - eye)) / (l.air.gone_at - l.air.full_within),
				0,
				1,
			)
			fog := w.s.file.fog
			mist :=
				3.912 / fog.mist_visibility * math.exp(-max(l.at.y, 0) / (fog.mist_height if fog.mist_height > 0 else FOG_MIST_HEIGHT)) if fog.mist_visibility > 0 else 0
			b.air[i].xyz = {
				max(l.air.density * x * x * (3 - 2 * x) - mist, 0),
				1 / (l.air.radius * l.air.radius),
				own if l.fire else 1,
			}
			if b.air[i].x > 0 do b.count.z |= 1 << u32(i)
		}
		if l.kind == .Spot {
			c := math.cos(l.size / 2 * math.RAD_PER_DEG)
			b.power[i].w = (1 - c) * l.blend
			b.axis[i] = {l.axis.x, l.axis.y, l.axis.z, c}
		} else if l.reach > 0 {
			b.axis[i] = {l.soft, l.skip, 0, -l.reach if l.one_way else l.reach}
			b.facing[i] = {l.facing.x, l.facing.y, l.facing.z, 0}
		} else {
			b.axis[i] = {l.soft, l.skip, 0, 0}
		}
	}
	if len(w.s.rooms) > 0 {
		b.room = w.s.rooms[0].rows
		b.glow_light.z = u32(w.s.rooms[0].house) + 1
		half: [3]f32 // the room's box in the world
		for row in b.room do half += linalg.abs(row.xyz) / linalg.dot(row.xyz, row.xyz)
		mid, alone := w.s.rooms[0].middle, true
		for inst, i in w.s.instances {
			if i == w.s.rooms[0].house do continue
			if d := linalg.abs((inst.lo + inst.hi) / 2 - mid) - (inst.hi - inst.lo) / 2 - half; max(d.x, d.y, d.z) < 0 do alone = false
		}
		if alone do b.glow_light.z |= 0x80000000
		faint := true
		next: for pk, i in picks {
			for row in b.room do if abs(linalg.dot(row.xyz, b.at[i].xyz) + row.w) > 1 do continue next
			b.glow_light.w |= 1 << u32(i)
			if w.eye_push.eye.w < 0.5 || light_share(w, &w.lights[pk.light]) >= LIGHT_SHADOW_SHARE do faint = false
		}
		if faint do b.glow_light.z |= 0x40000000
	}
	b.count.x = u32(len(picks))
	b.count.w = 1 if w.s.file.fog.mist_visibility > 0 else 0
	b.air[0].w = weight * weight // (squared: by night the logs glow as the user approved beside the night's flames, ~0.2 cd/m², by day ~600)
	return
}

// 2026-12-19 (the user: "add the lamp skip"; cost follows impact): a light is left out while a mid-grey
// surface LIGHT_FAINT_AT m from it would gain under LIGHT_FAINT_SHARE of the luminance the eye is
// adapted to (the picture's meter), so under about a display level: by day the bonfire's 1.8 ms for
// none. Back in at LIGHT_FAINT_BACK times that (no flicker as the meter moves). Its glowing
// material stays. ZSE_WORLD_LIGHT_SKIP=off: every light; =log: print each change and the share
LIGHT_FAINT_AT :: 1.0
LIGHT_FAINT_SHARE :: 0.005
LIGHT_FAINT_BACK :: 1.5
@(private = "file")
faint_logs: int
@(private)
RADIANCE_CD :: 31830.989 // cd/m² a W/m²/sr (lib/eye.slang's)
@(private)
light_faint :: proc(w: ^World, l: ^Light) -> bool {
	mode := eng.env("ZSE_WORLD_LIGHT_SKIP")
	faint_logs += 1
	if mode == "off" do return false
	la := math.pow(10, w.eye_push.adapt.x)
	if !(la > 0) do return false
	share := light_share(w, l)
	was := l.faint
	l.faint = share < LIGHT_FAINT_SHARE * (LIGHT_FAINT_BACK if was else 1)
	if mode == "log" && (l.faint != was || faint_logs % 60 == 1) do fmt.printfln("lights: a light %s (mid grey at %g m gains %.3g of the eye's %.3g cd/m²)", "left out" if l.faint else "back", LIGHT_FAINT_AT, share, la)
	return l.faint
}

// What a mid-grey surface LIGHT_FAINT_AT m from a light gains, against the eye's level
@(private)
light_share :: proc(w: ^World, l: ^Light) -> f32 {
	d2 := LIGHT_FAINT_AT * LIGHT_FAINT_AT + l.soft
	return 0.18 * light_top(l^) / d2 / math.PI * RADIANCE_CD / math.pow(10, w.eye_push.adapt.x)
}
// E6 step 5 (cost follows impact): a room's lights under this share cast no shadow inside it: one display level at
// mid grey (~1.9%), so the shadow is not to be seen; the light stays (a torch by day: 3 ms for none)
LIGHT_SHADOW_SHARE :: 0.019

// A light's top intensity (W/sr; a panel's on its axis)
@(private)
light_top :: proc(l: Light) -> f32 {
	i := l.color * (l.power / (4 * math.PI))
	return max(i.x, i.y, i.z) * (2 if l.reach > 0 else 1)
}
