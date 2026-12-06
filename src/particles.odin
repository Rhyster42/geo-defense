package main

import "core:math"
import "core:math/rand"
import rl "vendor:raylib"

Particle :: struct {
	pos, vel:  Vec2,
	life:      f32,
	max_life:  f32,
	size:      f32,
	rot, spin: f32,
	color:     rl.Color,
}

burst :: proc(pos: Vec2, color: rl.Color, n: int, speed: f32) {
	for _ in 0 ..< n {
		a := rand.float32() * math.TAU
		s := speed * (0.4 + rand.float32() * 0.6)
		life := 0.4 + rand.float32() * 0.4
		append(&g.particles, Particle{
			pos = pos,
			vel = {math.cos(a) * s, math.sin(a) * s},
			life = life,
			max_life = life,
			size = 4 + rand.float32() * 6,
			rot = rand.float32() * 360,
			spin = (rand.float32() - 0.5) * 720,
			color = color,
		})
	}
}

update_particles :: proc(dt: f32) {
	for i := len(g.particles) - 1; i >= 0; i -= 1 {
		p := &g.particles[i]
		p.life -= dt
		if p.life <= 0 {
			unordered_remove(&g.particles, i)
			continue
		}
		p.pos += p.vel * dt
		p.vel *= 1 - min(1, 3 * dt)
		p.rot += p.spin * dt
	}
}
