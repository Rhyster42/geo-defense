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
	g.wall_sel = nil
	remove_walls_at(t.vert)
}

pick_shop :: proc(k: Tower_Kind) {
	if g.wave_active {return}
	g.placing = true
	g.place_kind = k
	g.selected = -1
	g.wall_sel = nil
	if g.menu == .Shop {g.menu = .None}
}

// Opening a menu drops whatever was in progress on the board.
open_menu :: proc(m: Menu) {
	cancel()
	g.menu = m
}

// The SHOP button: opens the tower list, or cancels a tower being placed.
// Building is locked during waves, so it does nothing then.
press_shop_button :: proc() {
	if g.wave_active {return}
	if g.placing {
		g.placing = false
		return
	}
	if g.menu == .Shop {
		g.menu = .None
	} else {
		open_menu(.Shop)
	}
}

place_tower :: proc(v: [2]int) -> bool {
	cost := tower_cost(g.place_kind)
	if !can_build(v) || g.money < cost {return false}
	g.money -= cost
	append(&g.towers, Tower{kind = g.place_kind, vert = v, level = 1, spent = cost})
	split_walls_at(v)
	burst(vertex_pos(v), tower_color(g.place_kind), 14, 200)
	return true
}

toggle_speed :: proc() {
	g.speed = g.speed == 1 ? 2 : 1
}

cancel :: proc() {
	g.placing = false
	g.selected = -1
	g.dragging = false
	g.wall_sel = nil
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
			if rl.IsKeyPressed(.ONE) {pick_shop(.Pulse)}
			if rl.IsKeyPressed(.TWO) {pick_shop(.Frost)}
			if rl.IsKeyPressed(.THREE) {pick_shop(.Cannon)}
			if rl.IsKeyPressed(.U) {upgrade_selected()}
			if rl.IsKeyPressed(.S) {sell_selected()}
		}
	}

	if pointer.pressed {pointer_pressed(screen_to_game(pointer.press_pos))}
	// Checked after the press so a tap that starts and ends in one frame still lands.
	// Shift keeps placing the same tower after one is built.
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
	case .Shop:
		for k in Tower_Kind {
			if rl.CheckCollisionPointRec(p, shop_item_rect(k)) {
				// The list closes so the board is clear to drag the tower onto.
				g.press = .Shop
				pick_shop(k)
				return
			}
		}
		if !rl.CheckCollisionPointRec(p, shop_menu_rect()) {g.menu = .None}
		// Pressing the SHOP button again closes the list too.
		return
	}

	if press_button(p) {return}
	if g.selected >= 0 && rl.CheckCollisionPointRec(p, popup_rect()) {
		if rl.CheckCollisionPointRec(p, upgrade_rect()) {upgrade_selected()}
		if rl.CheckCollisionPointRec(p, sell_rect()) {sell_selected()}
		return
	}
	if !on_board(p) {return}
	g.press = .Board

	// While placing, the tower goes down where the pointer is let go, so a
	// finger can slide the preview into place first.
	if g.placing {return}

	b := game_to_board(p)
	v, vd := vertex_near(b)
	// Pressing a post (a tower or a base corner) starts a drag: release on
	// the same tower selects it, release on another post in line builds a wall.
	if is_post(v) && vd <= tower_hit() {
		g.dragging = true
		g.drag_from = v
		g.wall_sel = nil
		return
	}
	// Walls are free, so removing one takes just two taps: one to pick it,
	// one to confirm.
	if !g.wave_active {
		if wi := wall_at_point(b); wi >= 0 {
			w := g.walls[wi]
			if is_wall_selected(w) {
				remove_wall(wi)
				g.wall_sel = nil
			} else {
				g.wall_sel = w
				g.selected = -1
			}
			return
		}
	}
	// Empty board: deselect, and drag to move the board.
	g.selected = -1
	g.wall_sel = nil
	g.press = .Pan
	g.pan_from = p
}

// The corner buttons. Returns whether p was on one.
press_button :: proc(p: Vec2) -> bool {
	switch {
	case rl.CheckCollisionPointRec(p, shop_button_rect()):     press_shop_button()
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
	if g.dragging {
		finish_drag(p)
		return
	}
	if !g.placing || press == .None {return}

	// Let go on the shop item that was pressed (a tap): stay ready to place,
	// then tap the board.
	if press == .Shop && rl.CheckCollisionPointRec(p, shop_item_rect(g.place_kind)) {return}

	// A press on a shop item or the board, then let go on the board: build
	// there. That covers dragging a tower out of the shop, and tapping the
	// shop and then the board.
	if on_board(p) {
		v, _ := vertex_near(game_to_board(p))
		// A spot that can't be built on leaves placing on, to try elsewhere.
		if place_tower(v) && !keep_placing {g.placing = false}
		return
	}
	// Let go on a button: cancel.
	g.placing = false
}

// A second finger turned the press into a pinch. A tower being placed stays
// picked, so it can still be put down after zooming in.
pointer_cancelled :: proc() {
	g.press = .None
	g.dragging = false
}

finish_drag :: proc(p: Vec2) {
	g.dragging = false
	if !on_board(p) {return}
	v, _ := vertex_near(game_to_board(p))
	if v == g.drag_from {
		g.selected = tower_at(v)
	} else {
		make_walls(g.drag_from, v)
	}
}
