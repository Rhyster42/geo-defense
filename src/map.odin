package main

import "base:runtime"
import "core:math"
import "core:math/rand"
import rl "vendor:raylib"

// The board is a hexagon cut into triangles, longer along the top and bottom
// than down its slanted sides.
//
// Vertices are the triangle corners towers sit on. They use axial coordinates
// (q, r): q steps right along a row, r steps down-right to the next row.
// Row 0 is the middle row; rows run from -HEX_N at the top to HEX_N at the
// bottom. The board is every vertex within Q_LO <= q, q + r <= Q_HI.
//
// Cells are the triangles enemies walk through. {q, r, 0} points down, with
// corners (q,r), (q+1,r), (q,r+1); {q, r, 1} points up, with corners
// (q+1,r), (q,r+1), (q+1,r+1).
//
// Walls run along triangle edges between two vertices and block movement
// between the cells on either side of them.
//
// Enemies come in through the entrance, a gap in the border, and walk to the
// base: the six triangles around one vertex. It's walled in except for one
// side facing the bottom of the board, its door. Reaching it costs lives.

Cell :: [3]int

// Directions an edge runs from its first vertex to its second: right,
// down-right, down-left. With their opposites they're a vertex's six neighbours.
EDGE_DIRS :: [3][2]int{{1, 0}, {0, 1}, {-1, 1}}
HEX_DIRS :: [6][2]int{{1, 0}, {0, 1}, {-1, 1}, {-1, 0}, {0, -1}, {1, -1}}

// Ends of the middle row, which is HEX_L + HEX_N edges long.
Q_LO :: -(HEX_L + HEX_N) / 2
Q_HI :: Q_LO + HEX_L + HEX_N

VERT_COUNT :: (2 * HEX_N + 1) * (HEX_L + HEX_N + 1) - HEX_N * (HEX_N + 1)
CELL_COUNT :: 4 * HEX_N * HEX_L + 2 * HEX_N * HEX_N
BORDER_COUNT :: 2 * HEX_L + 4 * HEX_N
// Arrays index vertices and cells by (q - Q_LO, r + HEX_N).
Q_SPAN :: Q_HI - Q_LO + 1
R_SPAN :: 2 * HEX_N + 1

// Fewest pixels between the entrance and the base, so the route is never trivial.
BASE_MIN_DIST :: 5 * TRI

// A gap in the border where enemies enter: a border edge and the cell inside it.
Portal :: struct {
	a, b: [2]int,
	cell: Cell,
}

// One side of a cell: the edge's two vertices and the cell across it.
Side :: struct {
	a, b: [2]int,
	next: Cell,
}

// Everything on the board, worked out once at startup.
all_verts: [VERT_COUNT][2]int
all_cells: [CELL_COUNT]Cell
border_edges: [BORDER_COUNT]Portal

// blocked[d][i][j]: wall on the edge from vertex (i + Q_LO, j - HEX_N) in direction EDGE_DIRS[d].
blocked: [3][Q_SPAN][R_SPAN]bool

// Steps from each cell to the base, -1 when the base can't be reached. Read with dist_at.
flow_dist: [Q_SPAN][R_SPAN][2]int

// Cells enemies walk from the entrance to the base, in order.
route: [dynamic]Cell
route_on: [Q_SPAN][R_SPAN][2]bool
route_ok: bool

@(init)
init_board :: proc "contextless" () {
	context = runtime.default_context()
	nv, nc, nb := 0, 0, 0
	for r in -HEX_N ..= HEX_N {
		for q in Q_LO ..= Q_HI {
			if in_verts({q, r}) {
				all_verts[nv] = {q, r}
				nv += 1
			}
			for z in 0 ..= 1 {
				c := Cell{q, r, z}
				if !in_grid(c) {continue}
				all_cells[nc] = c
				nc += 1
				for s in cell_sides(c) {
					if in_grid(s.next) {continue}
					border_edges[nb] = {s.a, s.b, c}
					nb += 1
				}
			}
		}
	}
	assert(nv == VERT_COUNT && nc == CELL_COUNT && nb == BORDER_COUNT)
}

// Steps between two vertices along edges: 1 for neighbours.
hex_dist :: proc "contextless" (d: [2]int) -> int {
	return max(abs(d.x), abs(d.y), abs(d.x + d.y))
}

// Rings in from the border: 0 on the border, negative off the board.
border_dist :: proc "contextless" (v: [2]int) -> int {
	return min(HEX_N - abs(v.y), v.x - Q_LO, v.x + v.y - Q_LO, Q_HI - v.x, Q_HI - v.x - v.y)
}

in_verts :: proc "contextless" (v: [2]int) -> bool {
	return border_dist(v) >= 0
}

cell_verts :: proc "contextless" (c: Cell) -> [3][2]int {
	if c.z == 0 {return {{c.x, c.y}, {c.x + 1, c.y}, {c.x, c.y + 1}}}
	return {{c.x + 1, c.y}, {c.x, c.y + 1}, {c.x + 1, c.y + 1}}
}

in_grid :: proc "contextless" (c: Cell) -> bool {
	if c.z != 0 && c.z != 1 {return false}
	for v in cell_verts(c) {
		if !in_verts(v) {return false}
	}
	return true
}

cell_sides :: proc "contextless" (c: Cell) -> [3]Side {
	q, r := c.x, c.y
	if c.z == 0 {
		return {
			{{q, r}, {q + 1, r}, {q, r - 1, 1}},
			{{q, r}, {q, r + 1}, {q - 1, r, 1}},
			{{q + 1, r}, {q, r + 1}, {q, r, 1}},
		}
	}
	return {
		{{q, r + 1}, {q + 1, r + 1}, {q, r + 1, 0}},
		{{q + 1, r}, {q + 1, r + 1}, {q + 1, r, 0}},
		{{q + 1, r}, {q, r + 1}, {q, r, 0}},
	}
}

// The two cells either side of the edge between neighbouring vertices a and b.
// One is off the board when the edge is on the border.
edge_cells :: proc(a, b: [2]int) -> [2]Cell {
	d, v := edge_slot(a, b)
	switch d {
	case 0: return {{v.x, v.y, 0}, {v.x, v.y - 1, 1}}
	case 1: return {{v.x, v.y, 0}, {v.x - 1, v.y, 1}}
	}
	return {{v.x - 1, v.y, 0}, {v.x - 1, v.y, 1}}
}

is_border_edge :: proc(a, b: [2]int) -> bool {
	cs := edge_cells(a, b)
	return in_grid(cs[0]) != in_grid(cs[1])
}

// Where the edge between neighbouring vertices a and b is kept: its
// direction in EDGE_DIRS and the vertex it starts from.
edge_slot :: proc(a, b: [2]int) -> (d: int, from: [2]int) {
	for dir, i in EDGE_DIRS {
		if b - a == dir {return i, a}
		if a - b == dir {return i, b}
	}
	panic("vertices aren't neighbours")
}

edge_blocked :: proc(a, b: [2]int) -> bool {
	d, v := edge_slot(a, b)
	return blocked[d][v.x - Q_LO][v.y + HEX_N]
}

block_edge :: proc(a, b: [2]int) {
	d, v := edge_slot(a, b)
	blocked[d][v.x - Q_LO][v.y + HEX_N] = true
}

dist_at :: proc(c: Cell) -> int {
	return flow_dist[c.x - Q_LO][c.y + HEX_N][c.z]
}

set_dist :: proc(c: Cell, d: int) {
	flow_dist[c.x - Q_LO][c.y + HEX_N][c.z] = d
}

is_route :: proc(c: Cell) -> bool {
	return route_on[c.x - Q_LO][c.y + HEX_N][c.z]
}

// The middle row's midpoint, in q, sits at the middle of the screen.
Q_MID :: f32(Q_LO + Q_HI) / 2

vertex_pos :: proc(v: [2]int) -> Vec2 {
	return {BOARD_CX + TRI * (f32(v.x) + f32(v.y) / 2 - Q_MID), BOARD_CY + TRI * SQRT3 / 2 * f32(v.y)}
}

cell_center :: proc(c: Cell) -> Vec2 {
	vs := cell_verts(c)
	return (vertex_pos(vs[0]) + vertex_pos(vs[1]) + vertex_pos(vs[2])) / 3
}

// Nearest vertex to a point, and how far away it is. Can be off the board.
vertex_near :: proc(p: Vec2) -> (v: [2]int, dist: f32) {
	fr := (p.y - BOARD_CY) / (TRI * SQRT3 / 2)
	fq := (p.x - BOARD_CX) / TRI - fr / 2 + Q_MID
	fs := -fq - fr
	q, r, s := math.round(fq), math.round(fr), math.round(fs)
	// Rounding all three can leave them not summing to zero; fix the one
	// that moved most.
	dq, dr, ds := abs(q - fq), abs(r - fr), abs(s - fs)
	if dq > dr && dq > ds {
		q = -r - s
	} else if dr > ds {
		r = -q - s
	}
	v = {int(q), int(r)}
	return v, rl.Vector2Distance(p, vertex_pos(v))
}

portal_mid :: proc(p: Portal) -> Vec2 {
	return (vertex_pos(p.a) + vertex_pos(p.b)) / 2
}

// Unit vector pointing out of the board through the portal.
portal_out :: proc(p: Portal) -> Vec2 {
	return rl.Vector2Normalize(portal_mid(p) - cell_center(p.cell))
}

// Point just outside the board where enemies appear.
portal_outside :: proc(p: Portal) -> Vec2 {
	return portal_mid(p) + portal_out(p) * STEP
}

is_entrance :: proc(a, b: [2]int) -> bool {
	e := g.entrance
	return (e.a == a && e.b == b) || (e.a == b && e.b == a)
}

// The ring of six vertices around the base: power nodes it comes with, which
// the player's nodes branch out from.
base_corners :: proc() -> (out: [6][2]int) {
	for d, i in HEX_DIRS {out[i] = g.base + d}
	return
}

is_base_corner :: proc(v: [2]int) -> bool {
	return hex_dist(v - g.base) == 1
}

// The base's sides run between neighbouring corners: side i from corner i
// to corner i + 1. Sides 0, 1 and 2 face the bottom of the board, and one of
// those is the door; the rest are walled.
BASE_DOOR_SIDES :: 3

base_side :: proc(i: int) -> (a, b: [2]int) {
	corners := base_corners()
	return corners[i % 6], corners[(i + 1) % 6]
}

// Is the edge from a to b one of the base's sides?
is_base_side :: proc(a, b: [2]int) -> bool {
	return is_base_corner(a) && is_base_corner(b) && hex_dist(b - a) == 1
}

// The triangle inside the door.
base_door_cell :: proc() -> Cell {
	a, b := base_side(g.base_door)
	cs := edge_cells(a, b)
	return is_base_cell(cs[0]) ? cs[0] : cs[1]
}

is_base_cell :: proc(c: Cell) -> bool {
	for v in cell_verts(c) {
		if v == g.base {return true}
	}
	return false
}

// Picked once per game: the entrance anywhere on the border, the base with a
// ring of open board around it, so enemies can get round to its door, which
// of its bottom sides the door is, and the landmarks.
roll_map :: proc() {
	g.entrance = border_edges[rand.int_max(BORDER_COUNT)]
	g.base_door = rand.int_max(BASE_DOOR_SIDES)
	for {
		g.base = all_verts[rand.int_max(VERT_COUNT)]
		if border_dist(g.base) < 2 {continue}
		if rl.Vector2Distance(portal_mid(g.entrance), vertex_pos(g.base)) >= BASE_MIN_DIST {break}
	}
	// Landmarks always leave enemies a way in (see roll_landmarks). Should a
	// roll ever shut them out, try again, and in the end go without.
	for _ in 0 ..< 20 {
		roll_landmarks()
		recompute_flow()
		if route_ok {return}
	}
	clear(&g.landmarks)
}

// Can an enemy cross this side of its cell?
can_cross :: proc(s: Side) -> bool {
	return in_grid(s.next) && !edge_blocked(s.a, s.b)
}

// Rebuild blocked edges, distances to the base, and the route. Call after any layout change.
recompute_flow :: proc() {
	blocked = {}
	for w in g.walls {
		if !w.gate {block_edge(w.a, w.b)}
	}
	for i in 0 ..< 6 {
		if i == g.base_door {continue}
		block_edge(base_side(i))
	}
	for &l in g.landmarks {
		for c in landmark_cells(&l) {
			for s in cell_sides(c) {
				if is_landmark_side(s.a, s.b) {block_edge(s.a, s.b)}
			}
		}
	}
	find_sectors()

	for &plane in flow_dist {
		for &row in plane {row = {-1, -1}}
	}
	queue: [CELL_COUNT]Cell
	head, tail := 0, 0
	for c in all_cells {
		if !is_base_cell(c) {continue}
		set_dist(c, 0)
		queue[tail] = c
		tail += 1
	}
	for head < tail {
		c := queue[head]
		head += 1
		for s in cell_sides(c) {
			n := s.next
			if can_cross(s) && dist_at(n) < 0 {
				set_dist(n, dist_at(c) + 1)
				queue[tail] = n
				tail += 1
			}
		}
	}

	build_route()
}

// Unit vector from cell a's centre to cell b's.
step_dir :: proc(a, b: Cell) -> Vec2 {
	return rl.Vector2Normalize(cell_center(b) - cell_center(a))
}

// Next cell from c toward the base. Of the equally short ways, takes the one
// closest to `heading`, so enemies walk straight lines instead of wandering.
// Steps between triangles zig-zag, so the heading is the sum of the last two.
next_step :: proc(c: Cell, heading: Vec2) -> (next: Cell, ok: bool) {
	d0 := dist_at(c)
	if d0 <= 0 {return}
	best := f32(-1e9)
	for s in cell_sides(c) {
		if !can_cross(s) || dist_at(s.next) != d0 - 1 {continue}
		score := rl.Vector2DotProduct(step_dir(c, s.next), heading)
		if score > best {
			best = score
			next = s.next
			ok = true
		}
	}
	return
}

build_route :: proc() {
	clear(&route)
	route_on = {}
	c := g.entrance.cell
	route_ok = dist_at(c) >= 0
	if !route_ok {return}
	prev := -portal_out(g.entrance)
	last := prev
	for {
		append(&route, c)
		route_on[c.x - Q_LO][c.y + HEX_N][c.z] = true
		n, ok := next_step(c, prev + last)
		if !ok {break}
		prev, last = last, step_dir(c, n)
		c = n
	}
}
