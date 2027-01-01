// Far objects, the test program (COST_FOLLOWS_SIZE.md, stage 2): runs past 49 House2s, 100 to 800 m away, and writes the frames, without the
// graphics card. Simple light, no shadows, no upscaler. Raw 2560 x 1440 RGB to stdout (after one line of text: skip 60 bytes).
package main

import "../../engine/world"
import "../../engine/world/scene"
import sh "../../engine/world/shape"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"

WIDE :: 2560
TALL :: 1440
LENS :: 1018.2
HORIZON :: 330

House :: struct {
	pos:    [3]f32,
	cs, sn: f32,
	row:    f32,
}

local :: proc(v: [3]f32, cs, sn: f32) -> [3]f32 {return {
		cs * v.x - sn * v.z,
		v.y,
		sn * v.x + cs * v.z,
	}}
placed :: proc(v: [3]f32, cs, sn: f32) -> [3]f32 {return {
		cs * v.x + sn * v.z,
		v.y,
		-sn * v.x + cs * v.z,
	}}

// odin run src/tools/world_far -- kind(full, whole) samples(a pixel: n x n) first count pairs(0: one after another; n: two frames every n)
main :: proc() {
	num :: proc(i: int) -> int {return strconv.parse_int(os.args[i]) or_else 0}
	kind, SS, first, count, pairs := os.args[1], num(2), num(3), num(4), num(5)
	s, ok := scene.load("assets/scenes/open_view_90.json")
	if !ok do os.exit(1)
	proto: ^scene.Prototype
	for &p in s.protos do if !p.exact && len(p.shapes) > 2000 {proto = &p; break}
	shapes := proto.shapes[:]
	colors, _ := scene.tree_colors(&s, shapes)
	back := make([][3]f32, WIDE * TALL)
	for y in 0 ..< TALL do for x in 0 ..< WIDE {
		c := linalg.lerp([3]f32{0.25, 0.4, 0.7}, [3]f32{0.55, 0.65, 0.8}, clamp(f32(y) / HORIZON, 0, 1))
		if y >= HORIZON do c = linalg.lerp([3]f32{0.30, 0.36, 0.30}, [3]f32{0.12, 0.17, 0.06}, clamp(f32(y - HORIZON) / 120, 0, 1))
		back[y * WIDE + x] = c
	}
	houses: [dynamic]House
	for d in ([]f32{800, 600, 400, 300, 200, 150, 100}) do for h in 0 ..< 7 {
		sx := WIDE * (f32(h) + 0.5) / 7 + 40 * math.sin(d * 1.7 + f32(h) * 2.1)
		yaw := f32(h) * 0.9 + d * 0.013
		append(&houses, House{{(sx - WIDE / 2) * d / LENS, 0, -d}, math.cos(yaw), math.sin(yaw), d})
	}
	img := make([][3]f32, WIDE * TALL)
	out, was := make([]u8, WIDE * TALL * 3), make([]u8, WIDE * TALL * 3)
	sun := linalg.normalize([3]f32{0.55, 0.6, 0.6})
	mid := [3]f32{(proto.lo.x + proto.hi.x) / 2, proto.lo.y, (proto.lo.z + proto.hi.z) / 2}
	for f in 0 ..< count {
		frame := first + f if pairs == 0 else first + f / 2 * pairs + f % 2
		at := f32(frame) / 60
		copy(img, back)
		walker := [3]f32{-19 + 4.8 * at, 40, 14.4 - 3.6 * at} // running, 6 m/s
		rects: [49][4]int
		for hs, number in houses {
			cs, sn := hs.cs, hs.sn
			eye_w := walker - hs.pos
			eye := local(eye_w, cs, sn) + mid
			dist := linalg.length([2]f32{eye_w.x, eye_w.z})
			screen :: proc(lo, hi, mid, eye_w: [3]f32, cs, sn: f32, SS: int) -> (a, b: [2]f32) {
				a, b = 1e30, -1e30
				for c in 0 ..< 8 {
					p := [3]f32 {
						hi.x if c & 1 != 0 else lo.x,
						hi.y if c & 2 != 0 else lo.y,
						hi.z if c & 4 != 0 else lo.z,
					}
					q := placed(p - mid, cs, sn) - eye_w
					at :=
						[2]f32{WIDE / 2 + q.x / -q.z * LENS, HORIZON - q.y / -q.z * LENS} * f32(SS)
					a, b = linalg.min(a, at), linalg.max(b, at)
				}
				return
			}
			a, b := screen(proto.lo - 0.5, proto.hi + 0.5, mid, eye_w, cs, sn, SS)
			x0, y0 := int(math.floor(a.x)) / SS * SS, int(math.floor(a.y)) / SS * SS
			w, hh := (int(b.x) - x0) / SS * SS + SS, (int(b.y) - y0) / SS * SS + SS
			rects[number] = {
				clamp(x0 / SS, 0, WIDE),
				clamp(y0 / SS, 0, TALL),
				clamp((x0 + w) / SS, 0, WIDE),
				clamp((y0 + hh) / SS, 0, TALL),
			}
			if x0 + w <= 0 || x0 >= WIDE * SS do continue
			ts := make([]f32, w * hh, context.temp_allocator)
			who := make([]i32, w * hh, context.temp_allocator)
			nn := make([][3]f32, w * hh, context.temp_allocator)
			cc := make([][3]f32, w * hh, context.temp_allocator)
			for &q in ts do q = 1e30
			for &q in who do q = -1
			ray_dir :: proc(x, y: int, cs, sn: f32, SS: int) -> [3]f32 {
				return linalg.normalize(
					local(
						{
							((f32(x) + 0.5) / f32(SS) - WIDE / 2) / LENS,
							(HORIZON - (f32(y) + 0.5) / f32(SS)) / LENS,
							-1,
						},
						cs,
						sn,
					),
				)
			}
			one := kind == "whole" && dist >= 150
			if one {
				k, weight := whole_near(linalg.normalize(eye - (proto.lo + proto.hi) / 2))
				o: [3]^Whole
				for q in 0 ..< 3 do o[q] = whole_get(k[q], shapes, colors, proto.lo, proto.hi)
				fine := clamp(math.log2(BIAS * dist / LENS / o[0].step), 0, LEVELS - 1)
				level := int(fine)
				fade := fine - f32(level)
				for y in 0 ..< hh do for x in 0 ..< w do if c, m, hit := whole_blend(o, weight, level, fade, eye, ray_dir(x + x0, y + y0, cs, sn, SS)); hit {
					q := y * w + x
					who[q], nn[q], cc[q] = 0, m, c
				}
			} else {
				boxes := shapes
				for bx, j in boxes {
					lo, hi := scene.shape_bounds(bx)
					p, q := screen(lo, hi, mid, eye_w, cs, sn, SS)
					for y in max(int(p.y) - y0, 0) ..= min(int(q.y) - y0, hh - 1) do for x in max(int(p.x) - x0, 0) ..= min(int(q.x) - x0, w - 1) {
						dir := ray_dir(x + x0, y + y0, cs, sn, SS)
						k := y * w + x
						tt: f32
						m: [3]f32
						hit: bool
						tt, m, hit = world.shape_ray(bx, eye, dir, ts[k])
						if hit do ts[k], who[k], nn[k] = tt, i32(j), m
					}
				}
				for &c, k in cc do if who[k] >= 0 {
					c = colors[who[k]]
				}
			}
			for y := 0; y < hh; y += SS do for x := 0; x < w; x += SS {
				X, Y := (x + x0) / SS, (y + y0) / SS
				if x + x0 < 0 || y + y0 < 0 || X >= WIDE || Y >= TALL do continue
				sum: [3]f32
				got: f32
				for j in 0 ..< SS do for i in 0 ..< SS {
					k := (y + j) * w + x + i
					if who[k] < 0 do continue
					m := placed(nn[k], cs, sn)
					sum += cc[k] * (0.25 + 0.1 * m.y + 1.2 * max(linalg.dot(m, sun), 0))
					got += 1
				}
				o := &img[Y * WIDE + X]
				all := f32(SS * SS)
				o^ = (sum + o^ * (all - got)) / all
			}
		}
		for c, i in img do for q in 0 ..< 3 do out[i * 3 + q] = u8(255 * math.pow(clamp(c[q], 0, 1), 1 / 2.2) + 0.5)
		os.write(os.stdout, out)
		if f > 0 && pairs == 0 { 	// how much each house's picture changed since the last frame
			fmt.eprintf("F %d", frame)
			for r in rects {
				sum := 0
				for y in r[1] ..< r[3] do for i in (y * WIDE + r[0]) * 3 ..< (y * WIDE + max(r[2], r[0])) * 3 do sum += abs(int(out[i]) - int(was[i]))
				fmt.eprintf(" %.2f", f32(sum) / f32(max((r[2] - r[0]) * (r[3] - r[1]), 1) * 3))
			}
			fmt.eprintln()
		}
		copy(was, out)
		free_all(context.temp_allocator)
	}
}
