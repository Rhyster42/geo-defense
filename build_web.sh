#!/usr/bin/env bash
# Builds the browser version into build/web/:
#   index.html, index.js, index.wasm, plus the files in web/static/
#   (home-screen manifest and icons)
# Needs Odin and Emscripten. If emcc isn't on PATH, the emsdk at $EMSDK
# (default ~/emsdk) is activated for this script.
#
# Try it locally (wasm won't load from file://):
#   python3 -m http.server -d build/web 8000
set -euo pipefail
cd "$(dirname "$0")"

OUT=build/web
ODIN_ROOT=$(odin root)
# Shown in the game's corner: the latest tag if there is one, else the commit
# (e.g. ec72f51), with -dirty for uncommitted changes.
VERSION=$(git describe --tags --always --dirty 2>/dev/null || echo unknown)
# Odin reads a -define value that looks like a number (a commit such as
# 9891075) as one, which VERSION can't take, so start it with a letter: g, as
# git does for the commit in a description like v1.0-2-gabc1234.
case "$VERSION" in
[0-9]*) VERSION="g$VERSION" ;;
esac

if ! command -v emcc >/dev/null; then
	EMSDK_ENV="${EMSDK:-$HOME/emsdk}/emsdk_env.sh"
	if [[ ! -f "$EMSDK_ENV" ]]; then
		echo "emcc not found and no emsdk at $EMSDK_ENV" >&2
		exit 1
	fi
	# shellcheck disable=SC1090
	source "$EMSDK_ENV" >/dev/null 2>&1
fi

rm -rf "$OUT"
mkdir -p "$OUT"

# Compile the game to a wasm object. RAYLIB_WASM_LIB=env.o makes the raylib
# bindings import from Emscripten's default "env" module instead of naming a
# library; emcc links the real raylib below.
odin build src \
	-target:js_wasm32 -build-mode:obj \
	-define:RAYLIB_WASM_LIB=env.o \
	-define:VERSION="$VERSION" \
	-vet -strict-style \
	-out:"$OUT/game.wasm.o"

# Link with raylib's web build and the C entry point into a page.
emcc web/main.c "$OUT/game.wasm.o" "$ODIN_ROOT/vendor/raylib/wasm/libraylib.web.a" \
	-o "$OUT/index.html" \
	--shell-file web/index.html \
	--js-library web/odin_env.js \
	-O2 \
	-sUSE_GLFW=3 \
	-sALLOW_MEMORY_GROWTH

rm "$OUT/game.wasm.o"

cp web/static/* "$OUT/"

echo "Built $OUT/ ($VERSION)"
