package main

import "core:bufio"
import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// Reads one run_*.jsonl log and aggregates it into two readable reports:
//   diagnose() -> what the input meshes are, and where/why the pipeline failed
//   analyse()  -> how fast it was and how well it compressed
//
// Both walk the log once and keep only per-file state plus counters, so memory
// is bounded by the number of files (not records).

LOG_PREFIX :: "run_"
LOG_EXT :: ".jsonl"
SAMPLE_LIMIT :: 10

Log_Codec :: enum u8 {
	UNKNOWN,
	RAW,
	DELTA_PARALLELOGRAM,
}

Log_Decoder :: enum u8 {
	UNKNOWN,
	WRAP_AND_ZIP,
	SPIRALE_REVERSI,
}

// Mirror of mesh_diagnose.Mesh_Difference; the log stores the enum name.
Mesh_Diff :: enum u8 {
	UNKNOWN,
	NONE,
	VERTEX_COUNT,
	TRIANGLE_COUNT,
	EDGE_COUNT,
	BORDER,
	COMPONENT_COUNT,
	BOUNDARY_LOOP_COUNT,
	CLOSED,
	MANIFOLD,
	ORIENTED,
	NON_FINITE_VERTICES,
	DEGENERATE_TRIANGLES,
	DUPLICATE_TRIANGLES,
	NON_MANIFOLD_EDGES,
	SAME_DIRECTION_EDGES,
	UNREFERENCED_VERTICES,
	RANK_HISTOGRAM,
	TOPOLOGY_SIGNATURE,
	GEOMETRY_SIGNATURE,
}

Failure_Detail :: enum u8 {
	UNKNOWN,
	NONE,
	CANNOT_LOAD,
	CANNOT_OPEN_TRACE,
	COMPRESSION_FAILED,
	DECOMPRESSION_FAILED,
	FAILED_WRITE,
	NON_FINITE,
	DEGENERATE,
	DUPLICATE,
	NON_ORIENTABLE,
	NONMANIFOLD_EDGE,
	NONMANIFOLD_VERTEX,
	UNREFERENCED,
}

// Superset of every record written by storing.odin. Missing JSON fields keep
// their zero value, so one struct can decode all event kinds.
Log_Record :: struct {
	file:               string,
	event:              string,
	out:                string,
	ok:                 bool,
	error:              string,
	codec:              string,
	decoder:            string,
	ns:                 i64,
	symbols:            int,
	vertices:           int,
	topology:           int,
	components:         int,
	triangles:          int,
	edges:              int,
	boundary_loops:     int,
	signature:          u64,
	geometry_signature: u64,
	closed:             bool,
	manifold:           bool,
	oriented:           bool,
	border:             int,
	non_finite:         int,
	degenerate:         int,
	duplicate:          int,
	same_dir:           int,
	nonmanifold_edges:  int,
	nonmanifold_verts:  int,
	unreferenced:       int,
	obj_bytes:          i64,
	kind:               string,
	count:              int,
	first:              int,
	bytes:              i64,
	source_bytes:       i64,
	equal:              bool,
	difference:         string,
	success:            bool,
	exit_code:          int,
	err:                string,
	stderr:             string,
	compressions:       int,
	decompressions:     int,
	failures:           int,
	equalities:         int,
	elapsed_ns:         i64,
	schema_version:     int,
	timestamp:          i64,
	asset_root:         string,
	force:              bool,
	git_commit:         string,
	odin_version:       string,
	build_mode:         string,
	odin_debug:         bool,
}

Record_Visitor :: proc(user: rawptr, rec: ^Log_Record)

// ---- draco comparison ----

CMP_CODECS :: [?]Log_Codec{.RAW, .DELTA_PARALLELOGRAM}
CMP_DECODERS :: [?]Log_Decoder{.WRAP_AND_ZIP, .SPIRALE_REVERSI}

// Exclusive upper bounds of the input-size groups; bigger files land in a last open group.
SIZE_LIMITS :: [?]i64{1 << 10, 10 << 10, 100 << 10, 1 << 20, 10 << 20}

Cmp_Enc :: struct {
	ok:    bool, // compress succeeded
	ns:    i64,
	saved: bool, // file written
	bytes: i64,
}

Cmp_Dec :: struct {
	ok: bool,
	ns: i64,
}

Cmp_File :: struct {
	source_bytes: i64,
	enc:          [Log_Codec]Cmp_Enc,
	dec:          [Log_Codec][Log_Decoder]Cmp_Dec,
	dr_enc_ok:    bool,
	dr_enc_ns:    i64,
	dr_bytes:     i64,
	dr_dec_ok:    bool,
	dr_dec_ns:    i64,
	ext_enc:      [Log_Codec]Cmp_Enc,
	ext_dec:      [Log_Codec][Log_Decoder]Cmp_Dec,
}

Cmp_Enc_Group :: struct {
	pairs:       int,
	source:      i64,
	ebk_bytes:   i64,
	dr_bytes:    i64,
	ebk_pct:     f64, // sum of per-file encoded/source in %
	dr_pct:      f64,
	ebk_smaller: int,
	ebk_ns:      i64,
	dr_ns:       i64,
	ebk_faster:  int,
}

// decode time, ebk(codec, decoder) vs draco, over files where both decoded
Cmp_Dec_Group :: struct {
	pairs:      int,
	ebk_ns:     i64,
	dr_ns:      i64,
	ebk_faster: int,
}

Cmp_Group :: struct {
	files:    int,
	draco_ok: int,
	ebk_ok:   [Log_Codec]int,
	enc:      [Log_Codec]Cmp_Enc_Group,
	dec:      [Log_Codec][Log_Decoder]Cmp_Dec_Group,
}


// Resolves the log to read: an explicit .jsonl path, or the newest run_*.jsonl
// in `dir`. Picking one log keeps totals for a single suite run exact.
resolve_log :: proc(dir: string) -> (path: string, ok: bool) {
	if filepath.ext(dir) == LOG_EXT {
		return strings.clone(dir), true
	}

	walker := os.walker_create(dir)
	defer os.walker_destroy(&walker)

	best_name := ""
	best_path: string
	for info in os.walker_walk(&walker) {
		if _, werr := os.walker_error(&walker); werr != nil {continue}
		if info.type == .Directory {
			os.walker_skip_dir(&walker)
			continue
		}
		if filepath.ext(info.name) != LOG_EXT {continue}
		if !strings.has_prefix(info.name, LOG_PREFIX) {continue}
		if best_name == "" || strings.compare(info.name, best_name) > 0 {
			delete(best_name)
			delete(best_path)
			best_name = strings.clone(info.name)
			best_path = strings.clone(info.fullpath)
		}
	}
	delete(best_name)
	if best_path == "" {return "", false}
	return best_path, true
}

for_each_record :: proc(path: string, user: rawptr, visit: Record_Visitor) -> (records: int) {
	f, ferr := os.open(path)
	if ferr != os.ERROR_NONE {return 0}
	defer os.close(f)

	br: bufio.Reader
	bufio.reader_init(&br, io.to_reader(os.to_stream(f)))
	defer bufio.reader_destroy(&br)

	for {
		line, lerr := bufio.reader_read_string(&br, '\n', context.temp_allocator)
		line = strings.trim_space(line)
		if len(line) > 0 {
			rec: Log_Record
			saved_allocator := context.allocator
			uerr := json.unmarshal_string(line, &rec, allocator = context.temp_allocator)
			context.allocator = saved_allocator
			if uerr == nil {
				records += 1
				visit(user, &rec)
			}
		}
		free_all(context.temp_allocator)
		if lerr != nil {break}
	}
	return
}

parse_codec :: proc(s: string) -> Log_Codec {
	switch s {
	case "RAW":
		return .RAW
	case "DELTA_PARALLELOGRAM":
		return .DELTA_PARALLELOGRAM
	}
	return .UNKNOWN
}

parse_decoder :: proc(s: string) -> Log_Decoder {
	switch s {
	case "WRAP_AND_ZIP":
		return .WRAP_AND_ZIP
	case "SPIRALE_REVERSI":
		return .SPIRALE_REVERSI
	}
	return .UNKNOWN
}

parse_status :: proc(s: string) -> Failure_Detail {
	switch s {
	case "NONE":
		return .NONE
	case "CANNOT_LOAD":
		return .CANNOT_LOAD
	case "CANNOT_OPEN_TRACE":
		return .CANNOT_OPEN_TRACE
	case "COMPRESSION_FAILED":
		return .COMPRESSION_FAILED
	case "DECOMPRESSION_FAILED":
		return .DECOMPRESSION_FAILED
	case "FAILED_WRITE":
		return .FAILED_WRITE
	}
	return .UNKNOWN
}

parse_problem :: proc(s: string) -> Failure_Detail {
	switch s {
	case "non_finite":
		return .NON_FINITE
	case "degenerate":
		return .DEGENERATE
	case "duplicate":
		return .DUPLICATE
	case "same_dir":
		return .NON_ORIENTABLE
	case "nonmanifold_edge":
		return .NONMANIFOLD_EDGE
	case "nonmanifold_vertex":
		return .NONMANIFOLD_VERTEX
	case "unreferenced":
		return .UNREFERENCED
	}
	return .UNKNOWN
}

parse_difference :: proc(s: string) -> Mesh_Diff {
	switch s {
	case "", "Unknown":
		return .UNKNOWN
	case "None":
		return .NONE
	case "Vertex_Count":
		return .VERTEX_COUNT
	case "Triangle_Count":
		return .TRIANGLE_COUNT
	case "Edge_Count":
		return .EDGE_COUNT
	case "Border":
		return .BORDER
	case "Component_Count":
		return .COMPONENT_COUNT
	case "Boundary_Loop_Count":
		return .BOUNDARY_LOOP_COUNT
	case "Closed":
		return .CLOSED
	case "Manifold":
		return .MANIFOLD
	case "Oriented":
		return .ORIENTED
	case "Non_Finite_Vertices":
		return .NON_FINITE_VERTICES
	case "Degenerate_Triangles":
		return .DEGENERATE_TRIANGLES
	case "Duplicate_Triangles":
		return .DUPLICATE_TRIANGLES
	case "Non_Manifold_Edges":
		return .NON_MANIFOLD_EDGES
	case "Same_Direction_Edges":
		return .SAME_DIRECTION_EDGES
	case "Unreferenced_Vertices":
		return .UNREFERENCED_VERTICES
	case "Rank_Histogram":
		return .RANK_HISTOGRAM
	case "Topology_Signature":
		return .TOPOLOGY_SIGNATURE
	case "Geometry_Signature":
		return .GEOMETRY_SIGNATURE
	}
	return .UNKNOWN
}

detail_label :: proc(d: Failure_Detail) -> string {
	switch d {
	case .UNKNOWN:
		return "unknown"
	case .NONE:
		return "none"
	case .CANNOT_LOAD:
		return "cannot load mesh"
	case .CANNOT_OPEN_TRACE:
		return "cannot open trace file"
	case .COMPRESSION_FAILED:
		return "encoder rejected the mesh"
	case .DECOMPRESSION_FAILED:
		return "decoder failed"
	case .FAILED_WRITE:
		return "failed to write output"
	case .NON_FINITE:
		return "non-finite vertices"
	case .DEGENERATE:
		return "degenerate triangles"
	case .DUPLICATE:
		return "duplicate triangles"
	case .NON_ORIENTABLE:
		return "non-orientable / inconsistent edge direction"
	case .NONMANIFOLD_EDGE:
		return "non-manifold edges"
	case .NONMANIFOLD_VERTEX:
		return "non-manifold vertices"
	case .UNREFERENCED:
		return "unreferenced vertices"
	}
	return "unknown"
}

codec_label :: proc(c: Log_Codec) -> string {
	switch c {
	case .RAW:
		return "RAW"
	case .DELTA_PARALLELOGRAM:
		return "DELTA_PARALLELOGRAM"
	case .UNKNOWN:
		return "UNKNOWN"
	}
	return "UNKNOWN"
}

decoder_label :: proc(d: Log_Decoder) -> string {
	switch d {
	case .WRAP_AND_ZIP:
		return "WRAP_AND_ZIP"
	case .SPIRALE_REVERSI:
		return "SPIRALE_REVERSI"
	case .UNKNOWN:
		return "UNKNOWN"
	}
	return "UNKNOWN"
}

diff_label :: proc(d: Mesh_Diff) -> string {
	switch d {
	case .UNKNOWN:
		return "not recorded"
	case .NONE:
		return "none"
	case .VERTEX_COUNT:
		return "vertex count"
	case .TRIANGLE_COUNT:
		return "triangle count"
	case .EDGE_COUNT:
		return "edge count"
	case .BORDER:
		return "border edge count"
	case .COMPONENT_COUNT:
		return "component count"
	case .BOUNDARY_LOOP_COUNT:
		return "boundary loop count"
	case .CLOSED:
		return "closed/open flag"
	case .MANIFOLD:
		return "manifold flag"
	case .ORIENTED:
		return "oriented flag"
	case .NON_FINITE_VERTICES:
		return "non-finite vertices"
	case .DEGENERATE_TRIANGLES:
		return "degenerate triangles"
	case .DUPLICATE_TRIANGLES:
		return "duplicate triangles"
	case .NON_MANIFOLD_EDGES:
		return "non-manifold edges"
	case .SAME_DIRECTION_EDGES:
		return "same-direction edges"
	case .UNREFERENCED_VERTICES:
		return "unreferenced vertices"
	case .RANK_HISTOGRAM:
		return "vertex rank histogram"
	case .TOPOLOGY_SIGNATURE:
		return "topology signature"
	case .GEOMETRY_SIGNATURE:
		return "geometry signature"
	}
	return "unknown"
}

// First check that fails, in the same order check_mesh uses.
first_mesh_error :: proc(rec: ^Log_Record) -> Failure_Detail {
	switch {
	case rec.non_finite > 0:
		return .NON_FINITE
	case rec.degenerate > 0:
		return .DEGENERATE
	case rec.duplicate > 0:
		return .DUPLICATE
	case rec.nonmanifold_edges > 0:
		return .NONMANIFOLD_EDGE
	case rec.nonmanifold_verts > 0:
		return .NONMANIFOLD_VERTEX
	case rec.same_dir > 0:
		return .NON_ORIENTABLE
	case rec.unreferenced > 0:
		return .UNREFERENCED
	}
	return .NONE
}

mesh_error_count :: proc(rec: ^Log_Record, d: Failure_Detail) -> int {
	switch d {
	case .NON_FINITE:
		return rec.non_finite
	case .DEGENERATE:
		return rec.degenerate
	case .DUPLICATE:
		return rec.duplicate
	case .NONMANIFOLD_EDGE:
		return rec.nonmanifold_edges
	case .NONMANIFOLD_VERTEX:
		return rec.nonmanifold_verts
	case .NON_ORIENTABLE:
		return rec.same_dir
	case .UNREFERENCED:
		return rec.unreferenced
	case .UNKNOWN,
	     .NONE,
	     .CANNOT_LOAD,
	     .CANNOT_OPEN_TRACE,
	     .COMPRESSION_FAILED,
	     .DECOMPRESSION_FAILED,
	     .FAILED_WRITE:
		return 0
	}
	return 0
}

signal_name :: proc(code: int) -> string {
	when ODIN_OS == .Linux {
		switch code {
		case 4:
			return "SIGILL (Odin assertion)"
		case 6:
			return "SIGABRT"
		case 8:
			return "SIGFPE"
		case 9:
			return "SIGKILL"
		case 11:
			return "SIGSEGV"
		case 15:
			return "SIGTERM"
		}
	}
	return ""
}

exit_label :: proc(code: int) -> string {
	if code == 0 {return "exit 0 (success)"}
	if name := signal_name(code); name != "" {
		return fmt.tprintf("signal %d %s", code, name)
	}
	return fmt.tprintf("exit code %d", code)
}

percent :: proc(part, total: int) -> f64 {
	if total <= 0 {return 0}
	return 100.0 * f64(part) / f64(total)
}

// ---- shared sample list ----

Sample :: struct {
	file:   string,
	reason: string,
}

add_sample :: proc(list: ^[dynamic]Sample, file, reason: string) {
	if len(list) >= SAMPLE_LIMIT {return}
	append(list, Sample{file = strings.clone(file), reason = strings.clone(reason)})
}

destroy_samples :: proc(list: ^[dynamic]Sample) {
	for s in list {
		delete(s.file)
		delete(s.reason)
	}
	delete(list^)
	list^ = nil
}

print_samples :: proc(list: []Sample) {
	if len(list) == 0 {
		fmt.println("    (none)")
		return
	}
	for s, i in list {
		fmt.printf("    %d. %s\n       reason: %s\n", i + 1, s.file, s.reason)
	}
}

// ---- diagnose ----

Equality_Key :: struct {
	codec:   Log_Codec,
	decoder: Log_Decoder,
}

File_State :: struct {
	seen:             bool,
	skipped:          bool,
	has_diag:         bool,
	valid:            bool,
	closed:           bool,
	first_error:      Failure_Detail,
	load_failed:      bool,
	comp_attempts:    int,
	comp_successes:   int,
	comp_failures:    int,
	first_comp_error: Failure_Detail,
	dec_attempts:     int,
	dec_failures:     int,
	eq_failures:      int,
	crashed:          bool,
	exit_known:       bool,
	exit_code:        int,
}

Diagnosis :: struct {
	log_path:                   string,
	records:                    int,
	files_found:                int,
	files_skipped:              int,
	loaded_ok:                  int,
	loaded_failed:              int,
	diagnosed:                  int,
	valid:                      int,
	invalid:                    int,
	valid_closed:               int,
	valid_open:                 int,
	invalid_manifold:           int,
	invalid_oriented:           int,
	invalid_reasons:            map[Failure_Detail]int,
	completed:                  int,
	crashed:                    int,
	crashed_before_compression: int,
	crashed_after_compression:  int,
	no_exit:                    int,
	exit_codes:                 map[int]int,
	comp_attempts:              int,
	comp_ok:                    int,
	comp_failed:                int,
	comp_fail_reasons:          map[Failure_Detail]int,
	valid_compressed:           int,
	valid_compression_failed:   int,
	valid_no_compression:       int,
	invalid_compressed:         int,
	invalid_compression_failed: int,
	invalid_no_compression:     int,
	valid_uncompressed_reasons: map[Failure_Detail]int,
	dec_attempts:               int,
	dec_ok:                     int,
	dec_failed:                 int,
	dec_fail_reasons:           map[Failure_Detail]int,
	eq_checked:                 int,
	eq_same:                    int,
	eq_different:               int,
	eq_checked_by:              map[Equality_Key]int,
	eq_diff_by:                 map[Equality_Key]int,
	eq_diff_props:              map[Mesh_Diff]int,
	files:                      map[string]File_State,
	last_codec:                 Log_Codec,
	last_decoder:               Log_Decoder,
	invalid_samples:            [dynamic]Sample,
	comp_fail_samples:          [dynamic]Sample,
	load_fail_samples:          [dynamic]Sample,
	crash_before_samples:       [dynamic]Sample,
	crash_after_samples:        [dynamic]Sample,
	eq_fail_samples:            [dynamic]Sample,
}

diagnose :: proc(dir := ".") -> (d: Diagnosis) {
	path, ok := resolve_log(dir)
	if !ok {
		fmt.eprintln("diagnose: no run_*.jsonl log found")
		return
	}

	d.log_path = path
	d.invalid_reasons = make(map[Failure_Detail]int)
	d.exit_codes = make(map[int]int)
	d.comp_fail_reasons = make(map[Failure_Detail]int)
	d.valid_uncompressed_reasons = make(map[Failure_Detail]int)
	d.dec_fail_reasons = make(map[Failure_Detail]int)
	d.eq_checked_by = make(map[Equality_Key]int)
	d.eq_diff_by = make(map[Equality_Key]int)
	d.eq_diff_props = make(map[Mesh_Diff]int)
	d.files = make(map[string]File_State)
	d.invalid_samples = make([dynamic]Sample)
	d.comp_fail_samples = make([dynamic]Sample)
	d.load_fail_samples = make([dynamic]Sample)
	d.crash_before_samples = make([dynamic]Sample)
	d.crash_after_samples = make([dynamic]Sample)
	d.eq_fail_samples = make([dynamic]Sample)

	d.records = for_each_record(path, &d, diagnose_visit)

	// Per-file decisions are made once every record has been seen.
	for _, state in d.files {
		if !state.seen {continue}
		finalize_file(&d, state)
	}
	return
}

diagnose_visit :: proc(user: rawptr, rec: ^Log_Record) {
	d := (^Diagnosis)(user)

	// Every event carries a file; track per-file state through a value map.
	if rec.file != "" {
		state, exists := d.files[rec.file]
		state.seen = true
		diagnose_file_event(&state, rec)
		if exists {
			d.files[rec.file] = state
		} else {
			d.files[strings.clone(rec.file)] = state
		}
	}

	switch rec.event {
	case "FOUND":
		d.files_found += 1
	case "SKIP":
		d.files_skipped += 1
	case "LOADED":
		if rec.ok {
			d.loaded_ok += 1
		} else {
			d.loaded_failed += 1
			add_sample(&d.load_fail_samples, rec.file, "could not load the OBJ file")
		}
	case "DIAGNOSE":
		if detail := first_mesh_error(rec); detail != .NONE {
			if rec.manifold {d.invalid_manifold += 1}
			if rec.oriented {d.invalid_oriented += 1}
			add_sample(
				&d.invalid_samples,
				rec.file,
				fmt.tprintf("%s (%d found)", detail_label(detail), mesh_error_count(rec, detail)),
			)
		}
	case "PROBLEM":
	case "COMPRESSION":
		d.comp_attempts += 1
		detail := parse_status(rec.error)
		if detail == .NONE {
			d.comp_ok += 1
		} else {
			d.comp_failed += 1
			d.comp_fail_reasons[detail] += 1
			state := d.files[rec.file]
			if state.valid {
				add_sample(
					&d.comp_fail_samples,
					rec.file,
					fmt.tprintf(
						"%s on %s codec",
						detail_label(detail),
						codec_label(parse_codec(rec.codec)),
					),
				)
			}
		}
	case "DECOMPRESSION":
		d.dec_attempts += 1
		d.last_codec = parse_codec(rec.codec)
		d.last_decoder = parse_decoder(rec.decoder)
		detail := parse_status(rec.error)
		if detail == .NONE {
			d.dec_ok += 1
		} else {
			d.dec_failed += 1
			d.dec_fail_reasons[detail] += 1
		}
	case "EQUALITY":
		codec := parse_codec(rec.codec)
		if codec == .UNKNOWN {codec = d.last_codec}
		decoder := parse_decoder(rec.decoder)
		if decoder == .UNKNOWN {decoder = d.last_decoder}
		key := Equality_Key {
			codec   = codec,
			decoder = decoder,
		}

		d.eq_checked += 1
		d.eq_checked_by[key] += 1
		if rec.equal {
			d.eq_same += 1
		} else {
			d.eq_different += 1
			d.eq_diff_by[key] += 1
			diff := parse_difference(rec.difference)
			d.eq_diff_props[diff] += 1
			// One sample per file: judge from the file's own count, which the
			// event pass above just incremented.
			if d.files[rec.file].eq_failures == 1 {
				add_sample(
					&d.eq_fail_samples,
					rec.file,
					fmt.tprintf(
						"%s / %s: first difference = %s",
						codec_label(codec),
						decoder_label(decoder),
						diff_label(diff),
					),
				)
			}
		}
	case "WORKER_EXIT":
		if rec.success {
			d.completed += 1
		} else {
			d.crashed += 1
			d.exit_codes[rec.exit_code] += 1
			stderr := strings.trim_space(rec.stderr)
			reason := exit_label(rec.exit_code)
			if stderr != "" {
				reason = fmt.tprintf("%s; last stderr line: %s", reason, last_line(stderr))
			} else {
				reason = fmt.tprintf("%s; stderr was not captured in this log", reason)
			}
			// Route the sample by how far the file got, so crashes inside the
			// decoder are visible even when thousands of invalid meshes crash first.
			if d.files[rec.file].comp_successes > 0 {
				add_sample(&d.crash_after_samples, rec.file, reason)
			} else {
				add_sample(&d.crash_before_samples, rec.file, reason)
			}
		}
	case:
	}
}

// Collects the per-file facts diagnose needs. Aggregate counts live in
// Diagnosis; individual events only update the file's own state.
diagnose_file_event :: proc(state: ^File_State, rec: ^Log_Record) {
	switch rec.event {
	case "SKIP":
		state.skipped = true
	case "LOADED":
		if !rec.ok {state.load_failed = true}
	case "DIAGNOSE":
		state.has_diag = true
		state.closed = rec.closed
		state.valid = first_mesh_error(rec) == .NONE
		state.first_error = first_mesh_error(rec)
	case "COMPRESSION":
		detail := parse_status(rec.error)
		state.comp_attempts += 1
		if detail == .NONE {
			state.comp_successes += 1
		} else {
			state.comp_failures += 1
			if state.first_comp_error == .UNKNOWN {state.first_comp_error = detail}
		}
	case "DECOMPRESSION":
		if parse_status(rec.error) != .NONE {state.dec_failures += 1}
		state.dec_attempts += 1
	case "EQUALITY":
		if !rec.equal {state.eq_failures += 1}
	case "WORKER_EXIT":
		state.exit_known = true
		state.exit_code = rec.exit_code
		state.crashed = !rec.success
	case:
	}
}

finalize_file :: proc(d: ^Diagnosis, state: File_State) {
	if state.crashed {
		if state.comp_successes > 0 {
			d.crashed_after_compression += 1
		} else {
			d.crashed_before_compression += 1
		}
	}

	if state.skipped {return}
	if state.load_failed {return}
	if !state.has_diag {return}

	d.diagnosed += 1
	if state.valid {
		d.valid += 1
		if state.closed {
			d.valid_closed += 1
		} else {
			d.valid_open += 1
		}
	} else {
		d.invalid += 1
		d.invalid_reasons[state.first_error] += 1
	}

	switch {
	case state.comp_attempts == 0:
		if state.valid {
			d.valid_no_compression += 1
		} else {
			d.invalid_no_compression += 1
		}
	case state.comp_successes == 0:
		if state.valid {
			d.valid_compression_failed += 1
			d.valid_uncompressed_reasons[state.first_comp_error] += 1
		} else {
			d.invalid_compression_failed += 1
		}
	case:
		if state.valid {
			d.valid_compressed += 1
		} else {
			d.invalid_compressed += 1
		}
	}

	if !state.exit_known {
		d.no_exit += 1
	}
}

// Keeps just the final line of captured stderr: panics/assertions print there.
last_line :: proc(s: string) -> string {
	idx := strings.last_index_byte(s, '\n')
	if idx < 0 {return s}
	return s[idx + 1:]
}

destroy_diagnosis :: proc(d: ^Diagnosis) {
	delete(d.log_path)
	for key, _ in d.files {delete(key)}
	delete(d.files)
	delete(d.invalid_reasons)
	delete(d.exit_codes)
	delete(d.comp_fail_reasons)
	delete(d.valid_uncompressed_reasons)
	delete(d.dec_fail_reasons)
	delete(d.eq_checked_by)
	delete(d.eq_diff_by)
	delete(d.eq_diff_props)
	destroy_samples(&d.invalid_samples)
	destroy_samples(&d.comp_fail_samples)
	destroy_samples(&d.load_fail_samples)
	destroy_samples(&d.crash_before_samples)
	destroy_samples(&d.crash_after_samples)
	destroy_samples(&d.eq_fail_samples)
	d^ = {}
}

print_diagnosis :: proc(d: Diagnosis) {
	fmt.println("=== DIAGNOSIS ===")
	fmt.printf("log: %s\n", d.log_path)
	fmt.printf("records read: %d\n\n", d.records)

	// Direct answers first; the detailed sections below explain each number.
	fmt.println("summary:")
	fmt.printf(
		"  input files:                 %d found, %d skipped (already compressed), %d loaded\n",
		d.files_found,
		d.files_skipped,
		d.loaded_ok,
	)
	fmt.printf(
		"  valid meshes:                %d of %d tested (%.1f%%)\n",
		d.valid,
		d.diagnosed,
		percent(d.valid, d.diagnosed),
	)
	fmt.printf("  invalid meshes:              %d\n", d.invalid)
	fmt.printf("  valid meshes compressed:     %d\n", d.valid_compressed)
	fmt.printf("  valid meshes NOT compressed: %d\n", d.valid_compression_failed)
	fmt.printf("  worker crashes:              %d\n", d.crashed)
	fmt.printf(
		"    before any compression:    %d (mesh could not be encoded at all)\n",
		d.crashed_before_compression,
	)
	fmt.printf(
		"    after compression:         %d (crashed while decompressing or comparing)\n",
		d.crashed_after_compression,
	)
	fmt.printf(
		"  decompression failures:      %d reported of %d attempts (crashes are counted above)\n",
		d.dec_failed,
		d.dec_attempts,
	)
	fmt.printf("  equality differences:        %d of %d checks\n", d.eq_different, d.eq_checked)
	fmt.println(
		"  note: these categories overlap; see the sections below. A crash is often\n" +
		"        why an invalid mesh has no compression record at all.",
	)
	fmt.println()

	fmt.println("input files:")
	fmt.printf("  found:        %d\n", d.files_found)
	fmt.printf("  skipped:      %d (already compressed)\n", d.files_skipped)
	fmt.printf("  loaded ok:    %d\n", d.loaded_ok)
	fmt.printf("  load failed:  %d\n\n", d.loaded_failed)

	fmt.printf("mesh validity (%d meshes diagnosed):\n", d.diagnosed)
	fmt.printf(
		"  VALID:   %d (%.1f%%)   every valid mesh is manifold and consistently oriented\n",
		d.valid,
		percent(d.valid, d.diagnosed),
	)
	fmt.printf("    closed:            %d\n", d.valid_closed)
	fmt.printf("    open (has border): %d\n", d.valid_open)
	fmt.printf("  INVALID: %d (%.1f%%)\n", d.invalid, percent(d.invalid, d.diagnosed))
	fmt.printf(
		"    still manifold=%d still consistently oriented=%d (a mesh can be manifold\n" +
		"    and oriented yet invalid: degenerate/duplicate triangles and unreferenced\n" +
		"    vertices also invalidate it)\n",
		d.invalid_manifold,
		d.invalid_oriented,
	)
	fmt.println("    first failing check (a mesh may fail several; only the first is shown):")
	print_invalid_reasons(d.invalid_reasons, d.invalid)
	fmt.println()

	fmt.println("worker status:")
	fmt.printf("  completed (exit 0): %d\n", d.completed)
	fmt.printf("  crashed:            %d\n", d.crashed)
	fmt.printf("    before compression:        %d\n", d.crashed_before_compression)
	fmt.printf("    after compression:         %d\n", d.crashed_after_compression)
	if d.no_exit > 0 {
		fmt.printf("  no exit record:     %d\n", d.no_exit)
	}
	print_exit_codes(d.exit_codes)
	fmt.println()

	fmt.println(
		"compression (per attempt; the harness tries RAW and DELTA_PARALLELOGRAM per mesh):",
	)
	fmt.printf("  attempts:  %d\n", d.comp_attempts)
	fmt.printf("  succeeded: %d (%.2f%%)\n", d.comp_ok, percent(d.comp_ok, d.comp_attempts))
	fmt.printf(
		"  failed:    %d (%.2f%%)\n",
		d.comp_failed,
		percent(d.comp_failed, d.comp_attempts),
	)
	print_reason_counts("  failure reasons:", d.comp_fail_reasons)
	fmt.println("  valid meshes:")
	fmt.printf("    compressed:              %d\n", d.valid_compressed)
	fmt.printf("    could not be compressed: %d\n", d.valid_compression_failed)
	fmt.printf("    no compression record:   %d\n", d.valid_no_compression)
	if len(d.valid_uncompressed_reasons) > 0 {
		print_reason_counts(
			"    reasons valid meshes were rejected:",
			d.valid_uncompressed_reasons,
		)
	}
	fmt.println("  invalid meshes:")
	fmt.printf("    compressed:              %d\n", d.invalid_compressed)
	fmt.printf("    could not be compressed: %d\n", d.invalid_compression_failed)
	fmt.printf("    no compression record:   %d\n", d.invalid_no_compression)
	if d.valid_no_compression > 0 || d.invalid_no_compression > 0 {
		fmt.println(
			"  note: \"no compression record\" means the worker stopped before the encoder\n" +
			"        produced a COMPRESSION record (see worker status above); it is not an\n" +
			"        encoder result.",
		)
	}
	fmt.println()

	fmt.println("decompression (per attempt):")
	fmt.printf("  attempts:  %d\n", d.dec_attempts)
	fmt.printf("  succeeded: %d (%.2f%%)\n", d.dec_ok, percent(d.dec_ok, d.dec_attempts))
	fmt.printf("  failed:    %d\n", d.dec_failed)
	print_reason_counts("  failure reasons:", d.dec_fail_reasons)
	if d.crashed_after_compression > 0 {
		fmt.printf(
			"  note: %d workers crashed after compressing, i.e. inside the decompressor or the\n" +
			"        comparison. Those attempts never wrote a DECOMPRESSION record, so they do\n" +
			"        not appear as failures above; see \"worker status\" and the samples below.\n",
			d.crashed_after_compression,
		)
	}
	fmt.println()

	fmt.println("equality (decoded mesh vs original):")
	fmt.printf("  checked:    %d\n", d.eq_checked)
	fmt.printf("  same:       %d (%.2f%%)\n", d.eq_same, percent(d.eq_same, d.eq_checked))
	fmt.printf(
		"  DIFFERENT:  %d (%.2f%%)\n",
		d.eq_different,
		percent(d.eq_different, d.eq_checked),
	)
	fmt.println(
		"  meaning: DIFFERENT means mesh_diff found a concrete structural difference\n" +
		"           between the decoded mesh and the original input. The comparison ran\n" +
		"           successfully; this is NOT \"the equality test could not run\".",
	)
	print_equality_breakdown(d.eq_checked_by, d.eq_diff_by)
	print_diff_props(d.eq_diff_props)
	print_decoder_agreement(d.eq_diff_by)
	fmt.println()

	fmt.println("=== first failing meshes (up to 10 per category) ===")
	fmt.println()
	fmt.println(
		"invalid input meshes (rejected before compression; reason = first failing check):",
	)
	print_samples(d.invalid_samples[:])
	fmt.println()
	fmt.println("valid meshes the encoder rejected (reason = encoder/decompressor error):")
	print_samples(d.comp_fail_samples[:])
	fmt.println()
	fmt.println("meshes that could not be loaded at all:")
	print_samples(d.load_fail_samples[:])
	fmt.println()
	fmt.println("worker crashes before any compression (invalid/unencodable meshes):")
	print_samples(d.crash_before_samples[:])
	fmt.println()
	fmt.println("worker crashes after a successful compression (inside the decompressor):")
	print_samples(d.crash_after_samples[:])
	fmt.println()
	fmt.println(
		"decoded meshes that differ from the original (reason = codec/decoder + difference):",
	)
	print_samples(d.eq_fail_samples[:])
}

print_invalid_reasons :: proc(reasons: map[Failure_Detail]int, total: int) {
	if total == 0 {
		fmt.println("    (none)")
		return
	}
	order := []Failure_Detail {
		.NON_FINITE,
		.DEGENERATE,
		.DUPLICATE,
		.NONMANIFOLD_EDGE,
		.NONMANIFOLD_VERTEX,
		.NON_ORIENTABLE,
		.UNREFERENCED,
	}
	any := false
	for detail in order {
		if count := reasons[detail]; count > 0 {
			any = true
			fmt.printf(
				"      %-42s % 6d (%.1f%%)\n",
				detail_label(detail),
				count,
				percent(count, total),
			)
		}
	}
	if !any {
		fmt.println("      (unclassified)")
	}
}

print_exit_codes :: proc(codes: map[int]int) {
	if len(codes) == 0 {return}
	keys := make([dynamic]int, 0, len(codes), context.temp_allocator)
	defer delete(keys)
	for code, _ in codes {append(&keys, code)}
	slice.sort(keys[:])
	fmt.println("  crash reasons:")
	for code in keys {
		fmt.printf("    %-38s %d\n", exit_label(code), codes[code])
	}
}

print_reason_counts :: proc(prefix: string, counts: map[Failure_Detail]int) {
	if len(counts) == 0 {return}
	fmt.println(prefix)
	keys := make([dynamic]Failure_Detail, 0, len(counts), context.temp_allocator)
	defer delete(keys)
	for detail, _ in counts {append(&keys, detail)}
	slice.sort_by(keys[:], proc(a, b: Failure_Detail) -> bool {return a < b})
	for detail in keys {
		fmt.printf("    %-42s %d\n", detail_label(detail), counts[detail])
	}
}

print_equality_breakdown :: proc(checked: map[Equality_Key]int, different: map[Equality_Key]int) {
	if len(checked) == 0 {return}
	fmt.println("  by codec / decoder:")
	keys := make([dynamic]Equality_Key, 0, len(checked), context.temp_allocator)
	defer delete(keys)
	for key, _ in checked {append(&keys, key)}
	slice.sort_by(keys[:], proc(a, b: Equality_Key) -> bool {
		if a.codec != b.codec {return a.codec < b.codec}
		return a.decoder < b.decoder
	})
	for key in keys {
		c := checked[key]
		diff := different[key]
		fmt.printf(
			"    %-22s / %-17s checked=% 7d different=% 7d (%.2f%%)\n",
			codec_label(key.codec),
			decoder_label(key.decoder),
			c,
			diff,
			percent(diff, c),
		)
	}
}

print_diff_props :: proc(props: map[Mesh_Diff]int) {
	if len(props) == 0 {return}
	fmt.println("  first differing property:")
	keys := make([dynamic]Mesh_Diff, 0, len(props), context.temp_allocator)
	defer delete(keys)
	for diff, _ in props {append(&keys, diff)}
	slice.sort_by(keys[:], proc(a, b: Mesh_Diff) -> bool {return a < b})
	for diff in keys {
		fmt.printf("    %-42s %d\n", diff_label(diff), props[diff])
	}
	if unknown := props[.UNKNOWN]; unknown > 0 {
		fmt.println(
			"    note: `not recorded` means the log predates the `difference` field;\n" +
			"          rerun the suite with the current harness to record it.",
		)
	}
}

// Compares the two decoders per codec. Equal mismatch counts mean the decoded
// meshes are wrong in the same way for both, so the defect is upstream of them.
print_decoder_agreement :: proc(different: map[Equality_Key]int) {
	codecs := []Log_Codec{.RAW, .DELTA_PARALLELOGRAM}
	any := false
	agree := true
	for codec in codecs {
		wrap := different[Equality_Key{codec = codec, decoder = .WRAP_AND_ZIP}]
		spirale := different[Equality_Key{codec = codec, decoder = .SPIRALE_REVERSI}]
		if wrap == 0 && spirale == 0 {continue}
		any = true
		if wrap != spirale {agree = false}
	}
	if !any {return}
	if agree {
		fmt.println(
			"  reading: both decoders mismatch on the same number of meshes, so the difference\n" +
			"           is produced before decoding (encoder/codec), not by a decoder.",
		)
	} else {
		fmt.println(
			"  reading: the decoders do not mismatch equally; a mismatch that appears for one\n" +
			"           decoder only points at that decoder.",
		)
	}
}

// ---- analyse ----

Timing :: struct {
	count:    int,
	total_ns: i64,
}

Ratio :: struct {
	count:         int,
	total_encoded: i64,
	total_source:  i64,
	total_pct:     f64,
}

Equality_Rate :: struct {
	checked:   int,
	different: int,
}

Analysis :: struct {
	log_path:            string,
	records:             int,
	runs:                int,
	files:               int,
	skipped:             int,
	compression:         map[Log_Codec]Timing,
	compression_total:   Timing,
	decompression:       map[Log_Decoder]Timing,
	decompression_total: Timing,
	ratio:               map[Log_Codec]Ratio,
	ratio_total:         Ratio,
	equality:            map[Equality_Key]Equality_Rate,
	equality_total:      Equality_Rate,
	wall_ns:             i64,
	wall_runs:           int,
	last_codec:          Log_Codec,
	last_decoder:        Log_Decoder,
	cmp:                 map[string]Cmp_File, // per-file state for the draco comparison
}

analyse :: proc(dir := ".") -> (a: Analysis) {
	path, ok := resolve_log(dir)
	if !ok {
		fmt.eprintln("analyse: no run_*.jsonl log found")
		return
	}

	a.log_path = path
	a.compression = make(map[Log_Codec]Timing)
	a.decompression = make(map[Log_Decoder]Timing)
	a.ratio = make(map[Log_Codec]Ratio)
	a.equality = make(map[Equality_Key]Equality_Rate)
	a.cmp = make(map[string]Cmp_File)
	a.records = for_each_record(path, &a, analyse_visit)
	return
}

analyse_visit :: proc(user: rawptr, rec: ^Log_Record) {
	a := (^Analysis)(user)
	track_compare(a, rec)

	switch rec.event {
	case "RUN":
		a.runs += 1
	case "FOUND":
		a.files += 1
	case "SKIP":
		a.skipped += 1
	case "COMPRESSION":
		if rec.error == "NONE" {
			codec := parse_codec(rec.codec)
			t := a.compression[codec]
			t.count += 1
			t.total_ns += rec.ns
			a.compression[codec] = t

			a.compression_total.count += 1
			a.compression_total.total_ns += rec.ns
		}
	case "DECOMPRESSION":
		a.last_codec = parse_codec(rec.codec)
		a.last_decoder = parse_decoder(rec.decoder)
		if rec.error == "NONE" {
			decoder := parse_decoder(rec.decoder)
			t := a.decompression[decoder]
			t.count += 1
			t.total_ns += rec.ns
			a.decompression[decoder] = t

			a.decompression_total.count += 1
			a.decompression_total.total_ns += rec.ns
		}
	case "EQUALITY":
		codec := parse_codec(rec.codec)
		if codec == .UNKNOWN {codec = a.last_codec}
		decoder := parse_decoder(rec.decoder)
		if decoder == .UNKNOWN {decoder = a.last_decoder}
		key := Equality_Key {
			codec   = codec,
			decoder = decoder,
		}

		r := a.equality[key]
		r.checked += 1
		if !rec.equal {r.different += 1}
		a.equality[key] = r

		a.equality_total.checked += 1
		if !rec.equal {a.equality_total.different += 1}
	case "SAVE_FILE":
		if rec.ok && rec.bytes >= 0 && rec.source_bytes > 0 {
			codec := parse_codec(rec.codec)
			pct := 100.0 * f64(rec.bytes) / f64(rec.source_bytes)

			r := a.ratio[codec]
			r.count += 1
			r.total_encoded += rec.bytes
			r.total_source += rec.source_bytes
			r.total_pct += pct
			a.ratio[codec] = r

			a.ratio_total.count += 1
			a.ratio_total.total_encoded += rec.bytes
			a.ratio_total.total_source += rec.source_bytes
			a.ratio_total.total_pct += pct
		}
	case "DONE":
		if rec.elapsed_ns > 0 {
			a.wall_ns += rec.elapsed_ns
			a.wall_runs += 1
		}
	}
}

destroy_analysis :: proc(a: ^Analysis) {
	delete(a.log_path)
	delete(a.compression)
	delete(a.decompression)
	delete(a.ratio)
	delete(a.equality)
	for key, _ in a.cmp {delete(key)}
	delete(a.cmp)
	a^ = {}
}

print_analysis :: proc(a: Analysis) {
	fmt.println("=== ANALYSIS ===")
	fmt.printf("log: %s\n", a.log_path)
	fmt.printf("records=%d runs=%d files=%d skipped=%d\n\n", a.records, a.runs, a.files, a.skipped)

	if len(a.compression) > 0 {
		fmt.println("compression:")
		keys := make([dynamic]Log_Codec, 0, len(a.compression), context.temp_allocator)
		defer delete(keys)
		for key, _ in a.compression {append(&keys, key)}
		slice.sort_by(keys[:], proc(x, y: Log_Codec) -> bool {return x < y})
		for key in keys {print_timing(codec_label(key), a.compression[key])}
		print_timing("all", a.compression_total)
	}

	if len(a.decompression) > 0 {
		fmt.println("decompression:")
		keys := make([dynamic]Log_Decoder, 0, len(a.decompression), context.temp_allocator)
		defer delete(keys)
		for key, _ in a.decompression {append(&keys, key)}
		slice.sort_by(keys[:], proc(x, y: Log_Decoder) -> bool {return x < y})
		for key in keys {print_timing(decoder_label(key), a.decompression[key])}
		print_timing("all", a.decompression_total)
	}

	if len(a.ratio) > 0 {
		fmt.println("compression ratio (encoded / source):")
		keys := make([dynamic]Log_Codec, 0, len(a.ratio), context.temp_allocator)
		defer delete(keys)
		for key, _ in a.ratio {append(&keys, key)}
		slice.sort_by(keys[:], proc(x, y: Log_Codec) -> bool {return x < y})
		for key in keys {print_ratio(codec_label(key), a.ratio[key])}
		print_ratio("all", a.ratio_total)
	}

	if len(a.equality) > 0 {
		fmt.println("equality (decoded mesh vs original):")
		keys := make([dynamic]Equality_Key, 0, len(a.equality), context.temp_allocator)
		defer delete(keys)
		for key, _ in a.equality {append(&keys, key)}
		slice.sort_by(keys[:], proc(x, y: Equality_Key) -> bool {
			if x.codec != y.codec {return x.codec < y.codec}
			return x.decoder < y.decoder
		})
		for key in keys {
			r := a.equality[key]
			fmt.printf(
				"  %-22s / %-17s checked=% 7d different=% 7d (%.2f%%)\n",
				codec_label(key.codec),
				decoder_label(key.decoder),
				r.checked,
				r.different,
				percent(r.different, r.checked),
			)
		}
		r := a.equality_total
		fmt.printf(
			"  %-42s checked=% 7d different=% 7d (%.2f%%)\n",
			"all",
			r.checked,
			r.different,
			percent(r.different, r.checked),
		)
	}

	if a.wall_runs > 0 {
		fmt.printf(
			"worker wall: n=%d avg=%.2fms total=%.1fs\n",
			a.wall_runs,
			f64(a.wall_ns) / f64(a.wall_runs) / 1e6,
			f64(a.wall_ns) / 1e9,
		)
	}

	print_draco_comparison(a)
	print_external_comparison(a)
}

print_timing :: proc(label: string, t: Timing) {
	if t.count == 0 {return}
	avg_us := f64(t.total_ns) / f64(t.count) / 1000.0
	fmt.printf("  %-22s n=% 7d avg=%.2fµs\n", label, t.count, avg_us)
}

print_ratio :: proc(label: string, r: Ratio) {
	if r.count == 0 {return}
	avg_pct := r.total_pct / f64(r.count)
	overall_pct := 0.0
	if r.total_source > 0 {
		overall_pct = 100.0 * f64(r.total_encoded) / f64(r.total_source)
	}
	fmt.printf("  %-22s n=% 7d avg=%.3f%% overall=%.3f%%\n", label, r.count, avg_pct, overall_pct)
}

track_compare :: proc(a: ^Analysis, rec: ^Log_Record) {
	if rec.file == "" {return}
	switch rec.event {
	case "DIAGNOSE",
	     "COMPRESSION",
	     "SAVE_FILE",
	     "DECOMPRESSION",
	     "DRACO_COMPRESSION",
	     "DRACO_DECOMPRESSION",
	     "EXTERNAL_COMPRESSION",
	     "EXTERNAL_DECOMPRESSION":
	case:
		return
	}

	state, exists := a.cmp[rec.file]
	switch rec.event {
	case "DIAGNOSE":
		state.source_bytes = rec.obj_bytes
	case "COMPRESSION":
		if c := parse_codec(rec.codec); c != .UNKNOWN && rec.error == "NONE" {
			state.enc[c].ok = true
			state.enc[c].ns = rec.ns
		}
	case "SAVE_FILE":
		if c := parse_codec(rec.codec); c != .UNKNOWN && rec.ok && rec.bytes >= 0 {
			state.enc[c].saved = true
			state.enc[c].bytes = rec.bytes
			if state.source_bytes == 0 {state.source_bytes = rec.source_bytes}
		}
	case "DECOMPRESSION":
		c := parse_codec(rec.codec)
		d := parse_decoder(rec.decoder)
		if c != .UNKNOWN && d != .UNKNOWN && rec.error == "NONE" {
			state.dec[c][d] = Cmp_Dec {
				ok = true,
				ns = rec.ns,
			}
		}
	case "DRACO_COMPRESSION":
		if rec.ok {
			state.dr_enc_ok = true
			state.dr_enc_ns = rec.ns
			state.dr_bytes = rec.bytes
		}
		if state.source_bytes == 0 {state.source_bytes = rec.source_bytes}
	case "DRACO_DECOMPRESSION":
		if rec.ok {
			state.dr_dec_ok = true
			state.dr_dec_ns = rec.ns
		}
	case "EXTERNAL_COMPRESSION":
		if c := parse_codec(rec.codec); c != .UNKNOWN && rec.ok && rec.bytes >= 0 {
			state.ext_enc[c] = Cmp_Enc {
				ok    = true,
				saved = true,
				ns    = rec.ns,
				bytes = rec.bytes,
			}
		}
		if state.source_bytes == 0 {state.source_bytes = rec.source_bytes}
	case "EXTERNAL_DECOMPRESSION":
		c := parse_codec(rec.codec)
		d := parse_decoder(rec.decoder)
		if c != .UNKNOWN && d != .UNKNOWN && rec.ok {
			state.ext_dec[c][d] = Cmp_Dec {
				ok = true,
				ns = rec.ns,
			}
		}
	}

	if exists {
		a.cmp[rec.file] = state
	} else {
		a.cmp[strings.clone(rec.file)] = state
	}
}

size_text :: proc(b: i64) -> string {
	switch {
	case b >= 1 << 20:
		return fmt.tprintf("%d MiB", b >> 20)
	case b >= 1 << 10:
		return fmt.tprintf("%d KiB", b >> 10)
	}
	return fmt.tprintf("%d B", b)
}

size_group :: proc(bytes: i64) -> int {
	limits := SIZE_LIMITS
	for l, i in limits {
		if bytes < l {return i}
	}
	return len(limits)
}

size_group_label :: proc(i: int) -> string {
	limits := SIZE_LIMITS
	if i < len(limits) {return fmt.tprintf("< %s", size_text(limits[i]))}
	return fmt.tprintf(">= %s", size_text(limits[len(limits) - 1]))
}

safe_div :: proc(n, d: f64) -> f64 {
	if d == 0 {return 0}
	return n / d
}

cmp_add :: proc(g: ^Cmp_Group, f: Cmp_File, external := false) {
	g.files += 1
	if f.dr_enc_ok {g.draco_ok += 1}

	for codec in CMP_CODECS {
		e := f.ext_enc[codec] if external else f.enc[codec]
		ebk_ok := e.ok && e.saved
		if ebk_ok {g.ebk_ok[codec] += 1}

		if ebk_ok && f.dr_enc_ok && f.source_bytes > 0 {
			p := &g.enc[codec]
			p.pairs += 1
			p.source += f.source_bytes
			p.ebk_bytes += e.bytes
			p.dr_bytes += f.dr_bytes
			p.ebk_pct += 100.0 * f64(e.bytes) / f64(f.source_bytes)
			p.dr_pct += 100.0 * f64(f.dr_bytes) / f64(f.source_bytes)
			if e.bytes < f.dr_bytes {p.ebk_smaller += 1}
			p.ebk_ns += e.ns
			p.dr_ns += f.dr_enc_ns
			if e.ns < f.dr_enc_ns {p.ebk_faster += 1}
		}

		for decoder in CMP_DECODERS {
			d := f.ext_dec[codec][decoder] if external else f.dec[codec][decoder]
			if d.ok && f.dr_dec_ok {
				p := &g.dec[codec][decoder]
				p.pairs += 1
				p.ebk_ns += d.ns
				p.dr_ns += f.dr_dec_ns
				if d.ns < f.dr_dec_ns {p.ebk_faster += 1}
			}
		}
	}
}

print_cmp_group :: proc(label: string, g: Cmp_Group, name := "ebk") {
	if g.files == 0 {return}
	fmt.printf("  %-12s files=% 6d  draco ok=% 6d\n", label, g.files, g.draco_ok)

	for codec in CMP_CODECS {
		p := g.enc[codec]
		fmt.printf(
			"    %-20s %s ok=% 6d  paired=% 6d\n",
			codec_label(codec),
			name,
			g.ebk_ok[codec],
			p.pairs,
		)
		if p.pairs > 0 {
			n := f64(p.pairs)
			fmt.printf(
				"      size   avg: %s=%.3f%% draco=%.3f%%  overall: %s=%.3f%% draco=%.3f%%  draco/%s=%.3fx  %s smaller in %.1f%%\n",
				name,
				p.ebk_pct / n,
				p.dr_pct / n,
				name,
				100.0 * safe_div(f64(p.ebk_bytes), f64(p.source)),
				100.0 * safe_div(f64(p.dr_bytes), f64(p.source)),
				name,
				safe_div(f64(p.dr_bytes), f64(p.ebk_bytes)),
				name,
				percent(p.ebk_smaller, p.pairs),
			)
			fmt.printf(
				"      encode avg: %s=%.2fµs draco=%.2fµs  draco/%s=%.2fx  %s faster in %.1f%%\n",
				name,
				f64(p.ebk_ns) / n / 1000.0,
				f64(p.dr_ns) / n / 1000.0,
				name,
				safe_div(f64(p.dr_ns), f64(p.ebk_ns)),
				name,
				percent(p.ebk_faster, p.pairs),
			)
		}
		for decoder in CMP_DECODERS {
			d := g.dec[codec][decoder]
			if d.pairs == 0 {continue}
			n := f64(d.pairs)
			fmt.printf(
				"      decode %-16s n=% 6d avg: %s=%.2fµs draco=%.2fµs  draco/%s=%.2fx  %s faster in %.1f%%\n",
				decoder_label(decoder),
				d.pairs,
				name,
				f64(d.ebk_ns) / n / 1000.0,
				f64(d.dr_ns) / n / 1000.0,
				name,
				safe_div(f64(d.dr_ns), f64(d.ebk_ns)),
				name,
				percent(d.ebk_faster, d.pairs),
			)
		}
	}
}


Cmp_Self :: struct {
	pairs:      int,
	same_bytes: int, // encode only: both implementations produced the same size
	in_ns:      i64,
	ext_ns:     i64,
}

print_self_line :: proc(label: string, p: Cmp_Self, show_bytes: bool) {
	if p.pairs == 0 {return}
	n := f64(p.pairs)
	fmt.printf(
		"    %-34s n=% 6d  in-process=%.2fµs  external=%.2fµs  ext/in=%.2fx",
		label,
		p.pairs,
		f64(p.in_ns) / n / 1000.0,
		f64(p.ext_ns) / n / 1000.0,
		safe_div(f64(p.ext_ns), f64(p.in_ns)),
	)
	if show_bytes {
		fmt.printf("  same size in %.1f%%", percent(p.same_bytes, p.pairs))
	}
	fmt.println()
}

// Same codec, two harnesses: shows whether the external tool matches the library
// (sizes) and what process spawn + file I/O cost on top of the in-process time.
print_ebk_vs_external :: proc(a: Analysis) {
	enc: [Log_Codec]Cmp_Self
	dec: [Log_Codec][Log_Decoder]Cmp_Self
	for _, f in a.cmp {
		for codec in CMP_CODECS {
			i, x := f.enc[codec], f.ext_enc[codec]
			if i.ok && i.saved && x.ok {
				p := &enc[codec]
				p.pairs += 1
				if i.bytes == x.bytes {p.same_bytes += 1}
				p.in_ns += i.ns
				p.ext_ns += x.ns
			}
			for decoder in CMP_DECODERS {
				di, dx := f.dec[codec][decoder], f.ext_dec[codec][decoder]
				if di.ok && dx.ok {
					p := &dec[codec][decoder]
					p.pairs += 1
					p.in_ns += di.ns
					p.ext_ns += dx.ns
				}
			}
		}
	}

	fmt.println()
	fmt.println("=== IN-PROCESS vs EXTERNAL EBK ===")
	any := false
	for codec in CMP_CODECS {
		any ||= enc[codec].pairs > 0
	}
	if !any {
		fmt.println("  no paired in-process/external runs in this log")
		return
	}
	fmt.println(
		"same codec measured two ways. \"same size\" below 100% means the external tool and the\n" +
		"library disagree. ext/in is the cost of process spawn (+ file I/O if the in-process\n" +
		"timings don't include it).\n",
	)
	for codec in CMP_CODECS {
		fmt.printf("  %s\n", codec_label(codec))
		print_self_line("encode", enc[codec], true)
		for decoder in CMP_DECODERS {
			print_self_line(
				fmt.tprintf("decode %s", decoder_label(decoder)),
				dec[codec][decoder],
				false,
			)
		}
	}
}

print_external_comparison :: proc(a: Analysis) {
	print_draco_comparison(a, true)
	print_ebk_vs_external(a)
}

print_draco_comparison :: proc(a: Analysis, external := false) {
	groups: [len(SIZE_LIMITS) + 1]Cmp_Group
	total: Cmp_Group
	for _, f in a.cmp {
		if f.source_bytes <= 0 {continue}
		cmp_add(&groups[size_group(f.source_bytes)], f, external)
		cmp_add(&total, f, external)
	}

	name := "ext" if external else "ebk"
	fmt.println()
	fmt.println("=== EXTERNAL EBK vs DRACO ===" if external else "=== DRACO COMPARISON ===")
	if total.draco_ok == 0 {
		fmt.println("  no successful draco runs in this log (DRACO_ENABLED / exe paths?)")
		return
	}
	fmt.printf(
		"every %s codec / decoder combination vs draco. draco/%s > 1 means %s is better\n" +
		"(smaller / faster). Only files where BOTH sides succeeded are compared (\"paired\").\n" +
		"Encode and size are per codec; decode is per codec + decoder. Input size = source .obj bytes.\n",
		name,
		name,
		name,
	)
	if external {
		fmt.println(
			"note: both sides are external processes: times include process spawn and file I/O.\n",
		)
	} else {
		fmt.println(
			"note: draco times include process spawn and file I/O, ebk times are in-process.\n",
		)
	}

	print_cmp_group("ALL", total, name)
	fmt.println()
	fmt.println("by input .obj size:")
	for g, i in groups {
		print_cmp_group(size_group_label(i), g, name)
	}
}
