package mesh_diagnose

import ct "../corner_table"

// first failing check
Mesh_Error :: enum {
	None,
	Non_Finite_Vertices,
	Degenerate_Triangles,
	Duplicate_Triangles,
	Non_Manifold_Edges,
	Non_Manifold_Vertices,
	Non_Orientable,
	Unreferenced_Vertices,
}

@(private)
MESH_ERROR_MESSAGES := [Mesh_Error]string {
	.None                    = "",
	.Non_Finite_Vertices     = "Mesh contains non-finite vertices.",
	.Degenerate_Triangles    = "Mesh contains degenerate triangles.",
	.Duplicate_Triangles     = "Mesh contains duplicate triangles.",
	.Non_Manifold_Edges      = "Mesh contains non-manifold edges.",
	.Non_Manifold_Vertices   = "Mesh contains non-manifold vertices.",
	.Non_Orientable          = "Mesh contains non-orientable faces.",
	.Unreferenced_Vertices   = "Mesh contains unreferenced vertices.",
}

// report is printed only on failure, always destroyed
check_mesh :: proc(
	t: ct.Corner_Table,
	print_report_on_fail := true,
	allocator := context.allocator,
	loc := #caller_location,
) -> Mesh_Error {
	r := diagnose_mesh(t, allocator, loc)
	defer destroy_report(&r, loc)

	err: Mesh_Error
	switch {
	case len(r.non_finite_vertices) != 0:
		err = .Non_Finite_Vertices
	case len(r.degenerate_triangles) != 0:
		err = .Degenerate_Triangles
	case len(r.duplicate_triangles) != 0:
		err = .Duplicate_Triangles
	case len(r.nonmanifold_edges) != 0:
		err = .Non_Manifold_Edges
	case len(r.nonmanifold_vertices) != 0:
		err = .Non_Manifold_Vertices
	case len(r.same_dir_edges) != 0:
		err = .Non_Orientable
	case len(r.unreferenced_vertices) != 0:
		err = .Unreferenced_Vertices
	}

	if err != .None && print_report_on_fail {print_report(r)}
	return err
}

@(disabled = ODIN_DISABLE_ASSERT)
assert_mesh :: proc(t: ct.Corner_Table, allocator := context.allocator, loc := #caller_location) {
	err := check_mesh(t, true, allocator, loc)
	if err != .None {
		assert(false, MESH_ERROR_MESSAGES[err], loc)
	}
}

// false => definitely different, true => may be the same
// topology + quantized positions: uses diagnose_mesh, ignores vertex numbering
Mesh_Difference :: enum u8 {
	None,
	Vertex_Count,
	Triangle_Count,
	Edge_Count,
	Border,
	Component_Count,
	Boundary_Loop_Count,
	Closed,
	Manifold,
	Oriented,
	Non_Finite_Vertices,
	Degenerate_Triangles,
	Duplicate_Triangles,
	Non_Manifold_Edges,
	Same_Direction_Edges,
	Unreferenced_Vertices,
	Rank_Histogram,
	Topology_Signature,
	Geometry_Signature,
}

// First invariant that differs between `a` and `b`, or `.None` when mesh_eq
// would return true. Mirrors mesh_eq's comparison order exactly.
mesh_diff :: proc(
	a, b: ct.Corner_Table,
	allocator := context.allocator,
	loc := #caller_location,
) -> Mesh_Difference {
	ra := diagnose_mesh(a, allocator, loc)
	defer destroy_report(&ra, loc)
	rb := diagnose_mesh(b, allocator, loc)
	defer destroy_report(&rb, loc)

	if ra.vertex_count != rb.vertex_count {return .Vertex_Count}
	if ra.triangle_count != rb.triangle_count {return .Triangle_Count}
	if ra.edge_count != rb.edge_count {return .Edge_Count}
	if ra.border != rb.border {return .Border}
	if ra.component_count != rb.component_count {return .Component_Count}
	if ra.boundary_loop_count != rb.boundary_loop_count {return .Boundary_Loop_Count}
	if ra.closed != rb.closed {return .Closed}
	if ra.manifold != rb.manifold {return .Manifold}
	if ra.oriented != rb.oriented {return .Oriented}
	if len(ra.non_finite_vertices) != len(rb.non_finite_vertices) {return .Non_Finite_Vertices}
	if len(ra.degenerate_triangles) != len(rb.degenerate_triangles) {return .Degenerate_Triangles}
	if len(ra.duplicate_triangles) != len(rb.duplicate_triangles) {return .Duplicate_Triangles}
	if len(ra.nonmanifold_edges) != len(rb.nonmanifold_edges) {return .Non_Manifold_Edges}
	if len(ra.same_dir_edges) != len(rb.same_dir_edges) {return .Same_Direction_Edges}
	if len(ra.unreferenced_vertices) != len(rb.unreferenced_vertices) {return .Unreferenced_Vertices}
	// nonmanifold_vertices skipped: fan start depends on numbering

	if len(ra.rank_hist) != len(rb.rank_hist) {return .Rank_Histogram}
	for k, n in ra.rank_hist {
		if m, ok := rb.rank_hist[k]; !ok || m != n {return .Rank_Histogram}
	}

	if ra.signature != rb.signature {return .Topology_Signature}
	if ra.geometry_signature != rb.geometry_signature {return .Geometry_Signature}
	return .None
}

mesh_eq :: proc(
	a, b: ct.Corner_Table,
	allocator := context.allocator,
	loc := #caller_location,
) -> bool {
	return mesh_diff(a, b, allocator, loc) == .None
}
