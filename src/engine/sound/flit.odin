// Small blades that part the air, as heard from a machine far off: soft noise at some 230 to 720 Hz, a swell for each blade, a weaker one
// just after it, and a little left between them. Slow, single long breaths; fast, an even flutter.
// (Rebuilt from measurements of a video the user gave: youtube.com/watch?v=3QWfPY2VgNE, 24 beats a second and an engine under them;
// the user: without the engine, 16 beats, half as loud.)
package sound

import "core:math"

Flit_Params :: struct {
	loud:          f32, // 1: as picked
	beats:         f32, // a second, at full speed
	swell, narrow: f32, // each blade's: how strong, how short (the bell's)
	echo:          f32, // the weaker one after it, and how late (radians of a beat)
	echo_late:     f32,
	between:       f32, // what is left between two blades, at full speed (slow: next to nothing)
	uneven:        f32, // no two as loud
	drift_db:      f32, // the whole a little louder and softer, as with the wind
	low_cut:       f32, // Hz
	high_cut:      f32,
	high_cut_load: f32, // more of it when the machine works hard
	wide:          f32, // how much of the noise is each ear's own
}

// What the game says
Flit_Now :: struct {
	turn: f32, // 0 .. 1: the blades' speed
	load: f32, // 0 .. 1: how hard the machine works
	gain: Frame, // how loud it reaches each ear
}

Flit :: struct {
	r:             Rand,
	turn, load:    f32,
	gain:          Frame,
	beat:          f32, // 0 .. 1 of one, 0: a blade is farthest
	each, each_to: f32,
	drift:         Wander,
	both:          Pink,
	own:           [2]Pink,
	low, high:     [2]Memory,
}

@(private = "file")
STEP :: 32 // frames between two looks at what changes slowly
@(private = "file")
LEVEL :: 0.577 // so that loud = 1 is as picked: -30 LUFS in level flight

flit :: proc(s: ^Flit, p: ^Flit_Params, now: Flit_Now, out: []Frame) {
	if s.r == 0 do s.r, s.each, s.each_to = 0x9e3779b9, 1, 1
	if now.turn <= 0 && s.turn < 1e-5 || now.gain == {} && s.gain.x + s.gain.y < 1e-6 { 	// silent: at no cost
		s.turn = 0
		return
	}
	for from := 0; from < len(out); from += STEP {
		part := out[from:min(from + STEP, len(out))]
		n := len(part)
		follow(&s.turn, now.turn, 0.02, n)
		follow(&s.load, now.load, 0.06, n)
		was := s.gain
		for ear in 0 ..< 2 do follow(&s.gain[ear], now.gain[ear], 0.05, n)
		opened := 0.6 + 0.4 * s.turn
		under, over :=
			high_pass(p.low_cut * opened),
			low_pass((p.high_cut + p.high_cut_load * s.load) * opened)
		air :=
			LEVEL *
			p.loud *
			math.pow(max(s.turn, 0), 0.4) *
			(0.8 + 0.25 * s.load) *
			smooth_from(s.turn, 2e-6)
		air *= math.pow(10, p.drift_db / 20 * wander(&s.drift, &s.r, 0.5, n))
		rest := 0.05 + (p.between - 0.05) * s.turn
		for &f, i in part {
			s.beat += s.turn * p.beats / RATE
			if s.beat >= 1 do s.beat, s.each_to = s.beat - 1, between(&s.r, 1 - p.uneven, 1 + p.uneven * 0.6)
			s.each += (s.each_to - s.each) * 0.01
			a := s.beat * math.TAU
			swing :=
				(rest + p.swell * bell(a, p.narrow) + p.echo * bell(a - p.echo_late, p.narrow)) *
				s.each *
				air
			both := pink(&s.both, &s.r)
			for ear in 0 ..< 2 {
				x := both + pink(&s.own[ear], &s.r) * p.wide
				x = pass(over, &s.high[ear], pass(under, &s.low[ear], x))
				f[ear] += x * swing * math.lerp(was[ear], s.gain[ear], f32(i) / f32(n))
			}
		}
	}
}

// 1 half a turn round, smooth all the way
@(private = "file")
bell :: proc(a, narrow: f32) -> f32 {return math.exp(-narrow * (1 + math.cos(a)))}
@(private = "file")
smooth_from :: proc(x, a: f32) -> f32 {return clamp(x / a - 0.5, 0, 1)}
