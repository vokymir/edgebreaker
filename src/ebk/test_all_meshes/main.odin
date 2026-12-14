package main

import ebk ".."
import ct "../../corner_table"
import validator "../../mesh_diagnose"
import obj "../../obj"

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

// locations of various files
ASSETS_REL :: "../../../assets/simple"
FETCHED_REL :: ASSETS_REL + "/fetched"
PYTHON_REL :: FETCHED_REL + "/.venv/bin/python"
PY_SCRIPT_REL :: FETCHED_REL + "/downloader.py"

STX_FORCE :: false
OBJ_FORCE :: true

LOG_SCHEMA_VERSION :: 1

// for file tree walking
IGNORED_DIRS :: []string{"__pycache__", ".venv", "_downloads", "fonts"}

TIME_NOW: i64
CONVERT_INFO: string
RUN_INFO: string
LOGGER: string

// Where --analyse looks for the run log: a directory (newest run_*.jsonl) or an
// explicit .jsonl path passed as the second argument.
LOG_TO_ANALYSE: string = "."

// Draco reference codec, run as external processes (draco_encoder / draco_decoder).
DRACO_ENABLED :: true
DRACO_ENCODER_EXE_PATH :: "/home/vokolovic/school/draco/build/draco_encoder-1.5.9"
DRACO_DECODER_EXE_PATH :: "/home/vokolovic/school/draco/build/draco_decoder-1.5.9"
DRACO_ENCODER_ARGS :: []string{"-cl", "10", "-qp", "16"}
DRACO_DECODER_ARGS :: []string{}

// External implementation of the same codec, for an apples-to-apples comparison
// with Draco. Set both paths to enable it; empty paths disable it.
//
// Like Draco, both tools are invoked as:
//
//	<encoder exe> <args> -i <input .obj> -o <encoded file>
//	<decoder exe> <args> -i <encoded file> -o <decoded file>
//
// Timing includes process startup and the tool's own input/output file work.
EBK_EXTERNAL_ENCODER_EXE_PATH :: "/home/vokolovic/school/edgebreaker/src/ebk/cmd/ebk_v26.12.14"
EBK_EXTERNAL_DECODER_EXE_PATH :: "/home/vokolovic/school/edgebreaker/src/ebk/cmd/ebk_v26.12.14"
EBK_EXTERNAL_ENCODER_ARGS :: []string{}
EBK_EXTERNAL_DECODER_ARGS :: []string{}
EBK_EXTERNAL_ENCODED_EXT :: ".ebk"
EBK_EXTERNAL_DECODED_EXT :: ".obj"
EBK_EXTERNAL_CODEC_NAME :: "EBK_EXTERNAL"

EBK_EXTERNAL_ENABLED :: EBK_EXTERNAL_ENCODER_EXE_PATH != "" && EBK_EXTERNAL_DECODER_EXE_PATH != ""

// Flags that select the codec / decoder; the value is the enum name (RAW, WRAP_AND_ZIP, ...).
EBK_EXTERNAL_CODEC_ARG :: "-codec:"
EBK_EXTERNAL_DECODER_ARG :: "-decoder:"

EXTERNAL_CODECS :: [?]ebk.Vertex_Codec_Kind{.RAW, .DELTA_PARALLELOGRAM}
EXTERNAL_DECODERS :: [?]ebk.Decoder_Kind{.WRAP_AND_ZIP, .SPIRALE_REVERSI}

init_filenames :: proc() {
	TIME_NOW = time.to_unix_seconds(time.now())
	CONVERT_INFO = timed_filename("./convert.jsonl")
	RUN_INFO = timed_filename("./run.jsonl")
	LOGGER = timed_filename("./run.log")
}

timed_filename :: proc(f: string) -> string {
	return fmt.aprintf("%s/%s_%d%s", filepath.dir(f), filepath.stem(f), TIME_NOW, filepath.ext(f))
}

maybe_run :: proc(run: bool, p: proc(), m := "What have just run?") {
	if !run {return}

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	context.allocator = mem.tracking_allocator(&track)
	defer {
		fmt.eprintf("\n---\n%v\n---\n", m)
		for _, leak in track.allocation_map {
			if leak.size < 40 {
				data := ([^]byte)(leak.memory)[:leak.size]
				fmt.eprintf("%v leaked %m: %q\n", leak.location, leak.size, string(data))
			} else {
				fmt.eprintf("%v leaked %m\n", leak.location, leak.size)
			}
		}
		mem.tracking_allocator_destroy(&track)
	}

	p()
}

main :: proc() {
	// those should be not tracked - sure, unnecessarily created for childs
	init_filenames()

	track: mem.Tracking_Allocator
	mem.tracking_allocator_init(&track, context.allocator)
	context.allocator = mem.tracking_allocator(&track)
	defer {
		for _, leak in track.allocation_map {
			if leak.size < 40 {
				data := ([^]byte)(leak.memory)[:leak.size]
				fmt.printf("%v leaked %m: %q\n", leak.location, leak.size, string(data))
			} else {
				fmt.printf("%v leaked %m\n", leak.location, leak.size)
			}
		}
		mem.tracking_allocator_destroy(&track)
	}

	// am I child process??
	if len(os.args) >= 2 && os.args[1] == "--worker" {
		if len(os.args) < 5 {fmt.eprintln("invalid args for worker proc")}
		run_worker(os.args[2], os.args[3], os.args[4] == "FORCE")
		return
	}

	// Analysis only: read existing run_*.jsonl logs, do not touch the meshes.
	analyse_only := len(os.args) >= 2 && os.args[1] == "--analyse"
	if analyse_only && len(os.args) >= 3 {LOG_TO_ANALYSE = os.args[2]}

	// LOGGER
	fh, err := os.open(LOGGER, {.Write, .Append, .Read, .Create})
	if err != os.ERROR_NONE {fmt.eprint("Cannot create file logger...", err); return}
	defer os.close(fh)
	file_logger := log.create_file_logger(fh, lowest = .Debug)
	defer log.destroy_file_logger(file_logger)

	// already have it downloaded
	maybe_run(false && !analyse_only, proc() {
			ok := prefetch_via_python()
			if !ok {log.error("couldn't prefetch meshes - python error. continuing nevertheless in hope that there already are some meshes.")}
			free_all(context.temp_allocator)
		}, "Python fetcher")

	// already have converted
	maybe_run(false && !analyse_only, proc() {
			fmt.println("Converting every file I can to .obj")
			convert_everything_to_obj(STX_FORCE)
			free_all(context.temp_allocator)
		}, "OBJ converter")

	// already ran
	maybe_run(!analyse_only, proc() {
			fmt.println("Testing all .obj files in assets directory")
			test_all_objs(OBJ_FORCE)
			free_all(context.temp_allocator)
		}, "OBJ tester")

	maybe_run(true, proc() {
			d := diagnose(LOG_TO_ANALYSE)
			print_diagnosis(d)
			destroy_diagnosis(&d)
			free_all(context.temp_allocator)
		}, "Test diagnosis")

	maybe_run(true, proc() {
			a := analyse(LOG_TO_ANALYSE)
			print_analysis(a)
			destroy_analysis(&a)
			free_all(context.temp_allocator)
		}, "Test analysis")
}

current_git_commit :: proc() -> string {
	state, out, errout, err := os.process_exec(
		os.Process_Desc{command = []string{"git", "rev-parse", "HEAD"}},
		context.allocator,
	)
	defer delete(out)
	defer delete(errout)
	if err != nil || !state.success {return strings.clone("unknown")}
	return strings.clone(strings.trim_space(string(out)))
}

convert_everything_to_obj :: proc(force: bool) {
	f, err := os.open(CONVERT_INFO, {.Write, .Create, .Append, .Read})
	if err != os.ERROR_NONE {return}
	defer os.close(f)

	w: Json_Log
	json_log_init(&w, f)
	defer json_log_destroy(&w)

	walker := os.walker_create(ASSETS_REL)
	defer os.walker_destroy(&walker)

	total := count_files(ASSETS_REL, wanted_callback_for_stx)
	done := 0
	print_progress(done, total)
	for info in os.walker_walk(&walker) {
		free_all(context.temp_allocator)
		if path, werr := os.walker_error(&walker); werr != nil {
			log.errorf("walk error @ %v : %v", path, werr)
			continue
		}
		if info.type == .Directory {
			if is_ignored_d(info.name) {os.walker_skip_dir(&walker)}
			continue
		}

		if ext_lower(info.fullpath) == ".stx" {
			done += 1
			dir := filepath.dir(info.fullpath)
			name := filepath.stem(info.fullpath)
			out, _ := filepath.join(
				{dir, strings.concatenate({"converted_", name, ".obj"}, context.temp_allocator)},
				context.temp_allocator,
			)
			write_json(&w, Record_Found{file = info.fullpath, event = .FOUND, out = out})
			if os.exists(out) {
				if force {os.remove(out)} else {
					write_json(&w, Record_Header{file = info.fullpath, event = .SKIP}); continue}}
			err := obj.convert_file(info.fullpath, out)
			if err == .None {
				write_json(&w, Record_Header{file = info.fullpath, event = .OK})
			} else {
				write_json(&w, Record_Header{file = info.fullpath, event = .FAIL})
			}

			print_progress(done, total)
		}
	}

	fmt.println()
}

test_all_objs :: proc(force: bool) {
	walker := os.walker_create(ASSETS_REL)
	defer os.walker_destroy(&walker)

	exe, _ := os.get_executable_path(context.allocator)
	defer delete(exe)

	log_f, err := os.open(RUN_INFO, {.Write, .Append, .Read, .Create})
	if err != os.ERROR_NONE {fmt.eprintln("cannot open run log:", err); return}
	defer os.close(log_f)
	run_log: Json_Log
	json_log_init(&run_log, log_f)
	defer json_log_destroy(&run_log)
	commit := current_git_commit()
	write_json(
		&run_log,
		Record_Run {
			event = .RUN,
			schema_version = LOG_SCHEMA_VERSION,
			timestamp = TIME_NOW,
			asset_root = ASSETS_REL,
			force = force,
			git_commit = commit,
			odin_version = ODIN_VERSION,
			build_mode = fmt.tprintf("%v", ODIN_BUILD_MODE),
			odin_debug = ODIN_DEBUG,
		},
	)
	delete(commit)

	total := count_files(ASSETS_REL, wanted_callback_for_obj)
	done := 0
	print_progress(done, total)

	for info in os.walker_walk(&walker) {
		free_all(context.temp_allocator)
		if path, werr := os.walker_error(&walker); werr != nil {
			log.errorf("\nwalk error @ %v : %v", path, werr)
			continue
		}
		if info.type == .Directory {
			if is_ignored_d(info.name) {os.walker_skip_dir(&walker)}
			continue
		}

		if ext_lower(info.fullpath) == ".obj" {
			done += 1

			// Capture the worker's stderr so a panic/assertion message is
			// preserved in the log instead of being lost in the terminal.
			state, out, errout, werr := os.process_exec(
				os.Process_Desc {
					command = {
						exe,
						"--worker",
						info.fullpath,
						RUN_INFO,
						"FORCE" if force else ":)",
					},
				},
				context.allocator,
			)

			stderr_tail := tail_text(string(errout), 2000)
			if werr != nil || !state.success {
				fmt.eprintfln(
					"\nfailed: %s exit_code=%d err=%v %s",
					info.fullpath,
					state.exit_code,
					werr,
					stderr_tail,
				)
			}
			write_json(
				&run_log,
				Record_Worker_Exit {
					file = info.fullpath,
					event = .WORKER_EXIT,
					success = werr == nil && state.success,
					exit_code = int(state.exit_code),
					err = fmt.tprintf("%v", werr),
					stderr = stderr_tail,
				},
			)
			delete(out)
			delete(errout)

			print_progress(done, total)
		}
	}

	fmt.println()
}

File_Stats :: struct {
	tested:         bool,
	compressions:   int,
	decompressions: int,
	equalities:     int,
	failures:       int,
	start:          time.Tick,
	draco_ns:       i64, // time spent in draco, excluded from the worker wall time
	external_ns:    i64, // time spent in the external implementation, also excluded
}

run_worker :: proc(obj_path, logfile_path: string, force: bool) {
	f, err := os.open(logfile_path, {.Write, .Create, .Append, .Read})
	if err != os.ERROR_NONE {return}
	defer os.close(f)

	w: Json_Log
	json_log_init(&w, f)
	defer json_log_destroy(&w)

	stats := test_file(obj_path, &w, force)
	if !stats.tested {return}

	write_json(
		&w,
		Record_Done {
			file = obj_path,
			event = .DONE,
			compressions = stats.compressions,
			decompressions = stats.decompressions,
			failures = stats.failures,
			equalities = stats.equalities,
			elapsed_ns = time.duration_nanoseconds(time.tick_since(stats.start)) -
			stats.draco_ns -
			stats.external_ns,
		},
	)
}

file_size_of :: proc(path: string) -> i64 {
	f, err := os.open(path, {.Read})
	if err != os.ERROR_NONE {return -1}
	defer os.close(f)
	size, serr := os.file_size(f)
	if serr != os.ERROR_NONE {return -1}
	return size
}

// Keeps the end of a captured stream: panics/assertions are the last thing a
// worker prints, and the full stream may contain a long progress trace.
tail_text :: proc(text: string, limit: int) -> string {
	s := strings.trim_space(text)
	if limit > 0 && len(s) > limit {s = s[len(s) - limit:]}
	return s
}

emit_problems :: proc(w: ^Json_Log, fullpath: string, r: validator.Mesh_Report) {
	if n := len(r.non_finite_vertices); n > 0 {
		emit_problem(w, fullpath, "non_finite", n, int(r.non_finite_vertices[0]))
	}
	if n := len(r.degenerate_triangles); n > 0 {
		emit_problem(w, fullpath, "degenerate", n, int(r.degenerate_triangles[0]))
	}
	if n := len(r.duplicate_triangles); n > 0 {
		emit_problem(w, fullpath, "duplicate", n, int(r.duplicate_triangles[0]))
	}
	if n := len(r.same_dir_edges); n > 0 {
		emit_problem(w, fullpath, "same_dir", n, int(r.same_dir_edges[0].a))
	}
	if n := len(r.nonmanifold_edges); n > 0 {
		emit_problem(w, fullpath, "nonmanifold_edge", n, int(r.nonmanifold_edges[0].a))
	}
	if n := len(r.nonmanifold_vertices); n > 0 {
		emit_problem(w, fullpath, "nonmanifold_vertex", n, int(r.nonmanifold_vertices[0].v))
	}
	if n := len(r.unreferenced_vertices); n > 0 {
		emit_problem(w, fullpath, "unreferenced", n, int(r.unreferenced_vertices[0].v))
	}
}

emit_problem :: proc(w: ^Json_Log, fullpath, kind: string, count, first: int) {
	write_json(
		w,
		Record_Problem {
			file = fullpath,
			event = .PROBLEM,
			kind = kind,
			count = count,
			first = first,
		},
	)
}

test_file :: proc(fullpath: string, w: ^Json_Log, force: bool) -> (stats: File_Stats) {
	stats.start = time.tick_now()
	dir := filepath.dir(fullpath)
	name := filepath.stem(fullpath)
	out, _ := filepath.join(
		{dir, strings.concatenate({"compressed_", name, ".ebk"}, context.temp_allocator)},
		context.temp_allocator,
	)
	write_json(w, Record_Found{file = fullpath, event = .FOUND, out = out})
	if os.exists(out) {
		if force {
			os.remove(out)
		} else {
			write_json(w, Record_Header{file = fullpath, event = .SKIP})
			return
		}}

	orig_mesh := ct.Corner_Table{}
	defer ct.destroy(&orig_mesh)

	ok := ct.load(&orig_mesh, fullpath)
	write_json(w, Record_Loaded{file = fullpath, event = .LOADED, ok = ok})
	if !ok {
		stats.failures += 1
		return
	}

	obj_bytes := file_size_of(fullpath)
	r := validator.diagnose_mesh(orig_mesh)
	defer validator.destroy_report(&r)
	write_json(
		w,
		Record_Diagnose {
			file = fullpath,
			event = .DIAGNOSE,
			vertex_count = r.vertex_count,
			triangle_count = r.triangle_count,
			edge_count = r.edge_count,
			component_count = r.component_count,
			boundary_loop_count = r.boundary_loop_count,
			signature = r.signature,
			geometry_signature = r.geometry_signature,
			closed = r.closed,
			manifold = r.manifold,
			oriented = r.oriented,
			border = r.border,
			non_finite = len(r.non_finite_vertices),
			degenerate = len(r.degenerate_triangles),
			duplicate = len(r.duplicate_triangles),
			same_dir = len(r.same_dir_edges),
			nonmanifold_edges = len(r.nonmanifold_edges),
			nonmanifold_verts = len(r.nonmanifold_vertices),
			unreferenced = len(r.unreferenced_vertices),
			obj_bytes = obj_bytes,
		},
	)
	emit_problems(w, fullpath, r)

	if DRACO_ENABLED {
		stats.draco_ns = test_draco(fullpath, w, obj_bytes)
	}

	if EBK_EXTERNAL_ENABLED {
		stats.external_ns = test_external_ebk(fullpath, w, obj_bytes)
	}

	stats.tested = true
	test_mesh(fullpath, w, out, orig_mesh, obj_bytes, &stats)
	return
}

test_mesh :: proc(
	fullpath: string,
	w: ^Json_Log,
	out: string,
	orig_mesh: ct.Corner_Table,
	source_bytes: i64,
	stats: ^File_Stats,
) {
	test_one_compression(fullpath, w, out, orig_mesh, .RAW, source_bytes, stats)
	if os.exists(out) {os.remove(out)}
	test_one_compression(fullpath, w, out, orig_mesh, .DELTA_PARALLELOGRAM, source_bytes, stats)
}
// with all decompressions
test_one_compression :: proc(
	fullpath: string,
	w: ^Json_Log,
	out: string,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
	source_bytes: i64,
	stats: ^File_Stats,
) {
	start := time.tick_now()
	err, em := ebk.compress_table(orig_mesh, codec)
	elapsed := time.tick_since(start)

	// On error the encoder returns a nil mesh; never dereference it before the
	// error check (that used to crash every worker on an invalid input mesh).
	symbols, vertices, topology, components: int
	if em != nil {
		symbols = len(em.symbols)
		vertices = len(em.vertices)
		topology = len(em.topology)
		components = len(em.components)
	}
	write_json(
		w,
		Record_Compression {
			file = fullpath,
			event = .COMPRESSION,
			error = err,
			codec = codec,
			nanoseconds = time.duration_nanoseconds(elapsed),
			symbols = symbols,
			vertices = vertices,
			topology = topology,
			components = components,
		},
	)

	if err != .NONE {
		stats.failures += 1
		return
	}
	defer ebk.destroy_em(em)
	stats.compressions += 1

	ok := ebk.write(em^, out)
	encoded_bytes: i64 = -1
	if ok {encoded_bytes = file_size_of(out)}
	write_json(
		w,
		Record_Save {
			file = fullpath,
			event = .SAVE_FILE,
			codec = codec,
			ok = ok,
			bytes = encoded_bytes,
			source_bytes = source_bytes,
		},
	)
	if !ok {
		stats.failures += 1
		return
	}

	test_one_decompression(fullpath, w, em^, orig_mesh, codec, .WRAP_AND_ZIP, stats)
	test_one_decompression(fullpath, w, em^, orig_mesh, codec, .SPIRALE_REVERSI, stats)

}
test_one_decompression :: proc(
	fullpath: string,
	w: ^Json_Log,
	em: ebk.Encoded_Mesh,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
	decoder: ebk.Decoder_Kind,
	stats: ^File_Stats,
) {
	new_mesh := ct.Corner_Table{}
	defer ct.destroy(&new_mesh)

	start := time.tick_now()
	err := ebk.decode_mesh(em, &new_mesh, decoder)
	elapsed := time.tick_since(start)

	write_json(
		w,
		Record_Decompression {
			file = fullpath,
			event = .DECOMPRESSION,
			error = err,
			codec = codec,
			decoder = decoder,
			nanoseconds = time.duration_nanoseconds(elapsed),
		},
	)
	if err != .NONE {
		stats.failures += 1
		return
	}
	stats.decompressions += 1
	ref := ebk.quantized_reference(orig_mesh, em.quant)
	defer ebk.destroy_quantized_reference(&ref)
	difference := validator.mesh_diff(ref, new_mesh)
	ok := difference == .None
	write_json(
		w,
		Record_Equality {
			file = fullpath,
			event = .EQUALITY,
			equal = ok,
			difference = difference,
			codec = codec,
			decoder = decoder,
		},
	)
	if ok {
		stats.equalities += 1
	} else {
		stats.failures += 1
	}
}

prefetch_via_python :: proc() -> (ok: bool) {
	if false { 	// install dependencies
		command := []string {
			abs_path(PYTHON_REL),
			"-m",
			"pip",
			"install",
			"numpy",
			"scipy",
			"thingi10k",
		}
		defer delete(command)
		state, out, errout, err := os.process_exec(
			os.Process_Desc{command = command[:], working_dir = abs_path(PY_SCRIPT_REL)},
			context.allocator,
		)
		defer delete(out)
		defer delete(errout)

		if err != nil {
			fmt.eprintln("failed to launch:", err)
			return false
		}
		if !state.success || state.exit_code != 0 {
			fmt.eprintfln("python exited with %d:\n%s", state.exit_code, string(errout))
			return
		}
	}

	{ 	// fetch all meshes
		command := make([dynamic]string, context.temp_allocator)
		defer delete(command)
		append(
			&command,
			abs_path(PYTHON_REL),
			abs_path(PY_SCRIPT_REL),
			"fetch",
			"--out",
			abs_path(FETCHED_REL + "/meshes"),
			"--format",
			"obj",
			"--thingi-scan",
			"100000",
			"--thingi-top",
			"100000",
			"--thingi-bad",
			"100000",
			"--thingi-max-vertices",
			"1000000000",
			"--no-analyze",
		)

		state, out, errout, err := os.process_exec(
			os.Process_Desc{command = command[:]},
			context.allocator,
		)
		defer delete(out)
		defer delete(errout)

		if err != nil {
			fmt.eprintln("failed to launch:", err)
			return false
		}
		if !state.success || state.exit_code != 0 {
			fmt.eprintfln("python exited with %d:\n%s", state.exit_code, string(errout))
			return
		}
	}

	return true
}

is_ignored_d :: proc(name: string) -> bool {
	for ignored in IGNORED_DIRS {
		if name == ignored {return true}
	}
	return false
}

// hehe
abs_path :: proc(rel_path: string) -> string {
	path, ok := filepath.abs(rel_path, context.temp_allocator)
	return path
}

count_files :: proc(
	root: string,
	wanted_callback: proc(w: ^os.Walker, info: os.File_Info) -> bool,
) -> (
	n: int,
) {
	w := os.walker_create(root)
	defer os.walker_destroy(&w)
	for info in os.walker_walk(&w) {
		if _, werr := os.walker_error(&w); werr != nil {continue}
		if wanted_callback(&w, info) {n += 1}
	}
	return
}

wanted_callback_for_stx :: proc(w: ^os.Walker, info: os.File_Info) -> bool {
	if info.type == .Directory {
		if is_ignored_d(info.name) {os.walker_skip_dir(w)}
		return false
	}

	if ext_lower(info.fullpath) == ".stx" {return true}
	return false
}

wanted_callback_for_obj :: proc(w: ^os.Walker, info: os.File_Info) -> bool {
	if info.type == .Directory {
		if is_ignored_d(info.name) {os.walker_skip_dir(w)}
		return false
	}

	if ext_lower(info.fullpath) == ".obj" {return true}
	return false
}

print_progress :: proc(done, total: int) {
	pct := 100 * done / max(total, 1)
	fmt.printf("\r\x1b[K[%d/%d] %d%%", done, total, pct)
}

ext_lower :: proc(path: string) -> string {
	return strings.to_lower(filepath.ext(path), context.temp_allocator)
}


/////////////// EXTERNAL TOOLS ////////////////

External_Tool_Run :: struct {
	ok:        bool,
	ns:        i64,
	exit_code: int,
	stderr:    string,
}

Draco_Run :: External_Tool_Run

// Runs one external tool with the same interface used by Draco:
// <exe> <args> -i <input path> -o <output path>.
// The measured interval covers process startup and the tool's own file I/O.
run_external_tool :: proc(
	exe: string,
	args: []string,
	in_path, out_path: string,
	extra: []string = nil,
) -> (
	r: External_Tool_Run,
) {
	command := make([dynamic]string, context.temp_allocator)
	append(&command, exe)
	append(&command, ..args)
	append(&command, ..extra)
	if exe == EBK_EXTERNAL_ENCODER_EXE_PATH {
		inp := strings.join({"-input:", in_path}, "", context.temp_allocator)
		out := strings.join({"-out:", out_path}, "", context.temp_allocator)
		append(&command, inp, out)
	} else { 	// draco
		append(&command, "-i", in_path, "-o", out_path)
	}

	start := time.tick_now()
	state, out, errout, err := os.process_exec(
		os.Process_Desc{command = command[:]},
		context.allocator,
	)
	r.ns = time.duration_nanoseconds(time.tick_since(start))
	if len(errout) > 0 {
		r.stderr = strings.clone(tail_text(string(errout), 2000), context.allocator)
	}
	delete(out)
	delete(errout)

	if err != nil {
		r.exit_code = -1
		return
	}
	r.exit_code = int(state.exit_code)
	r.ok = state.success && state.exit_code == 0
	return
}

run_draco_tool :: proc(exe: string, args: []string, in_path, out_path: string) -> (r: Draco_Run) {
	r = run_external_tool(exe, args, in_path, out_path)
	// Draco records do not carry stderr yet; keep the old log shape unchanged.
	delete(r.stderr)
	r.stderr = ""
	return
}

// Returns the total ns spent in draco (both steps).
test_draco :: proc(fullpath: string, w: ^Json_Log, source_bytes: i64) -> (total_ns: i64) {
	dir := filepath.dir(fullpath)
	name := filepath.stem(fullpath)
	drc, _ := filepath.join(
		{dir, strings.concatenate({"draco_", name, ".drc"}, context.temp_allocator)},
		context.temp_allocator,
	)
	// .ply on purpose: a decoded .obj would be picked up by the OBJ walker as a new input.
	ply, _ := filepath.join(
		{dir, strings.concatenate({"draco_decoded_", name, ".ply"}, context.temp_allocator)},
		context.temp_allocator,
	)
	if os.exists(drc) {os.remove(drc)}

	enc := run_draco_tool(DRACO_ENCODER_EXE_PATH, DRACO_ENCODER_ARGS, fullpath, drc)
	total_ns += enc.ns
	drc_bytes: i64 = -1
	if enc.ok {drc_bytes = file_size_of(drc)}
	enc_ok := enc.ok && drc_bytes >= 0
	write_json(
		w,
		Record_Draco_Compression {
			file = fullpath,
			event = .DRACO_COMPRESSION,
			ok = enc_ok,
			exit_code = enc.exit_code,
			nanoseconds = enc.ns,
			bytes = drc_bytes,
			source_bytes = source_bytes,
		},
	)
	if !enc_ok {return}

	dec := run_draco_tool(DRACO_DECODER_EXE_PATH, DRACO_DECODER_ARGS, drc, ply)
	total_ns += dec.ns
	write_json(
		w,
		Record_Draco_Decompression {
			file = fullpath,
			event = .DRACO_DECOMPRESSION,
			ok = dec.ok,
			exit_code = dec.exit_code,
			nanoseconds = dec.ns,
		},
	)
	if os.exists(ply) {os.remove(ply)}
	return
}

// Returns the total ns spent in the external implementation (all steps).
test_external_ebk :: proc(fullpath: string, w: ^Json_Log, source_bytes: i64) -> (total_ns: i64) {
	dir := filepath.dir(fullpath)
	name := filepath.stem(fullpath)

	for codec in EXTERNAL_CODECS {
		codec_name := fmt.tprintf("%v", codec)
		encoded, _ := filepath.join(
			{
				dir,
				strings.concatenate(
					{"external_ebk_", name, "_", codec_name, EBK_EXTERNAL_ENCODED_EXT},
					context.temp_allocator,
				),
			},
			context.temp_allocator,
		)
		if os.exists(encoded) {os.remove(encoded)}

		enc := run_external_tool(
			EBK_EXTERNAL_ENCODER_EXE_PATH,
			EBK_EXTERNAL_ENCODER_ARGS,
			fullpath,
			encoded,
			{fmt.tprintf("%s%v", EBK_EXTERNAL_CODEC_ARG, codec)},
		)
		total_ns += enc.ns
		encoded_bytes: i64 = -1
		if enc.ok {encoded_bytes = file_size_of(encoded)}
		enc_ok := enc.ok && encoded_bytes >= 0
		write_json(
			w,
			Record_External_Compression {
				file = fullpath,
				event = .EXTERNAL_COMPRESSION,
				codec = codec_name,
				ok = enc_ok,
				exit_code = enc.exit_code,
				nanoseconds = enc.ns,
				bytes = encoded_bytes,
				source_bytes = source_bytes,
				stderr = enc.stderr,
			},
		)
		delete(enc.stderr)
		if !enc_ok {
			if os.exists(encoded) {os.remove(encoded)}
			continue
		}

		for decoder in EXTERNAL_DECODERS {
			decoder_name := fmt.tprintf("%v", decoder)
			decoded, _ := filepath.join(
				{
					dir,
					strings.concatenate(
						{
							"external_ebk_decoded_",
							name,
							"_",
							codec_name,
							"_",
							decoder_name,
							EBK_EXTERNAL_DECODED_EXT,
						},
						context.temp_allocator,
					),
				},
				context.temp_allocator,
			)
			if os.exists(decoded) {os.remove(decoded)}

			dec := run_external_tool(
				EBK_EXTERNAL_DECODER_EXE_PATH,
				EBK_EXTERNAL_DECODER_ARGS,
				encoded,
				decoded,
				{fmt.tprintf("%s%v", EBK_EXTERNAL_DECODER_ARG, decoder)},
			)
			total_ns += dec.ns
			write_json(
				w,
				Record_External_Decompression {
					file = fullpath,
					event = .EXTERNAL_DECOMPRESSION,
					codec = codec_name,
					decoder = decoder_name,
					ok = dec.ok,
					exit_code = dec.exit_code,
					nanoseconds = dec.ns,
					stderr = dec.stderr,
				},
			)
			delete(dec.stderr)
			if os.exists(decoded) {os.remove(decoded)}
		}
		if os.exists(encoded) {os.remove(encoded)}
	}
	return
}
