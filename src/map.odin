package main

import "core:math"
import "core:math/rand"
import rl "vendor:raylib"

// Cells are the 16x10 squares enemies walk through.
// Vertices are the 17x11 grid intersections towers sit on.
// Walls run along grid lines between two vertices and block movement
// between the cells on either side of them.

// A gap in the board border where enemies enter or leave.
// `dir` points out of the board.
Portal :: struct {
	cell: [2]int,
	dir:  [2]int,
}

DIRS :: [4][2]int{{1, 0}, {0, 1}, {-1, 0}, {0, -1}}

// wall_v[x][y]: wall on vertical line x between rows y and y+1 (blocks (x-1,y) <-> (x,y)).
// wall_h[x][y]: wall on horizontal line y between cols x and x+1 (blocks (x,y-1) <-> (x,y)).
wall_v: [COLS + 1][ROWS]bool
wall_h: [COLS][ROWS + 1]bool

// Steps from each cell to the exit cell, -1 when the exit can't be reached.
flow_dist: [COLS][ROWS]int

// Cells enemies walk from entrance to exit, in order.
route: [dynamic][2]int
route_on: [COLS][ROWS]bool
route_ok: bool

cell_center :: proc(c: [2]int) -> Vec2 {
	return {f32(BOARD_X + c.x * TILE + TILE / 2), f32(BOARD_Y + c.y * TILE + TILE / 2)}
}

vertex_pos :: proc(v: [2]int) -> Vec2 {
	return {f32(BOARD_X + v.x * TILE), f32(BOARD_Y + v.y * TILE)}
}

in_grid :: proc(c: [2]int) -> bool {
	return c.x >= 0 && c.x < COLS && c.y >= 0 && c.y < ROWS
}

in_verts :: proc(v: [2]int) -> bool {
	return v.x >= 0 && v.x <= COLS && v.y >= 0 && v.y <= ROWS
}

// Nearest intersection to the pointer, and how far away it is.
mouse_vertex :: proc() -> (v: [2]int, dist: f32, ok: bool) {
	m := rl.GetMousePosition()
	if m.x < 0 || m.x >= FIELD_W || m.y < HUD_H || m.y >= SCREEN_H {return}
	v = {
		int(math.round((m.x - BOARD_X) / TILE)),
		int(math.round((m.y - BOARD_Y) / TILE)),
	}
	v.x = clamp(v.x, 0, COLS)
	v.y = clamp(v.y, 0, ROWS)
	return v, rl.Vector2Distance(m, vertex_pos(v)), true
}

// Middle of the border segment a portal opens through.
portal_mid :: proc(p: Portal) -> Vec2 {
	return cell_center(p.cell) + Vec2{f32(p.dir.x), f32(p.dir.y)} * (TILE / 2)
}

// Point just outside the board where enemies appear / disappear.
portal_outside :: proc(p: Portal) -> Vec2 {
	return cell_center(p.cell) + Vec2{f32(p.dir.x), f32(p.dir.y)} * TILE
}

is_portal :: proc(c: [2]int, dir: [2]int) -> bool {
	return (g.entrance.cell == c && g.entrance.dir == dir) || (g.exit.cell == c && g.exit.dir == dir)
}

random_portal :: proc() -> Portal {
	switch rand.int_max(4) {
	case 0: return {cell = {0, rand.int_max(ROWS)}, dir = {-1, 0}}
	case 1: return {cell = {COLS - 1, rand.int_max(ROWS)}, dir = {1, 0}}
	case 2: return {cell = {rand.int_max(COLS), 0}, dir = {0, -1}}
	}
	return {cell = {rand.int_max(COLS), ROWS - 1}, dir = {0, 1}}
}

// Entrance and exit are picked once per game, anywhere on the border.
roll_portals :: proc() {
	g.entrance = random_portal()
	for {
		g.exit = random_portal()
		if g.exit.cell != g.entrance.cell {break}
	}
}

// Can an enemy step from cell c in direction d?
can_step :: proc(c: [2]int, d: [2]int) -> bool {
	if !in_grid(c + d) {return false}
	if d.x == 1 {return !wall_v[c.x + 1][c.y]}
	if d.x == -1 {return !wall_v[c.x][c.y]}
	if d.y == 1 {return !wall_h[c.x][c.y + 1]}
	return !wall_h[c.x][c.y]
}

// Rebuild wall edges, distances to the exit, and the route. Call after any layout change.
recompute_flow :: proc() {
	wall_v = {}
	wall_h = {}
	for w in g.walls {
		if w.a.x == w.b.x {
			for y in w.a.y ..< w.b.y {wall_v[w.a.x][y] = true}
		} else {
			for x in w.a.x ..< w.b.x {wall_h[x][w.a.y] = true}
		}
	}

	for x in 0 ..< COLS {
		for y in 0 ..< ROWS {flow_dist[x][y] = -1}
	}
	queue: [COLS * ROWS][2]int
	head, tail := 0, 0
	e := g.exit.cell
	flow_dist[e.x][e.y] = 0
	queue[tail] = e
	tail += 1
	for head < tail {
		c := queue[head]
		head += 1
		for d in DIRS {
			n := c + d
			if can_step(c, d) && flow_dist[n.x][n.y] < 0 {
				flow_dist[n.x][n.y] = flow_dist[c.x][c.y] + 1
				queue[tail] = n
				tail += 1
			}
		}
	}

	build_route()
}

// Direction to step from c toward the exit. Keeps going in `dir` when that is
// just as short, so enemies walk straight lines instead of staircases.
next_step :: proc(c: [2]int, dir: [2]int) -> ([2]int, bool) {
	d0 := flow_dist[c.x][c.y]
	if d0 <= 0 {return {}, false}
	if can_step(c, dir) {
		n := c + dir
		if flow_dist[n.x][n.y] == d0 - 1 {return dir, true}
	}
	for d in DIRS {
		n := c + d
		if can_step(c, d) && flow_dist[n.x][n.y] == d0 - 1 {return d, true}
	}
	return {}, false
}

build_route :: proc() {
	clear(&route)
	route_on = {}
	s := g.entrance.cell
	route_ok = flow_dist[s.x][s.y] >= 0
	if !route_ok {return}
	c := s
	dir := -g.entrance.dir
	for {
		append(&route, c)
		route_on[c.x][c.y] = true
		d, ok := next_step(c, dir)
		if !ok {break}
		dir = d
		c += d
	}
}
