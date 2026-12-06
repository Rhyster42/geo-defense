package main

import rl "vendor:raylib"

Enemy_Kind :: enum {
	Square,
	Triangle,
	Hexagon,
}

Enemy :: struct {
	id:      int,
	kind:    Enemy_Kind,
	pos:     Vec2,
	cell:    [2]int, // cell whose centre the enemy is walking to
	dir:     [2]int, // direction of the last step, to keep walking straight
	leaving: bool,   // past the exit cell, walking off the board
	escaped: bool,
	hp:      f32,
	max_hp:  f32,
	speed:   f32,
	slow:    f32,
	rot:     f32,
	reward:  int,
	radius:  f32,
}

enemy_color :: proc(k: Enemy_Kind) -> rl.Color {
	switch k {
	case .Square:   return {255, 70, 110, 255}
	case .Triangle: return {255, 150, 40, 255}
	case .Hexagon:  return {190, 90, 255, 255}
	}
	return rl.WHITE
}

enemy_sides :: proc(k: Enemy_Kind) -> i32 {
	switch k {
	case .Square:   return 4
	case .Triangle: return 3
	case .Hexagon:  return 6
	}
	return 4
}

find_enemy :: proc(id: int) -> ^Enemy {
	for &e in g.enemies {
		if e.id == id {return &e}
	}
	return nil
}

// Higher means closer to leaking. Towers target the highest.
enemy_progress :: proc(e: Enemy) -> f32 {
	if e.leaving {return -rl.Vector2Distance(e.pos, portal_outside(g.exit))}
	steps := flow_dist[e.cell.x][e.cell.y] + 1
	return -(f32(steps) * TILE + rl.Vector2Distance(e.pos, cell_center(e.cell)))
}

spawn_enemy :: proc(k: Enemy_Kind) {
	hp: f32
	speed: f32
	reward: int
	radius: f32
	switch k {
	case .Square:   hp, speed, reward, radius = 30, 70, 5, 12
	case .Triangle: hp, speed, reward, radius = 18, 120, 4, 12
	case .Hexagon:  hp, speed, reward, radius = 120, 45, 12, 15
	}
	hp *= 1 + 0.2 * f32(g.wave - 1)
	g.next_id += 1
	append(&g.enemies, Enemy{
		id = g.next_id,
		kind = k,
		pos = portal_outside(g.entrance),
		cell = g.entrance.cell,
		dir = -g.entrance.dir,
		hp = hp,
		max_hp = hp,
		speed = speed,
		slow = 1,
		reward = reward,
		radius = radius,
	})
}

update_enemies :: proc(dt: f32) {
	for &e in g.enemies {
		e.rot += dt * 90
		step := e.speed * e.slow * dt
		for step > 0 && !e.escaped {
			target := e.leaving ? portal_outside(g.exit) : cell_center(e.cell)
			d := target - e.pos
			l := rl.Vector2Length(d)
			if step < l {
				e.pos += d / l * step
				break
			}
			e.pos = target
			step -= l
			if e.leaving {
				e.escaped = true
			} else if e.cell == g.exit.cell {
				e.leaving = true
			} else {
				nd, ok := next_step(e.cell, e.dir)
				if !ok {break}
				e.dir = nd
				e.cell += nd
			}
		}
	}
}

cleanup_enemies :: proc() {
	for i := len(g.enemies) - 1; i >= 0; i -= 1 {
		e := g.enemies[i]
		if e.hp <= 0 {
			g.money += e.reward
			burst(e.pos, enemy_color(e.kind), 10, 200)
			unordered_remove(&g.enemies, i)
		} else if e.escaped {
			g.lives -= e.kind == .Hexagon ? 2 : 1
			g.leak_flash = 0.4
			unordered_remove(&g.enemies, i)
		}
	}
}
