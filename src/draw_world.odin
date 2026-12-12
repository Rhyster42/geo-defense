package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:slice"
import rl "vendor:raylib"

// The board is drawn tilted (see tilt in view.odin), so things that stand up
// from it can hide what's behind them. The floor goes first, then the far
// side of the outer wall, then everything standing on the board from the
// back to the front, then the near side of the outer wall.

// Heights off the floor, in board units. They're drawn as that many game
// units up the screen.
OUTER_WALL_H :: 16
WALL_H :: 11
TOWER_DECK :: 9 // top of a tower's platform
TOWER_TOP :: 20 // top of its turret
POST_H :: 14 // the base's corner posts
NODE_H :: 13 // the pylon of a node the player placed
GATE_H :: 17 // a gate's posts
ENEMY_HOVER :: 8
SHOT_H :: 15
CANNON_ARC :: 40 // how much higher a cannon shell flies halfway along
PARTICLE_H :: 12

// The base is a small city: a spire in the middle, with its core glowing at
// the top, and a building in each of its triangles but the door's. Its lives
// count floats above the spire.
SPIRE_TOP :: 100
BASE_LABEL_H :: 120
BASE_LABEL_SIZE :: 22
// How far out from the middle the buildings stand: in the middle of their
// triangles.
CITY_RING :: STEP

// Towers sit on triangle corners, and enemies pass about 31px from them when
// crossing an edge, so shapes are kept to roughly an 18-20px radius: a
// platform in the tower's shape, with a turret on top.
draw_tower_shape :: proc(kind: Tower_Kind, pos: Vec2, rot: f32, alpha: f32, flash: f32) {
	col := tower_color(kind)
	white := rl.Fade(rl.WHITE, alpha)
	if kind == .Node {
		draw_node(pos, alpha)
		return
	}
	fill_floor_circle(pos, 24, rl.Fade(col, 0.10 * alpha))
	#partial switch kind {
	case .Pulse:
		draw_prism(pos, 3, 18, -90, 0, TOWER_DECK, col, alpha)
		// Points at its target, and swells as it fires.
		draw_prism(pos, 3, 10 + flash * 24, rot, TOWER_DECK, TOWER_TOP - 4, col, alpha, 2)
		rl.DrawCircleV(tilt(pos, TOWER_TOP - 4), 3.5, white)
	case .Frost:
		draw_prism(pos, 6, 18, 0, 0, TOWER_DECK, col, alpha)
		// A crystal spinning and bobbing above the platform.
		lo := TOWER_DECK + 6 + 2 * math.sin(g.time * 3 + pos.x)
		rl.DrawLineEx(tilt(pos, TOWER_DECK), tilt(pos, lo), 2, rl.Fade(col, 0.5 * alpha))
		draw_prism(pos, 3, 9, -rot * 2, lo, lo + 7, col, alpha, 2)
		rl.DrawCircleV(tilt(pos, lo + 7), 3, white)
	case .Cannon:
		draw_prism(pos, 4, 20, 45, 0, TOWER_DECK, col, alpha)
		// The barrel kicks back when it fires. Pointing away from the
		// viewer, the turret hides its root.
		a := rot * math.RAD_PER_DEG
		dir := Vec2{math.cos(a), math.sin(a)}
		barrel_h := f32(TOWER_DECK + TOWER_TOP) / 2
		root, tip := tilt(pos, barrel_h), tilt(pos + dir * (22 - flash * 30), barrel_h)
		behind := dir.y < 0
		if behind {line(root, tip, 7, rl.Fade(col, alpha))}
		draw_prism(pos, 4, 10, rot + 45, TOWER_DECK, TOWER_TOP, col, alpha, 2)
		if !behind {line(root, tip, 7, rl.Fade(col, alpha))}
		rl.DrawCircleV(tilt(pos, TOWER_TOP), 4, white)
	}
}

// A power node: a slim pylon the walls plug into, with a pulsing core on top.
draw_node :: proc(pos: Vec2, alpha: f32) {
	col := COL_WALL
	pulse := (math.sin(g.time * 3 + pos.x * 0.05) + 1) * 0.5
	fill_floor_circle(pos, 13, rl.Fade(col, (0.10 + 0.06 * pulse) * alpha))
	draw_prism(pos, 6, 7, 0, 0, NODE_H, col, alpha, 2)
	core := tilt(pos, NODE_H + 4)
	rl.DrawCircleV(core, 6 + 2 * pulse, rl.Fade(col, 0.25 * alpha))
	rl.DrawCircleV(core, 3, rl.Fade(rl.WHITE, alpha))
}

draw_range :: proc(pos: Vec2, r: f32, col: rl.Color) {
	fill_floor_circle(pos, r, rl.Fade(col, 0.08))
	floor_ring(pos, r, 1.5, rl.Fade(col, 0.6))
}

// A wall between two board positions: a glowing sheet standing on the floor.
draw_wall :: proc(a, b: Vec2, col: rl.Color, alpha: f32) {
	rl.DrawLineEx(tilt(a), tilt(b), 14, rl.Fade(col, 0.12 * alpha))
	draw_sheet(a, b, 0, WALL_H, col, alpha, 4)
	rl.DrawLineEx(tilt(a, WALL_H), tilt(b, WALL_H), 1.5, rl.Fade(rl.WHITE, 0.7 * alpha))
}

// A gate between two board positions: the wall with its middle open, a
// post either side of the opening, and a beam across their tops.
draw_gate :: proc(a, b: Vec2, col: rl.Color) {
	OPEN :: 0.22 // half the opening, as a share of the length
	l, r := linalg.lerp(a, b, 0.5 - OPEN), linalg.lerp(a, b, 0.5 + OPEN)
	rl.DrawLineEx(tilt(a), tilt(b), 14, rl.Fade(col, 0.18))
	for half in ([2][2]Vec2{{a, l}, {r, b}}) {
		draw_sheet(half[0], half[1], 0, WALL_H, col, 1, 4)
		rl.DrawLineEx(tilt(half[0], WALL_H), tilt(half[1], WALL_H), 1.5, rl.Fade(rl.WHITE, 0.7))
	}
	// The posts, the far one first.
	posts := [2]Vec2{l, r}
	if r.y < l.y {posts = {r, l}}
	draw_prism(posts[0], 4, 3.5, 45, 0, GATE_H, col, 1, 2)
	line(tilt(l, GATE_H), tilt(r, GATE_H), 2, rl.Fade(col, 0.8))
	draw_prism(posts[1], 4, 3.5, 45, 0, GATE_H, col, 1, 2)
}

// How far short of a node a wall stops, so it meets the side of whatever is
// standing there instead of cutting through it.
post_inset :: proc(v: [2]int) -> f32 {
	if built_tower_at(v) {return 16}
	if is_fixed_post(v) {return 5}
	if tower_at(v) >= 0 {return 6}
	return 0
}

// Is there a tower at v, not just a node?
built_tower_at :: proc(v: [2]int) -> bool {
	i := tower_at(v)
	return i >= 0 && g.towers[i].kind != .Node
}

// a and b moved towards each other by da and db.
inset :: proc(a, b: Vec2, da, db: f32) -> (Vec2, Vec2) {
	d := rl.Vector2Normalize(b - a)
	return a + d * da, b - d * db
}

// Is this border edge on the near side of the board, with the board behind it?
border_in_front :: proc(e: Portal) -> bool {
	return cell_center(e.cell).y < (vertex_pos(e.a).y + vertex_pos(e.b).y) / 2
}

// One side of the outer wall: the far side (front = false) or the near side.
// Where enemies come in, it's been broken open (see draw_breach).
draw_outer_wall :: proc(front: bool, crack_col: rl.Color, beat: f32) {
	for e in border_edges {
		if border_in_front(e) != front {continue}
		if is_entrance(e.a, e.b) {
			draw_breach(e, crack_col, beat)
			continue
		}
		a, b := inset(vertex_pos(e.a), vertex_pos(e.b), post_inset(e.a), post_inset(e.b))
		draw_sheet(a, b, 0, OUTER_WALL_H, COL_PATH_EDGE, 1, 3)
	}
}

// What's left of the outer wall either side of the entrance: a jagged stub
// from each corner, glowing cracks in it. Nothing like a post, so it doesn't
// look like something to build on. A tower on that corner hides its stub.
draw_breach :: proc(e: Portal, crack_col: rl.Color, beat: f32) {
	// Heights along each stub, from the corner (full wall height) to where
	// it breaks off, at these fractions of the way across the gap.
	@(static) left := [?][2]f32{{0, 1}, {0.08, 1}, {0.13, 0.7}, {0.19, 0.85}, {0.25, 0.4}, {0.31, 0}}
	@(static) right := [?][2]f32{{0, 1}, {0.06, 0.8}, {0.11, 0.95}, {0.18, 0.5}, {0.22, 0.6}, {0.27, 0}}
	// Cracks running down each stub, as (fraction across, height) points.
	@(static) left_crack := [?][2]f32{{0.06, 1}, {0.1, 0.6}, {0.07, 0.35}, {0.12, 0}}
	@(static) right_crack := [?][2]f32{{0.04, 0.85}, {0.08, 0.5}, {0.05, 0}}

	a, b := vertex_pos(e.a), vertex_pos(e.b)
	glow := rl.Fade(crack_col, 0.55 + 0.45 * beat)
	if tower_at(e.a) < 0 {
		draw_broken_wall(a, b, left[:], left_crack[:], glow)
	}
	if tower_at(e.b) < 0 {
		draw_broken_wall(b, a, right[:], right_crack[:], glow)
	}
}

// A stub of outer wall standing at `from`, reaching towards `to`, its top
// following `profile` (see draw_breach).
draw_broken_wall :: proc(from, to: Vec2, profile, crack: [][2]f32, crack_col: rl.Color) {
	at :: proc(from, to: Vec2, p: [2]f32) -> Vec2 {
		return tilt(linalg.lerp(from, to, p[0]), p[1] * OUTER_WALL_H)
	}
	col := COL_PATH_EDGE
	for i in 0 ..< len(profile) - 1 {
		p, q := profile[i], profile[i + 1]
		fill_quad(at(from, to, {p[0], 0}), at(from, to, {q[0], 0}), at(from, to, q), at(from, to, p), rl.Fade(col, 0.16))
		line(at(from, to, p), at(from, to, q), 3, col)
	}
	rl.DrawLineEx(at(from, to, {0, 0}), at(from, to, {profile[len(profile) - 1][0], 0}), 1.5, rl.Fade(col, 0.5))
	for i in 0 ..< len(crack) - 1 {
		rl.DrawLineEx(at(from, to, crack[i]), at(from, to, crack[i + 1]), 1.5, crack_col)
	}
}

// The entrance's marks on the floor: light spilling in through the breach,
// broken bits of wall lying around it, and an arrow pointing in.
draw_entrance :: proc(col: rl.Color, beat: f32) {
	p := g.entrance
	mid := portal_mid(p)
	out := portal_out(p)
	along := rl.Vector2Normalize(vertex_pos(p.b) - vertex_pos(p.a))
	fill_floor_circle(mid, 26, rl.Fade(col, 0.08 + 0.06 * beat))
	fill_floor_circle(mid, 14, rl.Fade(col, 0.10 + 0.08 * beat))

	// Rubble, as flat shards: (distance along the wall, distance out of the
	// board, size, corners, turn).
	@(static) rubble := [?][5]f32 {
		{-13, 5, 5, 3, 20},
		{10, -7, 4, 4, 60},
		{17, 9, 4.5, 3, 10},
		{-5, -13, 3.5, 3, 45},
		{22, -2, 3.5, 4, 30},
		{-21, -5, 4, 3, 70},
		{3, 15, 3, 4, 15},
	}
	for r in rubble {
		pos := mid + along * r[0] + out * r[1]
		draw_flat_poly(pos, int(r[3]), r[2], r[4], rl.Fade(COL_PATH_EDGE, 0.45), COL_PATH_EDGE, 1.5, 2)
	}

	pos := mid + out * 22
	ang := math.atan2(-out.y, -out.x) * math.DEG_PER_RAD
	draw_flat_poly(pos, 3, 11 + 3 * beat, ang, rl.Fade(col, 0.3), col, 3)
}

// The base's pad on the floor: the six triangles enemies are heading for,
// with no edge across its door and the triangle inside the door lit.
// Corners at 0, 60, 120... degrees line up with the ring of vertices.
draw_base_pad :: proc(col: rl.Color, beat: f32) {
	c := vertex_pos(g.base)
	pad := tilt_poly(board_poly(c, 6, TRI - 8, 0), 0)
	fill_poly(pad, rl.Fade(col, 0.12 + 0.08 * beat + 2 * g.leak_flash))
	vs := cell_verts(base_door_cell())
	fill_triangle(tilt(vertex_pos(vs[0])), tilt(vertex_pos(vs[1])), tilt(vertex_pos(vs[2])), rl.Fade(col, 0.12 + 0.12 * beat))
	for i in 0 ..< 6 {
		if i == g.base_door {continue}
		line(pad.pts[i], pad.pts[(i + 1) % 6], 3, col)
	}
}

// A sector's floor: tinted, with a line just inside its walls.
draw_sector_floor :: proc(c: Cell) {
	vs := cell_verts(c)
	mid := cell_center(c)
	pts: [3]Vec2
	for v, i in vs {pts[i] = vertex_pos(v)}
	fill_triangle(tilt(pts[0]), tilt(pts[1]), tilt(pts[2]), rl.Fade(COL_SECTOR, 0.16))
	for i in 0 ..< 3 {
		a := mid + (pts[i] - mid) * 0.72
		b := mid + (pts[(i + 1) % 3] - mid) * 0.72
		rl.DrawLineEx(tilt(a), tilt(b), 1.5, rl.Fade(COL_SECTOR, 0.5))
	}
}

// One of a sector's buildings (see sector_buildings): a block with lit
// windows down its front, and a light on top of the tall one.
draw_sector_building :: proc(b: Sector_Building, seed: f32) {
	HW :: 5.5 // half its width
	col := COL_SECTOR
	draw_prism(b.pos, 4, HW * math.SQRT_TWO, 45, 0, b.h, col, 1, 2)
	light := rl.ColorLerp(col, rl.WHITE, 0.6)
	row := 0
	for y := f32(5); y < b.h - 3; y += 6 {
		for x, k in ([2]f32{-HW * 0.45, HW * 0.45}) {
			// A few windows dark, different ones in each building.
			lit := (row * 2 + k + int(seed * 7)) % 3 != 0
			s := tilt(b.pos + {x, HW}, y)
			rl.DrawRectangleRec({s.x - 1, s.y - 1.5, 2, 3}, lit ? light : rl.Fade(light, 0.25))
		}
		row += 1
	}
	if b.h > 20 {draw_beacon(b.pos, b.h, col, seed)}
}

// A solar panel (see panel_pos): a dark blue sheet up on a post, above the
// walls round it, tipped up at the back to face the viewer, with a glint
// sweeping across it.
draw_panel :: proc(pos: Vec2, seed: f32) {
	PW, PD :: 11, 6 // half its width and depth
	LO, HI :: 14, 21 // heights of its front and back edges
	cell_col := rl.Color{70, 120, 255, 255}
	at :: proc(pos: Vec2, x, y: f32) -> Vec2 {
		// x across, y from the back (-1) to the front (1).
		return tilt(pos + {x * PW, y * PD}, HI + (LO - HI) * (y + 1) / 2)
	}
	fill_floor_circle(pos, 12, rl.Fade(COL_ENERGY, 0.10))
	line(tilt(pos), tilt(pos, (LO + HI) / 2), 2, rl.Fade(COL_SECTOR, 0.8))
	bl, br, fr, fl := at(pos, -1, -1), at(pos, 1, -1), at(pos, 1, 1), at(pos, -1, 1)
	fill_quad(bl, br, fr, fl, rl.Fade(cell_col, 0.55))
	// The grid of cells.
	for x in ([]f32{-1.0 / 3, 1.0 / 3}) {
		rl.DrawLineEx(at(pos, x, -1), at(pos, x, 1), 1, rl.Fade(cell_col, 0.9))
	}
	rl.DrawLineEx(at(pos, -1, 0), at(pos, 1, 0), 1, rl.Fade(cell_col, 0.9))
	// The glint, every few seconds.
	t := math.mod(g.time * 0.5 + seed, 2)
	if t < 1 {
		gx := -1 + 2 * t
		rl.DrawLineEx(at(pos, gx, -1), at(pos, gx, 1), 2, rl.Fade(rl.WHITE, 0.7 * math.sin(t * math.PI)))
	}
	outline := rl.ColorLerp(cell_col, COL_ENERGY, 0.5)
	for e in ([4][2]Vec2{{bl, br}, {br, fr}, {fr, fl}, {fl, bl}}) {line(e[0], e[1], 1.5, outline)}
}

// A gap between two nodes that could be walled: dashes on the floor.
draw_gap :: proc(a, b: Vec2, col: rl.Color) {
	DASH :: 6
	sa, sb := tilt(a), tilt(b)
	l := rl.Vector2Distance(sa, sb)
	if l <= 0 {return}
	dir := (sb - sa) / l
	for d := f32(0); d < l; d += 2 * DASH {
		rl.DrawLineEx(sa + dir * d, sa + dir * min(d + DASH, l), 2, col)
	}
}

// One of the base's walled sides: a sheet as tall as its corner posts.
draw_base_wall :: proc(a, b: Vec2, col: rl.Color) {
	draw_sheet(a, b, 0, POST_H, col, 1, 3)
}

// The city's buildings, one per triangle of the base, round from the one
// between corners 0 and 1 (lower right). The door's triangle is left empty.
// Short ones at the front, so they don't hide the spire.
Building :: enum {
	Dome,
	Landing_Pad,
	Tri_Tower,
	Twin_Tier,
	Slab,
	Needle,
}

CITY :: [6]Building{.Dome, .Landing_Pad, .Tri_Tower, .Twin_Tier, .Slab, .Needle}

// Where the building in triangle i stands.
building_pos :: proc(i: int) -> Vec2 {
	a := f32(30 + 60 * i) * math.RAD_PER_DEG
	return vertex_pos(g.base) + Vec2{math.cos(a), math.sin(a)} * CITY_RING
}

// A small light on top of a building, blinking now and then. `seed` keeps
// them from all blinking together.
draw_beacon :: proc(pos: Vec2, h: f32, col: rl.Color, seed: f32) {
	on := math.mod(g.time * 0.8 + seed, 2) < 1.6
	light := rl.ColorLerp(col, rl.WHITE, 0.5)
	rl.DrawCircleV(tilt(pos, h), on ? 2.5 : 1.5, on ? light : rl.Fade(light, 0.4))
}

draw_building :: proc(i: int, base_col: rl.Color) {
	pos := building_pos(i)
	seed := f32(i) * 0.7
	// The back row is dimmer, so the front stands out from it.
	col := i >= 3 ? rl.ColorLerp(base_col, COL_BG, 0.3) : base_col
	city := CITY
	switch city[i] {
	case .Dome:
		draw_dome(pos, 15, col)
		draw_beacon(pos, 15, col, seed)
	case .Landing_Pad:
		draw_prism(pos, 6, 12, 0, 0, 20, col, 1, 2)
		floor_ring(pos, 7, 1.5, rl.Fade(col, 0.8), 20)
		draw_beacon(pos, 20, col, seed)
	case .Tri_Tower:
		draw_taper(pos, 3, 14, 8, -90, 0, 30, col, 1, 2)
		draw_beacon(pos, 30, col, seed)
	case .Twin_Tier:
		draw_taper(pos, 8, 13, 11, 0, 0, 34, col, 1, 2)
		draw_prism(pos, 8, 7, 0, 34, 54, col, 1, 2)
		draw_beacon(pos, 54, col, seed)
	case .Slab:
		draw_taper(pos, 4, 15, 11, 0, 0, 42, col, 1, 2)
		draw_beacon(pos, 42, col, seed)
	case .Needle:
		draw_taper(pos, 4, 9, 3, 45, 0, 68, col, 1, 2)
		floor_ring(pos, 12, 1.5, rl.Fade(col, 0.7), 40)
		draw_beacon(pos, 68, col, seed)
	}
}

// The spire in the middle of the city, with the base's lives above it. A ring
// floats round it, its far half behind the spire and its near half in front.
draw_spire :: proc(col: rl.Color, beat: f32) {
	c := vertex_pos(g.base)
	ring_h := f32(58) + 3 * math.sin(g.time * 1.5)
	ring := rl.Fade(col, 0.7)
	floor_arc(c, 22, ring_h, 180, 360, 2, ring)
	draw_prism(c, 6, 16, 0, 0, 14, col)
	draw_taper(c, 6, 11, 4, 0, 14, 80, col)
	line(tilt(c, 80), tilt(c, SPIRE_TOP), 2, col)
	floor_arc(c, 22, ring_h, 0, 180, 2, ring)

	// The core: what the enemies are after.
	core := tilt(c, SPIRE_TOP)
	rl.DrawCircleV(core, 9 + 3 * beat, rl.Fade(col, 0.2))
	rl.DrawCircleV(core, 4 + 1.5 * beat, rl.ColorLerp(col, rl.WHITE, 0.6))

	s := tilt(c, BASE_LABEL_H)
	text_center(fmt.ctprintf("%d", g.lives), i32(s.x), i32(s.y) - BASE_LABEL_SIZE, BASE_LABEL_SIZE, COL_TEXT)
}

// The area the base and its label cover, in scene positions.
base_rect :: proc(base: [2]int) -> rl.Rectangle {
	c := vertex_pos(base)
	r := TRI - 8
	top := tilt(c, BASE_LABEL_H).y - BASE_LABEL_SIZE
	bottom := tilt(c + {0, r}).y
	return {c.x - r, top, 2 * r, bottom - top}
}

// A built-in node: a corner of the base or round a landmark.
draw_post :: proc(pos: Vec2, col: rl.Color) {
	fill_floor_circle(pos, 10, rl.Fade(col, 0.15))
	draw_prism(pos, 4, 6, 45, 0, POST_H, col, 1, 2)
}

// Chevrons flowing along the route enemies will take.
draw_route_chevrons :: proc() {
	if !route_ok {return}
	pts := make([dynamic]Vec2, context.temp_allocator)
	append(&pts, portal_mid(g.entrance))
	for c in route {append(&pts, cell_center(c))}

	s := math.mod(g.time * 60, 64)
	acc := f32(0)
	for i in 0 ..< len(pts) - 1 {
		a, b := pts[i], pts[i + 1]
		l := rl.Vector2Distance(a, b)
		if l <= 0 {continue}
		dir := (b - a) / l
		ang := math.atan2(dir.y, dir.x) * math.DEG_PER_RAD
		for s < acc + l {
			outline_poly(tilt_poly(board_poly(a + dir * (s - acc), 3, 7, ang), 0), 2, rl.Fade(COL_PATH_EDGE, 0.6))
			s += 64
		}
		acc += l
	}
}

// raylib only fills triangles wound counter-clockwise on screen.
fill_triangle :: proc(a, b, c: Vec2, col: rl.Color) {
	cross := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if cross < 0 {
		rl.DrawTriangle(a, b, c, col)
	} else {
		rl.DrawTriangle(a, c, b, col)
	}
}

// Everything lying flat on the board.
draw_floor :: proc(beat: f32, base_col: rl.Color, entrance_col: rl.Color) {
	for c in all_cells {
		vs := cell_verts(c)
		a, b, d := tilt(vertex_pos(vs[0])), tilt(vertex_pos(vs[1])), tilt(vertex_pos(vs[2]))
		if is_route(c) {
			fill_triangle(a, b, d, COL_PATH)
			rl.DrawTriangleLines(a, b, d, rl.Fade(COL_PATH_EDGE, 0.25 + 0.2 * beat))
		} else {
			rl.DrawTriangleLines(a, b, d, COL_GRID)
		}
	}
	for &l in g.landmarks {draw_landmark_floor(&l)}
	// Corners towers can go on: not inside a landmark.
	for v in all_verts {
		if touches_landmark(v) && !is_landmark_corner(v) {continue}
		rl.DrawCircleV(tilt(vertex_pos(v)), 2.5, COL_SOCKET)
	}
	for c in g.sectors {draw_sector_floor(c)}
	draw_route_chevrons()
	draw_entrance(entrance_col, beat)
	draw_base_pad(base_col, beat)
}

// How high a shot is: fired from the turrets, and for cannon shells, lobbed
// up and down again on the way to the target.
projectile_height :: proc(p: Projectile) -> f32 {
	t := f32(1)
	if target := find_enemy(p.target_id); target != nil {
		done, left := rl.Vector2Distance(p.start, p.pos), rl.Vector2Distance(p.pos, target.pos)
		if done + left > 0 {t = done / (done + left)}
	}
	return SHOT_H + p.arc * 4 * t * (1 - t)
}

draw_projectile :: proc(p: Projectile) {
	r := p.splash > 0 ? f32(6) : f32(4)
	s := tilt(p.pos, projectile_height(p))
	draw_shadow(p.pos, r, 0.6)
	rl.DrawCircleV(s, r * 2, rl.Fade(p.color, 0.2))
	rl.DrawCircleV(s, r, p.color)
}

// Enemies hover over the floor, bobbing, with a shadow under them.
draw_enemy :: proc(e: Enemy) {
	col := enemy_color(e.kind)
	if e.slow < 1 {col = {120, 190, 255, 255}}
	h0 := ENEMY_HOVER + 2 * math.sin(g.time * 5 + f32(e.id))
	h1 := h0 + e.radius * 0.9
	draw_shadow(e.pos, e.radius * 0.9)
	fill_floor_circle(e.pos, e.radius * 1.7, rl.Fade(col, 0.10))
	draw_prism(e.pos, int(enemy_sides(e.kind)), e.radius, e.rot, h0, h1, col)
	if e.hp < e.max_hp {
		w := f32(28)
		top := tilt(e.pos, h1)
		x := top.x - w / 2
		y := top.y - e.radius * TILT - 10
		rl.DrawRectangleRec({x, y, w, 4}, {0, 0, 0, 180})
		rl.DrawRectangleRec({x, y, w * max(0, e.hp) / e.max_hp, 4}, col)
	}
}

// Something standing on the board, to be drawn in order from the back.
Thing_Kind :: enum {
	Tower,
	Enemy,
	Shot,
	Wall,
	Base_Wall,
	Post,
	Spire,
	Building,
	Sector_Building,
	Panel,
	Landmark_Side,
	Peak,
	Tree,
}

Thing :: struct {
	depth: f32, // how far down the board it stands; bigger is nearer
	kind:  Thing_Kind,
	i:     int, // into g.towers, g.enemies or g.projectiles, a building's triangle, or a peak's cell's z
	a, b:  Vec2, // a piece of wall's ends, or a post's, peak's or tree's position
	col:   rl.Color,
	h:     f32, // a sector building's, peak's, tree's or landmark rim's height
}

draw_world :: proc() {
	beat := (math.sin(g.time * 4) + 1) * 0.5
	// With no route the markers blink red/white until the player opens a path.
	blink := !route_ok && math.mod(g.time, 0.6) < 0.3
	entrance_col := blink ? COL_RED : COL_SPAWN
	base_col := blink ? rl.WHITE : COL_RED
	if g.leak_flash > 0 {base_col = rl.WHITE}

	draw_floor(beat, base_col, entrance_col)
	draw_outer_wall(false, entrance_col, beat)

	p := board_pointer_pos()
	// A finger only points at something while it's touching.
	pointing := on_board(pointer_pos()) && (!view.touch || pointer.down)

	if g.selected >= 0 {
		t := g.towers[g.selected]
		pos := vertex_pos(t.vert)
		if t.kind != .Node {draw_range(pos, tower_stats(t.kind, t.level).range, tower_color(t.kind))}
		floor_ring(pos, t.kind == .Node ? 20 : 28, 2, rl.WHITE)
	}

	// The selected sector's outline, just inside its walls.
	if c, ok := g.sector_sel.?; ok {
		vs := cell_verts(c)
		mid := cell_center(c)
		col := rl.ColorLerp(COL_SECTOR, rl.WHITE, 0.35 + 0.25 * math.sin(g.time * 6))
		for i in 0 ..< 3 {
			a := mid + (vertex_pos(vs[i]) - mid) * 0.8
			b := mid + (vertex_pos(vs[(i + 1) % 3]) - mid) * 0.8
			line(tilt(a), tilt(b), 2.5, col)
		}
	}

	// While placing, every spot that could take a node.
	if g.placing && g.state == .Playing {
		for v in all_verts {
			if node_spot(v) {floor_ring(vertex_pos(v), 9, 1.5, rl.Fade(COL_WALL, 0.35 + 0.25 * beat))}
		}
	}

	things := make([dynamic]Thing, context.temp_allocator)

	// Under the mouse, where tapping it would select it.
	hover := -1
	hover_gap: Maybe([2][2]int)
	if pointing && !view.touch && g.state == .Playing && !g.placing && g.press == .None {
		hover = wall_under(p)
		if gap, ok := gap_under(p); ok && hover < 0 {hover_gap = gap}
	}

	// Between waves, the gaps between nodes that could be walled, and the
	// one selected as a wall-to-be.
	if !g.wave_active && !g.placing && g.state == .Playing {
		for e in gaps() {
			a, b := inset(vertex_pos(e[0]), vertex_pos(e[1]), post_inset(e[0]) + 4, post_inset(e[1]) + 4)
			if sel, ok := g.gap_sel.?; ok && sel == e {
				col := rl.ColorLerp(COL_WALL, rl.WHITE, 0.35 + 0.25 * math.sin(g.time * 6))
				append(&things, Thing{depth = (a.y + b.y) / 2, kind = .Wall, i = -1, a = a, b = b, col = col})
				continue
			}
			hot := hover_gap != nil && hover_gap.? == e
			draw_gap(a, b, rl.Fade(COL_WALL, hot ? 0.8 : 0.3))
		}
	}
	for w, i in g.walls {
		a, b := inset(vertex_pos(w.a), vertex_pos(w.b), post_inset(w.a), post_inset(w.b))
		col := w.gate ? COL_GATE : COL_WALL
		if i == g.wall_sel {
			col = rl.ColorLerp(col, rl.WHITE, 0.35 + 0.25 * math.sin(g.time * 6))
		} else if i == hover {
			col = rl.ColorLerp(col, rl.WHITE, 0.5)
		}
		append(&things, Thing{depth = (a.y + b.y) / 2, kind = .Wall, i = i, a = a, b = b, col = col})
	}
	for t, i in g.towers {
		// A built-in node shows as its post (below) until there's a tower on it.
		if t.kind == .Node && is_fixed_post(t.vert) {continue}
		append(&things, Thing{depth = vertex_pos(t.vert).y, kind = .Tower, i = i})
	}
	for e, i in g.enemies {
		append(&things, Thing{depth = e.pos.y, kind = .Enemy, i = i})
	}
	for s, i in g.projectiles {
		append(&things, Thing{depth = s.pos.y, kind = .Shot, i = i})
	}
	append(&things, Thing{depth = vertex_pos(g.base).y, kind = .Spire})
	for i in 0 ..< 6 {
		if i == g.base_door {continue}
		append(&things, Thing{depth = building_pos(i).y, kind = .Building, i = i})
	}
	for c, i in g.sectors {
		for b, k in sector_buildings(c) {
			append(&things, Thing{depth = b.pos.y, kind = .Sector_Building, i = 2 * i + k, a = b.pos, h = b.h})
		}
	}
	for c, i in g.panels {
		pos := panel_pos(c)
		append(&things, Thing{depth = pos.y, kind = .Panel, i = i, a = pos})
	}
	for i in 0 ..< 6 {
		if i == g.base_door {continue}
		va, vb := base_side(i)
		a, b := inset(vertex_pos(va), vertex_pos(vb), post_inset(va), post_inset(vb))
		append(&things, Thing{depth = (a.y + b.y) / 2, kind = .Base_Wall, a = a, b = b})
	}
	for v in base_corners() {
		if built_tower_at(v) {continue}
		pos := vertex_pos(v)
		append(&things, Thing{depth = pos.y, kind = .Post, a = pos, col = base_col})
	}
	for _, i in g.landmarks {add_landmark_things(&things, i)}

	slice.stable_sort_by(things[:], proc(a, b: Thing) -> bool {return a.depth < b.depth})
	for th in things {
		switch th.kind {
		case .Tower:
			t := g.towers[th.i]
			pos := vertex_pos(t.vert)
			draw_tower_shape(t.kind, pos, t.rot, 1, t.flash)
			if t.kind == .Node {continue}
			// Upgrade pips on the floor in front of it.
			for l in 0 ..< t.level {
				s := tilt(pos + {-8 + f32(l) * 8, 27})
				rl.DrawRectangleRec({s.x - 3, s.y - 1.5, 6, 3}, tower_color(t.kind))
			}
		case .Enemy:
			draw_enemy(g.enemies[th.i])
		case .Shot:
			draw_projectile(g.projectiles[th.i])
		case .Wall:
			if th.i < 0 {
				// The selected gap.
				draw_wall(th.a, th.b, th.col, 0.5)
			} else if g.walls[th.i].gate {
				draw_gate(th.a, th.b, th.col)
			} else {
				draw_wall(th.a, th.b, th.col, 1)
			}
		case .Base_Wall:
			draw_base_wall(th.a, th.b, base_col)
		case .Post:
			draw_post(th.a, th.col)
		case .Spire:
			draw_spire(base_col, beat)
		case .Building:
			draw_building(th.i, base_col)
		case .Sector_Building:
			draw_sector_building({th.a, th.h}, f32(th.i) * 0.37)
		case .Panel:
			draw_panel(th.a, f32(th.i) * 0.61)
		case .Landmark_Side:
			draw_sheet(th.a, th.b, 0, th.h, th.col, 1, 2)
		case .Peak:
			draw_peak(th.a, th.i, th.h)
		case .Tree:
			draw_tree(th.a, th.h)
		}
	}

	draw_outer_wall(true, entrance_col, beat)

	for pt in g.particles {
		a := pt.life / pt.max_life
		s := pt.size * a
		pos := tilt(pt.pos, PARTICLE_H)
		rl.DrawRectanglePro({pos.x, pos.y, s, s}, {s / 2, s / 2}, pt.rot, rl.Fade(pt.color, a))
	}

	// Placement preview, under the pointer or the finger dragging it: the
	// node, and the wall back to the node it would join.
	if g.placing && g.state == .Playing && pointing {
		v, _ := vertex_near(p)
		pos := vertex_pos(v)
		if anchor, ok := node_anchor(v, p); ok {
			a, b := inset(vertex_pos(anchor), pos, post_inset(anchor), 6)
			draw_wall(a, b, COL_WALL, 0.55)
			draw_node(pos, 0.65)
		} else if in_verts(v) {
			draw_node(pos, 0.25)
			floor_ring(pos, 20, 2, COL_RED)
		}
	}
}
