package main

import rl "vendor:raylib"

Projectile :: struct {
	pos:       Vec2,
	// Only for drawing: where it was fired from, and how high it arcs on the
	// way (see projectile_height).
	start:     Vec2,
	arc:       f32,
	target_id: int,
	dmg:       f32,
	splash:    f32,
	speed:     f32,
	color:     rl.Color,
}

update_projectiles :: proc(dt: f32) {
	for i := len(g.projectiles) - 1; i >= 0; i -= 1 {
		p := &g.projectiles[i]
		target := find_enemy(p.target_id)
		if target == nil || target.hp <= 0 {
			unordered_remove(&g.projectiles, i)
			continue
		}
		d := target.pos - p.pos
		dist := rl.Vector2Length(d)
		step := p.speed * dt
		if dist <= step + target.radius * 0.5 {
			if p.splash > 0 {
				for &o in g.enemies {
					if rl.Vector2Distance(o.pos, p.pos) <= p.splash {o.hp -= p.dmg}
				}
				burst(target.pos, p.color, 14, 220)
			} else {
				target.hp -= p.dmg
				burst(p.pos, p.color, 3, 90)
			}
			unordered_remove(&g.projectiles, i)
		} else {
			p.pos += d / dist * step
		}
	}
}
