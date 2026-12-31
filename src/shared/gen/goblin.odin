// The maze's goblins (2026-12-24), after ZSE's rooms/camps.glsl and camps.odin (its six kinds, their sizes,
// weapons and dance): a pack round each camp fire. Each is GOBLIN_PARTS stiff parts, made once at its own size in
// their own frames; goblin_pose says where each is at a moment. The camera sees a part's bones melted into one
// another (sh.Shape.bones); its shadow, and what stops the player, is the plain capsule inside.
//
// A goblin's frame: its feet at y = 0, facing z, about 1.1 m tall before its size; x > 0 its weapon's side.
package gen

import sh "../shape"
import "core:math"
import "core:math/linalg"
import "core:math/rand"

GOBLIN_KINDS :: 6 // 0 scrapper (club on the shoulder), 1 brute (iron pot, spiked mace), 2 basher (stone hammer), 3 bone-shaman (hood, femur), 4 runt (studded club dragged), 5 maul-bearer (stone maul, fur)

Goblin_Material :: enum {
	Skin,
	Eye,
	Dark,
	Tooth,
	Cloth,
	Leather,
	Wood,
	Stone,
	Iron,
	Bone,
	Fur,
	Brass,
	Glass,
}

Goblin_Part :: enum {
	Body,
	Head,
	Arm_R,
	Arm_L,
	Fore_R,
	Fore_L,
	Thigh_R,
	Thigh_L,
	Shin_R,
	Shin_L,
	Foot_R,
	Foot_L,
	Weapon,
}
GOBLIN_PARTS :: len(Goblin_Part)

Goblin_Kind :: struct {
	// one of goblins.json's kinds
	size, fat, ears, nose: f32,
	skin:                  [3]f32, // sRGB
}

Goblin_Params :: struct {
	ring:  [2]f32, // m from the fire's middle to a goblin's feet, by chance
	kinds: [GOBLIN_KINDS]Goblin_Kind,
	seed:  u64,
}

Goblin :: struct {
	kind:                                           int,
	at:                                             [3]f32, // its feet
	yaw:                                            f32, // radians: it faces (sin, cos) of it in plan
	size, fat, ears, nose, head, limb, stoop, seed: f32,
	skin:                                           [3]f32, // sRGB
	rides:                                          Maybe(Goblin_Seat), // it sits on something, its hands and feet held there (2026-12-30: the gyrocopter's pilot; goggles on; its weapon's part is its two hands, stiff on the bar)
}

Goblin_Seat :: struct {
	// in its own frame, before its size; [0]: on its x > 0 side
	hips:        [3]f32,
	hands:       [2][3]f32, // the middle of its grip, round a bar along its x
	feet:        [2][3]f32, // its ankles
	lean:        f32, // radians, forwards
	toes:        f32, // radians, up
	pivot, axis: [3]f32, // what the bar turns about, steering
	bar, head:   f32, // radians: how far it and the head turn at full steer
	steer:       f32, // now: -1 (left) .. 1 (right)
}

// Where its joints are at rest (before its size)
@(private = "file")
Rest :: struct {
	hip, knee, ankle: [3]f32, // the right leg's; the left's mirrored
	shoulder:         [3]f32,
	head:             [3]f32,
	elbow, hand:      [2][3]f32, // right, left
	way:              [3]f32, // the weapon's
	long:             f32, // how far it reaches from the hand
}

@(private = "file")
HIPS :: [3]f32{0, 0.47, 0}
@(private = "file")
PIVOT :: [3]f32{0, -0.08, -0.02} // the top of the neck, from the head's middle
@(private = "file")
WRIST :: [3]f32{0, 0.014, -0.044} // from the middle of a grip
@(private = "file")
RIDES_ARM :: f32(0.225) // how long its upper arm is, and the lower: so it still reaches the bar turned away from it

@(private = "file")
rest_of :: proc(g: Goblin) -> (r: Rest) {
	f := g.fat
	r.hip, r.knee, r.ankle =
		{0.09 + 0.03 * f, 0.47, 0}, {0.16 + 0.02 * f, 0.27, 0.07}, {0.13, 0.07, 0.01}
	r.shoulder = {0.2 + 0.04 * f, 0.79, 0}
	r.head = {0, 0.98 - 0.04 * g.stoop, 0.07 + 0.05 * g.stoop}
	r.elbow[1], r.hand[1] = {-0.28, 0.6, 0.02}, {-0.29, 0.41, 0.08}
	switch g.kind {
	case 0:
		r.elbow[0], r.hand[0], r.way, r.long =
			{0.31, 0.62, 0.07}, {0.26, 0.8, 0.18}, {0.02, 0.55, -0.83}, 0.55
	case 1:
		r.elbow[0], r.hand[0], r.way, r.long =
			{0.36, 0.6, 0.02}, {0.36, 0.42, 0.15}, {0.1, -0.5, 0.86}, 0.42
		r.elbow[1], r.hand[1] = {-0.36, 0.6, 0.05}, {-0.34, 0.43, 0.13}
	case 2:
		r.elbow[0], r.hand[0], r.way, r.long =
			{0.34, 0.92, -0.02}, {0.26, 1.12, 0.02}, {-0.05, 0.6, -0.8}, 0.5
		r.elbow[1], r.hand[1] = {-0.28, 0.68, 0.16}, {-0.2, 0.68, 0.34}
	case 3:
		r.elbow[0], r.hand[0], r.way, r.long =
			{0.33, 0.6, 0.1}, {0.3, 0.6, 0.3}, {0.45, 0.75, 0.5}, 0.42
	case 4:
		r.elbow[0], r.hand[0], r.way, r.long =
			{0.3, 0.6, 0}, {0.3, 0.42, -0.04}, {0.1, -0.62, -0.78}, 0.55
	case 5:
		r.elbow[0], r.hand[0], r.way, r.long =
			{0.24, 0.62, 0.2}, {0.07, 0.8, 0.3}, {0, -1, 0}, 0.67
		r.elbow[1], r.hand[1] = {-0.2, 0.6, 0.2}, {0.07, 0.71, 0.3}
	}
	r.way = linalg.normalize(r.way)
	return
}

// The pack round a fire at `at`: one of each kind, facing it, each varied within limits
goblin_pack :: proc(p: Goblin_Params, at: [3]f32, nr: int, out: ^[dynamic]Goblin) {
	state := rand.create(p.seed + u64(nr))
	gen := rand.default_random_generator(&state)
	order := [GOBLIN_KINDS]int{0, 1, 2, 3, 4, 5}
	rand.shuffle(order[:], gen)
	turn := rand.float32_range(0, math.TAU, gen)
	for k, i in order {
		a := turn + math.TAU * f32(i) / GOBLIN_KINDS + rand.float32_range(-0.25, 0.25, gen)
		r := rand.float32_range(p.ring[0], p.ring[1], gen)
		q := p.kinds[k]
		append(
			out,
			Goblin {
				kind = k,
				at = at + r * [3]f32{math.sin(a), 0, math.cos(a)},
				yaw = a + math.PI + rand.float32_range(-0.35, 0.35, gen),
				size = q.size * rand.float32_range(0.88, 1.12, gen),
				fat = clamp(q.fat + rand.float32_range(-0.15, 0.25, gen), 0, 1.15),
				ears = q.ears * rand.float32_range(0.75, 1.3, gen),
				nose = clamp(q.nose + rand.float32_range(-0.2, 0.35, gen), 0, 1.3),
				head = rand.float32_range(0.9, 1.12, gen),
				limb = rand.float32_range(0.85, 1.2, gen),
				stoop = rand.float32(gen),
				skin = q.skin * rand.float32_range(0.92, 1.08, gen),
				seed = rand.float32_range(0, 100, gen),
			},
		)
	}
}

// ---------------------------------------------------------------- its shapes

@(private = "file")
Maker :: struct {
	out:   [dynamic]sh.Shape,
	bones: [dynamic][4]f32,
	from:  [3]f32, // the part's frame's place in the one the numbers are given in
	size:  f32,
}

// A bone (shaders/lib/figure.slang): from a to b, its radius going from ra to rb, melted into those before it over
// k; pressed flat: distances along `flat` count 1 + |flat|² times. ra < 0: cut out instead
@(private = "file")
bone :: proc(m: ^Maker, a, b: [3]f32, ra, rb, k: f32, flat := [3]f32{}) {
	s := m.size
	d := (b - a) * s
	d += flat * linalg.dot(d, flat)
	p := (a - m.from) * s
	append(
		&m.bones,
		[4]f32{p.x, p.y, p.z, ra * s},
		[4]f32{d.x, d.y, d.z, rb * s},
		[4]f32{flat.x, flat.y, flat.z, max(k, 0.001) * s},
	)
}

// An ellipsoid as a bone: along its longest axis, pressed along its shortest
@(private = "file")
blob :: proc(m: ^Maker, c, r: [3]f32, k: f32, cut := false) {
	lo, hi := 0, 0
	for i in 1 ..< 3 {
		if r[i] < r[lo] do lo = i
		if r[i] >= r[hi] do hi = i
	}
	if lo == hi do lo = (hi + 1) % 3
	mid := r[3 - lo - hi]
	along, flat: [3]f32
	along[hi] = r[hi] - mid
	flat[lo] = math.sqrt(max(mid / r[lo] - 1, 0))
	sign: f32 = -1 if cut else 1
	bone(m, c - along, c + along, sign * mid, sign * mid, k, flat)
}

// The bones since the last one, as one shape; a, b, r: the capsule inside it that casts its shadow (r 0: none)
@(private = "file")
figure :: proc(m: ^Maker, mat: Goblin_Material, a: [3]f32 = {}, b: [3]f32 = {}, r: f32 = 0) {
	bones := make([][4]f32, len(m.bones))
	copy(bones, m.bones[:])
	clear(&m.bones)
	s := sh.Shape {
		kind     = .Capsule,
		material = int(mat),
		core     = int(mat),
		center   = (a - m.from) * m.size,
		size     = (b - m.from) * m.size,
		round    = r * m.size,
		bones    = bones,
		fine     = r == 0,
	}
	if r == 0 do s.center, s.size, s.round = bones[0].xyz, bones[0].xyz + {0, 0.001, 0}, 0.001
	append(&m.out, s)
}

@(private = "file")
block :: proc(
	m: ^Maker,
	mat: Goblin_Material,
	c, half: [3]f32,
	turn: matrix[3, 3]f32 = 1,
	fine := true,
) {
	append(
		&m.out,
		sh.Shape {
			kind = .Box,
			material = int(mat),
			core = int(mat),
			center = (c - m.from) * m.size,
			size = half * m.size,
			turn = turn,
			fine = fine,
		},
	)
}

@(private = "file")
ball :: proc(m: ^Maker, mat: Goblin_Material, c: [3]f32, r: f32) {
	append(
		&m.out,
		sh.Shape {
			kind = .Sphere,
			material = int(mat),
			core = int(mat),
			center = (c - m.from) * m.size,
			size = {r * m.size, 0, 0},
			fine = true,
		},
	)
}

// A plain capsule, met directly: next to nothing, unlike bones (what a goblin seen from its own eyes shows, 2026-12-30)
@(private = "file")
rod :: proc(m: ^Maker, mat: Goblin_Material, a, b: [3]f32, r: f32, fine := true) {
	append(
		&m.out,
		sh.Shape {
			kind = .Capsule,
			material = int(mat),
			core = int(mat),
			center = (a - m.from) * m.size,
			size = (b - m.from) * m.size,
			round = r * m.size,
			fine = fine,
		},
	)
}

// A part's shapes, in its own frame (m): body from the hips, head from the top of the neck, a limb down its -y
// from its joint, a foot from its ankle, the weapon up its y from the hand
goblin_shapes :: proc(g: Goblin, part: Goblin_Part, allocator := context.allocator) -> []sh.Shape {
	context.allocator = allocator
	m := Maker {
		out   = make([dynamic]sh.Shape),
		bones = make([dynamic][4]f32, context.temp_allocator),
		size  = g.size,
	}
	r, f, lt := rest_of(g), g.fat, g.limb
	upper, fore := (0.05 + 0.012 * f) * lt, 0.037 * lt
	thigh, shin := (0.07 + 0.025 * f) * lt, 0.045 * lt
	left := part in bit_set[Goblin_Part]{.Arm_L, .Fore_L, .Thigh_L, .Shin_L, .Foot_L}
	arm := 1 if left else 0
	down :: proc(l: f32) -> [3]f32 {return {0, -l, 0}}
	seat, rides := g.rides.?
	switch part {
	case .Body:
		m.from = HIPS
		blob(&m, {0, 0.66, -0.02}, {0.16 + 0.06 * f, 0.19, 0.12 + 0.05 * f}, 0.06)
		blob(
			&m,
			{0, 0.57, 0.04 + 0.04 * f},
			{0.14 + 0.08 * f, 0.13 + 0.03 * f, 0.11 + 0.09 * f},
			0.06,
		)
		blob(&m, {0, 0.47, 0}, {0.14 + 0.05 * f, 0.09, 0.11 + 0.04 * f}, 0.05)
		bone(
			&m,
			{-0.17 - 0.03 * f, 0.79, -0.02},
			{0.17 + 0.03 * f, 0.79, -0.02},
			0.055 + 0.02 * f,
			0.055 + 0.02 * f,
			0.07,
		)
		if !rides do bone(&m, {0, 0.8, -0.01}, r.head + {0, -0.06, -0.02}, 0.06, 0.045, 0.04)
		for x in ([2]f32{1, -1}) {
			bone(&m, r.shoulder * {x, 1, 1}, r.shoulder * {x, 1, 1}, upper, upper, 0.05) // (where the arms and legs begin)
			bone(&m, r.hip * {x, 1, 1}, r.hip * {x, 1, 1}, thigh, thigh, 0.05)
		}
		wide := 0.09 + 0.035 * f
		figure(&m, .Skin, {0, 0.52, 0.01}, {0, 0.72, -0.01}, wide)
		blob(&m, {0, 0.45, 0.005}, {0.168 + 0.057 * f, 0.028, 0.134 + 0.052 * f}, 0)
		figure(&m, .Leather)
		out := 0.125 + 0.05 * f
		for z in ([2]f32{1, -1}) do for x, i in ([3]f32{-0.056, 0, 0.056}) { 	// the loincloth: three rags before, three behind
			l := 0.1 + 0.022 * math.sin(f32(i) * 2.4 + z * 1.3 + g.seed)
			if rides { 	// (on the seat between its thighs)
				block(&m, .Cloth, {x, 0.46, z * (out + 0.6 * l)}, {0.03, 0.6 * l, 0.005}, linalg.matrix3_rotate(f32(1.45) * z, [3]f32{1, 0, 0}))
				continue
			}
			block(&m, .Cloth, {x, 0.435 - l, z * (out + 0.012 + 0.004 * f32(i % 2))}, {0.03, l, 0.005}, linalg.matrix3_rotate(-0.1 * z, [3]f32{1, 0, 0}))
		}
		if g.kind == 3 {
			blob(&m, {0, 0.79, -0.02}, {0.27, 0.075, 0.17}, 0) // the hood's short cape
			figure(&m, .Cloth)
		} else if g.kind == 5 {
			blob(&m, {0.21, 0.8, -0.03}, {0.1, 0.07, 0.11}, 0)
			for i in 0 ..< 6 {
				a := f32(i) * 1.05
				bone(
					&m,
					{0.21 + 0.07 * math.cos(a), 0.79, -0.03 + 0.08 * math.sin(a)},
					{0.21 + 0.13 * math.cos(a), 0.74, -0.03 + 0.14 * math.sin(a)},
					0.035,
					0.006,
					0.02,
				)
			}
			figure(&m, .Fur)
		}
	case .Head:
		// (numbers from the head's middle, in its own size)
		m.from, m.size = PIVOT / g.head, g.size * g.head
		blob(&m, {0, 0.02, -0.01}, {0.12, 0.105, 0.12}, 0.04)
		blob(&m, {0, -0.055, 0.04}, {0.1, 0.06, 0.085}, 0.04)
		bone(&m, {-0.06, 0.03, 0.095}, {0.06, 0.03, 0.095}, 0.022, 0.022, 0.02)
		tip := [3]f32{0, -0.005, 0.15 + 0.07 * g.nose}
		bone(&m, {0, 0.02, 0.11}, tip, 0.028, 0.02, 0.015)
		bone(&m, tip, tip + {0, -0.04, 0.005}, 0.02, 0.011, 0.015)
		bone(&m, {0, -0.06, -0.02}, {0, -0.06, -0.02}, 0.045, 0.045, 0.03) // the neck's end
		if rides {
			bone(&m, {0, -0.06, -0.02}, [3]f32{0, 0.79, -0.01} - r.head, 0.045, 0.06, 0.03)
		} else { 	// (the neck: with the head out of the way of who looks out of it)
			for x in ([2]f32{1, -1}) do bone(&m, {x * 0.045, 0, 0.1}, {x * 0.045, 0, 0.1}, -0.028, -0.028, 0.01)
		}
		bone(&m, {-0.065, -0.068, 0.125}, {0.065, -0.068, 0.125}, -0.008, -0.008, 0.006)
		figure(&m, .Skin, {0, 0.03, -0.01}, {0, -0.03, 0.01}, 0.088)
		for x in ([2]f32{1, -1}) {
			bone(
				&m,
				{x * 0.1, 0.01, -0.01},
				{x * (0.17 + 0.15 * g.ears), 0.07 + 0.03 * g.ears, -0.06},
				0.045,
				0.004,
				0,
				{0, 0, 1.2247},
			)
			figure(&m, .Skin)
			if !rides { 	// (else behind dark glass)
				ball(&m, .Eye, {x * 0.045, 0, 0.096}, 0.021)
				bone(
					&m,
					{x * 0.045, -0.009, 0.1155},
					{x * 0.045, 0.009, 0.1155},
					0.0035,
					0.0035,
					0,
				)
				figure(&m, .Dark)
			}
			bone(&m, {x * 0.04, -0.075, 0.112}, {x * 0.05, -0.03, 0.13}, 0.011, 0.003, 0)
			figure(&m, .Tooth)
		}
		if rides { 	// flying goggles: a strap round the head, leather cups, brass eyepieces, dark glass: plain shapes but for the strap
			blob(&m, {0, 0.012, -0.01}, {0.1315, 0.027, 0.1315}, 0)
			figure(&m, .Leather)
			rod(&m, .Leather, {-0.03, 0.02, 0.128}, {0.03, 0.02, 0.128}, 0.011)
			for x in ([2]f32{1, -1}) {
				c := [3]f32{x * 0.051, 0.002, 0.1}
				rod(&m, .Leather, c - {0, 0, 0.02}, c, 0.047)
				rod(&m, .Brass, c, c + {0, 0, 0.018}, 0.037)
				ball(&m, .Glass, c + {0, 0, 0.0315}, 0.0305)
			}
		}
		if g.kind == 1 { 	// an iron pot with a spike
			blob(&m, {0, 0.085, -0.01}, {0.142, 0.085, 0.142}, 0)
			blob(&m, {0, 0.045, -0.01}, {0.158, 0.014, 0.158}, 0.01)
			bone(&m, {0, 0.15, -0.01}, {0, 0.25, -0.05}, 0.022, 0.003, 0.015)
			figure(&m, .Iron)
		} else if g.kind == 3 { 	// a rag hood, open before the face
			blob(&m, {0, 0.02, -0.02}, {0.148, 0.143, 0.15}, 0)
			bone(&m, {0, -0.02, 0.2}, {0, -0.02, 0.13}, -0.12, -0.105, 0.01)
			figure(&m, .Cloth)
		}
	case .Arm_R, .Arm_L:
		if rides {
			rod(&m, .Skin, {}, down(RIDES_ARM), 0.044, false)
			break
		}
		at := r.shoulder * [3]f32{-1 if left else 1, 1, 1}
		bone(&m, {}, down(linalg.length(r.elbow[arm] - at)), upper, fore, 0)
		figure(&m, .Skin)
	case .Fore_R, .Fore_L:
		if rides {
			rod(&m, .Skin, {}, down(RIDES_ARM), 0.036, false)
			break
		}
		l := linalg.length(r.hand[arm] - r.elbow[arm])
		bone(&m, {}, down(l), fore, 0.03 * lt, 0)
		bone(&m, down(l), down(l), 0.05 * lt, 0.05 * lt, 0.03)
		figure(&m, .Skin, {}, down(l), 0.026 * lt)
	case .Thigh_R, .Thigh_L:
		l := linalg.length(r.knee - r.hip)
		bone(&m, {}, down(l), thigh, shin, 0)
		figure(&m, .Skin, {}, down(l), shin * 0.9)
	case .Shin_R, .Shin_L:
		l := linalg.length(r.ankle - r.knee)
		bone(&m, {}, down(l), shin, 0.03 * lt, 0)
		figure(&m, .Skin, {}, down(l), 0.027 * lt)
	case .Foot_R, .Foot_L:
		bone(&m, {}, {}, 0.032 * lt, 0.032 * lt, 0.03)
		blob(&m, {0.01 * (-1 if left else 1), -0.035, 0.06}, {0.055, 0.035, 0.11}, 0.04)
		figure(&m, .Skin)
	case .Weapon:
		if rides { 	// both hands, closed round the bar: a palm, four fingers and a thumb each
			m.from = seat.pivot
			for hand, k in seat.hands {
				x: f32 = 1 if k == 0 else -1
				rod(
					&m,
					.Skin,
					hand + {-0.027, 0.018, -0.025},
					hand + {0.027, 0.018, -0.025},
					0.023,
					false,
				)
				for i in 0 ..< 4 {
					u := 0.0235 * (f32(i) - 1.5)
					rod(&m, .Skin, hand + {u, 0.034, -0.012}, hand + {u, -0.01, 0.033}, 0.0122)
				}
				rod(
					&m,
					.Skin,
					hand + {-0.03 * x, 0.004, -0.032},
					hand + {-0.05 * x, -0.02, -0.006},
					0.0135,
				)
			}
			break
		}
		l := r.long
		up :: proc(y: f32) -> [3]f32 {return {0, y, 0}}
		stick :: proc(m: ^Maker, l, ra, rb: f32) {
			bone(m, up(-0.1), up(l), ra, rb, 0)
		}
		switch g.kind {
		case 0:
			stick(&m, l, 0.02, 0.055)
			for i in 0 ..< 5 {
				a, y := 2.4 * f32(i), l * (0.5 + 0.11 * f32(i))
				c := [3]f32{0.035 * math.cos(a), y, 0.035 * math.sin(a)}
				bone(&m, c, c, 0.028, 0.028, 0.02)
			}
			figure(&m, .Wood, up(-0.05), up(l), 0.028)
		case 1:
			stick(&m, l, 0.02, 0.022)
			figure(&m, .Wood, up(-0.05), up(l), 0.018)
			c := up(l + 0.05)
			bone(&m, c, c, 0.07, 0.07, 0)
			for i in 0 ..< 11 { 	// spikes, spread evenly but for where the handle is
				y := 1 - 1.75 * (f32(i) + 0.5) / 11
				a, w := 2.39996 * f32(i), math.sqrt(max(1 - y * y, 0))
				bone(
					&m,
					c,
					c + 0.135 * [3]f32{w * math.cos(a), y, w * math.sin(a)},
					0.032,
					0.002,
					0.004,
				)
			}
			figure(&m, .Iron, c, c + {0, 0.01, 0}, 0.065)
		case 2:
			stick(&m, l + 0.05, 0.022, 0.02)
			figure(&m, .Wood, up(-0.05), up(l), 0.018)
			blob(&m, up(l), {0.045, 0.085, 0.085}, 0)
			figure(&m, .Leather)
			block(&m, .Stone, up(l), {0.135, 0.062, 0.068}, 1, false)
		case 3:
			stick(&m, l, 0.022, 0.026)
			for q in ([3][4]f32{{0.03, l, 0, 0.042}, {-0.035, l - 0.01, 0, 0.036}, {0, -0.12, 0, 0.038}}) do bone(&m, q.xyz, q.xyz, q.w, q.w, 0.03)
			figure(&m, .Bone, up(-0.05), up(l), 0.02)
		case 4:
			stick(&m, l, 0.022, 0.055)
			figure(&m, .Wood, up(-0.05), up(l), 0.026)
			for i in 0 ..< 9 {
				t, a := 0.42 + 0.065 * f32(i), 2.4 * f32(i)
				o, w, y :=
					[3]f32{math.cos(a), 0, math.sin(a)}, 0.022 + 0.033 * t, -0.1 + (l + 0.1) * t
				bone(&m, up(y) + o * w * 0.7, up(y) + o * (w + 0.035), 0.006, 0.003, 0)
			}
			figure(&m, .Iron)
		case 5:
			stick(&m, l, 0.025, 0.025)
			figure(&m, .Wood, up(-0.05), up(l), 0.02)
			blob(&m, up(l), {0.16, 0.11, 0.12}, 0)
			figure(&m, .Stone, up(l) - {0.05, 0, 0}, up(l) + {0.05, 0, 0}, 0.095)
			blob(&m, up(l), {0.04, 0.122, 0.132}, 0)
			figure(&m, .Leather)
		}
	}
	return m.out[:]
}

// ---------------------------------------------------------------- its dance

Goblin_Place :: struct {
	at:   [3]f32,
	turn: matrix[3, 3]f32,
}

// Smooth chance, about -1 .. 1, a new value each 1
@(private = "file")
waver :: proc(x: f32) -> f32 {
	at :: proc(i: f32) -> f32 {return 2 * f32(sh.pcg(u32(i32(i))) & 0xffff) / 65535 - 1}
	i := math.floor(x)
	f := x - i
	return math.lerp(at(i), at(i + 1), f * f * (3 - 2 * f))
}

// a limb's frame: down its -y, bent towards its z
@(private = "file")
along :: proc(a, b, bend: [3]f32) -> matrix[3, 3]f32 {
	y := linalg.normalize(a - b)
	z := linalg.normalize(bend - y * linalg.dot(bend, y) + {0, 0, 1e-5})
	x := linalg.cross(y, z)
	return {x.x, y.x, z.x, x.y, y.y, z.y, x.z, y.z, z.z}
}

// the joint between two lengths from a to b, on the bend's side (b pulled in where they don't reach)
@(private = "file")
joint :: proc(a: [3]f32, b: ^[3]f32, la, lb: f32, bend: [3]f32) -> [3]f32 {
	d := b^ - a
	l := linalg.length(d)
	if l > 0.999 * (la + lb) do l, b^ = 0.999 * (la + lb), a + d * (0.999 * (la + lb) / l)
	d = linalg.normalize(d)
	x := clamp((la * la - lb * lb + l * l) / (2 * l), -la, la)
	side := bend - d * linalg.dot(bend, d)
	return a + d * x + linalg.normalize(side + {0, 0, 1e-5}) * math.sqrt(max(la * la - x * x, 0))
}

// Sitting (its seat's frame: its `at` and yaw): still but for steering: the hands go with the bar, the arms after them, the head looks that way
@(private = "file")
goblin_ride :: proc(g: Goblin, seat: Goblin_Seat) -> (out: [Goblin_Part]Goblin_Place) {
	r := rest_of(g)
	rx :: proc(a: f32) -> matrix[3, 3]f32 {return linalg.matrix3_rotate(a, [3]f32{1, 0, 0})}
	on :: proc(hips: [3]f32, body: matrix[3, 3]f32, q: [3]f32) -> [3]f32 {return(
			hips +
			body * (q - HIPS) \
		)}
	body, bar := rx(seat.lean), linalg.matrix3_rotate(-seat.bar * seat.steer, seat.axis)
	out[.Body] = {seat.hips, body}
	out[.Head] = {
		on(seat.hips, body, r.head + PIVOT),
		linalg.matrix3_rotate(-seat.head * seat.steer, [3]f32{0, 1, 0}) * rx(0.04),
	}
	out[.Weapon] = {seat.pivot, bar}
	for k in 0 ..< 2 {
		x: f32 = 1 if k == 0 else -1
		mirror := [3]f32{x, 1, 1}
		bend := [3]f32{0.6 * x, -1, -0.2} // elbows down and a little out
		a, hand :=
			on(seat.hips, body, r.shoulder * mirror),
			seat.pivot +
			bar * (seat.hands[k] + WRIST - seat.pivot)
		elbow := joint(a, &hand, RIDES_ARM, RIDES_ARM, bend)
		out[.Arm_R if k == 0 else .Arm_L] = {a, along(a, elbow, bend)}
		out[.Fore_R if k == 0 else .Fore_L] = {elbow, along(elbow, hand, bend)}
		bend = {0.25 * x, 1, 0.3} // knees up
		foot := seat.feet[k]
		a = on(seat.hips, body, r.hip * mirror)
		knee := joint(
			a,
			&foot,
			linalg.length(r.knee - r.hip),
			linalg.length(r.ankle - r.knee),
			bend,
		)
		out[.Thigh_R if k == 0 else .Thigh_L] = {a, along(a, knee, bend)}
		out[.Shin_R if k == 0 else .Shin_L] = {knee, along(knee, foot, bend)}
		out[.Foot_R if k == 0 else .Foot_L] = {
			foot,
			linalg.matrix3_rotate(0.12 * x, [3]f32{0, 1, 0}) * rx(-seat.toes),
		}
	}
	all := linalg.matrix3_rotate(g.yaw, [3]f32{0, 1, 0})
	for &q in out do q = {g.at + all * (q.at * g.size), all * q.turn}
	return
}

// The pilot of a house file's object, in the object's frame
goblin_pilot :: proc(p: Goblin_Params, h: House_Pilot) -> Goblin {
	q := p.kinds[clamp(h.kind, 0, GOBLIN_KINDS - 1)]
	g := Goblin {
		kind  = h.kind,
		yaw   = math.to_radians(h.yaw),
		size  = q.size * h.size,
		fat   = q.fat,
		ears  = q.ears,
		nose  = q.nose,
		head  = 1,
		limb  = 1,
		stoop = 0.3,
		seed  = 3,
		skin  = q.skin,
	}
	back := linalg.matrix3_rotate(-g.yaw, [3]f32{0, 1, 0})
	seat := Goblin_Seat {
		hips = back * h.hips / g.size,
		lean = math.to_radians(h.lean),
		toes = math.to_radians(h.toes),
	}
	for k in 0 ..< 2 do seat.hands[k], seat.feet[k] = back * h.hands[k] / g.size, back * h.feet[k] / g.size
	seat.pivot, seat.axis =
		back * h.pivot / g.size, linalg.normalize(back * h.axis) if h.axis != {} else {0, 1, 0}
	seat.bar, seat.head = math.to_radians(h.bar), math.to_radians(h.head)
	g.rides = seat
	return g
}

// Where its parts are at t (seconds), in the frame its `at` is in. ZSE's dance: it hops from one leg to the other,
// each to its own beat, the free leg kicked up, its knees giving on landing; it swings round on its feet with the
// steps, leans from the raised leg, throws its head about and heaves its weapon to the beat, now wilder, now less
goblin_pose :: proc(g: Goblin, t: f32) -> (out: [Goblin_Part]Goblin_Place) {
	if seat, rides := g.rides.?; rides do return goblin_ride(g, seat)
	s, r := g.seed, rest_of(g)
	step := 0.36 + 0.1 * (0.618 * s - math.floor(0.618 * s))
	p := t / step + s
	n := math.floor(p)
	u := p - n
	bump :: proc(u, a, b: f32) -> f32 {return math.sin(math.PI * clamp((u - a) / (b - a), 0, 1))}
	hard := 0.65 + 0.35 * math.smoothstep(f32(-0.3), 0.4, waver(0.13 * t + 5.3 * s))
	lift := 0.07 * hard * bump(u, 0, 0.3)
	leg := hard * math.smoothstep(f32(0.12), 0.4, u) * (1 - math.smoothstep(f32(0.78), 1, u))
	dip := 0.055 * hard * bump(u, 0.28, 0.6) + 0.035 * hard * bump(u, 0.86, 1)
	right := int(n) % 2 == 0
	raised := [2]f32{leg if right else 0, 0 if right else leg}
	swing := math.sin(math.PI * (p - 0.25))
	lean := 0.1 * waver(0.3 * t + s) - 0.12 * (leg if right else -leg)
	look := waver(0.35 * t + 3.1 * s)
	turn := 0.7 * math.sign(look) * math.smoothstep(f32(0.15), 0.5, abs(look)) + 0.2 * swing
	breath := math.sin(math.TAU * t / (1.1 + 0.01 * s) + s)
	nod := 0.06 * breath + 2 * dip
	a := 2.2 * math.sin(math.PI * p + s) * hard // the weapon's heave

	// what each kind does with it, and the free arm pumped with the steps
	hands, way := r.hand, r.way
	rx :: proc(v: [3]f32, a: f32) -> [3]f32 {return linalg.matrix3_rotate(a, [3]f32{1, 0, 0}) * v}
	rz :: proc(v: [3]f32, a: f32) -> [3]f32 {return linalg.matrix3_rotate(a, [3]f32{0, 0, 1}) * v}
	if g.kind != 1 && g.kind != 5 {
		pump := raised[0] - raised[1]
		hands[1] += {-0.03 * abs(pump), 0.13 * pump, 0.05 * pump}
	}
	switch g.kind {
	case 0:
		hands[0].y += 0.035 * a; way = rx(way, -0.15 * a)
	case 1:
		hands[0].z += 0.05 * a; way = rx(way, 0.35 * a)
	case 2:
		hands[0].y += 0.04 * a; way = rx(way, -0.2 * a); hands[1].z -= 0.04 * a
	case 3:
		hands[0] += [3]f32{0.04, 0.07, 0} * a; way = rz(way, -0.4 * a); nod -= 0.12 * max(a, 0)
	case 4:
		hands[0].y += 0.03 * max(a, 0); way = rx(way, -0.22 * max(a, 0))
	case 5:
		hands[0].y += 0.015 * a; hands[1].y += 0.015 * a; way = rz(way, 0.08 * a)
	}

	hips := HIPS + {0.05 * (raised[1] - raised[0]), lift - dip, 0}
	body := linalg.matrix3_rotate(-lean, [3]f32{0, 0, 1})
	on :: proc(hips: [3]f32, body: matrix[3, 3]f32, q: [3]f32) -> [3]f32 {return(
			hips +
			body * (q - HIPS) \
		)}
	out[.Body] = {hips, body}
	out[.Head] = {
		on(hips, body, r.head + PIVOT),
		body *
		linalg.matrix3_rotate(turn, [3]f32{0, 1, 0}) *
		linalg.matrix3_rotate(nod, [3]f32{1, 0, 0}),
	}
	for k in 0 ..< 2 {
		x: f32 = 1 if k == 0 else -1
		// an arm
		mirror := [3]f32{x, 1, 1}
		at := r.shoulder * mirror
		la, lb := linalg.length(r.elbow[k] - at), linalg.length(r.hand[k] - r.elbow[k])
		bend := body * (r.elbow[k] - (at + r.hand[k]) / 2)
		a0, hand := on(hips, body, at), on(hips, body, hands[k])
		elbow := joint(a0, &hand, la, lb, bend)
		out[.Arm_R if k == 0 else .Arm_L] = {a0, along(a0, elbow, bend)}
		out[.Fore_R if k == 0 else .Fore_L] = {elbow, along(elbow, hand, bend)}
		if k == 0 {
			w := body * way
			out[.Weapon] = {
				hand,
				along(hand + w, hand, {1, 0, 0} if abs(w.x) < 0.9 else {0, 0, 1}),
			}
		}
		// a leg: its foot on the ground, or raised with the knee before it
		up := raised[k]
		la, lb = linalg.length(r.knee - r.hip), linalg.length(r.ankle - r.knee)
		bend = {0.05 * x * (1 - up), 0, 0.09}
		a0 = on(hips, body, r.hip * mirror)
		foot := r.ankle * mirror + {0, lift + 0.2 * up, 0.1 * up}
		knee := joint(a0, &foot, la, lb, bend)
		out[.Thigh_R if k == 0 else .Thigh_L] = {a0, along(a0, knee, bend)}
		out[.Shin_R if k == 0 else .Shin_L] = {knee, along(knee, foot, bend)}
		out[.Foot_R if k == 0 else .Foot_L] = {
			foot,
			linalg.matrix3_rotate(0.5 * up, [3]f32{1, 0, 0}) *
			linalg.matrix3_rotate(0.2 * x, [3]f32{0, 1, 0}),
		}
	}
	all := linalg.matrix3_rotate(
		g.yaw + 0.35 * hard * swing + 0.12 * waver(0.08 * t + 7.7 * s),
		[3]f32{0, 1, 0},
	)
	for &q in out do q = {g.at + all * (q.at * g.size), all * q.turn}
	return
}
