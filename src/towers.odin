package main

import "core:math"
import rl "vendor:raylib"

Tower_Kind :: enum {
	Pulse,
	Frost,
	Cannon,
}

Tower :: struct {
	kind:     Tower_Kind,
	vert:     [2]int, // grid intersection the tower sits on
	level:    int,
	cooldown: f32,
	rot:      f32,
	spent:    int,
	flash:    f32,
}

Tower_Stats :: struct {
	range:  f32,
	rate:   f32,
	dmg:    f32,
	splash: f32,
	slow:   f32,
}

tower_name :: proc(k: Tower_Kind) -> cstring {
	switch k {
	case .Pulse:  return "PULSE"
	case .Frost:  return "FROST"
	case .Cannon: return "CANNON"
	}
	return ""
}

tower_desc :: proc(k: Tower_Kind) -> cstring {
	switch k {
	case .Pulse:  return "Fast single shots"
	case .Frost:  return "Slows nearby enemies"
	case .Cannon: return "Slow, splash damage"
	}
	return ""
}

tower_cost :: proc(k: Tower_Kind) -> int {
	switch k {
	case .Pulse:  return 50
	case .Frost:  return 70
	case .Cannon: return 110
	}
	return 0
}

tower_color :: proc(k: Tower_Kind) -> rl.Color {
	switch k {
	case .Pulse:  return {60, 230, 255, 255}
	case .Frost:  return {110, 255, 170, 255}
	case .Cannon: return {255, 230, 60, 255}
	}
	return rl.WHITE
}

tower_stats :: proc(k: Tower_Kind, level: int) -> Tower_Stats {
	l := f32(level - 1)
	switch k {
	case .Pulse:
		return {range = 140 + 12 * l, rate = 0.45 - 0.07 * l, dmg = 9 + 6 * l}
	case .Frost:
		return {range = 120 + 15 * l, slow = 0.5 - 0.1 * l}
	case .Cannon:
		return {range = 170 + 12 * l, rate = 1.4 - 0.15 * l, dmg = 28 + 18 * l, splash = 70 + 10 * l}
	}
	return {}
}

upgrade_cost :: proc(t: Tower) -> int {
	return int(f32(tower_cost(t.kind)) * f32(t.level) * 0.8)
}

tower_at :: proc(v: [2]int) -> int {
	for t, i in g.towers {
		if t.vert == v {return i}
	}
	return -1
}

// Towers sit on triangle corners, so they never block enemies; only walls do.
// Building is only allowed between waves, and never in the middle of the base.
can_build :: proc(v: [2]int) -> bool {
	return !g.wave_active && in_verts(v) && v != g.base && tower_at(v) < 0
}

update_towers :: proc(dt: f32) {
	for &t in g.towers {
		st := tower_stats(t.kind, t.level)
		pos := vertex_pos(t.vert)
		t.flash = max(0, t.flash - dt)

		best: ^Enemy
		best_prog := f32(-1e9)
		for &e in g.enemies {
			if rl.Vector2Distance(pos, e.pos) <= st.range + e.radius {
				p := enemy_progress(e)
				if p > best_prog {
					best_prog = p
					best = &e
				}
			}
		}

		if t.kind == .Frost {
			t.rot += dt * 40
			for &e in g.enemies {
				if rl.Vector2Distance(pos, e.pos) <= st.range + e.radius {
					e.slow = min(e.slow, st.slow)
				}
			}
			continue
		}

		t.cooldown -= dt
		if best == nil {continue}
		d := best.pos - pos
		t.rot = math.atan2(d.y, d.x) * math.DEG_PER_RAD
		if t.cooldown <= 0 {
			t.cooldown = st.rate
			t.flash = 0.12
			dir := rl.Vector2Normalize(d)
			muzzle := pos + dir * 18
			p := Projectile{
				pos = muzzle,
				start = muzzle,
				target_id = best.id,
				dmg = st.dmg,
				splash = st.splash,
				speed = 420,
				color = tower_color(t.kind),
			}
			if t.kind == .Cannon {
				p.speed = 300
				p.arc = CANNON_ARC
			}
			append(&g.projectiles, p)
		}
	}
}
