/*
Visualizer-side orchestration: turn one OBJ into replayable results.

This stays outside `ebk`. The codec package exposes single operations; choosing
codec/decoder combinations, output names and result ownership is visualizer
policy, not a runner concern.
*/
package ebk_vis

import ct "../corner_table"
import ebk "../ebk"

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"

Run_Kind :: enum u8 {
	COMPRESS,
	WRAP_AND_ZIP,
	SPIRALE_REVERSI,
}

run_kind_name :: proc(k: Run_Kind) -> string {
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

run_kind_suffix :: proc(k: Run_Kind) -> string {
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

Result :: struct {
	kind:          Run_Kind,
	label:         string,
	mesh:          ct.Corner_Table,
	log:           ebk.Trace_Log,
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

destroy_results :: proc(r: ^Results) {
	if r == nil {
		return
	}
	for i in 0 ..< len(r.results) {
		result := &r.results[i]
		ct.destroy(&result.mesh)
		ebk.destroy_trace_log(&result.log)
		if result.label != "" {
			delete(result.label)
		}
		if result.error_message != "" {
			delete(result.error_message)
		}
	}
	delete(r.results)
	if r.source_path != "" {
		delete(r.source_path)
	}
	if r.output_dir != "" {
		delete(r.output_dir)
	}
	if r.error_message != "" {
		delete(r.error_message)
	}
	r^ = {}
}

// Run compression and both decoders; failures become individual results.
run :: proc(source_path, output_dir: string) -> Results {
	res := Results {
		results     = make([dynamic]Result, 0, 3),
		source_path = clone(source_path),
		output_dir  = clone(output_dir),
	}

	when !ebk.TRACE {
		return failed(&res, "trace support is disabled; rebuild with -define:TRACE=true")
	}
	if !is_obj_path(source_path) {
		return failed(&res, "only .obj files can be visualized")
	}
	if res.output_dir == "" {
		res.output_dir = clone(".")
	}
	if err := os.make_directory_all(res.output_dir); err != nil && err != .Exist {
		return failed(&res, fmt.tprintf("cannot create output directory %s", res.output_dir))
	}

	stem := filepath.short_stem(source_path)
	encoded := file_path(res.output_dir, stem, "", "ebk")
	defer delete(encoded)
	compress_trace := file_path(res.output_dir, stem, run_kind_suffix(.COMPRESS), "trace.log")
	defer delete(compress_trace)

	compress_step := ebk.compress_file(source_path, encoded, .RAW, compress_trace)
	if compress_step != .NONE {
		add_result(&res, .COMPRESS, {}, fmt.tprintf("compression failed: %v", compress_step), "")
		for kind in ([]Run_Kind{.WRAP_AND_ZIP, .SPIRALE_REVERSI}) {
			add_result(&res, kind, {}, "compression failed; decoder skipped", "")
		}
		return res
	}

	source_mesh: ct.Corner_Table
	ct.init(&source_mesh)
	if ct.load(&source_mesh, source_path) {
		add_result(&res, .COMPRESS, source_mesh, "", compress_trace)
	} else {
		ct.destroy(&source_mesh)
		add_result(&res, .COMPRESS, {}, "cannot load source mesh", "")
	}

	for decoder in ([]ebk.Decoder_Kind{.WRAP_AND_ZIP, .SPIRALE_REVERSI}) {
		kind: Run_Kind = decoder == .WRAP_AND_ZIP ? .WRAP_AND_ZIP : .SPIRALE_REVERSI
		suffix := run_kind_suffix(kind)
		trace_path := file_path(res.output_dir, stem, suffix, "trace.log")
		output_path := file_path(res.output_dir, stem, suffix, "obj")

		table: ct.Corner_Table
		ct.init(&table)
		step := ebk.decode_file(encoded, &table, decoder, trace_path)
		if step == .NONE && !ct.save(table, output_path) {
			step = .FAILED_WRITE
		}
		if step != .NONE {
			ct.destroy(&table)
			add_result(&res, kind, {}, fmt.tprintf("decode failed: %v", step), "")
		} else {
			add_result(&res, kind, table, "", trace_path)
		}

		delete(trace_path)
		delete(output_path)
	}
	return res
}

failed :: proc(res: ^Results, message: string) -> Results {
	res.error_message = clone(message)
	return res^
}

add_result :: proc(
	res: ^Results,
	kind: Run_Kind,
	mesh: ct.Corner_Table,
	error_message: string,
	trace_path: string,
) {
	r := Result {
		kind          = kind,
		label         = clone(run_kind_name(kind)),
		mesh          = mesh,
		error_message = clone(error_message),
		ok            = error_message == "",
	}

	if r.ok && trace_path != "" {
		r.log, _ = ebk.load_trace(trace_path)
		if len(r.log.events) == 0 {
			r.ok = false
			r.error_message = clone("trace contains no events")
		}
	}
	append(&res.results, r)
	if r.ok {
		res.ok = true
	}
}

file_path :: proc(dir, stem, suffix, extension: string) -> string {
	buf: [512]u8
	name := fmt.bprintf(buf[:], "%s.%s.%s", stem, suffix, extension) if suffix != "" else
		fmt.bprintf(buf[:], "%s.%s", stem, extension)
	if dir == "" {
		return clone(name)
	}
	return filepath.join({dir, name}, context.allocator) or_else ""
}

is_obj_path :: proc(path: string) -> bool {
	return strings.equal_fold(filepath.ext(path), ".obj")
}

clone :: proc(s: string) -> string {
	if s == "" {
		return ""
	}
	return strings.clone(s, context.allocator) or_else ""
}
