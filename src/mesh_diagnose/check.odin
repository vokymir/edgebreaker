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
mesh_eq :: proc(
	a, b: ct.Corner_Table,
	allocator := context.allocator,
	loc := #caller_location,
) -> bool {
	ra := diagnose_mesh(a, allocator, loc)
	defer destroy_report(&ra, loc)
	rb := diagnose_mesh(b, allocator, loc)
	defer destroy_report(&rb, loc)

	if ra.vertex_count != rb.vertex_count {return false}
	if ra.triangle_count != rb.triangle_count {return false}
	if ra.edge_count != rb.edge_count {return false}
	if ra.border != rb.border {return false}
	if ra.component_count != rb.component_count {return false}
	if ra.boundary_loop_count != rb.boundary_loop_count {return false}
	if ra.closed != rb.closed {return false}
	if ra.manifold != rb.manifold {return false}
	if ra.oriented != rb.oriented {return false}
	if len(ra.non_finite_vertices) != len(rb.non_finite_vertices) {return false}
	if len(ra.degenerate_triangles) != len(rb.degenerate_triangles) {return false}
	if len(ra.duplicate_triangles) != len(rb.duplicate_triangles) {return false}
	if len(ra.nonmanifold_edges) != len(rb.nonmanifold_edges) {return false}
	if len(ra.same_dir_edges) != len(rb.same_dir_edges) {return false}
	if len(ra.unreferenced_vertices) != len(rb.unreferenced_vertices) {return false}
	// nonmanifold_vertices skipped: fan start depends on numbering

	if len(ra.rank_hist) != len(rb.rank_hist) {return false}
	for k, n in ra.rank_hist {
		if m, ok := rb.rank_hist[k]; !ok || m != n {return false}
	}

	return ra.signature == rb.signature && ra.geometry_signature == rb.geometry_signature
}
