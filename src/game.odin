package main

import "core:math/rand"

Game_State :: enum {
	Playing,
	Game_Over,
}

Game :: struct {
	state:             Game_State,
	energy:             int,
	lives:             int,
	wave:              int,
	wave_active:       bool,
	queue:             [dynamic]Enemy_Kind,
	queue_idx:         int,
	spawn_timer:       f32,
	spawn_gap:         f32,
	next_id:           int,
	speed:             f32,
	time:              f32,
	leak_flash:        f32, // the base was just hit
	enemies:           [dynamic]Enemy,
	towers:            [dynamic]Tower,
	projectiles:       [dynamic]Projectile,
	particles:         [dynamic]Particle,
	walls:             [dynamic]Wall,
	sectors:           [dynamic]Cell, // triangles walled in all round (sectors.odin)
	panels:            [dynamic]Cell, // sectors with a solar panel
	landmarks:         [dynamic]Landmark, // mountains, lakes and forests (landmarks.odin)
	// How many nodes the player may have on the board (see nodes_left).
	node_cap:          int,
	entrance:          Portal,
	base:              [2]int, // cell enemies are trying to reach
	base_door:         int, // the base's one open side (see base_side)
	selected:          int, // into g.towers, -1 for none
	wall_sel:          int, // into g.walls, -1 for none; never set with `selected`
	gap_sel:           Maybe([2][2]int), // an open edge between two nodes; never set with the others
	sector_sel:        Maybe(Cell), // a sector; never set with the others
	placing:           bool, // a node is following the pointer, to be put down
	// Where the pointer went down, so the release knows what it finishes.
	press:             Press,
	press_vert:        [2]int, // the node pressed (Press.Node)
	press_wall:        int, // the wall pressed (Press.Wall)
	press_gap:         [2][2]int, // the gap pressed (Press.Gap)
	press_sector:      Cell, // the sector pressed (Press.Sector)
	// While dragging empty board (Press.Pan): the pointer last frame, in game units.
	pan_from:          Vec2,
	menu:              Menu,
	over_at:           f32, // g.time when the game ended
}

Press :: enum {
	None,
	Board,
	Node_Button, // the NODE button, which a node can be dragged out of
	Node, // a node on the board, which a release on selects
	Wall, // a wall, the same
	Gap, // an open edge between two nodes, the same
	Sector, // a sector, the same
	Pan, // empty board, which moves when dragged
}

g: Game

reset_game :: proc() {
	clear(&g.enemies)
	clear(&g.towers)
	clear(&g.projectiles)
	clear(&g.particles)
	clear(&g.queue)
	clear(&g.walls)
	clear(&g.sectors)
	clear(&g.panels)
	clear(&g.landmarks)
	g.state = .Playing
	g.energy = 120
	g.lives = 20
	g.wave = 0
	g.wave_active = false
	g.queue_idx = 0
	g.speed = 1
	g.node_cap = NODES_START
	g.selected = -1
	g.wall_sel = -1
	g.gap_sel = nil
	g.sector_sel = nil
	g.placing = false
	g.press = .None
	g.menu = .None
	g.leak_flash = 0
	roll_map()
	recompute_flow()
}

// Waves only start when enemies have a route from the entrance to the base.
can_start_wave :: proc() -> bool {
	return !g.wave_active && route_ok && g.state == .Playing
}

start_wave :: proc() {
	if !can_start_wave() {return}
	// Building is locked for the whole wave; upgrades stay allowed.
	g.placing = false
	g.wave += 1
	w := g.wave
	clear(&g.queue)
	g.queue_idx = 0
	count := 6 + w * 3
	for _ in 0 ..< count {
		k := Enemy_Kind.Square
		r := rand.float32()
		if w >= 4 && r < 0.2 {
			k = .Hexagon
		} else if w >= 2 && r < 0.5 {
			k = .Triangle
		}
		append(&g.queue, k)
	}
	g.spawn_gap = max(0.25, 0.9 - f32(w) * 0.04)
	g.spawn_timer = 0
	g.wave_active = true
}

update :: proc(dt: f32) {
	// Help and settings stop everything, timers included.
	if paused_by_menu() {return}
	g.time += dt
	g.leak_flash = max(0, g.leak_flash - dt)
	if g.state != .Playing {
		update_particles(dt)
		return
	}

	if g.wave_active && g.queue_idx < len(g.queue) {
		g.spawn_timer -= dt
		if g.spawn_timer <= 0 {
			spawn_enemy(g.queue[g.queue_idx])
			g.queue_idx += 1
			g.spawn_timer = g.spawn_gap
		}
	}

	for &e in g.enemies {e.slow = 1}
	update_towers(dt)
	update_enemies(dt)
	update_projectiles(dt)
	update_particles(dt)
	cleanup_enemies()

	if g.wave_active && g.queue_idx >= len(g.queue) && len(g.enemies) == 0 {
		g.wave_active = false
		if g.lives > 0 {
			g.energy += 20 + g.wave * 5
			pay_panels()
			g.node_cap += NODES_PER_WAVE
		}
	}
	if g.lives <= 0 {
		g.lives = 0
		g.state = .Game_Over
		g.over_at = g.time
	}
}
