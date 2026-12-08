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
