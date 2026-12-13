#+private file
package ebk

import ct "../corner_table"
import diag "../mesh_diagnose"
import "base:runtime"
import "core:log"
import "core:slice"

/***************************** Enums ******************************************/

/*
Marks vertices as the algorithm goes through the mesh.
*/
Mark :: enum {
	NOT_VISITED,
	VISITED,
	HOLE,
}

/***************************** Structs ****************************************/

/*
Stores the state of edgebreaker algorithm during compression.
*/
Encoder_State :: struct {
	// for destroy
	allocator:     runtime.Allocator,

	// as many as vertices, ordered as in ct.pos
	vertex_marks:  []Mark,
	// in which step a triangle was discovered (0=never)
	tri_step:      []int,
	// store the opposite corner in the same triangle (ie the v corner)
	gate_stack:    [dynamic]Gate,
	// store S step -> number of hole vertices
	hole_len_of_s: map[int]int,

	// encode vertex positions
	vertex_codec:  Vertex_Codec,
	// ptr to resulting Vertex_Codec
	em:            ^Encoded_Mesh,

	// optional event listener, zero value = no tracing
	listener:      Listener,
}

/***************************** Struct helpers *********************************/

/*
Initialize Encoder State for Edgebreaker compression with Corner Table.
*/
init_es :: proc(
	es: ^Encoder_State,
	t: ct.Corner_Table,
	vertex_codec := Vertex_Codec_Kind.RAW,
	listener := Listener{},
	allocator := context.allocator,
	loc := #caller_location,
) {
	n_vertices := len(t.pos)
	n_triangles := len(t.c2v) / 3

	es.vertex_marks = make([]Mark, n_vertices, allocator, loc)
	slice.fill(es.vertex_marks[:], Mark.NOT_VISITED)

	es.tri_step = make([]int, n_triangles, allocator, loc)

	es.gate_stack = make([dynamic]Gate, allocator, loc)

	es.hole_len_of_s = make(map[int]int, allocator, loc)

	es.vertex_codec = vertex_codec_of(vertex_codec)
	es.allocator = allocator
	es.listener = listener
}

/*
Destroy internals of Encoder State.
WARN: caller must deallocate vertex_codec (if necessary)
*/
destroy_es :: proc(es: ^Encoder_State, loc := #caller_location) {
	delete(es.vertex_marks, es.allocator, loc)
	delete(es.tri_step, es.allocator, loc)
	delete(es.gate_stack, loc)
	delete(es.hole_len_of_s, loc)
}

/***************************** Compression ************************************/

/*
Compress mesh represented via corner table.

The caller is responsible for freeing returned em.
*/
@(require_results, private)
compress_internal :: proc(
	t: ct.Corner_Table,
	vertex_codec := Vertex_Codec_Kind.RAW,
	listener := Listener{},
	print_report_on_mesh_diagnostics_failure := false,
	allocator := context.allocator,
	loc := #caller_location,
) -> (
	em: ^Encoded_Mesh,
	err := Edgebreaker_Error.NONE,
) {
	e := diag.check_mesh(t, print_report_on_mesh_diagnostics_failure, allocator, loc)
	if e != .None {return nil, err_convert(e)}

	// use tq (quantized table) everywhere instead of t
	q := quantization_make(t.pos[:])
	tq := t
	tq.pos = make([dynamic]Vector3, len(t.pos), allocator, loc)
	defer delete(tq.pos)
	for p, i in t.pos {tq.pos[i] = quantize(q, p)}

	es: Encoder_State
	init_es(&es, tq, vertex_codec, listener, allocator, loc)
	defer destroy_es(&es, loc)

	em = new(Encoded_Mesh, allocator, loc)
	init_em(em, len(t.c2v) / 3, len(t.pos), allocator, loc)
	em.vertex_codec = es.vertex_codec.kind
	em.quant = q
	es.em = em

	emit_mode(listener, .COMPRESS)
	emit_codec(listener, vertex_codec)
	emit_event(listener, {kind = .TRIANGLES, a = len(tq.c2v) / 3})
	emit_def_table(listener, TABLE_SYMBOLS, len(tq.c2v) / 3)
	emit_def_table(listener, TABLE_VERTICES, len(tq.pos))
	emit_def_table(listener, TABLE_TRI_STEP, len(tq.c2v) / 3)
	emit_def_table(listener, TABLE_VERTEX_MARKS, len(tq.pos))
	emit_def_dyn_table(listener, TABLE_TOPOLOGY)
	emit_def_dyn_table(listener, TABLE_COMPONENTS)
	emit_def_dyn_table(listener, TABLE_HOLE_LEN_OF_S)
	emit_def_dyn_table(listener, TABLE_STACK)

	// Marking is a preparation pass, not part of connectivity: every border
	// vertex is flagged before the first triangle is visited.
	emit_phase(listener, .MARKING)
	mark_all_holes(&es, tq)

	emit_phase(listener, .CONNECTIVITY)
	index, has_boundary, found := next_component(es, tq)

	for found {
		log.debug("component found on", index)
		// for asserting eulerity
		sym0 := len(es.em.symbols)
		vert0 := len(es.em.vertices)
		topo0 := len(es.em.topology)

		gate := ct.v2c(tq, ct.Vertex(index))
		if has_boundary {
			// here 'gate' is absolutely not a gate, but either gs or ge!
			ge, _ := ct.v2c_right_border(tq, ct.Vertex(index))
			gate = gate_from_corner(tq, ge)
		}

		compress_component(&es, tq, gate)

		assert_component_euler(es, sym0, vert0, topo0, has_boundary)

		index, has_boundary, found = next_component(es, tq, index, has_boundary)
	}

	assert(len(em.symbols) == len(t.c2v) / 3, "not one symbol per triangle")
	emit_event(listener, {kind = .COMPONENTS, a = len(em.components)})
	emit_done(listener)
	return em, .NONE
}

/*
Compress one component in mesh.
*/
compress_component :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner) {
	gate := gate

	initial_triangle(es, t, gate) // handle boundary vertices or just 3 vertices

	for gate != ct.INVALID_CORNER { 	// for all triangles in 1 component
		log.debug("gate is on corner", gate)

		step := len(es.em.symbols)
		// Lets the visualizer map CLERS step -> actual triangle/corner.
		emit_tri(es.listener, step, int(gate))
		emit_gate(es.listener, step, int(gate))
		check_handles(es, t, gate, step)

		assert(tri_step_eq(es^, gate, 0), "triangle visited twice")
		tri_step(es, gate, step + 1)

		clers := decide_clers(es, t, gate)
		switch clers {
		case .C:
			gate = C(es, t, gate)
		case .L:
			right := ct.op(t, ct.next(gate))
			emit_symbol(es, .L); gate = right
		case .R:
			left := ct.op(t, ct.prev(gate))
			emit_symbol(es, .R); gate = left
		case .S:
			gate = S(es, t, gate, step)
		case .E:
			emit_symbol(es, .E)
			gate = pop_unvisited(es)
		}
	}
}

decide_clers :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner) -> Operation {

	tip_is_new := is_marked(es^, t, gate, .NOT_VISITED)
	right_done := tri_visited(es^, ct.right_of(t, gate))
	left_done := tri_visited(es^, ct.left_of(t, gate))

	return clers_symbol(tip_is_new, right_done, left_done)
}

/*
Handle the first triangle:
1. boundary triangle: mark&emit all border vertices in correct order
2. closed mesh: mark&emit first two vertices (gs & ge)
*/
initial_triangle :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner) {
	gs := ct.next(gate)
	ge := ct.prev(gate)

	hole_len := 0
	on_border := ct.border_v(t, ct.c2v(t, gs))
	gs_pos := ct.pos(t, gs)
	ge_pos := ct.pos(t, ge)

	if on_border { 	// gs->...->ge(->tip)
		mark(es, t, gs, .VISITED)
		emit_vertex(es, gs_pos, int(ct.c2v(t, gs)))

		hole_len = visit_hole(es, t, gs)

	} else {
		// emit the initial triangle geometry in order gs->ge(->tip in C/S)

		mark(es, t, gs, .VISITED)
		mark(es, t, ge, .VISITED)

		emit_vertex(es, gs_pos, int(ct.c2v(t, gs)))

		correction := es.vertex_codec.encode_loop(gs_pos, ge_pos)
		emit_vertex(es, correction, int(ct.c2v(t, ge)))
	}

	emit_component(es, hole_len)
}

/*
Handle C operation.
*/
C :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner) -> ct.Corner {
	emit_symbol(es, .C)

	smart_vertex_emit(es, t, gate)
	mark(es, t, gate, .VISITED)

	right := ct.op(t, ct.next(gate))
	return right
}

/*
Handle S operation, S might be encountering hole or not, but this will work.

Pushes left gate to gate_stack and returns right gate.
*/
S :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner, step: int) -> ct.Corner {
	tip_unknown_hole := is_marked(es^, t, gate, .HOLE)

	if tip_unknown_hole {
		// handle first vertex separately
		smart_vertex_emit(es, t, gate)
		mark(es, t, gate, .VISITED)

		hole_count := visit_hole(es, t, gate)
		if hole_count <= 0 {log.panic("Hole is too short.")}

		es.hole_len_of_s[step] = hole_count
		emit_set_table(es.listener, TABLE_HOLE_LEN_OF_S, step, hole_count)
	}

	left := ct.op(t, ct.prev(gate))
	right := ct.op(t, ct.next(gate))

	emit_symbol(es, .S)
	push_gate(es, left)

	return right
}

/*
Handles both holes and handles.

Checks if next triangle will be already encountered S. If so, emits its topology
and therefore saves the information about hole or handle.
*/
check_handles :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner, step: int) {

	for side in ([2]Side{.RIGHT, .LEFT}) {
		n := ct.op(t, side_corner(gate, side))
		if n == ct.INVALID_CORNER {continue} 	// mesh border

		n_step := es.tri_step[ct.c2t(n)]
		if n_step == 0 {continue} 	// not visited yet
		if es.em.symbols[n_step - 1] != .S {continue}

		// reached an S triangle from the side: this can only be its left edge
		s_step := n_step - 1 // step==0 means never visited, therefore here -1
		arrival := step
		hole_len := es.hole_len_of_s[n_step - 1] // 0 if absent

		emit_topology(es, s_step, arrival, side, hole_len)
	}

}

/*
Pushes gate to es.gate_stack.
*/
push_gate :: #force_inline proc(es: ^Encoder_State, gate: ct.Corner) {
	emit_push(es.listener, TABLE_STACK, int(gate))
	append(&es.gate_stack, Gate(gate))
}

/*
Pop gate stack until unvisited gate is found.
*/
pop_unvisited :: #force_inline proc(es: ^Encoder_State) -> ct.Corner {
	for {
		if len(es.gate_stack) == 0 {return ct.INVALID_CORNER}

		candidate := pop(&es.gate_stack)
		emit_pop(es.listener, TABLE_STACK, int(candidate))

		if tri_step_eq(es^, ct.Corner(candidate), 0) {
			return ct.Corner(candidate)
		}
	}
}

/****************************** General decomposition *************************/
// all are private to file because are tightly related to the alg

/*
Mark all holes in the whole mesh, in all components, as .HOLE.

Complexity: theta(n)
*/
mark_all_holes :: proc(es: ^Encoder_State, t: ct.Corner_Table) {
	for v in 0 ..< len(t.pos) {
		c := t.v2c[v] if v < len(t.v2c) else ct.INVALID_CORNER
		if c != ct.INVALID_CORNER && ct.border_v(t, ct.Vertex(v)) {
			mark(es, t, c, .HOLE)
		} else {
			// Trace-only: show that inner vertices were checked and left unmarked.
			emit_mark(es.listener, v, int(Mark.NOT_VISITED))
		}
	}
}

/*
WARN: it does not handle the first vertex

Mark all vertices in the hole as visited and return number of those vertices =
length of hole.

Starting from gate-vertex (not including) all vertices are marked & emitted.
*/
visit_hole :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner) -> int {
	log.debug(is_marked(es^, t, gate, .HOLE), ct.border_v(t, ct.c2v(t, gate)))

	if !ct.border_v(t, ct.c2v(t, gate)) {return 0}
	log.debug("gate:", gate)

	initial := ct.c2v(t, gate)
	current := gate
	n := 1 // for the initial gate vertex

	for {
		next, found := ct.next_on_border(t, current)
		if !found {
			log.panic("Cannot find next boundary corner in hole.")
		}

		v := ct.c2v(t, next)
		if v == initial {
			emit_hole(es.listener, gate, n)
			return n
		}

		n += 1
		mark(es, t, next, .VISITED)

		curr_pos := ct.pos(t, current)
		next_pos := ct.pos(t, next)
		emit_vertex(es, es.vertex_codec.encode_loop(curr_pos, next_pos), int(v))

		current = next
	}

	emit_hole(es.listener, gate, n)
	return n
}

/*
Decides if vertex geometry should be encoded using tip or loop. If initial, use
tip, else loop.

Most of times it is a standard tip encoding, but for these it requires loop:
1. initial C
2. initial S 
*/
smart_vertex_emit :: proc(es: ^Encoder_State, t: ct.Corner_Table, gate: ct.Corner) {

	op := ct.op(t, gate)
	standard_situation := op != ct.INVALID_CORNER && es.vertex_marks[ct.c2v(t, op)] == .VISITED
	v_pos := ct.pos(t, gate)

	if standard_situation {
		vc_ctx := vertex_codec_context(t, gate)
		correction := es.vertex_codec.encode_tip(vc_ctx, v_pos)

		emit_vertex(es, correction, int(ct.c2v(t, gate)))
	} else {
		prev := ct.prev(gate)
		prev_pos := ct.pos(t, prev)

		correction := es.vertex_codec.encode_loop(prev_pos, v_pos)
		emit_vertex(es, correction, int(ct.c2v(t, gate)))
	}
}

/******************************* Clarity helpers ******************************/

mark :: #force_inline proc(
	es: ^Encoder_State,
	t: ct.Corner_Table,
	c: ct.Corner,
	mark: Mark,
	loc := #caller_location,
) {
	v := ct.c2v(t, c)
	es.vertex_marks[v] = mark
	emit_mark(es.listener, int(v), int(mark))
	emit_set_table(es.listener, TABLE_VERTEX_MARKS, int(v), int(mark))
	log.debug("marked vertex", v, "as", mark, location = loc)
}

is_marked :: #force_inline proc(
	es: Encoder_State,
	t: ct.Corner_Table,
	c: ct.Corner,
	mark: Mark,
) -> bool {
	return es.vertex_marks[ct.c2v(t, c)] == mark
}

tri_step :: #force_inline proc(
	es: ^Encoder_State,
	gate: ct.Corner,
	step: int,
	loc := #caller_location,
) {
	tri := int(ct.c2t(gate))
	es.tri_step[tri] = step
	emit_set_table(es.listener, TABLE_TRI_STEP, tri, step)
	log.debug("triangle", tri, "step set to", step, location = loc)
}

tri_step_eq :: #force_inline proc(es: Encoder_State, c: ct.Corner, step: int) -> bool {
	return es.tri_step[ct.c2t(c)] == step
}

tri_visited :: #force_inline proc(es: Encoder_State, c: ct.Corner) -> bool {
	return c == ct.INVALID_CORNER || es.tri_step[ct.c2t(c)] != 0
}

emit_symbol :: #force_inline proc(es: ^Encoder_State, symbol: Operation, loc := #caller_location) {
	step := len(es.em.symbols)
	append(&es.em.symbols, symbol)
	emit_t(es.listener, step, symbol)
	log.debug("emitted symbol", symbol, location = loc)
}

emit_vertex :: #force_inline proc(
	es: ^Encoder_State,
	pos_or_correction: Vector3,
	orig := -1,
	loc := #caller_location,
) {
	index := len(es.em.vertices)
	append(&es.em.vertices, pos_or_correction)
	emit_v(es.listener, index, pos_or_correction, orig = orig)
	log.debug("emitted pos/cor", pos_or_correction, location = loc)
}

emit_topology :: #force_inline proc(
	es: ^Encoder_State,
	s_step: int,
	arr_step: int,
	arr_side: Side,
	hole_len: int,
	loc := #caller_location,
) {
	append(&es.em.topology, Topology_Entry{s_step, arr_step, arr_side, hole_len})
	emit_topology_event(es.listener, s_step, arr_step, arr_side, hole_len)
	log.debug("topology emitted", es.em.topology[len(es.em.topology) - 1], location = loc)
}

emit_component :: #force_inline proc(
	es: ^Encoder_State,
	outer_boundary: int,
	loc := #caller_location,
) {
	append(&es.em.components, Component_Info{outer_boundary})
	emit_component_event(es.listener, len(es.em.components) - 1, outer_boundary)
	log.debug("component emitted", es.em.components[len(es.em.components) - 1], location = loc)
}

/****************************** Traversal helpers *****************************/
// all are file-private because they are tightly connected to algorithm

/*
Find next component ie next unmarked vertex in marks. 
  if s_f_h is true:
    will prefer boundary vertices and go linear from start (default=0) and only
    after none candidates left go to other vertices
  if not:
    it will go linear from start (default=0) to end

Returns:
- index: Index in marks of the first found component
- found_in_boundary: true if so, might be used in next proc call as s_f_h
- found: there might not be left any
*/
next_component :: proc(
	es: Encoder_State,
	t: ct.Corner_Table,
	start := 0,
	search_first_holes := true,
) -> (
	index: int,
	found_in_boundary: bool,
	found: bool,
) {
	start := start
	marks := es.vertex_marks

	if search_first_holes {
		for mark, i in marks[start:] {
			if mark == .HOLE {
				log.debug("found on border:", i)
				return start + i, true, true
			}
		}
		// not found on boundary, continue search in closed mesh
		log.debug("not found on border")
		start = 0
	}

	for mark, i in marks[start:] {
		if mark == .NOT_VISITED {
			log.debug("found")
			return start + i, false, true
		}
	}

	log.debug("not found")
	return -1, false, false
}

/*
From a corner which should be on border return the corresponding gate corner.

   truth:         case 1    case 2    case 3
                                            
      v              ?         c         ?
    /  \           /  \      /  \      /  \
   gs--ge         ? -- c    ? -- ?    c -- ?
  ~border~

*/
gate_from_corner :: proc(t: ct.Corner_Table, c: ct.Corner) -> (gate: ct.Corner) {
	ge := c // assume case1
	gs := ct.prev(ge)
	v := ct.next(ge)

	gs_on_border := ct.border_v(t, ct.c2v(t, gs))
	ge_on_border := ct.border_v(t, ct.c2v(t, ge))
	v_on_border := ct.border_v(t, ct.c2v(t, v))

	// TODO: case 2 & 3 looks unreachable???
	switch {
	// case 1
	case gs_on_border && ge_on_border:
		gate = v
	// case 2
	case gs_on_border && v_on_border:
		gate = ge
	// case 3
	case ge_on_border && v_on_border:
		gate = gs
	// corner was not in border triangle
	case:
		return ct.INVALID_CORNER
	}

	return gate
}

/*********************************** Asserts **********************************/

/*
From the Euler equation for triangles mentined in Lewiner et al. paper in
Theroem 2

  chi(S) = |T(S)| - |E(S)| + |V(S)| = 2 - 2 g(S) - b(S)

where
  S ... oriented component
  g ... genus
  b ... # boundary curves

when write simplisticaly

  chi = T - E + V = 2 - 2g - b                                               (1)

we get a few assertable observations:

1) edges & triangles
  every T has 3 E
  E_B (boundary edge) belongs to 1 triangle
  E_I (interal edge) belongs to 2 triangles
  E = E_B + E_I in component

  3T = 2E_I + E_B = 2E - E_B  =>  E = (3T + E_B) / 2                         (2)

  boundary curve is closed loop => #V == #E
  on mainfold: every boundary edge is on EXACTLY one loop

  E_B = B   =>  (3T + B) / 2 = E; E % 2 == 0                                 (3)
  
2) we don't have E
  but using (3) we can substitute in (1)

  chi = T - (3T + B) / 2 + V                                                 (4)

3) handles & holes
  from paper, Proof of Theorem 5:

  (V - chi + 1) - (V - 1) = 2 - chi = 2g + b                                 (5)

  these are the edges that must be explicitely saved, ie #topology entries
  it differs for
  - closed component:     n = 2g         = 2 - chi  (no b needed as b=0)     (6)
  - has boundary:         n = 2g + b - 1 = 1 - chi                           (6)


This procedure asserts multiple equations from this, namely (2) and (6) to test
the validity of the solution.
*/
@(disabled = ODIN_DISABLE_ASSERT)
assert_component_euler :: proc(es: Encoder_State, sym0, vert0, topo0: int, has_boundary: bool) {
	T := len(es.em.symbols) - sym0
	V := len(es.em.vertices) - vert0
	topo := es.em.topology[topo0:]
	comp := es.em.components[len(es.em.components) - 1]

	// count all boundary vertices - from initial border and all holes
	B := comp.outer_boundary
	for e in topo {B += e.hole_len}

	assert((3 * T + B) % 2 == 0, "3T + B must be even") // (2)
	E := (3 * T + B) / 2 // (2)
	chi := T - E + V // (1) and (4)

	n_entries := len(topo) // (6)

	expected := has_boundary ? 1 - chi : 2 - chi // (6)
	assert(n_entries == expected, "topology entries don't match Euler characteristic")
}
