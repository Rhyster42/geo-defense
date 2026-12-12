package main

import rl "vendor:raylib"

// Where everything outside the board goes. The board fills the screen, so the
// buttons sit in the four corners its hexagon leaves free:
//
//	top left      NODE (picks up a node to place)
//	top right     energy, lives, wave, settings
//	bottom left   help
//	bottom right  speed, START WAVE
//
// Help and settings open in the middle of the screen and pause the game. A
// tapped node gets a popup beside it with the towers it can become and
// REMOVE; a tapped tower gets one with UPGRADE and SELL; a tapped wall gets
// one with GATE (or SELL GATE) and REMOVE; a tapped gap between two nodes
// gets one with WALL; a tapped sector gets one with SOLAR PANEL, or SELL
// PANEL.

Menu :: enum {
	None,
	Settings,
	Help,
}

// Menus that stop the game while they're open.
paused_by_menu :: proc() -> bool {
	return g.menu == .Settings || g.menu == .Help
}

node_button_rect :: proc() -> rl.Rectangle {
	return {14, 12, 196, 56}
}

settings_button_rect :: proc() -> rl.Rectangle {
	return {SCREEN_W - 66, 12, 52, 52}
}

help_button_rect :: proc() -> rl.Rectangle {
	return {14, SCREEN_H - 66, 52, 52}
}

start_rect :: proc() -> rl.Rectangle {
	return {SCREEN_W - 234, SCREEN_H - 68, 220, 56}
}

speed_rect :: proc() -> rl.Rectangle {
	return {SCREEN_W - 134, SCREEN_H - 132, 120, 52}
}

menu_rect :: proc(m: Menu) -> rl.Rectangle {
	#partial switch m {
	case .Settings: return {SCREEN_W / 2 - 230, 200, 460, 330}
	case .Help:     return {SCREEN_W / 2 - 370, 70, 740, 640}
	}
	return {}
}

// The X in a menu's top-right corner.
close_rect :: proc(m: Menu) -> rl.Rectangle {
	r := menu_rect(m)
	return {r.x + r.width - 54, r.y + 10, 44, 44}
}

popup_open :: proc() -> bool {
	return g.selected >= 0 || g.wall_sel >= 0 || g.gap_sel != nil || g.sector_sel != nil
}

// The popup beside the selected node, tower or wall, on whichever side has
// room, kept on screen and clear of what it's for. It isn't zoomed, but
// follows along when the board is.
popup_rect :: proc() -> rl.Rectangle {
	if !popup_open() {return {}}
	w, h := f32(fs(230, 270)), f32(fs(184, 214))
	pos: Vec2 // of the node
	// The corners of the wall, gap or sector selected.
	corners: [3][2]int
	n := 0
	if c, ok := g.sector_sel.?; ok {
		// The title, then SOLAR PANEL or SELL PANEL.
		h = popup_title_h() + popup_button_h() + 12
		corners = cell_verts(c)
		n = 3
	} else if gap, has_gap := g.gap_sel.?; has_gap {
		// The title, then WALL.
		h = popup_title_h() + popup_button_h() + 12
		corners = {gap[0], gap[1], {}}
		n = 2
	} else if g.wall_sel >= 0 {
		// The title, then GATE or SELL GATE, and REMOVE.
		h = popup_title_h() + 2 * popup_button_h() + POPUP_GAP + 12
		corners = {g.walls[g.wall_sel].a, g.walls[g.wall_sel].b, {}}
		n = 2
	}
	if n > 0 {
		// Above it, clear of the nodes standing at its corners, or below it
		// near the top: beside it would cover a node.
		top, bottom, mid_x := f32(1e9), f32(-1e9), f32(0)
		for v in corners[:n] {
			p := board_to_game(vertex_pos(v))
			top = min(top, p.y)
			bottom = max(bottom, p.y)
			mid_x += p.x / f32(n)
		}
		clear := 28 * board_view.zoom
		y := top - clear - h
		if y < 8 {y = bottom + clear}
		x := clamp(mid_x - w / 2, 8, SCREEN_W - 8 - w)
		return {x, clamp(y, 8, SCREEN_H - 8 - h), w, h}
	} else {
		if g.towers[g.selected].kind == .Node {
			// A button per tower and one to remove it, under the title.
			h = popup_title_h() + 4 * popup_button_h() + 3 * POPUP_GAP + 12
		}
		pos = board_to_game(vertex_pos(g.towers[g.selected].vert))
	}
	gap := 36 * board_view.zoom
	x := pos.x + gap
	if x + w > SCREEN_W - 8 {x = pos.x - gap - w}
	// Only when the tower has been moved off screen.
	x = clamp(x, 8, SCREEN_W - 8 - w)
	y := clamp(pos.y - h / 2, 8, SCREEN_H - 8 - h)
	return {x, y, w, h}
}

POPUP_GAP :: 8

popup_button_h :: proc() -> f32 {
	return f32(fs(40, 46))
}

// From the popup's top to its first button.
popup_title_h :: proc() -> f32 {
	return f32(fs(48, 52))
}

// A node's popup: a button per tower it can become, then REMOVE.
node_popup_button :: proc(row: int) -> rl.Rectangle {
	r := popup_rect()
	bh := popup_button_h()
	return {r.x + 12, r.y + popup_title_h() + f32(row) * (bh + POPUP_GAP), r.width - 24, bh}
}

build_rect :: proc(k: Tower_Kind) -> rl.Rectangle {
	return node_popup_button(int(k) - int(Tower_Kind.Pulse))
}

remove_rect :: proc() -> rl.Rectangle {
	return node_popup_button(len(TOWER_KINDS))
}

// A wall's popup: GATE, or SELL GATE on a gate, then REMOVE.
gate_rect :: proc() -> rl.Rectangle {
	return node_popup_button(0)
}

remove_wall_rect :: proc() -> rl.Rectangle {
	return node_popup_button(1)
}

// A sector's popup has the one button: SOLAR PANEL, or SELL PANEL.
panel_rect :: proc() -> rl.Rectangle {
	return node_popup_button(0)
}

// A gap's popup has the one button: WALL.
gap_wall_rect :: proc() -> rl.Rectangle {
	return node_popup_button(0)
}

upgrade_rect :: proc() -> rl.Rectangle {
	r := popup_rect()
	bh := f32(fs(40, 46))
	return {r.x + 12, r.y + r.height - 2 * bh - 20, r.width - 24, bh}
}

sell_rect :: proc() -> rl.Rectangle {
	r := popup_rect()
	bh := f32(fs(40, 46))
	return {r.x + 12, r.y + r.height - bh - 12, r.width - 24, bh}
}

// Buttons that are always on screen.
corner_rects :: proc() -> [5]rl.Rectangle {
	return {node_button_rect(), settings_button_rect(), help_button_rect(), start_rect(), speed_rect()}
}

// The readouts, top right: energy left of the settings button, then lives and
// the wave under it. The corner narrows going down, so each row is narrower.
energy_rect :: proc() -> rl.Rectangle {
	return {SCREEN_W - 240, 12, 166, 52}
}

lives_rect :: proc() -> rl.Rectangle {
	return {SCREEN_W - 170, 70, 156, 38}
}

wave_rect :: proc() -> rl.Rectangle {
	return {SCREEN_W - 170, 110, 156, 38}
}

// Is p (game units) on a button or popup rather than the board?
over_ui :: proc(p: Vec2) -> bool {
	for r in corner_rects() {
		if rl.CheckCollisionPointRec(p, r) {return true}
	}
	return popup_open() && rl.CheckCollisionPointRec(p, popup_rect())
}

on_board :: proc(p: Vec2) -> bool {
	return p.x >= 0 && p.x < SCREEN_W && p.y >= 0 && p.y < SCREEN_H && !over_ui(p)
}
