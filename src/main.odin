package main

import rl "vendor:raylib"

// The game runs as init / one frame at a time / shutdown. Each platform's entry
// point drives these: main_desktop.odin loops over game_frame, and in a browser
// (main_web.odin) the page calls it once per animation frame.

game_init :: proc() {
	flags: rl.ConfigFlags = {.MSAA_4X_HINT, .VSYNC_HINT}
	// In a browser the page sizes the canvas instead (main_web.odin).
	when ODIN_OS != .JS {flags += {.WINDOW_RESIZABLE}}
	rl.SetConfigFlags(flags)
	rl.InitWindow(SCREEN_W, SCREEN_H, "Geo Defense")
	// The game is drawn scaled (view.odin); smooth the font so scaled text
	// doesn't come out with uneven pixels.
	rl.SetTextureFilter(rl.GetFontDefault().texture, .BILINEAR)
	// raylib quits on ESC by default, but ESC is the game's cancel key.
	rl.SetExitKey(.KEY_NULL)
	// The browser paces frames to the display itself; a target FPS there
	// would make raylib busy-wait inside each frame.
	when ODIN_OS != .JS {
		rl.SetTargetFPS(60)
	}

	reset_game()
	init_feedback()
}

game_frame :: proc() {
	update_view()
	poll_pointer()
	dt := min(rl.GetFrameTime(), 0.05)
	// The game waits while the phone is upright.
	paused := needs_rotate()
	platform_show_feedback_button(feedback_enabled() && !paused)
	if !paused {
		handle_input()
		update(dt * g.speed)
	}

	rl.BeginDrawing()
	rl.ClearBackground(COL_BG)
	if paused {
		draw_rotate_prompt()
	} else {
		rl.BeginMode2D(view_camera())
		// Keep particles and range circles out of the bars around the game.
		rl.BeginScissorMode(i32(view.offset.x), i32(view.offset.y), i32(SCREEN_W * view.scale), i32(SCREEN_H * view.scale))
		draw_world()
		draw_hud()
		draw_panel()
		if g.state == .Game_Over {draw_game_over()}
		rl.EndScissorMode()
		rl.EndMode2D()
	}
	rl.EndDrawing()

	free_all(context.temp_allocator)
}

game_shutdown :: proc() {
	rl.CloseWindow()
}
