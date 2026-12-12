package main

import rl "vendor:raylib"

// A sector is a triangle walled in on all three sides, by solid walls or the
// base's own walled sides. Gates leave it open, and so does the base's door.
// Enemies can't get into one.
//
// A sector can take a solar panel, which makes energy at the end of each
// wave survived. Whatever breaks the sector open sells its panel.

is_sector :: proc(c: Cell) -> bool {
	for s in g.sectors {
		if s == c {return true}
	}
	return false
}

// Works out the sectors from the blocked edges, which recompute_flow has just
// filled in: those are exactly the solid walls and the base's walled sides.
// New ones light up, and panels in ones that are gone are sold.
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
	if c, ok := g.sector_sel.?; ok && !is_sector(c) {g.sector_sel = nil}
	for i := len(g.panels) - 1; i >= 0; i -= 1 {
		p := g.panels[i]
		if is_sector(p) {continue}
		g.energy += panel_refund()
		burst(panel_pos(p), COL_ENERGY, 10, 140)
		ordered_remove(&g.panels, i)
	}
}

has_panel :: proc(c: Cell) -> bool {
	for p in g.panels {
		if p == c {return true}
	}
	return false
}

panel_refund :: proc() -> int {
	return int(f32(PANEL_COST) * SELL_REFUND)
}

// Panels only go in between waves, like everything else that's built.
can_buy_panel :: proc(c: Cell) -> bool {
	return !g.wave_active && is_sector(c) && !has_panel(c) && g.energy >= PANEL_COST
}

buy_panel :: proc(c: Cell) -> bool {
	if !can_buy_panel(c) {return false}
	g.energy -= PANEL_COST
	append(&g.panels, c)
	burst(panel_pos(c), COL_ENERGY, 12, 160)
	return true
}

can_sell_panel :: proc(c: Cell) -> bool {
	return !g.wave_active && has_panel(c)
}

sell_panel :: proc(c: Cell) -> bool {
	if !can_sell_panel(c) {return false}
	for p, i in g.panels {
		if p == c {
			ordered_remove(&g.panels, i)
			break
		}
	}
	g.energy += panel_refund()
	burst(panel_pos(c), COL_ENERGY, 10, 140)
	return true
}

// End of a wave survived: every panel makes its energy.
pay_panels :: proc() {
	for p in g.panels {
		g.energy += PANEL_ENERGY
		burst(panel_pos(p), COL_ENERGY, 8, 100)
	}
}

// How many panels would be sold, their sectors broken open, if the node at
// `gone` came off with its walls, or wall `open` came down or became a gate.
// Pass nil or -1 to leave either out.
panels_lost :: proc(gone: Maybe([2]int), open := -1) -> int {
	v, has_gone := gone.?
	da, db := base_side(g.base_door)
	lost := 0
	for p in g.panels {
		for s in cell_sides(p) {
			solid := false
			if is_base_side(s.a, s.b) {
				door := (s.a == da && s.b == db) || (s.a == db && s.b == da)
				solid = !door
			} else if i := wall_index(s.a, s.b); i >= 0 {
				w := g.walls[i]
				solid = !w.gate && i != open && !(has_gone && (w.a == v || w.b == v))
			}
			if !solid {
				lost += 1
				break
			}
		}
	}
	return lost
}

// The sector under the given board position.
sector_under :: proc(p: Vec2) -> (c: Cell, ok: bool) {
	for s in g.sectors {
		vs := cell_verts(s)
		if rl.CheckCollisionPointTriangle(p, vertex_pos(vs[0]), vertex_pos(vs[1]), vertex_pos(vs[2])) {
			return s, true
		}
	}
	return
}

// Where a sector's panel stands: towards the corner its buildings leave
// free, the one off its flat edge.
panel_pos :: proc(c: Cell) -> Vec2 {
	vs := cell_verts(c)
	free := c.z == 0 ? vs[2] : vs[0]
	mid := cell_center(c)
	return mid + (vertex_pos(free) - mid) * 0.15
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
