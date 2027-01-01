// A wall torch (2026-12-24): an iron holder on the wall, a stick leaning out of it, its head wrapped
// in pitch-soaked cloth. Its frame: the wall's face at z = 0, z out of the wall, y up, the head's
// middle at y = 0. The flame (assets/effects/torch.json) stands at TORCH_FLAME_AT.
package gen

import sh "../shape"

TORCH_FLAME_AT :: [3]f32{0, 0, 0.225} // m: the flame's foot
TORCH_LOW :: f32(0.55) // m: the stick's lower end below the head

Torch_Material :: enum {
	Iron,
	Wood,
	Head,
}

torch_shapes :: proc(allocator := context.allocator) -> []sh.Shape {
	out := make([]sh.Shape, 5, allocator)
	box :: proc(m: Torch_Material, c, half: [3]f32) -> sh.Shape {
		return {kind = .Box, material = int(m), core = int(m), center = c, size = half, turn = 1}
	}
	stick :: proc(m: Torch_Material, a, b: [3]f32, r: f32) -> sh.Shape {
		return {kind = .Capsule, material = int(m), core = int(m), center = a, size = b, round = r}
	}
	out[0] = box(.Iron, {0, -0.3, 0.007}, {0.035, 0.1, 0.007}) // the plate on the wall
	out[1] = box(.Iron, {0, -0.3, 0.075}, {0.011, 0.011, 0.062}) // its arm
	out[2] = box(.Iron, {0, -0.3, 0.157}, {0.03, 0.018, 0.03}) // the ring the stick stands in
	out[3] = stick(.Wood, {0, -TORCH_LOW, 0.1}, {0, -0.05, 0.215}, 0.018)
	out[4] = stick(.Head, {0, -0.075, 0.208}, {0, 0.015, 0.228}, 0.034)
	return out
}
