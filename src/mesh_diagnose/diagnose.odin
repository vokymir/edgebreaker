package mesh_diagnose

import ct "../corner_table"
import "base:runtime"
import "core:hash"
import "core:math"
import "core:mem"
import "core:slice"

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

	check_positions(t, &r)
	check_triangles(t, &r, allocator, loc)
	count_corners(t, &r, &w, loc)
	analyse_edges(&r, &w)
	collect_vertex_stats(&r, &w)
	check_vertex_fans(t, &r, &w, allocator, loc)
	compute_signature(t, &r, &w, allocator, loc)
	compute_geometry_signature(t, &r, &w, allocator, loc)

	r.closed = r.border == 0
	r.manifold = len(r.nonmanifold_edges) == 0 && len(r.nonmanifold_vertices) == 0
	r.oriented = len(r.same_dir_edges) == 0

	return r
}

// vertices with coordinates that cannot be encoded or compared reliably
@(private)
check_positions :: proc(t: ct.Corner_Table, r: ^Mesh_Report) {
	for i in 0 ..< len(t.pos) {
		for c in t.pos[i] {
			if math.is_nan(c) || math.is_inf(c) {
				append(&r.non_finite_vertices, ct.Vertex(i))
				break
			}
		}
	}
}

// repeated indices and zero-area faces; duplicate faces are compared as
// unordered vertex sets, so winding differences do not hide duplicates
@(private)
check_triangles :: proc(
	t: ct.Corner_Table,
	r: ^Mesh_Report,
	allocator: runtime.Allocator,
	loc: runtime.Source_Code_Location,
) {
	seen := make(map[[3]ct.Vertex]bool, allocator, loc)
	defer delete(seen, loc)

	triplets := slice.reinterpret([][3]ct.Vertex, t.c2v[:])
	for tri, i in triplets {
		v := tri
		if v[0] == v[1] || v[1] == v[2] || v[0] == v[2] {
			append(&r.degenerate_triangles, ct.Triangle(i))
			continue
		}

		a, b, c := t.pos[v[0]], t.pos[v[1]], t.pos[v[2]]
		e1, e2 := b - a, c - a
		if e1.y*e2.z-e1.z*e2.y == 0 &&
		   e1.z*e2.x-e1.x*e2.z == 0 &&
		   e1.x*e2.y-e1.y*e2.x == 0 {
			append(&r.degenerate_triangles, ct.Triangle(i))
		}

		key := v
		slice.sort_by(key[:], proc(a, b: ct.Vertex) -> bool {return a < b})
		if _, exists := seen[key]; exists {
			append(&r.duplicate_triangles, ct.Triangle(i))
		} else {
			seen[key] = true
		}
	}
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
		if w.edges_count[edge] == 2 {append(&r.same_dir_edges, edge)}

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
		if !canonical {continue}

		total := n + reverse
		r.edge_count += 1
		if total > 2 {append(&r.nonmanifold_edges, e)}
		// border = edge with exactly one incident triangle; same-direction
		// pairs are interior edges of a non-orientable surface, not borders
		if total == 1 {
			r.border += 1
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
compute_signature :: proc(
	t: ct.Corner_Table,
	r: ^Mesh_Report,
	w: ^Work,
	allocator: runtime.Allocator,
	loc: runtime.Source_Code_Location,
) {
	acc := make([]u64, len(w.color), allocator, loc)
	defer delete(acc, allocator, loc)
	for _ in 0 ..< WL_ROUNDS {
		refine_colors(t, w, acc)
	}
	for c in w.color {r.signature += hash_u64(c)}
}

// position + topology-color pairs, sorted => independent of vertex numbering
@(private)
compute_geometry_signature :: proc(
	t: ct.Corner_Table,
	r: ^Mesh_Report,
	w: ^Work,
	allocator: runtime.Allocator,
	loc: runtime.Source_Code_Location,
) {
	Position_Key :: struct {
		x, y, z: i64,
		color:   u64,
	}
	keys := make([dynamic]Position_Key, 0, len(t.pos), allocator, loc)
	defer delete(keys, loc)

	POSITION_SCALE :: 10_000.0
	for i in 0 ..< len(t.pos) {
		p := t.pos[i]
		append(&keys, Position_Key {
			x = i64(math.round(f64(p[0]) * POSITION_SCALE)),
			y = i64(math.round(f64(p[1]) * POSITION_SCALE)),
			z = i64(math.round(f64(p[2]) * POSITION_SCALE)),
			color = w.color[i],
		})
	}

	slice.sort_by(keys[:], proc(a, b: Position_Key) -> bool {
		if a.x != b.x {return a.x < b.x}
		if a.y != b.y {return a.y < b.y}
		if a.z != b.z {return a.z < b.z}
		return a.color < b.color
	})

	for k in keys {
		h := hash_u64(cast(u64)k.x)
		h = hash_u64(h ~ hash_u64(cast(u64)k.y))
		h = hash_u64(h ~ hash_u64(cast(u64)k.z))
		h = hash_u64(h ~ k.color)
		r.geometry_signature += h
	}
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
