#+build !js
package main

import rl "vendor:raylib"

main :: proc() {
	game_init()
	defer game_shutdown()
	for !rl.WindowShouldClose() {
		game_frame()
	}
}

poll_pointer :: proc() {
	pos := rl.GetMousePosition()
	pointer = {
		pos         = pos,
		down        = rl.IsMouseButtonDown(.LEFT),
		pressed     = rl.IsMouseButtonPressed(.LEFT),
		released    = rl.IsMouseButtonReleased(.LEFT),
		press_pos   = pos,
		release_pos = pos,
	}
}
