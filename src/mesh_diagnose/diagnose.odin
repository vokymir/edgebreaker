package mesh_diagnose

import ct "../corner_table"
import "base:runtime"
import "core:hash"
import "core:mem"

@(private)
WL_ROUNDS :: 3

// scratch data shared by the analysis steps
@(private)
Work :: struct {
	edges_count:    map[Mesh_Report_Edge]int,
	incident_count: []int,
	on_border:      []bool,
	comp_uf:        []int,
	loop_uf:        []int,
	color:          []u64,
}

diagnose_mesh :: proc(
	t: ct.Corner_Table,
	allocator := context.allocator,
	loc := #caller_location,
) -> (
	r: Mesh_Report,
) {
	n_verts := len(t.pos)

	w := init_work(n_verts, allocator, loc)
	defer destroy_work(&w, allocator, loc)

	r = init_report(t, allocator, loc)

	count_corners(t, &r, &w, loc)
	analyse_edges(&r, &w)
	collect_vertex_stats(&r, &w)
	check_vertex_fans(t, &r, &w, allocator, loc)
	compute_signature(t, &r, &w)

	return r
}

@(private)
init_work :: proc(
	n_verts: int,
	allocator: runtime.Allocator,
	loc: runtime.Source_Code_Location,
) -> Work {
	w := Work {
		edges_count    = make(map[Mesh_Report_Edge]int, allocator, loc),
		incident_count = make([]int, n_verts, allocator, loc),
		on_border      = make([]bool, n_verts, allocator, loc),
		comp_uf        = make([]int, n_verts, allocator, loc),
		loop_uf        = make([]int, n_verts, allocator, loc),
		color          = make([]u64, n_verts, allocator, loc),
	}
	for i in 0 ..< n_verts {
		w.comp_uf[i] = i
		w.loop_uf[i] = i
	}
	return w
}

@(private)
destroy_work :: proc(w: ^Work, allocator: runtime.Allocator, loc: runtime.Source_Code_Location) {
	delete(w.edges_count, loc)
	delete(w.incident_count, allocator, loc)
	delete(w.on_border, allocator, loc)
	delete(w.comp_uf, allocator, loc)
	delete(w.loop_uf, allocator, loc)
	delete(w.color, allocator, loc)
}

// oriented edge counts, corners per vertex, connected components
@(private)
count_corners :: proc(
	t: ct.Corner_Table,
	r: ^Mesh_Report,
	w: ^Work,
	loc: runtime.Source_Code_Location,
) {
	n_verts := len(t.pos)
	for i in 0 ..< len(t.c2v) {
		c := ct.Corner(i)
		v := t.c2v[c]
		n := t.c2v[ct.next(c)]
		p := t.c2v[ct.prev(c)]
		assert(v >= 0 && int(v) < n_verts, "invalid vertex index", loc)
		assert(n >= 0 && int(n) < n_verts, "invalid vertex index", loc)
		assert(p >= 0 && int(p) < n_verts, "invalid vertex index", loc)

		edge := Mesh_Report_Edge{n, p}
		w.edges_count[edge] += 1
		if w.edges_count[edge] > 1 {append(&r.same_dir_edges, edge)}

		w.incident_count[v] += 1
		uf_union(w.comp_uf, int(v), int(n))
	}
}

// unoriented edges, non-manifold edges, border edges and loops
@(private)
analyse_edges :: proc(r: ^Mesh_Report, w: ^Work) {
	for e, n in w.edges_count {
		reverse := w.edges_count[Mesh_Report_Edge{e.b, e.a}] // 0 if absent
		canonical := reverse == 0 || e.a < e.b // count each unoriented edge once

		if canonical {r.edge_count += 1}
		if canonical && n + reverse > 2 {append(&r.nonmanifold_edges, e)}
		if reverse == 0 {
			r.border += n
			w.on_border[e.a] = true
			w.on_border[e.b] = true
			uf_union(w.loop_uf, int(e.a), int(e.b))
		}
	}
}

// rank histogram, # components, # border loops, initial colors
@(private)
collect_vertex_stats :: proc(r: ^Mesh_Report, w: ^Work) {
	for i in 0 ..< len(w.incident_count) {
		valence := w.incident_count[i]
		border := w.on_border[i]

		if valence > 0 {
			r.rank_hist[Vertex_Rank{valence, border}] += 1
			if uf_find(w.comp_uf, i) == i {r.component_count += 1}
		}
		if border && uf_find(w.loop_uf, i) == i {r.boundary_loop_count += 1}

		w.color[i] = hash_u64((u64(valence) << 1) | (1 if border else 0))
	}
}

// fan based checks: unreferenced and non-manifold vertices
@(private)
check_vertex_fans :: proc(
	t: ct.Corner_Table,
	r: ^Mesh_Report,
	w: ^Work,
	allocator: runtime.Allocator,
	loc: runtime.Source_Code_Location,
) {
	fan := make([dynamic]ct.Corner, 0, 8, allocator, loc)
	defer delete(fan, loc)

	for i in 0 ..< len(t.pos) {
		v := ct.Vertex(i)
		mrv := Mesh_Report_Vertex{v, -1, -1}

		clear(&fan)
		ct.VC(t, v, &fan, loc)
		mrv.neighs = len(fan)
		mrv.boundaries = count_fan_boundaries(t, fan[:])

		if w.incident_count[i] == 0 {append(&r.unreferenced_vertices, mrv)}
		if is_nonmanifold_vertex(mrv, w.incident_count[i]) {
			append(&r.nonmanifold_vertices, mrv)
		}
	}
}

@(private)
count_fan_boundaries :: proc(t: ct.Corner_Table, fan: []ct.Corner) -> (n: int) {
	for c in fan {
		if ct.left(t, c) == ct.INVALID_CORNER {n += 1}
		if ct.right(t, c) == ct.INVALID_CORNER {n += 1}
	}
	return
}

// fan smaller than corner count => more than one fan;
// manifold vertex has 0 (interior) or 2 (border) boundary edges
@(private)
is_nonmanifold_vertex :: proc(v: Mesh_Report_Vertex, corners: int) -> bool {
	return v.neighs != corners || (v.boundaries != 0 && v.boundaries != 2)
}

// neighbour colors are summed => independent of numbering
@(private)
compute_signature :: proc(t: ct.Corner_Table, r: ^Mesh_Report, w: ^Work) {
	acc := make([]u64, len(w.color), context.temp_allocator)
	for _ in 0 ..< WL_ROUNDS {
		refine_colors(t, w, acc)
	}
	for c in w.color {r.signature += hash_u64(c)}
}

@(private)
refine_colors :: proc(t: ct.Corner_Table, w: ^Work, acc: []u64) {
	for i in 0 ..< len(acc) {acc[i] = 0}
	for i in 0 ..< len(t.c2v) {
		c := ct.Corner(i)
		acc[t.c2v[c]] +=
			hash_u64(w.color[t.c2v[ct.next(c)]]) + hash_u64(w.color[t.c2v[ct.prev(c)]])
	}
	for i in 0 ..< len(acc) {w.color[i] = hash_u64(w.color[i] ~ hash_u64(acc[i]))}
}

// thin wrapper over core:hash
@(private)
hash_u64 :: proc(x: u64) -> u64 {
	x := x
	return hash.fnv64a(mem.ptr_to_bytes(&x))
}

@(private)
uf_find :: proc(p: []int, x: int) -> int {
	x := x
	for p[x] != x {
		p[x] = p[p[x]]
		x = p[x]
	}
	return x
}

@(private)
uf_union :: proc(p: []int, a, b: int) {
	ra, rb := uf_find(p, a), uf_find(p, b)
	if ra != rb {p[ra] = rb}
}
