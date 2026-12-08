#!/usr/bin/env bash
# Draws the home-screen icons in web/static/ (a Pulse tower on the board).
# The PNGs are committed, so this only needs running to change them.
# Needs ImageMagick.
set -euo pipefail
cd "$(dirname "$0")/static"

# Drawn at 512px; the tower stays inside the middle 80% so Android can crop
# the icon to a circle or squircle ("maskable") without cutting it off.
convert -size 512x512 xc:'#0c0c20' \
	-stroke '#22224a' -strokewidth 4 \
	-draw 'line 0,128 512,128' -draw 'line 0,256 512,256' -draw 'line 0,384 512,384' \
	-draw 'line 128,0 128,512' -draw 'line 256,0 256,512' -draw 'line 384,0 384,512' \
	-stroke none -fill 'rgba(60,230,255,0.12)' -draw 'circle 256,256 256,64' \
	-fill 'rgba(60,230,255,0.25)' -stroke '#3ce6ff' -strokewidth 18 \
	-draw 'polygon 256,96 395,336 117,336' \
	-stroke none -fill white -draw 'circle 256,256 256,282' \
	-strip icon-512.png

convert icon-512.png -resize 192x192 -strip icon-192.png
convert icon-512.png -resize 180x180 -strip apple-touch-icon.png
