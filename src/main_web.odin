#+build js
package main

// Browser entry point. build_web.sh compiles this package to a wasm object and
// Emscripten links it with raylib's web build; web/index.html hosts the page.

import "base:runtime"
import "core:c"
import "core:mem"

// Provided by Emscripten's libc at link time.
@(default_calling_convention = "c")
foreign {
	posix_memalign :: proc(out: ^rawptr, alignment, size: c.size_t) -> c.int ---
	free :: proc(ptr: rawptr) ---
}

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
	game_frame()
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
