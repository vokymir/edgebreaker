package main

import ebk ".."
import ct "../../corner_table"
import validator "../../mesh_diagnose"
import obj "../../obj"

import "core:fmt"
import "core:log"
import "core:os"
import "core:path/filepath"
import "core:strings"

Error :: enum u8 {
	OK          = 0,
	INVALID_DIR = 1,
}

ASSETS_REL :: "../../../assets"
PYTHON_REL :: ASSETS_REL + "/fetched/.venv/bin/python"
PREFETCH_SCRIPT_REL :: ASSETS_REL + "/fetched/downloader.py"

IGNORED_D := []string{"__pycache__", ".venv", "_downloads", "fonts"}
ALLOWED_F := []string{".obj", ".stx"}

Work_Error :: enum {
	SKIPPED, // due to force=false
	CANNOT_LOAD_OBJ,
	FAILED_COMPRESSION,
	FAILED_DECOMPRESSION,
	MESH_NOT_EQUAL,
}

My_Obscure_Codec_Info_Dont_Use_Directly :: enum {
	IRRELEVANT,
}
Codec :: union {
	ebk.Vertex_Codec_Kind,
	My_Obscure_Codec_Info_Dont_Use_Directly,
}

My_Obscure_Decoder_Info_Dont_Use_Directly :: enum {
	IRRELEVANT,
}
Decoder :: union {
	ebk.Decoder_Kind,
	My_Obscure_Decoder_Info_Dont_Use_Directly,
}

Bad_Mesh :: struct {
	path:    string,
	codec:   Codec,
	decoder: Decoder,
}

Global :: struct {
	//
	converted_from_stx:     int,
	failed_stx_conversions: int,
	//
	tried_objs:             int,
	errors:                 map[Work_Error][dynamic]Bad_Mesh,
}

GLOB := Global{}

bad :: proc {
	bad_path_is_string,
	bad_path_is_info,
}

bad_path_is_string :: proc(
	err: Work_Error,
	path: string,
	codec: Codec = .IRRELEVANT,
	decoder: Decoder = .IRRELEVANT,
) {
	append(&GLOB.errors[err], {path = path, codec = codec, decoder = decoder})
}

bad_path_is_info :: proc(
	err: Work_Error,
	info: os.File_Info,
	codec: Codec = .IRRELEVANT,
	decoder: Decoder = .IRRELEVANT,
) {
	append(&GLOB.errors[err], {path = info.fullpath, codec = codec, decoder = decoder})
}

main :: proc() {
	fh, err := os.open("run.log", os.O_WRONLY | os.O_CREATE | os.O_APPEND)
	if err != os.ERROR_NONE {fmt.eprint("Cannot create file logger..."); return}
	defer os.close(fh)
	file_logger := log.create_file_logger(fh, lowest = .Debug)
	defer log.destroy_file_logger(file_logger)

	if false { 	// now I already have it downloaded
		ok := prefetch_via_python()
		if !ok {log.error("couldn't prefetch meshes - python error. continuing nevertheless in hope that there already are some meshes.")}
	}

	fmt.println("Converting every file I can to .obj")
	convert_everything_to_obj(false)
	fmt.println("Testing all .obj files in assets directory")
	test_all_objs(false)
}

convert_everything_to_obj :: proc(force: bool) {
	walker := os.walker_create(ASSETS_REL)
	defer os.walker_destroy(&walker)

	total := count_files(ASSETS_REL, wanted_callback_for_stx)
	done := 0
	print_progress(done, total)
	for info in os.walker_walk(&walker) {
		if path, werr := os.walker_error(&walker); werr != nil {
			log.errorf("walk error @ %v : %v", path, werr)
			continue
		}
		if info.type == .Directory {
			if is_ignored_d(info.name) {os.walker_skip_dir(&walker)}
			continue
		}

		if ext_lower(info.fullpath) == ".stx" {
			dir := filepath.dir(info.fullpath)
			name := filepath.stem(info.fullpath)
			out, _ := filepath.join(
				{dir, strings.concatenate({"converted_", name, ".obj"}, context.temp_allocator)},
				context.temp_allocator,
			)
			if os.exists(out) {if force {os.remove(out)} else {continue}}
			err := obj.convert_file(info.fullpath, out)
			if err == .None {GLOB.converted_from_stx += 1} else {GLOB.failed_stx_conversions += 1}

			done += 1
			print_progress(done, total)
		}
	}

	fmt.println()
}

// if force=true, will force retest all obj files
test_all_objs :: proc(force: bool) {
	walker := os.walker_create(ASSETS_REL)
	defer os.walker_destroy(&walker)

	total := count_files(ASSETS_REL, wanted_callback_for_obj)
	done := 0
	print_progress(done, total)
	for info in os.walker_walk(&walker) {
		if path, werr := os.walker_error(&walker); werr != nil {
			log.errorf("walk error @ %v : %v", path, werr)
			continue
		}
		if info.type == .Directory {
			if is_ignored_d(info.name) {os.walker_skip_dir(&walker)}
			continue
		}

		if ext_lower(info.fullpath) == ".obj" {
			GLOB.tried_objs += 1
			test_file(info, force)

			done += 1
			print_progress(done, total)
		}
	}

	fmt.println()
}
test_file :: proc(info: os.File_Info, force: bool) {
	dir := filepath.dir(info.fullpath)
	name := filepath.stem(info.fullpath)
	out, _ := filepath.join(
		{dir, strings.concatenate({"compressed_", name, ".ebk"}, context.temp_allocator)},
		context.temp_allocator,
	)
	if os.exists(out) {
		if force {os.remove(out)} else {bad(.SKIPPED, info); return}
	}

	orig_mesh := ct.Corner_Table{}

	ok := ct.load(&orig_mesh, info.fullpath)
	if !ok {bad(.CANNOT_LOAD_OBJ, info); return}

	test_mesh(info, out, orig_mesh)
}
test_mesh :: proc(info: os.File_Info, out: string, orig_mesh: ct.Corner_Table) {
	test_one_compression(info, out, orig_mesh, .RAW)
	test_one_compression(info, out, orig_mesh, .DELTA_PARALLELOGRAM)
}
// with all decompressions
test_one_compression :: proc(
	info: os.File_Info,
	out: string,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
) {
	err := ebk.compress_file(info.fullpath, out, codec)
	if err != .NONE {bad(.FAILED_COMPRESSION, info, codec); return}
	test_one_decompression(info, out, orig_mesh, codec, .WRAP_AND_ZIP)
	test_one_decompression(info, out, orig_mesh, codec, .SPIRALE_REVERSI)
}
test_one_decompression :: proc(
	info: os.File_Info,
	out: string,
	orig_mesh: ct.Corner_Table,
	codec: ebk.Vertex_Codec_Kind,
	decoder: ebk.Decoder_Kind,
) {
	new_mesh := ct.Corner_Table{}
	err := ebk.decode_file(out, &new_mesh, decoder)
	if err != .NONE {bad(.FAILED_DECOMPRESSION, info, codec, decoder)}
	// <> ?
	ok := validator.mesh_eq(orig_mesh, new_mesh)
	if !ok {bad(.MESH_NOT_EQUAL, info, codec, decoder)}
}

prefetch_via_python :: proc() -> (ok: bool) {
	if false { 	// install dependencies
		command := []string{"pip", "install", "numpy", "scipy", "thingi10k"}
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

	{ 	// fetch all meshes
		command := make([dynamic]string, context.temp_allocator)
		append(
			&command,
			abs_path(PYTHON_REL),
			abs_path(PREFETCH_SCRIPT_REL),
			"fetch",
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

		fmt.print(strings.join(command[:], " "))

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
	for ignored in IGNORED_D {
		if name == ignored {return true}
	}
	return false
}

// hehe
abs_path :: proc(rel_path: string) -> string {
	path, ok := filepath.abs(rel_path)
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
	fmt.eprintf("\r\x1b[K[%d/%d] %.0f%%", done, total, 100 * f32(done) / f32(max(total, 1)))
}

ext_lower :: proc(path: string) -> string {
	return strings.to_lower(filepath.ext(path), context.temp_allocator)
}
