package main

import rl "vendor:raylib"

shop_rect :: proc(i: int) -> rl.Rectangle {
	return {GRID_W + 16, f32(HUD_H + 40 + i * 84), 224, 74}
}

upgrade_rect :: proc() -> rl.Rectangle {
	return {GRID_W + 16, f32(HUD_H + 400), 224, 44}
}

sell_rect :: proc() -> rl.Rectangle {
	return {GRID_W + 16, f32(HUD_H + 454), 224, 44}
}

upgrade_selected :: proc() {
	if g.selected < 0 {return}
	t := &g.towers[g.selected]
	cost := upgrade_cost(t^)
	if t.level >= 3 || g.money < cost {return}
	g.money -= cost
	t.spent += cost
	t.level += 1
	burst(cell_center(t.cell), tower_color(t.kind), 16, 220)
}

sell_selected :: proc() {
	if g.selected < 0 {return}
	t := g.towers[g.selected]
	g.money += int(f32(t.spent) * 0.7)
	burst(cell_center(t.cell), tower_color(t.kind), 12, 180)
	ordered_remove(&g.towers, g.selected)
	g.selected = -1
}

pick_shop :: proc(k: Tower_Kind) {
	g.placing = true
	g.place_kind = k
	g.selected = -1
}

handle_input :: proc() {
	if rl.IsKeyPressed(.R) {reset_game(); return}
	if g.state != .Playing {return}

	if rl.IsKeyPressed(.SPACE) && !g.wave_active {start_wave()}
	if rl.IsKeyPressed(.F) {g.speed = g.speed == 1 ? 2 : 1}
	if rl.IsKeyPressed(.ONE) {pick_shop(.Pulse)}
	if rl.IsKeyPressed(.TWO) {pick_shop(.Frost)}
	if rl.IsKeyPressed(.THREE) {pick_shop(.Cannon)}
	if rl.IsKeyPressed(.U) {upgrade_selected()}
	if rl.IsKeyPressed(.S) {sell_selected()}
	if rl.IsKeyPressed(.ESCAPE) || rl.IsMouseButtonPressed(.RIGHT) {
		g.placing = false
		g.selected = -1
	}

	if !rl.IsMouseButtonPressed(.LEFT) {return}
	m := rl.GetMousePosition()

	if m.x >= GRID_W {
		for k in Tower_Kind {
			if rl.CheckCollisionPointRec(m, shop_rect(int(k))) {pick_shop(k)}
		}
		if g.selected >= 0 {
			if rl.CheckCollisionPointRec(m, upgrade_rect()) {upgrade_selected()}
			if rl.CheckCollisionPointRec(m, sell_rect()) {sell_selected()}
		}
		return
	}

	c, ok := mouse_cell()
	if !ok {return}
	if g.placing {
		cost := tower_cost(g.place_kind)
		if can_build(c) && g.money >= cost {
			g.money -= cost
			append(&g.towers, Tower{kind = g.place_kind, cell = c, level = 1, spent = cost})
			burst(cell_center(c), tower_color(g.place_kind), 14, 200)
			if !rl.IsKeyDown(.LEFT_SHIFT) {g.placing = false}
		}
	} else {
		g.selected = tower_at(c)
	}
}
