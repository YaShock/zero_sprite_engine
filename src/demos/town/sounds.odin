// What one hears of a world (2026-12-31): so far the gyrocopter's blades (src/engine/world/sound/flit.odin), from the rotors' own speed, so
// they start, slow down and stop with those one sees. sounds_frame says once a frame what goes on; the sound's thread plays it.
package main

import nw "../../engine/world"
import eng "../../engine/world/gpu"
import "../../engine/world/sound"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:sync"
import "core:time"

SOUND_FLIT :: "assets/sounds/flit.json"
SOUND_NEAR :: f32(4.5) // m: as loud as aboard up to here, then by the distance

Sounds :: struct {
	out:    eng.Sound,
	lock:   sync.Mutex, // over `now` and `params`: a copy each
	now:    sound.Flit_Now,
	params: sound.Flit_Params,
	flit:   sound.Flit, // the thread's own
	film:   sound.Flit, // and a film's: by its clock, not by the loudspeakers'
	off:    bool, // NME_SOUND=off
	w:      ^nw.World, // the machine last flown, heard till its rotors stand
	body:   nw.Id,
	speed:  f32,
	load:   f32,
	read:   time.Time, // the file's
	look:   f32, // s till the file is looked at again
}

// `s` stays where it is from here on
sounds_open :: proc(s: ^Sounds) {
	s.body = nw.NO_ID
	s.off = eng.env("NME_SOUND") == "off"
	sounds_read(s)
	eng.sound_open(&s.out, sounds_fill, s)
}
sounds_close :: proc(s: ^Sounds) {eng.sound_close(&s.out)}

@(private = "file")
sounds_fill :: proc(user: rawptr, out: [][2]f32) {
	s := (^Sounds)(user)
	sync.lock(&s.lock)
	now, params := s.now, s.params
	sync.unlock(&s.lock)
	sound.flit(&s.flit, &params, now, out)
}

// The next 1/60 s of a film's sound, after sounds_frame
sounds_film :: proc(s: ^Sounds) -> (part: [eng.RECORD_SOUND][2]f32) {
	sound.flit(&s.film, &s.params, s.now, part[:])
	return
}

@(private = "file")
sounds_read :: proc(s: ^Sounds) {
	at, err := os.last_write_time_by_name(SOUND_FLIT)
	if err != nil || at == s.read do return
	s.read = at
	data, rerr := os.read_entire_file(SOUND_FLIT, context.temp_allocator)
	if rerr != nil do return
	p: sound.Flit_Params
	if jerr := json.unmarshal(data, &p, allocator = context.temp_allocator); jerr != nil {
		fmt.println("Not read:", SOUND_FLIT, jerr)
		return
	}
	sync.lock(&s.lock)
	s.params = p
	sync.unlock(&s.lock)
}

sounds_frame :: proc(s: ^Sounds, w: ^nw.World, y: ^Gyro, eye, forward: [3]f32, dt: f32) {
	if s.off || dt <= 0 do return // (no device: still for films)
	if s.look -= dt; s.look < 0 {
		s.look = 0.5
		sounds_read(s)
	}
	if y.on do s.w, s.body = w, y.body
	now: sound.Flit_Now
	if k := nw.index(w, s.body) if s.w == w && s.body != nw.NO_ID else -1; k >= 0 {
		share := f32(0)
		for r, i in w.s.rotors do if r.joint.steers == 0 && nw.Id(r.body) == s.body do share = max(share, own(w).rotors.at[i].share)
		gains := clamp((y.speed - s.speed) / (dt * GYRO_GAIN), -1, 1) if y.on else 0
		s.speed = y.speed if y.on else 0
		want := f32(0) // how hard it works
		if y.on do #partial switch y.state {
		case .Starting:
			want = 0.35 + 0.35 * share
		case .Ready:
			want = 0.5
		case .Rising, .Flying:
			want = 0.7 - 0.15 * y.speed / GYRO_SPEED + 0.3 * gains + 0.3 * clamp(y.climb / GYRO_RISE, -1, 1)
		case .Landing:
			want = 0.4
		}
		s.load += (clamp(want, 0, 1) - s.load) * (1 - math.exp(-dt / 0.22))
		to := w.s.instances[k].at + {0, 1.5, 0} - eye
		away := linalg.length(to)
		side :=
			linalg.dot(to, linalg.normalize(linalg.cross(forward, [3]f32{0, 1, 0}))) /
			max(away, 1) *
			clamp((away - 2) / 3, 0, 1) *
			0.6 // -: on the left (aboard: all round)
		loud := min(1, SOUND_NEAR / max(away, 0.1))
		now = {
			share * share * share,
			s.load,
			{loud * math.sqrt(1 - side), loud * math.sqrt(1 + side)},
		}
	}
	sync.lock(&s.lock)
	s.now = now
	sync.unlock(&s.lock)
	eng.sound_frame(&s.out, dt)
}
