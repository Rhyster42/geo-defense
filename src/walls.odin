package main

import rl "vendor:raylib"

// Walls run between power nodes. The base's six corners are nodes it comes
// with, and so is every corner round a landmark (landmarks.odin): built-in
// nodes. The player places the rest, up to g.node_cap of them.
//
// A node can only go next to an existing one (a built-in one, to begin with),
// and placing it builds one wall: a single triangle edge back to whichever
// neighbouring node the pointer is closest to. So the walls grow out from the
// base like branches.
//
// The gap between two neighbouring nodes can be walled too, for energy. That
// can close a triangle, making it a sector (sectors.odin).
//
// Every node stays joined back to a built-in one by walls: a node or wall
// only comes off if that leaves the rest joined. Built-in nodes never come
// off.
//
// Any node can be built into a tower (towers.odin), and sold back into one,
// built-in ones included.
//
// A wall can be bought into a gate, which enemies walk straight through. It
// still joins its two nodes, so the branch beyond it carries on as before.
Wall :: struct {
	a, b:   [2]int, // neighbouring vertices, a before b (see vert_less)
	gate:   bool,
	bought: bool, // walled across a gap, rather than built with a node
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

// Is there a node at v: one the player placed, or a built-in one?
is_post :: proc(v: [2]int) -> bool {
	return tower_at(v) >= 0 || is_fixed_post(v)
}

// A node the map comes with: a corner of the base or round a landmark.
is_fixed_post :: proc(v: [2]int) -> bool {
	return is_base_corner(v) || is_landmark_corner(v)
}

// Every built-in node.
fixed_posts :: proc(allocator := context.temp_allocator) -> [dynamic][2]int {
	out := make([dynamic][2]int, allocator)
	corners := base_corners()
	append(&out, ..corners[:])
	for v in all_verts {
		if is_landmark_corner(v) {append(&out, v)}
	}
	return out
}

// Is the edge from a to b walled by the map itself: one of the base's walled
// sides, or a landmark's outline?
is_fixed_side :: proc(a, b: [2]int) -> bool {
	if is_base_side(a, b) {
		da, db := base_side(g.base_door)
		return !((a == da && b == db) || (a == db && b == da))
	}
	return is_landmark_side(a, b)
}

// A built-in node only gets an entry in g.towers once it's tapped, so there's
// a tower to build on it. A bare .Node entry there is the same as none.
// Returns the node's index, or -1 when there's no node at v.
node_at :: proc(v: [2]int) -> int {
	if i := tower_at(v); i >= 0 {return i}
	if !is_fixed_post(v) {return -1}
	append(&g.towers, Tower{kind = .Node, vert = v, level = 1})
	return len(g.towers) - 1
}

// The nodes the player has placed: what counts against g.node_cap.
placed_nodes :: proc() -> int {
	n := 0
	for t in g.towers {
		if !is_fixed_post(t.vert) {n += 1}
	}
	return n
}

nodes_left :: proc() -> int {
	return max(0, g.node_cap - placed_nodes())
}

// Could a wall go on the edge between neighbouring vertices a and b?
can_make_wall :: proc(a, b: [2]int) -> bool {
	if hex_dist(b - a) != 1 || !in_verts(a) || !in_verts(b) {return false}
	// Walls along the board edge would only cover the entrance.
	if is_border_edge(a, b) {return false}
	// The base's sides are walled already, all but its door, which stays open.
	if is_base_side(a, b) {return false}
	// So are landmarks' outlines, and inside them there's nothing to wall.
	if in_landmark_edge(a, b) {return false}
	return wall_index(a, b) < 0
}

// Is v free for a new node, before thinking about what it would join to?
can_place_node :: proc(v: [2]int) -> bool {
	if g.wave_active || nodes_left() <= 0 {return false}
	return in_verts(v) && v != g.base && !is_post(v) && !touches_landmark(v)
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
	append(&g.walls, Wall{a = lo, b = hi})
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

// Would every node still be joined to a built-in node by walls with the node
// at `without` taken off, along with its walls, and wall `skip` too? Pass nil
// and -1 to leave either out. Gates join nodes like any wall.
still_joined :: proc(without: Maybe([2]int), skip := -1) -> bool {
	gone, has_gone := without.?
	joined := make(map[[2]int]bool, context.temp_allocator)
	for v in fixed_posts() {joined[v] = true}
	for grew := true; grew; {
		grew = false
		for w, i in g.walls {
			if i == skip || joined[w.a] == joined[w.b] {continue}
			if has_gone && (w.a == gone || w.b == gone) {continue}
			joined[w.a] = true
			joined[w.b] = true
			grew = true
		}
	}
	for t in g.towers {
		if has_gone && t.vert == gone {continue}
		if !joined[t.vert] {return false}
	}
	return true
}

// A node can come off between waves, once it's no longer a tower, as long as
// no other node is joined to a built-in one only through it. Built-in nodes
// stay.
can_remove_node :: proc(i: int) -> bool {
	if i < 0 || i >= len(g.towers) || g.wave_active {return false}
	t := g.towers[i]
	return t.kind == .Node && !is_fixed_post(t.vert) && still_joined(t.vert)
}

// What taking wall w down gives back: for its gate, and for the wall if it
// was bought.
wall_refund :: proc(w: Wall) -> int {
	refund := 0
	if w.gate {refund += gate_refund()}
	if w.bought {refund += int(f32(WALL_COST) * SELL_REFUND)}
	return refund
}

// What removing node i gives back: what its walls give back, and the panels
// in the sectors they wall in.
node_refund :: proc(i: int) -> int {
	v := g.towers[i].vert
	refund := panels_lost(v) * panel_refund()
	for w in g.walls {
		if w.a == v || w.b == v {refund += wall_refund(w)}
	}
	return refund
}

// What taking wall i down gives back, panels it walls in included.
wall_remove_refund :: proc(i: int) -> int {
	return wall_refund(g.walls[i]) + panels_lost(nil, i) * panel_refund()
}

// Takes node i off, and its walls with them, selling their gates (and any
// panels in sectors they wall in: see find_sectors).
remove_node :: proc(i: int) -> bool {
	if !can_remove_node(i) {return false}
	v := g.towers[i].vert
	for j := len(g.walls) - 1; j >= 0; j -= 1 {
		w := g.walls[j]
		if w.a != v && w.b != v {continue}
		// Panels are sold by find_sectors, once the walls are gone.
		g.energy += wall_refund(w)
		burst_wall(w, w.gate ? COL_GATE : COL_WALL)
		ordered_remove(&g.walls, j)
	}
	ordered_remove(&g.towers, i)
	recompute_flow()
	return true
}

// Could the gap between neighbouring nodes a and b be walled? Ignores energy,
// so the gap can still be shown when it can't be afforded.
is_gap :: proc(a, b: [2]int) -> bool {
	return is_post(a) && is_post(b) && can_make_wall(a, b)
}

can_buy_wall :: proc(a, b: [2]int) -> bool {
	return !g.wave_active && g.energy >= WALL_COST && is_gap(a, b)
}

// Walls the gap between a and b. Returns the new wall's index, or -1.
buy_wall :: proc(a, b: [2]int) -> int {
	if !can_buy_wall(a, b) {return -1}
	g.energy -= WALL_COST
	lo, hi := wall_ends(a, b)
	append(&g.walls, Wall{a = lo, b = hi, bought = true})
	recompute_flow()
	burst_wall(g.walls[len(g.walls) - 1], COL_WALL)
	return len(g.walls) - 1
}

// A wall comes down between waves if every node stays joined without it.
can_remove_wall :: proc(i: int) -> bool {
	if i < 0 || i >= len(g.walls) || g.wave_active {return false}
	return still_joined(nil, i)
}

// Takes wall i down, selling its gate and any panel it walls in, and leaves
// a gap.
remove_wall :: proc(i: int) -> bool {
	if !can_remove_wall(i) {return false}
	w := g.walls[i]
	g.energy += wall_refund(w)
	burst_wall(w, w.gate ? COL_GATE : COL_WALL)
	ordered_remove(&g.walls, i)
	recompute_flow()
	return true
}

// Every gap between two nodes that could be walled, each once.
gaps :: proc(allocator := context.temp_allocator) -> [dynamic][2][2]int {
	out := make([dynamic][2][2]int, allocator)
	add :: proc(out: ^[dynamic][2][2]int, v: [2]int) {
		// Each edge leaves exactly one of its ends in one of EDGE_DIRS.
		for d in EDGE_DIRS {
			if is_gap(v, v + d) {append(out, [2][2]int{v, v + d})}
		}
	}
	for v in all_verts {
		if is_post(v) {add(&out, v)}
	}
	return out
}

gate_refund :: proc() -> int {
	return int(f32(GATE_COST) * SELL_REFUND)
}

// Gates go on walls between waves, since they change the route.
can_buy_gate :: proc(i: int) -> bool {
	if i < 0 || i >= len(g.walls) || g.wave_active {return false}
	return !g.walls[i].gate && g.energy >= GATE_COST
}

buy_gate :: proc(i: int) -> bool {
	if !can_buy_gate(i) {return false}
	g.energy -= GATE_COST
	g.walls[i].gate = true
	recompute_flow()
	burst_wall(g.walls[i], COL_GATE)
	return true
}

can_sell_gate :: proc(i: int) -> bool {
	return i >= 0 && i < len(g.walls) && !g.wave_active && g.walls[i].gate
}

// Selling a gate leaves a plain wall.
sell_gate :: proc(i: int) -> bool {
	if !can_sell_gate(i) {return false}
	g.energy += gate_refund()
	g.walls[i].gate = false
	recompute_flow()
	burst_wall(g.walls[i], COL_WALL)
	return true
}

burst_wall :: proc(w: Wall, col: rl.Color) {
	a, b := vertex_pos(w.a), vertex_pos(w.b)
	for t in 0 ..= 2 {
		burst(a + (b - a) * (f32(t) / 2), col, 4, 120)
	}
}

// How far board position p is from the edge between a and b, if it's
// alongside it rather than past an end.
edge_dist :: proc(p: Vec2, a, b: [2]int) -> (d: f32, ok: bool) {
	pa, pb := vertex_pos(a), vertex_pos(b)
	ab := pb - pa
	t := rl.Vector2DotProduct(p - pa, ab) / rl.Vector2DotProduct(ab, ab)
	if t < 0 || t > 1 {return}
	return rl.Vector2Distance(p, pa + ab * t), true
}

// Is p close enough to a node that a tap there is for the node?
near_post :: proc(p: Vec2) -> bool {
	v, vd := vertex_near(p)
	return is_post(v) && vd <= tower_hit()
}

// Wall under the given board position, or -1. Points close to a node pick
// the node instead.
wall_under :: proc(p: Vec2) -> int {
	if near_post(p) {return -1}
	best := -1
	best_d := wall_hit()
	for w, i in g.walls {
		if d, ok := edge_dist(p, w.a, w.b); ok && d <= best_d {
			best_d = d
			best = i
		}
	}
	return best
}

// Gap under the given board position. Points close to a node pick the node
// instead.
gap_under :: proc(p: Vec2) -> (gap: [2][2]int, ok: bool) {
	if near_post(p) {return}
	best_d := wall_hit()
	for e in gaps() {
		if d, along := edge_dist(p, e[0], e[1]); along && d <= best_d {
			best_d = d
			gap = e
			ok = true
		}
	}
	return
}
