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
	wp:      int,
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

enemy_progress :: proc(e: Enemy) -> f32 {
	if e.wp >= len(WAYPOINTS) {return 1e9}
	return f32(e.wp) * 10000 - rl.Vector2Distance(e.pos, cell_center(WAYPOINTS[e.wp]))
}

spawn_enemy :: proc(k: Enemy_Kind) {
	hp: f32
	speed: f32
	reward: int
	radius: f32
	switch k {
	case .Square:   hp, speed, reward, radius = 30, 70, 5, 16
	case .Triangle: hp, speed, reward, radius = 18, 120, 4, 15
	case .Hexagon:  hp, speed, reward, radius = 120, 45, 12, 20
	}
	hp *= 1 + 0.2 * f32(g.wave - 1)
	g.next_id += 1
	append(&g.enemies, Enemy{
		id = g.next_id,
		kind = k,
		pos = cell_center(WAYPOINTS[0]),
		wp = 1,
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
		if e.wp >= len(WAYPOINTS) {continue}
		target := cell_center(WAYPOINTS[e.wp])
		d := target - e.pos
		dist := rl.Vector2Length(d)
		step := e.speed * e.slow * dt
		if step >= dist {
			e.pos = target
			e.wp += 1
		} else {
			e.pos += d / dist * step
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
		} else if e.wp >= len(WAYPOINTS) {
			g.lives -= e.kind == .Hexagon ? 2 : 1
			g.leak_flash = 0.4
			unordered_remove(&g.enemies, i)
		}
	}
}
