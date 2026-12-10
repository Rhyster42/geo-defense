package main

import "core:math"
import rl "vendor:raylib"

// Shapes drawn on the tilted board (see tilt in view.odin). Everything takes
// board positions plus a height off the floor, so the same shapes can sit on
// the floor or stand up from it.
//
// The look is neon: see-through faces, bright edges. Faces turned towards the
// viewer are filled, a little brighter on the left as if lit from there;
// edges round the back are drawn faintly, as if seen through the front.

// Most corners a polygon here has.
MAX_SIDES :: 8

Poly :: struct {
	pts: [MAX_SIDES]Vec2,
	n:   int,
}

// Corners of a regular polygon flat on the board, placed the way rl.DrawPoly
// places them: the first at `rot` degrees.
board_poly :: proc(c: Vec2, sides: int, r, rot: f32) -> (p: Poly) {
	assert(sides <= MAX_SIDES)
	p.n = sides
	for i in 0 ..< sides {
		a := (rot + f32(i) * 360 / f32(sides)) * math.RAD_PER_DEG
		p.pts[i] = c + Vec2{math.cos(a), math.sin(a)} * r
	}
	return
}

// The polygon raised h off the floor, in scene positions.
tilt_poly :: proc(p: Poly, h: f32) -> (out: Poly) {
	out.n = p.n
	for i in 0 ..< p.n {out.pts[i] = tilt(p.pts[i], h)}
	return
}

fill_poly :: proc(p: Poly, col: rl.Color) {
	for i in 1 ..< p.n - 1 {fill_triangle(p.pts[0], p.pts[i], p.pts[i + 1], col)}
}

fill_quad :: proc(a, b, c, d: Vec2, col: rl.Color) {
	fill_triangle(a, b, c, col)
	fill_triangle(a, c, d, col)
}

// A thick line with round ends, so lines meeting at a corner join up.
line :: proc(a, b: Vec2, thick: f32, col: rl.Color) {
	rl.DrawLineEx(a, b, thick, col)
	if thick >= 2.5 {
		rl.DrawCircleV(a, thick / 2, col)
		rl.DrawCircleV(b, thick / 2, col)
	}
}

outline_poly :: proc(p: Poly, thick: f32, col: rl.Color) {
	for i in 0 ..< p.n {line(p.pts[i], p.pts[(i + 1) % p.n], thick, col)}
}

// A regular polygon lying on the floor (or h above it).
draw_flat_poly :: proc(c: Vec2, sides: int, r, rot: f32, fill, edge: rl.Color, thick: f32, h: f32 = 0) {
	p := tilt_poly(board_poly(c, sides, r, rot), h)
	fill_poly(p, fill)
	if thick > 0 {outline_poly(p, thick, edge)}
}

ELLIPSE_SEGS :: 40

// A circle lying on the floor, which the tilt turns into an ellipse.
fill_floor_circle :: proc(c: Vec2, r: f32, col: rl.Color, h: f32 = 0) {
	mid := tilt(c, h)
	prev := tilt(c + {r, 0}, h)
	for i in 1 ..= ELLIPSE_SEGS {
		a := f32(i) * math.TAU / ELLIPSE_SEGS
		p := tilt(c + Vec2{math.cos(a), math.sin(a)} * r, h)
		fill_triangle(mid, prev, p, col)
		prev = p
	}
}

floor_ring :: proc(c: Vec2, r, thick: f32, col: rl.Color, h: f32 = 0) {
	prev := tilt(c + {r, 0}, h)
	for i in 1 ..= ELLIPSE_SEGS {
		a := f32(i) * math.TAU / ELLIPSE_SEGS
		p := tilt(c + Vec2{math.cos(a), math.sin(a)} * r, h)
		rl.DrawLineEx(prev, p, thick, col)
		prev = p
	}
}

// Does side i of a polygon round c (from corner i to i+1) face the viewer?
// The viewer is towards the bottom of the board, so those are the sides
// facing down it. Also gives the side's outward direction.
side_faces_viewer :: proc(p: Poly, c: Vec2, i: int) -> (front: bool, out: Vec2) {
	a, b := p.pts[i], p.pts[(i + 1) % p.n]
	out = rl.Vector2Normalize((a + b) / 2 - c)
	return out.y > 0.001, out
}

// How brightly a side facing `out` is filled. Lit from the left.
face_alpha :: proc(out: Vec2) -> f32 {
	return 0.16 + 0.14 * (0.5 - 0.5 * out.x)
}

// An upright prism standing on a regular polygon (see board_poly), from h0
// off the floor up to h1.
draw_prism :: proc(c: Vec2, sides: int, r, rot, h0, h1: f32, col: rl.Color, alpha: f32 = 1, thick: f32 = 2.5) {
	draw_taper(c, sides, r, r, rot, h0, h1, col, alpha, thick)
}

// Like draw_prism, but narrowing (or widening) from radius r0 at the bottom
// to r1 at the top.
draw_taper :: proc(c: Vec2, sides: int, r0, r1, rot, h0, h1: f32, col: rl.Color, alpha: f32 = 1, thick: f32 = 2.5) {
	floor := board_poly(c, sides, r0, rot)
	lo, hi := tilt_poly(floor, h0), tilt_poly(board_poly(c, sides, r1, rot), h1)

	// Edges round the back, seen through the front.
	faint := rl.Fade(col, 0.22 * alpha)
	for i in 0 ..< sides {
		if front, _ := side_faces_viewer(floor, c, i); !front {
			line(lo.pts[i], lo.pts[(i + 1) % sides], 1.5, faint)
		}
		rl.DrawLineEx(lo.pts[i], hi.pts[i], 1.5, faint)
	}

	for i in 0 ..< sides {
		front, out := side_faces_viewer(floor, c, i)
		if !front {continue}
		j := (i + 1) % sides
		fill_quad(lo.pts[i], lo.pts[j], hi.pts[j], hi.pts[i], rl.Fade(col, face_alpha(out) * alpha))
		line(lo.pts[i], lo.pts[j], thick * 0.7, rl.Fade(col, 0.75 * alpha))
		line(lo.pts[i], hi.pts[i], thick * 0.7, rl.Fade(col, 0.9 * alpha))
		line(lo.pts[j], hi.pts[j], thick * 0.7, rl.Fade(col, 0.9 * alpha))
	}

	fill_poly(hi, rl.Fade(col, 0.3 * alpha))
	outline_poly(hi, thick, rl.Fade(col, alpha))
}

// Part of a circle lying h above the floor, from angle a0 to a1 (degrees,
// 0 pointing right, 90 towards the viewer).
floor_arc :: proc(c: Vec2, r, h, a0, a1, thick: f32, col: rl.Color) {
	segs := max(2, int(abs(a1 - a0) / 9))
	prev := tilt(c + Vec2{math.cos(a0 * math.RAD_PER_DEG), math.sin(a0 * math.RAD_PER_DEG)} * r, h)
	for i in 1 ..= segs {
		a := (a0 + (a1 - a0) * f32(i) / f32(segs)) * math.RAD_PER_DEG
		p := tilt(c + Vec2{math.cos(a), math.sin(a)} * r, h)
		rl.DrawLineEx(prev, p, thick, col)
		prev = p
	}
}

// A wireframe dome of radius r sitting on the floor: its outline, a couple
// of rings round it, and a light on top.
draw_dome :: proc(c: Vec2, r: f32, col: rl.Color) {
	fill_floor_circle(c, r, rl.Fade(col, 0.15))
	// Seen from the front, its outline is a half circle standing up.
	mid := tilt(c)
	prev := tilt(c + {r, 0})
	for i in 1 ..= 16 {
		a := f32(i) * math.PI / 16
		p := tilt(c + {math.cos(a) * r, 0}, math.sin(a) * r)
		fill_triangle(mid, prev, p, rl.Fade(col, 0.16))
		line(prev, p, 2.5, col)
		prev = p
	}
	floor_arc(c, r, 0, 0, 180, 2, rl.Fade(col, 0.8))
	for deg in ([]f32{30, 60}) {
		a := deg * math.RAD_PER_DEG
		floor_arc(c, r * math.cos(a), r * math.sin(a), 0, 180, 1.5, rl.Fade(col, 0.6))
	}
}

// An upright see-through sheet along the floor from a to b, from h0 up to h1,
// with a bright top edge: what walls are made of.
draw_sheet :: proc(a, b: Vec2, h0, h1: f32, col: rl.Color, alpha: f32, top_thick: f32) {
	a0, b0, a1, b1 := tilt(a, h0), tilt(b, h0), tilt(a, h1), tilt(b, h1)
	fill_quad(a0, b0, b1, a1, rl.Fade(col, 0.16 * alpha))
	rl.DrawLineEx(a0, b0, 1.5, rl.Fade(col, 0.5 * alpha))
	line(a1, b1, top_thick, rl.Fade(col, alpha))
}

// Where something hovering above the floor casts its shadow.
draw_shadow :: proc(pos: Vec2, r: f32, alpha: f32 = 1) {
	fill_floor_circle(pos, r, {0, 0, 0, u8(120 * alpha)})
}
