// Tests need core:testing (and through it core:os), which has no web build.
#+build !js
package main

// Headless tests for the game logic: pathing, walls, economy and whole waves.
// Nothing here opens a window or draws.
//
// The game keeps its state in the global `g`, so tests must run one at a time:
//
//	odin test src -define:ODIN_TEST_THREADS=1

import "core:math/rand"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import rl "vendor:raylib"

WEST_ROW5 :: Portal{cell = {0, 5}, dir = {-1, 0}}
// One cell in from the east edge, level with the entrance. Its corners are
// (14,5), (15,5), (14,6) and (15,6).
EAST_BASE :: [2]int{COLS - 2, 5}

// Fresh game with a fixed entrance and base, a fixed seed and plenty of money,
// so results don't depend on random rolls.
setup :: proc(entrance := WEST_ROW5, base := EAST_BASE, money := 100_000) {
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
	s := g.entrance.cell
	testing.expect_value(t, len(route), flow_dist[s.x][s.y] + 1, loc = loc)
	testing.expect_value(t, route[0], g.entrance.cell, loc = loc)
	testing.expect_value(t, route[len(route) - 1], g.base, loc = loc)
	for i in 1 ..< len(route) {
		a, b := route[i - 1], route[i]
		d := b - a
		ok := abs(d.x) + abs(d.y) == 1 && can_step(a, d)
		if !testing.expectf(t, ok, "route step %v -> %v is not a legal move", a, b, loc = loc) {return}
	}
}

// Invariants that must hold for any layout of towers and walls.
expect_layout_consistent :: proc(t: ^testing.T, loc := #caller_location) {
	for w in g.walls {
		testing.expectf(t, is_post(w.a) && is_post(w.b), "wall %v has no post at an end", w, loc = loc)
		testing.expectf(t, w.a.x < w.b.x || w.a.y < w.b.y, "wall %v isn't stored low-to-high", w, loc = loc)
		testing.expectf(t, w.a.x == w.b.x || w.a.y == w.b.y, "wall %v isn't straight", w, loc = loc)
		for tw in g.towers {
			testing.expectf(t, !wall_passes_through(w, tw.vert), "wall %v runs over tower at %v", w, tw.vert, loc = loc)
		}
		for v in base_corners() {
			testing.expectf(t, !wall_passes_through(w, v), "wall %v runs over base corner %v", w, v, loc = loc)
		}
	}

	s := g.entrance.cell
	if route_ok {
		expect_valid_route(t, loc)
	} else {
		testing.expect_value(t, flow_dist[s.x][s.y], -1, loc = loc)
	}

	// Every reachable cell has a neighbour one step closer to the base.
	b := g.base
	testing.expect_value(t, flow_dist[b.x][b.y], 0, loc = loc)
	for x in 0 ..< COLS {
		for y in 0 ..< ROWS {
			if flow_dist[x][y] <= 0 {continue}
			_, ok := next_step({x, y}, {1, 0})
			testing.expectf(t, ok, "cell %v is reachable but has no step toward the base", [2]int{x, y}, loc = loc)
		}
	}
}

// --- Pathing ---------------------------------------------------------------

@(test)
open_board_route_is_straight :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	expect_valid_route(t)
	testing.expect_value(t, len(route), COLS - 1)
	for c in route {testing.expect_value(t, c.y, 5)}
	for x in 0 ..< COLS {
		for y in 0 ..< ROWS {
			testing.expectf(t, flow_dist[x][y] >= 0, "cell %v unreachable on an empty board", [2]int{x, y})
		}
	}
	testing.expect(t, can_start_wave())
}

@(test)
walls_block_both_sides :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Vertical wall on line x=4 covering rows 3-4.
	testing.expect(t, build({4, 3}))
	testing.expect(t, build({4, 5}))
	testing.expect(t, make_walls({4, 3}, {4, 5}))
	// Horizontal wall on line y=7 covering columns 6-8.
	testing.expect(t, build({6, 7}))
	testing.expect(t, build({9, 7}))
	testing.expect(t, make_walls({6, 7}, {9, 7}))

	for y in 3 ..< 5 {
		testing.expect(t, !can_step({3, y}, {1, 0}))
		testing.expect(t, !can_step({4, y}, {-1, 0}))
	}
	testing.expect(t, can_step({3, 2}, {1, 0}), "row above the wall is open")
	testing.expect(t, can_step({3, 5}, {1, 0}), "row below the wall is open")

	for x in 6 ..< 9 {
		testing.expect(t, !can_step({x, 6}, {0, 1}))
		testing.expect(t, !can_step({x, 7}, {0, -1}))
	}
	testing.expect(t, can_step({5, 6}, {0, 1}), "column left of the wall is open")
	testing.expect(t, can_step({9, 6}, {0, 1}), "column right of the wall is open")

	// The board edge is a wall too.
	testing.expect(t, !can_step({0, 0}, {-1, 0}))
	testing.expect(t, !can_step({0, 0}, {0, -1}))
	testing.expect(t, !can_step({COLS - 1, ROWS - 1}, {1, 0}))
	testing.expect(t, !can_step({COLS - 1, ROWS - 1}, {0, 1}))

	expect_valid_route(t)
}

@(test)
full_wall_blocks_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({8, 0}))
	testing.expect(t, build({8, ROWS}))
	testing.expect(t, make_walls({8, 0}, {8, ROWS}))
	testing.expect(t, !route_ok)
	testing.expect_value(t, flow_dist[0][5], -1)
	testing.expect(t, !can_start_wave())
	start_wave()
	testing.expect(t, !g.wave_active, "a blocked board must not start a wave")

	remove_wall(wall_index({8, 0}, {8, ROWS}))
	expect_valid_route(t)
	testing.expect(t, can_start_wave())
}

@(test)
route_detours_through_gap :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Wall down line x=8 leaving only the bottom row open.
	testing.expect(t, build({8, 0}))
	testing.expect(t, build({8, ROWS - 1}))
	testing.expect(t, make_walls({8, 0}, {8, ROWS - 1}))

	expect_valid_route(t)
	// 7 + 4 steps to (7,9), 1 across the gap, 6 + 4 to the base.
	testing.expect_value(t, flow_dist[0][5], 22)
	testing.expect(t, slice.contains(route[:], [2]int{7, 9}))
	testing.expect(t, slice.contains(route[:], [2]int{8, 9}))
}

@(test)
entrance_on_border_and_base_inside :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for _ in 0 ..< 1000 {
		roll_map()
		p := g.entrance
		ok := in_grid(p.cell) && !in_grid(p.cell + p.dir) && abs(p.dir.x) + abs(p.dir.y) == 1
		testing.expectf(t, ok, "entrance %v isn't on the border facing out", p)

		b := g.base
		inside := b.x >= 1 && b.x <= COLS - 2 && b.y >= 1 && b.y <= ROWS - 2
		testing.expectf(t, inside, "base %v isn't at least one cell in from the edge", b)
		d := b - p.cell
		testing.expectf(t, abs(d.x) + abs(d.y) >= BASE_MIN_DIST, "base %v is too close to entrance %v", b, p.cell)

		recompute_flow()
		expect_valid_route(t)
	}
}

@(test)
enemies_walk_the_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({8, 0}))
	testing.expect(t, build({8, ROWS - 1}))
	testing.expect(t, make_walls({8, 0}, {8, ROWS - 1}))
	expect_valid_route(t)

	spawn_enemy(.Triangle)
	walked: [dynamic][2]int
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

	blocked := 0
	for _ in 0 ..< 300 {
		clear(&g.towers)
		clear(&g.walls)
		g.money = 100_000
		roll_map()
		recompute_flow()

		for _ in 0 ..< 20 {
			build({rand.int_max(COLS + 1), rand.int_max(ROWS + 1)})
		}
		// Walls between a random post and a new or existing post in line with it.
		corners := base_corners()
		random_post :: proc(corners: [4][2]int) -> [2]int {
			if rand.int_max(4) == 0 {return corners[rand.int_max(4)]}
			return g.towers[rand.int_max(len(g.towers))].vert
		}
		for _ in 0 ..< 30 {
			a := random_post(corners)
			b := random_post(corners)
			if rand.int_max(2) == 0 {b.x = a.x} else {b.y = a.y}
			build(b)
			make_walls(a, b)
		}
		expect_layout_consistent(t)
		if !route_ok {blocked += 1}

		// Selling towers takes their walls with them.
		for _ in 0 ..< 5 {
			g.selected = rand.int_max(len(g.towers))
			sell_selected()
		}
		expect_layout_consistent(t)
	}
	// Make sure the generator actually exercises both cases.
	testing.expectf(t, blocked > 0 && blocked < 300, "only %d of 300 layouts were blocked", blocked)
}

// --- Walls -----------------------------------------------------------------

@(test)
wall_rules :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for v in ([][2]int{{2, 2}, {4, 4}, {2, 6}, {0, 2}, {0, 6}, {3, 0}, {7, 0}, {3, 4}}) {
		testing.expect(t, build(v))
	}
	testing.expect(t, !make_walls({2, 2}, {4, 4}), "diagonal")
	testing.expect(t, !make_walls({2, 2}, {2, 2}), "same tower")
	testing.expect(t, !make_walls({0, 2}, {0, 6}), "along the left border")
	testing.expect(t, !make_walls({3, 0}, {7, 0}), "along the top border")
	testing.expect(t, !make_walls({4, 4}, {4, 8}), "no tower at one end")
	testing.expect_value(t, len(g.walls), 0)

	// Touching the border at one end is fine, and ends are stored low-to-high.
	testing.expect(t, make_walls({3, 4}, {3, 0}))
	testing.expect_value(t, g.walls[0], Wall{{3, 0}, {3, 4}})
	testing.expect(t, !make_walls({3, 0}, {3, 4}), "duplicate")
	testing.expect_value(t, len(g.walls), 1)

	// No building during a wave.
	g.wave_active = true
	testing.expect(t, !make_walls({2, 2}, {2, 6}))
	testing.expect(t, !build({10, 3}))
	g.wave_active = false
	testing.expect(t, make_walls({2, 2}, {2, 6}))
}

@(test)
wall_across_towers_is_split :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	for y in ([]int{2, 5, 8}) {testing.expect(t, build({3, y}))}
	testing.expect(t, make_walls({3, 8}, {3, 2}))
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, wall_index({3, 2}, {3, 5}) >= 0)
	testing.expect(t, wall_index({3, 5}, {3, 8}) >= 0)
	expect_layout_consistent(t)
}

@(test)
tower_on_wall_splits_it :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({3, 2}))
	testing.expect(t, build({3, 8}))
	testing.expect(t, make_walls({3, 2}, {3, 8}))
	blocked_before := wall_v

	testing.expect(t, build({3, 5}))
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, wall_index({3, 2}, {3, 5}) >= 0)
	testing.expect(t, wall_index({3, 5}, {3, 8}) >= 0)
	recompute_flow()
	testing.expect(t, wall_v == blocked_before, "splitting a wall must not change what it blocks")
	expect_layout_consistent(t)
}

@(test)
selling_removes_only_attached_walls :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	a, b, c, d := [2]int{3, 2}, [2]int{3, 5}, [2]int{3, 8}, [2]int{6, 5}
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
	testing.expect(t, !wall_v[3][5] && !wall_v[3][6] && !wall_v[3][7], "edges under the removed wall are open again")
	expect_layout_consistent(t)
}

// --- Base --------------------------------------------------------------------

@(test)
base_corners_are_wall_posts :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	// Between two corners, with no towers at all: closes that side of the base.
	testing.expect(t, make_walls({14, 5}, {15, 5}))
	testing.expect(t, !can_step({14, 4}, {0, 1}), "the top of the base is shut")

	// From a tower to a corner.
	testing.expect(t, build({14, 1}))
	testing.expect(t, make_walls({14, 1}, {14, 5}))
	testing.expect(t, !make_walls({14, 1}, {13, 5}), "no post at (13,5)")

	// A wall dragged from a tower through a corner is split there.
	testing.expect(t, build({14, 9}))
	testing.expect(t, make_walls({14, 1}, {14, 9}))
	testing.expect(t, wall_index({14, 5}, {14, 6}) >= 0)
	testing.expect(t, wall_index({14, 6}, {14, 9}) >= 0)
	testing.expect(t, wall_index({14, 1}, {14, 9}) < 0)
	expect_layout_consistent(t)
}

@(test)
walling_in_the_base_blocks_the_route :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, make_walls({14, 5}, {15, 5}))
	testing.expect(t, make_walls({14, 6}, {15, 6}))
	testing.expect(t, make_walls({15, 5}, {15, 6}))
	// Three sides shut: enemies go round to the open west side.
	expect_valid_route(t)
	testing.expect_value(t, route[len(route) - 2], [2]int{13, 5})

	testing.expect(t, make_walls({14, 5}, {14, 6}))
	testing.expect(t, !route_ok)
	testing.expect(t, !can_start_wave())
}

@(test)
towers_on_base_corners_keep_their_walls :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({15, 6}))
	testing.expect(t, build({15, 9}))
	testing.expect(t, make_walls({15, 6}, {15, 9}))
	testing.expect(t, make_walls({14, 6}, {15, 6}))
	testing.expect_value(t, len(g.walls), 2)

	// The corner still holds the walls up once its tower is gone.
	g.selected = tower_at({15, 6})
	sell_selected()
	testing.expect_value(t, tower_at({15, 6}), -1)
	testing.expect_value(t, len(g.walls), 2)
	testing.expect(t, wall_v[15][6] && wall_h[14][6], "the walls still block")

	// Selling the tower at the other end does take its wall.
	g.selected = tower_at({15, 9})
	sell_selected()
	testing.expect_value(t, len(g.walls), 1)
	testing.expect(t, wall_index({14, 6}, {15, 6}) >= 0)
	expect_layout_consistent(t)
}

@(test)
drag_from_an_empty_base_corner_builds_a_wall :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	testing.expect(t, build({14, 2}))
	drag(vertex_pos({14, 5}), vertex_pos({14, 2}))
	testing.expect(t, wall_index({14, 2}, {14, 5}) >= 0)

	// Tapping an empty corner selects nothing.
	tap(vertex_pos({15, 5}))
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

// --- Economy and rules -----------------------------------------------------

@(test)
buying_and_upgrading :: proc(t: ^testing.T) {
	setup(money = 100)
	defer teardown()

	testing.expect(t, build({5, 5}))
	testing.expect_value(t, g.money, 50)
	testing.expect(t, !build({5, 5}), "vertex already taken")
	testing.expect(t, !build({COLS + 1, 0}), "off the board")
	testing.expect(t, !build({6, 6}, .Cannon), "can't afford")
	testing.expect_value(t, g.money, 50)

	g.selected = tower_at({5, 5})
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

// --- Whole-wave simulations ------------------------------------------------

@(test)
first_wave_every_enemy_dies_or_leaks :: proc(t: ^testing.T) {
	testing.set_fail_timeout(t, 30 * time.Second)
	setup(money = 1000)
	defer teardown()

	for x in ([]int{2, 6, 10, 14}) {testing.expect(t, build({x, 5}))}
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

	// Three walls with alternating gaps make a zig-zag.
	for v in ([][2]int{{4, 0}, {4, ROWS - 1}, {8, 1}, {8, ROWS}, {12, 0}, {12, ROWS - 1}}) {
		testing.expect(t, build(v))
	}
	testing.expect(t, make_walls({4, 0}, {4, ROWS - 1}))
	testing.expect(t, make_walls({8, 1}, {8, ROWS}))
	testing.expect(t, make_walls({12, 0}, {12, ROWS - 1}))
	expect_valid_route(t)

	// Fully upgraded towers in every lane.
	kinds := [3]Tower_Kind{.Pulse, .Cannon, .Frost}
	i := 0
	for x in ([]int{2, 6, 10, 14}) {
		for y in ([]int{2, 5, 8}) {
			testing.expect(t, build({x, y}, kinds[i % 3]))
			i += 1
		}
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
	drag(shop_center(.Frost), vertex_pos({5, 4}) + {6, -5}) // near enough to snap
	testing.expect_value(t, len(g.towers), 1)
	testing.expect_value(t, g.towers[0].kind, Tower_Kind.Frost)
	testing.expect_value(t, g.towers[0].vert, [2]int{5, 4})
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
	tap(vertex_pos({7, 7}))
	testing.expect_value(t, tower_at({7, 7}), 0)
	testing.expect(t, !g.placing)

	// Shift (desktop) keeps placing the same tower.
	tap(shop_center(.Pulse))
	pointer_pressed(vertex_pos({9, 7}))
	pointer_released(vertex_pos({9, 7}), keep_placing = true)
	testing.expect(t, tower_at({9, 7}) >= 0)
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
	testing.expect(t, build({3, 3}))
	drag(shop_center(.Pulse), vertex_pos({3, 3}))
	testing.expect_value(t, len(g.towers), 1)
	testing.expect(t, g.placing)
}

@(test)
shop_is_locked_during_a_wave :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	tap(rect_center(start_rect()))
	testing.expect(t, g.wave_active, "the START button starts a wave")
	drag(shop_center(.Pulse), vertex_pos({5, 5}))
	testing.expect(t, !g.placing)
	testing.expect_value(t, len(g.towers), 0)
}

@(test)
walls_need_two_taps_to_remove :: proc(t: ^testing.T) {
	setup()
	defer teardown()

	a, b := [2]int{6, 2}, [2]int{6, 6}
	testing.expect(t, build(a))
	testing.expect(t, build(b))
	drag(vertex_pos(a), vertex_pos(b))
	testing.expect_value(t, len(g.walls), 1)

	mid := (vertex_pos(a) + vertex_pos(b)) / 2
	tap(mid)
	testing.expect_value(t, len(g.walls), 1)
	testing.expect(t, is_wall_selected(g.walls[0]), "first tap picks the wall")

	// Tapping somewhere else drops the pick.
	tap(vertex_pos({12, 8}))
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

	a, b := [2]int{6, 2}, [2]int{6, 6}
	testing.expect(t, build(a))
	testing.expect(t, build(b))
	testing.expect(t, make_walls(a, b))
	near := (vertex_pos(a) + vertex_pos(b)) / 2 + {18, 0}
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
	tap(vertex_pos({5, 5}))
	testing.expect(t, g.state == .Game_Over, "a tap right at the end is ignored")
	for _ in 0 ..< 70 {update(1.0 / 60)}
	tap(vertex_pos({5, 5}))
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
