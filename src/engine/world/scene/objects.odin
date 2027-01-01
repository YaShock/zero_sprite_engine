package scene

// E7 (2026-12-27; before it E2's 64 groups and a uniform block of 512 instances): the instances' records and the tree
// of boxes over them, in one table (Gpu_Scene.instances; shaders/lib/scene.slang's instance_at, node_at), for the passes
// that look for objects (the GI's rays, AO, the lights' shadow rays, the glass). A ray or a query walks the nodes in
// order: a box it misses is left by its `next`, so no stack; what it costs follows the objects near its way, not all.
// Built on the CPU when objects come or go; when they only move their boxes are fitted again, and the tree is built anew
// once that has let the boxes grow by TREE_LOOSE.

import "core:math"
import "core:math/linalg"
import "core:slice"

MAX_INSTANCES :: 16384 // 2.6 MB; an object's number has 16 bits in the upscaler's notes (lib/upscale.slang), so 65,000 at most
TOP_INSTANCES :: 512 // the first ones are in the uniform block as well (bricks.odin's Top_Block): read faster there
TREE_LOOSE :: 1.5
TREE_BINS :: 12

Gpu_Node :: struct #packed {
	lo:       [3]f32,
	instance: u32, // a leaf's; NO_INSTANCE: its two halves follow
	hi:       [3]f32,
	next:     u32, // the node after all of its own
}
#assert(size_of(Gpu_Node) == 32)
NO_INSTANCE :: 0xffffffff
NODES_AT :: MAX_INSTANCES * size_of(Gpu_Instance) // in the table
OBJECTS_SIZE :: NODES_AT + 2 * MAX_INSTANCES * size_of(Gpu_Node)

Object_Tree :: struct {
	nodes:  [dynamic]Gpu_Node,
	parent: [dynamic]i32, // per node
	leaf:   [dynamic]i32, // per instance its node; -1: not in it
	area:   f32, // its inner boxes' surface, all together, when built
	now:    f32, // and since things moved
}

// Over all instances, or those kept
object_tree_build :: proc(t: ^Object_Tree, s: ^Scene, keep: []bool = nil) {
	clear(&t.nodes)
	clear(&t.parent)
	resize(&t.leaf, len(s.instances))
	for &l in t.leaf do l = -1
	t.area = 0
	items := make([dynamic]Tree_Item, 0, len(s.instances), context.temp_allocator)
	for inst, i in s.instances do if keep[i] if keep != nil else !inst.limb do append(&items, Tree_Item{inst.lo, inst.hi, u32(i)})
	if len(items) > 0 do tree_build(t, items[:], -1)
	t.now = t.area
}

// 2026-12-27: these instances moved: their leaves and the boxes over them, no others (WORLD_IN_PIECES.md, stage 2). Returns the nodes
// that changed, in order (temp allocator); all: the tree was built anew
object_tree_moved :: proc(
	t: ^Object_Tree,
	s: ^Scene,
	which: []int,
) -> (
	changed: []int,
	all: bool,
) {
	out := make([dynamic]int, context.temp_allocator)
	for i in which {
		at := t.leaf[i]
		if at < 0 do continue
		t.nodes[at].lo, t.nodes[at].hi = s.instances[i].lo, s.instances[i].hi
		append(&out, int(at))
		for p := t.parent[at]; p >= 0; p = t.parent[p] {
			n, a := &t.nodes[p], &t.nodes[p + 1]
			b := &t.nodes[a.next]
			lo, hi := linalg.min(a.lo, b.lo), linalg.max(a.hi, b.hi)
			if lo == n.lo && hi == n.hi do break
			t.now += box_area(lo, hi) - box_area(n.lo, n.hi)
			n.lo, n.hi = lo, hi
			append(&out, int(p))
		}
	}
	if t.now > TREE_LOOSE * t.area {
		object_tree_build(t, s)
		return nil, true
	}
	slice.sort(out[:])
	return out[:], false
}

object_tree_destroy :: proc(t: ^Object_Tree) {
	delete(t.nodes)
	delete(t.parent)
	delete(t.leaf)
}

@(private = "file")
Tree_Item :: struct {
	lo, hi: [3]f32,
	i:      u32,
}

@(private = "file")
box_area :: proc(lo, hi: [3]f32) -> f32 {
	e := hi - lo
	return e.x * e.y + e.y * e.z + e.z * e.x
}

// Cut where the two halves' surfaces times their counts are least (the usual measure of what rays will meet), along the
// axis the middles spread most on
@(private = "file")
tree_build :: proc(t: ^Object_Tree, items: []Tree_Item, parent: i32) {
	at := len(t.nodes)
	append(&t.nodes, Gpu_Node{instance = items[0].i})
	append(&t.parent, parent)
	if len(items) == 1 do t.leaf[items[0].i] = i32(at)
	NONE_LO :: [3]f32{math.F32_MAX, math.F32_MAX, math.F32_MAX}
	lo, hi, m0, m1 := NONE_LO, -NONE_LO, NONE_LO, -NONE_LO
	for q in items {
		m := (q.lo + q.hi) / 2
		lo, hi, m0, m1 =
			linalg.min(lo, q.lo), linalg.max(hi, q.hi), linalg.min(m0, m), linalg.max(m1, m)
	}
	if len(items) > 1 {
		t.nodes[at].instance = NO_INSTANCE
		t.area += box_area(lo, hi)
		e := m1 - m0
		k := 0 if e.x >= e.y && e.x >= e.z else 1 if e.y >= e.z else 2
		cut := len(items) / 2
		if e[k] > 1e-5 {
			bin_of :: proc(q: Tree_Item, k: int, m0, e: f32) -> int {return min(
					int(((q.lo[k] + q.hi[k]) / 2 - m0) / e * TREE_BINS),
					TREE_BINS - 1,
				)}
			Bin :: struct {
				lo, hi: [3]f32,
				n:      int,
			}
			bins: [TREE_BINS]Bin
			for &b in bins do b.lo, b.hi = NONE_LO, -NONE_LO
			for q in items {
				b := &bins[bin_of(q, k, m0[k], e[k])]
				b.lo, b.hi, b.n = linalg.min(b.lo, q.lo), linalg.max(b.hi, q.hi), b.n + 1
			}
			right: [TREE_BINS]f32 // the cost of all from this bin on
			sum := Bin {
				lo = NONE_LO,
				hi = -NONE_LO,
			}
			#reverse for b, i in bins {
				sum = {linalg.min(sum.lo, b.lo), linalg.max(sum.hi, b.hi), sum.n + b.n}
				right[i] = box_area(sum.lo, sum.hi) * f32(sum.n) if sum.n > 0 else 0
			}
			sum = {
				lo = NONE_LO,
				hi = -NONE_LO,
			}
			best, best_bin := f32(math.F32_MAX), 0
			for b, i in bins[:TREE_BINS - 1] {
				sum = {linalg.min(sum.lo, b.lo), linalg.max(sum.hi, b.hi), sum.n + b.n}
				if sum.n == 0 || sum.n == len(items) do continue
				if cost := box_area(sum.lo, sum.hi) * f32(sum.n) + right[i + 1]; cost < best do best, best_bin = cost, i
			}
			n := 0
			for j in 0 ..< len(items) do if bin_of(items[j], k, m0[k], e[k]) <= best_bin {
				items[n], items[j] = items[j], items[n]
				n += 1
			}
			if n > 0 && n < len(items) do cut = n
		}
		tree_build(t, items[:cut], i32(at))
		tree_build(t, items[cut:], i32(at))
	}
	t.nodes[at].lo, t.nodes[at].hi, t.nodes[at].next = lo, hi, u32(len(t.nodes))
}
