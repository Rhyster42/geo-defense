package main

import rl "vendor:raylib"

// Mouse and touch share one path: a press and a release at positions in game
// units (see view.odin), so a tap is a click and a drag is a mouse drag.
// Zooming is separate: a pinch or the mouse wheel (Gesture), which never
// counts as a tap.

// The left mouse button or first finger, in screen pixels. Each platform's
// poll_pointer fills it in once per frame (main_desktop.odin, main_web.odin).
Pointer :: struct {
	pos:         Vec2,
	down:        bool,
	// Went down / came up since the last frame. Both can be set at once when
	// a quick tap fits inside a single frame.
	pressed:     bool,
	released:    bool,
	// Where those happened, which can differ from `pos` if the pointer moved
	// again before the frame.
	press_pos:   Vec2,
	release_pos: Vec2,
	// A second finger came down, turning the touch into a pinch: forget the
	// press without finishing it. No release follows.
	cancelled:   bool,
}

pointer: Pointer

// Pinching and the mouse wheel since the last frame, in screen pixels.
// poll_pointer fills it in too.
Gesture :: struct {
	zoom:   f32, // factor to zoom by, 1 for none
	anchor: Vec2, // where to zoom around: between the fingers, or the mouse
	pan:    Vec2, // how far the fingers moved together
}

gesture := Gesture {
	zoom = 1,
}

// Upgrades don't change the route, so they're allowed mid-wave.
upgrade_selected :: proc() {
	if g.selected < 0 {return}
	t := &g.towers[g.selected]
	cost := upgrade_cost(t^)
	if t.kind == .Node || t.level >= 3 || g.energy < cost {return}
	g.energy -= cost
	t.spent += cost
	t.level += 1
	burst(vertex_pos(t.vert), tower_color(t.kind), 16, 220)
}

// Builds a tower on the selected node.
build_selected :: proc(k: Tower_Kind) {
	if g.selected >= 0 {build_tower(g.selected, k)}
}

// Sells the selected tower, leaving its node, removes the selected node, or
// sells the selected wall's gate, or takes the wall down if it has none, or
// sells the selected sector's panel.
sell_selected :: proc() {
	if g.sector_sel != nil {
		panel_selected(buy = false)
		return
	}
	if g.wall_sel >= 0 {
		if g.walls[g.wall_sel].gate {
			sell_gate(g.wall_sel)
		} else {
			remove_selected_wall()
		}
		return
	}
	if g.selected < 0 {return}
	if g.towers[g.selected].kind != .Node {
		sell_tower(g.selected)
	} else if remove_node(g.selected) {
		g.selected = -1
	}
}

buy_gate_selected :: proc() {
	if g.wall_sel >= 0 {buy_gate(g.wall_sel)}
}

remove_selected_wall :: proc() {
	if g.wall_sel >= 0 && remove_wall(g.wall_sel) {g.wall_sel = -1}
}

// Walls the selected gap, and selects the new wall, ready for a gate.
wall_selected_gap :: proc() {
	gap, ok := g.gap_sel.?
	if !ok {return}
	if i := buy_wall(gap[0], gap[1]); i >= 0 {
		g.gap_sel = nil
		g.wall_sel = i
	}
}

// Buys a panel for the selected sector, or sells the one it has.
panel_selected :: proc(buy: bool) {
	c, ok := g.sector_sel.?
	if !ok {return}
	if buy {buy_panel(c)} else {sell_panel(c)}
}

// Selects one thing on the board, dropping whatever was selected before:
// a node or tower (i into g.towers), a wall (w into g.walls), a gap, or a
// sector.
select :: proc(i := -1, w := -1, gap: Maybe([2][2]int) = nil, sector: Maybe(Cell) = nil) {
	g.selected = i
	g.wall_sel = w
	g.gap_sel = gap
	g.sector_sel = sector
}

// Opening a menu drops whatever was in progress on the board.
open_menu :: proc(m: Menu) {
	cancel()
	g.menu = m
}

// The NODE button: picks up a node to place, or puts it back. Building is
// locked during waves, so it does nothing then.
press_node_button :: proc() {
	if g.placing {
		g.placing = false
		return
	}
	if g.wave_active || nodes_left() <= 0 {return}
	g.placing = true
	select()
}

toggle_speed :: proc() {
	g.speed = g.speed == 1 ? 2 : 1
}

cancel :: proc() {
	g.placing = false
	select()
	g.press = .None
}

handle_input :: proc() {
	if rl.IsKeyPressed(.R) {reset_game(); return}

	if g.state == .Playing {
		if rl.IsKeyPressed(.ESCAPE) || rl.IsMouseButtonPressed(.RIGHT) {
			if g.menu != .None {g.menu = .None} else {cancel()}
		}
		if rl.IsKeyPressed(.H) {
			if g.menu == .Help {g.menu = .None} else {open_menu(.Help)}
		}
		if !paused_by_menu() {
			if rl.IsKeyPressed(.SPACE) {start_wave()}
			if rl.IsKeyPressed(.F) {toggle_speed()}
			if rl.IsKeyPressed(.N) {press_node_button()}
			if rl.IsKeyPressed(.ONE) {build_selected(.Pulse)}
			if rl.IsKeyPressed(.TWO) {build_selected(.Frost)}
			if rl.IsKeyPressed(.THREE) {build_selected(.Cannon)}
			if rl.IsKeyPressed(.G) {buy_gate_selected()}
			if rl.IsKeyPressed(.W) {wall_selected_gap()}
			if rl.IsKeyPressed(.P) {panel_selected(buy = true)}
			if rl.IsKeyPressed(.U) {upgrade_selected()}
			if rl.IsKeyPressed(.S) {sell_selected()}
		}
	}

	if pointer.pressed {pointer_pressed(screen_to_game(pointer.press_pos))}
	// Checked after the press so a tap that starts and ends in one frame still lands.
	// Shift keeps placing nodes after one is put down.
	if pointer.released {pointer_released(screen_to_game(pointer.release_pos), rl.IsKeyDown(.LEFT_SHIFT))}
	if pointer.cancelled {pointer_cancelled()}

	// Dragging empty board moves it.
	if g.press == .Pan && pointer.down {
		p := pointer_pos()
		pan_board(p - g.pan_from)
		g.pan_from = p
	}
	if !paused_by_menu() {
		apply_gesture(gesture)
	}
}

apply_gesture :: proc(gs: Gesture) {
	pan_board(gs.pan / view.scale)
	if gs.zoom != 1 {zoom_board(gs.zoom, screen_to_game(gs.anchor))}
}

pointer_pressed :: proc(p: Vec2) {
	g.press = .None
	// Works on the game-over screen too, and never counts as a game tap.
	if feedback_shown() && rl.CheckCollisionPointRec(p, feedback_rect()) {
		platform_open_feedback()
		return
	}
	if g.state == .Game_Over {
		if g.time - g.over_at >= RESTART_DELAY {reset_game()}
		return
	}

	switch g.menu {
	case .None:
	case .Help, .Settings:
		// Tapping the X or anywhere outside closes it.
		if rl.CheckCollisionPointRec(p, close_rect(g.menu)) || !rl.CheckCollisionPointRec(p, menu_rect(g.menu)) {
			g.menu = .None
		}
		return
	}

	if press_button(p) {return}
	if popup_open() && rl.CheckCollisionPointRec(p, popup_rect()) {
		press_popup(p)
		return
	}
	if !on_board(p) {return}
	g.press = .Board

	// While placing, the node goes down where the pointer is let go, so a
	// finger can slide the preview into place first.
	if g.placing {return}

	b := game_to_board(p)
	v, vd := vertex_near(b)
	// A node the player placed: letting go on it selects it.
	if tower_at(v) >= 0 && vd <= tower_hit() {
		g.press = .Node
		g.press_vert = v
		return
	}
	if wi := wall_under(b); wi >= 0 {
		g.press = .Wall
		g.press_wall = wi
		return
	}
	// Gaps can only be walled between waves, and only show then.
	if gap, ok := gap_under(b); ok && !g.wave_active {
		g.press = .Gap
		g.press_gap = gap
		return
	}
	if c, ok := sector_under(b); ok {
		g.press = .Sector
		g.press_sector = c
		return
	}
	// Empty board: deselect, and drag to move the board.
	select()
	g.press = .Pan
	g.pan_from = p
}

// The buttons in the popup beside the selected node, tower, wall, gap or
// sector.
press_popup :: proc(p: Vec2) {
	if c, ok := g.sector_sel.?; ok {
		if rl.CheckCollisionPointRec(p, panel_rect()) {panel_selected(buy = !has_panel(c))}
		return
	}
	if g.gap_sel != nil {
		if rl.CheckCollisionPointRec(p, gap_wall_rect()) {wall_selected_gap()}
		return
	}
	if g.wall_sel >= 0 {
		if rl.CheckCollisionPointRec(p, gate_rect()) {
			if g.walls[g.wall_sel].gate {sell_gate(g.wall_sel)} else {buy_gate_selected()}
		}
		if rl.CheckCollisionPointRec(p, remove_wall_rect()) {remove_selected_wall()}
		return
	}
	if g.towers[g.selected].kind == .Node {
		for k in TOWER_KINDS {
			if rl.CheckCollisionPointRec(p, build_rect(k)) {build_selected(k)}
		}
		if rl.CheckCollisionPointRec(p, remove_rect()) {sell_selected()}
		return
	}
	if rl.CheckCollisionPointRec(p, upgrade_rect()) {upgrade_selected()}
	if rl.CheckCollisionPointRec(p, sell_rect()) {sell_selected()}
}

// The corner buttons. Returns whether p was on one.
press_button :: proc(p: Vec2) -> bool {
	switch {
	case rl.CheckCollisionPointRec(p, node_button_rect()):
		press_node_button()
		// So a node can be dragged straight off it.
		if g.placing {g.press = .Node_Button}
	case rl.CheckCollisionPointRec(p, settings_button_rect()): open_menu(.Settings)
	case rl.CheckCollisionPointRec(p, help_button_rect()):     open_menu(.Help)
	case rl.CheckCollisionPointRec(p, start_rect()):           start_wave()
	case rl.CheckCollisionPointRec(p, speed_rect()):           toggle_speed()
	case:                                                      return false
	}
	return true
}

pointer_released :: proc(p: Vec2, keep_placing := false) {
	press := g.press
	g.press = .None
	if press == .Node {
		if !on_board(p) {return}
		if v, _ := vertex_near(game_to_board(p)); v == g.press_vert {
			select(i = tower_at(v))
		}
		return
	}
	if press == .Wall {
		if on_board(p) && wall_under(game_to_board(p)) == g.press_wall {
			select(w = g.press_wall)
		}
		return
	}
	if press == .Gap {
		if !on_board(p) || g.wave_active {return}
		if gap, ok := gap_under(game_to_board(p)); ok && gap == g.press_gap {
			select(gap = gap)
		}
		return
	}
	if press == .Sector {
		if !on_board(p) {return}
		if c, ok := sector_under(game_to_board(p)); ok && c == g.press_sector {
			select(sector = c)
		}
		return
	}
	if !g.placing || press == .None {return}

	// Let go on the NODE button that was pressed (a tap): stay ready to
	// place, then tap the board.
	if press == .Node_Button && rl.CheckCollisionPointRec(p, node_button_rect()) {return}

	// A press on the NODE button or the board, then let go on the board:
	// place it there. That covers dragging a node off the button, and
	// tapping the button and then the board.
	if on_board(p) {
		// A spot that can't take a node leaves placing on, to try elsewhere.
		if place_node_near(game_to_board(p)) && (!keep_placing || nodes_left() <= 0) {
			g.placing = false
		}
		return
	}
	// Let go on another button: cancel.
	g.placing = false
}

// A second finger turned the press into a pinch. A node being placed stays
// picked, so it can still be put down after zooming in.
pointer_cancelled :: proc() {
	g.press = .None
}
