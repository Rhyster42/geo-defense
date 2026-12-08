// Emscripten needs a C main() to start from; the game itself is the Odin
// object (src/main_web.odin) linked in alongside this file.
#include <emscripten/emscripten.h>

extern void web_init(void);
extern void web_frame(void);

int main(void) {
	web_init();
	// fps 0: call web_frame once per browser animation frame. The final 0
	// returns from main instead of blocking; the runtime stays alive for the
	// frame callbacks.
	emscripten_set_main_loop(web_frame, 0, 0);
	return 0;
}
