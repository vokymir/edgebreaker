package main

import ebk ".."

import "core:encoding/json"
import "core:io"
import "core:log"
import "core:os"
import "core:strings"

Event :: enum u8 {
	FOUND,
	SKIP,
	OK,
	FAIL,
	LOADED,
	DIAGNOSE,
	COMPRESSION,
	SAVE_FILE,
	FILE_SIZE,
	DECOMPRESSION,
	EQUALITY,
	DONE,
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
	using _:            Record_Header,
	vertices:           int `json:"vertices"`,
	triangles:          int `json:"triangles"`,
	edges:              int `json:"edges"`,
	components:         int `json:"components"`,
	boundary_loops:     int `json:"boundary_loops"`,
	signature:          u64 `json:"signature"`,
	geometry_signature: u64 `json:"geometry_signature"`,
	closed:             bool `json:"closed"`,
	manifold:           bool `json:"manifold"`,
	oriented:           bool `json:"oriented"`,
	border:             int `json:"border"`,
	non_finite:         int `json:"non_finite"`,
	degenerate:         int `json:"degenerate"`,
	duplicate:          int `json:"duplicate"`,
	same_dir:           int `json:"same_dir"`,
	nonmanifold_edges:  int `json:"nonmanifold_edges"`,
	nonmanifold_verts:  int `json:"nonmanifold_verts"`,
	unreferenced:       int `json:"unreferenced"`,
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
	using _: Record_Header,
	ok:      bool `json:"ok"`,
}

Record_File_Size :: struct {
	using _: Record_Header,
	bytes:   i64 `json:"bytes"`,
}

Record_Decompression :: struct {
	using _:     Record_Header,
	error:       ebk.Step_Error `json:"error"`,
	codec:       ebk.Vertex_Codec_Kind `json:"codec"`,
	decoder:     ebk.Decoder_Kind `json:"decoder"`,
	nanoseconds: i64 `json:"ns"`,
}

Record_Equality :: struct {
	using _: Record_Header,
	equal:   bool `json:"equal"`,
}
