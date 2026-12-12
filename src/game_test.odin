// Tests need core:testing (and through it core:os), which has no web build.
#+build !js
package main

// Headless tests for the game logic: pathing, nodes and walls, economy and
// whole waves. Nothing here opens a window or draws.
//
// The game keeps its state in the global `g`, so tests must run one at a time:
//
//	odin test src -define:ODIN_TEST_THREADS=1
//
// Board coordinates are axial (see map.odin): rows run from r = -6 at the top
// to r = 6 at the bottom, q steps right along a row, and the middle row runs
// from q = Q_LO (-8) to Q_HI (9).

import "core:math/rand"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import rl "vendor:raylib"

// A top border edge left of the middle, and the cell inside it.
TOP_ENTRANCE :: Portal{a = {2, -6}, b = {3, -6}, cell = {2, -6, 0}}
// Three rows below the middle, near the centre line. Its six corners are
// (0,3), (-1,4), (-2,4), (-2,3), (-1,2) and (0,2).
TEST_BASE :: [2]int{-1, 3}
// Its bottom side, from (-1,4) to (-2,4), is the door.
TEST_DOOR :: 1

// Fresh game with a fixed entrance and base, no landmarks, a fixed seed,
// plenty of energy and plenty of nodes, so results don't depend on random
// rolls.
setup :: proc(entrance := TOP_ENTRANCE, base := TEST_BASE, door := TEST_DOOR, energy := 100_000, nodes := 1000) {
	rand.reset(u64(1))
	reset_game()
	clear(&g.landmarks)
	g.entrance = entrance
	g.base = base
	g.base_door = door
	g.energy = energy
	g.node_cap = nodes
	recompute_flow()
}

// Free everything the game allocated so nothing carries over into the next test.
teardown :: proc() {
	delete(g.enemies)
	delete(g.towers)
	delete(g.projectiles)
	delete(g.particles)
	delete(g.walls)
	delete(g.sectors)
	delete(g.panels)
	delete(g.landmarks)
	delete(g.queue)
	delete(route)
	g = {}
	route = nil
	view = {
		scale = 1,
		dpr   = 1,
	}
	reset_board_view()
}

// Puts a landmark on the given cells, skipping the rules for rolling them.
add_landmark :: proc(kind: Landmark_Kind, cells: []Cell) {
	l := Landmark{kind = kind, size = len(cells)}
	copy(l.cells[:], cells)
	append(&g.landmarks, l)
	recompute_flow()
}

// Places nodes in a straight line from the node `from`, each walled to the one
// before. Returns whether all of them went down.
chain :: proc(from, dir: [2]int, n: int) -> bool {
	prev := from
	for _ in 0 ..< n {
		if !place_node(prev + dir, prev) {return false}
		prev += dir
	}
	return true
}

// A tower on v, skipping the node rules: puts a node there first if there
// isn't one. For tests about combat rather than building.
build :: proc(v: [2]int, kind := Tower_Kind.Pulse) -> bool {
	i := tower_at(v)
	if i < 0 {
		if !in_verts(v) || v == g.base || is_base_corner(v) {return false}
		append(&g.towers, Tower{kind = .Node, vert = v, level = 1})
		i = len(g.towers) - 1
	}
	return build_tower(i, kind)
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

// A straight wall from a to b, skipping the node rules: a node on every
// vertex along it and a wall on every edge, leaving out the base's sides.
// For tests about pathing rather than building.
lay_wall :: proc(t: ^testing.T, a, b: [2]int, loc := #caller_location) {
	step, n, ok := line_steps(a, b)
	testing.expectf(t, ok, "%v to %v isn't a line", a, b, loc = loc)
	for k in 0 ..= n {
		v := a + step * k
		if !is_post(v) {append(&g.towers, Tower{kind = .Node, vert = v, level = 1})}
		if k == 0 {continue}
		u := v - step
		if is_base_side(u, v) {continue}
		testing.expectf(t, can_make_wall(u, v), "no wall can go from %v to %v", u, v, loc = loc)
		lo, hi := wall_ends(u, v)
		append(&g.walls, Wall{a = lo, b = hi})
	}
	recompute_flow()
}

// Can an enemy cross the edge between neighbouring vertices a and b, from
// either side? Checks both sides agree.
crossable :: proc(t: ^testing.T, a, b: [2]int, loc := #caller_location) -> bool {
	cs := edge_cells(a, b)
	result: [2]bool
	for i in 0 ..< 2 {
		if !in_grid(cs[i]) {continue}
		found := false
		for s in cell_sides(cs[i]) {
			if s.next == cs[1 - i] {
				result[i] = can_cross(s)
				found = true
			}
		}
		testing.expectf(t, found, "cell %v doesn't border %v", cs[i], cs[1 - i], loc = loc)
	}
	testing.expectf(t, !in_grid(cs[0]) || !in_grid(cs[1]) || result[0] == result[1], "edge %v-%v is one-way", a, b, loc = loc)
	return result[0] || result[1]
}

// A press and a release at game positions, like a mouse drag or a finger
// sliding across the screen.
drag :: proc(from, to: Vec2) {
	pointer_pressed(from)
	pointer_released(to)
}

tap :: proc(p: Vec2) {
	drag(p, p)
}

// Where vertex v is in the game area, to tap on. The board is drawn tilted,
// so this isn't its board position.
spot :: proc(v: [2]int) -> Vec2 {
	return board_to_game(vertex_pos(v))
}

rect_center :: proc(r: rl.Rectangle) -> Vec2 {
	return {r.x + r.width / 2, r.y + r.height / 2}
}


// Runs one wave through `update`, like the game loop minus input and drawing.
// Returns false if the wave didn't finish within `max_seconds` of game time.
play_wave :: proc(t: ^testing.T, max_seconds: f32 = 600) -> bool {
	start_wave()
	if !testing.expect(t, g.wave_active, "wave should start") {return false}
	for elapsed: f32 = 0; elapsed < max_seconds; elapsed += 1.0 / 60 {
		update(1.0 / 60)
		if !g.wave_active || g.state == .Game_Over {return true}
	}
	return false
}

// The route is an unbroken walk from the entrance to the base that never crosses
// a wall and is as short as the distance field says.
expect_valid_route :: proc(t: ^testing.T, loc := #caller_location) {
	if !testing.expect(t, route_ok, "expected a route from entrance to base", loc = loc) {return}
	testing.expect_value(t, len(route), dist_at(g.entrance.cell) + 1, loc = loc)
	testing.expect_value(t, route[0], g.entrance.cell, loc = loc)
	testing.expectf(t, is_base_cell(route[len(route) - 1]), "route ends at %v, not the base", route[len(route) - 1], loc = loc)
	for i in 1 ..< len(route) {
		a, b := route[i - 1], route[i]
		ok := false
		for s in cell_sides(a) {
			if s.next == b {ok = can_cross(s)}
		}
		if !testing.expectf(t, ok, "route step %v -> %v is not a legal move", a, b, loc = loc) {return}
	}
}


// Invariants that must hold for any layout of nodes and walls.
expect_layout_consistent :: proc(t: ^testing.T, loc := #caller_location) {
	for w in g.walls {
		testing.expectf(t, is_post(w.a) && is_post(w.b), "wall %v has no node at an end", w, loc = loc)
		testing.expectf(t, vert_less(w.a, w.b), "wall %v isn't stored low-to-high", w, loc = loc)
		testing.expectf(t, hex_dist(w.b - w.a) == 1, "wall %v is longer than one edge", w, loc = loc)
		testing.expectf(t, !is_border_edge(w.a, w.b), "wall %v is on the border", w, loc = loc)
		testing.expectf(t, !is_base_side(w.a, w.b), "wall %v is on a side of the base", w, loc = loc)
		testing.expectf(t, !in_landmark_edge(w.a, w.b), "wall %v is on a landmark", w, loc = loc)
		testing.expect_value(t, wall_index(w.a, w.b), wall_index(w.b, w.a), loc = loc)
	}
	// Nodes stand on any corner but the middle of the base or of a landmark,
	// and a built-in corner has one entry at most.
	for tw, i in g.towers {
		testing.expectf(t, tw.vert != g.base, "node in the middle of the base", loc = loc)
		testing.expectf(t, !touches_landmark(tw.vert) || is_landmark_corner(tw.vert), "node inside a landmark at %v", tw.vert, loc = loc)
		for o in g.towers[i + 1:] {testing.expectf(t, o.vert != tw.vert, "two nodes at %v", tw.vert, loc = loc)}
	}

	// Sectors are the triangles with a solid wall, a walled side of the base
	// or a landmark's outline all round, and enemies can't get into them.
	da, db := base_side(g.base_door)
	for c in all_cells {
		if is_base_cell(c) || is_landmark_cell(c) {
			testing.expectf(t, !is_sector(c), "sector on the base or a landmark at %v", c, loc = loc)
			if is_landmark_cell(c) {testing.expectf(t, dist_at(c) == -1, "enemies can reach landmark cell %v", c, loc = loc)}
			continue
		}
		closed := true
		for s in cell_sides(c) {
			i := wall_index(s.a, s.b)
			door := (s.a == da && s.b == db) || (s.a == db && s.b == da)
			fixed := (is_base_side(s.a, s.b) && !door) || is_landmark_side(s.a, s.b)
			if !((i >= 0 && !g.walls[i].gate) || fixed) {closed = false}
		}
		testing.expectf(t, is_sector(c) == closed, "cell %v: sector %v, walled in %v", c, is_sector(c), closed, loc = loc)
		if closed {testing.expectf(t, dist_at(c) == -1, "enemies can reach sector %v", c, loc = loc)}
	}
	for p, i in g.panels {
		testing.expectf(t, is_sector(p), "panel in %v, which isn't a sector", p, loc = loc)
		for q in g.panels[i + 1:] {testing.expectf(t, p != q, "two panels in %v", p, loc = loc)}
	}

	if route_ok {
		expect_valid_route(t, loc)
	} else {
		testing.expect_value(t, dist_at(g.entrance.cell), -1, loc = loc)
	}

	// The base is distance 0, and every other reachable cell has a neighbour
	// one step closer to it.
	for c in all_cells {
		if is_base_cell(c) {
			testing.expect_value(t, dist_at(c), 0, loc = loc)
			continue
		}
		if dist_at(c) <= 0 {continue}
		_, ok := next_step(c, {1, 0})
		testing.expectf(t, ok, "cell %v is reachable but has no step toward the base", c, loc = loc)
	}
}

// Built by the rules, nodes and walls branch out from the base and the
// landmarks: every node joined back to a built-in one, and no more placed
// nodes than allowed.
expect_nodes_branch_from_base :: proc(t: ^testing.T, loc := #caller_location) {
	testing.expectf(t, placed_nodes() <= g.node_cap, "%d nodes but only %d allowed", placed_nodes(), g.node_cap, loc = loc)
	joined := make(map[[2]int]bool, context.temp_allocator)
	for v in fixed_posts() {joined[v] = true}
	for grew := true; grew; {
		grew = false
		for w in g.walls {
			if joined[w.a] != joined[w.b] {
				joined[w.a] = true
				joined[w.b] = true
				grew = true
			}
		}
	}
	for tw in g.towers {
		testing.expectf(t, joined[tw.vert], "node at %v isn't joined to the base", tw.vert, loc = loc)
	}
}

// --- Board -------------------------------------------------------------------

@(test)
board_is_a_hexagon_of_triangles :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// 6 triangles down each slanted side and 11 along the top and bottom:
	// 6 rows of 2*11+1 .. 2*16+1 triangles above the middle and the same below.
	testing.expect_value(t, len(all_cells), 336)
	testing.expect_value(t, len(all_verts), 192)
	testing.expect_value(t, len(border_edges), 2 * 11 + 4 * 6)

	// It fits the screen, as tall as it allows, and centred.
	lo, hi := Vec2{1e9, 1e9}, Vec2{-1e9, -1e9}
	for v in all_verts {
		p := vertex_pos(v)
		lo = {min(lo.x, p.x), min(lo.y, p.y)}
		hi = {max(hi.x, p.x), max(hi.y, p.y)}
	}
	testing.expect(t, abs(hi.y - lo.y - BOARD_H) < 0.01)
	testing.expect(t, lo.x > 24 && hi.x < SCREEN_W - 24 && lo.y > 24 && hi.y < SCREEN_H - 24, "border towers would be cut off")
	testing.expect(t, abs((lo.x + hi.x) / 2 - SCREEN_W / 2) < 0.01 && abs((lo.y + hi.y) / 2 - SCREEN_H / 2) < 0.01)
	// Much wider than it is tall, to fill the screen.
	testing.expect(t, hi.x - lo.x > 1.5 * (hi.y - lo.y))

	for c in all_cells {
		vs := cell_verts(c)
		for s in cell_sides(c) {
			// Each side is two of the cell's own corners, one triangle-side long.
			testing.expectf(t, slice.contains(vs[:], s.a) && slice.contains(vs[:], s.b), "side %v isn't on cell %v", s, c)
			testing.expect(t, abs(rl.Vector2Distance(vertex_pos(s.a), vertex_pos(s.b)) - TRI) < 0.01)
			cs := edge_cells(s.a, s.b)
			testing.expectf(t, (cs[0] == c && cs[1] == s.next) || (cs[1] == c && cs[0] == s.next), "edge_cells disagrees with cell_sides for %v", s)
			if !in_grid(s.next) {continue}
			// Neighbours are a step apart and see each other across the same edge.
			testing.expect(t, abs(rl.Vector2Distance(cell_center(c), cell_center(s.next)) - STEP) < 0.01)
			back := false
			for s2 in cell_sides(s.next) {
				if s2.next == c {back = (s2.a == s.a && s2.b == s.b) || (s2.a == s.b && s2.b == s.a)}
			}
			testing.expectf(t, back, "cells %v and %v don't share their edge", c, s.next)
		}
	}
	for e in border_edges {
		testing.expect(t, is_border_edge(e.a, e.b))
		testing.expect(t, border_dist(e.a) == 0 && border_dist(e.b) == 0)
	}
}

@(test)
pointer_snaps_to_the_nearest_vertex :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for v in all_verts {
		got, d := vertex_near(vertex_pos(v))
		testing.expect_value(t, got, v)
		testing.expect(t, d < 0.01)
		// Anywhere within half the spacing still picks it.
		for k in 0 ..< 12 {
			a := f32(k) * 30 * rl.DEG2RAD
			got, _ = vertex_near(vertex_pos(v) + rl.Vector2Rotate({TRI * 0.45, 0}, a))
			testing.expectf(t, got == v, "point near %v snapped to %v", v, got)
		}
	}
}

// --- Pathing -----------------------------------------------------------------

@(test)
open_board_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	expect_valid_route(t)
	for c in all_cells {
		testing.expectf(t, dist_at(c) >= 0, "cell %v unreachable on an empty board", c)
	}
	// The base is the six triangles round its middle vertex.
	n := 0
	for c in all_cells {
		if is_base_cell(c) {n += 1}
	}
	testing.expect_value(t, n, 6)
	testing.expect(t, can_start_wave())
}


@(test)
walls_block_both_sides :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// A wall in each of the three directions an edge can run.
	edges := [3][2][2]int{{{-3, -2}, {-2, -2}}, {{3, -4}, {3, -3}}, {{-2, 0}, {-3, 1}}}
	for e in edges {lay_wall(t, e[0], e[1])}
	testing.expect_value(t, len(g.walls), 3)
	for w in g.walls {
		step := w.b - w.a
		testing.expectf(t, !crossable(t, w.a, w.b), "edge %v-%v under a wall is open", w.a, w.b)
		// Just past either end is open.
		testing.expect(t, crossable(t, w.b, w.b + step))
		testing.expect(t, crossable(t, w.a - step, w.a))
	}

	// The board edge is a wall too.
	for e in border_edges {
		testing.expect(t, !crossable(t, e.a, e.b))
	}
	expect_valid_route(t)
}

@(test)
full_wall_blocks_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Corner to corner through the middle: the entrance is above, the base below.
	lay_wall(t, {Q_LO, 0}, {Q_HI, 0})
	testing.expect(t, !route_ok)
	testing.expect_value(t, dist_at(g.entrance.cell), -1)
	testing.expect(t, !can_start_wave())
	start_wave()
	testing.expect(t, !g.wave_active, "a blocked board must not start a wave")

	unordered_remove(&g.walls, wall_index({0, 0}, {1, 0}))
	recompute_flow()
	expect_valid_route(t)
	testing.expect(t, can_start_wave())
}

@(test)
route_detours_through_gap :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Across the middle row, leaving one edge open at the right-hand corner.
	lay_wall(t, {Q_LO, 0}, {Q_HI - 1, 0})

	expect_valid_route(t)
	gap := edge_cells({Q_HI - 1, 0}, {Q_HI, 0})
	testing.expect(t, slice.contains(route[:], gap[0]))
	testing.expect(t, slice.contains(route[:], gap[1]))
}

@(test)
entrance_on_border_and_base_inside :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for _ in 0 ..< 1000 {
		roll_map()
		p := g.entrance
		testing.expectf(t, is_border_edge(p.a, p.b), "entrance %v isn't on the border", p)
		vs := cell_verts(p.cell)
		ok := in_grid(p.cell) && slice.contains(vs[:], p.a) && slice.contains(vs[:], p.b)
		testing.expectf(t, ok, "entrance cell %v isn't the one inside the gap", p.cell)

		testing.expectf(t, border_dist(g.base) >= 2, "base %v has corners on the border", g.base)
		d := rl.Vector2Distance(portal_mid(p), vertex_pos(g.base))
		testing.expectf(t, d >= BASE_MIN_DIST, "base %v is too close to the entrance", g.base)
		// The door is on one of the base's bottom sides, with board outside it.
		door := base_door_cell()
		testing.expect(t, cell_center(door).y > vertex_pos(g.base).y, "door isn't on the bottom")
		a, b := base_side(g.base_door)
		testing.expect(t, in_verts(a + b - g.base), "door opens onto the border")

		recompute_flow()
		expect_valid_route(t)
		testing.expect_value(t, route[len(route) - 1], door)
	}
}


@(test)
enemies_walk_the_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	lay_wall(t, {Q_LO, 0}, {Q_HI - 1, 0})
	expect_valid_route(t)

	spawn_enemy(.Triangle)
	walked: [dynamic]Cell
	defer delete(walked)
	append(&walked, g.enemies[0].cell)
	for _ in 0 ..< 60 * 60 {
		update_enemies(1.0 / 60)
		e := g.enemies[0]
		if e.hit_base {break}
		if e.cell != walked[len(walked) - 1] {append(&walked, e.cell)}
	}

	testing.expect(t, g.enemies[0].hit_base, "enemy should reach the base")
	testing.expect(t, slice.equal(walked[:], route[:]), "enemy should walk exactly the drawn route")
	cleanup_enemies()
	testing.expect_value(t, g.lives, 19)
}

@(test)
random_layouts_stay_consistent :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	blocked_layouts := 0
	for _ in 0 ..< 300 {
		clear(&g.towers)
		clear(&g.walls)
		g.energy = 100_000
		g.node_cap = 10 + rand.int_max(60)
		roll_map()
		recompute_flow()

		// Nodes put down next to a random node, with the pointer a little
		// off the spot. Many land where they can't go.
		posts := fixed_posts()
		dirs := HEX_DIRS
		for _ in 0 ..< 150 {
			from := posts[rand.int_max(len(posts))]
			if len(g.towers) > 0 && rand.int_max(5) > 0 {from = g.towers[rand.int_max(len(g.towers))].vert}
			v := from + dirs[rand.int_max(6)]
			off := rl.Vector2Rotate({TRI * 0.4 * rand.float32(), 0}, rand.float32() * 6.3)
			before := len(g.walls)
			if place_node_near(vertex_pos(v) + off) {
				testing.expect_value(t, len(g.walls), before + 1)
				testing.expect(t, wall_index(v, g.walls[before].a) >= 0 || wall_index(v, g.walls[before].b) >= 0)
			}
		}
		expect_layout_consistent(t)
		expect_nodes_branch_from_base(t)
		if !route_ok {blocked_layouts += 1}

		// Wall some gaps, put panels in some sectors, and take some walls
		// down again. What each removal shows it gives back is what it does.
		for _ in 0 ..< 20 {
			gs := gaps()
			if len(gs) == 0 {break}
			e := gs[rand.int_max(len(gs))]
			testing.expect(t, buy_wall(e[0], e[1]) >= 0)
		}
		for c in g.sectors {
			if rand.int_max(2) == 0 {testing.expect(t, buy_panel(c))}
		}
		for _ in 0 ..< 10 {
			if len(g.walls) == 0 {break}
			i := rand.int_max(len(g.walls))
			if rand.int_max(3) == 0 && !g.walls[i].gate {
				before := g.energy
				lost := panels_lost(nil, i)
				testing.expect(t, buy_gate(i))
				testing.expect_value(t, g.energy, before - GATE_COST + lost * panel_refund())
			}
			removable := can_remove_wall(i)
			before, shown := g.energy, wall_remove_refund(i)
			testing.expect_value(t, remove_wall(i), removable)
			if removable {testing.expect_value(t, g.energy, before + shown)}
		}
		expect_layout_consistent(t)
		expect_nodes_branch_from_base(t)

		// Towers on some, built-in nodes included, then take some away again.
		kinds := TOWER_KINDS
		for _ in 0 ..< 3 {
			build_tower(node_at(posts[rand.int_max(len(posts))]), kinds[rand.int_max(3)])
		}
		for _ in 0 ..< 10 {
			if len(g.towers) == 0 {break}
			build_tower(rand.int_max(len(g.towers)), kinds[rand.int_max(3)])
		}
		for _ in 0 ..< 40 {
			if len(g.towers) == 0 {break}
			i := rand.int_max(len(g.towers))
			if g.towers[i].kind != .Node && rand.int_max(2) == 0 {sell_tower(i)}
			removable := can_remove_node(i)
			before, shown := g.energy, node_refund(i)
			testing.expect_value(t, remove_node(i), removable)
			if removable {testing.expect_value(t, g.energy, before + shown)}
		}
		expect_layout_consistent(t)
		expect_nodes_branch_from_base(t)
	}
	// Make sure the generator actually exercises both cases.
	testing.expectf(t, blocked_layouts > 0 && blocked_layouts < 300, "%d of 300 layouts were blocked", blocked_layouts)
}

// --- Nodes and walls ---------------------------------------------------------

@(test)
nodes_start_at_two_and_grow_each_wave :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 30 * time.Second)
	setup()
	defer teardown()
	reset_game()
	clear(&g.landmarks)
	g.entrance, g.base, g.base_door = TOP_ENTRANCE, TEST_BASE, TEST_DOOR
	recompute_flow()

	testing.expect_value(t, g.node_cap, NODES_START)
	testing.expect_value(t, nodes_left(), 2)
	testing.expect(t, chain({0, 2}, {0, -1}, 2))
	testing.expect_value(t, nodes_left(), 0)
	testing.expect(t, !place_node({0, 0} + {0, -1}, {0, 0}), "out of nodes")
	testing.expect(t, !node_spot({1, 2}))

	// Turning one into a tower doesn't give it back; removing it does.
	g.energy = 1000
	testing.expect(t, build_tower(0, .Pulse))
	testing.expect_value(t, nodes_left(), 0)
	testing.expect(t, remove_node(1))
	testing.expect_value(t, nodes_left(), 1)

	// Surviving a wave adds two.
	testing.expect(t, play_wave(t), "wave 1 should finish")
	testing.expect_value(t, g.state, Game_State.Playing)
	testing.expect_value(t, g.node_cap, NODES_START + NODES_PER_WAVE)
	testing.expect_value(t, nodes_left(), 3)
}

@(test)
nodes_go_next_to_other_nodes :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Not touching anything yet.
	testing.expect(t, !node_spot({4, -3}))
	testing.expect(t, !place_node({4, -3}, {3, -3}))
	// Next to a corner of the base, and then next to that.
	testing.expect(t, place_node({1, 2}, {0, 2}))
	testing.expect(t, place_node({2, 1}, {1, 2}))
	testing.expect(t, node_spot({3, 1}))
	testing.expect_value(t, len(g.walls), 2)
	expect_nodes_branch_from_base(t)

	// Not on a spot that's taken, the base, or off the board.
	testing.expect(t, !node_spot({1, 2}), "taken")
	for v in base_corners() {testing.expect(t, !node_spot(v), "on a corner of the base")}
	testing.expect(t, !can_place_node(g.base))
	testing.expect(t, !place_node({Q_HI + 1, 0}, {Q_HI, 0}))
	// The anchor has to be a neighbouring node.
	testing.expect(t, !place_node({3, 0}, {1, 2}), "not neighbours")
	testing.expect(t, !place_node({3, 0}, {2, 0}), "no node there")

	// Not during a wave.
	g.wave_active = true
	testing.expect(t, !node_spot({3, 1}))
	g.wave_active = false

	// Walls never run along the border: a node on the border can only join
	// one inside it.
	testing.expect(t, chain({0, 2}, {1, -1}, 1))
	testing.expect(t, chain({1, 1}, {0, -1}, 7))
	testing.expect_value(t, border_dist({1, -6}), 0)
	testing.expect(t, !node_spot({0, -6}), "only joins (1,-6), along the border")
	testing.expect(t, node_spot({2, -6}), "joins (1,-5), across the inside")
	expect_layout_consistent(t)
}

@(test)
new_node_walls_to_the_nearest_neighbour :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// (0,1) has two corners of the base next to it: (0,2) down and to the
	// right, (-1,2) down and to the left.
	v := [2]int{0, 1}
	for d, side in ([]f32{12, -12}) {
		p := vertex_pos(v) + {d, 4}
		anchor, ok := node_anchor(v, p)
		testing.expect(t, ok)
		want := side == 0 ? [2]int{0, 2} : [2]int{-1, 2}
		testing.expect_value(t, anchor, want)
	}

	testing.expect(t, place_node_near(vertex_pos(v) + {12, 4}))
	testing.expect_value(t, len(g.walls), 1)
	testing.expect(t, wall_index(v, {0, 2}) >= 0)
	testing.expect(t, !crossable(t, v, {0, 2}))
	testing.expect(t, crossable(t, v, {-1, 2}), "only one wall per node")

	// Off the spot towards a neighbour that isn't a node, it still joins the
	// only node next to it: (1,3)'s is the corner (0,3).
	testing.expect(t, place_node_near(vertex_pos({1, 3}) + {12, 0}))
	testing.expect(t, wall_index({1, 3}, {0, 3}) >= 0)
	expect_nodes_branch_from_base(t)
}

@(test)
only_the_ends_of_branches_come_off :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// A line of three up from the base, and a fork off the middle one.
	a, b, c, fork := [2]int{0, 1}, [2]int{0, 0}, [2]int{0, -1}, [2]int{1, -1}
	testing.expect(t, chain({0, 2}, {0, -1}, 3))
	testing.expect(t, place_node(fork, b))
	testing.expect(t, !can_remove_node(tower_at(a)))
	testing.expect(t, !can_remove_node(tower_at(b)), "two hang off it")
	testing.expect(t, can_remove_node(tower_at(c)))

	// Not during a wave.
	g.wave_active = true
	testing.expect(t, !remove_node(tower_at(c)))
	g.wave_active = false

	testing.expect(t, remove_node(tower_at(c)))
	testing.expect(t, !can_remove_node(tower_at(b)), "the fork still hangs off it")
	testing.expect(t, remove_node(tower_at(fork)))
	testing.expect(t, can_remove_node(tower_at(b)))
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, crossable(t, b, c))
	testing.expect(t, crossable(t, b, fork))
	expect_nodes_branch_from_base(t)

	// A tower has to be sold first.
	testing.expect(t, build_tower(tower_at(b), .Frost))
	testing.expect(t, !can_remove_node(tower_at(b)))
	testing.expect(t, sell_tower(tower_at(b)))
	testing.expect(t, remove_node(tower_at(b)))
	expect_layout_consistent(t)
}

@(test)
gaps_between_nodes_can_be_walled :: proc(t: ^testing.T) {
	setup(energy = 100)
	defer teardown()

	// A branch of three up and right from the base, bending round so its
	// first and last nodes are neighbours.
	a, b, c := [2]int{1, 1}, [2]int{1, 0}, [2]int{2, 0}
	testing.expect(t, place_node(a, {0, 2}))
	testing.expect(t, place_node(b, a))
	testing.expect(t, place_node(c, b))
	testing.expect(t, is_gap(c, a))
	testing.expect(t, !is_gap(a, b), "walled already")
	testing.expect(t, !is_gap(c, {3, 0}), "no node at one end")
	testing.expect(t, !is_gap({0, 2}, {0, 3}), "a side of the base")
	n := 0
	for e in gaps() {
		if (e[0] == c && e[1] == a) || (e[0] == a && e[1] == c) {n += 1}
	}
	testing.expect_value(t, n, 1)

	// Not during a wave, and not without the energy.
	g.wave_active = true
	testing.expect_value(t, buy_wall(c, a), -1)
	g.wave_active = false
	g.energy = WALL_COST - 1
	testing.expect_value(t, buy_wall(c, a), -1)
	g.energy = 100

	i := buy_wall(c, a)
	testing.expect_value(t, i, 3)
	testing.expect(t, g.walls[i].bought)
	testing.expect_value(t, g.energy, 100 - WALL_COST)
	testing.expect(t, !crossable(t, c, a))
	testing.expect(t, !is_gap(c, a))
	expect_layout_consistent(t)
	expect_nodes_branch_from_base(t)
}

@(test)
nodes_and_walls_come_off_if_the_rest_stay_joined :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// A loop: the base corner (0,2), then a, b, c, with c walled back to a.
	a, b, c := [2]int{1, 1}, [2]int{1, 0}, [2]int{2, 0}
	testing.expect(t, chain({0, 2}, {1, -1}, 1))
	testing.expect(t, place_node(b, a))
	testing.expect(t, place_node(c, b))
	testing.expect(t, !can_remove_node(tower_at(b)), "c hangs off it")
	ca := buy_wall(c, a)
	testing.expect(t, ca >= 0)
	testing.expect(t, can_remove_node(tower_at(b)), "c is joined through a now")
	testing.expect(t, !can_remove_node(tower_at(a)), "b and c are joined only through it")

	// The free wall a node came with gives nothing back, a bought one 70%.
	ab := wall_index(a, b)
	testing.expect(t, can_remove_wall(ab))
	energy := g.energy
	testing.expect(t, remove_wall(ab))
	testing.expect_value(t, g.energy, energy)
	ca = wall_index(c, a)
	testing.expect(t, !can_remove_wall(ca), "b and c hang off it now")
	testing.expect(t, !can_remove_wall(wall_index(a, {0, 2})))
	g.wave_active = true
	testing.expect(t, !can_remove_wall(wall_index(b, c)))
	g.wave_active = false

	// b hangs off c now, so c can't come off before it.
	testing.expect(t, buy_gate(ca))
	testing.expect(t, !can_remove_node(tower_at(c)))
	energy = g.energy
	testing.expect(t, remove_node(tower_at(b)))
	testing.expect_value(t, g.energy, energy)
	// Removing c takes its bought wall down, giving back 70% of it and its gate.
	testing.expect(t, remove_node(tower_at(c)))
	testing.expect_value(t, g.energy, energy + int(f32(WALL_COST) * SELL_REFUND) + gate_refund())
	testing.expect_value(t, len(g.walls), 1)
	expect_nodes_branch_from_base(t)
	expect_layout_consistent(t)
}

@(test)
walled_in_triangles_become_sectors :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Out on the board: three nodes, and a bought wall closing the triangle.
	a, b, c := [2]int{1, 1}, [2]int{1, 0}, [2]int{2, 0}
	cell := Cell{1, 0, 0}
	testing.expect(t, place_node(a, {0, 2}))
	testing.expect(t, place_node(b, a))
	testing.expect(t, place_node(c, b))
	testing.expect(t, !is_sector(cell))
	ca := buy_wall(c, a)
	testing.expect(t, is_sector(cell))
	testing.expect_value(t, len(g.sectors), 1)
	testing.expect_value(t, dist_at(cell), -1)
	expect_layout_consistent(t)

	// A gate opens it up again, and selling the gate closes it.
	testing.expect(t, buy_gate(ca))
	testing.expect(t, !is_sector(cell))
	testing.expect(t, sell_gate(ca))
	testing.expect(t, is_sector(cell))

	// Taking a wall or a node away breaks it.
	testing.expect(t, remove_wall(ca))
	testing.expect(t, !is_sector(cell))
	testing.expect(t, buy_wall(c, a) >= 0)
	testing.expect(t, is_sector(cell))
	testing.expect(t, remove_node(tower_at(c)))
	testing.expect(t, !is_sector(cell))

	// Against the base, a walled side counts as one of its three walls.
	side := Cell{0, 2, 0} // (0,2), (1,2) and (0,3); (0,2)-(0,3) is walled
	testing.expect(t, place_node({1, 2}, {0, 2}))
	testing.expect(t, buy_wall({1, 2}, {0, 3}) >= 0)
	testing.expect(t, is_sector(side))

	// The door doesn't.
	door := Cell{-2, 4, 0} // (-2,4), (-1,4) and (-2,5); (-1,4)-(-2,4) is the door
	testing.expect(t, place_node({-2, 5}, {-1, 4}))
	testing.expect(t, buy_wall({-2, 5}, {-2, 4}) >= 0)
	testing.expect(t, !is_sector(door))
	expect_layout_consistent(t)
	expect_nodes_branch_from_base(t)
}

@(test)
tapping_a_gap_walls_it :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Two nodes, each walled to a different corner of the base, with a gap
	// between them.
	a, b := [2]int{1, 1}, [2]int{1, 2}
	testing.expect(t, place_node(a, {0, 2}))
	testing.expect(t, place_node(b, {0, 3}))
	mid := (spot(a) + spot(b)) / 2
	tap(mid)
	gap, ok := g.gap_sel.?
	testing.expect(t, ok)
	testing.expect(t, (gap[0] == a && gap[1] == b) || (gap[0] == b && gap[1] == a))
	testing.expect_value(t, g.selected, -1)
	testing.expect_value(t, g.wall_sel, -1)

	// WALL buys it and selects the new wall.
	energy := g.energy
	tap(rect_center(gap_wall_rect()))
	testing.expect_value(t, g.energy, energy - WALL_COST)
	testing.expect(t, g.gap_sel == nil)
	testing.expect_value(t, g.wall_sel, wall_index(a, b))
	testing.expect(t, !crossable(t, a, b))

	// Its REMOVE takes it down again, for 70% back.
	tap(rect_center(remove_wall_rect()))
	testing.expect_value(t, g.wall_sel, -1)
	testing.expect_value(t, wall_index(a, b), -1)
	testing.expect_value(t, g.energy, energy - WALL_COST + int(f32(WALL_COST) * SELL_REFUND))

	// Gaps don't show during a wave, so tapping one does nothing.
	g.wave_active = true
	tap(mid)
	testing.expect(t, g.gap_sel == nil)
	g.wave_active = false

	// Selecting a node drops the gap.
	tap(mid)
	testing.expect(t, g.gap_sel != nil)
	tap(spot(a))
	testing.expect(t, g.gap_sel == nil)
	testing.expect_value(t, g.selected, tower_at(a))
}

// The sector {1,0,0} (corners (1,0), (2,0) and (1,1)), walled in by three
// nodes branching from the base and a bought wall from (2,0) back to (1,1).
make_sector :: proc(t: ^testing.T) -> Cell {
	testing.expect(t, place_node({1, 1}, {0, 2}))
	testing.expect(t, place_node({1, 0}, {1, 1}))
	testing.expect(t, place_node({2, 0}, {1, 0}))
	testing.expect(t, buy_wall({2, 0}, {1, 1}) >= 0)
	testing.expect(t, is_sector({1, 0, 0}))
	return {1, 0, 0}
}

@(test)
panels_make_energy_each_wave :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	c := make_sector(t)
	testing.expect(t, !can_buy_panel({2, 0, 0}), "not a sector")
	g.wave_active = true
	testing.expect(t, !buy_panel(c), "not during a wave")
	g.wave_active = false
	g.energy = PANEL_COST - 1
	testing.expect(t, !buy_panel(c), "not without the energy")
	g.energy = 1000

	testing.expect(t, buy_panel(c))
	testing.expect_value(t, g.energy, 1000 - PANEL_COST)
	testing.expect(t, !buy_panel(c), "one per sector")
	testing.expect(t, sell_panel(c))
	testing.expect_value(t, g.energy, 1000 - PANEL_COST + panel_refund())
	testing.expect(t, buy_panel(c))

	// The end of a wave survived pays the wave bonus and each panel.
	g.wave = 1
	g.wave_active = true
	before := g.energy
	update(1.0 / 60)
	testing.expect(t, !g.wave_active)
	testing.expect_value(t, g.energy, before + 20 + 5 + PANEL_ENERGY)

	// Not when it ended the game.
	g.wave_active = true
	g.lives = 0
	before = g.energy
	update(1.0 / 60)
	testing.expect_value(t, g.energy, before)
}

@(test)
breaking_a_sector_sells_its_panel :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Taking a wall down: its REMOVE shows the panel's refund too.
	c := make_sector(t)
	testing.expect(t, buy_panel(c))
	i := wall_index({2, 0}, {1, 1})
	testing.expect_value(t, panels_lost(nil, i), 1)
	shown := wall_remove_refund(i)
	testing.expect_value(t, shown, int(f32(WALL_COST) * SELL_REFUND) + panel_refund())
	before := g.energy
	testing.expect(t, remove_wall(i))
	testing.expect_value(t, g.energy, before + shown)
	testing.expect_value(t, len(g.panels), 0)

	// A gate opens the sector up.
	testing.expect(t, buy_wall({2, 0}, {1, 1}) >= 0)
	testing.expect(t, buy_panel(c))
	i = wall_index({1, 0}, {1, 1})
	before = g.energy
	testing.expect(t, buy_gate(i))
	testing.expect_value(t, g.energy, before - GATE_COST + panel_refund())
	testing.expect_value(t, len(g.panels), 0)
	testing.expect(t, sell_gate(i))

	// Removing a node at one of its corners.
	testing.expect(t, buy_panel(c))
	n := tower_at({2, 0})
	testing.expect_value(t, panels_lost(g.towers[n].vert), 1)
	shown = node_refund(n)
	before = g.energy
	testing.expect(t, remove_node(n))
	testing.expect_value(t, g.energy, before + shown)
	testing.expect_value(t, len(g.panels), 0)

	// A tower on a corner leaves it be.
	testing.expect(t, place_node({2, 0}, {1, 0}))
	testing.expect(t, buy_wall({2, 0}, {1, 1}) >= 0)
	testing.expect(t, buy_panel(c))
	testing.expect(t, build_tower(tower_at({2, 0}), .Pulse))
	testing.expect_value(t, len(g.panels), 1)
	expect_layout_consistent(t)
}

@(test)
tapping_a_sector_buys_a_panel :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	c := make_sector(t)
	inside := board_to_game(cell_center(c))
	tap(inside)
	sel, ok := g.sector_sel.?
	testing.expect(t, ok && sel == c)
	testing.expect_value(t, g.selected, -1)
	testing.expect_value(t, g.wall_sel, -1)

	before := g.energy
	tap(rect_center(panel_rect()))
	testing.expect(t, has_panel(c))
	testing.expect_value(t, g.energy, before - PANEL_COST)
	tap(rect_center(panel_rect()))
	testing.expect(t, !has_panel(c))
	testing.expect_value(t, g.energy, before - PANEL_COST + panel_refund())

	// The popup stays on screen and clear of the sector's corners.
	for compact_screen in ([]bool{false, true}) {
		view.dpr = compact_screen ? 4 : 1
		r := popup_rect()
		testing.expect(t, r.x >= 0 && r.y >= 0 && r.x + r.width <= SCREEN_W && r.y + r.height <= SCREEN_H)
		for v in cell_verts(c) {
			p := spot(v) - {0, NODE_H + 4}
			nearest := Vec2{clamp(p.x, r.x, r.x + r.width), clamp(p.y, r.y, r.y + r.height)}
			testing.expectf(t, rl.Vector2Distance(p, nearest) > 8, "popup covers the node at %v", v)
		}
	}
	view.dpr = 1

	// Empty board drops it.
	tap(spot({-4, 0}))
	testing.expect(t, g.sector_sel == nil)
}

// --- Base --------------------------------------------------------------------

@(test)
base_corners_are_nodes :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// The base's sides are walled already, all but the door, and can't be
	// walled again.
	for i in 0 ..< 6 {
		a, b := base_side(i)
		testing.expect(t, is_post(a))
		testing.expectf(t, crossable(t, a, b) == (i == g.base_door), "side %d of the base", i)
		testing.expectf(t, !can_make_wall(a, b), "wall along side %d of the base", i)
	}
	// Every spot round the base can take a node joined to it, but none
	// inside.
	for v in all_verts {
		next_to_base := hex_dist(v - g.base) == 2
		testing.expectf(t, node_spot(v) == next_to_base, "node spot %v", v)
	}
	expect_layout_consistent(t)
}

// --- Landmarks ---------------------------------------------------------------

// A lake round (4,-1), up and right of the test base and clear of it.
LAKE_MID :: [2]int{4, -1}

add_lake :: proc() {
	cells := vert_cells(LAKE_MID)
	add_landmark(.Lake, cells[:])
}

@(test)
landmarks_roll_within_the_rules :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	counts: [LANDMARKS_MAX + 1]int
	sizes: [LANDMARK_MAX + 1]int
	kinds: [Landmark_Kind]int
	for _ in 0 ..< 500 {
		clear(&g.walls)
		clear(&g.towers)
		roll_map()
		n := len(g.landmarks)
		if !testing.expectf(t, n >= LANDMARKS_MIN && n <= LANDMARKS_MAX, "%d landmarks", n) {continue}
		counts[n] += 1
		for &l, i in g.landmarks {
			cs := landmark_cells(&l)
			if !testing.expectf(t, l.size >= LANDMARK_MIN && l.size <= LANDMARK_MAX, "landmark of %d", l.size) {continue}
			sizes[l.size] += 1
			kinds[l.kind] += 1
			switch l.size {
			case 2, 3: testing.expectf(t, l.kind != .Forest, "forest of %d", l.size)
			case 4, 5: testing.expectf(t, l.kind != .Lake, "lake of %d", l.size)
			case 6:    testing.expect_value(t, l.kind, Landmark_Kind.Lake)
			}
			if l.size == 6 {
				// The hexagon: one vertex in the middle of all six.
				mid := 0
				for v in all_verts {
					if !is_landmark_corner(v) && touches_landmark(v) {mid += 1}
				}
				testing.expect(t, mid >= 1, "a lake of 6 is a hexagon")
			}
			for c, k in cs {
				testing.expectf(t, in_grid(c), "landmark cell %v off the board", c)
				for d in cs[k + 1:] {testing.expectf(t, c != d, "cell %v twice", c)}
				// A range winds along, each peak next to the one before.
				if l.kind == .Mountain && k > 0 {
					next_to := false
					for s in cell_sides(c) {
						if s.next == cs[k - 1] {next_to = true}
					}
					testing.expectf(t, next_to, "peak %v isn't next to the last", c)
				}
				for v in cell_verts(c) {
					testing.expectf(t, border_dist(v) >= 1, "landmark on the border at %v", v)
					testing.expectf(t, hex_dist(v - g.base) >= 3, "landmark at %v crowds the base", v)
					for &o, j in g.landmarks {
						if j == i {continue}
						for oc in landmark_cells(&o) {
							for ov in cell_verts(oc) {
								testing.expectf(t, hex_dist(v - ov) >= 2, "landmarks touch at %v, %v", v, ov)
							}
						}
					}
				}
			}
			// Joined up: every cell reached from the first across shared sides.
			reached := make([dynamic]Cell, context.temp_allocator)
			append(&reached, cs[0])
			for k := 0; k < len(reached); k += 1 {
				for s in cell_sides(reached[k]) {
					if landmark_of(s.next) == i && !slice.contains(reached[:], s.next) {append(&reached, s.next)}
				}
			}
			testing.expectf(t, len(reached) == l.size, "landmark %v isn't joined up", cs)
		}
		expect_layout_consistent(t)
		testing.expect(t, route_ok, "landmarks shut the base off")
	}
	for n in LANDMARKS_MIN ..= LANDMARKS_MAX {testing.expectf(t, counts[n] > 0, "never %d landmarks", n)}
	for n in LANDMARK_MIN ..= LANDMARK_MAX {testing.expectf(t, sizes[n] > 0, "never a landmark of %d", n)}
	for k in Landmark_Kind {testing.expectf(t, kinds[k] > 0, "never a %v", k)}
}

@(test)
landmark_corners_are_nodes :: proc(t: ^testing.T) {
	setup(nodes = 2)
	defer teardown()
	add_lake()

	// Its corners are nodes, its middle isn't, and nothing goes inside it.
	dirs := HEX_DIRS
	for d, i in dirs {
		v := LAKE_MID + d
		testing.expectf(t, is_post(v) && is_fixed_post(v), "lake corner %v", v)
		testing.expect_value(t, node_title(v), cstring("LAKE NODE"))
		// Walled all round, and nothing more can be walled on it.
		w := LAKE_MID + dirs[(i + 1) % 6]
		testing.expectf(t, !crossable(t, v, w), "lake side %v-%v", v, w)
		testing.expectf(t, !can_make_wall(v, w), "wall on lake side %v-%v", v, w)
		testing.expectf(t, !can_make_wall(v, LAKE_MID), "wall inside the lake")
	}
	testing.expect(t, !is_post(LAKE_MID))
	testing.expect(t, !can_place_node(LAKE_MID))
	for c in vert_cells(LAKE_MID) {testing.expect_value(t, dist_at(c), -1)}
	expect_valid_route(t)

	// A node can join a lake corner with no way back to the base, and comes
	// off again, since nothing hangs off it. Only nodes placed count.
	testing.expect(t, node_spot({6, -1}))
	testing.expect(t, place_node({6, -1}, {5, -1}))
	testing.expect_value(t, nodes_left(), 1)
	expect_nodes_branch_from_base(t)
	testing.expect(t, place_node({7, -1}, {6, -1}))
	testing.expect(t, !can_remove_node(tower_at({6, -1})), "holds up the next one")
	testing.expect(t, remove_node(tower_at({7, -1})))
	testing.expect(t, remove_node(tower_at({6, -1})))
	expect_layout_consistent(t)
}

@(test)
landmark_sides_wall_in_sectors :: proc(t: ^testing.T) {
	setup()
	defer teardown()
	// A diamond: (3,-3), (4,-3), (3,-2) and (4,-3), (3,-2), (4,-2).
	add_landmark(.Mountain, {{3, -3, 0}, {3, -3, 1}})
	testing.expect(t, !can_make_wall({3, -3}, {4, -3}), "on its outline")
	testing.expect(t, !can_make_wall({4, -3}, {3, -2}), "across its middle")

	// The triangle below it has the diamond's bottom side; wall the other two.
	c := Cell{3, -2, 0}
	testing.expect(t, place_node({3, -1}, {3, -2}))
	testing.expect(t, !is_sector(c))
	i := buy_wall({4, -2}, {3, -1})
	testing.expect(t, i >= 0)
	testing.expect(t, is_sector(c))
	testing.expect(t, buy_panel(c))

	// Taking the wall down breaks it open and sells the panel.
	testing.expect_value(t, panels_lost(nil, i), 1)
	before, shown := g.energy, wall_remove_refund(i)
	testing.expect(t, remove_wall(i))
	testing.expect_value(t, g.energy, before + shown)
	testing.expect_value(t, len(g.panels), 0)
	testing.expect(t, !is_sector(c))
	expect_layout_consistent(t)
}

@(test)
towers_go_on_built_in_nodes :: proc(t: ^testing.T) {
	setup(nodes = 2)
	defer teardown()
	add_lake()

	// Tapping a lake corner selects it, and its popup builds a tower.
	v := LAKE_MID + HEX_DIRS[3]
	tap(spot(v))
	testing.expect(t, g.selected >= 0 && g.towers[g.selected].vert == v)
	energy := g.energy
	tap(rect_center(build_rect(.Frost)))
	testing.expect_value(t, g.towers[g.selected].kind, Tower_Kind.Frost)
	testing.expect_value(t, g.energy, energy - tower_cost(.Frost))
	testing.expect_value(t, nodes_left(), 2)

	// Tapping it again finds the same entry rather than adding one.
	select()
	tap(spot(v))
	testing.expect_value(t, g.selected, tower_at(v))
	testing.expect_value(t, len(g.towers), 1)

	// The base's corners too, and the walls from them still go.
	testing.expect(t, build_tower(node_at({0, 2}), .Cannon))
	testing.expect(t, place_node({1, 1}, {0, 2}))
	testing.expect_value(t, nodes_left(), 1)
	expect_layout_consistent(t)
	expect_nodes_branch_from_base(t)
}

@(test)
walling_in_the_base_blocks_the_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// The entrance is above the base, but enemies go round to the door.
	expect_valid_route(t)
	testing.expect_value(t, route[len(route) - 1], base_door_cell())

	// A branch down from each end of the door, to the bottom of the board,
	// shuts it off from the rest of the board.
	a, b := base_side(g.base_door)
	testing.expect(t, chain(a, {0, 1}, 1))
	expect_valid_route(t)
	testing.expect(t, chain(a + {0, 1}, {0, 1}, 1))
	testing.expect(t, chain(b, {-1, 1}, 2))
	testing.expect(t, !route_ok)
	testing.expect(t, !can_start_wave())
	expect_layout_consistent(t)
	expect_nodes_branch_from_base(t)

	// Taking the end of one off opens it again.
	testing.expect(t, remove_node(tower_at(b + {-2, 2})))
	expect_valid_route(t)
}

@(test)
enemy_reaching_the_base_costs_a_life :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	spawn_enemy(.Square)
	for _ in 0 ..< 60 * 60 {
		update(1.0 / 60)
		if len(g.enemies) == 0 {break}
	}
	testing.expect_value(t, len(g.enemies), 0)
	testing.expect_value(t, g.lives, 19)
	testing.expect(t, g.leak_flash > 0, "the base flashes when hit")
}

@(test)
gates_let_enemies_through_but_keep_the_branch :: proc(t: ^testing.T) {
	setup(energy = 100)
	defer teardown()

	// Shut the door off, as above.
	a, b := base_side(g.base_door)
	testing.expect(t, chain(a, {0, 1}, 2))
	testing.expect(t, chain(b, {-1, 1}, 2))
	testing.expect(t, !route_ok)

	// A gate on the first wall down from the door opens the way in.
	wi := wall_index(a, a + {0, 1})
	testing.expect(t, buy_gate(wi))
	testing.expect_value(t, g.energy, 100 - GATE_COST)
	testing.expect(t, crossable(t, a, a + {0, 1}))
	expect_valid_route(t)
	testing.expect(t, can_start_wave())
	testing.expect(t, !buy_gate(wi), "already a gate")

	// It still joins the nodes beyond it: the branch carries on from there.
	testing.expect(t, place_node({0, 5}, a + {0, 1}))
	testing.expect(t, !can_remove_node(tower_at(a + {0, 1})), "nodes still hang off it")
	expect_layout_consistent(t)
	expect_nodes_branch_from_base(t)

	// Not during a wave, and not without the energy.
	g.wave_active = true
	testing.expect(t, !sell_gate(wi))
	testing.expect(t, !buy_gate(wall_index(b, b + {-1, 1})))
	g.wave_active = false
	g.energy = GATE_COST - 1
	testing.expect(t, !buy_gate(wall_index(b, b + {-1, 1})))

	// Selling it gives back the same share as everything else, and shuts
	// the way again.
	testing.expect(t, sell_gate(wi))
	testing.expect_value(t, g.energy, GATE_COST - 1 + int(f32(GATE_COST) * SELL_REFUND))
	testing.expect(t, !g.walls[wi].gate)
	testing.expect(t, !route_ok)
	testing.expect(t, !sell_gate(wi), "not a gate any more")
}

@(test)
removing_a_node_sells_its_gate :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, chain({0, 2}, {0, -1}, 2))
	testing.expect(t, buy_gate(wall_index({0, 1}, {0, 0})))
	testing.expect(t, buy_gate(wall_index({0, 2}, {0, 1})))
	testing.expect_value(t, node_refund(tower_at({0, 0})), int(f32(GATE_COST) * SELL_REFUND))

	energy := g.energy
	testing.expect(t, remove_node(tower_at({0, 0})))
	testing.expect_value(t, g.energy, energy + int(f32(GATE_COST) * SELL_REFUND))
	testing.expect_value(t, len(g.walls), 1)
	testing.expect(t, g.walls[0].gate, "the other gate stays")
	expect_layout_consistent(t)

	// A node with a plain wall gives nothing back.
	testing.expect(t, sell_gate(0))
	testing.expect_value(t, node_refund(tower_at({0, 1})), 0)
}

// --- Economy and rules -------------------------------------------------------

@(test)
towers_are_built_on_nodes :: proc(t: ^testing.T) {
	setup(energy = 100)
	defer teardown()

	testing.expect(t, place_node({0, 1}, {0, 2}))
	testing.expect(t, place_node({1, 0}, {0, 1}))
	i := tower_at({0, 1})
	testing.expect(t, build_tower(i, .Pulse))
	testing.expect_value(t, g.energy, 50)
	testing.expect(t, !build_tower(i, .Frost), "already a tower")
	testing.expect(t, !build_tower(tower_at({1, 0}), .Cannon), "can't afford")
	testing.expect(t, !build_tower(-1, .Pulse))
	testing.expect_value(t, g.energy, 50)

	g.selected = i
	testing.expect_value(t, upgrade_cost(g.towers[i]), 40)
	upgrade_selected()
	testing.expect_value(t, g.towers[i].level, 2)
	testing.expect_value(t, g.energy, 10)
	upgrade_selected() // costs 80, can't afford
	testing.expect_value(t, g.towers[i].level, 2)

	g.energy = 1000
	upgrade_selected()
	testing.expect_value(t, g.towers[i].level, 3)
	upgrade_selected() // already max level
	testing.expect_value(t, g.towers[i].level, 3)
	testing.expect_value(t, g.towers[i].spent, 50 + 40 + 80)

	// Nodes don't upgrade.
	g.selected = tower_at({1, 0})
	energy := g.energy
	upgrade_selected()
	testing.expect_value(t, g.energy, energy)
	testing.expect_value(t, g.towers[g.selected].kind, Tower_Kind.Node)

	// Building and selling are locked during a wave.
	g.wave_active = true
	testing.expect(t, !build_tower(tower_at({1, 0}), .Pulse))
	testing.expect(t, !sell_tower(i))
	g.wave_active = false

	// Selling gives back 70% and leaves the node, walls and all.
	testing.expect(t, sell_tower(i))
	testing.expect_value(t, g.energy, energy + int(f32(50 + 40 + 80) * 0.7))
	testing.expect_value(t, g.towers[i].kind, Tower_Kind.Node)
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, !crossable(t, {0, 1}, {0, 2}))
	testing.expect(t, !sell_tower(i), "nothing left to sell")

	// Nodes never shoot.
	spawn_enemy(.Square)
	g.enemies[0].pos = vertex_pos({1, 0})
	update_towers(1)
	testing.expect_value(t, len(g.projectiles), 0)
}

@(test)
wave_composition :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for w in 1 ..= 10 {
		start_wave()
		testing.expect_value(t, g.wave, w)
		testing.expect_value(t, len(g.queue), 6 + 3 * w)
		for k in g.queue {
			if w < 2 {testing.expect_value(t, k, Enemy_Kind.Square)}
			if w < 4 {testing.expect(t, k != .Hexagon)}
		}
		start_wave() // already running: no-op
		testing.expect_value(t, g.wave, w)
		g.wave_active = false
	}
}

@(test)
leaks_cost_lives_and_end_the_game :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	spawn_enemy(.Square)
	spawn_enemy(.Hexagon)
	for &e in g.enemies {e.hit_base = true}
	cleanup_enemies()
	testing.expect_value(t, g.lives, 20 - 1 - 2)
	testing.expect_value(t, len(g.enemies), 0)

	energy := g.energy
	spawn_enemy(.Triangle)
	g.enemies[0].hp = 0
	cleanup_enemies()
	testing.expect_value(t, g.energy, energy + 4)
	testing.expect_value(t, g.lives, 17)

	g.lives = 1
	spawn_enemy(.Square)
	g.enemies[0].hit_base = true
	update(0)
	testing.expect_value(t, g.state, Game_State.Game_Over)
	testing.expect_value(t, g.lives, 0)
	testing.expect(t, !can_start_wave())
}

// --- Whole-wave simulations --------------------------------------------------

@(test)
first_wave_every_enemy_dies_or_leaks :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 30 * time.Second)
	setup(energy = 1000)
	defer teardown()

	for v in ([][2]int{{2, -4}, {1, -2}, {0, 0}, {1, 1}}) {testing.expect(t, build(v))}
	energy := g.energy

	testing.expect(t, play_wave(t), "wave 1 should finish")
	testing.expect_value(t, g.state, Game_State.Playing)
	testing.expect_value(t, len(g.enemies), 0)

	// Wave 1 is all squares: 5 gold per kill, 1 life per leak, 25 gold for clearing it.
	leaked := 20 - g.lives
	killed := (g.energy - energy - 25) / 5
	testing.expect_value(t, killed + leaked, 9)
}


@(test)
strong_maze_survives_ten_waves :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	setup()
	defer teardown()

	// Three rows of wall with gaps at alternating ends make a zig-zag down
	// from the entrance to the base.
	lay_wall(t, {-3, -4}, {Q_HI, -4})
	lay_wall(t, {-6, -2}, {Q_HI - 1, -2})
	lay_wall(t, {Q_LO + 1, 0}, {Q_HI, 0})
	expect_valid_route(t)

	// Fully upgraded towers in every lane.
	lanes := [][2]int{{-2, -3}, {2, -3}, {6, -3}, {-5, -1}, {-1, -1}, {3, -1}, {6, -1}, {-6, 1}, {-3, 1}, {1, 1}, {4, 1}, {2, -5}}
	kinds := [3]Tower_Kind{.Pulse, .Cannon, .Frost}
	for v, i in lanes {
		testing.expect(t, build(v, kinds[i % 3]))
	}
	for idx in 0 ..< len(g.towers) {
		g.selected = idx
		upgrade_selected()
		upgrade_selected()
	}
	g.selected = -1
	expect_layout_consistent(t)

	for w in 1 ..= 10 {
		testing.expectf(t, play_wave(t), "wave %d should finish", w)
		if !testing.expectf(t, g.state == .Playing, "lost on wave %d", w) {break}
		testing.expect_value(t, len(g.enemies), 0)
	}
	testing.expect_value(t, g.wave, 10)
}

// --- Screen scaling and pointer input ---------------------------------------

@(test)
view_fits_and_centres_the_game :: proc(t: ^testing.T) {
	// The size the game is laid out for: drawn 1:1.
	scale, offset := fit_view(SCREEN_W, SCREEN_H)
	testing.expect_value(t, scale, 1)
	testing.expect_value(t, offset, Vec2{0, 0})

	// A wider screen: full height, bars left and right.
	scale, offset = fit_view(SCREEN_W * 2, SCREEN_H)
	testing.expect_value(t, scale, 1)
	testing.expect_value(t, offset, Vec2{SCREEN_W / 2, 0})

	// A phone in landscape (852x390 CSS pixels at 2x): height limits the size.
	scale, offset = fit_view(1704, 780)
	testing.expect_value(t, scale, f32(780) / SCREEN_H)
	testing.expect_value(t, offset.y, 0)
	testing.expect(t, offset.x > 0)

	// Screen positions map back onto the game area.
	view.scale, view.offset = scale, offset
	defer view = {
		scale = 1,
		dpr   = 1,
	}
	corner := screen_to_game(offset + Vec2{SCREEN_W, SCREEN_H} * scale)
	testing.expect(t, abs(corner.x - SCREEN_W) < 0.01 && abs(corner.y - SCREEN_H) < 0.01)

	// At 2 device pixels per CSS pixel, that phone counts as a small screen.
	view.dpr = 2
	testing.expect(t, compact())
}

node_button :: proc() -> Vec2 {
	return rect_center(node_button_rect())
}

@(test)
drag_off_the_node_button_places_where_released :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Slightly right of (0,1), so it joins the corner down to the right.
	drag(node_button(), spot({0, 1}) + {10, 2})
	testing.expect_value(t, len(g.towers), 1)
	testing.expect_value(t, g.towers[0].kind, Tower_Kind.Node)
	testing.expect_value(t, g.towers[0].vert, [2]int{0, 1})
	testing.expect(t, wall_index({0, 1}, {0, 2}) >= 0)
	testing.expect(t, !g.placing, "one drag places one node")
}

@(test)
tap_node_button_then_board_places :: proc(t: ^testing.T) {
	setup(nodes = 3)
	defer teardown()

	tap(node_button())
	testing.expect(t, g.placing, "tapping the button gets ready to place a node")
	testing.expect_value(t, len(g.towers), 0)
	tap(spot({0, 1}))
	testing.expect_value(t, tower_at({0, 1}), 0)
	testing.expect(t, !g.placing)

	// Shift (desktop) keeps placing, until the nodes run out.
	tap(node_button())
	pointer_pressed(spot({0, 0}))
	pointer_released(spot({0, 0}), keep_placing = true)
	testing.expect(t, tower_at({0, 0}) >= 0)
	testing.expect(t, g.placing)
	pointer_pressed(spot({0, -1}))
	pointer_released(spot({0, -1}), keep_placing = true)
	testing.expect(t, tower_at({0, -1}) >= 0)
	testing.expect(t, !g.placing, "no nodes left")
	expect_nodes_branch_from_base(t)
}

@(test)
placing_cancels :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// While placing, the NODE button reads CANCEL.
	tap(node_button())
	tap(node_button())
	testing.expect(t, !g.placing)

	// Letting go of a drag on another button.
	drag(node_button(), rect_center(start_rect()))
	testing.expect(t, !g.placing)
	testing.expect_value(t, len(g.towers), 0)
	testing.expect(t, !g.wave_active, "dropping a node on START doesn't start the wave")

	// A spot that can't take a node keeps placing, to try somewhere else.
	drag(node_button(), spot({4, -3}))
	testing.expect_value(t, len(g.towers), 0)
	testing.expect(t, g.placing)
	tap(spot({1, 2}))
	testing.expect_value(t, len(g.towers), 1)
}

@(test)
node_button_is_locked_during_a_wave_and_when_out :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	tap(rect_center(start_rect()))
	testing.expect(t, g.wave_active, "the START button starts a wave")
	tap(node_button())
	testing.expect(t, !g.placing)

	// Starting a wave puts down a node being placed.
	g.wave_active = false
	tap(node_button())
	start_wave()
	testing.expect(t, !g.placing)

	g.wave_active = false
	g.node_cap = 0
	tap(node_button())
	testing.expect(t, !g.placing)
}

@(test)
corner_ui_stays_clear_of_the_board :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	rects := [dynamic]rl.Rectangle{}
	defer delete(rects)
	for r in corner_rects() {append(&rects, r)}
	append(&rects, energy_rect(), lives_rect(), wave_rect())
	for r in rects {
		testing.expectf(t, r.x >= 0 && r.y >= 0 && r.x + r.width <= SCREEN_W && r.y + r.height <= SCREEN_H, "%v is off screen", r)
		// No tower spot close enough for a tower to sit under it, and no
		// triangle under it.
		for v in all_verts {
			// Its floor, and the top of a tower standing there.
			for h in ([]f32{0, TOWER_TOP}) {
				p := tilt(vertex_pos(v), h)
				nearest := Vec2{clamp(p.x, r.x, r.x + r.width), clamp(p.y, r.y, r.y + r.height)}
				testing.expectf(t, rl.Vector2Distance(p, nearest) > 24, "%v covers the tower spot %v", r, v)
			}
		}
		for c in all_cells {
			testing.expectf(t, !rl.CheckCollisionPointRec(tilt(cell_center(c)), r), "%v covers the triangle %v", r, c)
		}
		// Nor the base, wherever it is.
		for v in all_verts {
			if border_dist(v) < 2 {continue}
			testing.expectf(t, !rl.CheckCollisionRecs(base_rect(v), r), "%v covers the base at %v", r, v)
		}
	}
	// The buttons don't overlap each other.
	for a, i in corner_rects() {
		for b, j in corner_rects() {
			if i < j {testing.expectf(t, !rl.CheckCollisionRecs(a, b), "%v overlaps %v", a, b)}
		}
	}
}

@(test)
help_and_settings_pause_the_game :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	start_wave()
	for _ in 0 ..< 120 {update(1.0 / 60)}
	testing.expect(t, len(g.enemies) > 0)

	tap(rect_center(help_button_rect()))
	testing.expect_value(t, g.menu, Menu.Help)
	time_then, pos_then := g.time, g.enemies[0].pos
	for _ in 0 ..< 120 {update(1.0 / 60)}
	testing.expect_value(t, g.time, time_then)
	testing.expect_value(t, g.enemies[0].pos, pos_then)

	// Taps inside the panel do nothing; outside, or on the X, close it.
	tap(rect_center(menu_rect(.Help)))
	testing.expect_value(t, g.menu, Menu.Help)
	tap({5, SCREEN_H / 2})
	testing.expect_value(t, g.menu, Menu.None)
	update(1.0 / 60)
	testing.expect(t, g.time > time_then, "closing help resumes the game")

	// Settings holds the feedback button, which isn't on screen otherwise.
	testing.expect(t, !feedback_shown())
	tap(rect_center(settings_button_rect()))
	testing.expect_value(t, g.menu, Menu.Settings)
	testing.expect(t, paused_by_menu())
	testing.expect(t, feedback_shown())
	fr, mr := feedback_rect(), menu_rect(.Settings)
	testing.expect(t, rl.CheckCollisionPointRec(rect_center(fr), mr), "feedback button is in the settings panel")
	tap(rect_center(close_rect(.Settings)))
	testing.expect_value(t, g.menu, Menu.None)
	testing.expect(t, !feedback_shown())
}


@(test)
node_popup_builds_and_removes :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, place_node({1, 1}, {0, 2}))
	tap(spot({1, 1}))
	testing.expect_value(t, g.selected, 0)

	// Build a tower: the popup turns into the tower's.
	energy := g.energy
	tap(rect_center(build_rect(.Frost)))
	testing.expect_value(t, g.towers[0].kind, Tower_Kind.Frost)
	testing.expect_value(t, g.energy, energy - tower_cost(.Frost))
	testing.expect(t, g.selected == 0, "tapping the popup keeps the tower selected")

	tap(rect_center(upgrade_rect()))
	testing.expect_value(t, g.towers[0].level, 2)

	// Selling leaves the node, still selected.
	tap(rect_center(sell_rect()))
	testing.expect_value(t, len(g.towers), 1)
	testing.expect_value(t, g.towers[0].kind, Tower_Kind.Node)
	testing.expect_value(t, g.selected, 0)

	tap(rect_center(remove_rect()))
	testing.expect_value(t, len(g.towers), 0)
	testing.expect_value(t, len(g.walls), 0)
	testing.expect_value(t, g.selected, -1)

	// A corner of the base is a node too: towers go on it, but it can't be
	// removed. Its entry doesn't count as a node placed.
	tap(spot({-2, 3}))
	testing.expect(t, g.selected >= 0 && g.towers[g.selected].vert == [2]int{-2, 3})
	testing.expect_value(t, node_title({-2, 3}), cstring("BASE NODE"))
	testing.expect_value(t, placed_nodes(), 0)
	tap(rect_center(build_rect(.Pulse)))
	testing.expect_value(t, g.towers[g.selected].kind, Tower_Kind.Pulse)
	tap(rect_center(sell_rect()))
	testing.expect_value(t, g.towers[g.selected].kind, Tower_Kind.Node)
	testing.expect(t, !can_remove_node(g.selected))
	tap(rect_center(remove_rect()))
	testing.expect(t, g.selected >= 0 && tower_at({-2, 3}) >= 0, "a built-in node stays")
	clear(&g.towers)
	select()

	// Wherever it is, the popup stays on screen and off its node, for a node
	// and for a tower.
	testing.expect(t, place_node({1, 1}, {0, 2}))
	g.selected = 0
	for kind in ([]Tower_Kind{.Node, .Pulse}) {
		g.towers[0].kind = kind
		for compact_screen in ([]bool{false, true}) {
			view.dpr = compact_screen ? 4 : 1
			for v in all_verts {
				g.towers[0].vert = v
				r := popup_rect()
				testing.expectf(t, r.x >= 0 && r.y >= 0 && r.x + r.width <= SCREEN_W && r.y + r.height <= SCREEN_H, "popup for %v is off screen", v)
				p := spot(v)
				nearest := Vec2{clamp(p.x, r.x, r.x + r.width), clamp(p.y, r.y, r.y + r.height)}
				testing.expectf(t, rl.Vector2Distance(p, nearest) > 24, "popup covers its node at %v", v)
				if kind == .Node {
					last := remove_rect()
					testing.expect(t, last.y + last.height <= r.y + r.height, "REMOVE fits in the popup")
				}
			}
		}
	}
}

@(test)
tapping_a_wall_buys_and_sells_its_gate :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, place_node({1, 1}, {0, 2}))
	mid := (spot({1, 1}) + spot({0, 2})) / 2
	tap(mid)
	testing.expect_value(t, g.wall_sel, 0)
	testing.expect_value(t, g.selected, -1)

	energy := g.energy
	tap(rect_center(gate_rect()))
	testing.expect(t, g.walls[0].gate)
	testing.expect_value(t, g.energy, energy - GATE_COST)
	testing.expect_value(t, g.wall_sel, 0)
	tap(rect_center(gate_rect()))
	testing.expect(t, !g.walls[0].gate)
	testing.expect_value(t, g.energy, energy - GATE_COST + int(f32(GATE_COST) * SELL_REFUND))

	// Close to a node picks the node, and selecting one drops the other.
	tap(spot({1, 1}) + {4, 0})
	testing.expect_value(t, g.selected, 0)
	testing.expect_value(t, g.wall_sel, -1)
	tap(mid)
	testing.expect_value(t, g.selected, -1)
	testing.expect_value(t, g.wall_sel, 0)
	// Empty board drops it.
	tap(spot({-4, 0}))
	testing.expect_value(t, g.wall_sel, -1)

	// Wherever the wall is, the popup stays on screen and off the wall and
	// the nodes at its ends.
	g.wall_sel = 0
	for compact_screen in ([]bool{false, true}) {
		view.dpr = compact_screen ? 4 : 1
		for v in all_verts {
			for d in EDGE_DIRS {
				if !in_verts(v + d) {continue}
				g.walls[0] = Wall{a = v, b = v + d}
				r := popup_rect()
				testing.expectf(t, r.x >= 0 && r.y >= 0 && r.x + r.width <= SCREEN_W && r.y + r.height <= SCREEN_H, "popup for %v is off screen", g.walls[0])
				// The ends, the middle, and the tops of the nodes (unzoomed,
				// heights are game units up the screen).
				top := Vec2{0, NODE_H + 4}
				for p in ([]Vec2{spot(v), spot(v + d), (spot(v) + spot(v + d)) / 2, spot(v) - top, spot(v + d) - top}) {
					nearest := Vec2{clamp(p.x, r.x, r.x + r.width), clamp(p.y, r.y, r.y + r.height)}
					testing.expectf(t, rl.Vector2Distance(p, nearest) > 8, "popup covers %v of wall %v", p, g.walls[0])
				}
			}
		}
	}
}

@(test)
game_over_shows_feedback :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	g.state = .Game_Over
	testing.expect(t, feedback_shown())
	testing.expect(t, rl.CheckCollisionPointRec(rect_center(feedback_rect()), {0, 0, SCREEN_W, SCREEN_H}))
}


// --- Zooming the board ------------------------------------------------------

expect_near :: proc(t: ^testing.T, got, want: Vec2, loc := #caller_location) {
	testing.expectf(t, rl.Vector2Distance(got, want) < 0.01, "got %v, want %v", got, want, loc = loc)
}

@(test)
zoom_keeps_the_board_under_the_fingers :: proc(t: ^testing.T) {
	defer reset_board_view()

	// Unzoomed, scene and game positions are the same.
	p := Vec2{300, 200}
	expect_near(t, game_to_scene(p), p)

	under := game_to_board(p)
	zoom_board(2, p)
	testing.expect_value(t, board_view.zoom, 2)
	expect_near(t, board_to_game(under), p)
	expect_near(t, game_to_board(board_to_game({500, 600})), {500, 600})

	// Zoom stays between the whole board and MAX_ZOOM.
	zoom_board(100, p)
	testing.expect_value(t, board_view.zoom, f32(MAX_ZOOM))
	zoom_board(0.001, p)
	testing.expect_value(t, board_view.zoom, 1)
	expect_near(t, board_view.center, GAME_MID)

	// Fully zoomed out the board can't move; zoomed in it can, but not off screen.
	pan_board({100, 50})
	expect_near(t, board_view.center, GAME_MID)
	zoom_board(2, GAME_MID)
	pan_board({100, 50})
	expect_near(t, board_view.center, GAME_MID - {50, 25})
	pan_board({100_000, -100_000})
	expect_near(t, game_to_scene({0, SCREEN_H}), {0, SCREEN_H})
}

@(test)
tilted_board_fits_and_stays_tappable :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Tilting and untilting the floor gets back to the same place.
	for v in all_verts {
		p := vertex_pos(v)
		expect_near(t, untilt(tilt(p)), p)
		expect_near(t, game_to_board(spot(v)), p)
	}

	// The board, its outer wall and the base all fit on screen, wherever the
	// base is, with room for a tower on the bottom row.
	for v in all_verts {
		top := tilt(vertex_pos(v), OUTER_WALL_H)
		bottom := tilt(vertex_pos(v) + {0, 24})
		testing.expectf(t, top.y > 0 && bottom.y < SCREEN_H, "%v is off screen", v)
		if border_dist(v) < 2 {continue}
		r := base_rect(v)
		testing.expectf(t, r.y > 0 && r.y + r.height < SCREEN_H, "base at %v is off screen", v)
	}

	// Squashing brings rows closer on screen, but neighbouring tower spots
	// are still a fingertip apart, and twice as far as a touch reaches.
	for v in all_verts {
		for d in HEX_DIRS {
			if !in_verts(v + d) {continue}
			gap := rl.Vector2Distance(spot(v), spot(v + d))
			testing.expectf(t, gap > 59, "%v and %v are only %v apart on screen", v, v + d, gap)
			testing.expect(t, gap > 2 * TILT * TOWER_HIT_TOUCH)
		}
	}
}


@(test)
zoomed_in_taps_land_where_they_look :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	zoom_board(2.5, {900, 450})
	v := [2]int{1, 2}
	on_screen := spot(v)
	testing.expect(t, on_board(on_screen), "the spot is still in view")
	// Slightly off the spot on screen still snaps to it.
	drag(node_button(), on_screen + {20, 15})
	testing.expect_value(t, tower_at(v), 0)

	// Tapping it selects it, and the popup sits beside it on screen.
	tap(on_screen)
	testing.expect_value(t, g.selected, 0)
	r := popup_rect()
	nearest := Vec2{clamp(on_screen.x, r.x, r.x + r.width), clamp(on_screen.y, r.y, r.y + r.height)}
	testing.expect(t, rl.Vector2Distance(on_screen, nearest) > 24 * board_view.zoom, "popup covers its node")

	// Moving the node off screen keeps the popup on screen.
	pan_board({100_000, 0})
	r = popup_rect()
	testing.expect(t, r.x >= 0 && r.x + r.width <= SCREEN_W)
}

@(test)
pinch_cancels_a_press :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Pressing a node, then a second finger: no selection.
	testing.expect(t, place_node({1, 2}, {0, 2}))
	pointer_pressed(spot({1, 2}))
	testing.expect_value(t, g.press, Press.Node)
	pointer_cancelled()
	pointer_released(spot({1, 2}))
	testing.expect_value(t, g.selected, -1)

	// A node dragged off the button stays picked, to put down after zooming.
	pointer_pressed(node_button())
	pointer_cancelled()
	testing.expect(t, g.placing)
	tap(spot({1, 1}))
	testing.expect(t, tower_at({1, 1}) >= 0)

	// Empty board moves when dragged; nodes don't.
	pointer_pressed(spot({-4, 1}))
	testing.expect_value(t, g.press, Press.Pan)
	pointer_released(spot({-4, 1}))
	pointer_pressed(spot({1, 2}))
	testing.expect(t, g.press != .Pan)
}

@(test)
game_over_tap_restarts_after_a_moment :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	g.lives = 1
	start_wave()
	for g.state == .Playing {update(1.0 / 60)}
	tap(spot({-4, 0}))
	testing.expect(t, g.state == .Game_Over, "a tap right at the end is ignored")
	for _ in 0 ..< 70 {update(1.0 / 60)}
	tap(spot({-4, 0}))
	testing.expect(t, g.state == .Playing)
	testing.expect_value(t, g.wave, 0)
}

// --- Feedback ---------------------------------------------------------------

@(test)
feedback_link_gets_version_and_device :: proc(t: ^testing.T) {
	template := "https://docs.google.com/forms/d/e/ID/viewform?usp=pp_url&entry.1=GAME_VERSION&entry.2=GAME_DEVICE"
	url := fill_feedback_url(template, "ec72f51-dirty", "iPhone | 844x390@3 | touch", context.temp_allocator)
	testing.expect_value(
		t,
		url,
		"https://docs.google.com/forms/d/e/ID/viewform?usp=pp_url&entry.1=ec72f51-dirty&entry.2=iPhone%20%7C%20844x390%403%20%7C%20touch",
	)

	// The web build leaves the device for the page to fill in.
	later := fill_feedback_url(template, "ec72f51", "GAME_DEVICE", context.temp_allocator)
	testing.expect(t, strings.contains(later, "entry.2=GAME_DEVICE"))
}
