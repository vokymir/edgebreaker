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
ASSETS_REL :: "../../../assets"
FETCHED_REL :: ASSETS_REL + "/fetched"
PYTHON_REL :: FETCHED_REL + "/.venv/bin/python"
PY_SCRIPT_REL :: FETCHED_REL + "/downloader.py"

// for file tree walking
IGNORED_DIRS :: []string{"__pycache__", ".venv", "_downloads", "fonts"}

TIME_NOW: i64
CONVERT_INFO: string
RUN_INFO: string
LOGGER: string

init_filenames :: proc() {
	TIME_NOW = time.to_unix_seconds(time.now())
	CONVERT_INFO = timed_filename("./convert.info")
	RUN_INFO = timed_filename("./run.info")
	LOGGER = timed_filename("./run.log")
}

timed_filename :: proc(f: string) -> string {
	return fmt.aprintf("%s/%s_%d%s", filepath.dir(f), filepath.stem(f), TIME_NOW, filepath.ext(f))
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

	// LOGGER
	fh, err := os.open(LOGGER, {.Write, .Append, .Read, .Create})
	if err != os.ERROR_NONE {fmt.eprint("Cannot create file logger...", err); return}
	defer os.close(fh)
	file_logger := log.create_file_logger(fh, lowest = .Debug)
	defer log.destroy_file_logger(file_logger)

	if false { 	// now I already have it downloaded
		ok := prefetch_via_python()
		if !ok {log.error("couldn't prefetch meshes - python error. continuing nevertheless in hope that there already are some meshes.")}
		free_all(context.temp_allocator)
	}

	if false {
		fmt.println("Converting every file I can to .obj")
		convert_everything_to_obj(false)
		free_all(context.temp_allocator)
	}

	if true {
		fmt.println("Testing all .obj files in assets directory")
		test_all_objs(false)
		free_all(context.temp_allocator)
	}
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

// if force=true, will force retest all obj files
test_all_objs :: proc(force: bool) {
	walker := os.walker_create(ASSETS_REL)
	defer os.walker_destroy(&walker)

	exe, _ := os.get_executable_path(context.allocator)
	defer delete(exe)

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
			p, err := os.process_start(
				{
					command = {
						exe,
						"--worker",
						info.fullpath,
						RUN_INFO,
						"FORCE" if force else ":)",
					},
					stdout = os.stdout,
					stderr = os.stderr,
				},
			)
			if err != os.ERROR_NONE {
				fmt.eprintln("\nfailed to launch:", err)
				continue
			}

			state, werr := os.process_wait(p)
			if werr != os.ERROR_NONE || !state.success {
				fmt.eprintfln(
					"\nfailed: %s exit_code=%d err=%v",
					info.fullpath,
					state.exit_code,
					werr,
				)
			}

			print_progress(done, total)
		}
	}

	fmt.println()
}

run_worker :: proc(obj_path, logfile_path: string, force: bool) {
	f, err := os.open(logfile_path, {.Write, .Create, .Append, .Read})
	if err != os.ERROR_NONE {return}
	defer os.close(f)

	w: Json_Log
	json_log_init(&w, f)
	defer json_log_destroy(&w)

	test_file(obj_path, &w, force)

	write_json(&w, Record_Header{file = obj_path, event = .DONE})
}

test_file :: proc(fullpath: string, w: ^Json_Log, force: bool) {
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
	if !ok {return}

	r := validator.diagnose_mesh(orig_mesh)
	defer validator.destroy_report(&r)
	write_json(
		w,
		Record_Diagnose {
			file = fullpath,
			event = .DIAGNOSE,
			vertices = r.vertex_count,
			triangles = r.triangle_count,
			edges = r.edge_count,
			components = r.component_count,
			boundary_loops = r.boundary_loop_count,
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
		},
	)

	test_mesh(fullpath, w, out, orig_mesh)
}
test_mesh :: proc(fullpath: string, w: ^Json_Log, out: string, orig_mesh: ct.Corner_Table) {
	test_one_compression(fullpath, w, out, orig_mesh, .RAW)
	if os.exists(out) {os.remove(out)}
	test_one_compression(fullpath, w, out, orig_mesh, .DELTA_PARALLELOGRAM)
}
// with all decompressions
test_one_compression :: proc(
	fullpath: string,
	w: ^Json_Log,
	out: string,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
) {
	start := time.tick_now()
	err, em := ebk.compress_table(orig_mesh, codec)
	elapsed := time.tick_since(start)
	write_json(
		w,
		Record_Compression {
			file = fullpath,
			event = .COMPRESSION,
			error = err,
			codec = codec,
			nanoseconds = time.duration_nanoseconds(elapsed),
			symbols = len(em.symbols),
			vertices = len(em.vertices),
			topology = len(em.topology),
			components = len(em.components),
		},
	)

	if err != .NONE {return}
	defer ebk.destroy_em(em)

	ok := ebk.write(em^, out)
	write_json(w, Record_Save{file = fullpath, event = .SAVE_FILE, ok = ok})
	if !ok {return}
	f, ferr := os.open(out, {.Read})
	if ferr == os.ERROR_NONE {
		filesize, serr := os.file_size(f)
		if serr != os.ERROR_NONE {filesize = -1}
		write_json(w, Record_File_Size{file = fullpath, event = .FILE_SIZE, bytes = filesize})
		os.close(f)
	}

	test_one_decompression(fullpath, w, em^, orig_mesh, codec, .WRAP_AND_ZIP)
	test_one_decompression(fullpath, w, em^, orig_mesh, codec, .SPIRALE_REVERSI)

}
test_one_decompression :: proc(
	fullpath: string,
	w: ^Json_Log,
	em: ebk.Encoded_Mesh,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
	decoder: ebk.Decoder_Kind,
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
	if err != .NONE {return}
	// <> ?
	ok := validator.mesh_eq(orig_mesh, new_mesh)
	write_json(w, Record_Equality{file = fullpath, event = .EQUALITY, equal = ok})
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

		fmt.print(strings.join(command[:], " ", context.temp_allocator))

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
	fmt.eprintf("\r\x1b[K[%d/%d] %d%%", done, total, pct)
}

ext_lower :: proc(path: string) -> string {
	return strings.to_lower(filepath.ext(path), context.temp_allocator)
}
