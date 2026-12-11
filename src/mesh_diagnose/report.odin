package mesh_diagnose

import ct "../corner_table"
import "base:runtime"
import "core:fmt"
import "core:slice"

Mesh_Report :: struct {
	// problems
	non_finite_vertices:    [dynamic]ct.Vertex,
	degenerate_triangles:  [dynamic]ct.Triangle,
	duplicate_triangles:   [dynamic]ct.Triangle,
	same_dir_edges:        [dynamic]Mesh_Report_Edge,
	nonmanifold_edges:     [dynamic]Mesh_Report_Edge,
	nonmanifold_vertices:  [dynamic]Mesh_Report_Vertex,
	unreferenced_vertices: [dynamic]Mesh_Report_Vertex,
	border:                int,

	closed:   bool,
	manifold: bool,
	oriented: bool,

	// numbering-independent invariants (used by mesh_eq)
	vertex_count:        int,
	triangle_count:      int,
	edge_count:          int,
	component_count:     int,
	boundary_loop_count: int,
	rank_hist:           map[Vertex_Rank]int,
	signature:           u64,
	geometry_signature:  u64, // quantized positions, sorted before hashing
}

Mesh_Report_Edge :: struct {
	a, b: ct.Vertex,
}

Mesh_Report_Vertex :: struct {
	v:          ct.Vertex,
	neighs:     int, // corners in the fan
	boundaries: int, // boundary edges at v
}

Vertex_Rank :: struct {
	valence: int,
	border:  bool,
}

@(private)
init_report :: proc(
	t: ct.Corner_Table,
	allocator: runtime.Allocator,
	loc: runtime.Source_Code_Location,
) -> Mesh_Report {
	return {
		non_finite_vertices = make([dynamic]ct.Vertex, allocator, loc),
		degenerate_triangles = make([dynamic]ct.Triangle, allocator, loc),
		duplicate_triangles = make([dynamic]ct.Triangle, allocator, loc),
		same_dir_edges = make([dynamic]Mesh_Report_Edge, allocator, loc),
		nonmanifold_edges = make([dynamic]Mesh_Report_Edge, allocator, loc),
		nonmanifold_vertices = make([dynamic]Mesh_Report_Vertex, allocator, loc),
		unreferenced_vertices = make([dynamic]Mesh_Report_Vertex, allocator, loc),
		rank_hist = make(map[Vertex_Rank]int, allocator, loc),
		vertex_count = len(t.pos),
		triangle_count = len(t.c2v) / 3,
	}
}


destroy_report :: proc(r: ^Mesh_Report, loc := #caller_location) {
	delete(r.non_finite_vertices, loc)
	delete(r.degenerate_triangles, loc)
	delete(r.duplicate_triangles, loc)
	delete(r.same_dir_edges, loc)
	delete(r.nonmanifold_edges, loc)
	delete(r.nonmanifold_vertices, loc)
	delete(r.unreferenced_vertices, loc)
	delete(r.rank_hist, loc)
	r^ = {}
}

print_report :: proc(r: Mesh_Report) {
	fmt.printfln("---- mesh report ----")
	fmt.printfln(
		"vertices: %v, triangles: %v, edges: %v",
		r.vertex_count,
		r.triangle_count,
		r.edge_count,
	)
	referenced := r.vertex_count - len(r.unreferenced_vertices)
	fmt.printfln(
		"euler characteristic (V - E + F): %v",
		referenced - r.edge_count + r.triangle_count,
	)
	fmt.printfln("components: %v, boundary loops: %v", r.component_count, r.boundary_loop_count)
	fmt.printfln("border edges: %v, closed=%v manifold=%v oriented=%v", r.border, r.closed, r.manifold, r.oriented)
	fmt.printfln("signature: %016x, geometry signature: %016x", r.signature, r.geometry_signature)

	fmt.printfln("vertex ranks (valence, border -> count):")
	keys := make([dynamic]Vertex_Rank, context.temp_allocator)
	defer delete(keys)
	for k in r.rank_hist {append(&keys, k)}
	slice.sort_by(keys[:], proc(a, b: Vertex_Rank) -> bool {
		if a.border != b.border {return !a.border}
		return a.valence < b.valence
	})
	for k in keys {
		fmt.printfln("  valence=%v border=%v -> %v", k.valence, k.border, r.rank_hist[k])
	}

	fmt.printfln("non-finite vertices (%v):", len(r.non_finite_vertices))
	for v in r.non_finite_vertices {fmt.printfln("  %v", v)}
	fmt.printfln("degenerate triangles (%v):", len(r.degenerate_triangles))
	for tri in r.degenerate_triangles {fmt.printfln("  %v", tri)}
	fmt.printfln("duplicate triangles (%v):", len(r.duplicate_triangles))
	for tri in r.duplicate_triangles {fmt.printfln("  %v", tri)}

	fmt.printfln("non-manifold edges (%v):", len(r.nonmanifold_edges))
	for e in r.nonmanifold_edges {fmt.printfln("  %v -- %v", e.a, e.b)}

	fmt.printfln("non-manifold vertices (%v):", len(r.nonmanifold_vertices))
	for v in r.nonmanifold_vertices {
		fmt.printfln(
			"  v=%v  incident triangles=%v  border edges from v=%v",
			v.v,
			v.neighs,
			v.boundaries,
		)
	}

	fmt.printfln("edges used in the same direction (%v):", len(r.same_dir_edges))
	for e in r.same_dir_edges {fmt.printfln("  %v -> %v", e.a, e.b)}

	fmt.printfln("unreferenced vertices (%v):", len(r.unreferenced_vertices))
	for v in r.unreferenced_vertices {fmt.printfln("  %v", v.v)}
	fmt.printfln("---------------------")
}
