package ebk

/*
Typed, compile-time optional wrappers around the trace writer.

Every wrapper is force-inlined and its body is guarded by `when TRACE`. A build
without `-define:TRACE=true` therefore contains no listener calls at all; the
arguments are not even evaluated.
*/

import ct "../corner_table"

TABLE_SYMBOLS :: "SYMBOLS"
TABLE_VERTICES :: "VERTICES"
TABLE_TOPOLOGY :: "TOPOLOGY"
TABLE_COMPONENTS :: "COMPONENTS"
TABLE_TRI_STEP :: "TRI_STEP"
TABLE_STACK :: "STACK"
TABLE_GEOM_STACK :: "GEOM_STACK"
TABLE_HOLE_LEN_OF_S :: "HOLE_LEN_OF_S"
TABLE_VERTEX_MARKS :: "VERTEX_MARKS"
TABLE_VERTEX_DONE :: "VERTEX_DONE"
TABLE_TRI_DONE :: "TRI_DONE"
TABLE_GLUES :: "GLUES"
TABLE_HOLES :: "HOLES"
TABLE_PENDING_HOLES :: "PENDING_HOLES"
TABLE_HANDLE_S :: "HANDLE_S"

symbol_char :: proc(op: Operation) -> u8 {
	switch op {
	case .C:
		return 'C'
	case .L:
		return 'L'
	case .R:
		return 'R'
	case .S:
		return 'S'
	case .E:
		return 'E'
	}
	return 0
}

mark_name :: proc(mark: int) -> string {
	switch mark {
	case 0:
		return "NOT_VISITED"
	case 1:
		return "VISITED"
	case 2:
		return "HOLE"
	case:
		return "?"
	}
}

side_name :: proc(side: Side) -> string {
	switch side {
	case .RIGHT:
		return "RIGHT"
	case .LEFT:
		return "LEFT"
	}
	return "?"
}

codec_name :: proc(kind: Vertex_Codec_Kind) -> string {
	switch kind {
	case .RAW:
		return "RAW"
	case .DELTA_PARALLELOGRAM:
		return "DELTA_PARALLELOGRAM"
	}
	return "?"
}

decoder_name :: proc(kind: Decoder_Kind) -> string {
	switch kind {
	case .WRAP_AND_ZIP:
		return "WRAP_AND_ZIP"
	case .SPIRALE_REVERSI:
		return "SPIRALE_REVERSI"
	}
	return "?"
}

emit_event :: #force_inline proc(l: Listener, ev: Trace_Event) {
	when TRACE {
		if l.on_event != nil {
			l.on_event(l.user_data, ev)
		}
	}
}

emit_mode :: #force_inline proc(l: Listener, mode: Trace_Mode) {
	when TRACE {
		emit_event(l, {kind = .MODE, text = trace_mode_name(mode)})
	}
}

emit_source :: #force_inline proc(l: Listener, path: string) {
	when TRACE {
		emit_event(l, {kind = .SOURCE, text = path})
	}
}

emit_codec :: #force_inline proc(l: Listener, kind: Vertex_Codec_Kind) {
	when TRACE {
		emit_event(l, {kind = .CODEC, text = codec_name(kind)})
	}
}

emit_decoder :: #force_inline proc(l: Listener, kind: Decoder_Kind) {
	when TRACE {
		emit_event(l, {kind = .DECODER, text = decoder_name(kind)})
	}
}

emit_counts :: #force_inline proc(l: Listener, triangles, components: int) {
	when TRACE {
		emit_event(l, {kind = .TRIANGLES, a = triangles})
		emit_event(l, {kind = .COMPONENTS, a = components})
	}
}

emit_phase :: #force_inline proc(l: Listener, phase: Trace_Phase) {
	when TRACE {
		emit_event(l, {kind = .PHASE, text = trace_phase_name(phase)})
	}
}

emit_def_table :: #force_inline proc(l: Listener, name: string, length: int) {
	when TRACE {
		emit_event(l, {kind = .DEF_TABLE, text = name, extra = "N", a = length})
	}
}

emit_def_dyn_table :: #force_inline proc(l: Listener, name: string) {
	when TRACE {
		emit_event(l, {kind = .DEF_TABLE, text = name, extra = "DYN"})
	}
}

emit_set_table :: #force_inline proc(l: Listener, name: string, index, value: int) {
	when TRACE {
		emit_event(l, {kind = .SET_TABLE, text = name, a = index, b = value})
	}
}

emit_push :: #force_inline proc(l: Listener, name: string, value: int) {
	when TRACE {
		emit_event(l, {kind = .PUSH, text = name, a = value})
	}
}

emit_pop :: #force_inline proc(l: Listener, name: string, value: int) {
	when TRACE {
		emit_event(l, {kind = .POP, text = name, a = value})
	}
}

emit_t :: #force_inline proc(l: Listener, step: int, op: Operation, phase := Trace_Phase.NONE) {
	when TRACE {
		emit_event(l, {kind = .T, phase = phase, a = step, symbol = symbol_char(op)})
	}
}

// a = vertex/emission index as before; b = original mesh vertex id when known (-1 otherwise).
emit_v :: #force_inline proc(l: Listener, vertex: int, pos: Vector3, phase := Trace_Phase.NONE, orig := -1) {
	when TRACE {
		emit_event(l, {kind = .V, phase = phase, a = vertex, b = orig, pos = pos})
	}
}

emit_gate :: #force_inline proc(l: Listener, step, corner: int, phase := Trace_Phase.NONE) {
	when TRACE {
		emit_event(l, {kind = .GATE, phase = phase, a = step, b = corner})
	}
}

emit_glue :: #force_inline proc(l: Listener, a, b: ct.Corner, phase := Trace_Phase.NONE) {
	when TRACE {
		emit_event(l, {kind = .GLUE, phase = phase, a = int(a), b = int(b)})
	}
}

emit_zip :: #force_inline proc(l: Listener, a, b, next: ct.Corner) {
	when TRACE {
		emit_event(l, {kind = .ZIP, a = int(a), b = int(b), c = int(next)})
	}
}

emit_component_event :: #force_inline proc(l: Listener, index, outer_boundary: int) {
	when TRACE {
		emit_event(l, {kind = .COMPONENT, a = index, b = outer_boundary})
	}
}

emit_hole :: #force_inline proc(l: Listener, corner: ct.Corner, length: int) {
	when TRACE {
		emit_event(l, {kind = .HOLE, a = int(corner), b = length})
	}
}

emit_free :: #force_inline proc(l: Listener, corner: ct.Corner, side: Side) {
	when TRACE {
		emit_event(l, {kind = .FREE, a = int(corner), text = side_name(side)})
	}
}

emit_state :: #force_inline proc(l: Listener, last_tri, last_vertex: int) {
	when TRACE {
		emit_event(l, {kind = .STATE, a = last_tri, b = last_vertex})
	}
}

emit_correction :: #force_inline proc(l: Listener, vertex: int, pos: Vector3) {
	when TRACE {
		emit_event(l, {kind = .CORRECTION, a = vertex, pos = pos})
	}
}

emit_topology_event :: #force_inline proc(
	l: Listener,
	s_step, arrival_step: int,
	arrival_side: Side,
	hole_len: int,
) {
	when TRACE {
		emit_event(
			l,
			{
				kind  = .TOPOLOGY,
				a     = s_step,
				b     = arrival_step,
				c     = hole_len,
				extra = side_name(arrival_side),
			},
		)
	}
}

emit_mark :: #force_inline proc(l: Listener, vertex: int, mark: int) {
	when TRACE {
		emit_event(l, {kind = .MARK, a = vertex, text = mark_name(mark)})
	}
}

emit_vid :: #force_inline proc(l: Listener, corner: ct.Corner, vertex: ct.Vertex) {
	when TRACE {
		emit_event(l, {kind = .VID, a = int(corner), b = int(vertex)})
	}
}

emit_tri :: #force_inline proc(l: Listener, triangle, tip: int) {
	when TRACE {
		emit_event(l, {kind = .TRI, a = triangle, b = tip})
	}
}

emit_note :: #force_inline proc(l: Listener, text: string) {
	when TRACE {
		emit_event(l, {kind = .NOTE, text = text})
	}
}

emit_done :: #force_inline proc(l: Listener) {
	when TRACE {
		emit_event(l, {kind = .DONE})
	}
}
