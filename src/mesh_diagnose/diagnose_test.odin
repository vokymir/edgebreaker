package mesh_diagnose

import ct "../corner_table"
import "core:math"
import "core:slice"
import "core:testing"

@(test)
test_clean_mesh :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 1, 2}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}},
	)
	defer ct.destroy(&table)

	r := diagnose_mesh(table)
	defer destroy_report(&r)
	testing.expect_value(t, check_mesh(table, false), .None)
	testing.expect_value(t, r.closed, true)
	testing.expect_value(t, r.manifold, true)
	testing.expect_value(t, r.oriented, true)
	testing.expect_value(t, r.border, 0)
	testing.expect_value(t, r.edge_count, 6)
}

@(test)
test_non_finite_vertex :: proc(t: ^testing.T) {
	nan := math.nan_f32()
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {nan, 1, 0}},
		{{0, 1, 2}},
	)
	defer ct.destroy(&table)

	testing.expect_value(t, check_mesh(table, false), .Non_Finite_Vertices)
}

@(test)
test_degenerate_triangle :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {2, 0, 0}, {0, 1, 0}},
		{{0, 1, 2}, {0, 2, 3}},
	)
	defer ct.destroy(&table)

	testing.expect_value(t, check_mesh(table, false), .Degenerate_Triangles)
}

@(test)
test_duplicate_triangle :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}},
		{{0, 1, 2}, {2, 0, 1}},
	)
	defer ct.destroy(&table)

	testing.expect_value(t, check_mesh(table, false), .Duplicate_Triangles)
}

@(test)
test_unreferenced_vertex :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {7, 7, 7}},
		{{0, 1, 2}},
	)
	defer ct.destroy(&table)

	testing.expect_value(t, check_mesh(table, false), .Unreferenced_Vertices)

	r := diagnose_mesh(table)
	defer destroy_report(&r)
	testing.expect_value(t, r.closed, false)
	testing.expect_value(t, len(r.unreferenced_vertices), 1)
}

@(test)
test_non_orientable_pair :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 2, 1}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}},
	)
	defer ct.destroy(&table)

	r := diagnose_mesh(table)
	defer destroy_report(&r)
	testing.expect_value(t, len(r.same_dir_edges) > 0, true)
	testing.expect_value(t, r.oriented, false)
}

@(test)
test_mesh_eq_numbering_and_positions :: proc(t: ^testing.T) {
	a := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 1, 2}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}},
	)
	defer ct.destroy(&a)

	// same mesh, vertices renumbered 0->2, 1->0, 2->3, 3->1
	b := make_table(
		{{1, 0, 0}, {0, 0, 1}, {0, 0, 0}, {0, 1, 0}},
		{{2, 0, 3}, {2, 1, 0}, {2, 3, 1}, {0, 1, 3}},
	)
	defer ct.destroy(&b)

	c := make_table(
		{{0, 0, 0}, {2, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 1, 2}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}},
	)
	defer ct.destroy(&c)

	testing.expect_value(t, mesh_eq(a, b), true)
	testing.expect_value(t, mesh_eq(a, c), false)
}

@(test)
test_same_direction_edge_is_not_border :: proc(t: ^testing.T) {
	// two triangles share (0, 1) with the same winding: the shared edge is an
	// interior edge of a non-orientable surface, not a border edge
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 1, 2}, {0, 1, 3}},
	)
	defer ct.destroy(&table)

	r := diagnose_mesh(table)
	defer destroy_report(&r)
	testing.expect_value(t, r.edge_count, 5)
	testing.expect_value(t, r.border, 4)
	testing.expect_value(t, r.closed, false)
	testing.expect_value(t, len(r.same_dir_edges), 1)
	testing.expect_value(t, r.oriented, false)
}

@(test)
test_closed_non_orientable_surface :: proc(t: ^testing.T) {
	// tetrahedron with one triangle reversed, connected as an undirected
	// surface: closed but not orientable. Fan-based manifold checks assume
	// opposite-direction pairing, so only border/closure are asserted here.
	table := make_table_undirected(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 2, 1}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}},
	)
	defer ct.destroy(&table)

	r := diagnose_mesh(table)
	defer destroy_report(&r)
	testing.expect_value(t, r.edge_count, 6)
	testing.expect_value(t, r.border, 0)
	testing.expect_value(t, r.closed, true)
	testing.expect_value(t, r.oriented, false)
	testing.expect_value(t, r.component_count, 1)
	testing.expect_value(t, r.boundary_loop_count, 0)
	testing.expect_value(t, len(r.same_dir_edges), 3)
}

@(test)
test_same_direction_edge_reported_once :: proc(t: ^testing.T) {
	// three triangles share (0, 1) with the same winding: the edge is listed
	// once in same_dir_edges, not once per extra occurrence
	table := make_table(
		{
			{0, 0, 0},
			{1, 0, 0},
			{0, 1, 0},
			{0, 0, 1},
			{1, 1, 1},
		},
		{{0, 1, 2}, {0, 1, 3}, {0, 1, 4}},
	)
	defer ct.destroy(&table)

	r := diagnose_mesh(table)
	defer destroy_report(&r)
	testing.expect_value(t, r.edge_count, 7)
	testing.expect_value(t, r.border, 6)
	testing.expect_value(t, len(r.same_dir_edges), 1)
	testing.expect_value(t, len(r.nonmanifold_edges), 1)
	testing.expect_value(t, r.oriented, false)
}

// minimal topology build, mirrors corner_table's OBJ loader; tests stay
// independent of on-disk fixtures
make_table :: proc(pos: [][3]f32, tris: [][3]u32) -> ct.Corner_Table {
	t: ct.Corner_Table
	ct.init(&t)
	for p in pos {append(&t.pos, p)}
	for tri in tris {
		append(&t.c2v, ct.Vertex(tri[0]), ct.Vertex(tri[1]), ct.Vertex(tri[2]))
	}

	resize(&t.op, len(t.c2v))
	slice.fill(t.op[:], ct.INVALID_CORNER)
	resize(&t.v2c, len(t.pos))
	slice.fill(t.v2c[:], ct.INVALID_CORNER)

	Edge :: struct {a, b: ct.Vertex}
	edges := make(map[Edge]ct.Corner)
	defer delete(edges)
	for c in 0 ..< ct.Corner(len(t.c2v)) {
		v := t.c2v[c]
		a, b := t.c2v[ct.next(c)], t.c2v[ct.prev(c)]
		t.v2c[v] = c

		if other, ok := edges[Edge{a, b}]; ok {
			t.op[c] = other
			t.op[other] = c
			delete_key(&edges, Edge{a, b})
		} else {
			edges[Edge{b, a}] = c
		}
	}
	return t
}

// like make_table, but pairs opposite edges regardless of direction; only
// meaningful when every edge has exactly two incident corners
make_table_undirected :: proc(pos: [][3]f32, tris: [][3]u32) -> ct.Corner_Table {
	t := make_table(pos, tris)
	slice.fill(t.op[:], ct.INVALID_CORNER)

	Edge :: struct {a, b: ct.Vertex}
	edges := make(map[Edge]ct.Corner)
	defer delete(edges)
	for c in 0 ..< ct.Corner(len(t.c2v)) {
		a, b := t.c2v[ct.next(c)], t.c2v[ct.prev(c)]
		lo, hi := a, b
		if lo > hi {lo, hi = hi, lo}
		key := Edge{lo, hi}
		if other, ok := edges[key]; ok {
			t.op[c] = other
			t.op[other] = c
			delete_key(&edges, key)
		} else {
			edges[key] = c
		}
	}
	return t
}
