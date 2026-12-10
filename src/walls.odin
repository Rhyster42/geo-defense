package main

import rl "vendor:raylib"

// A wall between two posts on one straight line of triangle edges. A post is a
// tower or one of the base's corners (which needs no tower).
// Always stored with a before b (see vert_less), and never passes over another
// post: a wall dragged across posts is split at each one, so selling a tower
// removes exactly the walls attached to it.
Wall :: struct {
	a, b: [2]int,
}

wall_index :: proc(a, b: [2]int) -> int {
	for w, i in g.walls {
		if w.a == a && w.b == b {return i}
	}
	return -1
}

// Reading order: row by row, left to right.
vert_less :: proc(a, b: [2]int) -> bool {
	return a.y < b.y || (a.y == b.y && a.x < b.x)
}

// When a and b are on one line of edges: the step from one vertex to the next
// along it, and how many edges long it is.
line_steps :: proc(a, b: [2]int) -> (step: [2]int, n: int, ok: bool) {
	d := b - a
	if d == {} {return}
	if d.x != 0 && d.y != 0 && d.x != -d.y {return}
	n = max(abs(d.x), abs(d.y))
	return d / n, n, true
}

can_make_wall :: proc(a, b: [2]int) -> bool {
	if g.wave_active {return false}
	step, n, ok := line_steps(a, b)
	if !ok || !is_post(a) || !is_post(b) {return false}
	// Walls along the board edge would only cover the entrance.
	if is_border_edge(a, a + step) {return false}
	// Walls go round the base, not through it.
	for k in 1 ..< n {
		if a + step * k == g.base {return false}
	}
	// The base's sides are walled already, all but its door, which stays
	// open. Walls passing along one leave it out (see make_walls).
	if n == 1 && is_base_side(a, b) {return false}
	return true
}

// Can a wall end here?
is_post :: proc(v: [2]int) -> bool {
	return tower_at(v) >= 0 || is_base_corner(v)
}

// Adds walls from post a to post b, split at any posts in between.
make_walls :: proc(a, b: [2]int) -> bool {
	if !can_make_wall(a, b) {return false}
	lo, hi := a, b
	if vert_less(hi, lo) {lo, hi = hi, lo}
	step, _, _ := line_steps(lo, hi)
	added := false
	prev := lo
	v := lo
	for v != hi {
		v += step
		if !is_post(v) {continue}
		if wall_index(prev, v) < 0 && !is_base_side(prev, v) {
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
	step, n, _ := line_steps(w.a, w.b)
	for k in 1 ..< n {
		if w.a + step * k == v {return true}
	}
	return false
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

// A tower on v was sold: drop every wall attached to it, unless v is a base
// corner, which still holds them up.
remove_walls_at :: proc(v: [2]int) {
	if is_base_corner(v) {return}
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
		ab := b - a
		t := rl.Vector2DotProduct(m - a, ab) / rl.Vector2DotProduct(ab, ab)
		if t < 0 || t > 1 {continue}
		d := rl.Vector2Distance(m, a + ab * t)
		if d <= best_d {
			best_d = d
			best = i
		}
	}
	return best
}

// Wall under the given board position, ignoring points close to a post (those
// pick the post).
wall_under :: proc(p: Vec2) -> int {
	v, vd := vertex_near(p)
	if is_post(v) && vd <= tower_hit() {return -1}
	return wall_at_point(p)
}

is_wall_selected :: proc(w: Wall) -> bool {
	sel, ok := g.wall_sel.?
	return ok && sel == w
}
