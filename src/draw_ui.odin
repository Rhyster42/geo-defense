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

// Font size for the current screen: `small` is used on small screens (see compact).
fs :: proc(normal, small: i32) -> i32 {
	return compact() ? small : normal
}

// Under the mouse, or under a finger that's pressing it.
hot :: proc(r: rl.Rectangle) -> bool {
	if view.touch && !pointer.down {return false}
	return rl.CheckCollisionPointRec(pointer_pos(), r)
}

hud_status :: proc() -> (cstring, rl.Color) {
	switch {
	case g.state == .Game_Over:
		return "DEFEAT", COL_DIM
	case g.wave_active:
		return fmt.ctprintf("Wave %d  -  %d incoming", g.wave, len(g.queue) - g.queue_idx + len(g.enemies)), COL_DIM
	case g.placing:
		return view.touch ? "Tap the board to build" : "Click the board to build", COL_TEXT
	case g.wall_sel != nil:
		return view.touch ? "Tap the wall again to remove it" : "Click the wall again to remove it", COL_TEXT
	case !route_ok:
		return "Route blocked - open a path", COL_RED
	case view.touch:
		return fmt.ctprintf("Build phase  -  wave %d next", g.wave + 1), COL_DIM
	}
	return fmt.ctprintf("Build phase  -  SPACE starts wave %d", g.wave + 1), COL_DIM
}

draw_hud :: proc() {
	rl.DrawRectangle(0, 0, SCREEN_W, HUD_H, COL_PANEL)
	rl.DrawRectangle(0, HUD_H - 3, SCREEN_W, 3, COL_PATH_EDGE)

	text("GEO DEFENSE", 20, 12, fs(28, 30), COL_TEXT)
	status, status_col := hud_status()
	text(status, 20, fs(48, 46), fs(20, 24), status_col)

	big := fs(30, 34)
	// money
	rl.DrawPoly({440, 40}, 4, 14, 0, COL_GOLD)
	text(fmt.ctprintf("%d", g.money), 464, 40 - big / 2, big, COL_GOLD)

	// lives
	lc := g.leak_flash > 0 ? rl.WHITE : COL_RED
	rl.DrawPoly({620, 40}, 4, 14, 45, lc)
	text(fmt.ctprintf("%d", g.lives), 644, 40 - big / 2, big, lc)

	text(fmt.ctprintf("WAVE %d", g.wave), 760, 40 - big / 2, big, COL_TEXT)

	sr := speed_rect()
	draw_button(sr, COL_PATH_EDGE, true, hot(sr) || g.speed > 1)
	speed_size := fs(20, 24)
	speed_label := view.touch ? fmt.ctprintf("SPEED x%d", int(g.speed)) : fmt.ctprintf("SPEED x%d  [F]", int(g.speed))
	text_center(speed_label, i32(sr.x + sr.width / 2), i32(sr.y + (sr.height - f32(speed_size)) / 2), speed_size, COL_TEXT)

	route_size := fs(20, 24)
	route_label: cstring = route_ok ? fmt.ctprintf("ROUTE %d", len(route)) : "ROUTE --"
	text(route_label, 1140, 40 - route_size / 2, route_size, route_ok ? COL_TEXT : COL_RED)
}

draw_button :: proc(r: rl.Rectangle, col: rl.Color, enabled: bool, hot: bool) {
	a := enabled ? f32(1) : f32(0.35)
	rl.DrawRectangleRec(r, rl.Fade(col, hot ? 0.25 : 0.1))
	rl.DrawRectangleLinesEx(r, 2, rl.Fade(col, a))
}

// Label centred in a button.
button_label :: proc(r: rl.Rectangle, s: cstring, size: i32, c: rl.Color) {
	text_center(s, i32(r.x + r.width / 2), i32(r.y + (r.height - f32(size)) / 2), size, c)
}

draw_panel :: proc() {
	rl.DrawRectangle(FIELD_W, HUD_H, PANEL_W, SCREEN_H - HUD_H, COL_PANEL)
	rl.DrawRectangle(FIELD_W, HUD_H, 3, SCREEN_H - HUD_H, COL_PATH_EDGE)
	text("TOWERS", FIELD_W + 16, HUD_H + 12, fs(20, 22), COL_DIM)
	if g.wave_active {text("LOCKED", FIELD_W + 150, HUD_H + 13, fs(16, 20), COL_RED)}

	for k in Tower_Kind {
		r := shop_rect(int(k))
		col := tower_color(k)
		afford := g.money >= tower_cost(k) && !g.wave_active
		active := g.placing && g.place_kind == k
		draw_button(r, col, afford, active || hot(r))
		draw_tower_shape(k, {r.x + 36, r.y + 37}, g.time * 40, afford ? 1 : 0.35, 0)
		tc := afford ? COL_TEXT : COL_DIM
		x := i32(r.x) + 76
		name := view.touch ? fmt.ctprintf("%s", tower_name(k)) : fmt.ctprintf("[%d] %s", int(k) + 1, tower_name(k))
		if compact() {
			// No room for the description at a readable size.
			text(name, x, i32(r.y) + 10, 24, tc)
			text(fmt.ctprintf("$%d", tower_cost(k)), x, i32(r.y) + 42, 24, COL_GOLD)
		} else {
			text(name, x, i32(r.y) + 10, 20, tc)
			text(tower_desc(k), x, i32(r.y) + 36, 14, COL_DIM)
			text(fmt.ctprintf("$%d", tower_cost(k)), x, i32(r.y) + 52, 16, COL_GOLD)
		}
	}

	if g.selected >= 0 {
		t := g.towers[g.selected]
		st := tower_stats(t.kind, t.level)
		col := tower_color(t.kind)
		y := i32(HUD_H + 304)
		x := i32(FIELD_W + 16)
		stat := fs(16, 22)
		text(fmt.ctprintf("%s  LV %d", tower_name(t.kind), t.level), x, y, fs(22, 26), col)
		if t.kind == .Frost {
			text(fmt.ctprintf("Slow: %d%%", int((1 - st.slow) * 100)), x, y + 32, stat, COL_TEXT)
		} else {
			text(fmt.ctprintf("Damage: %d", int(st.dmg)), x, y + 32, stat, COL_TEXT)
		}
		text(fmt.ctprintf("Range: %d", int(st.range)), x, y + 34 + stat, stat, COL_TEXT)

		label_size := fs(18, 22)
		cost := upgrade_cost(t)
		can_up := t.level < 3 && g.money >= cost
		ur := upgrade_rect()
		draw_button(ur, col, can_up, can_up && hot(ur))
		up_label: cstring
		if t.level >= 3 {
			up_label = "MAX LEVEL"
		} else if view.touch {
			up_label = fmt.ctprintf("UPGRADE  $%d", cost)
		} else {
			up_label = fmt.ctprintf("[U] UPGRADE  $%d", cost)
		}
		button_label(ur, up_label, label_size, can_up ? COL_TEXT : COL_DIM)

		sr := sell_rect()
		can_sell := !g.wave_active
		draw_button(sr, COL_RED, can_sell, can_sell && hot(sr))
		refund := int(f32(t.spent) * 0.7)
		sell_label := view.touch ? fmt.ctprintf("SELL  $%d", refund) : fmt.ctprintf("[S] SELL  $%d", refund)
		button_label(sr, sell_label, label_size, can_sell ? COL_TEXT : COL_DIM)
	}

	br := start_rect()
	can_start := can_start_wave()
	start_label: cstring
	start_col := COL_PATH_EDGE
	switch {
	case g.wave_active:
		start_label = fmt.ctprintf("WAVE %d...", g.wave)
	case !route_ok:
		start_label = "ROUTE BLOCKED"
		start_col = COL_RED
	case:
		start_label = fmt.ctprintf("START WAVE %d", g.wave + 1)
	}
	draw_button(br, start_col, can_start, can_start && hot(br))
	button_label(br, start_label, fs(22, 26), can_start ? COL_TEXT : COL_DIM)

	draw_feedback_button()
	draw_version()

	// Help fills the space under the shop when no tower is selected. Small
	// screens rely on the status line in the HUD instead.
	if compact() || g.selected >= 0 {return}
	mouse_help := [?]cstring {
		"Drag tower to tower: wall",
		"Base corners work as towers",
		"Click a wall twice: remove it",
		"SPACE  next wave",
		"F  speed    R  restart",
		"RMB / ESC  cancel",
	}
	touch_help := [?]cstring {
		"Drag from the shop: build",
		"Drag tower to tower: wall",
		"Base corners work as towers",
		"Tap a wall twice: remove it",
		"Tap a tower: upgrade / sell",
	}
	help := view.touch ? touch_help[:] : mouse_help[:]
	for line, i in help {
		text(line, FIELD_W + 16, i32(HUD_H + 310 + 20 * i), 14, COL_DIM)
	}
}

draw_game_over :: proc() {
	rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {0, 0, 0, 170})
	cx := i32(SCREEN_W / 2)
	text_center("GAME OVER", cx, 250, 72, COL_RED)
	text_center(fmt.ctprintf("You survived %d waves", max(0, g.wave - 1)), cx, 340, fs(28, 34), COL_TEXT)
	if g.time - g.over_at >= RESTART_DELAY {
		again: cstring = view.touch ? "Tap to play again" : "Click or press R to play again"
		text_center(again, cx, 400, fs(22, 30), COL_DIM)
	}
	// Above the overlay: the end of a game is a good moment to ask.
	draw_feedback_button()
}
