package main

import "core:math"
import rl "vendor:raylib"

path_cells: [COLS][ROWS]bool

WAYPOINTS := [?][2]int{{-1, 1}, {13, 1}, {13, 4}, {2, 4}, {2, 8}, {16, 8}}

cell_center :: proc(c: [2]int) -> Vec2 {
	return {f32(c.x * TILE + TILE / 2), f32(HUD_H + c.y * TILE + TILE / 2)}
}

in_grid :: proc(c: [2]int) -> bool {
	return c.x >= 0 && c.x < COLS && c.y >= 0 && c.y < ROWS
}

mouse_cell :: proc() -> ([2]int, bool) {
	m := rl.GetMousePosition()
	if m.x < 0 || m.x >= GRID_W || m.y < HUD_H {return {}, false}
	c := [2]int{int(m.x) / TILE, (int(m.y) - HUD_H) / TILE}
	return c, in_grid(c)
}

build_path :: proc() {
	path_cells = {}
	for i in 0 ..< len(WAYPOINTS) - 1 {
		a, b := WAYPOINTS[i], WAYPOINTS[i + 1]
		step := [2]int{math.sign(b.x - a.x), math.sign(b.y - a.y)}
		c := a
		for {
			if in_grid(c) {path_cells[c.x][c.y] = true}
			if c == b {break}
			c += step
		}
	}
}
