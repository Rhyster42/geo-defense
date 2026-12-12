package main

import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"

// Landmarks (landmarks.odin): a floor for each kind, a low rim round the
// outline where it's walled, posts on the corners like the base's, and for
// mountains and forests, peaks and trees standing in their triangles.

// Height of the rim round a landmark's outline: low, since it's ground
// rather than something built.
LANDMARK_RIM_H :: 4
LAKE_RIM_H :: 2

landmark_color :: proc(k: Landmark_Kind) -> rl.Color {
	switch k {
	case .Mountain: return COL_MOUNTAIN
	case .Lake:     return COL_LAKE
	case .Forest:   return COL_FOREST
	}
	return rl.WHITE
}

// A number from 0 to 1 that stays the same for a cell, so each peak and tree
// keeps its own size from frame to frame.
cell_noise :: proc(c: Cell, salt: int = 0) -> f32 {
	h := u32(c.x * 73856093) ~ u32(c.y * 19349663) ~ u32((c.z + 2 * salt) * 83492791)
	h = (h ~ (h >> 13)) * 1274126177
	return f32(h % 1000) / 1000
}

// Corners of a cell, pulled towards its middle by `shrink` (1 leaves them).
cell_pts :: proc(c: Cell, shrink: f32 = 1) -> (pts: [3]Vec2) {
	mid := cell_center(c)
	for v, i in cell_verts(c) {pts[i] = mid + (vertex_pos(v) - mid) * shrink}
	return
}

// What lies flat on the floor: tinted ground, and for lakes, water with
// ripples drifting across it and a bright shoreline.
draw_landmark_floor :: proc(l: ^Landmark) {
	col := landmark_color(l.kind)
	for c in landmark_cells(l) {
		p := cell_pts(c)
		a, b, d := tilt(p[0]), tilt(p[1]), tilt(p[2])
		switch l.kind {
		case .Lake:
			// Solid enough to hide the grid under it.
			fill_triangle(a, b, d, rl.ColorLerp(COL_BG, col, 0.28))
			draw_ripples(c, col)
		case .Mountain:
			fill_triangle(a, b, d, rl.Fade(col, 0.10))
		case .Forest:
			fill_triangle(a, b, d, rl.Fade(col, 0.14))
		}
	}
	if l.kind == .Lake {
		for c in landmark_cells(l) {
			for s in cell_sides(c) {
				if !is_landmark_side(s.a, s.b) {continue}
				line(tilt(vertex_pos(s.a)), tilt(vertex_pos(s.b)), 5, rl.Fade(col, 0.18))
			}
		}
	}
}

// Two short ripples in a lake triangle, each drifting sideways and fading in
// and out on its own beat.
draw_ripples :: proc(c: Cell, col: rl.Color) {
	mid := cell_center(c)
	// Towards the triangle's flat edge, where it's widest.
	flat := c.z == 0 ? f32(-1) : f32(1)
	for k in 0 ..< 2 {
		seed := cell_noise(c, k)
		t := math.mod(g.time * 0.35 + seed * 3, 1)
		a := math.sin(t * math.PI)
		pos := mid + Vec2{(t - 0.5) * 10 + (seed - 0.5) * 8, flat * (k == 0 ? 6 : -3)}
		w := 5 + 3 * seed
		rl.DrawLineEx(tilt(pos - {w, 0}), tilt(pos + {w, 0}), 1.5, rl.Fade(rl.ColorLerp(col, rl.WHITE, 0.4), 0.55 * a))
	}
}

// A mountain peak on one triangle, centred on pos: a solid pyramid, so it
// hides what's behind it, with a snowcap. Its foot points down for a cell
// pointing down (z = 0), up for one pointing up. A little wider than its
// triangle, so the peaks of a range run into each other.
draw_peak :: proc(pos: Vec2, z: int, h: f32) {
	R :: STEP * 1.0
	SNOW :: 0.62 // how far up the snowline is
	foot := board_poly(pos, 3, R, f32(z == 0 ? 90 : -90))
	pts := tilt_poly(foot, 0)
	top := tilt(pos, h)
	// The faces round the back first, then the ones facing the viewer, lit
	// from the left like everything else.
	for pass in 0 ..< 2 {
		for i in 0 ..< 3 {
			front, out := side_faces_viewer(foot, pos, i)
			if front != (pass == 1) {continue}
			a, b := pts.pts[i], pts.pts[(i + 1) % 3]
			light := front ? 0.5 - 0.5 * out.x : 0
			fill_triangle(a, b, top, rl.ColorLerp(COL_BG, COL_MOUNTAIN, 0.14 + 0.16 * light))
			sa, sb := linalg.lerp(a, top, f32(SNOW)), linalg.lerp(b, top, f32(SNOW))
			fill_triangle(sa, sb, top, rl.ColorLerp(COL_BG, COL_SNOW, 0.35 + 0.35 * light))
			if front {
				line(a, b, 1.5, rl.Fade(COL_MOUNTAIN, 0.7))
				rl.DrawLineEx(sa, sb, 1.5, rl.Fade(COL_SNOW, 0.9))
			}
		}
	}
	// The ridges up to the summit.
	for i in 0 ..< 3 {
		mid := linalg.lerp(pts.pts[i], top, f32(SNOW))
		line(pts.pts[i], mid, 2, COL_MOUNTAIN)
		line(mid, top, 2, COL_SNOW)
	}
}

// How tall a mountain's peak in cell k of its triangles is. A range rises
// towards its middle; each peak varies a little.
peak_height :: proc(l: ^Landmark, k: int) -> f32 {
	mid := f32(l.size - 1) / 2
	centre := mid > 0 ? 1 - abs(f32(k) - mid) / (mid + 1) : 1
	return 34 + 22 * centre + 10 * cell_noise(l.cells[k])
}

// Where a forest triangle's trees stand: one towards each corner.
tree_spots :: proc(c: Cell) -> (out: [3]Vec2) {
	return cell_pts(c, 0.42)
}

tree_height :: proc(c: Cell, k: int) -> f32 {
	return 17 + 9 * cell_noise(c, k + 3)
}

// A pine: a trunk and two tiers of needles.
draw_tree :: proc(pos: Vec2, h: f32) {
	col := COL_FOREST
	line(tilt(pos), tilt(pos, h * 0.25), 2, rl.ColorLerp(col, COL_BG, 0.3))
	draw_taper(pos, 6, 9, 4, 0, h * 0.2, h * 0.6, col, 1, 1.5)
	draw_taper(pos, 6, 7, 0.5, 0, h * 0.5, h, col, 1, 1.5)
}

// Everything a landmark has standing up, for draw_world to sort in with the
// rest: the rim along its outline, its corner posts, and its peaks or trees.
add_landmark_things :: proc(things: ^[dynamic]Thing, li: int) {
	l := &g.landmarks[li]
	col := landmark_color(l.kind)
	for v in all_verts {
		if landmark_corner_of(v) != li || built_tower_at(v) {continue}
		append(things, Thing{depth = vertex_pos(v).y, kind = .Post, a = vertex_pos(v), col = col})
	}
	for c, k in landmark_cells(l) {
		for s in cell_sides(c) {
			if !is_landmark_side(s.a, s.b) {continue}
			a, b := inset(vertex_pos(s.a), vertex_pos(s.b), post_inset(s.a), post_inset(s.b))
			append(things, Thing{depth = (a.y + b.y) / 2, kind = .Landmark_Side, a = a, b = b, col = col, h = l.kind == .Lake ? LAKE_RIM_H : LANDMARK_RIM_H})
		}
		switch l.kind {
		case .Mountain:
			pos := cell_center(c)
			append(things, Thing{depth = pos.y, kind = .Peak, a = pos, i = c.z, h = peak_height(l, k)})
		case .Forest:
			for pos, t in tree_spots(c) {
				append(things, Thing{depth = pos.y, kind = .Tree, a = pos, h = tree_height(c, t)})
			}
		case .Lake:
		}
	}
}
