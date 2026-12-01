package ebk_vis

import ebk "../ebk"

import "core:fmt"

Trace_Log :: ebk.Trace_Log

@(private)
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

	resize(&pb.step_of_tri, n_triangles)
	resize(&pb.tri_of_step, n_triangles)
	resize(&pb.symbols, n_triangles)
	resize(&pb.marks, n_vertices)
	resize(&pb.vertex_done, n_vertices)
	resize(&pb.vid, n_vertices)
	for i in 0 ..< len(pb.step_of_tri) {
		pb.step_of_tri[i] = -1
		pb.tri_of_step[i] = -1
		pb.symbols[i] = '?'
	}
	for i in 0 ..< len(pb.marks) {
		pb.marks[i] = 0
		pb.vid[i] = -1
	}
	pb.mode = log.mode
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

	case .TRI:
		if ev.b >= 0 {
			tri := int(ev.b / 3)
			ensure_int(&pb.tri_of_step, ev.a + 1, -1)
			ensure_int(&pb.step_of_tri, tri + 1, -1)
			pb.tri_of_step[ev.a] = tri
			pb.step_of_tri[tri] = ev.a
		}

	case .T:
		pb.current_step = ev.a
		pb.current_symbol = ev.symbol
		ensure_bytes(&pb.symbols, ev.a + 1, '?')
		pb.symbols[ev.a] = ev.symbol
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
		ensure_bool(&pb.vertex_done, ev.a + 1)
		ensure_int(&pb.vid, ev.a + 1, -1)
		pb.vertex_done[ev.a] = true

	case .MARK:
		ensure_int(&pb.marks, ev.a + 1, 0)
		pb.marks[ev.a] = mark_value(ev.text)
		pb.current_vertex = ev.a

	case .VID:
		ensure_int(&pb.vid, ev.a + 1, -1)
		pb.vid[ev.a] = ev.b

	case .SET_TABLE:
		apply_table_set(pb, ev)

	case .PUSH:
		append(&pb.stack, ev.a)
		pb.current_corner = ev.a

	case .POP:
		if len(pb.stack) > 0 {
			pb.current_corner = pop(&pb.stack)
		}

	case .GLUE:
		ensure_int(&pb.glues, ev.a + 1, -1)
		pb.glues[ev.a] = ev.b
		pb.current_corner = ev.a

	case .ZIP:
		ensure_int(&pb.zips, ev.a + 1, -1)
		pb.zips[ev.a] = ev.c
		pb.current_corner = ev.a

	case .HOLE:
		ensure_int(&pb.holes, ev.a + 1, 0)
		pb.holes[ev.a] = ev.b
		pb.current_corner = ev.a

	case .GATE:
		pb.current_corner = ev.b
		pb.current_step = ev.a

	case .DONE:
		pb.finished = true
		pb.playing = false

	case .HEADER, .SOURCE, .CODEC, .TRIANGLES, .COMPONENTS, .DEF_TABLE, .COMPONENT, .TOPOLOGY, .NOTE:
		// Kept in the raw log and table views; no extra state to replay.

	case:
		// Metadata events are shown in the log panel; no table change needed.
	}

	set_playback_status(pb, ebk.trace_summary(ev))
}

apply_table_set :: proc(pb: ^Playback, ev: ebk.Trace_Event) {
	switch ev.text {
	case "TRI_STEP":
		// The encoder table is 1-based; TRI events and playback use 0-based steps.
		step := max(ev.b - 1, 0)
		ensure_int(&pb.step_of_tri, ev.a + 1, -1)
		ensure_int(&pb.tri_of_step, step + 1, -1)
		pb.step_of_tri[ev.a] = step
		pb.tri_of_step[step] = ev.a

	case "VERTEX_MARKS":
		ensure_int(&pb.marks, ev.a + 1, 0)
		pb.marks[ev.a] = ev.b
		ensure_bool(&pb.vertex_done, ev.a + 1)
		pb.vertex_done[ev.a] = ev.b != 0

	case "HOLE_LEN_OF_S", "HANDLE_S":
		ensure_int(&pb.hole_len, ev.a + 1, 0)
		pb.hole_len[ev.a] = ev.b

	case "GLUES":
		ensure_int(&pb.glues, ev.a + 1, -1)
		pb.glues[ev.a] = ev.b

	case "HOLES":
		ensure_int(&pb.holes, ev.a + 1, 0)
		pb.holes[ev.a] = ev.b

	case "VID":
		ensure_int(&pb.vid, ev.a + 1, -1)
		pb.vid[ev.a] = ev.b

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
	if pb == nil {
		return
	}
	copy_text(pb.status[:], text)
	pb.status_len = min(len(text), len(pb.status) - 1)
}

ensure_int :: proc(a: ^[dynamic]int, n: int, fill: int) {
	if n <= len(a^) {
		return
	}
	old := len(a^)
	resize(a, n)
	for i in old ..< n {
		a[i] = fill
	}
}

ensure_bytes :: proc(a: ^[dynamic]u8, n: int, fill: u8) {
	if n <= len(a^) {
		return
	}
	old := len(a^)
	resize(a, n)
	for i in old ..< n {
		a[i] = fill
	}
}

ensure_bool :: proc(a: ^[dynamic]bool, n: int) {
	if n <= len(a^) {
		return
	}
	resize(a, n)
}
