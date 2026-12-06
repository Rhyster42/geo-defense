package main

import "core:math"
import rl "vendor:raylib"

draw_tower_shape :: proc(kind: Tower_Kind, pos: Vec2, rot: f32, alpha: f32, flash: f32) {
	col := tower_color(kind)
	rl.DrawCircleV(pos, 30, rl.Fade(col, 0.10 * alpha))
	switch kind {
	case .Pulse:
		r := 22 + flash * 20
		rl.DrawPoly(pos, 3, r, rot, rl.Fade(col, 0.25 * alpha))
		rl.DrawPolyLinesEx(pos, 3, r, rot, 3, rl.Fade(col, alpha))
		rl.DrawCircleV(pos, 5, rl.Fade(rl.WHITE, alpha))
	case .Frost:
		rl.DrawPoly(pos, 6, 24, rot, rl.Fade(col, 0.2 * alpha))
		rl.DrawPolyLinesEx(pos, 6, 24, rot, 3, rl.Fade(col, alpha))
		rl.DrawPolyLinesEx(pos, 3, 12, -rot * 2, 2, rl.Fade(col, alpha))
		rl.DrawCircleV(pos, 4, rl.Fade(rl.WHITE, alpha))
	case .Cannon:
		rl.DrawPoly(pos, 4, 28, 45, rl.Fade(col, 0.25 * alpha))
		rl.DrawPolyLinesEx(pos, 4, 28, 45, 3, rl.Fade(col, alpha))
		a := rot * math.RAD_PER_DEG
		dir := Vec2{math.cos(a), math.sin(a)}
		len := 28 - flash * 40
		rl.DrawLineEx(pos, pos + dir * len, 9, rl.Fade(col, alpha))
		rl.DrawCircleV(pos, 7, rl.Fade(rl.WHITE, alpha))
	}
}

draw_range :: proc(pos: Vec2, r: f32, col: rl.Color) {
	rl.DrawCircleV(pos, r, rl.Fade(col, 0.08))
	rl.DrawCircleLines(i32(pos.x), i32(pos.y), r, rl.Fade(col, 0.6))
}

draw_board :: proc() {
	beat := (math.sin(g.time * 4) + 1) * 0.5
	for x in 0 ..< COLS {
		for y in 0 ..< ROWS {
			r := rl.Rectangle{f32(x * TILE), f32(HUD_H + y * TILE), TILE, TILE}
			if path_cells[x][y] {
				rl.DrawRectangleRec(r, COL_PATH)
				rl.DrawRectangleLinesEx(r, 1, rl.Fade(COL_PATH_EDGE, 0.25 + 0.2 * beat))
			} else {
				rl.DrawRectangleLinesEx(r, 1, COL_GRID)
			}
		}
	}
	// moving chevrons along the path
	offset := math.mod(g.time * 60, 64)
	for i in 0 ..< len(WAYPOINTS) - 1 {
		a := cell_center(WAYPOINTS[i])
		b := cell_center(WAYPOINTS[i + 1])
		dir := rl.Vector2Normalize(b - a)
		length := rl.Vector2Distance(a, b)
		for s := offset; s < length; s += 64 {
			p := a + dir * s
			ang := math.atan2(dir.y, dir.x) * math.DEG_PER_RAD
			if p.x > 0 && p.x < GRID_W {
				rl.DrawPolyLinesEx(p, 3, 7, ang, 2, rl.Fade(COL_PATH_EDGE, 0.5))
			}
		}
	}
	// goal marker
	end := cell_center(WAYPOINTS[len(WAYPOINTS) - 1])
	rl.DrawPolyLinesEx({GRID_W - 20, end.y}, 4, 18 + 4 * beat, 45, 3, COL_RED)
}

draw_enemy :: proc(e: Enemy) {
	col := enemy_color(e.kind)
	sides := enemy_sides(e.kind)
	if e.slow < 1 {col = {120, 190, 255, 255}}
	rl.DrawCircleV(e.pos, e.radius * 1.7, rl.Fade(col, 0.12))
	rl.DrawPoly(e.pos, sides, e.radius, e.rot, rl.Fade(col, 0.35))
	rl.DrawPolyLinesEx(e.pos, sides, e.radius, e.rot, 3, col)
	if e.hp < e.max_hp {
		w := f32(34)
		x := e.pos.x - w / 2
		y := e.pos.y - e.radius - 12
		rl.DrawRectangleRec({x, y, w, 5}, {0, 0, 0, 180})
		rl.DrawRectangleRec({x, y, w * max(0, e.hp) / e.max_hp, 5}, col)
	}
}

draw_world :: proc() {
	draw_board()

	if g.selected >= 0 {
		t := g.towers[g.selected]
		draw_range(cell_center(t.cell), tower_stats(t.kind, t.level).range, tower_color(t.kind))
		pos := cell_center(t.cell)
		rl.DrawRectangleLinesEx({pos.x - 32, pos.y - 32, 64, 64}, 2, rl.WHITE)
	}

	for t in g.towers {
		pos := cell_center(t.cell)
		draw_tower_shape(t.kind, pos, t.rot, 1, t.flash)
		for l in 0 ..< t.level {
			rl.DrawRectangleRec({pos.x - 14 + f32(l) * 10, pos.y + 24, 8, 4}, tower_color(t.kind))
		}
	}

	for e in g.enemies {draw_enemy(e)}

	for p in g.projectiles {
		r := p.splash > 0 ? f32(7) : f32(4)
		rl.DrawCircleV(p.pos, r * 2, rl.Fade(p.color, 0.2))
		rl.DrawCircleV(p.pos, r, p.color)
	}

	for p in g.particles {
		a := p.life / p.max_life
		s := p.size * a
		rl.DrawRectanglePro({p.pos.x, p.pos.y, s, s}, {s / 2, s / 2}, p.rot, rl.Fade(p.color, a))
	}

	// placement ghost
	if g.placing && g.state == .Playing {
		if c, ok := mouse_cell(); ok {
			valid := can_build(c) && g.money >= tower_cost(g.place_kind)
			pos := cell_center(c)
			st := tower_stats(g.place_kind, 1)
			draw_range(pos, st.range, valid ? tower_color(g.place_kind) : COL_RED)
			draw_tower_shape(g.place_kind, pos, g.time * 60, valid ? 0.6 : 0.3, 0)
			if !valid {
				rl.DrawRectangleLinesEx({pos.x - 32, pos.y - 32, 64, 64}, 2, COL_RED)
			}
		}
	}
}
