package main

import "core:math"
import rl "vendor:raylib"

// The game is laid out for a fixed SCREEN_W x SCREEN_H area. On any other
// window or screen size it's drawn scaled to fit and centred, with bars over
// the leftover space; the pointer is mapped back the same way.
//
// The board is drawn tilted away from the viewer, as if seen from a little
// in front of it: squashed top to bottom, with heights drawn as a lift up
// the screen (see tilt). Inside the game area it can also be zoomed in and
// moved around (see Board_View), so towers are easier to place on small
// phones. The buttons and menus stay where they are. So there are four kinds
// of position:
//
//	screen  pixels on the actual screen (the pointer)
//	game    SCREEN_W x SCREEN_H units; where the buttons are (layout.odin)
//	scene   game units before zooming; the tilted picture of the board
//	board   the board seen straight down; where towers and walls are (map.odin)
//
// Unzoomed, scene and game positions are the same. All the game logic works
// in board positions; only drawing and the pointer go through the tilt.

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

// For drawing the buttons and menus.
view_camera :: proc() -> rl.Camera2D {
	return {offset = view.offset, zoom = view.scale}
}

screen_to_game :: proc(p: Vec2) -> Vec2 {
	return (p - view.offset) / view.scale
}

// The pointer in game units (over the buttons).
pointer_pos :: proc() -> Vec2 {
	return screen_to_game(pointer.pos)
}

// The pointer in board units (over towers and walls).
board_pointer_pos :: proc() -> Vec2 {
	return game_to_board(pointer_pos())
}

// How much the tilt squashes the board top to bottom. Less would look more
// tilted but bring rows of tower spots closer together on screen; at 0.8
// neighbouring spots are still about 60px apart.
TILT :: 0.8
// Where the middle of the board's floor is drawn. A little below the middle
// of the game area, since tall things (the base, the outer wall) rise above
// the floor.
SCENE_CY :: BOARD_CY + 20

// Board position p, raised h board units off the floor, to where it's drawn.
tilt :: proc(p: Vec2, h: f32 = 0) -> Vec2 {
	return {p.x, SCENE_CY + (p.y - BOARD_CY) * TILT - h}
}

// The point on the board's floor drawn at scene position s.
untilt :: proc(s: Vec2) -> Vec2 {
	return {s.x, BOARD_CY + (s.y - SCENE_CY) / TILT}
}

// How far the board is zoomed in. Pinching, or the mouse wheel, zooms around
// the fingers or the mouse; two fingers, or dragging empty board, move it.
Board_View :: struct {
	zoom:   f32, // 1 shows the whole board
	center: Vec2, // scene position in the middle of the game area
}

GAME_MID :: Vec2{SCREEN_W / 2, SCREEN_H / 2}
// Up close enough that neighbouring tower spots are a fingertip apart even
// on the smallest phones.
MAX_ZOOM :: 3

board_view := Board_View {
	zoom   = 1,
	center = GAME_MID,
}

game_to_scene :: proc(p: Vec2) -> Vec2 {
	return (p - GAME_MID) / board_view.zoom + board_view.center
}

scene_to_game :: proc(p: Vec2) -> Vec2 {
	return (p - board_view.center) * board_view.zoom + GAME_MID
}

// The point on the board's floor under game position p.
game_to_board :: proc(p: Vec2) -> Vec2 {
	return untilt(game_to_scene(p))
}

// Where a point on the board's floor is in the game area.
board_to_game :: proc(p: Vec2) -> Vec2 {
	return scene_to_game(tilt(p))
}

// For drawing the board, once tilted into scene positions.
board_camera :: proc() -> rl.Camera2D {
	return {offset = view.offset + GAME_MID * view.scale, target = board_view.center, zoom = view.scale * board_view.zoom}
}

// Zooms by `factor`, keeping the board under `anchor` (game units) in place.
zoom_board :: proc(factor: f32, anchor: Vec2) {
	at := game_to_scene(anchor)
	board_view.zoom = clamp(board_view.zoom * factor, 1, MAX_ZOOM)
	board_view.center = at - (anchor - GAME_MID) / board_view.zoom
	clamp_board_view()
}

// Moves the board by `delta` game units, following a finger or the mouse.
pan_board :: proc(delta: Vec2) {
	board_view.center -= delta / board_view.zoom
	clamp_board_view()
}

// Keeps the game area covered by the scene's area, so it can't be dragged
// off screen. Fully zoomed out, that leaves it centred.
clamp_board_view :: proc() {
	half := GAME_MID / board_view.zoom
	board_view.center.x = clamp(board_view.center.x, half.x, SCREEN_W - half.x)
	board_view.center.y = clamp(board_view.center.y, half.y, SCREEN_H - half.y)
}

reset_board_view :: proc() {
	board_view = {
		zoom   = 1,
		center = GAME_MID,
	}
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
