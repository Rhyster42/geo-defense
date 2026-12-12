package main

import "core:math/rand"

// Landmarks are natural features rolled onto each new map: 1 to 3 of them,
// each a joined-up group of 2 to 6 triangles.
//
//   2-3 triangles: a mountain or a lake
//   4-5 triangles: a mountain range (a winding chain of peaks) or a forest
//   6 triangles:   a lake, the full hexagon round one vertex
//
// Enemies can't get into one: its outline is walled, like the base's sides.
// Every corner on its outline is a power node it comes with, like the base's
// corners, so the player can build off it without reaching it from the base
// first. Their sides count towards sectors, and none of it can be removed.
//
// For now every kind plays the same and only looks different.

Landmark_Kind :: enum {
	Mountain,
	Lake,
	Forest,
}

LANDMARK_MIN :: 2
LANDMARK_MAX :: 6
LANDMARKS_MIN :: 1
LANDMARKS_MAX :: 3

Landmark :: struct {
	kind:  Landmark_Kind,
	cells: [LANDMARK_MAX]Cell,
	size:  int,
}

landmark_cells :: proc(l: ^Landmark) -> []Cell {
	return l.cells[:l.size]
}

// The six cells round vertex v, some of them maybe off the board.
vert_cells :: proc "contextless" (v: [2]int) -> [6]Cell {
	q, r := v.x, v.y
	return {{q, r, 0}, {q - 1, r, 0}, {q, r - 1, 0}, {q - 1, r, 1}, {q, r - 1, 1}, {q - 1, r - 1, 1}}
}

// Which landmark cell c is in, or -1.
landmark_of :: proc(c: Cell) -> int {
	for &l, i in g.landmarks {
		for lc in landmark_cells(&l) {
			if lc == c {return i}
		}
	}
	return -1
}

is_landmark_cell :: proc(c: Cell) -> bool {
	return landmark_of(c) >= 0
}

// Is v a corner of any landmark triangle, on its outline or inside it?
touches_landmark :: proc(v: [2]int) -> bool {
	for c in vert_cells(v) {
		if is_landmark_cell(c) {return true}
	}
	return false
}

// Which landmark has v on its outline, or -1. The middle of the hexagon is
// inside it, so it isn't on the outline and isn't a node.
landmark_corner_of :: proc(v: [2]int) -> int {
	found := -1
	open := false
	for c in vert_cells(v) {
		if i := landmark_of(c); i >= 0 {found = i} else {open = true}
	}
	return open ? found : -1
}

is_landmark_corner :: proc(v: [2]int) -> bool {
	return landmark_corner_of(v) >= 0
}

// Is the edge between neighbouring vertices a and b on a landmark's outline:
// landmark on one side, open board on the other?
is_landmark_side :: proc(a, b: [2]int) -> bool {
	cs := edge_cells(a, b)
	return is_landmark_cell(cs[0]) != is_landmark_cell(cs[1])
}

// Is it on a landmark at all: its outline or inside it?
in_landmark_edge :: proc(a, b: [2]int) -> bool {
	cs := edge_cells(a, b)
	return is_landmark_cell(cs[0]) || is_landmark_cell(cs[1])
}

// Rolls the map's landmarks: off the border, clear of the base, and with
// room to walk between them. That always leaves enemies a way round, since
// none of them touch each other, the border or the base.
roll_landmarks :: proc() {
	clear(&g.landmarks)
	want := LANDMARKS_MIN + rand.int_max(LANDMARKS_MAX - LANDMARKS_MIN + 1)
	for _ in 0 ..< 200 {
		if len(g.landmarks) >= want {break}
		l := roll_landmark()
		if landmark_fits(&l) {append(&g.landmarks, l)}
	}
}

// One landmark somewhere on the board, which may not fit there (see
// landmark_fits).
roll_landmark :: proc() -> (l: Landmark) {
	size := LANDMARK_MIN + rand.int_max(LANDMARK_MAX - LANDMARK_MIN + 1)
	switch size {
	case 6:
		l.kind = .Lake
		v := all_verts[rand.int_max(VERT_COUNT)]
		l.cells = vert_cells(v)
		l.size = 6
		return
	case 4, 5:
		l.kind = rand.int_max(2) == 0 ? .Mountain : .Forest
	case:
		l.kind = rand.int_max(2) == 0 ? .Mountain : .Lake
	}
	l.cells[0] = all_cells[rand.int_max(CELL_COUNT)]
	l.size = 1
	// A range winds along, each peak next to the last. Everything else
	// grows as a clump, each triangle next to any of the others.
	chain := l.kind == .Mountain
	for l.size < size {
		opts: [3 * LANDMARK_MAX]Cell
		n := 0
		from := chain ? l.cells[l.size - 1 : l.size] : l.cells[:l.size]
		for c in from {
			for s in cell_sides(c) {
				if !in_grid(s.next) || cell_in(l.cells[:l.size], s.next) || cell_in(opts[:n], s.next) {continue}
				opts[n] = s.next
				n += 1
			}
		}
		// Boxed in: it won't fit here anyway.
		if n == 0 {return}
		l.cells[l.size] = opts[rand.int_max(n)]
		l.size += 1
	}
	return
}

@(private = "file")
cell_in :: proc(cs: []Cell, c: Cell) -> bool {
	for x in cs {
		if x == c {return true}
	}
	return false
}

// Can landmark l go on the board as it stands?
landmark_fits :: proc(l: ^Landmark) -> bool {
	if l.size < LANDMARK_MIN {return false}
	for c in landmark_cells(l) {
		if !in_grid(c) {return false}
		for v in cell_verts(c) {
			// A ring in from the border, so it never touches the entrance
			// or closes off a corner of the board.
			if border_dist(v) < 1 {return false}
			// The base's corners are 1 away and the ring round them 2,
			// which stays open so enemies can get round to the door.
			if hex_dist(v - g.base) < 3 {return false}
			// A vertex clear of every other landmark, so there's always a
			// way between them.
			for &o in g.landmarks {
				for oc in landmark_cells(&o) {
					for ov in cell_verts(oc) {
						if hex_dist(v - ov) < 2 {return false}
					}
				}
			}
		}
	}
	return true
}
