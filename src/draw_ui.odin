package main

import "core:fmt"
import "core:math"
import rl "vendor:raylib"

// Everything drawn over the board. Positions come from layout.odin.

text :: proc(s: cstring, x, y, size: i32, c: rl.Color) {
	rl.DrawText(s, x, y, size, c)
}

text_center :: proc(s: cstring, cx, y, size: i32, c: rl.Color) {
	w := rl.MeasureText(s, size)
	rl.DrawText(s, cx - w / 2, y, size, c)
}

text_right :: proc(s: cstring, right, y, size: i32, c: rl.Color) {
	rl.DrawText(s, right - rl.MeasureText(s, size), y, size, c)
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

draw_button :: proc(r: rl.Rectangle, col: rl.Color, enabled: bool, hot: bool) {
	a := enabled ? f32(1) : f32(0.35)
	rl.DrawRectangleRec(r, COL_PANEL)
	rl.DrawRectangleRec(r, rl.Fade(col, hot ? 0.25 : 0.1))
	rl.DrawRectangleLinesEx(r, 2, rl.Fade(col, a))
}

// Label centred in a button.
button_label :: proc(r: rl.Rectangle, s: cstring, size: i32, c: rl.Color) {
	text_center(s, i32(r.x + r.width / 2), i32(r.y + (r.height - f32(size)) / 2), size, c)
}

rect_mid :: proc(r: rl.Rectangle) -> Vec2 {
	return {r.x + r.width / 2, r.y + r.height / 2}
}

draw_ui :: proc() {
	draw_corners()
	if g.selected >= 0 {draw_tower_popup()}
	switch g.menu {
	case .None:
	case .Shop:     draw_shop_menu()
	case .Settings: draw_settings()
	case .Help:     draw_help()
	}
}

draw_corners :: proc() {
	// Top left: the shop, or a way out of placing a tower.
	sb := shop_button_rect()
	shop_on := !g.wave_active
	draw_button(sb, COL_PATH_EDGE, shop_on, shop_on && (hot(sb) || g.menu == .Shop))
	shop_label: cstring = g.placing ? "CANCEL" : "SHOP"
	button_label(sb, shop_label, fs(26, 30), shop_on ? COL_TEXT : COL_DIM)
	hint: [2]cstring
	tap: cstring = view.touch ? "Tap" : "Click"
	switch {
	case g.wave_active:
		hint = {"Building locked", "during the wave"}
	case g.placing:
		hint = {fmt.ctprintf("%s the board", tap), "to build"}
	case g.wall_sel != nil:
		hint = {fmt.ctprintf("%s the wall again", tap), "to remove it"}
	}
	if g.menu != .Shop {
		hs := fs(16, 20)
		for line, i in hint {
			text(line, i32(sb.x) + 4, i32(sb.y + sb.height) + 10 + i32(i) * (hs + 4), hs, COL_DIM)
		}
	}

	// Top right: money, lives, wave and settings.
	big := fs(30, 34)
	mr := money_rect()
	money := fmt.ctprintf("%d", g.money)
	right := mr.x + mr.width
	rl.DrawPoly({right - f32(rl.MeasureText(money, big)) - 22, mr.y + mr.height / 2}, 4, 13, 0, COL_GOLD)
	text_right(money, i32(right), i32(mr.y + (mr.height - f32(big)) / 2), big, COL_GOLD)

	lr := lives_rect()
	lives := fmt.ctprintf("%d", g.lives)
	lc := g.leak_flash > 0 ? rl.WHITE : COL_RED
	right = lr.x + lr.width
	rl.DrawPoly({right - f32(rl.MeasureText(lives, big)) - 22, lr.y + lr.height / 2}, 4, 13, 45, lc)
	text_right(lives, i32(right), i32(lr.y + (lr.height - f32(big)) / 2), big, lc)

	wr := wave_rect()
	text_right(fmt.ctprintf("WAVE %d", g.wave), i32(wr.x + wr.width), i32(wr.y + (wr.height - f32(big)) / 2), big, COL_TEXT)

	gr := settings_button_rect()
	draw_button(gr, COL_PATH_EDGE, true, hot(gr) || g.menu == .Settings)
	draw_gear(rect_mid(gr), COL_TEXT)

	// Bottom left: help.
	hr := help_button_rect()
	draw_button(hr, COL_PATH_EDGE, true, hot(hr) || g.menu == .Help)
	button_label(hr, "?", 34, COL_TEXT)

	// Bottom right: speed and the next wave.
	sr := speed_rect()
	draw_button(sr, COL_PATH_EDGE, true, hot(sr) || g.speed > 1)
	speed_label := view.touch ? fmt.ctprintf("x%d", int(g.speed)) : fmt.ctprintf("x%d  [F]", int(g.speed))
	button_label(sr, speed_label, fs(22, 26), COL_TEXT)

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
}

draw_gear :: proc(c: Vec2, col: rl.Color) {
	for i in 0 ..< 8 {
		a := f32(i) * 45 * math.RAD_PER_DEG
		d := Vec2{math.cos(a), math.sin(a)}
		rl.DrawLineEx(c + d * 9, c + d * 17, 6, col)
	}
	rl.DrawCircleV(c, 12, col)
	rl.DrawCircleV(c, 5, COL_PANEL)
}

// A panel with a border, over the board.
draw_panel_box :: proc(r: rl.Rectangle) {
	rl.DrawRectangleRec(r, rl.Fade(COL_PANEL, 0.97))
	rl.DrawRectangleLinesEx(r, 2, COL_PATH_EDGE)
}

draw_close :: proc(m: Menu) {
	r := close_rect(m)
	draw_button(r, COL_PATH_EDGE, true, hot(r))
	c := rect_mid(r)
	rl.DrawLineEx(c - {9, 9}, c + {9, 9}, 3, COL_TEXT)
	rl.DrawLineEx(c + {-9, 9}, c + {9, -9}, 3, COL_TEXT)
}

draw_shop_menu :: proc() {
	draw_panel_box(shop_menu_rect())
	for k in Tower_Kind {
		r := shop_item_rect(k)
		col := tower_color(k)
		afford := g.money >= tower_cost(k)
		draw_button(r, col, afford, hot(r))
		// Tower shapes take a spot on the board and draw it tilted, so
		// untilt the icon's middle to get it drawn there. It stands half
		// its height lower, so the whole tower is centred.
		icon := untilt(Vec2{r.x + 36, r.y + 37} + {0, TOWER_TOP / 2})
		draw_tower_shape(k, icon, g.time * 40, afford ? 1 : 0.35, 0)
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
}

draw_tower_popup :: proc() {
	t := g.towers[g.selected]
	st := tower_stats(t.kind, t.level)
	col := tower_color(t.kind)
	r := popup_rect()
	rl.DrawRectangleRec(r, rl.Fade(COL_PANEL, 0.95))
	rl.DrawRectangleLinesEx(r, 2, col)

	x := i32(r.x) + 14
	y := i32(r.y) + 12
	stat := fs(16, 20)
	text(fmt.ctprintf("%s  LV %d", tower_name(t.kind), t.level), x, y, fs(22, 26), col)
	y += fs(32, 36)
	if t.kind == .Frost {
		text(fmt.ctprintf("Slow: %d%%", int((1 - st.slow) * 100)), x, y, stat, COL_TEXT)
	} else {
		text(fmt.ctprintf("Damage: %d", int(st.dmg)), x, y, stat, COL_TEXT)
	}
	text(fmt.ctprintf("Range: %d", int(st.range)), x, y + stat + 4, stat, COL_TEXT)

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

// Help and settings pause the game; the board dims behind them.
draw_paused_menu :: proc(m: Menu, title: cstring) -> rl.Rectangle {
	rl.DrawRectangle(0, 0, SCREEN_W, SCREEN_H, {0, 0, 0, 150})
	r := menu_rect(m)
	draw_panel_box(r)
	draw_close(m)
	text(title, i32(r.x) + 24, i32(r.y) + 20, fs(30, 34), COL_TEXT)
	text_right("PAUSED", i32(r.x + r.width) - 70, i32(r.y) + 30, fs(16, 20), COL_DIM)
	return r
}

draw_settings :: proc() {
	r := draw_paused_menu(.Settings, "SETTINGS")
	cx := i32(r.x + r.width / 2)
	if feedback_enabled() {
		text_center("Found a bug or have an idea?", cx, i32(r.y) + 80, fs(18, 22), COL_DIM)
		draw_feedback_button()
	}
	draw_version(cx, i32(r.y + r.height) - 40)
}

draw_help :: proc() {
	r := draw_paused_menu(.Help, "HOW TO PLAY")
	tap: cstring = view.touch ? "Tap" : "Click"
	lines := [?]cstring {
		"Enemies come in through the gap in the border",
		"and head for the open side of your base. Each",
		"one that gets in costs a life (hexagons cost 2).",
		"Lose all 20 and it's game over.",
		"",
		fmt.ctprintf("SHOP: pick a tower, then %s a corner to build.", view.touch ? "tap" : "click"),
		"WALLS: drag from one tower to another in a",
		"straight line. Walls are free, and enemies have",
		"to go around them. Base corners count as towers.",
		fmt.ctprintf("%s a wall twice to remove it.", tap),
		fmt.ctprintf("%s a tower to upgrade or sell it.", tap),
		fmt.ctprintf("%s to zoom in. Drag empty board to move it.", view.touch ? "Pinch" : "Scroll"),
		"",
		"Build between waves. Enemies always need a way",
		"through, so you can't wall the base in.",
	}
	size := fs(20, 24)
	line_h := size + fs(10, 8)
	x := i32(r.x) + 28
	y := i32(r.y) + 84
	for line in lines {
		text(line, x, y, size, COL_TEXT)
		y += line_h
	}
	if !view.touch {
		y += 10
		text("KEYS  1 2 3 towers   SPACE wave   F speed", x, y, fs(18, 22), COL_DIM)
		text("U upgrade   S sell   H help   R restart   ESC cancel", x, y + fs(26, 30), fs(18, 22), COL_DIM)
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
