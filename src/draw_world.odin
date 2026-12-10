package main

import "core:fmt"
import "core:math"
import rl "vendor:raylib"

dir_vec :: proc(d: [2]int) -> Vec2 {
	return {f32(d.x), f32(d.y)}
}

// Towers sit on grid corners, and enemies pass 32px from them when crossing
// an edge, so shapes are kept to roughly an 18-20px radius.
draw_tower_shape :: proc(kind: Tower_Kind, pos: Vec2, rot: f32, alpha: f32, flash: f32) {
	col := tower_color(kind)
	rl.DrawCircleV(pos, 24, rl.Fade(col, 0.10 * alpha))
	switch kind {
	case .Pulse:
		r := 17 + flash * 16
		rl.DrawPoly(pos, 3, r, rot, rl.Fade(col, 0.25 * alpha))
		rl.DrawPolyLinesEx(pos, 3, r, rot, 3, rl.Fade(col, alpha))
		rl.DrawCircleV(pos, 4, rl.Fade(rl.WHITE, alpha))
	case .Frost:
		rl.DrawPoly(pos, 6, 18, rot, rl.Fade(col, 0.2 * alpha))
		rl.DrawPolyLinesEx(pos, 6, 18, rot, 3, rl.Fade(col, alpha))
		rl.DrawPolyLinesEx(pos, 3, 9, -rot * 2, 2, rl.Fade(col, alpha))
		rl.DrawCircleV(pos, 3, rl.Fade(rl.WHITE, alpha))
	case .Cannon:
		rl.DrawPoly(pos, 4, 20, 45, rl.Fade(col, 0.25 * alpha))
		rl.DrawPolyLinesEx(pos, 4, 20, 45, 3, rl.Fade(col, alpha))
		a := rot * math.RAD_PER_DEG
		dir := Vec2{math.cos(a), math.sin(a)}
		len := 21 - flash * 30
		rl.DrawLineEx(pos, pos + dir * len, 7, rl.Fade(col, alpha))
		rl.DrawCircleV(pos, 5, rl.Fade(rl.WHITE, alpha))
	}
}

draw_range :: proc(pos: Vec2, r: f32, col: rl.Color) {
	rl.DrawCircleV(pos, r, rl.Fade(col, 0.08))
	rl.DrawCircleLines(i32(pos.x), i32(pos.y), r, rl.Fade(col, 0.6))
}

draw_wall :: proc(a, b: Vec2, col: rl.Color, alpha: f32) {
	rl.DrawLineEx(a, b, 14, rl.Fade(col, 0.15 * alpha))
	rl.DrawLineEx(a, b, 5, rl.Fade(col, alpha))
	rl.DrawLineEx(a, b, 1.5, rl.Fade(rl.WHITE, 0.7 * alpha))
}

border_seg :: proc(a, b: [2]int) {
	rl.DrawLineEx(vertex_pos(a), vertex_pos(b), 3, COL_PATH_EDGE)
}

// Board edge, with a gap where the entrance is.
draw_border :: proc() {
	for x in 0 ..< COLS {
		if !is_entrance({x, 0}, {0, -1}) {border_seg({x, 0}, {x + 1, 0})}
		if !is_entrance({x, ROWS - 1}, {0, 1}) {border_seg({x, ROWS}, {x + 1, ROWS})}
	}
	for y in 0 ..< ROWS {
		if !is_entrance({0, y}, {-1, 0}) {border_seg({0, y}, {0, y + 1})}
		if !is_entrance({COLS - 1, y}, {1, 0}) {border_seg({COLS, y}, {COLS, y + 1})}
	}
}

draw_entrance :: proc(col: rl.Color, beat: f32) {
	p := g.entrance
	mid := portal_mid(p)
	along := Vec2{f32(abs(p.dir.y)), f32(abs(p.dir.x))} * (TILE / 2)
	rl.DrawLineEx(mid - along, mid + along, 3, rl.Fade(col, 0.35 + 0.3 * beat))
	pos := mid + dir_vec(p.dir) * 15
	in_dir := -dir_vec(p.dir)
	ang := math.atan2(in_dir.y, in_dir.x) * math.DEG_PER_RAD
	rl.DrawPoly(pos, 3, 11 + 3 * beat, ang, rl.Fade(col, 0.3))
	rl.DrawPolyLinesEx(pos, 3, 11 + 3 * beat, ang, 3, col)
}

// The base, showing the lives it has left, with its four corner posts.
draw_base :: proc(base_col: rl.Color, beat: f32) {
	col := g.leak_flash > 0 ? rl.WHITE : base_col
	c := cell_center(g.base)
	half := f32(TILE / 2 - 6)
	r := rl.Rectangle{c.x - half, c.y - half, 2 * half, 2 * half}
	rl.DrawRectangleRec(r, rl.Fade(col, 0.12 + 0.08 * beat + 2 * g.leak_flash))
	rl.DrawRectangleLinesEx(r, 3, col)
	rl.DrawPolyLinesEx(c, 4, 20, 45, 2, rl.Fade(col, 0.5))
	size := i32(22)
	text_center(fmt.ctprintf("%d", g.lives), i32(c.x), i32(c.y) - size / 2, size, COL_TEXT)

	// Corner posts: walls can start or end here without a tower.
	for v in base_corners() {
		pos := vertex_pos(v)
		rl.DrawCircleV(pos, 10, rl.Fade(col, 0.15))
		rl.DrawPoly(pos, 4, 6, 45, col)
	}
}

// Chevrons flowing along the route enemies will take.
draw_route_chevrons :: proc() {
	if !route_ok {return}
	pts := make([dynamic]Vec2, context.temp_allocator)
	append(&pts, portal_mid(g.entrance))
	for c in route {append(&pts, cell_center(c))}

	s := math.mod(g.time * 60, 64)
	acc := f32(0)
	for i in 0 ..< len(pts) - 1 {
		a, b := pts[i], pts[i + 1]
		l := rl.Vector2Distance(a, b)
		if l <= 0 {continue}
		dir := (b - a) / l
		ang := math.atan2(dir.y, dir.x) * math.DEG_PER_RAD
		for s < acc + l {
			rl.DrawPolyLinesEx(a + dir * (s - acc), 3, 7, ang, 2, rl.Fade(COL_PATH_EDGE, 0.6))
			s += 64
		}
		acc += l
	}
}

draw_board :: proc() {
	beat := (math.sin(g.time * 4) + 1) * 0.5
	for x in 0 ..< COLS {
		for y in 0 ..< ROWS {
			r := rl.Rectangle{f32(BOARD_X + x * TILE), f32(BOARD_Y + y * TILE), TILE, TILE}
			if route_on[x][y] {
				rl.DrawRectangleRec(r, COL_PATH)
				rl.DrawRectangleLinesEx(r, 1, rl.Fade(COL_PATH_EDGE, 0.25 + 0.2 * beat))
			} else {
				rl.DrawRectangleLinesEx(r, 1, COL_GRID)
			}
		}
	}
	draw_border()
	// Intersections towers can go on.
	for x in 0 ..= COLS {
		for y in 0 ..= ROWS {
			rl.DrawCircleV(vertex_pos({x, y}), 2.5, COL_SOCKET)
		}
	}
	draw_route_chevrons()

	// With no route the markers blink red/white until the player opens a path.
	blink := !route_ok && math.mod(g.time, 0.6) < 0.3
	draw_entrance(blink ? COL_RED : COL_SPAWN, beat)
	draw_base(blink ? rl.WHITE : COL_RED, beat)
}

draw_enemy :: proc(e: Enemy) {
	col := enemy_color(e.kind)
	sides := enemy_sides(e.kind)
	if e.slow < 1 {col = {120, 190, 255, 255}}
	rl.DrawCircleV(e.pos, e.radius * 1.7, rl.Fade(col, 0.12))
	rl.DrawPoly(e.pos, sides, e.radius, e.rot, rl.Fade(col, 0.35))
	rl.DrawPolyLinesEx(e.pos, sides, e.radius, e.rot, 3, col)
	if e.hp < e.max_hp {
		w := f32(28)
		x := e.pos.x - w / 2
		y := e.pos.y - e.radius - 10
		rl.DrawRectangleRec({x, y, w, 4}, {0, 0, 0, 180})
		rl.DrawRectangleRec({x, y, w * max(0, e.hp) / e.max_hp, 4}, col)
	}
}

draw_world :: proc() {
	draw_board()

	p := pointer_pos()
	// A finger only points at something while it's touching.
	pointing := on_board(p) && (!view.touch || pointer.down)

	hover := -1
	if pointing && !view.touch && g.state == .Playing && !g.wave_active && !g.placing && !g.dragging {
		hover = wall_under(p)
	}
	for w, i in g.walls {
		col := COL_WALL
		if is_wall_selected(w) {
			// Picked for removal: pulse until confirmed or dropped.
			col = rl.ColorLerp(COL_RED, rl.WHITE, 0.35 + 0.35 * math.sin(g.time * 8))
		} else if i == hover {
			col = rl.WHITE
		}
		draw_wall(vertex_pos(w.a), vertex_pos(w.b), col, 1)
	}

	// Wall being dragged out from a tower.
	if g.dragging && on_board(p) {
		from := vertex_pos(g.drag_from)
		if v, _ := vertex_near(p); v != g.drag_from {
			if can_make_wall(g.drag_from, v) {
				draw_wall(from, vertex_pos(v), COL_WALL, 0.5)
			} else {
				rl.DrawLineEx(from, p, 2, rl.Fade(COL_DIM, 0.6))
			}
		}
	}

	if g.selected >= 0 {
		t := g.towers[g.selected]
		pos := vertex_pos(t.vert)
		draw_range(pos, tower_stats(t.kind, t.level).range, tower_color(t.kind))
		rl.DrawRectangleLinesEx({pos.x - 26, pos.y - 26, 52, 52}, 2, rl.WHITE)
	}

	for t in g.towers {
		pos := vertex_pos(t.vert)
		draw_tower_shape(t.kind, pos, t.rot, 1, t.flash)
		for l in 0 ..< t.level {
			rl.DrawRectangleRec({pos.x - 11 + f32(l) * 8, pos.y + 20, 6, 3}, tower_color(t.kind))
		}
	}

	for e in g.enemies {draw_enemy(e)}

	for p in g.projectiles {
		r := p.splash > 0 ? f32(6) : f32(4)
		rl.DrawCircleV(p.pos, r * 2, rl.Fade(p.color, 0.2))
		rl.DrawCircleV(p.pos, r, p.color)
	}

	for p in g.particles {
		a := p.life / p.max_life
		s := p.size * a
		rl.DrawRectanglePro({p.pos.x, p.pos.y, s, s}, {s / 2, s / 2}, p.rot, rl.Fade(p.color, a))
	}

	// Placement preview, under the pointer or the finger dragging it.
	if g.placing && g.state == .Playing && pointing {
		v, _ := vertex_near(p)
		valid := can_build(v) && g.money >= tower_cost(g.place_kind)
		pos := vertex_pos(v)
		st := tower_stats(g.place_kind, 1)
		draw_range(pos, st.range, valid ? tower_color(g.place_kind) : COL_RED)
		draw_tower_shape(g.place_kind, pos, g.time * 60, valid ? 0.6 : 0.3, 0)
		if !valid {
			rl.DrawRectangleLinesEx({pos.x - 26, pos.y - 26, 52, 52}, 2, COL_RED)
		}
	}
}
