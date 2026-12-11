/*
Small file-level workflows shared by every front end (CLI, GUI, future WASM).

The runner owns no UI state and no multi-run policy: it loads a mesh, performs
one operation, and optionally writes a trace. Callers decide which operations
to run and how to present them.
*/
package ebk

import ct "../corner_table"

Step_Error :: enum u8 {
	NONE,
	CANNOT_LOAD,
	CANNOT_OPEN_TRACE,
	COMPRESSION_FAILED,
	DECOMPRESSION_FAILED,
	FAILED_WRITE,
}

// Load `source`, compress it, and write the result to `encoded`.
// An empty `trace_path` disables tracing.
compress_file :: proc(
	source: string,
	encoded: string,
	codec: Vertex_Codec_Kind,
	trace_path := "",
	print_report_on_mesh_diagnostics_failure := false,
	allocator := context.allocator,
	loc := #caller_location,
) -> Step_Error {
	table: ct.Corner_Table
	if !load_mesh(&table, source, allocator, loc) {
		return .CANNOT_LOAD
	}
	defer ct.destroy(&table, loc)

	w: Trace_Writer
	listener, trace_ok := open_trace(trace_path, source, &w)
	if !trace_ok {
		return .CANNOT_OPEN_TRACE
	}
	defer if w.f != nil {close_trace_writer(&w)}

	em, ok := compress(
		table,
		codec,
		listener,
		print_report_on_mesh_diagnostics_failure,
		allocator,
		loc,
	)
	if ok != .NONE {
		return .COMPRESSION_FAILED
	}
	defer destroy_em(em)

	if !write(em^, encoded, allocator, loc) {
		return .FAILED_WRITE
	}
	return trace_result(&w)
}

compress_table :: proc(
	t: ct.Corner_Table,
	codec: Vertex_Codec_Kind,
	print_report_on_mesh_diagnostics_failure := false,
	allocator := context.allocator,
	loc := #caller_location,
) -> (
	Step_Error,
	^Encoded_Mesh,
) {
	em, ok := compress(
		t,
		codec,
		Listener{},
		print_report_on_mesh_diagnostics_failure,
		allocator,
		loc,
	)
	if ok != .NONE {
		return .COMPRESSION_FAILED, {}
	}

	return .NONE, em
}

// Decode `encoded` into the caller-owned `t`.
decode_file :: proc(
	encoded: string,
	t: ^ct.Corner_Table,
	decoder: Decoder_Kind,
	trace_path := "",
	allocator := context.allocator,
	loc := #caller_location,
) -> Step_Error {
	em, ok := read(encoded, allocator, loc)
	if !ok {
		return .CANNOT_LOAD
	}
	defer destroy_em(em)

	w: Trace_Writer
	listener, trace_ok := open_trace(trace_path, encoded, &w)
	if !trace_ok {
		return .CANNOT_OPEN_TRACE
	}
	defer if w.f != nil {close_trace_writer(&w)}

	decompress(em^, t, decoder, listener, allocator, loc)
	return trace_result(&w)
}

decode_mesh :: proc(
	em: Encoded_Mesh,
	t: ^ct.Corner_Table,
	decoder: Decoder_Kind,
	trace_path := "",
	allocator := context.allocator,
	loc := #caller_location,
) -> Step_Error {
	w: Trace_Writer
	listener, trace_ok := open_trace(trace_path, "from_memory", &w)
	if !trace_ok {
		return .CANNOT_OPEN_TRACE
	}
	defer if w.f != nil {close_trace_writer(&w)}

	decompress(em, t, decoder, listener, allocator, loc)
	return trace_result(&w)
}

// Decode `encoded` and save the resulting mesh as an OBJ file.
decode_file_to_path :: proc(
	encoded: string,
	output: string,
	decoder: Decoder_Kind,
	trace_path := "",
	allocator := context.allocator,
	loc := #caller_location,
) -> Step_Error {
	table: ct.Corner_Table
	ct.init(&table, allocator, loc)
	defer ct.destroy(&table, loc)

	if step_err := decode_file(encoded, &table, decoder, trace_path, allocator, loc);
	   step_err != .NONE {
		return step_err
	}
	if !ct.save(table, output) {
		return .FAILED_WRITE
	}
	return .NONE
}

/*
A no-op listener is returned when tracing is disabled or no path was given.
The Trace_Writer must outlive the listener that points to it.
*/
open_trace :: proc(path, source: string, w: ^Trace_Writer) -> (listener: Listener, ok := true) {
	when !TRACE {
		return {}, true
	}
	if path == "" {
		return {}, true
	}
	f, err := open_trace_writer(path)
	if err != nil {
		return {}, false
	}
	w^ = f
	_ = write_trace_start(w, source)
	listener = {
		user_data = cast(rawptr)w,
		on_event  = trace_write_callback,
	}
	return
}

// Trace files are optional, but a partially written one is a failure.
trace_result :: proc(w: ^Trace_Writer) -> Step_Error {
	if w != nil && w.f != nil && !w.ok {
		return .FAILED_WRITE
	}
	return .NONE
}

@(private)
load_mesh :: proc(
	t: ^ct.Corner_Table,
	path: string,
	allocator := context.allocator,
	loc := #caller_location,
) -> bool {
	ct.init(t, allocator, loc)
	if !ct.load(t, path, allocator, loc) || !valid_mesh(t^) {
		ct.destroy(t, loc)
		return false
	}
	return true
}

@(private)
valid_mesh :: proc(t: ct.Corner_Table) -> bool {
	if len(t.pos) == 0 || len(t.c2v) < 3 || len(t.c2v) % 3 != 0 {
		return false
	}
	if len(t.op) != len(t.c2v) || len(t.v2c) != len(t.pos) {
		return false
	}
	for v in t.c2v {
		if v < 0 || int(v) >= len(t.pos) {
			return false
		}
	}
	return true
}
