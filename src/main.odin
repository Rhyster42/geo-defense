package main

import rl "vendor:raylib"

main :: proc() {
	rl.SetConfigFlags({.MSAA_4X_HINT, .VSYNC_HINT})
	rl.InitWindow(SCREEN_W, SCREEN_H, "Geo Defense")
	defer rl.CloseWindow()
	rl.SetTargetFPS(60)

	build_path()
	reset_game()

	for !rl.WindowShouldClose() {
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
}
