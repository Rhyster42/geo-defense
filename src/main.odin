package main

import rl "vendor:raylib"

// The game runs as init / one frame at a time / shutdown. Each platform's entry
// point drives these: main_desktop.odin loops over game_frame, and in a browser
// (main_web.odin) the page calls it once per animation frame.

game_init :: proc() {
	rl.SetConfigFlags({.MSAA_4X_HINT, .VSYNC_HINT})
	rl.InitWindow(SCREEN_W, SCREEN_H, "Geo Defense")
	// raylib quits on ESC by default, but ESC is the game's cancel key.
	rl.SetExitKey(.KEY_NULL)
	// The browser paces frames to the display itself; a target FPS there
	// would make raylib busy-wait inside each frame.
	when ODIN_OS != .JS {
		rl.SetTargetFPS(60)
	}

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
