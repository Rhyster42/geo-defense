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
	if g.sector_sel != nil {
		draw_sector_popup()
	} else if g.gap_sel != nil {
		draw_gap_popup()
	} else if g.wall_sel >= 0 {
		draw_wall_popup()
	} else if g.selected >= 0 {
		draw_tower_popup()
	}
	switch g.menu {
	case .None:
	case .Settings: draw_settings()
	case .Help:     draw_help()
	}
}

draw_corners :: proc() {
	// Top left: a node to place, how many are left, or a way out of placing.
	sb := node_button_rect()
	node_on := g.placing || (!g.wave_active && nodes_left() > 0)
	draw_button(sb, COL_WALL, node_on, node_on && (hot(sb) || g.placing))
	node_label := g.placing ? cstring("CANCEL") : fmt.ctprintf("NODE (%d)", nodes_left())
	button_label(sb, node_label, fs(26, 30), node_on ? COL_TEXT : COL_DIM)
	hint: [2]cstring
	tap: cstring = view.touch ? "Tap" : "Click"
	switch {
	case g.wave_active:
		hint = {"Building locked", "during the wave"}
	case g.placing:
		hint = {fmt.ctprintf("%s beside a node", tap), "to place it"}
	case nodes_left() <= 0:
		hint = {"No nodes left", fmt.ctprintf("+%d each wave", NODES_PER_WAVE)}
	}
	hs := fs(16, 20)
	for line, i in hint {
		text(line, i32(sb.x) + 4, i32(sb.y + sb.height) + 10 + i32(i) * (hs + 4), hs, COL_DIM)
	}

	// Top right: energy, lives, wave and settings.
	big := fs(30, 34)
	mr := energy_rect()
	energy := fmt.ctprintf("%d", g.energy)
	right := mr.x + mr.width
	draw_bolt({right - f32(rl.MeasureText(energy, big)) - 20, mr.y + mr.height / 2}, COL_ENERGY)
	text_right(energy, i32(right), i32(mr.y + (mr.height - f32(big)) / 2), big, COL_ENERGY)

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

// The energy icon: a lightning bolt about 28px tall, made of two triangles.
draw_bolt :: proc(c: Vec2, col: rl.Color) {
	fill_triangle(c + {4, -14}, c + {-7, 3}, c + {3, 1}, col)
	fill_triangle(c + {-3, -1}, c + {7, -3}, c + {-4, 14}, col)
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

draw_tower_popup :: proc() {
	t := g.towers[g.selected]
	col := tower_color(t.kind)
	r := popup_rect()
	rl.DrawRectangleRec(r, rl.Fade(COL_PANEL, 0.95))
	rl.DrawRectangleLinesEx(r, 2, col)
	if t.kind == .Node {
		draw_node_popup(r)
	} else {
		draw_upgrade_popup(r, t)
	}
}

// A button's label on the left and an energy amount on the right: what it
// costs, or "+N" for what it gives back. With no amount, the label is
// centred.
price_label :: proc(r: rl.Rectangle, label: cstring, amount: cstring, size: i32, enabled: bool) {
	tc := enabled ? COL_TEXT : COL_DIM
	if amount == "" {
		button_label(r, label, size, tc)
		return
	}
	y := i32(r.y + (r.height - f32(size)) / 2)
	text(label, i32(r.x) + 10, y, size, tc)
	text_right(amount, i32(r.x + r.width) - 10, y, size, enabled ? COL_ENERGY : rl.Fade(COL_ENERGY, 0.5))
}

// A key's hint before a label, on desktop only: "[S] ".
key_hint :: proc(key: cstring) -> cstring {
	return view.touch ? "" : fmt.ctprintf("[%s] ", key)
}

refund_text :: proc(n: int) -> cstring {
	return n > 0 ? fmt.ctprintf("+%d", n) : ""
}

draw_popup_box :: proc(r: rl.Rectangle, col: rl.Color, title, desc: cstring) {
	rl.DrawRectangleRec(r, rl.Fade(COL_PANEL, 0.95))
	rl.DrawRectangleLinesEx(r, 2, col)
	text(title, i32(r.x) + 14, i32(r.y) + 12, fs(22, 26), col)
	if !compact() && desc != "" {
		text_right(desc, i32(r.x + r.width) - 14, i32(r.y) + 18, 14, COL_DIM)
	}
}

// A node's popup: the towers it can be built into, and REMOVE.
draw_node_popup :: proc(r: rl.Rectangle) {
	text(node_title(g.towers[g.selected].vert), i32(r.x) + 14, i32(r.y) + 12, fs(22, 26), COL_WALL)
	label_size := fs(18, 22)
	for k in TOWER_KINDS {
		br := build_rect(k)
		ok := can_build_tower(g.selected, k)
		draw_button(br, tower_color(k), ok, ok && hot(br))
		tc := ok ? COL_TEXT : COL_DIM
		name := view.touch ? fmt.ctprintf("%s", tower_name(k)) : fmt.ctprintf("[%d] %s", int(k), tower_name(k))
		x := i32(br.x) + 10
		right := i32(br.x + br.width) - 10
		cost := fmt.ctprintf("%d", tower_cost(k))
		cost_col := ok ? COL_ENERGY : rl.Fade(COL_ENERGY, 0.5)
		if compact() {
			// No room for the description at a readable size.
			y := i32(br.y + (br.height - f32(label_size)) / 2)
			text(name, x, y, label_size, tc)
			text_right(cost, right, y, label_size, cost_col)
		} else {
			text(name, x, i32(br.y) + 5, 18, tc)
			text(tower_desc(k), x, i32(br.y) + 25, 12, COL_DIM)
			text_right(cost, right, i32(br.y + (br.height - 18) / 2), 18, cost_col)
		}
	}
	rr := remove_rect()
	can_remove := can_remove_node(g.selected)
	draw_button(rr, COL_RED, can_remove, can_remove && hot(rr))
	// Its walls' gates are sold along with it, bought walls, and panels in
	// sectors they wall in.
	label := fmt.ctprintf("%sREMOVE", key_hint("S"))
	amount := refund_text(node_refund(g.selected))
	// Other nodes are joined to the base only through this one.
	if !g.wave_active && !can_remove {label, amount = "HOLDS UP NODES", ""}
	if is_fixed_post(g.towers[g.selected].vert) {label, amount = "BUILT IN", ""}
	price_label(rr, label, amount, label_size, can_remove)
}

// What a node's popup calls it: what it's built into the corner of, if
// anything.
node_title :: proc(v: [2]int) -> cstring {
	if is_base_corner(v) {return "BASE NODE"}
	if i := landmark_corner_of(v); i >= 0 {
		switch g.landmarks[i].kind {
		case .Mountain: return "MOUNTAIN NODE"
		case .Lake:     return "LAKE NODE"
		case .Forest:   return "FOREST NODE"
		}
	}
	return "NODE"
}

// A gap's popup: wall it.
draw_gap_popup :: proc() {
	gap := g.gap_sel.?
	r := popup_rect()
	draw_popup_box(r, COL_WALL, "GAP", "Between two nodes")
	br := gap_wall_rect()
	ok := can_buy_wall(gap[0], gap[1])
	draw_button(br, COL_WALL, ok, ok && hot(br))
	price_label(br, fmt.ctprintf("%sWALL", key_hint("W")), fmt.ctprintf("%d", WALL_COST), fs(18, 22), ok)
}

// A wall's popup: turn it into a gate, or a gate back into a wall, or take
// it down.
draw_wall_popup :: proc() {
	w := g.walls[g.wall_sel]
	col := w.gate ? COL_GATE : COL_WALL
	r := popup_rect()
	desc: cstring = w.gate ? "Open to enemies" : "Blocks enemies"
	// A gate here would open up a sector, selling its panel.
	if !w.gate && panels_lost(nil, g.wall_sel) > 0 {desc = "Walls in a panel"}
	draw_popup_box(r, col, w.gate ? "GATE" : "WALL", desc)

	size := fs(18, 22)
	gr := gate_rect()
	ok := w.gate ? can_sell_gate(g.wall_sel) : can_buy_gate(g.wall_sel)
	if w.gate {
		draw_button(gr, COL_RED, ok, ok && hot(gr))
		price_label(gr, fmt.ctprintf("%sSELL GATE", key_hint("S")), refund_text(gate_refund()), size, ok)
	} else {
		draw_button(gr, COL_GATE, ok, ok && hot(gr))
		price_label(gr, fmt.ctprintf("%sGATE", key_hint("G")), fmt.ctprintf("%d", GATE_COST), size, ok)
	}

	rr := remove_wall_rect()
	can_remove := can_remove_wall(g.wall_sel)
	draw_button(rr, COL_RED, can_remove, can_remove && hot(rr))
	// S sells the gate first, when there is one.
	label := fmt.ctprintf("%sREMOVE", w.gate ? "" : key_hint("S"))
	amount := refund_text(wall_remove_refund(g.wall_sel))
	// A node is joined to the base only through this wall.
	if !g.wave_active && !can_remove {label, amount = "HOLDS UP NODES", ""}
	price_label(rr, label, amount, size, can_remove)
}

// A sector's popup: a solar panel to buy, or sell.
draw_sector_popup :: proc() {
	c := g.sector_sel.?
	r := popup_rect()
	panel := has_panel(c)
	desc: cstring = panel ? fmt.ctprintf("+%d each wave", PANEL_ENERGY) : "Walled in"
	draw_popup_box(r, COL_SECTOR, "SECTOR", desc)
	br := panel_rect()
	size := fs(18, 22)
	if panel {
		ok := can_sell_panel(c)
		draw_button(br, COL_RED, ok, ok && hot(br))
		price_label(br, fmt.ctprintf("%sSELL PANEL", key_hint("S")), refund_text(panel_refund()), size, ok)
	} else {
		ok := can_buy_panel(c)
		draw_button(br, COL_ENERGY, ok, ok && hot(br))
		price_label(br, fmt.ctprintf("%sSOLAR PANEL", key_hint("P")), fmt.ctprintf("%d", PANEL_COST), size, ok)
	}
}

draw_upgrade_popup :: proc(r: rl.Rectangle, t: Tower) {
	st := tower_stats(t.kind, t.level)
	col := tower_color(t.kind)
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
	can_up := t.level < 3 && g.energy >= cost
	ur := upgrade_rect()
	draw_button(ur, col, can_up, can_up && hot(ur))
	if t.level >= 3 {
		price_label(ur, "MAX LEVEL", "", label_size, false)
	} else {
		price_label(ur, fmt.ctprintf("%sUPGRADE", key_hint("U")), fmt.ctprintf("%d", cost), label_size, can_up)
	}

	sr := sell_rect()
	can_sell := !g.wave_active
	draw_button(sr, COL_RED, can_sell, can_sell && hot(sr))
	price_label(sr, fmt.ctprintf("%sSELL", key_hint("S")), refund_text(sell_value(t)), label_size, can_sell)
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
		"NODES: place one next to your base, a landmark",
		fmt.ctprintf("or a node, and a wall joins it. Get %d to start", NODES_START),
		fmt.ctprintf("and %d more each wave. %s a node to build", NODES_PER_WAVE, tap),
		"a tower or remove it, a tower to upgrade or sell.",
		fmt.ctprintf("%s a wall for a gate (%d) enemies walk through,", tap, GATE_COST),
		fmt.ctprintf("or a gap between nodes to wall it (%d).", WALL_COST),
		"Wall in a triangle all round to make a SECTOR,",
		fmt.ctprintf("and %s it for a solar panel (%d): +%d energy", view.touch ? "tap" : "click", PANEL_COST, PANEL_ENERGY),
		"each wave. Enemies drop energy too.",
		fmt.ctprintf("%s to zoom in. Drag empty board to move it.", view.touch ? "Pinch" : "Scroll"),
		"Build between waves, and leave enemies a way in.",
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
		text("KEYS  N node   1 2 3 towers   G gate   W wall   P panel   SPACE wave", x, y, fs(18, 22), COL_DIM)
		text("U upgrade   S sell/remove   F speed   H help   R restart   ESC cancel", x, y + fs(26, 30), fs(18, 22), COL_DIM)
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
