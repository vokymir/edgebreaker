package ebk_vis

import ct "../corner_table"
import ebk "../ebk"

Trace_Log :: ebk.Trace_Log

// Shared with the GUI package so path/status buffers are copied the same way.
copy_text :: proc(dst: []u8, s: string) -> int {
	if len(dst) == 0 {
		return 0
	}
	n := min(len(s), len(dst) - 1)
	if n > 0 {
		copy(dst[:n], s[:n])
	}
	dst[n] = 0
	return n
}

/*
A generic algorithm table reconstructed from DEF TABLE / SET TABLE and the
matching semantic events. Values are stored as plain ints: a visualizer table is
not interpreted, it is only displayed.
*/
Alg_Table :: struct {
	name:       string,
	is_dynamic: bool,
	values:     [dynamic]int,
	last_index: int,
	last_value: int,
}

// One contiguous run of trace events in the same phase. The playback timeline
// draws these as colored segments so the setup/connectivity/geometry split is
// visible without opening the raw event log.
Phase_Segment :: struct {
	start: int,
	count: int,
	phase: ebk.Trace_Phase,
}

/*
Playback keeps a lightweight replay of the algorithm tables. It is driven only
by events parsed from a trace file; it never calls back into the compression
algorithms. That keeps the visualizer deterministic and lets a user scrub to
any event.
*/
Playback :: struct {
	cursor: int,
	// True once `prepare_playback` has set up this log. It lets `seek_playback`
	// step forward from the current state instead of replaying from zero on
	// every slider movement (backward seeks still rebuild from the start).
	prepared: bool,
	// Monotonic id for replay state that affects decoded/displayed positions
	// (union-find merges, vertex snaps, phase). Render-side caches compare this
	// instead of rebuilding corner positions on every frame.
	state_serial: int,
	// Display-only toggle: when false, decompression draws every vertex at its
	// true decoded position (no connectivity jitter or gate peel). The UI menu
	// owns the user setting; the render path reads it through the playback.
	distort_geometry: bool,
	playing: bool,
	speed: f32,
	accum: f32,

	mode:    ebk.Trace_Mode,
	decoder: ebk.Decoder_Kind,
	phase:   ebk.Trace_Phase,
	reverse: bool,
	finished: bool,

	phase_segments: [dynamic]Phase_Segment,

	current_step: int,
	current_symbol: u8,
	current_vertex: int,
	current_corner: int,
	current_triangle: int,

	// Geometry is one pass: a T event marks a triangle and fixes no vertex,
	// while a V event fixes exactly one vertex position.
	geometry_fixed_vertex:  int,
	geometry_vertices_done: int,

	// triangle -> step and step -> triangle (corner/3) mappings
	step_of_tri: [dynamic]int,
	tri_of_step: [dynamic]int,
	// CLERS symbols by step, plus the applied history shown as one string.
	symbols:     [dynamic]u8,
	symbol_text: [dynamic]u8,
	// Decoding consumes the encoded CLERS string instead of growing a history.
	// `decode_symbols` stays in step order, `decode_consumed` records which
	// steps the decoder has already read, and `symbol_remaining` is the string
	// shown in the panel (rebuilt lazily so seeking is not quadratic).
	decode_symbols:   [dynamic]u8,
	decode_consumed:  [dynamic]bool,
	symbol_remaining: [dynamic]u8,
	symbol_dirty:     bool,
	symbol_total:     int,

	// Which component each triangle belongs to, and the component currently
	// being decoded. Multi-component replays draw the others transparently.
	current_component: int,
	component_count:   int,
	tri_component:     [dynamic]int,

	marks: [dynamic]int,
	vertex_done: [dynamic]bool,
	// Number of vertices declared by the trace (DEF TABLE VERTICES). The
	// decoder VERTICES panel lists every row from the start; corrections fill
	// in as the geometry pass reaches them.
	vertex_count: int,
	vid: [dynamic]int,

	// Wrap & zip replay state. `free` mirrors the FREE_LEFT/FREE_RIGHT markers
	// stored in the decoder's corner table `op`; `attached` turns false when a
	// TRI event creates a triangle and true again on ZIP (or component end).
	free: [dynamic]u8,
	attached: [dynamic]bool,
	// First triangle of each component. The viewport marks its base so the
	// starting gate is readable even before the first CLERS symbol.
	initial_triangle: [dynamic]bool,
	// Replay-time vertex groups. A corner whose vertex has been merged by a
	// GLUE/ZIP event points at a common root corner (union-find). Rendering
	// derives the displayed position from that root, so triangles stay visibly
	// detached until their actual merge event and only the newer side moves.
	corner_parent: [dynamic]int,
	// Memoized wrap&zip corner positions for the current playback state. The
	// peel offset walks merged corner groups, so without this cache the cost is
	// exponential in the number of merged triangles. `corner_pos_state` is
	// 0 = empty, 1 = being computed, 2 = done. Keyed by `state_serial` + jitter.
	corner_pos_cache:  [dynamic]ct.Vec3,
	corner_pos_state:  [dynamic]u8,
	corner_pos_serial: int,
	corner_pos_jitter: f32,
	corner_pos_mesh:   ^ct.Corner_Table,
	corrections: [dynamic][3]f32,
	correction_set: [dynamic]bool,
	last_tri: int,
	last_vertex: int,
	last_kind: ebk.Trace_Kind,
	zip_corner_a: int,
	zip_corner_b: int,

	// Compression vertices window: emission order -> (original vertex, encoded value).
	vertex_rows: [dynamic][4]f32,
	vertex_row_orig: [dynamic]int,
	// original vertex -> emission order (for V{orig}/{new} labels)
	vertex_emit_of_orig: [dynamic]int,
	stack: [dynamic]int,
	glues: [dynamic]int,
	// Spirale Reversi topology glues are known before connectivity. `glues` is
	// keyed by one corner and stores its partner; this parallel array stores the
	// S step that consumes the pair so the GLUES window can drop it when the
	// decoder actually applies that split.
	glue_release_step: [dynamic]int,
	zips: [dynamic]int,
	holes: [dynamic]int,
	hole_len: [dynamic]int,

	topology_rows: [dynamic][4]int, // s_step, arrival_step, hole_len, side(0=R,1=L)
	topology_sides: [dynamic]u8,

	tables: [dynamic]Alg_Table,

	status: [256]u8,
	status_len: int,
	scroll: int,
}

init_playback :: proc(pb: ^Playback) {
	pb^ = {}
	pb.speed = 12
	pb.current_step = -1
	pb.current_vertex = -1
	pb.current_corner = -1
	pb.current_triangle = -1
	pb.current_component = -1
	pb.geometry_fixed_vertex = -1
	pb.last_tri = -1
	pb.last_vertex = -1
	pb.zip_corner_a = -1
	pb.zip_corner_b = -1
	pb.corner_pos_serial = -1
	pb.distort_geometry = true
	set_playback_status(pb, "ready")
}

destroy_playback :: proc(pb: ^Playback) {
	if pb == nil {
		return
	}
	delete(pb.step_of_tri)
	delete(pb.tri_of_step)
	delete(pb.symbols)
	delete(pb.symbol_text)
	delete(pb.decode_symbols)
	delete(pb.decode_consumed)
	delete(pb.symbol_remaining)
	delete(pb.tri_component)
	delete(pb.marks)
	delete(pb.vertex_done)
	delete(pb.vid)
	delete(pb.free)
	delete(pb.attached)
	delete(pb.initial_triangle)
	delete(pb.corner_parent)
	delete(pb.corner_pos_cache)
	delete(pb.corner_pos_state)
	delete(pb.corrections)
	delete(pb.correction_set)
	delete(pb.vertex_rows)
	delete(pb.vertex_row_orig)
	delete(pb.vertex_emit_of_orig)
	delete(pb.stack)
	delete(pb.glues)
	delete(pb.glue_release_step)
	delete(pb.zips)
	delete(pb.holes)
	delete(pb.hole_len)
	delete(pb.topology_rows)
	delete(pb.topology_sides)
	delete(pb.phase_segments)
	for &table in pb.tables {
		delete(table.values)
	}
	delete(pb.tables)
	pb^ = {}
}

@(private)
prepare_playback :: proc(pb: ^Playback, log: ebk.Trace_Log) {
	destroy_playback(pb)
	init_playback(pb)

	n_triangles := max(log.triangles, 0)
	n_vertices := 0
	for ev in log.events {
		if ev.kind == .DEF_TABLE && ev.text == "VERTICES" {
			n_vertices = max(ev.a, 0)
			break
		}
	}
	pb.vertex_count = n_vertices
	pb.prepared = true

	resize_filled(&pb.step_of_tri, n_triangles, -1)
	resize_filled(&pb.tri_of_step, n_triangles, -1)
	resize_filled(&pb.symbols, n_triangles, '?')
	reserve(&pb.symbol_text, n_triangles)
	resize_filled(&pb.marks, n_vertices, 0)
	resize_filled(&pb.vertex_done, n_vertices, false)
	resize_filled(&pb.vid, n_vertices, -1)
	resize_filled(&pb.tri_component, n_triangles, -1)
	resize_filled(&pb.vertex_emit_of_orig, n_vertices, -1)
	resize_filled(&pb.free, 3 * n_triangles, 0)
	resize_filled(&pb.attached, n_triangles, false)
	resize_filled(&pb.initial_triangle, n_triangles, false)
	resize_filled(&pb.corner_parent, 3 * n_triangles, -1)

	pb.mode = log.mode
	pb.component_count = max(log.components, 0)
	pb.current_component = pb.component_count > 0 ? 0 : -1

	if log.mode == .DECOMPRESS {
		// Reconstruct the full encoded CLERS string in step order. The replay
		// then marks each step consumed as the decoder reads it.
		n_symbols := 0
		for ev in log.events {
			if ev.kind == .T && ev.phase != .GEOMETRY && ev.a >= 0 {
				n_symbols = max(n_symbols, ev.a + 1)
			}
			if ev.kind == .COMPONENT {
				pb.component_count = max(pb.component_count, ev.a + 1)
			}
		}
		resize_filled(&pb.decode_symbols, n_symbols, '?')
		resize_filled(&pb.decode_consumed, n_symbols, false)
		reserve(&pb.symbol_remaining, n_symbols)
		for ev in log.events {
			if ev.kind == .T && ev.phase != .GEOMETRY && ev.a >= 0 {
				set_at(&pb.decode_symbols, ev.a, ev.symbol, '?')
			}
		}
		pb.symbol_total = n_symbols
		pb.symbol_dirty = true

		// Assign every triangle to its component up front. The viewport keeps
		// all components visible, and this lets the not-yet-decoded ones be
		// faded instead of looking like part of the active component.
		component := -1
		expect_initial := false
		for ev in log.events {
			#partial switch ev.kind {
			case .COMPONENT:
				component = ev.a
				expect_initial = true
			case .TRI:
				if component >= 0 && ev.b >= 0 {
					tri := ev.b / 3
					set_at(&pb.tri_component, tri, component, -1)
					if expect_initial {
						set_at(&pb.initial_triangle, tri, true, false)
						expect_initial = false
					}
				}
			}
		}
		prepare_spirale_glues(pb, log)
	}
	build_phase_segments(pb, log)
}

/*
Spirale Reversi receives its topology glues up front: every topology entry
emits a GLUE pair followed by the HANDLE_S row for that S step. Preload those
pairs so the GLUES window starts with the complete "mapped from the beginning"
set. The pairs are removed again when their S step is processed during
connectivity (see `release_spirale_glues`).
The table is always created for Spirale Reversi, even on genus-0 meshes with no
handles, so the temporary panel keeps its slot instead of leaving a hole.
*/
@(private)
prepare_spirale_glues :: proc(pb: ^Playback, log: ebk.Trace_Log) {
	pending_a := -1
	pending_b := -1
	is_spirale := false
	for ev in log.events {
		if ev.kind == .DECODER {
			if ev.text != "SPIRALE_REVERSI" {
				return
			}
			is_spirale = true
		}
		// Topology glues are emitted before the connectivity phase starts.
		if ev.kind == .PHASE {
			break
		}
		#partial switch ev.kind {
		case .GLUE:
			pending_a = ev.a
			pending_b = ev.b
		case .SET_TABLE:
			if ev.text == ebk.TABLE_HANDLE_S && pending_a >= 0 {
				add_spirale_glue(pb, pending_a, pending_b, ev.a)
				pending_a = -1
				pending_b = -1
			}
		}
	}
	if is_spirale {
		_ = ensure_table(pb, ebk.TABLE_GLUES, true)
	}
}

@(private)
add_spirale_glue :: proc(pb: ^Playback, a, b, s_step: int) {
	if pb == nil || a < 0 || b < 0 {
		return
	}
	table := ensure_table(pb, ebk.TABLE_GLUES, true)
	set_at(&pb.glues, a, b, -1)
	set_at(&pb.glue_release_step, a, s_step, -1)
	set_at(&table.values, a, b, -1)
	table.last_index = a
	table.last_value = b
}

@(private)
release_spirale_glues :: proc(pb: ^Playback, s_step: int) {
	if pb == nil {
		return
	}
	table := find_table(pb, ebk.TABLE_GLUES)
	for i in 0 ..< len(pb.glue_release_step) {
		if pb.glue_release_step[i] != s_step {
			continue
		}
		if i < len(pb.glues) {
			pb.glues[i] = -1
		}
		if table != nil {
			set_at(&table.values, i, -1, -1)
		}
		pb.glue_release_step[i] = -1
	}
}

@(private)
build_phase_segments :: proc(pb: ^Playback, log: ebk.Trace_Log) {
	for ev, i in log.events {
		last := len(pb.phase_segments) - 1
		if last >= 0 && pb.phase_segments[last].phase == ev.phase {
			pb.phase_segments[last].count += 1
		} else {
			append(&pb.phase_segments, Phase_Segment{start = i, count = 1, phase = ev.phase})
		}
	}
}

reset_playback :: proc(pb: ^Playback, log: ebk.Trace_Log) {
	prepare_playback(pb, log)
	// Apply init/setup (table defs, mode, counts) so step 0 already has tables.
	// Stop before the first algorithm-progress event.
	for ev, i in log.events {
		if ev.phase != .NONE || ev.kind == .T || ev.kind == .V || ev.kind == .MARK || ev.kind == .DONE {
			pb.cursor = i - 1
			return
		}
		apply_playback_event(pb, ev)
		pb.cursor = i
	}
}

seek_playback :: proc(pb: ^Playback, log: ebk.Trace_Log, target: int) {
	if len(log.events) == 0 {
		return
	}
	end := min(max(target, 0), len(log.events) - 1)
	if !pb.prepared || end < pb.cursor {
		// Backward scrubbing (or a fresh playback) must rebuild from the start.
		prepare_playback(pb, log)
		for i in 0 ..= end {
			apply_playback_event_impl(pb, log.events[i], false)
			pb.cursor = i
		}
	} else if end > pb.cursor {
		// Forward scrubbing reuses the state at the current cursor. Status text
		// is skipped per event here: building it is the dominant cost of a long
		// replay and only the final summary is visible.
		for i in pb.cursor + 1 ..= end {
			apply_playback_event_impl(pb, log.events[i], false)
			pb.cursor = i
		}
	}
	set_playback_status(pb, ebk.trace_summary(log.events[end]))
}

advance_playback :: proc(pb: ^Playback, log: ebk.Trace_Log) {
	if len(log.events) == 0 {
		return
	}
	if pb.cursor >= len(log.events) - 1 {
		pb.playing = false
		return
	}
	pb.cursor += 1
	apply_playback_event(pb, log.events[pb.cursor])
}

update_playback :: proc(pb: ^Playback, log: ebk.Trace_Log, dt: f32) {
	if !pb.playing || len(log.events) == 0 {
		return
	}
	pb.accum += dt * pb.speed
	for pb.accum >= 1 {
		pb.accum -= 1
		advance_playback(pb, log)
		if !pb.playing {
			break
		}
	}
}

decoder_from_name :: proc(name: string) -> ebk.Decoder_Kind {
	return .SPIRALE_REVERSI if name == "SPIRALE_REVERSI" else .WRAP_AND_ZIP
}

apply_playback_event :: proc(pb: ^Playback, ev: ebk.Trace_Event) {
	apply_playback_event_impl(pb, ev, true)
}

@(private)
apply_playback_event_impl :: proc(pb: ^Playback, ev: ebk.Trace_Event, update_status: bool) {
	pb.last_kind = ev.kind
	switch ev.kind {
	case .MODE:
		pb.mode = ebk.trace_mode_from_string(ev.text)

	case .DECODER:
		pb.decoder = decoder_from_name(ev.text)
		pb.reverse = pb.decoder == .SPIRALE_REVERSI

	case .PHASE:
		pb.phase = ebk.trace_phase_from_string(ev.text)
		if pb.phase == .GEOMETRY {
			// The connectivity markers are resolved before the geometry pass,
			// and every triangle is in its final topological place by then.
			pb.geometry_fixed_vertex = -1
			clear_free_markers(pb)
			attach_all_triangles(pb)
		}

	case .DEF_TABLE:
		table := ensure_table(pb, ev.text, ev.extra == "DYN")
		table.is_dynamic = ev.extra == "DYN"
		if !table.is_dynamic && ev.a > len(table.values) {
			resize_filled(&table.values, ev.a, -1)
		}

	case .TRI:
		if ev.b >= 0 {
			tri := int(ev.b / 3)
			set_at(&pb.tri_of_step, ev.a, tri, -1)
			set_at(&pb.step_of_tri, tri, ev.a, -1)
			if pb.current_component >= 0 {
				set_at(&pb.tri_component, tri, pb.current_component, -1)
			}
			// A freshly created triangle is drawn detached: only its gate edge
			// is known, the tip waits for a ZIP.
			set_at(&pb.attached, tri, false, false)
			// SET TABLE TRI_STEP is 1-based; mirror it for traces that only emit
			// the semantic event.
			update_named_table(pb, ebk.TABLE_TRI_STEP, tri, ev.a + 1)
			update_named_table(pb, ebk.TABLE_TRI_DONE, tri, 1)
		}

	case .T:
		if ev.phase == .GEOMETRY {
			// The single geometry pass walks triangles to place vertices. It
			// must not replay the CLERS string, and its `a` field is a triangle
			// index rather than a step. This event fixes no vertex by itself.
			pb.current_triangle = ev.a
			pb.geometry_fixed_vertex = -1
			break
		}
		pb.current_step = ev.a
		pb.current_symbol = ev.symbol
		set_at(&pb.symbols, ev.a, ev.symbol, '?')
		update_named_table(pb, ebk.TABLE_SYMBOLS, ev.a, int(ev.symbol))
		pb.current_triangle = -1
		if ev.a >= 0 && ev.a < len(pb.tri_of_step) {
			pb.current_triangle = pb.tri_of_step[ev.a]
		}
		if pb.mode == .DECOMPRESS {
			// Decoding consumes symbols instead of appending a history.
			set_at(&pb.decode_consumed, ev.a, true, false)
			pb.symbol_dirty = true
			if pb.decoder == .SPIRALE_REVERSI && ev.symbol == 'S' {
				// The topology glue for a handle/hole is pre-applied; its S step
				// is the point at which the decoder consumes it.
				release_spirale_glues(pb, ev.a)
			}
		} else {
			append(&pb.symbol_text, ev.symbol)
		}

	case .V:
		orig := ev.b
		pb.current_vertex = orig if orig >= 0 else ev.a
		resize_filled(&pb.vid, ev.a + 1, -1)
		if ev.a >= 0 && (ev.a >= len(pb.vertex_done) || !pb.vertex_done[ev.a]) {
			// Every V event fixes exactly one vertex; geometry steps alternate
			// between a triangle marker (zero vertices) and this.
			pb.geometry_vertices_done += 1
		}
		set_at(&pb.vertex_done, ev.a, true, false)
		if pb.phase == .GEOMETRY {
			pb.geometry_fixed_vertex = ev.a
		}
		update_named_table(pb, ebk.TABLE_VERTEX_DONE, ev.a, 1)
		if orig >= 0 {
			resize_filled(&pb.vertex_row_orig, ev.a + 1, -1)
			pb.vertex_row_orig[ev.a] = orig
			set_at(&pb.vertex_emit_of_orig, orig, ev.a, -1)
			// store encoded/correction value as [x,y,z,valid]
			for len(pb.vertex_rows) <= ev.a {
				append(&pb.vertex_rows, [4]f32{0, 0, 0, 0})
			}
			pb.vertex_rows[ev.a] = {ev.pos[0], ev.pos[1], ev.pos[2], 1}
		}

	case .MARK:
		mark := mark_value(ev.text)
		set_at(&pb.marks, ev.a, mark, 0)
		update_named_table(pb, ebk.TABLE_VERTEX_MARKS, ev.a, mark)
		pb.current_vertex = ev.a

	case .VID:
		set_at(&pb.vid, ev.a, ev.b, -1)
		if pb.mode == .DECOMPRESS && pb.decoder == .SPIRALE_REVERSI {
			// Spirale Reversi has no STATE events; track the highest assigned id.
			pb.last_vertex = max(pb.last_vertex, ev.b)
		}

	case .SET_TABLE:
		set_named_table(pb, ev.text, ev.a, ev.b)
		apply_table_set(pb, ev)

	case .PUSH:
		// Keep the connectivity stack separate from geometry's deferral stack;
		// mixing them made the STACK window jump during the geometry pass.
		if ev.text == ebk.TABLE_STACK {
			append(&pb.stack, ev.a)
		}
		push_table(pb, ev.text, ev.a)
		pb.current_corner = ev.a

	case .POP:
		if ev.text == ebk.TABLE_STACK && len(pb.stack) > 0 {
			pb.current_corner = pop(&pb.stack)
		}
		pop_table(pb, ev.text)

	case .GLUE:
		// A GLUE here is a connectivity gate attachment. The topology GLUES
		// table has its own SET TABLE events, so this must not add rows to it.
		clear_free_marker(pb, ev.a)
		clear_free_marker(pb, ev.b)
		link_edge_vertices(pb, ev.a, ev.b)
		pb.current_corner = ev.a

	case .ZIP:
		clear_free_marker(pb, ev.a)
		clear_free_marker(pb, ev.b)
		link_edge_vertices(pb, ev.a, ev.b)
		attach_triangle(pb, ev.a / 3)
		attach_triangle(pb, ev.b / 3)
		pb.zip_corner_a = ev.a
		pb.zip_corner_b = ev.b
		set_at(&pb.zips, ev.a, ev.c, -1)
		pb.current_corner = ev.a

	case .FREE:
		if ev.a >= 0 {
			marker: u8 = 1
			if ev.text == "RIGHT" {
				marker = 2
			}
			set_at(&pb.free, ev.a, marker, 0)
		}

	case .STATE:
		pb.last_tri = ev.a
		pb.last_vertex = ev.b

	case .CORRECTION:
		if ev.a >= 0 {
			set_at(&pb.corrections, ev.a, ev.pos, [3]f32{0, 0, 0})
			set_at(&pb.correction_set, ev.a, true, false)
			update_named_table(pb, ebk.TABLE_VERTICES, ev.a, ev.a)
		}

	case .HOLE:
		// HOLE is also emitted when a pending hole is reserved and for the outer
		// boundary. The visible HOLES table is driven by its SET TABLE events.
		pb.current_corner = ev.a
		if pb.mode == .DECOMPRESS && pb.decoder == .SPIRALE_REVERSI &&
		   pb.phase != .GEOMETRY {
			// Spirale Reversi reserves `b` ids for each border run and does not
			// emit a VID for every one; advance the visible last id by the run.
			if ev.b > 0 {
				pb.last_vertex += ev.b
			}
		}

	case .COMPONENT:
		if pb.mode == .DECOMPRESS && pb.phase != .GEOMETRY &&
		   pb.current_component >= 0 && pb.current_component != ev.a {
			// Previous component is finished: its remaining free edges are
			// real borders, so the fully decoded component can settle.
			attach_component(pb, pb.current_component)
			clear_free_markers(pb)
		}
		pb.current_component = ev.a
		pb.component_count = max(pb.component_count, ev.a + 1)
		update_named_table(pb, ebk.TABLE_COMPONENTS, ev.a, ev.b)

	case .TOPOLOGY:
		side: u8 = 'R'
		if len(ev.extra) > 0 { side = ev.extra[0] }
		append(&pb.topology_rows, [4]int{ev.a, ev.b, ev.c, 0})
		append(&pb.topology_sides, side)
		// keep generic table for compatibility/tests
		push_table(pb, ebk.TABLE_TOPOLOGY, ev.a)

	case .GATE:
		pb.current_corner = ev.b
		pb.current_step = ev.a

	case .DONE:
		pb.finished = true
		pb.playing = false
		clear_free_markers(pb)
		attach_all_triangles(pb)

	case .HEADER, .SOURCE, .CODEC, .TRIANGLES, .COMPONENTS, .NOTE:
		// Kept in the raw log and table views; no extra state to replay.

	case:
		// Metadata events are shown in the log panel; no table change needed.
	}

	// Any replayed event may change decoded/displayed positions (merges, vertex
	// snaps, phase, attachment). Invalidating here keeps the render cache honest.
	pb.state_serial += 1
	if update_status {
		set_playback_status(pb, ebk.trace_summary(ev))
	}
}

/*
The not-yet-consumed CLERS string in step order. Wrap&Zip reads it front to
back, while Spirale Reversi reads each component back to front, so the panel
simply drops every step that has already been read. The buffer is rebuilt
lazily when a symbol is consumed, which keeps seeking linear.
*/
remaining_symbols :: proc(pb: ^Playback) -> []u8 {
	if pb == nil {
		return nil
	}
	if pb.symbol_dirty {
		resize(&pb.symbol_remaining, 0)
		for symbol, i in pb.decode_symbols {
			if i < len(pb.decode_consumed) && pb.decode_consumed[i] {
				continue
			}
			append(&pb.symbol_remaining, symbol)
		}
		pb.symbol_dirty = false
	}
	return pb.symbol_remaining[:]
}

Traversal_Direction :: enum u8 {
	NONE,
	LEFT_TO_RIGHT,
	RIGHT_TO_LEFT,
}

// Direction the decoder walks the CLERS stream. The viewport uses this to show
// an explicit cue for Wrap&Zip, whose forward read is easy to miss.
traversal_direction :: proc(pb: ^Playback) -> Traversal_Direction {
	if pb == nil || pb.mode != .DECOMPRESS {
		return .NONE
	}
	return .LEFT_TO_RIGHT if pb.decoder == .WRAP_AND_ZIP else .RIGHT_TO_LEFT
}

find_table :: proc(pb: ^Playback, name: string) -> ^Alg_Table {
	for &table in pb.tables {
		if table.name == name {
			return &table
		}
	}
	return nil
}

/*
The visualizer intentionally shows a small, mode-specific set of tables. Other
trace tables still exist in `pb.tables` and remain available to code/tests; they
are just not opened as windows.
*/
visible_table_name :: proc(mode: ebk.Trace_Mode, decoder: ebk.Decoder_Kind, name: string) -> bool {
	switch name {
	case ebk.TABLE_SYMBOLS, ebk.TABLE_STACK:
		return true
	case ebk.TABLE_TOPOLOGY:
		return mode == .COMPRESS || (mode == .DECOMPRESS && decoder == .WRAP_AND_ZIP)
	case ebk.TABLE_VERTICES, ebk.TABLE_COMPONENTS:
		// Received tables: compression and both decompressors show them.
		return mode == .COMPRESS || mode == .DECOMPRESS
	case ebk.TABLE_GLUES:
		// Wrap & Zip consumes a received glues table; Spirale Reversi preloads
		// its topology glues instead.
		return mode == .DECOMPRESS
	case ebk.TABLE_HOLES, ebk.TABLE_PENDING_HOLES:
		return mode == .DECOMPRESS && decoder == .WRAP_AND_ZIP
	case ebk.TABLE_HANDLE_S:
		return mode == .DECOMPRESS && decoder == .SPIRALE_REVERSI
	}
	return false
}

ensure_table :: proc(pb: ^Playback, name: string, is_dynamic: bool) -> ^Alg_Table {
	if table := find_table(pb, name); table != nil {
		return table
	}
	append(&pb.tables, Alg_Table{name = name, is_dynamic = is_dynamic, last_index = -1})
	return &pb.tables[len(pb.tables) - 1]
}

set_named_table :: proc(pb: ^Playback, name: string, index, value: int) {
	table := ensure_table(pb, name, true)
	set_at(&table.values, index, value, -1)
	table.last_index = index
	table.last_value = value
}

// Semantic events only update tables the trace declared. That keeps the table
// manager faithful to DEF TABLE while still filling tables whose values are
// implied by T/TRI/V/... events instead of explicit SET TABLE lines.
update_named_table :: proc(pb: ^Playback, name: string, index, value: int) {
	table := find_table(pb, name)
	if table == nil {
		return
	}
	set_at(&table.values, index, value, -1)
	table.last_index = index
	table.last_value = value
}

push_table :: proc(pb: ^Playback, name: string, value: int) {
	table := ensure_table(pb, name, true)
	append(&table.values, value)
	table.last_index = len(table.values) - 1
	table.last_value = value
}

pop_table :: proc(pb: ^Playback, name: string) {
	table := ensure_table(pb, name, true)
	if len(table.values) == 0 {
		return
	}
	value := pop(&table.values)
	table.last_index = len(table.values)
	table.last_value = value
}

apply_table_set :: proc(pb: ^Playback, ev: ebk.Trace_Event) {
	switch ev.text {
	case "TRI_STEP":
		// The encoder table is 1-based; TRI events and playback use 0-based steps.
		step := max(ev.b - 1, 0)
		set_at(&pb.step_of_tri, ev.a, step, -1)
		set_at(&pb.tri_of_step, step, ev.a, -1)

	case "VERTEX_MARKS":
		set_at(&pb.marks, ev.a, ev.b, 0)
		set_at(&pb.vertex_done, ev.a, ev.b != 0, false)

	case "HOLE_LEN_OF_S", "HANDLE_S":
		set_at(&pb.hole_len, ev.a, ev.b, 0)

	case "GLUES":
		set_at(&pb.glues, ev.a, ev.b, -1)

	case "HOLES":
		set_at(&pb.holes, ev.a, ev.b, 0)

	case "VID":
		set_at(&pb.vid, ev.a, ev.b, -1)

	case:
		// Unknown tables are intentionally ignored; the raw log still shows them.
	}
}

/*
Wrap & zip attachment helpers. `attached` is only meaningful for decompressed
wrap & zip playback; compression and spirale reversi always draw final geometry.
*/
attach_triangle :: proc(pb: ^Playback, triangle: int) {
	if pb == nil || triangle < 0 {
		return
	}
	set_at(&pb.attached, triangle, true, false)
}

attach_component :: proc(pb: ^Playback, component: int) {
	if pb == nil || component < 0 {
		return
	}
	for tri in 0 ..< len(pb.attached) {
		if triangle_component(pb, tri) == component {
			pb.attached[tri] = true
		}
	}
}

attach_all_triangles :: proc(pb: ^Playback) {
	if pb == nil {
		return
	}
	for tri in 0 ..< len(pb.attached) {
		pb.attached[tri] = true
	}
}

/*
Replay-time vertex groups for wrap & zip. Corners are merged only when the
decoder actually links their edges (GLUE/ZIP), not from the final corner table.
That keeps wrapped copies of a vertex visually separate until the merge step.
*/
corner_group_root :: proc(pb: ^Playback, corner: int) -> int {
	if pb == nil || corner < 0 || corner >= len(pb.corner_parent) {
		return corner
	}
	root := corner
	for pb.corner_parent[root] >= 0 && pb.corner_parent[root] != root {
		root = pb.corner_parent[root]
	}
	c := corner
	for c != root {
		next := pb.corner_parent[c]
		if next < 0 {
			break
		}
		pb.corner_parent[c] = root
		c = next
	}
	pb.corner_parent[root] = root
	return root
}

corner_group_union :: proc(pb: ^Playback, a, b: int) {
	if pb == nil || a < 0 || b < 0 {
		return
	}
	if a >= len(pb.corner_parent) || b >= len(pb.corner_parent) {
		return
	}
	ra := corner_group_root(pb, a)
	rb := corner_group_root(pb, b)
	if ra == rb {
		return
	}
	// The older (smaller triangle id) group is authoritative. At a ZIP the
	// newer triangle's shared-edge corners move onto the older displayed edge,
	// and the older triangle never moves.
	ta, tb := ra / 3, rb / 3
	if ta < tb || (ta == tb && ra < rb) {
		pb.corner_parent[rb] = ra
	} else {
		pb.corner_parent[ra] = rb
	}
}

// A GLUE/ZIP links the edges opposite corners a and b. Both sides of that new
// edge become one vertex, so merge the corresponding endpoint corners. This is
// valid for gate attachment, seam glues, and wrapped-edge zips alike.
link_edge_vertices :: proc(pb: ^Playback, a, b: int) {
	if a < 0 || b < 0 {
		return
	}
	ca := ct.Corner(a)
	cb := ct.Corner(b)
	corner_group_union(pb, int(ct.next(ca)), int(ct.prev(cb)))
	corner_group_union(pb, int(ct.prev(ca)), int(ct.next(cb)))
}

clear_free_marker :: proc(pb: ^Playback, corner: int) {
	if pb != nil && corner >= 0 && corner < len(pb.free) {
		pb.free[corner] = 0
	}
}

clear_free_markers :: proc(pb: ^Playback) {
	if pb == nil {
		return
	}
	for &marker in pb.free {
		marker = 0
	}
}

// 0 = not marked, 1 = FREE_LEFT, 2 = FREE_RIGHT.
corner_free_marker :: proc(pb: ^Playback, corner: int) -> u8 {
	if pb == nil || corner < 0 || corner >= len(pb.free) {
		return 0
	}
	return pb.free[corner]
}

triangle_attached :: proc(pb: ^Playback, triangle: int) -> bool {
	if pb == nil || pb.mode != .DECOMPRESS || pb.decoder != .WRAP_AND_ZIP {
		return true
	}
	if triangle < 0 || triangle >= len(pb.attached) {
		return true
	}
	return pb.attached[triangle]
}

// True for the first triangle of a component. The Wrap & Zip viewport uses this
// to mark the initial gate edge, which has no FREE marker of its own on a
// boundary component.
triangle_is_initial :: proc(pb: ^Playback, triangle: int) -> bool {
	if pb == nil || triangle < 0 || triangle >= len(pb.initial_triangle) {
		return false
	}
	return pb.initial_triangle[triangle]
}

vertex_correction :: proc(pb: ^Playback, vertex: int) -> (correction: [3]f32, ok: bool) {
	if pb == nil || vertex < 0 || vertex >= len(pb.correction_set) {
		return {}, false
	}
	if !pb.correction_set[vertex] {
		return {}, false
	}
	return pb.corrections[vertex], true
}

visible_triangle :: proc(pb: ^Playback, triangle: int) -> bool {
	if triangle < 0 {
		return false
	}
	if pb.mode == .COMPRESS || pb.finished {
		return true
	}
	if pb.decoder == .WRAP_AND_ZIP {
		if pb.phase == .GEOMETRY {
			return true
		}
		comp := triangle_component(pb, triangle)
		if comp >= 0 && pb.current_component >= 0 {
			if comp < pb.current_component {
				return true
			}
			if comp > pb.current_component {
				return false
			}
		}
		step := -1
		if triangle < len(pb.step_of_tri) {
			step = pb.step_of_tri[triangle]
		}
		if step < 0 {
			return false
		}
		// The next triangle is created (TRI) right before its symbol is read,
		// so keep it visible while the current symbol is highlighted.
		return step <= pb.current_step + 1
	}
	// Spirale Reversi decodes components in trace order but walks each
	// component's steps backwards. Keep the start empty (no TRI applied yet),
	// show only already decoded components, and reveal triangles as their step
	// is reached from the end of the stream.
	if pb.phase == .GEOMETRY {
		return true
	}
	comp := triangle_component(pb, triangle)
	if comp >= 0 && pb.current_component >= 0 {
		if comp < pb.current_component {
			return true
		}
		if comp > pb.current_component {
			return false
		}
	}
	step := -1
	if triangle < len(pb.step_of_tri) {
		step = pb.step_of_tri[triangle]
	}
	if step < 0 {
		return false
	}
	return step >= pb.current_step if pb.reverse else step <= pb.current_step
}

// Component that owns a triangle, or -1 when the trace has not assigned one yet.
triangle_component :: proc(pb: ^Playback, triangle: int) -> int {
	if pb == nil || triangle < 0 || triangle >= len(pb.tri_component) {
		return -1
	}
	return pb.tri_component[triangle]
}

// True while the trace is decoding a different component than `triangle`.
triangle_is_context :: proc(pb: ^Playback, triangle: int) -> bool {
	if pb == nil || pb.mode != .DECOMPRESS || pb.component_count <= 1 {
		return false
	}
	comp := triangle_component(pb, triangle)
	return comp >= 0 && pb.current_component >= 0 && comp != pb.current_component
}

// CLERS operation of a triangle, but only once that operation has been applied.
operation_symbol :: proc(pb: ^Playback, triangle: int) -> u8 {
	if pb == nil || pb.current_step < 0 || triangle < 0 || triangle >= len(pb.step_of_tri) {
		return 0
	}
	step := pb.step_of_tri[triangle]
	if step < 0 || step >= len(pb.symbols) {
		return 0
	}
	applied := pb.finished || (pb.reverse ? step >= pb.current_step : step <= pb.current_step)
	return applied ? pb.symbols[step] : 0
}

mark_value :: proc(text: string) -> int {
	switch text {
	case "VISITED":
		return 1
	case "HOLE":
		return 2
	case:
		return 0
	}
}

count_marks :: proc(pb: ^Playback, value: int) -> int {
	count := 0
	for mark in pb.marks {
		if mark == value {
			count += 1
		}
	}
	return count
}

set_playback_status :: proc(pb: ^Playback, text: string) {
	pb.status_len = copy_text(pb.status[:], text)
}

// Grow a table to n entries, filling any new slots with `fill`.
resize_filled :: proc(a: ^[dynamic]$T, n: int, fill: T) {
	if n <= len(a^) {
		return
	}
	old := len(a^)
	resize(a, n)
	for i in old ..< n {
		a[i] = fill
	}
}

set_at :: proc(a: ^[dynamic]$T, index: int, value, fill: T) {
	resize_filled(a, index + 1, fill)
	a[index] = value
}
