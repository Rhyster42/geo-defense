package main

import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

// The FEEDBACK button opens the feedback form (FEEDBACK_URL in config.odin)
// with this build's version and the player's device already filled in. It's
// in the settings menu, so it can't be bumped mid-game, and on the game-over
// screen.
//
// Browsers only let a page open a new tab while it's handling the tap itself,
// and the game handles taps a frame later, so on the web the page opens the
// form (web/index.html) and the game only tells it where the button is.

// FEEDBACK_URL with the version filled in. The device is filled in when the
// form is opened, since in a browser only the page knows it.
feedback_url: string

feedback_enabled :: proc() -> bool {
	return FEEDBACK_URL != ""
}

// Whether the button is on screen right now.
feedback_shown :: proc() -> bool {
	return feedback_enabled() && (g.state == .Game_Over || g.menu == .Settings)
}

feedback_rect :: proc() -> rl.Rectangle {
	if g.state == .Game_Over {return {SCREEN_W / 2 - 130, 470, 260, 56}}
	m := menu_rect(.Settings)
	return {m.x + m.width / 2 - 130, m.y + 110, 260, 56}
}

// Fills the GAME_VERSION and GAME_DEVICE markers in a pre-filled form link.
// Values go into a URL, so they're percent-encoded.
fill_feedback_url :: proc(template, version, device: string, allocator := context.allocator) -> string {
	v := url_encode(version, context.temp_allocator)
	d := url_encode(device, context.temp_allocator)
	with_version, _ := strings.replace_all(template, "GAME_VERSION", v, context.temp_allocator)
	filled, _ := strings.replace_all(with_version, "GAME_DEVICE", d, allocator)
	return filled
}

@(private = "file")
url_encode :: proc(s: string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for c in transmute([]byte)s {
		switch c {
		case 'A' ..= 'Z', 'a' ..= 'z', '0' ..= '9', '-', '_', '.', '~':
			strings.write_byte(&b, c)
		case:
			hex := "0123456789ABCDEF"
			strings.write_byte(&b, '%')
			strings.write_byte(&b, hex[c >> 4])
			strings.write_byte(&b, hex[c & 15])
		}
	}
	return strings.to_string(b)
}

init_feedback :: proc() {
	if !feedback_enabled() {return}
	// Filling the device with its own marker leaves it for later.
	feedback_url = fill_feedback_url(FEEDBACK_URL, VERSION, "GAME_DEVICE")
	platform_set_feedback_url(feedback_url)
}

draw_feedback_button :: proc() {
	if !feedback_shown() {return}
	r := feedback_rect()
	draw_button(r, COL_PATH_EDGE, true, hot(r))
	button_label(r, "SEND FEEDBACK", fs(20, 24), COL_TEXT)
}

// Which build this is, so feedback can say which version it's about.
draw_version :: proc(cx, y: i32) {
	size := fs(16, 20)
	label := fmt.ctprintf("Version %s", VERSION)
	text_center(label, cx, y, size, COL_DIM)
}
