package main

// A sector is a triangle walled in on all three sides, by solid walls or the
// base's own walled sides. Gates leave it open, and so does the base's door.
// Enemies can't get into one, and nothing else happens there yet: sectors are
// where buildings that give bonuses might go later.

is_sector :: proc(c: Cell) -> bool {
	for s in g.sectors {
		if s == c {return true}
	}
	return false
}

// Works out the sectors from the blocked edges, which recompute_flow has just
// filled in: those are exactly the solid walls and the base's walled sides.
// New ones light up.
find_sectors :: proc() {
	old := make([dynamic]Cell, context.temp_allocator)
	append(&old, ..g.sectors[:])
	clear(&g.sectors)
	for c in all_cells {
		if is_base_cell(c) {continue}
		closed := true
		for s in cell_sides(c) {
			if !edge_blocked(s.a, s.b) {
				closed = false
				break
			}
		}
		if !closed {continue}
		append(&g.sectors, c)
		was := false
		for o in old {
			if o == c {was = true}
		}
		if !was {burst(cell_center(c), COL_SECTOR, 18, 150)}
	}
}

// A sector's two buildings: a short one and a tall one side by side along its
// flat edge, which every triangle has, so they never stand in front of each
// other. Which one is tall alternates across the board.
Sector_Building :: struct {
	pos: Vec2,
	h:   f32,
}

sector_buildings :: proc(c: Cell) -> [2]Sector_Building {
	vs := cell_verts(c)
	// The corners at the ends of the flat edge: along the top of a triangle
	// pointing down, along the bottom of one pointing up.
	l, r := vs[0], vs[1]
	if c.z == 1 {l, r = vs[1], vs[2]}
	mid := cell_center(c)
	SPREAD :: 0.32
	lp := mid + (vertex_pos(l) - mid) * SPREAD
	rp := mid + (vertex_pos(r) - mid) * SPREAD
	tall, short := f32(26), f32(16)
	if (c.x + c.y + c.z) % 2 == 0 {
		return {{lp, tall}, {rp, short}}
	}
	return {{lp, short}, {rp, tall}}
}
