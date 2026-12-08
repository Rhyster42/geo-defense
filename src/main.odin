package main

import rl "vendor:raylib"

// The game runs as init / one frame at a time / shutdown, so a platform that
// drives its own loop (a browser calls once per animation frame) can call
// game_frame itself instead of running the loop below.
main :: proc() {
	game_init()
	defer game_shutdown()
	for !rl.WindowShouldClose() {
		game_frame()
	}
}

game_init :: proc() {
	rl.SetConfigFlags({.MSAA_4X_HINT, .VSYNC_HINT})
	rl.InitWindow(SCREEN_W, SCREEN_H, "Geo Defense")
	// raylib quits on ESC by default, but ESC is the game's cancel key.
	rl.SetExitKey(.KEY_NULL)
	rl.SetTargetFPS(60)

	reset_game()
}

game_frame :: proc() {
	dt := min(rl.GetFrameTime(), 0.05)
	handle_input()
	update(dt * g.speed)

	rl.BeginDrawing()
	rl.ClearBackground(COL_BG)
	draw_world()
	draw_hud()
	draw_panel()
	if g.state == .Game_Over {draw_game_over()}
	rl.EndDrawing()

	free_all(context.temp_allocator)
}

game_shutdown :: proc() {
	rl.CloseWindow()
}
