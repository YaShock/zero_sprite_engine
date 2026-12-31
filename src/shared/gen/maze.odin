// A maze's plan (2026-12-24): nodes of open ground in a square grid joined by passages, rock between
// them. ZSE's (zero_sprite_engine-main/src/demos/rooms/maze.odin: the same draws, so a seed gives the
// same maze). (2 nodes + 1)² tiles: even rows and columns are the walls' strips, odd ones the nodes.
// Every node is reached; some walls more are opened (loops), and plazas of 2 × 2 nodes.
package gen

import "core:math/rand"

Maze :: struct {
	nodes:  int, // along a side
	tiles:  int, // 2 nodes + 1
	rock:   []bool, // row by row (z), x along a row
	plazas: [][2]int, // each one's first node
}

// Outside: rock
maze_rock :: proc(m: Maze, x, z: int) -> bool {
	if x < 0 || z < 0 || x >= m.tiles || z >= m.tiles do return true
	return m.rock[z * m.tiles + x]
}

maze_generate :: proc(
	nodes, plazas: int,
	loops: f32,
	seed: u64,
	allocator := context.allocator,
) -> (
	m: Maze,
) {
	state := rand.create(seed + 5)
	context.random_generator = rand.default_random_generator(&state)
	m.nodes, m.tiles = nodes, 2 * nodes + 1
	m.rock = make([]bool, m.tiles * m.tiles, allocator)
	m.plazas = make([][2]int, plazas, allocator)
	for &r in m.rock do r = true
	open :: proc(m: ^Maze, x, z: int) {m.rock[z * m.tiles + x] = false}
	for j in 0 ..< nodes do for i in 0 ..< nodes do open(&m, 2 * i + 1, 2 * j + 1)
	// depth first from a random node
	seen := make([]bool, nodes * nodes, context.temp_allocator)
	stack := make([dynamic][2]int, context.temp_allocator)
	start := [2]int{rand.int_max(nodes), rand.int_max(nodes)}
	append(&stack, start)
	seen[start.y * nodes + start.x] = true
	for len(stack) > 0 {
		at := stack[len(stack) - 1]
		ways := make([dynamic][2]int, context.temp_allocator)
		for d in ([4][2]int{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			n := at + d
			if n.x >= 0 && n.y >= 0 && n.x < nodes && n.y < nodes && !seen[n.y * nodes + n.x] do append(&ways, d)
		}
		if len(ways) == 0 {
			pop(&stack)
			continue
		}
		d := rand.choice(ways[:])
		n := at + d
		open(&m, 2 * at.x + 1 + d.x, 2 * at.y + 1 + d.y)
		seen[n.y * nodes + n.x] = true
		append(&stack, n)
	}
	for j in 1 ..< m.tiles - 1 do for i in 1 ..< m.tiles - 1 {
		between := (i % 2 == 0) != (j % 2 == 0) // a wall between two nodes, not a corner
		if between && maze_rock(m, i, j) && rand.float32() < loops do open(&m, i, j)
	}
	for &p in m.plazas {
		p = {rand.int_max(nodes - 1), rand.int_max(nodes - 1)}
		for dz in 0 ..= 2 do for dx in 0 ..= 2 do open(&m, 2 * p.x + 1 + dx, 2 * p.y + 1 + dz)
	}
	return
}
