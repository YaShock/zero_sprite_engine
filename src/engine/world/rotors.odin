// What turns on an object (2026-12-30, the goblins' gyrocopter; the user: real blades while slow, a see-through blur when fast):
// a house file's `joints` (src/engine/world/gen: House_Joint), each a file of its own placed on it.
//
// Slow, a rotor is its real shapes, turned: as the goblins' limbs none of E1's moving things (their own record alone is written, the
// upscaler follows it). NME draws sharp moments, without motion blur: once a blade's tip moves on by about its own width a frame, one
// sees it several times over. By then a disc is drawn over it (raster/rotor.slang): each point of it shows how much of the way the blade
// went lately lay over it. That way is a blade's width at first, so the disc is as solid there as the blade under it, and the
// blade is taken away unseen; it grows with the speed. Fast, each blade is one soft smear a frame where it is just then, over a faint even
// haze: they flit round as a film's do (the user's reference, a gyroplane from its cockpit: a dark smear at another angle in every frame).
//
// And what turns with the steering (a joint's `steers`): its bar, the hands on it and the head after it (goblins.odin).
//
//   rotors_only(w, object): what follows is for that object alone (several in a scene: the one flown)
//   steer(w, -1 .. 1): to the left, to the right, eased;   NME_STEER=<-1..1>: held there
//   rotors_run(w, 1), (w, 0): speed up, slow down;   NME_ROTORS=<0..1>: held at that share of the full speed (shots); =run: started at once
package world

import "core:math"
import "core:math/linalg"
import "core:strconv"
import eng "gpu"
import "scene"
import vk "vendor:vulkan"

MAX_ROTORS :: 8
ROTOR_BANDS :: 4
ROTOR_CORNERS :: 64 * 3 // (rotor.slang's SIDES)
ROTOR_SMEAR :: f32(1.0) // how strong the blades' smears are at full speed (1: true to life for a moment of 1/60 s)
ROTOR_HAZE :: f32(0.4) // how strong the even haze under them is (0: none)
ROTOR_SHOWN :: f32(0.42) // how even that haze is outwards: its cover to this power (1: true to life, 2 % near the tips)

Rotor_Gpu :: struct {
	// rotor.slang's Rotor
	at:    [4]f32, // its middle; w: its longest blade
	axis:  [4]f32, // w: how far a blade rises a metre outwards
	along: [4]f32, // the first blade's way outwards, now; w: the way it went since the last frame, at 60 a second (radians)
	look:  [4]f32, // x: how much of the disc is there (0: none), y: the haze's cover to this power, z: 0 sharp-sided smears alone, 1 soft ones over the haze, w: the haze's strength
	more:  [4]f32, // x: how high the blades start over its middle, y: their thickness, z: 1 while the real ones are under it, w: the smears' strength
	bands: [ROTOR_BANDS][4]f32, // from, to, half the width at each (m)
	wear:  [ROTOR_BANDS][4]f32, // x: the material (-1: no more), y: the second blade's end; the first's z: how far behind a turning real blade the upscaler forgets (radians)
}

Rotors :: struct {
	at:             []Rotor, // the scene's, in its order
	only:           Maybe(Id), // the object whose rotors and steering these are (nil: every one)
	throttle:       f32, // what they speed up or slow down to
	held:           f32, // NME_ROTORS (-1: not)
	last:           f32, // the clock, the last frame's
	steer, steered: f32, // where the steering is to be, and is
	rested:         bool, // they stand, and the shadows know
	block:          [MAX_ROTORS]Rotor_Gpu,
	n:              int, // discs to draw
	ubo:            eng.Buffer,
	pass:           eng.Compute,
}

Rotor :: struct {
	share: f32, // of the way to full speed (its cube: the speed)
	angle: f32, // radians
	still: matrix[3, 3]f32, // its object's turn
}

rotors_only :: proc(w: ^World, body: Id) {w.rotors.only = body}
@(private)
rotors_mine :: proc(w: ^World, body: Id) -> bool {
	only, one := w.rotors.only.?
	return !one || only == body
}
rotors_run :: proc(w: ^World, throttle: f32) {w.rotors.throttle = clamp(throttle, 0, 1)}
// How far they are up to speed, the slowest: 0 standing, 1 full
rotors_share :: proc(w: ^World) -> f32 {
	least := f32(1)
	for k, i in w.s.rotors do if k.joint.steers == 0 && rotors_mine(w, Id(k.body)) do least = min(least, w.rotors.at[i].share)
	return least
}
rotors_stand :: proc(w: ^World) -> bool {
	for k, i in w.s.rotors do if w.rotors.at[i].share > 0 && rotors_mine(w, Id(k.body)) do return false
	return true
}
STEERS :: f32(3) // how fast the steering follows: from the middle to full in a third of a second
steer :: proc(w: ^World, to: f32) {w.rotors.steer = clamp(to, -1, 1)}

// Before what goes with it is placed (goblins_dance, rotors_turn)
@(private)
steer_ease :: proc(w: ^World, t: f32) {
	r := &w.rotors
	step := STEERS * clamp(t - r.last, 0, 0.1) if r.last >= 0 else 0
	r.steered += clamp(r.steer - r.steered, -step, step)
}

@(private)
rotors_open :: proc(w: ^World) {
	r := &w.rotors
	r.held, r.last = -1, -1
	if len(w.s.rotors) == 0 do return
	r.at = make([]Rotor, len(w.s.rotors))
	if v := eng.env("NME_STEER"); v != "" {
		steer(w, strconv.parse_f32(v) or_else 0)
		r.steered = r.steer
	}
	if v := eng.env("NME_ROTORS"); v == "run" do r.throttle = 1
	else if v != "" do r.held = clamp(strconv.parse_f32(v) or_else 0, 0, 1)
	for k in w.s.rotors do solid(w, Id(k.part), false)
	if !w.g.fragment_writes || w.hdr.image == 0 do return // (then the real ones turn at any speed)
	r.ubo = eng.buffer_create(w.g, size_of(r.block), {.UNIFORM_BUFFER, .TRANSFER_DST})
	r.pass = eng.raster_create(
		w.g,
		"rotor",
		[]eng.Binding {
			&w.vis,
			eng.Uniform{&r.ubo},
			eng.Uniform{&w.fog},
			eng.Uniform{&w.light},
			&w.gs.materials,
			&w.sky_buf,
			&w.up.notes[0],
			&w.up.notes[1],
		},
		size_of(Push),
		.R16G16B16A16_SFLOAT,
		.UNDEFINED,
		.Over,
	)
}

@(private)
rotors_close :: proc(w: ^World) {
	r := &w.rotors
	if r.pass.pipeline != 0 {
		eng.compute_destroy(w.g, &r.pass)
		eng.buffer_destroy(w.g, &r.ubo)
	}
	delete(r.at)
}

// Before the frame's records are written (after goblins_dance: it says anew what casts shadows)
@(private)
rotors_turn :: proc(w: ^World, t: f32) {
	r := &w.rotors
	r.n = 0
	if len(w.s.rotors) == 0 do return
	dt := clamp(t - r.last, 0, 0.1) if r.last >= 0 else 0
	r.last = t
	stand, casting := true, false
	for k, i in w.s.rotors {
		me := &r.at[i]
		body, part := index(w, Id(k.body)), index(w, Id(k.part))
		if body < 0 || part < 0 do continue
		j, mine := k.joint, rotors_mine(w, Id(k.body))
		if j.steers != 0 {
			b, inst := w.s.instances[body], &w.s.instances[part]
			now := scene.instance_make(
				&w.s,
				inst.proto,
				b.at + b.turn * j.at,
				b.turn *
				linalg.matrix3_rotate(
					math.to_radians(-j.steers * (r.steered if mine else 0)),
					j.axis,
				),
				inst.first,
				inst.count,
			)
			if inst.at != now.at || inst.turn != now.turn {
				inst.at, inst.turn, inst.lo, inst.hi = now.at, now.turn, now.lo, now.hi
				w.swayed = true
				append(&w.sways, part)
				stand = false
			}
			inst.casts, casting = true, true
			continue
		}
		throttle := r.throttle if mine else 0
		if r.held >= 0 do me.share = math.pow(r.held, 1.0 / 3)
		else if me.share < throttle do me.share = min(me.share + dt / j.seconds, throttle)
		else do me.share = max(me.share - dt / j.seconds, throttle)
		turns := j.full * me.share * me.share * me.share // a second
		me.angle = math.mod(
			math.TAU * turns * t if r.held >= 0 else me.angle + math.TAU * turns * dt,
			math.TAU,
		)
		stand &&= me.share == 0
		narrow := f32(math.TAU)
		for b in j.bands do for e in 0 ..< 2 do narrow = min(narrow, 2 * b.wide[e] / max(b.to if e == 1 else b.from, 0.05))
		way := math.TAU * turns / 60 // since the last frame, at 60 a second
		solid_ := 0.8 * narrow // so short a way leaves the blade's middle as dense as it is
		shown := smooth(0.5 * solid_, solid_, way) if r.pass.pipeline != 0 else 0 // the disc, over the real blades; then alone
		real := shown < 1
		b := w.s.instances[body]
		turn := b.turn * linalg.matrix3_rotate(me.angle, j.axis)
		inst := &w.s.instances[part]
		now := scene.instance_make(
			&w.s,
			inst.proto,
			b.at + b.turn * j.at + ({} if real else [3]f32{0, -1e4, 0}),
			turn,
			inst.first,
			inst.count,
		)
		if inst.at != now.at || inst.turn != now.turn {
			inst.at, inst.turn, inst.lo, inst.hi = now.at, now.turn, now.lo, now.hi
			w.swayed = true
			append(&w.sways, part)
		}
		inst.casts = real
		casting ||= real
		if shown == 0 && (me.share == 0 || r.pass.pipeline == 0) || r.n == MAX_ROTORS do continue
		full := 0.8 * narrow * 60 / (math.TAU * j.full) // the share of the full speed at which it stands alone
		fast := smooth(0, 1, (turns / j.full - full) / max(0.9 - full, 0.01))
		q := &r.block[r.n]
		r.n += 1
		at, axis, along := b.at + b.turn * j.at, b.turn * j.axis, turn * j.along
		q.at = {at.x, at.y, at.z, 0}
		q.axis = {axis.x, axis.y, axis.z, j.rise}
		q.along = {along.x, along.y, along.z, way}
		q.look = {shown, ROTOR_SHOWN, fast, ROTOR_HAZE}
		q.more = {j.lift, j.thick, 1 if real else 0, ROTOR_SMEAR}
		for &x in q.wear do x.x = -1
		for band, n in j.bands[:min(len(j.bands), ROTOR_BANDS)] {
			q.bands[n] = {band.from, band.to, band.wide[0], band.wide[1]}
			q.wear[n] = {f32(k.wears[n]), band.second if band.second > 0 else band.to, 0, 0}
			q.at.w = max(q.at.w, band.to)
		}
		if real do q.wear[0].z = 8 * way
	}
	if !stand || !r.rested { 	// their shadows' lists, anew while they turn and once more when they stand
		w.shades = true
		w.shaded ||= casting
	}
	r.rested = stand
}

@(private)
smooth :: proc(a, b, x: f32) -> f32 {
	k := clamp((x - a) / (b - a), 0, 1)
	return k * k * (3 - 2 * k)
}

// After the frame's shading, as the smoke
@(private)
rotors_draw :: proc(w: ^World, push: Push, view: [2]u32) {
	r := &w.rotors
	if r.n == 0 do return
	eng.buffer_update(w.g, &r.ubo, ([^]byte)(&r.block)[:size_of(r.block)])
	eng.memory_barrier(
		w.g.cmd,
		{.COPY},
		{.TRANSFER_WRITE},
		{.VERTEX_SHADER, .FRAGMENT_SHADER},
		{.UNIFORM_READ},
	)
	over_picture(w, &r.pass, push, view, ROTOR_CORNERS, u32(r.n))
}

// A see-through thing drawn over the shaded picture, its marks for the upscaler written with it (the smoke, the rotors)
@(private)
over_picture :: proc(w: ^World, pass: ^eng.Compute, push: Push, view: [2]u32, corners, n: u32) {
	push := push
	push.sun = {}
	if w.land.on do push.sun = {w.s.file.atmosphere.haze if w.s.file.atmosphere.haze > 0 else 1, w.land.reach, 0, 0}
	eng.memory_barrier(
		w.g.cmd,
		{.COMPUTE_SHADER},
		{.SHADER_WRITE},
		{.COLOR_ATTACHMENT_OUTPUT, .FRAGMENT_SHADER},
		{.COLOR_ATTACHMENT_READ, .COLOR_ATTACHMENT_WRITE, .SHADER_READ, .SHADER_WRITE},
	)
	eng.raster_draw(w.g, pass, &w.hdr, nil, {}, corners, n, &push, size = view, onto = true)
	eng.memory_barrier(
		w.g.cmd,
		{.FRAGMENT_SHADER},
		{.SHADER_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_READ, .SHADER_WRITE},
	)
}
