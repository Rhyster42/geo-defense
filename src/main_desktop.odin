#+build !js
package main

import "core:fmt"
import "core:math"
import "core:strings"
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
	gesture = {
		zoom   = math.pow(f32(1.2), rl.GetMouseWheelMove()),
		anchor = pos,
	}
}

platform_set_feedback_url :: proc(url: string) {}

platform_show_feedback_button :: proc(visible: bool) {}

platform_open_feedback :: proc() {
	url := fill_feedback_url(feedback_url, VERSION, fmt.tprintf("desktop %v", ODIN_OS), context.temp_allocator)
	rl.OpenURL(strings.clone_to_cstring(url, context.temp_allocator))
}
