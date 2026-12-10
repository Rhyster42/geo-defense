// Emscripten JS library (passed with --js-library in build_web.sh).
//
// Odin's runtime imports a few functions from a wasm import module named
// "odin_env". Defining them here keeps Emscripten's undefined-symbol check
// happy and puts them in its "env" imports; web/index.html then passes that
// same set to the wasm under the "odin_env" name as well.
addToLibrary({
	$odinLineBuffers: {},

	// fmt output and panic messages. Odin writes a line in several pieces,
	// so buffer per file descriptor and print whole lines. fd 2 is stderr.
	write__deps: ["$UTF8ToString", "$odinLineBuffers"],
	write: (fd, ptr, len) => {
		const lines = ((odinLineBuffers[fd] ?? "") + UTF8ToString(ptr, len)).split("\n");
		odinLineBuffers[fd] = lines.pop();
		for (const line of lines) (fd === 2 ? err : out)(line);
	},

	// Seeds core:math/rand.
	rand_bytes: (ptr, len) => {
		crypto.getRandomValues(HEAPU8.subarray(ptr, ptr + len));
	},

	// core:math on js targets calls the browser's trig functions. (Wrapped:
	// Emscripten copies library functions by source text, and a built-in's
	// source is just "[native code]".)
	sin: (x) => Math.sin(x),
	cos: (x) => Math.cos(x),

	// Not for the runtime: the game itself (poll_pointer in src/main_web.odin)
	// reads the pointer that web/index.html tracks in Module.pointer.
	// Where the pointer is now (0), last went down (1) or last came up (2).
	web_pointer_x: (at) => Module.pointer.at[at].x,
	web_pointer_y: (at) => Module.pointer.at[at].y,
	web_pointer_down: () => (Module.pointer.down ? 1 : 0),
	// Presses (1), releases (2) and presses turned into a pinch (4) since the last call.
	web_pointer_take_events: () => {
		const p = Module.pointer;
		const events = (p.pressed ? 1 : 0) | (p.released ? 2 : 0) | (p.cancelled ? 4 : 0);
		p.pressed = p.released = p.cancelled = false;
		return events;
	},
	web_touch_input: () => (Module.pointer.touch ? 1 : 0),
	// Pinching and the mouse wheel since the last clear: the zoom factor (0),
	// where to zoom around (1, 2) and how far the fingers moved together (3, 4).
	web_gesture: (field) => {
		const g = Module.gesture;
		return [g.zoom, g.x, g.y, g.panX, g.panY][field];
	},
	web_gesture_clear: () => {
		Object.assign(Module.gesture, { zoom: 1, panX: 0, panY: 0 });
	},

	// The feedback form link and where its button is (CSS pixels); the page
	// opens the form when the button is tapped (web/index.html).
	web_set_feedback_url__deps: ["$UTF8ToString"],
	web_set_feedback_url: (ptr) => {
		Module.feedback.url = UTF8ToString(ptr);
	},
	web_set_feedback_rect: (x, y, w, h) => {
		Object.assign(Module.feedback.rect, { x, y, w, h });
	},
});
