package main

import "core:bufio"
import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"

// Reads every run_*.jsonl log in `dir` (non-recursive) and lets a visitor
// aggregate the records without keeping them all in memory.

LOG_PREFIX :: "run_"
LOG_EXT :: ".jsonl"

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

Failure_Stage :: enum u8 {
	LOAD,
	COMPRESSION,
	DECOMPRESSION,
	SAVE,
	EQUALITY,
	WORKER_EXIT,
	MESH,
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
	SAME_DIR,
	NONMANIFOLD_EDGE,
	NONMANIFOLD_VERTEX,
	UNREFERENCED,
}

Failure_Key :: struct {
	stage:  Failure_Stage,
	detail: Failure_Detail,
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
	success:            bool,
	exit_code:          int,
	err:                string,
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

for_each_record :: proc(dir: string, user: rawptr, visit: Record_Visitor) -> (logs, records: int) {
	walker := os.walker_create(dir)
	defer os.walker_destroy(&walker)

	for info in os.walker_walk(&walker) {
		if _, werr := os.walker_error(&walker); werr != nil {continue}
		if info.type == .Directory {
			// only the log directory itself, never its subdirectories
			os.walker_skip_dir(&walker)
			continue
		}
		if filepath.ext(info.name) != LOG_EXT {continue}
		if !strings.has_prefix(info.name, LOG_PREFIX) {continue}

		f, ferr := os.open(info.fullpath)
		if ferr != os.ERROR_NONE {continue}

		br: bufio.Reader
		bufio.reader_init(&br, io.to_reader(os.to_stream(f)))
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
		bufio.reader_destroy(&br)
		os.close(f)
		logs += 1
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
		return .SAME_DIR
	case "nonmanifold_edge":
		return .NONMANIFOLD_EDGE
	case "nonmanifold_vertex":
		return .NONMANIFOLD_VERTEX
	case "unreferenced":
		return .UNREFERENCED
	}
	return .UNKNOWN
}

// ---- diagnose ----

Diagnosis :: struct {
	logs:       int,
	records:    int,
	files:      int,
	skipped:    int,
	done:       int,
	failures:   map[Failure_Key]int,
	exit_codes: map[int]int,
}

diagnose :: proc(dir := ".") -> (d: Diagnosis) {
	d.failures = make(map[Failure_Key]int)
	d.exit_codes = make(map[int]int)
	d.logs, d.records = for_each_record(dir, &d, diagnose_visit)
	return
}

diagnose_visit :: proc(user: rawptr, rec: ^Log_Record) {
	d := (^Diagnosis)(user)

	switch rec.event {
	case "FOUND":
		d.files += 1
	case "SKIP":
		d.skipped += 1
	case "LOADED":
		if !rec.ok {add_failure(d, .LOAD, .CANNOT_LOAD)}
	case "PROBLEM":
		add_failure(d, .MESH, parse_problem(rec.kind))
	case "COMPRESSION":
		if rec.error != "NONE" {add_failure(d, .COMPRESSION, parse_status(rec.error))}
	case "SAVE_FILE":
		if !rec.ok {add_failure(d, .SAVE, .FAILED_WRITE)}
	case "DECOMPRESSION":
		if rec.error != "NONE" {add_failure(d, .DECOMPRESSION, parse_status(rec.error))}
	case "EQUALITY":
		if !rec.equal {add_failure(d, .EQUALITY, .NONE)}
	case "WORKER_EXIT":
		if !rec.success {
			add_failure(d, .WORKER_EXIT, .UNKNOWN)
			d.exit_codes[rec.exit_code] += 1
		}
	case "DONE":
		d.done += 1
	}
}

add_failure :: proc(d: ^Diagnosis, stage: Failure_Stage, detail: Failure_Detail) {
	d.failures[Failure_Key{stage = stage, detail = detail}] += 1
}

destroy_diagnosis :: proc(d: ^Diagnosis) {
	delete(d.failures)
	delete(d.exit_codes)
	d^ = {}
}

print_diagnosis :: proc(d: Diagnosis) {
	fmt.println("=== DIAGNOSIS ===")
	fmt.printf(
		"logs=%d records=%d files=%d skipped=%d done=%d failures=%d\n",
		d.logs,
		d.records,
		d.files,
		d.skipped,
		d.done,
		count_failures(d.failures),
	)
	if len(d.failures) > 0 {
		fmt.println("by failure:")
		keys := make([dynamic]Failure_Key, 0, len(d.failures), context.temp_allocator)
		defer delete(keys)
		for key in d.failures {append(&keys, key)}
		slice.sort_by(keys[:], proc(a, b: Failure_Key) -> bool {
			if a.stage != b.stage {return a.stage < b.stage}
			return a.detail < b.detail
		})
		for key in keys {
			fmt.printf("  %v/%v: %d\n", key.stage, key.detail, d.failures[key])
		}
	}
	if len(d.exit_codes) > 0 {
		fmt.println("worker exit codes:")
		codes := make([dynamic]int, 0, len(d.exit_codes), context.temp_allocator)
		defer delete(codes)
		for code in d.exit_codes {append(&codes, code)}
		slice.sort(codes[:])
		for code in codes {
			fmt.printf("  %d: %d\n", code, d.exit_codes[code])
		}
	}
}

count_failures :: proc(failures: map[Failure_Key]int) -> int {
	n := 0
	for _, count in failures {n += count}
	return n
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

Analysis :: struct {
	logs:                int,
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
	wall_ns:             i64,
	wall_runs:           int,
}

analyse :: proc(dir := ".") -> (a: Analysis) {
	a.compression = make(map[Log_Codec]Timing)
	a.decompression = make(map[Log_Decoder]Timing)
	a.ratio = make(map[Log_Codec]Ratio)
	a.logs, a.records = for_each_record(dir, &a, analyse_visit)
	return
}

analyse_visit :: proc(user: rawptr, rec: ^Log_Record) {
	a := (^Analysis)(user)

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
		if rec.error == "NONE" {
			decoder := parse_decoder(rec.decoder)
			t := a.decompression[decoder]
			t.count += 1
			t.total_ns += rec.ns
			a.decompression[decoder] = t

			a.decompression_total.count += 1
			a.decompression_total.total_ns += rec.ns
		}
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
	delete(a.compression)
	delete(a.decompression)
	delete(a.ratio)
	a^ = {}
}

print_analysis :: proc(a: Analysis) {
	fmt.println("=== ANALYSIS ===")
	fmt.printf(
		"logs=%d records=%d runs=%d files=%d skipped=%d\n",
		a.logs,
		a.records,
		a.runs,
		a.files,
		a.skipped,
	)

	if len(a.compression) > 0 {
		fmt.println("compression:")
		keys := make([dynamic]Log_Codec, 0, len(a.compression), context.temp_allocator)
		defer delete(keys)
		for key in a.compression {append(&keys, key)}
		slice.sort(keys[:])
		for key in keys {print_timing(fmt.tprintf("%v", key), a.compression[key])}
		print_timing("all", a.compression_total)
	}

	if len(a.decompression) > 0 {
		fmt.println("decompression:")
		keys := make([dynamic]Log_Decoder, 0, len(a.decompression), context.temp_allocator)
		defer delete(keys)
		for key in a.decompression {append(&keys, key)}
		slice.sort(keys[:])
		for key in keys {print_timing(fmt.tprintf("%v", key), a.decompression[key])}
		print_timing("all", a.decompression_total)
	}

	if len(a.ratio) > 0 {
		fmt.println("compression ratio:")
		keys := make([dynamic]Log_Codec, 0, len(a.ratio), context.temp_allocator)
		defer delete(keys)
		for key in a.ratio {append(&keys, key)}
		slice.sort(keys[:])
		for key in keys {print_ratio(fmt.tprintf("%v", key), a.ratio[key])}
		print_ratio("all", a.ratio_total)
	}

	if a.wall_runs > 0 {
		fmt.printf(
			"worker wall: n=%d avg=%.2fms\n",
			a.wall_runs,
			f64(a.wall_ns) / f64(a.wall_runs) / 1e6,
		)
	}
}

print_timing :: proc(label: string, t: Timing) {
	if t.count == 0 {return}
	avg_us := f64(t.total_ns) / f64(t.count) / 1000.0
	fmt.printf("  %s: n=%d avg=%.2fµs\n", label, t.count, avg_us)
}

print_ratio :: proc(label: string, r: Ratio) {
	if r.count == 0 {return}
	avg_pct := r.total_pct / f64(r.count)
	overall_pct := 0.0
	if r.total_source > 0 {
		overall_pct = 100.0 * f64(r.total_encoded) / f64(r.total_source)
	}
	fmt.printf("  %s: n=%d avg=%.3f%% overall=%.3f%%\n", label, r.count, avg_pct, overall_pct)
}
