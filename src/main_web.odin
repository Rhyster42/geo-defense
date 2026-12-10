#+build js
package main

// Browser entry point. build_web.sh compiles this package to a wasm object and
// Emscripten links it with raylib's web build; web/index.html hosts the page.

import "base:runtime"
import "core:c"
import "core:mem"
import "core:strings"
import rl "vendor:raylib"

// Provided by Emscripten (libc and its html5 API) and web/odin_env.js at link time.
@(default_calling_convention = "c")
foreign {
	posix_memalign :: proc(out: ^rawptr, alignment, size: c.size_t) -> c.int ---
	free :: proc(ptr: rawptr) ---
	emscripten_get_element_css_size :: proc(target: cstring, width, height: ^f64) -> c.int ---
	emscripten_get_device_pixel_ratio :: proc() -> f64 ---
	web_pointer_x :: proc(at: Web_Pointer_At) -> f64 ---
	web_pointer_y :: proc(at: Web_Pointer_At) -> f64 ---
	web_pointer_down :: proc() -> b32 ---
	web_pointer_take_events :: proc() -> c.int ---
	web_touch_input :: proc() -> b32 ---
	web_gesture :: proc(field: Web_Gesture_Field) -> f64 ---
	web_gesture_clear :: proc() ---
	web_set_feedback_url :: proc(url: cstring) ---
	web_set_feedback_rect :: proc(x, y, w, h: f64) ---
}

// Which position web_pointer_x/y report (see web/odin_env.js).
Web_Pointer_At :: enum c.int {
	Now,
	Press,
	Release,
}

// What web_gesture reports (see web/odin_env.js): the zoom factor, where to
// zoom around (CSS pixels) and how far the fingers moved together.
Web_Gesture_Field :: enum c.int {
	Zoom,
	X,
	Y,
	Pan_X,
	Pan_Y,
}

// Phones report up to 3-4 device pixels per CSS pixel. Past 2 the extra
// detail is hard to see and costs a lot of fill rate.
MAX_DPR :: 2

@(private = "file")
web_context: runtime.Context

// Called once from web/main.c before the frame loop starts.
@(export)
web_init :: proc "c" () {
	context = runtime.default_context()
	// Odin's own wasm allocator grows memory behind Emscripten's back, so both
	// would hand out the same pages. Allocate through Emscripten's malloc instead.
	context.allocator = mem.Allocator{procedure = web_allocator_proc}
	runtime.init_global_temporary_allocator(1 * mem.Megabyte)
	// There's no Odin entry point here, so run package initializers by hand.
	runtime._startup_runtime()
	web_context = context

	game_init()
}

// Called by the browser once per animation frame (see web/main.c).
@(export)
web_frame :: proc "c" () {
	context = web_context
	fit_canvas()
	view.touch = bool(web_touch_input())
	game_frame()
}

// The page tracks the pointer itself (web/index.html) rather than going
// through raylib. Emscripten's GLFW keeps using the canvas's first size to
// scale mouse positions after fit_canvas resizes it, and only checking the
// button once a frame would miss a click shorter than a frame.
poll_pointer :: proc() {
	events := web_pointer_take_events()
	pointer = {
		pos         = web_pointer_pos(.Now),
		down        = bool(web_pointer_down()),
		pressed     = events & 1 != 0,
		released    = events & 2 != 0,
		press_pos   = web_pointer_pos(.Press),
		release_pos = web_pointer_pos(.Release),
		cancelled   = events & 4 != 0,
	}
	gesture = {
		zoom   = f32(web_gesture(.Zoom)),
		anchor = {f32(web_gesture(.X)), f32(web_gesture(.Y))} * view.dpr,
		pan    = {f32(web_gesture(.Pan_X)), f32(web_gesture(.Pan_Y))} * view.dpr,
	}
	web_gesture_clear()
}

@(private = "file")
web_pointer_pos :: proc(at: Web_Pointer_At) -> Vec2 {
	// The page reports CSS pixels; the screen is in device pixels.
	return {f32(web_pointer_x(at)), f32(web_pointer_y(at))} * view.dpr
}

// web/index.html stretches the canvas over the page with CSS. Give it as many
// pixels as it covers on screen, so the game is drawn sharp at any size
// instead of the browser stretching a fixed-size image. Checked every frame
// because the page resizes when a phone rotates or the browser bars hide.
@(private = "file")
fit_canvas :: proc() {
	css_w, css_h: f64
	if emscripten_get_element_css_size("#canvas", &css_w, &css_h) != 0 {return}
	dpr := min(emscripten_get_device_pixel_ratio(), MAX_DPR)
	w, h := i32(css_w * dpr), i32(css_h * dpr)
	if w > 0 && h > 0 && (w != rl.GetScreenWidth() || h != rl.GetScreenHeight()) {
		rl.SetWindowSize(w, h)
	}
	view.dpr = f32(dpr)
}

// Odin allocator on top of Emscripten's malloc. C has no aligned realloc, so
// resizes allocate a new block and copy.
@(private = "file")
web_allocator_proc :: proc(
	allocator_data: rawptr,
	mode: mem.Allocator_Mode,
	size, alignment: int,
	old_memory: rawptr,
	old_size: int,
	loc := #caller_location,
) -> (
	[]byte,
	mem.Allocator_Error,
) {
	switch mode {
	case .Alloc, .Alloc_Non_Zeroed:
		ptr: rawptr
		align := max(alignment, size_of(rawptr))
		if posix_memalign(&ptr, c.size_t(align), c.size_t(max(size, 1))) != 0 {
			return nil, .Out_Of_Memory
		}
		if mode == .Alloc {mem.zero(ptr, size)}
		return ([^]byte)(ptr)[:size], nil
	case .Free:
		free(old_memory)
		return nil, nil
	case .Resize:
		return mem.default_resize_bytes_align(([^]byte)(old_memory)[:old_size], size, alignment, {procedure = web_allocator_proc}, loc)
	case .Resize_Non_Zeroed:
		return mem.default_resize_bytes_align_non_zeroed(([^]byte)(old_memory)[:old_size], size, alignment, {procedure = web_allocator_proc}, loc)
	case .Query_Features:
		if set := (^mem.Allocator_Mode_Set)(old_memory); set != nil {
			set^ = {.Alloc, .Alloc_Non_Zeroed, .Free, .Resize, .Resize_Non_Zeroed, .Query_Features}
		}
		return nil, nil
	case .Free_All, .Query_Info:
		return nil, .Mode_Not_Implemented
	}
	return nil, nil
}

// The page opens the form itself when the button is tapped (see feedback.odin).
platform_set_feedback_url :: proc(url: string) {
	// Kept for the whole session: the page holds on to the pointer.
	web_set_feedback_url(strings.clone_to_cstring(url))
}

// Where the button is, in CSS pixels, or nowhere when hidden.
platform_show_feedback_button :: proc(visible: bool) {
	if !visible {
		web_set_feedback_rect(0, 0, 0, 0)
		return
	}
	r := feedback_rect()
	pos := (view.offset + Vec2{r.x, r.y} * view.scale) / view.dpr
	size := Vec2{r.width, r.height} * view.scale / view.dpr
	web_set_feedback_rect(f64(pos.x), f64(pos.y), f64(size.x), f64(size.y))
}

platform_open_feedback :: proc() {}
