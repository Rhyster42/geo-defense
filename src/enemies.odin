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
	cell:    Cell, // cell whose centre the enemy is walking to
	// Directions of the last two steps, to keep walking straight (see next_step).
	prev_dir, last_dir: Vec2,
	hit_base: bool,  // reached the base; removed and charged next cleanup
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
	return -(f32(dist_at(e.cell)) * STEP + rl.Vector2Distance(e.pos, cell_center(e.cell)))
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
		prev_dir = -portal_out(g.entrance),
		last_dir = -portal_out(g.entrance),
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
		for step > 0 && !e.hit_base {
			target := cell_center(e.cell)
			d := target - e.pos
			l := rl.Vector2Length(d)
			if step < l {
				e.pos += d / l * step
				break
			}
			e.pos = target
			step -= l
			if is_base_cell(e.cell) {
				e.hit_base = true
			} else {
				n, ok := next_step(e.cell, e.prev_dir + e.last_dir)
				if !ok {break}
				e.prev_dir, e.last_dir = e.last_dir, step_dir(e.cell, n)
				e.cell = n
			}
		}
	}
}

cleanup_enemies :: proc() {
	for i := len(g.enemies) - 1; i >= 0; i -= 1 {
		e := g.enemies[i]
		if e.hp <= 0 {
			g.energy += e.reward
			burst(e.pos, enemy_color(e.kind), 10, 200)
			unordered_remove(&g.enemies, i)
		} else if e.hit_base {
			g.lives -= e.kind == .Hexagon ? 2 : 1
			g.leak_flash = 0.4
			burst(vertex_pos(g.base), COL_RED, 14, 220)
			unordered_remove(&g.enemies, i)
		}
	}
}
