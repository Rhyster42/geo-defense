package main

import "core:strings"
import rl "vendor:raylib"

// The FEEDBACK button opens the feedback form (FEEDBACK_URL in config.odin)
// with this build's version and the player's device already filled in.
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

feedback_rect :: proc() -> rl.Rectangle {
	return {FIELD_W + 16, SCREEN_H - 134, 224, 44}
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
	if !feedback_enabled() {return}
	r := feedback_rect()
	draw_button(r, COL_PATH_EDGE, true, hot(r))
	button_label(r, "FEEDBACK", fs(18, 22), COL_TEXT)
}

draw_version :: proc() {
	size := fs(14, 16)
	label := strings.clone_to_cstring(VERSION, context.temp_allocator)
	text_center(label, FIELD_W + PANEL_W / 2, SCREEN_H - size - 2, size, COL_DIM)
}
