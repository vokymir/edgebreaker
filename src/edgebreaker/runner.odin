/*
Runner-level workflows built on top of the edgebreaker package.

The CLI and the visualizer both use it: it loads a mesh (or an .ebk file), runs
the requested operation, and optionally writes an event trace. The visualizer
runs every decoder in one go and parses the logs back for playback, so no UI
code needs to know how compression is driven.
*/
package edgebreaker

import ct "../corner_table"

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

Kind :: enum u8 {
	COMPRESS,
	WRAP_AND_ZIP,
	SPIRALE_REVERSI,
}

kind_name :: proc(k: Kind) -> string {
	switch k {
	case .COMPRESS:
		return "COMPRESSION"
	case .WRAP_AND_ZIP:
		return "WRAP & ZIP"
	case .SPIRALE_REVERSI:
		return "SPIRALE REVERSI"
	}
	return "UNKNOWN"
}

kind_from_decoder :: proc(k: Decoder_Kind) -> Kind {
	switch k {
	case .WRAP_AND_ZIP:
		return .WRAP_AND_ZIP
	case .SPIRALE_REVERSI:
		return .SPIRALE_REVERSI
	}
	return .COMPRESS
}

result_file_suffix :: proc(k: Kind) -> string {
	switch k {
	case .COMPRESS:
		return "compress"
	case .WRAP_AND_ZIP:
		return "wrap_and_zip"
	case .SPIRALE_REVERSI:
		return "spirale_reversi"
	}
	return "unknown"
}

/******************************* SHARED PIPELINE ******************************/

// the runner never logs, the caller decides how to report
Step_Error :: enum u8 {
	NONE,
	CANNOT_LOAD,
	CANNOT_OPEN_TRACE,
	COMPRESSION_FAILED,
	DECOMPRESSION_FAILED,
	FAILED_WRITE,
}

// Load mesh at `source`, compress it, write result to `encoded`.
// empty trace_path => no trace
compress_file :: proc(
	source: string,
	encoded: string,
	codec: Vertex_Codec_Kind,
	trace_path := "",
	allocator := context.allocator,
	loc := #caller_location,
) -> Step_Error {
	table: ct.Corner_Table
	ct.init(&table, allocator, loc)
	defer ct.destroy(&table, loc)
	if !load_mesh(&table, source, allocator, loc) {
		return .CANNOT_LOAD
	}

	w: Trace_Writer
	listener, trace_ok := open_trace(trace_path, source, &w)
	if !trace_ok {
		return .CANNOT_OPEN_TRACE
	}
	defer if w.f != nil {close_trace_writer(&w)}

	em, ok := compress(table, codec, listener, allocator, loc)
	if ok != .NONE {
		return .COMPRESSION_FAILED
	}
	defer destroy_em(em)

	if !write(em^, encoded, allocator, loc) {
		return .FAILED_WRITE
	}
	if w.f != nil && !w.ok {
		return .FAILED_WRITE
	}
	return .NONE
}

// read `encoded` and decode it into t (initialized by caller), saving is up
// to the caller. empty trace_path => no trace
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

	if w.f != nil && !w.ok {
		return .FAILED_WRITE
	}
	return .NONE
}

// Read `encoded`, decode it, and save the resulting mesh as an OBJ file.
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
Returns a no-op listener when no trace path was requested or when this build has
tracing disabled. The Trace_Writer must be owned by the caller: the listener
stores a pointer to it and would otherwise refer to a dead stack slot.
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

/******************************* VISUALIZER RUN *******************************/

Result :: struct {
	kind:          Kind,
	label:         string,
	log_path:      string,
	mesh_path:     string,
	log:           Trace_Log,
	mesh:          ct.Corner_Table,
	error_message: string,
	ok:            bool,
}

Results :: struct {
	results:       [dynamic]Result,
	source_path:   string,
	output_dir:    string,
	error_message: string,
	ok:            bool,
}

run :: proc(
	source_path: string,
	output_dir: string,
	allocator := context.allocator,
	loc := #caller_location,
) -> Results {
	res := Results {
		ok = true,
	}
	res.results = make([dynamic]Result, 0, 3, allocator, loc)
	res.source_path = clone_owned_string(source_path, allocator, loc)
	res.output_dir = clone_owned_string(output_dir, allocator, loc)

	fail :: proc(
		r: ^Results,
		message: string,
		allocator := context.allocator,
		loc := #caller_location,
	) {
		r.ok = false
		r.error_message = clone_owned_string(message, allocator, loc)
	}

	when !TRACE {
		fail(&res, "trace support is disabled; rebuild with -define:TRACE=true", allocator, loc)
		return res
	}

	if res.source_path == "" {
		fail(&res, "no OBJ file selected", allocator, loc)
		return res
	}
	if !is_obj_path(res.source_path) {
		fail(&res, "selected file is not an .obj file", allocator, loc)
		return res
	}
	if !os.is_file(res.source_path) {
		fail(&res, fmt.tprintf("file does not exist: %s", res.source_path), allocator, loc)
		return res
	}
	if res.output_dir == "" {
		fail(&res, "no output directory configured", allocator, loc)
		return res
	}
	if err := os.make_directory_all(res.output_dir); err != nil {
		fail(&res, fmt.tprintf("cannot create output directory: %v", err), allocator, loc)
		return res
	}

	stem := os.stem(res.source_path)
	if stem == "" {
		stem = "mesh"
	}

	encoded_path := join_path(res.output_dir, fmt.tprintf("%s.ebk", stem), allocator, loc)
	defer delete(encoded_path, allocator, loc)
	compress_log_path := log_path(res.output_dir, stem, .COMPRESS, allocator, loc)
	defer delete(compress_log_path, allocator, loc)

	if step_err := compress_file(
		res.source_path,
		encoded_path,
		.RAW,
		compress_log_path,
		allocator,
		loc,
	); step_err != .NONE {
		fail(&res, fmt.tprintf("compression failed: %v", step_err), allocator, loc)
		append_compression_failure(&res, compress_log_path, res.error_message, allocator, loc)
		return res
	}

	// The input mesh is also a useful playback target: it is the state being
	// consumed by the encoder.
	append_compression_result(&res, res.source_path, compress_log_path, allocator, loc)

	for decoder in Decoder_Kind {
		append_decode_result(&res, encoded_path, stem, decoder, allocator, loc)
	}

	return res
}

destroy_results :: proc(r: ^Results, allocator := context.allocator, loc := #caller_location) {
	if r == nil {
		return
	}
	for &result in r.results {
		destroy_result(&result, allocator, loc)
	}
	delete(r.results, loc)
	delete_owned_string(r.source_path, allocator, loc)
	delete_owned_string(r.output_dir, allocator, loc)
	delete_owned_string(r.error_message, allocator, loc)
	r^ = {}
}

destroy_result :: proc(r: ^Result, allocator := context.allocator, loc := #caller_location) {
	if r == nil {
		return
	}
	destroy_trace_log(&r.log, allocator, loc)
	ct.destroy(&r.mesh, loc)
	delete_owned_string(r.label, allocator, loc)
	delete_owned_string(r.log_path, allocator, loc)
	delete_owned_string(r.mesh_path, allocator, loc)
	delete_owned_string(r.error_message, allocator, loc)
	r^ = {}
}

append_compression_result :: proc(
	res: ^Results,
	source_path: string,
	log_path: string,
	allocator := context.allocator,
	loc := #caller_location,
) {
	r := Result {
		kind  = .COMPRESS,
		label = clone_owned_string(kind_name(.COMPRESS), allocator, loc),
	}
	r.ok = true
	r.log_path = clone_owned_string(log_path, allocator, loc)
	r.mesh_path = clone_owned_string(source_path, allocator, loc)

	loaded, load_ok := load_trace(log_path, allocator, loc)
	r.log = loaded
	if !load_ok || len(r.log.issues) > 0 {
		r.ok = false
		message := "cannot read compression trace"
		if len(r.log.issues) > 0 {
			message = r.log.issues[0]
		}
		r.error_message = clone_owned_string(message, allocator, loc)
	}

	if load_mesh(&r.mesh, source_path, allocator, loc) {
		// ok
	} else {
		r.ok = false
		if r.error_message == "" {
			r.error_message = clone_owned_string("cannot load source mesh for rendering", allocator, loc)
		}
	}
	append(&res.results, r, loc)
}

append_compression_failure :: proc(
	res: ^Results,
	log_path: string,
	message: string,
	allocator := context.allocator,
	loc := #caller_location,
) {
	r := Result {
		kind  = .COMPRESS,
		label = clone_owned_string(kind_name(.COMPRESS), allocator, loc),
	}
	r.error_message = clone_owned_string(message, allocator, loc)
	r.log_path = clone_owned_string(log_path, allocator, loc)
	ct.init(&r.mesh, allocator, loc)
	append(&res.results, r, loc)
}

append_decode_result :: proc(
	res: ^Results,
	encoded_path: string,
	stem: string,
	decoder: Decoder_Kind,
	allocator := context.allocator,
	loc := #caller_location,
) {
	kind := kind_from_decoder(decoder)
	suffix := result_file_suffix(kind)

	r := Result {
		kind  = kind,
		label = clone_owned_string(kind_name(kind), allocator, loc),
	}
	r.ok = true
	r.log_path = join_path(
		res.output_dir,
		fmt.tprintf("%s.%s.trace.log", stem, suffix),
		allocator,
		loc,
	)
	r.mesh_path = join_path(res.output_dir, fmt.tprintf("%s.%s.obj", stem, suffix), allocator, loc)
	ct.init(&r.mesh, allocator, loc)

	if step_err := decode_file(encoded_path, &r.mesh, decoder, r.log_path, allocator, loc);
	   step_err != .NONE {
		r.ok = false
		r.error_message = clone_owned_string(fmt.tprintf("decompression failed: %v", step_err), allocator, loc)
	} else if !ct.save(r.mesh, r.mesh_path) {
		r.ok = false
		r.error_message = clone_owned_string("cannot write decoded OBJ", allocator, loc)
	}

	loaded, load_ok := load_trace(r.log_path, allocator, loc)
	r.log = loaded
	if !load_ok || len(r.log.issues) > 0 {
		r.ok = false
		message := "cannot read decoder trace"
		if len(r.log.issues) > 0 {
			message = r.log.issues[0]
		}
		if r.error_message == "" {
			r.error_message = clone_owned_string(message, allocator, loc)
		}
	}

	append(&res.results, r, loc)
}

/********************************** HELPERS ***********************************/

load_mesh :: proc(
	t: ^ct.Corner_Table,
	path: string,
	allocator := context.allocator,
	loc := #caller_location,
) -> bool {
	clear(&t.pos)
	clear(&t.c2v)
	clear(&t.op)
	clear(&t.v2c)
	if !ct.load(t, path) {
		return false
	}
	return valid_mesh(t^)
}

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

is_obj_path :: proc(path: string) -> bool {
	switch os.ext(path) {
	case ".obj", ".OBJ", ".Obj", ".oBj":
		return true
	case:
		return false
	}
}

join_path :: proc(
	dir, name: string,
	allocator := context.allocator,
	loc := #caller_location,
) -> string {
	if dir == "" {
		return strings.clone(name, allocator, loc) or_else ""
	}
	return filepath.join({dir, name}, allocator) or_else ""
}

log_path :: proc(
	dir: string,
	stem: string,
	kind: Kind,
	allocator := context.allocator,
	loc := #caller_location,
) -> string {
	// fmt.tprintf uses the temporary allocator; join_path clones what it needs.
	name := fmt.tprintf("%s.%s.trace.log", stem, result_file_suffix(kind))
	return join_path(dir, name, allocator, loc)
}
