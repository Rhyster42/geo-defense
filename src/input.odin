package main

import rl "vendor:raylib"

shop_rect :: proc(i: int) -> rl.Rectangle {
	return {FIELD_W + 16, f32(HUD_H + 40 + i * 84), 224, 74}
}

upgrade_rect :: proc() -> rl.Rectangle {
	return {FIELD_W + 16, f32(HUD_H + 400), 224, 44}
}

sell_rect :: proc() -> rl.Rectangle {
	return {FIELD_W + 16, f32(HUD_H + 454), 224, 44}
}

// Upgrades don't change the route, so they're allowed mid-wave.
upgrade_selected :: proc() {
	if g.selected < 0 {return}
	t := &g.towers[g.selected]
	cost := upgrade_cost(t^)
	if t.level >= 3 || g.money < cost {return}
	g.money -= cost
	t.spent += cost
	t.level += 1
	burst(vertex_pos(t.vert), tower_color(t.kind), 16, 220)
}

// Selling also removes the tower's walls, so it's only allowed between waves.
sell_selected :: proc() {
	if g.selected < 0 || g.wave_active {return}
	t := g.towers[g.selected]
	g.money += int(f32(t.spent) * 0.7)
	burst(vertex_pos(t.vert), tower_color(t.kind), 12, 180)
	ordered_remove(&g.towers, g.selected)
	g.selected = -1
	remove_walls_at(t.vert)
}

pick_shop :: proc(k: Tower_Kind) {
	if g.wave_active {return}
	g.placing = true
	g.place_kind = k
	g.selected = -1
}

place_tower :: proc(v: [2]int) {
	cost := tower_cost(g.place_kind)
	if !can_build(v) || g.money < cost {return}
	g.money -= cost
	append(&g.towers, Tower{kind = g.place_kind, vert = v, level = 1, spent = cost})
	split_walls_at(v)
	burst(vertex_pos(v), tower_color(g.place_kind), 14, 200)
	if !rl.IsKeyDown(.LEFT_SHIFT) {g.placing = false}
}

handle_input :: proc() {
	if rl.IsKeyPressed(.R) {reset_game(); return}
	if g.state != .Playing {return}

	if rl.IsKeyPressed(.SPACE) {start_wave()}
	if rl.IsKeyPressed(.F) {g.speed = g.speed == 1 ? 2 : 1}
	if rl.IsKeyPressed(.ONE) {pick_shop(.Pulse)}
	if rl.IsKeyPressed(.TWO) {pick_shop(.Frost)}
	if rl.IsKeyPressed(.THREE) {pick_shop(.Cannon)}
	if rl.IsKeyPressed(.U) {upgrade_selected()}
	if rl.IsKeyPressed(.S) {sell_selected()}
	if rl.IsKeyPressed(.ESCAPE) || rl.IsMouseButtonPressed(.RIGHT) {
		g.placing = false
		g.selected = -1
		g.dragging = false
	}

	if rl.IsMouseButtonPressed(.LEFT) {handle_press()}
	// Checked after the press so a tap that starts and ends in one frame still lands.
	if rl.IsMouseButtonReleased(.LEFT) && g.dragging {finish_drag()}
}

handle_press :: proc() {
	m := rl.GetMousePosition()

	if m.x >= FIELD_W {
		for k in Tower_Kind {
			if rl.CheckCollisionPointRec(m, shop_rect(int(k))) {pick_shop(k)}
		}
		if g.selected >= 0 {
			if rl.CheckCollisionPointRec(m, upgrade_rect()) {upgrade_selected()}
			if rl.CheckCollisionPointRec(m, sell_rect()) {sell_selected()}
		}
		return
	}

	v, vd, ok := mouse_vertex()
	if !ok {return}
	if g.placing {
		place_tower(v)
		return
	}
	// Pressing a tower starts a drag: release on the same tower selects it,
	// release on another tower in line builds a wall.
	if tower_at(v) >= 0 && vd <= TOWER_HIT {
		g.dragging = true
		g.drag_from = v
		return
	}
	// Walls are free, so tapping one just removes it.
	if !g.wave_active {
		if wi := wall_at_point(m); wi >= 0 {
			remove_wall(wi)
			return
		}
	}
	g.selected = -1
}

finish_drag :: proc() {
	g.dragging = false
	v, _, ok := mouse_vertex()
	if !ok {return}
	if v == g.drag_from {
		g.selected = tower_at(v)
	} else {
		make_walls(g.drag_from, v)
	}
}
