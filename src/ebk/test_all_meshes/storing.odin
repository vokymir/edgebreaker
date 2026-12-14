package main

import ebk ".."
import mesh_diag "../../mesh_diagnose"

import "core:encoding/json"
import "core:io"
import "core:log"
import "core:os"
import "core:strings"

Event :: enum u8 {
	RUN,
	FOUND,
	SKIP,
	OK,
	FAIL,
	LOADED,
	DIAGNOSE,
	PROBLEM,
	COMPRESSION,
	SAVE_FILE,
	DECOMPRESSION,
	EQUALITY,
	WORKER_EXIT,
	DONE,
	DRACO_COMPRESSION,
	DRACO_DECOMPRESSION,
	EXTERNAL_COMPRESSION,
	EXTERNAL_DECOMPRESSION,
}

JSON_OPTS :: json.Marshal_Options {
	use_enum_names = true, // enum fields become readable strings
}

Json_Log :: struct {
	w:    io.Writer,
	buf:  strings.Builder,
	opts: json.Marshal_Options,
}

json_log_init :: proc(l: ^Json_Log, f: ^os.File) {
	l.w = os.to_stream(f)
	l.buf = strings.builder_make()
	l.opts = JSON_OPTS
}

json_log_destroy :: proc(l: ^Json_Log) {
	strings.builder_destroy(&l.buf)
}

// write_json appends one record as a single line. Pass any struct whose fields
// describe the event; the shared fields live in Record_Header.
write_json :: proc(l: ^Json_Log, record: any) -> bool {
	strings.builder_reset(&l.buf)
	if err := json.marshal_to_builder(&l.buf, record, &l.opts); err != nil {
		log.errorf("json marshal failed: %v", err)
		return false
	}
	strings.write_byte(&l.buf, '\n')

	line := strings.to_string(l.buf)
	if n, err := io.write_string(l.w, line); err != io.Error.None || n != len(line) {
		log.errorf("json write failed: %v (%d/%d bytes)", err, n, len(line))
		return false
	}
	return true
}

// ---- records ----

Record_Run :: struct {
	event:          Event `json:"event"`,
	schema_version: int `json:"schema_version"`,
	timestamp:      i64 `json:"timestamp"`,
	asset_root:     string `json:"asset_root"`,
	force:          bool `json:"force"`,
	git_commit:     string `json:"git_commit"`,
	odin_version:   string `json:"odin_version"`,
	build_mode:     string `json:"build_mode"`,
	odin_debug:     bool `json:"odin_debug"`,
}

Record_Header :: struct {
	file:  string `json:"file"`,
	event: Event `json:"event"`,
}

Record_Found :: struct {
	using _: Record_Header,
	out:     string `json:"out"`,
}

Record_Loaded :: struct {
	using _: Record_Header,
	ok:      bool `json:"ok"`,
}

Record_Diagnose :: struct {
	using _:             Record_Header,
	vertex_count:        int `json:"vertices"`,
	triangle_count:      int `json:"triangles"`,
	edge_count:          int `json:"edges"`,
	component_count:     int `json:"components"`,
	boundary_loop_count: int `json:"boundary_loops"`,
	signature:           u64 `json:"signature"`,
	geometry_signature:  u64 `json:"geometry_signature"`,
	closed:              bool `json:"closed"`,
	manifold:            bool `json:"manifold"`,
	oriented:            bool `json:"oriented"`,
	border:              int `json:"border"`,
	non_finite:          int `json:"non_finite"`,
	degenerate:          int `json:"degenerate"`,
	duplicate:           int `json:"duplicate"`,
	same_dir:            int `json:"same_dir"`,
	nonmanifold_edges:   int `json:"nonmanifold_edges"`,
	nonmanifold_verts:   int `json:"nonmanifold_verts"`,
	unreferenced:        int `json:"unreferenced"`,
	obj_bytes:           i64 `json:"obj_bytes"`,
}

Record_Problem :: struct {
	using _: Record_Header,
	kind:    string `json:"kind"`,
	count:   int `json:"count"`,
	first:   int `json:"first"`,
}

Record_Compression :: struct {
	using _:     Record_Header,
	error:       ebk.Step_Error `json:"error"`,
	codec:       ebk.Vertex_Codec_Kind `json:"codec"`,
	nanoseconds: i64 `json:"ns"`,
	symbols:     int `json:"symbols"`,
	vertices:    int `json:"vertices"`,
	topology:    int `json:"topology"`,
	components:  int `json:"components"`,
}

Record_Save :: struct {
	using _:      Record_Header,
	codec:        ebk.Vertex_Codec_Kind `json:"codec"`,
	ok:           bool `json:"ok"`,
	bytes:        i64 `json:"bytes"`,
	source_bytes: i64 `json:"source_bytes"`,
}

Record_Decompression :: struct {
	using _:     Record_Header,
	error:       ebk.Step_Error `json:"error"`,
	codec:       ebk.Vertex_Codec_Kind `json:"codec"`,
	decoder:     ebk.Decoder_Kind `json:"decoder"`,
	nanoseconds: i64 `json:"ns"`,
}

Record_Equality :: struct {
	using _:    Record_Header,
	equal:      bool `json:"equal"`,
	difference: mesh_diag.Mesh_Difference `json:"difference"`,
	codec:      ebk.Vertex_Codec_Kind `json:"codec"`,
	decoder:    ebk.Decoder_Kind `json:"decoder"`,
}

Record_Worker_Exit :: struct {
	using _:   Record_Header,
	success:   bool `json:"success"`,
	exit_code: int `json:"exit_code"`,
	err:       string `json:"err"`,
	stderr:    string `json:"stderr"`,
}

Record_Done :: struct {
	using _:        Record_Header,
	compressions:   int `json:"compressions"`,
	decompressions: int `json:"decompressions"`,
	failures:       int `json:"failures"`,
	equalities:     int `json:"equalities"`,
	elapsed_ns:     i64 `json:"elapsed_ns"`,
}

Record_Draco_Compression :: struct {
	using _:      Record_Header,
	ok:           bool `json:"ok"`,
	exit_code:    int `json:"exit_code"`,
	nanoseconds:  i64 `json:"ns"`,
	bytes:        i64 `json:"bytes"`, // size of the .drc file
	source_bytes: i64 `json:"source_bytes"`,
}

Record_Draco_Decompression :: struct {
	using _:     Record_Header,
	ok:          bool `json:"ok"`,
	exit_code:   int `json:"exit_code"`,
	nanoseconds: i64 `json:"ns"`,
}

// External implementation of the same codec, benchmarked with the same
// process/file-I/O boundary as Draco so sizes and times are comparable.
Record_External_Compression :: struct {
	using _:      Record_Header,
	codec:        string `json:"codec"`,
	ok:           bool `json:"ok"`,
	exit_code:    int `json:"exit_code"`,
	nanoseconds:  i64 `json:"ns"`,
	bytes:        i64 `json:"bytes"`,
	source_bytes: i64 `json:"source_bytes"`,
	stderr:       string `json:"stderr"`,
}

Record_External_Decompression :: struct {
	using _:     Record_Header,
	codec:       string `json:"codec"`,
	decoder:     string `json:"decoder"`,
	ok:          bool `json:"ok"`,
	exit_code:   int `json:"exit_code"`,
	nanoseconds: i64 `json:"ns"`,
	stderr:      string `json:"stderr"`,
}
