package main

import "core:fmt"
import rl "vendor:raylib"

text :: proc(s: cstring, x, y, size: i32, c: rl.Color) {
	rl.DrawText(s, x, y, size, c)
}

text_center :: proc(s: cstring, cx, y, size: i32, c: rl.Color) {
	w := rl.MeasureText(s, size)
	rl.DrawText(s, cx - w / 2, y, size, c)
}

draw_hud :: proc() {
	rl.DrawRectangle(0, 0, SCREEN_W, HUD_H, COL_PANEL)
	rl.DrawRectangle(0, HUD_H - 3, SCREEN_W, 3, COL_PATH_EDGE)

	text("GEO DEFENSE", 20, 14, 28, COL_TEXT)
	status: cstring
	status_col := COL_DIM
	if g.state == .Game_Over {
		status = "DEFEAT"
	} else if g.wave_active {
		status = fmt.ctprintf("Wave %d  -  %d incoming", g.wave, len(g.queue) - g.queue_idx + len(g.enemies))
	} else if !route_ok {
		status = "Route blocked - open a path to start"
		status_col = COL_RED
	} else {
		status = fmt.ctprintf("Build phase  -  SPACE starts wave %d", g.wave + 1)
	}
	text(status, 20, 48, 20, status_col)

	// money
	rl.DrawPoly({440, 40}, 4, 14, 0, COL_GOLD)
	text(fmt.ctprintf("%d", g.money), 464, 26, 30, COL_GOLD)

	// lives
	lc := g.leak_flash > 0 ? rl.WHITE : COL_RED
	rl.DrawPoly({620, 40}, 4, 14, 45, lc)
	text(fmt.ctprintf("%d", g.lives), 644, 26, 30, lc)

	text(fmt.ctprintf("WAVE %d", g.wave), 780, 26, 30, COL_TEXT)
	text(fmt.ctprintf("SPEED x%d  [F]", int(g.speed)), 960, 30, 20, COL_DIM)
	route_label: cstring = route_ok ? fmt.ctprintf("ROUTE %d", len(route)) : "ROUTE --"
	text(route_label, 1140, 30, 20, route_ok ? COL_TEXT : COL_RED)
}

draw_button :: proc(r: rl.Rectangle, col: rl.Color, enabled: bool, hot: bool) {
	a := enabled ? f32(1) : f32(0.35)
	rl.DrawRectangleRec(r, rl.Fade(col, hot ? 0.25 : 0.1))
	rl.DrawRectangleLinesEx(r, 2, rl.Fade(col, a))
}

draw_panel :: proc() {
	rl.DrawRectangle(FIELD_W, HUD_H, PANEL_W, SCREEN_H - HUD_H, COL_PANEL)
	rl.DrawRectangle(FIELD_W, HUD_H, 3, SCREEN_H - HUD_H, COL_PATH_EDGE)
	text("TOWERS", FIELD_W + 16, HUD_H + 12, 20, COL_DIM)
	if g.wave_active {text("LOCKED", FIELD_W + 160, HUD_H + 14, 16, COL_RED)}

	m := rl.GetMousePosition()
	for k in Tower_Kind {
		r := shop_rect(int(k))
		col := tower_color(k)
		afford := g.money >= tower_cost(k) && !g.wave_active
		active := g.placing && g.place_kind == k
		draw_button(r, col, afford, active || rl.CheckCollisionPointRec(m, r))
		draw_tower_shape(k, {r.x + 36, r.y + 37}, g.time * 40, afford ? 1 : 0.35, 0)
		tc := afford ? COL_TEXT : COL_DIM
		text(fmt.ctprintf("[%d] %s", int(k) + 1, tower_name(k)), i32(r.x) + 76, i32(r.y) + 10, 20, tc)
		text(tower_desc(k), i32(r.x) + 76, i32(r.y) + 36, 14, COL_DIM)
		text(fmt.ctprintf("$%d", tower_cost(k)), i32(r.x) + 76, i32(r.y) + 52, 16, COL_GOLD)
	}

	if g.selected >= 0 {
		t := g.towers[g.selected]
		st := tower_stats(t.kind, t.level)
		col := tower_color(t.kind)
		y := i32(HUD_H + 308)
		x := i32(FIELD_W + 16)
		text(fmt.ctprintf("%s  LV %d", tower_name(t.kind), t.level), x, y, 22, col)
		if t.kind == .Frost {
			text(fmt.ctprintf("Slow: %d%%", int((1 - st.slow) * 100)), x, y + 30, 16, COL_TEXT)
		} else {
			text(fmt.ctprintf("Damage: %d", int(st.dmg)), x, y + 30, 16, COL_TEXT)
		}
		text(fmt.ctprintf("Range: %d", int(st.range)), x, y + 50, 16, COL_TEXT)

		cost := upgrade_cost(t)
		can_up := t.level < 3 && g.money >= cost
		ur := upgrade_rect()
		draw_button(ur, col, can_up, can_up && rl.CheckCollisionPointRec(m, ur))
		label: cstring = t.level >= 3 ? "MAX LEVEL" : fmt.ctprintf("[U] UPGRADE  $%d", cost)
		text_center(label, i32(ur.x + ur.width / 2), i32(ur.y) + 12, 18, can_up ? COL_TEXT : COL_DIM)

		sr := sell_rect()
		can_sell := !g.wave_active
		draw_button(sr, COL_RED, can_sell, can_sell && rl.CheckCollisionPointRec(m, sr))
		text_center(fmt.ctprintf("[S] SELL  $%d", int(f32(t.spent) * 0.7)), i32(sr.x + sr.width / 2), i32(sr.y) + 12, 18, can_sell ? COL_TEXT : COL_DIM)
	}

	help := [?]cstring{
		"Drag tower to tower: wall",
		"Click a wall: remove it",
		"SPACE  next wave",
		"F  speed    R  restart",
		"RMB / ESC  cancel",
	}
	for line, i in help {
		text(line, FIELD_W + 16, i32(SCREEN_H - 26 - 20 * (len(help) - 1 - i)), 14, COL_DIM)
	}
}

draw_game_over :: proc() {
	rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {0, 0, 0, 170})
	cx := i32(SCREEN_W / 2)
	text_center("GAME OVER", cx, 250, 72, COL_RED)
	text_center(fmt.ctprintf("You survived %d waves", max(0, g.wave - 1)), cx, 340, 28, COL_TEXT)
	text_center("Press R to try again", cx, 390, 22, COL_DIM)
}
