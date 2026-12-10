// Tests need core:testing (and through it core:os), which has no web build.
#+build !js
package main

// Headless tests for the game logic: pathing, walls, economy and whole waves.
// Nothing here opens a window or draws.
//
// The game keeps its state in the global `g`, so tests must run one at a time:
//
//	odin test src -define:ODIN_TEST_THREADS=1
//
// Board coordinates are axial (see map.odin): (0,0) is the middle, rows run
// from r = -6 at the top to r = 6 at the bottom, and q steps right along a row.

import "core:math/rand"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import rl "vendor:raylib"

// The top border edge just left of the middle, and the cell inside it.
TOP_ENTRANCE :: Portal{a = {2, -6}, b = {3, -6}, cell = {2, -6, 0}}
// Three rows below the middle, near the centre line. Its six corners are
// (0,3), (-1,4), (-2,4), (-2,3), (-1,2) and (0,2).
TEST_BASE :: [2]int{-1, 3}

// Fresh game with a fixed entrance and base, a fixed seed and plenty of money,
// so results don't depend on random rolls.
setup :: proc(entrance := TOP_ENTRANCE, base := TEST_BASE, money := 100_000) {
	rand.reset(u64(1))
	reset_game()
	g.entrance = entrance
	g.base = base
	g.money = money
	recompute_flow()
}

// Free everything the game allocated so nothing carries over into the next test.
teardown :: proc() {
	delete(g.enemies)
	delete(g.towers)
	delete(g.projectiles)
	delete(g.particles)
	delete(g.walls)
	delete(g.queue)
	delete(route)
	g = {}
	route = nil
	view = {
		scale = 1,
		dpr   = 1,
	}
}

// Places a tower directly, skipping the shop. Returns whether it was built.
build :: proc(v: [2]int, kind := Tower_Kind.Pulse) -> bool {
	g.place_kind = kind
	return place_tower(v)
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

rect_center :: proc(r: rl.Rectangle) -> Vec2 {
	return {r.x + r.width / 2, r.y + r.height / 2}
}

shop_center :: proc(k: Tower_Kind) -> Vec2 {
	return rect_center(shop_rect(int(k)))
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

// Invariants that must hold for any layout of towers and walls.
expect_layout_consistent :: proc(t: ^testing.T, loc := #caller_location) {
	for w in g.walls {
		testing.expectf(t, is_post(w.a) && is_post(w.b), "wall %v has no post at an end", w, loc = loc)
		testing.expectf(t, vert_less(w.a, w.b), "wall %v isn't stored low-to-high", w, loc = loc)
		_, _, straight := line_steps(w.a, w.b)
		testing.expectf(t, straight, "wall %v isn't straight", w, loc = loc)
		testing.expectf(t, !wall_passes_through(w, g.base), "wall %v runs through the base", w, loc = loc)
		for tw in g.towers {
			testing.expectf(t, !wall_passes_through(w, tw.vert), "wall %v runs over tower at %v", w, tw.vert, loc = loc)
		}
		for v in base_corners() {
			testing.expectf(t, !wall_passes_through(w, v), "wall %v runs over base corner %v", w, v, loc = loc)
		}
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

// --- Board -------------------------------------------------------------------

@(test)
board_is_a_hexagon_of_triangles :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// A hexagon with 6 triangles a side: 6 * 6^2 triangles, 3*6^2 + 3*6 + 1
	// corners, and 6 edges along each of its six sides.
	testing.expect_value(t, len(all_cells), 216)
	testing.expect_value(t, len(all_verts), 127)
	testing.expect_value(t, len(border_edges), 36)

	// It fits the field, and is as tall as the field allows.
	for v in all_verts {
		p := vertex_pos(v)
		testing.expectf(t, p.x > 0 && p.x < FIELD_W && p.y > HUD_H && p.y < SCREEN_H, "vertex %v is off the field at %v", v, p)
	}
	top, bottom := vertex_pos({0, -HEX_N}), vertex_pos({0, HEX_N})
	testing.expect(t, abs(bottom.y - top.y - BOARD_H) < 0.01)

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
		testing.expect(t, hex_dist(e.a) == HEX_N && hex_dist(e.b) == HEX_N)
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

	// One wall in each of the three directions an edge can run.
	lines := [3][2][2]int{{{-3, -2}, {2, -2}}, {{3, -4}, {3, -1}}, {{-2, 0}, {-5, 3}}}
	for l in lines {
		testing.expect(t, build(l[0]))
		testing.expect(t, build(l[1]))
		testing.expect(t, make_walls(l[0], l[1]))
	}
	testing.expect_value(t, len(g.walls), 3)
	for w in g.walls {
		step, n, _ := line_steps(w.a, w.b)
		for k in 0 ..< n {
			a := w.a + step * k
			testing.expectf(t, !crossable(t, a, a + step), "edge %v-%v under a wall is open", a, a + step)
		}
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
	testing.expect(t, build({-HEX_N, 0}))
	testing.expect(t, build({HEX_N, 0}))
	testing.expect(t, make_walls({-HEX_N, 0}, {HEX_N, 0}))
	testing.expect(t, !route_ok)
	testing.expect_value(t, dist_at(g.entrance.cell), -1)
	testing.expect(t, !can_start_wave())
	start_wave()
	testing.expect(t, !g.wave_active, "a blocked board must not start a wave")

	remove_wall(wall_index({-HEX_N, 0}, {HEX_N, 0}))
	expect_valid_route(t)
	testing.expect(t, can_start_wave())
}

@(test)
route_detours_through_gap :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Across the middle row, leaving one edge open at the right-hand corner.
	testing.expect(t, build({-HEX_N, 0}))
	testing.expect(t, build({HEX_N - 1, 0}))
	testing.expect(t, make_walls({-HEX_N, 0}, {HEX_N - 1, 0}))

	expect_valid_route(t)
	gap := edge_cells({HEX_N - 1, 0}, {HEX_N, 0})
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

		testing.expectf(t, hex_dist(g.base) <= HEX_N - 2, "base %v has corners on the border", g.base)
		d := rl.Vector2Distance(portal_mid(p), vertex_pos(g.base))
		testing.expectf(t, d >= BASE_MIN_DIST, "base %v is too close to the entrance", g.base)

		recompute_flow()
		expect_valid_route(t)
	}
}

@(test)
enemies_walk_the_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({-HEX_N, 0}))
	testing.expect(t, build({HEX_N - 1, 0}))
	testing.expect(t, make_walls({-HEX_N, 0}, {HEX_N - 1, 0}))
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
		g.money = 100_000
		roll_map()
		recompute_flow()

		for _ in 0 ..< 20 {
			build(all_verts[rand.int_max(len(all_verts))])
		}
		// Walls from a random post to a new or existing post in line with it.
		corners := base_corners()
		dirs := HEX_DIRS
		for _ in 0 ..< 30 {
			a: [2]int
			if rand.int_max(4) == 0 {
				a = corners[rand.int_max(6)]
			} else {
				a = g.towers[rand.int_max(len(g.towers))].vert
			}
			b := a + dirs[rand.int_max(6)] * (1 + rand.int_max(2 * HEX_N))
			build(b)
			make_walls(a, b)
		}
		expect_layout_consistent(t)
		if !route_ok {blocked_layouts += 1}

		// Selling towers takes their walls with them.
		for _ in 0 ..< 5 {
			g.selected = rand.int_max(len(g.towers))
			sell_selected()
		}
		expect_layout_consistent(t)
	}
	// Make sure the generator actually exercises both cases.
	testing.expectf(t, blocked_layouts > 0 && blocked_layouts < 300, "%d of 300 layouts were blocked", blocked_layouts)
}

// --- Walls -------------------------------------------------------------------

@(test)
wall_rules :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for v in ([][2]int{{-2, -2}, {0, -1}, {0, -6}, {3, -6}, {-6, 0}, {-6, 3}, {1, -6}, {1, -3}}) {
		testing.expect(t, build(v))
	}
	testing.expect(t, !make_walls({-2, -2}, {0, -1}), "not on one line")
	testing.expect(t, !make_walls({-2, -2}, {-2, -2}), "same tower")
	testing.expect(t, !make_walls({0, -6}, {3, -6}), "along the top border")
	testing.expect(t, !make_walls({-6, 0}, {-6, 3}), "along a slanted border")
	testing.expect(t, !make_walls({-2, -2}, {-2, 1}), "no post at one end")
	testing.expect_value(t, len(g.walls), 0)

	// Touching the border at one end is fine, and ends are stored low-to-high.
	testing.expect(t, make_walls({1, -3}, {1, -6}))
	testing.expect_value(t, g.walls[0], Wall{{1, -6}, {1, -3}})
	testing.expect(t, !make_walls({1, -6}, {1, -3}), "duplicate")
	testing.expect_value(t, len(g.walls), 1)

	// No walls through the middle of the base.
	testing.expect(t, !make_walls({0, 3}, {-2, 3}), "across the base")
	testing.expect(t, build({-1, 0}))
	testing.expect(t, build({-1, 6}))
	testing.expect(t, !make_walls({-1, 0}, {-1, 6}), "through the base")

	// No building during a wave.
	g.wave_active = true
	testing.expect(t, !make_walls({0, -1}, {0, -6}))
	testing.expect(t, !build({2, 2}))
	g.wave_active = false
	testing.expect(t, make_walls({0, -1}, {0, -6}))
}

@(test)
wall_across_towers_is_split :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Down-left diagonal through three towers.
	for v in ([][2]int{{4, -4}, {2, -2}, {0, 0}}) {testing.expect(t, build(v))}
	testing.expect(t, make_walls({0, 0}, {4, -4}))
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, wall_index({4, -4}, {2, -2}) >= 0)
	testing.expect(t, wall_index({2, -2}, {0, 0}) >= 0)
	expect_layout_consistent(t)
}

@(test)
tower_on_wall_splits_it :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({3, -5}))
	testing.expect(t, build({3, -1}))
	testing.expect(t, make_walls({3, -5}, {3, -1}))
	blocked_before := blocked

	testing.expect(t, build({3, -3}))
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, wall_index({3, -5}, {3, -3}) >= 0)
	testing.expect(t, wall_index({3, -3}, {3, -1}) >= 0)
	recompute_flow()
	testing.expect(t, blocked == blocked_before, "splitting a wall must not change what it blocks")
	expect_layout_consistent(t)
}

@(test)
selling_removes_only_attached_walls :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	a, b, c, d := [2]int{-3, -3}, [2]int{0, -3}, [2]int{3, -3}, [2]int{0, 0}
	for v in ([][2]int{a, b, c, d}) {testing.expect(t, build(v))}
	testing.expect(t, make_walls(a, c)) // split into a-b and b-c
	testing.expect(t, make_walls(b, d))
	testing.expect_value(t, len(g.walls), 3)

	// Not during a wave.
	g.wave_active = true
	g.selected = tower_at(c)
	sell_selected()
	testing.expect(t, tower_at(c) >= 0, "selling is locked during a wave")
	g.wave_active = false

	money := g.money
	g.selected = tower_at(c)
	sell_selected()
	testing.expect_value(t, tower_at(c), -1)
	testing.expect_value(t, g.money, money + int(f32(tower_cost(.Pulse)) * 0.7))
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, wall_index(a, b) >= 0)
	testing.expect(t, wall_index(b, d) >= 0)
	for x in 0 ..< 3 {
		testing.expectf(t, crossable(t, {x, -3}, {x + 1, -3}), "edge from (%d,-3) is still walled", x)
	}
	expect_layout_consistent(t)
}

// --- Base --------------------------------------------------------------------

@(test)
base_corners_are_wall_posts :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Between two corners, with no towers at all: closes that side of the base.
	testing.expect(t, make_walls({0, 2}, {0, 3}))
	testing.expect(t, !crossable(t, {0, 2}, {0, 3}), "that side of the base is shut")

	// From a tower to a corner.
	testing.expect(t, build({0, -1}))
	testing.expect(t, make_walls({0, -1}, {0, 2}))
	testing.expect(t, !make_walls({0, -1}, {0, 1}), "no post at (0,1)")

	// A wall dragged from a tower past two corners is split at each.
	testing.expect(t, build({0, 5}))
	testing.expect(t, make_walls({0, -1}, {0, 5}))
	testing.expect(t, wall_index({0, 3}, {0, 5}) >= 0)
	testing.expect(t, wall_index({0, -1}, {0, 5}) < 0)
	testing.expect_value(t, len(g.walls), 3)

	// The middle of the base takes no tower.
	testing.expect(t, !build(g.base))
	testing.expect(t, build({-2, 3}))
	expect_layout_consistent(t)
}

@(test)
walling_in_the_base_blocks_the_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	corners := base_corners()
	for i in 0 ..< 5 {
		testing.expect(t, make_walls(corners[i], corners[i + 1]))
	}
	// Five sides shut: enemies go round to the open one.
	expect_valid_route(t)
	last := cell_verts(route[len(route) - 1])
	testing.expect(t, slice.contains(last[:], corners[5]) && slice.contains(last[:], corners[0]), "route comes in the open side")

	testing.expect(t, make_walls(corners[5], corners[0]))
	testing.expect(t, !route_ok)
	testing.expect(t, !can_start_wave())
}

@(test)
towers_on_base_corners_keep_their_walls :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({0, 3}))
	testing.expect(t, build({0, 5}))
	testing.expect(t, make_walls({0, 3}, {0, 5}))
	testing.expect(t, make_walls({0, 2}, {0, 3}))
	testing.expect_value(t, len(g.walls), 2)

	// The corner still holds the walls up once its tower is gone.
	g.selected = tower_at({0, 3})
	sell_selected()
	testing.expect_value(t, tower_at({0, 3}), -1)
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, !crossable(t, {0, 3}, {0, 4}) && !crossable(t, {0, 2}, {0, 3}), "the walls still block")

	// Selling the tower at the other end does take its wall.
	g.selected = tower_at({0, 5})
	sell_selected()
	testing.expect_value(t, len(g.walls), 1)
	testing.expect(t, wall_index({0, 2}, {0, 3}) >= 0)
	expect_layout_consistent(t)
}

@(test)
drag_from_an_empty_base_corner_builds_a_wall :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({0, -1}))
	drag(vertex_pos({0, 2}), vertex_pos({0, -1}))
	testing.expect(t, wall_index({0, -1}, {0, 2}) >= 0)

	// Tapping an empty corner selects nothing.
	tap(vertex_pos({-2, 3}))
	testing.expect_value(t, g.selected, -1)
	testing.expect(t, g.wall_sel == nil)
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

// --- Economy and rules -------------------------------------------------------

@(test)
buying_and_upgrading :: proc(t: ^testing.T) {
	setup(money = 100)
	defer teardown()

	testing.expect(t, build({2, -2}))
	testing.expect_value(t, g.money, 50)
	testing.expect(t, !build({2, -2}), "vertex already taken")
	testing.expect(t, !build({HEX_N + 1, 0}), "off the board")
	testing.expect(t, !build({4, 4}), "off the board past a slanted edge")
	testing.expect(t, !build({1, -1}, .Cannon), "can't afford")
	testing.expect_value(t, g.money, 50)

	g.selected = tower_at({2, -2})
	testing.expect_value(t, upgrade_cost(g.towers[g.selected]), 40)
	upgrade_selected()
	testing.expect_value(t, g.towers[g.selected].level, 2)
	testing.expect_value(t, g.money, 10)
	upgrade_selected() // costs 80, can't afford
	testing.expect_value(t, g.towers[g.selected].level, 2)

	g.money = 1000
	upgrade_selected()
	testing.expect_value(t, g.towers[g.selected].level, 3)
	upgrade_selected() // already max level
	testing.expect_value(t, g.towers[g.selected].level, 3)
	testing.expect_value(t, g.towers[g.selected].spent, 50 + 40 + 80)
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

	money := g.money
	spawn_enemy(.Triangle)
	g.enemies[0].hp = 0
	cleanup_enemies()
	testing.expect_value(t, g.money, money + 4)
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
	setup(money = 1000)
	defer teardown()

	for v in ([][2]int{{2, -4}, {1, -2}, {0, 0}, {1, 1}}) {testing.expect(t, build(v))}
	money := g.money

	testing.expect(t, play_wave(t), "wave 1 should finish")
	testing.expect_value(t, g.state, Game_State.Playing)
	testing.expect_value(t, len(g.enemies), 0)

	// Wave 1 is all squares: 5 gold per kill, 1 life per leak, 25 gold for clearing it.
	leaked := 20 - g.lives
	killed := (g.money - money - 25) / 5
	testing.expect_value(t, killed + leaked, 9)
}

@(test)
strong_maze_survives_ten_waves :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 60 * time.Second)
	setup()
	defer teardown()

	// Three rows of wall with gaps at alternating ends make a zig-zag down
	// from the entrance to the base.
	rows := [3][2][2]int{{{-1, -4}, {6, -4}}, {{-4, -2}, {5, -2}}, {{-5, 0}, {6, 0}}}
	for row in rows {
		testing.expect(t, build(row[0]))
		testing.expect(t, build(row[1]))
		testing.expect(t, make_walls(row[0], row[1]))
	}
	expect_valid_route(t)

	// Fully upgraded towers in every lane.
	lanes := [][2]int{{-2, -3}, {1, -3}, {4, -3}, {-4, -1}, {-1, -1}, {2, -1}, {4, -1}, {-5, 1}, {-3, 1}, {0, 1}, {2, 1}, {1, -5}}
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

@(test)
drag_from_shop_builds_where_released :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	money := g.money
	drag(shop_center(.Frost), vertex_pos({1, -2}) + {6, -5}) // near enough to snap
	testing.expect_value(t, len(g.towers), 1)
	testing.expect_value(t, g.towers[0].kind, Tower_Kind.Frost)
	testing.expect_value(t, g.towers[0].vert, [2]int{1, -2})
	testing.expect_value(t, g.money, money - tower_cost(.Frost))
	testing.expect(t, !g.placing, "one drag builds one tower")
}

@(test)
tap_shop_then_board_builds :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	tap(shop_center(.Cannon))
	testing.expect(t, g.placing, "tapping the shop gets ready to place")
	testing.expect_value(t, len(g.towers), 0)
	tap(vertex_pos({2, -3}))
	testing.expect_value(t, tower_at({2, -3}), 0)
	testing.expect(t, !g.placing)

	// Shift (desktop) keeps placing the same tower.
	tap(shop_center(.Pulse))
	pointer_pressed(vertex_pos({3, -3}))
	pointer_released(vertex_pos({3, -3}), keep_placing = true)
	testing.expect(t, tower_at({3, -3}) >= 0)
	testing.expect(t, g.placing)
}

@(test)
placing_cancels :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Tapping the selected shop item again.
	tap(shop_center(.Pulse))
	tap(shop_center(.Pulse))
	testing.expect(t, !g.placing, "second tap on the same tower cancels")

	// Tapping a different one switches instead.
	tap(shop_center(.Pulse))
	tap(shop_center(.Frost))
	testing.expect(t, g.placing)
	testing.expect_value(t, g.place_kind, Tower_Kind.Frost)

	// Letting go of a drag off the board.
	drag(shop_center(.Pulse), {FIELD_W + 100, SCREEN_H - 150})
	testing.expect(t, !g.placing)
	testing.expect_value(t, len(g.towers), 0)

	// A spot that can't be built on keeps placing, to try somewhere else.
	testing.expect(t, build({-3, -1}))
	drag(shop_center(.Pulse), vertex_pos({-3, -1}))
	testing.expect_value(t, len(g.towers), 1)
	testing.expect(t, g.placing)
}

@(test)
shop_is_locked_during_a_wave :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	tap(rect_center(start_rect()))
	testing.expect(t, g.wave_active, "the START button starts a wave")
	drag(shop_center(.Pulse), vertex_pos({1, -1}))
	testing.expect(t, !g.placing)
	testing.expect_value(t, len(g.towers), 0)
}

@(test)
walls_need_two_taps_to_remove :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	a, b := [2]int{-2, -3}, [2]int{1, -3}
	testing.expect(t, build(a))
	testing.expect(t, build(b))
	drag(vertex_pos(a), vertex_pos(b))
	testing.expect_value(t, len(g.walls), 1)

	mid := (vertex_pos(a) + vertex_pos(b)) / 2
	tap(mid)
	testing.expect_value(t, len(g.walls), 1)
	testing.expect(t, is_wall_selected(g.walls[0]), "first tap picks the wall")

	// Tapping somewhere else drops the pick.
	tap(vertex_pos({-4, 0}))
	testing.expect(t, g.wall_sel == nil)
	tap(mid)
	tap(mid + {3, 0}) // fingers don't land twice in the same spot
	testing.expect_value(t, len(g.walls), 0)
	testing.expect(t, g.wall_sel == nil)
	expect_layout_consistent(t)
}

@(test)
finger_reaches_further_than_mouse :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	a, b := [2]int{-2, -3}, [2]int{1, -3}
	testing.expect(t, build(a))
	testing.expect(t, build(b))
	testing.expect(t, make_walls(a, b))
	near := (vertex_pos(a) + vertex_pos(b)) / 2 + {0, 18}
	testing.expect_value(t, wall_under(near), -1)
	view.touch = true
	testing.expect_value(t, wall_under(near), 0)
}

@(test)
game_over_tap_restarts_after_a_moment :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	g.lives = 1
	start_wave()
	for g.state == .Playing {update(1.0 / 60)}
	tap(vertex_pos({-4, 0}))
	testing.expect(t, g.state == .Game_Over, "a tap right at the end is ignored")
	for _ in 0 ..< 70 {update(1.0 / 60)}
	tap(vertex_pos({-4, 0}))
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
