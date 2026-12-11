package main

import rl "vendor:raylib"

// Walls run between power nodes. The base's six corners are nodes it comes
// with; the player places the rest, up to g.node_cap of them.
//
// A node can only go next to an existing one (a base corner, to begin with),
// and placing it builds one wall: a single triangle edge back to whichever
// neighbouring node the pointer is closest to. So every node hangs off
// exactly one other, and the walls grow out from the base like branches.
// Only a node at the tip of a branch can be removed, which keeps every node
// joined back to the base.
//
// A node can be built into a tower (towers.odin), and sold back into one.
Wall :: struct {
	a, b: [2]int, // neighbouring vertices, a before b (see vert_less)
}

wall_index :: proc(a, b: [2]int) -> int {
	lo, hi := wall_ends(a, b)
	for w, i in g.walls {
		if w.a == lo && w.b == hi {return i}
	}
	return -1
}

// Reading order: row by row, left to right.
vert_less :: proc(a, b: [2]int) -> bool {
	return a.y < b.y || (a.y == b.y && a.x < b.x)
}

wall_ends :: proc(a, b: [2]int) -> (lo, hi: [2]int) {
	if vert_less(b, a) {return b, a}
	return a, b
}

// Is there a node at v: one the player placed, or a corner of the base?
is_post :: proc(v: [2]int) -> bool {
	return tower_at(v) >= 0 || is_base_corner(v)
}

nodes_left :: proc() -> int {
	return max(0, g.node_cap - len(g.towers))
}

// Could a wall go on the edge between neighbouring vertices a and b?
can_make_wall :: proc(a, b: [2]int) -> bool {
	if hex_dist(b - a) != 1 || !in_verts(a) || !in_verts(b) {return false}
	// Walls along the board edge would only cover the entrance.
	if is_border_edge(a, b) {return false}
	// The base's sides are walled already, all but its door, which stays open.
	if is_base_side(a, b) {return false}
	return wall_index(a, b) < 0
}

// Is v free for a new node, before thinking about what it would join to?
can_place_node :: proc(v: [2]int) -> bool {
	if g.wave_active || nodes_left() <= 0 {return false}
	return in_verts(v) && v != g.base && !is_post(v)
}

// The node a new one at v would join to: the neighbour of v that's closest to
// p (a board position, usually the pointer), among those it could be walled
// to. ok is false when v can't take a node.
node_anchor :: proc(v: [2]int, p: Vec2) -> (anchor: [2]int, ok: bool) {
	if !can_place_node(v) {return}
	best := f32(1e9)
	for d in HEX_DIRS {
		n := v + d
		if !is_post(n) || !can_make_wall(v, n) {continue}
		dist := rl.Vector2Distance(p, vertex_pos(n))
		if dist < best {
			best = dist
			anchor = n
			ok = true
		}
	}
	return
}

// Can a node go anywhere near here? For marking the spots while placing.
node_spot :: proc(v: [2]int) -> bool {
	_, ok := node_anchor(v, vertex_pos(v))
	return ok
}

// Puts a node on v, walled to its neighbour `anchor`.
place_node :: proc(v, anchor: [2]int) -> bool {
	if !can_place_node(v) || !is_post(anchor) || !can_make_wall(v, anchor) {return false}
	append(&g.towers, Tower{kind = .Node, vert = v, level = 1})
	lo, hi := wall_ends(v, anchor)
	append(&g.walls, Wall{lo, hi})
	recompute_flow()
	burst(vertex_pos(v), COL_WALL, 12, 180)
	burst((vertex_pos(v) + vertex_pos(anchor)) / 2, COL_WALL, 6, 120)
	return true
}

// Puts a node on the vertex nearest p (a board position), walled to the
// neighbour closest to p.
place_node_near :: proc(p: Vec2) -> bool {
	v, _ := vertex_near(p)
	anchor, ok := node_anchor(v, p)
	return ok && place_node(v, anchor)
}

// How many walls meet at v.
wall_count_at :: proc(v: [2]int) -> int {
	n := 0
	for w in g.walls {
		if w.a == v || w.b == v {n += 1}
	}
	return n
}

// A node can come off between waves, once it's no longer a tower, and only
// from the tip of a branch: its one wall is the one it hangs from.
can_remove_node :: proc(i: int) -> bool {
	if i < 0 || i >= len(g.towers) || g.wave_active {return false}
	t := g.towers[i]
	return t.kind == .Node && wall_count_at(t.vert) <= 1
}

remove_node :: proc(i: int) -> bool {
	if !can_remove_node(i) {return false}
	v := g.towers[i].vert
	for j := len(g.walls) - 1; j >= 0; j -= 1 {
		w := g.walls[j]
		if w.a != v && w.b != v {continue}
		a, b := vertex_pos(w.a), vertex_pos(w.b)
		for t in 0 ..= 2 {
			burst(a + (b - a) * (f32(t) / 2), COL_WALL, 3, 120)
		}
		unordered_remove(&g.walls, j)
	}
	ordered_remove(&g.towers, i)
	recompute_flow()
	return true
}
