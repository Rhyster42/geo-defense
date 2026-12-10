package main

import rl "vendor:raylib"

// Where everything outside the board goes. The board fills the screen, so the
// buttons sit in the four corners its hexagon leaves free:
//
//	top left      SHOP (opens the tower list)
//	top right     money, lives, wave, settings
//	bottom left   help
//	bottom right  speed, START WAVE
//
// Help and settings open in the middle of the screen and pause the game. A
// tapped tower gets a popup beside it with UPGRADE and SELL.

Menu :: enum {
	None,
	Shop,
	Settings,
	Help,
}

// Menus that stop the game while they're open.
paused_by_menu :: proc() -> bool {
	return g.menu == .Settings || g.menu == .Help
}

shop_button_rect :: proc() -> rl.Rectangle {
	return {14, 12, 196, 56}
}

// The tower list, dropping down under the SHOP button.
shop_menu_rect :: proc() -> rl.Rectangle {
	return {14, 76, 264, f32(len(Tower_Kind)) * 84 + 16}
}

shop_item_rect :: proc(k: Tower_Kind) -> rl.Rectangle {
	m := shop_menu_rect()
	return {m.x + 10, m.y + 10 + f32(int(k)) * 84, m.width - 20, 74}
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
	case .Shop:     return shop_menu_rect()
	}
	return {}
}

// The X in a menu's top-right corner.
close_rect :: proc(m: Menu) -> rl.Rectangle {
	r := menu_rect(m)
	return {r.x + r.width - 54, r.y + 10, 44, 44}
}

// The popup beside the selected tower, on whichever side has room, kept on
// screen and clear of the tower itself. It isn't zoomed, but follows the
// tower when the board is.
popup_rect :: proc() -> rl.Rectangle {
	if g.selected < 0 {return {}}
	w, h := f32(fs(230, 270)), f32(fs(184, 214))
	pos := board_to_game(vertex_pos(g.towers[g.selected].vert))
	gap := 36 * board_view.zoom
	x := pos.x + gap
	if x + w > SCREEN_W - 8 {x = pos.x - gap - w}
	// Only when the tower has been moved off screen.
	x = clamp(x, 8, SCREEN_W - 8 - w)
	y := clamp(pos.y - h / 2, 8, SCREEN_H - 8 - h)
	return {x, y, w, h}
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
	return {shop_button_rect(), settings_button_rect(), help_button_rect(), start_rect(), speed_rect()}
}

// The readouts, top right: money left of the settings button, then lives and
// the wave under it. The corner narrows going down, so each row is narrower.
money_rect :: proc() -> rl.Rectangle {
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
	return g.selected >= 0 && rl.CheckCollisionPointRec(p, popup_rect())
}

on_board :: proc(p: Vec2) -> bool {
	return p.x >= 0 && p.x < SCREEN_W && p.y >= 0 && p.y < SCREEN_H && !over_ui(p)
}
