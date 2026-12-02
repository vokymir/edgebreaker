package ebk_vis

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
	playing: bool,
	speed: f32,
	accum: f32,

	mode: ebk.Trace_Mode,
	phase: ebk.Trace_Phase,
	reverse: bool,
	finished: bool,

	phase_segments: [dynamic]Phase_Segment,

	current_step: int,
	current_symbol: u8,
	current_vertex: int,
	current_corner: int,
	current_triangle: int,

	// triangle -> step and step -> triangle (corner/3) mappings
	step_of_tri: [dynamic]int,
	tri_of_step: [dynamic]int,
	// CLERS symbols by step
	symbols: [dynamic]u8,
	symbol_text: [256]u8,
	symbol_len: int,

	marks: [dynamic]int,
	vertex_done: [dynamic]bool,
	vid: [dynamic]int,
	stack: [dynamic]int,
	glues: [dynamic]int,
	zips: [dynamic]int,
	holes: [dynamic]int,
	hole_len: [dynamic]int,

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
	set_playback_status(pb, "ready")
}

destroy_playback :: proc(pb: ^Playback) {
	if pb == nil {
		return
	}
	delete(pb.step_of_tri)
	delete(pb.tri_of_step)
	delete(pb.symbols)
	delete(pb.marks)
	delete(pb.vertex_done)
	delete(pb.vid)
	delete(pb.stack)
	delete(pb.glues)
	delete(pb.zips)
	delete(pb.holes)
	delete(pb.hole_len)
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

	resize_filled(&pb.step_of_tri, n_triangles, -1)
	resize_filled(&pb.tri_of_step, n_triangles, -1)
	resize_filled(&pb.symbols, n_triangles, '?')
	resize_filled(&pb.marks, n_vertices, 0)
	resize_filled(&pb.vertex_done, n_vertices, false)
	resize_filled(&pb.vid, n_vertices, -1)
	pb.mode = log.mode
	build_phase_segments(pb, log)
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
	// Stop at the first algorithm event so the initial state is visible.
	for ev, i in log.events {
		if ev.kind == .T || ev.kind == .DONE {
			pb.cursor = i - 1
			return
		}
		apply_playback_event(pb, ev)
		pb.cursor = i
	}
}

seek_playback :: proc(pb: ^Playback, log: ebk.Trace_Log, target: int) {
	prepare_playback(pb, log)
	end := min(max(target, 0), len(log.events) - 1)
	for i in 0 ..= end {
		apply_playback_event(pb, log.events[i])
		pb.cursor = i
	}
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

apply_playback_event :: proc(pb: ^Playback, ev: ebk.Trace_Event) {
	switch ev.kind {
	case .MODE:
		pb.mode = ebk.trace_mode_from_string(ev.text)

	case .DECODER:
		pb.reverse = ev.text == "SPIRALE_REVERSI"

	case .PHASE:
		pb.phase = ebk.trace_phase_from_string(ev.text)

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
			// SET TABLE TRI_STEP is 1-based; mirror it for traces that only emit
			// the semantic event.
			update_named_table(pb, ebk.TABLE_TRI_STEP, tri, ev.a + 1)
			update_named_table(pb, ebk.TABLE_TRI_DONE, tri, 1)
		}

	case .T:
		pb.current_step = ev.a
		pb.current_symbol = ev.symbol
		set_at(&pb.symbols, ev.a, ev.symbol, '?')
		update_named_table(pb, ebk.TABLE_SYMBOLS, ev.a, int(ev.symbol))
		pb.current_triangle = -1
		if ev.a >= 0 && ev.a < len(pb.tri_of_step) {
			pb.current_triangle = pb.tri_of_step[ev.a]
		}
		if pb.symbol_len < len(pb.symbol_text) - 1 {
			pb.symbol_text[pb.symbol_len] = ev.symbol
			pb.symbol_len += 1
			pb.symbol_text[pb.symbol_len] = 0
		}

	case .V:
		pb.current_vertex = ev.a
		resize_filled(&pb.vid, ev.a + 1, -1)
		set_at(&pb.vertex_done, ev.a, true, false)
		update_named_table(pb, ebk.TABLE_VERTEX_DONE, ev.a, 1)

	case .MARK:
		mark := mark_value(ev.text)
		set_at(&pb.marks, ev.a, mark, 0)
		update_named_table(pb, ebk.TABLE_VERTEX_MARKS, ev.a, mark)
		pb.current_vertex = ev.a

	case .VID:
		set_at(&pb.vid, ev.a, ev.b, -1)

	case .SET_TABLE:
		set_named_table(pb, ev.text, ev.a, ev.b)
		apply_table_set(pb, ev)

	case .PUSH:
		append(&pb.stack, ev.a)
		push_table(pb, ev.text, ev.a)
		pb.current_corner = ev.a

	case .POP:
		if len(pb.stack) > 0 {
			pb.current_corner = pop(&pb.stack)
		}
		pop_table(pb, ev.text)

	case .GLUE:
		set_at(&pb.glues, ev.a, ev.b, -1)
		update_named_table(pb, ebk.TABLE_GLUES, ev.a, ev.b)
		pb.current_corner = ev.a

	case .ZIP:
		set_at(&pb.zips, ev.a, ev.c, -1)
		pb.current_corner = ev.a

	case .HOLE:
		set_at(&pb.holes, ev.a, ev.b, 0)
		update_named_table(pb, ebk.TABLE_HOLES, ev.a, ev.b)
		pb.current_corner = ev.a

	case .COMPONENT:
		update_named_table(pb, ebk.TABLE_COMPONENTS, ev.a, ev.b)

	case .TOPOLOGY:
		update_named_table(pb, ebk.TABLE_TOPOLOGY, ev.a, ev.b)

	case .GATE:
		pb.current_corner = ev.b
		pb.current_step = ev.a

	case .DONE:
		pb.finished = true
		pb.playing = false

	case .HEADER, .SOURCE, .CODEC, .TRIANGLES, .COMPONENTS, .NOTE:
		// Kept in the raw log and table views; no extra state to replay.

	case:
		// Metadata events are shown in the log panel; no table change needed.
	}

	set_playback_status(pb, ebk.trace_summary(ev))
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
visible_table_name :: proc(mode: ebk.Trace_Mode, name: string) -> bool {
	switch name {
	case ebk.TABLE_SYMBOLS, ebk.TABLE_STACK, ebk.TABLE_COMPONENTS:
		return true
	case ebk.TABLE_TOPOLOGY:
		return mode == .COMPRESS
	case ebk.TABLE_GLUES, ebk.TABLE_HOLES, ebk.TABLE_HANDLE_S:
		return mode == .DECOMPRESS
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

visible_triangle :: proc(pb: ^Playback, triangle: int) -> bool {
	if triangle < 0 {
		return false
	}
	if pb.mode == .COMPRESS || pb.finished {
		return true
	}
	if pb.current_step < 0 {
		// Show the mesh before the first connectivity event. It is clearer than
		// an empty viewport, and geometry events still reveal their own details.
		return true
	}
	if pb.phase == .GEOMETRY {
		return true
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
