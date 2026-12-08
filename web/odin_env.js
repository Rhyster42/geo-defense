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
});
