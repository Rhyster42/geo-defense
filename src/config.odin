package main

import rl "vendor:raylib"

TILE :: 64
COLS :: 16
ROWS :: 10
HUD_H :: 80
PANEL_W :: 256
GRID_W :: COLS * TILE
SCREEN_W :: GRID_W + PANEL_W
SCREEN_H :: ROWS * TILE + HUD_H

Vec2 :: rl.Vector2

COL_BG :: rl.Color{12, 12, 32, 255}
COL_PANEL :: rl.Color{18, 18, 44, 255}
COL_GRID :: rl.Color{34, 34, 74, 255}
COL_PATH :: rl.Color{40, 30, 70, 255}
COL_PATH_EDGE :: rl.Color{120, 70, 200, 255}
COL_TEXT :: rl.Color{225, 230, 255, 255}
COL_DIM :: rl.Color{130, 135, 175, 255}
COL_GOLD :: rl.Color{255, 220, 70, 255}
COL_RED :: rl.Color{255, 70, 90, 255}
