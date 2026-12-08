package main

import "core:math"
import rl "vendor:raylib"

// The game is laid out for a fixed SCREEN_W x SCREEN_H area. On any other
// window or screen size it's drawn scaled to fit and centred, with bars over
// the leftover space; the pointer is mapped back the same way.

View :: struct {
	scale:  f32, // screen pixels per game unit
	offset: Vec2, // screen position of the game area's top-left corner
	// Screen pixels per CSS pixel in a browser (1 on desktop). Turns `scale`
	// into how big things actually look.
	dpr:    f32,
	// The last input came from a finger, so there's no hover and the pointer
	// is only meaningful while touching.
	touch:  bool,
}

view := View {
	scale = 1,
	dpr   = 1,
}

// Below this many CSS pixels per game unit the panel text is too small to read,
// so the UI switches to larger text (phones, tablets in portrait).
COMPACT_SCALE :: 0.75
// Phones held upright would show the board too small to play.
MIN_PLAY_SCALE :: 0.5

// Largest centred SCREEN_W x SCREEN_H area that fits a sw x sh screen.
fit_view :: proc(sw, sh: f32) -> (scale: f32, offset: Vec2) {
	scale = min(sw / SCREEN_W, sh / SCREEN_H)
	// Whole pixels, so lines drawn at 1:1 stay sharp.
	offset = {math.floor((sw - SCREEN_W * scale) / 2), math.floor((sh - SCREEN_H * scale) / 2)}
	return
}

update_view :: proc() {
	view.scale, view.offset = fit_view(f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight()))
}

view_camera :: proc() -> rl.Camera2D {
	return {offset = view.offset, zoom = view.scale}
}

screen_to_game :: proc(p: Vec2) -> Vec2 {
	return (p - view.offset) / view.scale
}

pointer_pos :: proc() -> Vec2 {
	return screen_to_game(pointer.pos)
}

// Larger text for small screens.
compact :: proc() -> bool {
	return view.scale / view.dpr < COMPACT_SCALE
}

// Fingers are less precise than a mouse, so touches reach further.
tower_hit :: proc() -> f32 {
	return view.touch ? TOWER_HIT_TOUCH : TOWER_HIT
}

wall_hit :: proc() -> f32 {
	return view.touch ? WALL_HIT_TOUCH : WALL_HIT
}

// A phone held upright: ask for landscape instead of drawing a tiny board.
needs_rotate :: proc() -> bool {
	sw, sh := rl.GetScreenWidth(), rl.GetScreenHeight()
	return view.touch && sh > sw && view.scale / view.dpr < MIN_PLAY_SCALE
}

draw_rotate_prompt :: proc() {
	sw, sh := rl.GetScreenWidth(), rl.GetScreenHeight()
	size := i32(28 * view.dpr)
	cx, cy := sw / 2, sh / 2
	// A phone lying sideways.
	w, h := 70 * view.dpr, 40 * view.dpr
	phone := rl.Rectangle{f32(cx) - w / 2, f32(cy) - h - 24 * view.dpr, w, h}
	rl.DrawRectangleRoundedLinesEx(phone, 0.3, 8, 3 * view.dpr, COL_PATH_EDGE)
	text_center("Rotate your device", cx, cy, size, COL_TEXT)
	text_center("Geo Defense plays in landscape", cx, cy + size * 3 / 2, size * 2 / 3, COL_DIM)
}
