package main

import "core:math"

// A wall between two tower intersections in the same row or column.
// Always stored with a <= b, and never passes over another tower: a wall
// dragged across towers is split at each one, so selling a tower removes
// exactly the walls attached to it.
Wall :: struct {
	a, b: [2]int,
}

wall_index :: proc(a, b: [2]int) -> int {
	for w, i in g.walls {
		if w.a == a && w.b == b {return i}
	}
	return -1
}

// Walls along the board edge would only cover the entrance/exit, so they aren't allowed.
on_same_border :: proc(a, b: [2]int) -> bool {
	if a.x == b.x {return a.x == 0 || a.x == COLS}
	return a.y == 0 || a.y == ROWS
}

can_make_wall :: proc(a, b: [2]int) -> bool {
	if g.wave_active || a == b {return false}
	if a.x != b.x && a.y != b.y {return false}
	if on_same_border(a, b) {return false}
	return tower_at(a) >= 0 && tower_at(b) >= 0
}

// Adds walls from tower a to tower b, split at any towers in between.
make_walls :: proc(a, b: [2]int) -> bool {
	if !can_make_wall(a, b) {return false}
	lo, hi := a, b
	if hi.x < lo.x || hi.y < lo.y {lo, hi = hi, lo}
	step := [2]int{math.sign(hi.x - lo.x), math.sign(hi.y - lo.y)}
	added := false
	prev := lo
	v := lo
	for v != hi {
		v += step
		if tower_at(v) < 0 {continue}
		if wall_index(prev, v) < 0 {
			append(&g.walls, Wall{prev, v})
			added = true
			mid := (vertex_pos(prev) + vertex_pos(v)) / 2
			burst(mid, COL_WALL, 6, 120)
		}
		prev = v
	}
	if added {recompute_flow()}
	return added
}

wall_passes_through :: proc(w: Wall, v: [2]int) -> bool {
	if w.a.x == w.b.x {return v.x == w.a.x && v.y > w.a.y && v.y < w.b.y}
	return v.y == w.a.y && v.x > w.a.x && v.x < w.b.x
}

// A tower was placed on v: split any wall running over it into two.
split_walls_at :: proc(v: [2]int) {
	for i in 0 ..< len(g.walls) {
		w := g.walls[i]
		if wall_passes_through(w, v) {
			g.walls[i].b = v
			append(&g.walls, Wall{v, w.b})
		}
	}
}

// A tower on v was sold: drop every wall attached to it.
remove_walls_at :: proc(v: [2]int) {
	for i := len(g.walls) - 1; i >= 0; i -= 1 {
		w := g.walls[i]
		if w.a == v || w.b == v {unordered_remove(&g.walls, i)}
	}
	recompute_flow()
}

remove_wall :: proc(i: int) {
	w := g.walls[i]
	a, b := vertex_pos(w.a), vertex_pos(w.b)
	for t in 0 ..= 4 {
		burst(a + (b - a) * (f32(t) / 4), COL_WALL, 3, 120)
	}
	unordered_remove(&g.walls, i)
	recompute_flow()
}

// Wall under the given point, or -1.
wall_at_point :: proc(m: Vec2) -> int {
	best := -1
	best_d := wall_hit()
	for w, i in g.walls {
		a, b := vertex_pos(w.a), vertex_pos(w.b)
		d: f32
		if w.a.x == w.b.x {
			if m.y < a.y || m.y > b.y {continue}
			d = abs(m.x - a.x)
		} else {
			if m.x < a.x || m.x > b.x {continue}
			d = abs(m.y - a.y)
		}
		if d <= best_d {
			best_d = d
			best = i
		}
	}
	return best
}

// Wall under the given point, ignoring points close to a tower (those pick the tower).
wall_under :: proc(p: Vec2) -> int {
	if !on_board(p) {return -1}
	v, vd := vertex_near(p)
	if tower_at(v) >= 0 && vd <= tower_hit() {return -1}
	return wall_at_point(p)
}

is_wall_selected :: proc(w: Wall) -> bool {
	sel, ok := g.wall_sel.?
	return ok && sel == w
}
