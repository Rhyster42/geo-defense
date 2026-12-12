package main

import rl "vendor:raylib"

// The game is laid out for this area and scaled to fit the screen (view.odin).
SCREEN_W :: 1344
SCREEN_H :: 784

// The board is a hexagon cut into triangles, stretched sideways to fill the
// screen: HEX_N triangles down each slanted side and HEX_L along the top and
// bottom. The buttons sit in the four corners the hexagon leaves free.
HEX_N :: 6
HEX_L :: 11
// Height of the board, leaving a margin so towers on the border fit.
BOARD_H :: SCREEN_H - 56
SQRT3 :: 1.7320508075688772
// Side of one triangle: the distance between neighbouring tower spots.
TRI :: f32(BOARD_H) / (SQRT3 * HEX_N)
// Distance between the centres of neighbouring triangles: one enemy step.
STEP :: TRI / SQRT3
// Middle of the board.
BOARD_CX :: SCREEN_W / 2
BOARD_CY :: SCREEN_H / 2

// Pointer distance (px) from an intersection that counts as touching its tower.
TOWER_HIT :: 26
// Pointer distance (px) from a wall line that counts as touching the wall.
WALL_HIT :: 14
// The same for fingers. Tower spots are TRI (about 70px) apart, so these stay under half that.
TOWER_HIT_TOUCH :: 30
WALL_HIT_TOUCH :: 22

// Power nodes: the posts walls run between (see walls.odin). The game starts
// with this many to place, and each wave survived adds more.
NODES_START :: 2
NODES_PER_WAVE :: 2

// Turning a wall into a gate, which enemies walk through (walls.odin).
GATE_COST :: 40
// Walling the gap between two neighbouring nodes, beyond the wall each node
// comes with (walls.odin). A triangle walled in all round is a sector.
WALL_COST :: 30
// A solar panel in a sector (sectors.odin): what it costs, and the energy it
// makes at the end of each wave survived.
PANEL_COST :: 50
PANEL_ENERGY :: 10
// Share of what was spent that selling anything gives back.
SELL_REFUND :: 0.7

// Seconds the game-over screen ignores taps, so a tap already on its way
// when the last life goes doesn't restart before the player sees the result.
RESTART_DELAY :: 1.0

Vec2 :: rl.Vector2

COL_BG :: rl.Color{12, 12, 32, 255}
COL_PANEL :: rl.Color{18, 18, 44, 255}
COL_GRID :: rl.Color{34, 34, 74, 255}
COL_SOCKET :: rl.Color{70, 70, 130, 255}
COL_PATH :: rl.Color{40, 30, 70, 255}
COL_PATH_EDGE :: rl.Color{120, 70, 200, 255}
COL_WALL :: rl.Color{200, 160, 255, 255}
COL_GATE :: rl.Color{255, 175, 80, 255}
COL_SECTOR :: rl.Color{90, 230, 200, 255}
// Landmarks (landmarks.odin).
COL_MOUNTAIN :: rl.Color{175, 185, 225, 255}
COL_SNOW :: rl.Color{235, 240, 255, 255}
COL_LAKE :: rl.Color{60, 160, 255, 255}
COL_FOREST :: rl.Color{110, 215, 90, 255}
COL_SPAWN :: rl.Color{255, 90, 200, 255}
COL_TEXT :: rl.Color{225, 230, 255, 255}
COL_DIM :: rl.Color{130, 135, 175, 255}
COL_ENERGY :: rl.Color{255, 220, 70, 255}
COL_RED :: rl.Color{255, 70, 90, 255}

// Which build this is, shown in the corner so feedback can say which version
// it's about. build_web.sh sets it to the git commit (git describe); plain
// desktop builds show "dev".
VERSION :: #config(VERSION, "dev")

// Google Form for player feedback, as its "Get pre-filled link" URL with
// GAME_VERSION typed into the version question and GAME_DEVICE into the device
// question; the game swaps in the real values. Empty hides the button.
FEEDBACK_URL :: "https://docs.google.com/forms/d/e/1FAIpQLSdH0yxQXitvCZLLbbRl8TytnD4n316PEtUnCzsBUEHKaCCs6Q/viewform?usp=pp_url&entry.1743436012=GAME_VERSION&entry.520799349=GAME_DEVICE"
