package main

import ebk ".."
import ct "../../corner_table"
import validator "../../mesh_diagnose"
import obj "../../obj"

import "core:encoding/csv"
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

	w: csv.Writer
	csv.writer_init(&w, os.to_stream(f))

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
			csv.write(&w, {info.fullpath, "FOUND", "OUT", out})
			if os.exists(out) {
				if force {os.remove(out)} else {
					csv.write(&w, {info.fullpath, "SKIP"}); continue}}
			err := obj.convert_file(info.fullpath, out)
			if err == .None {
				csv.write(&w, {info.fullpath, "OK"})
			} else {
				csv.write(&w, {info.fullpath, "FAIL"})
			}

			csv.writer_flush(&w)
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

	w: csv.Writer
	csv.writer_init(&w, os.to_stream(f))

	test_file(obj_path, &w, force)

	csv.write(&w, {obj_path, "DONE"})
}

test_file :: proc(fullpath: string, w: ^csv.Writer, force: bool) {
	dir := filepath.dir(fullpath)
	name := filepath.stem(fullpath)
	out, _ := filepath.join(
		{dir, strings.concatenate({"compressed_", name, ".ebk"}, context.temp_allocator)},
		context.temp_allocator,
	)
	csv.write(w, {fullpath, "FOUND", "OUT", out})
	csv.writer_flush(w)
	if os.exists(out) {
		if force {
			os.remove(out)
		} else {
			csv.write(w, {fullpath, "SKIP"})
			csv.writer_flush(w)
			return
		}}

	orig_mesh := ct.Corner_Table{}
	defer ct.destroy(&orig_mesh)

	ok := ct.load(&orig_mesh, fullpath)
	csv.write(w, {fullpath, "LOADED", to_string(ok)})
	csv.writer_flush(w)
	if !ok {return}

	r := validator.diagnose_mesh(orig_mesh)
	defer validator.destroy_report(&r)
	csv.write(
		w,
		{
			fullpath,
			"DIAGNOSE",
			to_string(r.vertex_count),
			to_string(r.triangle_count),
			to_string(r.edge_count),
			to_string(r.component_count),
			to_string(r.boundary_loop_count),
			to_string(r.signature),
			to_string(r.geometry_signature),
			to_string(r.closed),
			to_string(r.manifold),
			to_string(r.oriented),
			to_string(r.border),
			to_string(len(r.non_finite_vertices)),
			to_string(len(r.degenerate_triangles)),
			to_string(len(r.duplicate_triangles)),
			to_string(len(r.same_dir_edges)),
			to_string(len(r.nonmanifold_edges)),
			to_string(len(r.nonmanifold_vertices)),
			to_string(len(r.unreferenced_vertices)),
		},
	)
	csv.writer_flush(w)

	test_mesh(fullpath, w, out, orig_mesh)
}
test_mesh :: proc(fullpath: string, w: ^csv.Writer, out: string, orig_mesh: ct.Corner_Table) {
	test_one_compression(fullpath, w, out, orig_mesh, .RAW)
	if os.exists(out) {os.remove(out)}
	test_one_compression(fullpath, w, out, orig_mesh, .DELTA_PARALLELOGRAM)
}
// with all decompressions
test_one_compression :: proc(
	fullpath: string,
	w: ^csv.Writer,
	out: string,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
) {
	start := time.tick_now()
	err, em := ebk.compress_table(orig_mesh, codec)
	elapsed := time.tick_since(start)
	csv.write(
		w,
		{
			fullpath,
			"COMPRESSION",
			to_string(err),
			to_string(codec),
			to_string(elapsed),
			to_string(len(em.symbols)),
			to_string(len(em.vertices)),
			to_string(len(em.topology)),
			to_string(len(em.components)),
		},
	)
	csv.writer_flush(w)

	if err != .NONE {return}
	defer ebk.destroy_em(em)

	ok := ebk.write(em^, out)
	csv.write(w, {fullpath, "SAVE_FILE", to_string(ok)})
	csv.writer_flush(w)
	if !ok {return}
	f, ferr := os.open(out, {.Read})
	if ferr == os.ERROR_NONE {
		filesize, serr := os.file_size(f)
		if serr != os.ERROR_NONE {filesize = -1}
		csv.write(w, {fullpath, "FILE_SIZE", to_string(filesize)})
		csv.writer_flush(w)
		os.close(f)
	}

	test_one_decompression(fullpath, w, em^, orig_mesh, codec, .WRAP_AND_ZIP)
	test_one_decompression(fullpath, w, em^, orig_mesh, codec, .SPIRALE_REVERSI)

}
test_one_decompression :: proc(
	fullpath: string,
	w: ^csv.Writer,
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

	csv.write(
		w,
		{
			fullpath,
			"DECOMPRESSION",
			to_string(err),
			to_string(codec),
			to_string(decoder),
			to_string(elapsed),
		},
	)
	csv.writer_flush(w)
	if err != .NONE {return}
	// <> ?
	ok := validator.mesh_eq(orig_mesh, new_mesh)
	csv.write(w, {fullpath, "EQUALITY", to_string(ok)})
	csv.writer_flush(w)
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

// printing things

to_string :: proc {
	vertex_codec_to_string,
	step_error_to_string,
	elapsed_to_string,
	bool_to_string,
	decoder_to_string,
	i64_to_string,
	int_to_string,
	u64_to_string,
}

vertex_codec_to_string :: proc(c: ebk.Vertex_Codec_Kind) -> string {
	switch c {
	case .RAW:
		return "RW"
	case .DELTA_PARALLELOGRAM:
		return "DP"
	}
	return "XX"
}

step_error_to_string :: proc(e: ebk.Step_Error) -> string {
	return fmt.tprintf("%d", e)
}

elapsed_to_string :: proc(t: time.Duration) -> string {
	return fmt.tprintf("%d", time.duration_nanoseconds(t))
}

bool_to_string :: proc(b: bool) -> string {
	return "0" if b else "1" // its easier to reason about 0 being OK everywhere
}

decoder_to_string :: proc(d: ebk.Decoder_Kind) -> string {
	return fmt.tprintf("%d", d)
}

i64_to_string :: proc(i: i64) -> string {
	return fmt.tprintf("%d", i)
}

int_to_string :: proc(i: int) -> string {
	return fmt.tprintf("%d", i)
}

u64_to_string :: proc(u: u64) -> string {
	return fmt.tprintf("%d", u)
}
