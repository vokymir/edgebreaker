package ebk_vis

import ebk "../ebk"

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:testing"

@(test)
test_run_builds_replayable_results :: proc(t: ^testing.T) {
	tmp_root, tmp_err := os.temp_dir(context.allocator)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}
	defer delete(tmp_root)

	dir, dir_err := filepath.join({tmp_root, fmt.tprintf("ebk_vis_test_%d", os.get_pid())}, context.allocator)
	if dir_err != nil {
		testing.expectf(t, false, "cannot build temp dir: %v", dir_err)
		return
	}
	defer delete(dir)
	defer os.remove_all(dir)

	if err := os.make_directory_all(dir); err != nil && err != .Exist {
		testing.expectf(t, false, "cannot create temp dir: %v", err)
		return
	}

	source, err := filepath.join({dir, "mesh.obj"}, context.allocator)
	if err != nil {
		testing.expectf(t, false, "cannot build source path: %v", err)
		return
	}
	defer delete(source)

	obj := "v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\nf 1 2 3\nf 1 4 2\nf 1 3 4\nf 2 4 3\n"
	if err := os.write_entire_file(source, obj); err != nil {
		testing.expectf(t, false, "cannot write fixture: %v", err)
		return
	}

	results := run(source, dir)
	defer destroy_results(&results)

	if !ebk.TRACE {
		testing.expectf(t, results.error_message != "", "disabled tracing should report why visualization cannot run")
		return
	}
	testing.expectf(t, len(results.results) == 3, "expected compression plus two decoders, got %d", len(results.results))
	if len(results.results) != 3 {
		return
	}

	for result in results.results {
		testing.expectf(t, result.ok, "%s failed: %s", result.label, result.error_message)
		testing.expectf(t, len(result.log.events) > 0, "%s produced no trace events", result.label)
		testing.expectf(t, len(result.log.issues) == 0, "%s produced %d trace issues", result.label, len(result.log.issues))
	}
	testing.expectf(t, results.results[0].log.mode == .COMPRESS, "compression trace has wrong mode")
	testing.expectf(t, results.results[1].log.decoder == "WRAP_AND_ZIP", "wrap-and-zip trace has wrong decoder")
	testing.expectf(t, results.results[2].log.decoder == "SPIRALE_REVERSI", "spirale-reversi trace has wrong decoder")
	testing.expectf(t, default_result_index(results) == 1, "default result should be a decoder")

	// Switching results must not let one trace leak into another, at reset,
	// mid-seek, or after playback reaches the end.
	pb: Playback
	defer destroy_playback(&pb)
	for result in results.results {
		reset_playback(&pb, result.log)
		testing.expectf(t, pb.mode == result.log.mode, "%s reset lost its mode", result.label)
		testing.expectf(t, len(pb.tables) > 0, "%s reset produced no algorithm tables", result.label)
		seek_playback(&pb, result.log, len(result.log.events) / 2)
		testing.expectf(t, pb.mode == result.log.mode, "%s seek lost its mode", result.label)
		seek_playback(&pb, result.log, len(result.log.events) - 1)
		testing.expectf(t, pb.mode == result.log.mode, "%s end lost its mode", result.label)
	}
}

@(test)
test_phase_segments_group_contiguous_events :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, phase = .NONE},
		{kind = .PHASE, phase = .NONE},
		{kind = .T, phase = .CONNECTIVITY},
		{kind = .T, phase = .CONNECTIVITY},
		{kind = .V, phase = .GEOMETRY},
		{kind = .V, phase = .GEOMETRY},
		{kind = .V, phase = .GEOMETRY},
	}
	log := ebk.Trace_Log{events = events[:], mode = .COMPRESS, triangles = 1}

	pb: Playback
	reset_playback(&pb, log)
	defer destroy_playback(&pb)

	testing.expect_value(t, len(pb.phase_segments), 3)
	if len(pb.phase_segments) != 3 {
		return
	}
	testing.expect_value(t, pb.phase_segments[0].phase, ebk.Trace_Phase.NONE)
	testing.expect_value(t, pb.phase_segments[0].count, 2)
	testing.expect_value(t, pb.phase_segments[1].phase, ebk.Trace_Phase.CONNECTIVITY)
	testing.expect_value(t, pb.phase_segments[1].count, 2)
	testing.expect_value(t, pb.phase_segments[2].phase, ebk.Trace_Phase.GEOMETRY)
	testing.expect_value(t, pb.phase_segments[2].count, 3)
}

@(test)
test_symbol_history_grows_past_display_buffers :: proc(t: ^testing.T) {
	// The history used to live in a fixed 256-byte buffer, so large meshes
	// silently stopped adding symbols. It must now follow every T event.
	events: [320]ebk.Trace_Event
	for &event, i in events {
		event = {kind = .T, a = i, symbol = 'C'}
	}
	log := ebk.Trace_Log{events = events[:], mode = .COMPRESS, triangles = len(events)}

	pb: Playback
	seek_playback(&pb, log, len(events) - 1)
	defer destroy_playback(&pb)

	testing.expect_value(t, len(pb.symbol_text), len(events))
	if len(pb.symbol_text) != len(events) {
		return
	}
	testing.expect_value(t, pb.symbol_text[0], 'C')
	testing.expect_value(t, pb.symbol_text[len(events) - 1], 'C')
}

@(test)
test_default_result_falls_back_to_compression :: proc(t: ^testing.T) {
	results: Results
	results.results = make([dynamic]Result, 3)
	defer delete(results.results)

	results.results[0] = {kind = .COMPRESS, ok = true}
	results.results[1] = {kind = .WRAP_AND_ZIP, ok = false}
	results.results[2] = {kind = .SPIRALE_REVERSI, ok = true}

	testing.expect_value(t, default_result_index(results), 2)
	results.results[1].ok = true
	testing.expect_value(t, default_result_index(results), 1)
	results.results[1].ok = false
	results.results[2].ok = false
	testing.expect_value(t, default_result_index(results), 0)
}

@(test)
test_curated_tables_match_replay_mode :: proc(t: ^testing.T) {
	for decoder in ([?]ebk.Decoder_Kind{.WRAP_AND_ZIP, .SPIRALE_REVERSI}) {
		for name in ([?]string{ebk.TABLE_SYMBOLS, ebk.TABLE_STACK}) {
			testing.expectf(t, visible_table_name(.COMPRESS, decoder, name), "%s should be visible while compressing", name)
			testing.expectf(t, visible_table_name(.DECOMPRESS, decoder, name), "%s should be visible while decompressing", name)
		}

		// Received tables shared by compression and every decompressor.
		for name in ([?]string{ebk.TABLE_VERTICES, ebk.TABLE_COMPONENTS}) {
			testing.expectf(t, visible_table_name(.COMPRESS, decoder, name), "%s should be visible while compressing", name)
			testing.expectf(
				t,
				visible_table_name(.DECOMPRESS, decoder, name),
				"%s should be visible in %v decompression",
				name,
				decoder,
			)
		}
		// Topology is only declared by compression traces and by Wrap & Zip
		// decompression; Spirale Reversi does not emit it.
		testing.expectf(t, visible_table_name(.COMPRESS, decoder, ebk.TABLE_TOPOLOGY), "TOPOLOGY should be visible while compressing")
		testing.expectf(
			t,
			visible_table_name(.DECOMPRESS, decoder, ebk.TABLE_TOPOLOGY) == (decoder == .WRAP_AND_ZIP),
			"TOPOLOGY visibility in %v decompression is wrong",
			decoder,
		)

		// Glues are temporary for both decompressors; holes/pending holes are
		// wrap & zip only, while Spirale Reversi uses its HANDLE_S table.
		testing.expectf(
			t,
			visible_table_name(.DECOMPRESS, decoder, ebk.TABLE_GLUES),
			"GLUES should be visible in %v decompression",
			decoder,
		)
		testing.expectf(t, !visible_table_name(.COMPRESS, decoder, ebk.TABLE_GLUES), "GLUES is decompression-only")
		for name in ([?]string{ebk.TABLE_HOLES, ebk.TABLE_PENDING_HOLES}) {
			want := decoder == .WRAP_AND_ZIP
			testing.expectf(
				t,
				visible_table_name(.DECOMPRESS, decoder, name) == want,
				"%s visibility in %v decompression is wrong",
				name,
				decoder,
			)
			testing.expectf(t, !visible_table_name(.COMPRESS, decoder, name), "%s is decompression-only", name)
		}
		testing.expectf(
			t,
			visible_table_name(.DECOMPRESS, decoder, ebk.TABLE_HANDLE_S) == (decoder == .SPIRALE_REVERSI),
			"HANDLE_S should be Spirale Reversi decompression-only",
		)
		testing.expectf(t, !visible_table_name(.COMPRESS, decoder, ebk.TABLE_HANDLE_S), "HANDLE_S is decompression-only")
	}

	testing.expectf(t, !visible_table_name(.COMPRESS, .WRAP_AND_ZIP, ebk.TABLE_VERTEX_MARKS), "the curated set must not open every trace table")
}

@(test)
test_geometry_pass_fixes_at_most_one_vertex_per_step :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DEF_TABLE, text = "VERTICES", extra = "N", a = 6},
		{kind = .PHASE, text = "GEOMETRY"},
		{kind = .T, phase = .GEOMETRY, a = 0, symbol = 'C'},
		{kind = .V, phase = .GEOMETRY, a = 4},
		{kind = .T, phase = .GEOMETRY, a = 1, symbol = 'L'},
		{kind = .V, phase = .GEOMETRY, a = 5},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 2}

	pb: Playback
	defer destroy_playback(&pb)

	seek_playback(&pb, log, 2)
	testing.expect_value(t, pb.geometry_fixed_vertex, -1)
	testing.expect_value(t, pb.geometry_vertices_done, 0)

	// A geometry T event marks a triangle and fixes no vertex.
	seek_playback(&pb, log, 3)
	testing.expect_value(t, pb.geometry_fixed_vertex, -1)
	testing.expect_value(t, pb.geometry_vertices_done, 0)

	// A V event fixes exactly one vertex.
	seek_playback(&pb, log, 4)
	testing.expect_value(t, pb.geometry_fixed_vertex, 4)
	testing.expect_value(t, pb.geometry_vertices_done, 1)

	seek_playback(&pb, log, 6)
	testing.expect_value(t, pb.geometry_fixed_vertex, 5)
	testing.expect_value(t, pb.geometry_vertices_done, 2)
}

@(test)
test_generic_tables_follow_trace_events :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .DEF_TABLE, text = "STACK", extra = "DYN"},
		{kind = .DEF_TABLE, text = "TRI_STEP", extra = "N", a = 2},
		{kind = .PUSH, text = "STACK", a = 7},
		{kind = .SET_TABLE, text = "TRI_STEP", a = 1, b = 4},
		{kind = .POP, text = "STACK", a = 7},
	}
	log := ebk.Trace_Log{events = events[:]}

	pb: Playback
	reset_playback(&pb, log)
	defer destroy_playback(&pb)

	testing.expect_value(t, len(pb.tables), 2)
	stack := find_table(&pb, "STACK")
	testing.expectf(t, stack != nil && stack.is_dynamic, "PUSH did not create a dynamic STACK table")
	testing.expectf(t, stack != nil && len(stack.values) == 0, "POP did not remove the stack entry")

	steps := find_table(&pb, "TRI_STEP")
	testing.expectf(t, steps != nil && !steps.is_dynamic, "fixed TRI_STEP table is missing")
	testing.expectf(t, steps != nil && len(steps.values) == 2, "fixed table length was not reserved")
	testing.expectf(t, steps != nil && steps.values[1] == 4, "SET TABLE did not update TRI_STEP")
	testing.expectf(t, steps != nil && steps.last_index == 1, "last changed table cell was not recorded")
}

@(test)
test_semantic_events_update_declared_tables :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .DEF_TABLE, text = "SYMBOLS", extra = "N", a = 1},
		{kind = .DEF_TABLE, text = "TRI_STEP", extra = "N", a = 1},
		{kind = .DEF_TABLE, text = "TRI_DONE", extra = "N", a = 1},
		{kind = .DEF_TABLE, text = "VERTEX_DONE", extra = "N", a = 3},
		{kind = .DEF_TABLE, text = "VERTEX_MARKS", extra = "N", a = 3},
		{kind = .DEF_TABLE, text = "COMPONENTS", extra = "DYN"},
		{kind = .DEF_TABLE, text = "TOPOLOGY", extra = "DYN"},
		{kind = .TRI, a = 0, b = 0},
		{kind = .T, a = 0, symbol = 'C'},
		{kind = .V, a = 2},
		{kind = .MARK, a = 1, text = "HOLE"},
		{kind = .COMPONENT, a = 0, b = 2},
		{kind = .TOPOLOGY, a = 0, b = 1},
		{kind = .VID, a = 0, b = 5},
		{kind = .ZIP, a = 0, b = 1, c = 2},
	}
	log := ebk.Trace_Log{events = events[:], triangles = 1}

	pb: Playback
	seek_playback(&pb, log, len(events) - 1)
	defer destroy_playback(&pb)

	testing.expect_value(t, len(pb.tables), 7)
	if symbols := find_table(&pb, "SYMBOLS"); testing.expectf(t, symbols != nil, "SYMBOLS table is missing") {
		testing.expect_value(t, symbols.values[0], int('C'))
	}
	if steps := find_table(&pb, "TRI_STEP"); testing.expectf(t, steps != nil, "TRI_STEP table is missing") {
		testing.expect_value(t, steps.values[0], 1)
	}
	if done := find_table(&pb, "TRI_DONE"); testing.expectf(t, done != nil, "TRI_DONE table is missing") {
		testing.expect_value(t, done.values[0], 1)
	}
	if done := find_table(&pb, "VERTEX_DONE"); testing.expectf(t, done != nil, "VERTEX_DONE table is missing") {
		testing.expect_value(t, done.values[2], 1)
	}
	if marks := find_table(&pb, "VERTEX_MARKS"); testing.expectf(t, marks != nil, "VERTEX_MARKS table is missing") {
		testing.expect_value(t, marks.values[1], 2)
	}
	if comps := find_table(&pb, "COMPONENTS"); testing.expectf(t, comps != nil, "COMPONENTS table is missing") {
		testing.expect_value(t, comps.values[0], 2)
	}
	if topology := find_table(&pb, "TOPOLOGY"); testing.expectf(t, topology != nil, "TOPOLOGY table is missing") {
		testing.expectf(t, len(topology.values) == 1, "TOPOLOGY should have one entry")
	}
	testing.expectf(t, len(pb.topology_rows) == 1, "topology_rows should have one entry")
	if len(pb.topology_rows) == 1 {
		testing.expect_value(t, pb.topology_rows[0][0], 0)
		testing.expect_value(t, pb.topology_rows[0][1], 1)
	}
	testing.expectf(t, find_table(&pb, "VID") == nil, "VID semantic event created an undeclared table")
	testing.expectf(t, find_table(&pb, "ZIPS") == nil, "ZIP semantic event created an undeclared table")
}

@(private)
count_non_negative :: proc(values: []int) -> int {
	count := 0
	for value in values {
		if value >= 0 {
			count += 1
		}
	}
	return count
}

@(test)
test_spirale_reversi_preloads_glues_and_handle_s :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "SPIRALE_REVERSI"},
		{kind = .DEF_TABLE, text = "VERTICES", extra = "N", a = 6},
		{kind = .DEF_TABLE, text = "HANDLE_S", extra = "DYN"},
		{kind = .GLUE, a = 2, b = 4},
		{kind = .SET_TABLE, text = "HANDLE_S", a = 1, b = 2},
		{kind = .PHASE, text = "CONNECTIVITY"},
		{kind = .COMPONENT, a = 0, b = 0},
		{kind = .TRI, a = 1, b = 3},
		{kind = .T, a = 1, symbol = 'S'},
		{kind = .HOLE, a = 0, b = 3},
		{kind = .VID, a = 0, b = 5},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 2}

	pb: Playback
	defer destroy_playback(&pb)

	// Before connectivity: glues are preloaded from topology.
	seek_playback(&pb, log, 5)
	glues := find_table(&pb, ebk.TABLE_GLUES)
	testing.expectf(t, glues != nil, "GLUES table should be created for Spirale Reversi")
	if glues != nil {
		testing.expect_value(t, count_non_negative(glues.values[:]), 1)
		testing.expect_value(t, glues.values[2], 4)
	}
	handle := find_table(&pb, ebk.TABLE_HANDLE_S)
	testing.expectf(t, handle != nil, "HANDLE_S table should exist")
	if handle != nil {
		testing.expect_value(t, handle.values[1], 2)
	}

	// The matching S step consumes the pre-applied glue.
	seek_playback(&pb, log, 9)
	if glues != nil {
		testing.expect_value(t, count_non_negative(glues.values[:]), 0)
	}

	// Spirale Reversi has no STATE events; border runs and VID events advance the
	// visible last vertex.
	seek_playback(&pb, log, 10)
	testing.expect_value(t, pb.last_vertex, 2)
	seek_playback(&pb, log, 11)
	testing.expect_value(t, pb.last_vertex, 5)
}

@(test)
test_spirale_reversi_always_creates_glues_table :: proc(t: ^testing.T) {
	// Genus-0 meshes have no topology glues. The temporary GLUES panel must
	// still appear, so the table is created even when it stays empty.
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "SPIRALE_REVERSI"},
		{kind = .DEF_TABLE, text = "HANDLE_S", extra = "DYN"},
		{kind = .PHASE, text = "CONNECTIVITY"},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 1}

	pb: Playback
	defer destroy_playback(&pb)
	reset_playback(&pb, log)

	glues := find_table(&pb, ebk.TABLE_GLUES)
	testing.expectf(t, glues != nil, "GLUES table should exist without topology glues")
	if glues != nil {
		testing.expect_value(t, len(glues.values), 0)
		testing.expect_value(t, count_non_negative(glues.values[:]), 0)
	}
}

@(test)
test_operation_color_waits_for_event :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "COMPRESS"},
		{kind = .TRIANGLES, a = 1},
		{kind = .TRI, a = 0, b = 0},
		{kind = .T, a = 0, symbol = 'C'},
		{kind = .DONE},
	}
	log := ebk.Trace_Log{events = events[:], triangles = 1}

	pb: Playback
	reset_playback(&pb, log)
	defer destroy_playback(&pb)

	testing.expectf(t, operation_symbol(&pb, 0) == 0, "triangle was colored before its operation ran")
	advance_playback(&pb, log)
	testing.expectf(t, operation_symbol(&pb, 0) == 'C', "triangle was not colored after its operation ran")
}

@(test)
test_marking_phase_roundtrips :: proc(t: ^testing.T) {
	testing.expect_value(t, ebk.trace_phase_from_string("MARKING"), ebk.Trace_Phase.MARKING)
	testing.expect_value(t, ebk.trace_phase_name(.MARKING), "MARKING")
}

@(test)
test_decompress_consumes_clers_string :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "WRAP_AND_ZIP"},
		{kind = .COMPONENT, a = 0},
		{kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'C'},
		{kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'R'},
		{kind = .T, phase = .CONNECTIVITY, a = 2, symbol = 'E'},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 3, components = 1}

	pb: Playback
	defer destroy_playback(&pb)

	seek_playback(&pb, log, 2)
	testing.expect_value(t, string(remaining_symbols(&pb)), "CRE")

	// Wrap&Zip reads the string from the front.
	seek_playback(&pb, log, 3)
	testing.expect_value(t, string(remaining_symbols(&pb)), "RE")

	seek_playback(&pb, log, 5)
	testing.expect_value(t, string(remaining_symbols(&pb)), "")
}

@(test)
test_spirale_reversi_consumes_each_component_from_the_back :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "SPIRALE_REVERSI"},
		{kind = .COMPONENT, a = 0},
		{kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'E'},
		{kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'L'},
		{kind = .COMPONENT, a = 1},
		{kind = .T, phase = .CONNECTIVITY, a = 5, symbol = 'E'},
		{kind = .T, phase = .CONNECTIVITY, a = 4, symbol = 'R'},
		{kind = .T, phase = .CONNECTIVITY, a = 3, symbol = 'C'},
		{kind = .T, phase = .CONNECTIVITY, a = 2, symbol = 'C'},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 6, components = 2}

	pb: Playback
	defer destroy_playback(&pb)

	// Only step 1 has been read, so step 5 of the second component must stay.
	seek_playback(&pb, log, 3)
	testing.expect_value(t, string(remaining_symbols(&pb)), "LCCRE")

	seek_playback(&pb, log, 4)
	testing.expect_value(t, string(remaining_symbols(&pb)), "CCRE")

	seek_playback(&pb, log, 6)
	testing.expect_value(t, string(remaining_symbols(&pb)), "CCR")
}

@(test)
test_traversal_direction_follows_decoder :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "WRAP_AND_ZIP"},
		{kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'C'},
		{kind = .DECODER, text = "SPIRALE_REVERSI"},
		{kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'R'},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 2}

	pb: Playback
	defer destroy_playback(&pb)

	seek_playback(&pb, log, 2)
	testing.expect_value(t, pb.decoder, ebk.Decoder_Kind.WRAP_AND_ZIP)
	testing.expect_value(t, traversal_direction(&pb), Traversal_Direction.LEFT_TO_RIGHT)

	seek_playback(&pb, log, 4)
	testing.expect_value(t, pb.decoder, ebk.Decoder_Kind.SPIRALE_REVERSI)
	testing.expect_value(t, traversal_direction(&pb), Traversal_Direction.RIGHT_TO_LEFT)

	pb.mode = .COMPRESS
	testing.expect_value(t, traversal_direction(&pb), Traversal_Direction.NONE)
}

@(test)
test_decompress_assigns_all_components_and_fades_context :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .COMPONENT, a = 0},
		{kind = .TRI, a = 0, b = 0},
		{kind = .TRI, a = 1, b = 3},
		{kind = .COMPONENT, a = 1},
		{kind = .TRI, a = 2, b = 6},
		{kind = .TRI, a = 3, b = 9},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 4, components = 2}

	pb: Playback
	defer destroy_playback(&pb)

	// Before component 1 starts, all its triangles are already known so the
	// viewport can keep them on screen and faded.
	seek_playback(&pb, log, 2)
	testing.expect_value(t, triangle_component(&pb, 0), 0)
	testing.expect_value(t, triangle_component(&pb, 2), 1)
	testing.expectf(t, !triangle_is_context(&pb, 0), "active component was faded")
	testing.expectf(t, triangle_is_context(&pb, 2), "pending component was not faded")
}

@(test)
test_wrap_zip_free_markers_and_attachment :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event{
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "WRAP_AND_ZIP"},
		{kind = .TRI, a = 0, b = 0},
		{kind = .FREE, a = 3, text = "LEFT"},
		{kind = .FREE, a = 4, text = "RIGHT"},
		{kind = .STATE, a = 0, b = 0},
		{kind = .GLUE, a = 3, b = 4},
		{kind = .ZIP, a = 3, b = 0, c = 4},
		{kind = .FREE, a = 5, text = "LEFT"},
		{kind = .PHASE, text = "GEOMETRY"},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 2}

	pb: Playback
	defer destroy_playback(&pb)

	seek_playback(&pb, log, 5)
	testing.expect_value(t, corner_free_marker(&pb, 3), u8(1))
	testing.expect_value(t, corner_free_marker(&pb, 4), u8(2))
	testing.expect_value(t, pb.last_tri, 0)
	testing.expect_value(t, pb.last_vertex, 0)
	testing.expectf(t, !triangle_attached(&pb, 0), "a new TRI must start detached")

	// A glue consumes both markers but does not attach the triangle.
	seek_playback(&pb, log, 6)
	testing.expect_value(t, corner_free_marker(&pb, 3), u8(0))
	testing.expect_value(t, corner_free_marker(&pb, 4), u8(0))
	testing.expectf(t, !triangle_attached(&pb, 0), "GLUE must not attach the triangle")

	// ZIP attaches both touched triangles.
	seek_playback(&pb, log, 7)
	testing.expectf(t, triangle_attached(&pb, 0), "ZIP did not attach its first triangle")
	testing.expectf(t, triangle_attached(&pb, 1), "ZIP did not attach its second triangle")

	// Geometry resolves every remaining marker and settles the component.
	seek_playback(&pb, log, 8)
	testing.expect_value(t, corner_free_marker(&pb, 5), u8(1))
	seek_playback(&pb, log, 9)
	testing.expect_value(t, corner_free_marker(&pb, 5), u8(0))
	testing.expectf(t, triangle_attached(&pb, 1), "geometry pass did not attach all triangles")
}

@(test)
test_wrap_zip_corrections_are_replayed :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event{
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "WRAP_AND_ZIP"},
		{kind = .DEF_TABLE, text = "VERTICES", extra = "N", a = 3},
		{kind = .CORRECTION, a = 4, pos = {1.5, -2, 3}},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS}

	pb: Playback
	defer destroy_playback(&pb)

	seek_playback(&pb, log, len(events) - 1)
	correction, ok := vertex_correction(&pb, 4)
	testing.expectf(t, ok, "CORRECTION was not stored")
	testing.expect_value(t, correction, [3]f32{1.5, -2, 3})
	_, missing := vertex_correction(&pb, 2)
	testing.expectf(t, !missing, "an unset vertex reported a correction")
}

@(test)
test_decoder_vertices_are_declared_from_the_start :: proc(t: ^testing.T) {
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "SPIRALE_REVERSI"},
		{kind = .TRIANGLES, a = 1},
		{kind = .DEF_TABLE, text = "VERTICES", extra = "N", a = 5},
	}
	log := ebk.Trace_Log{events = events[:], mode = .DECOMPRESS, triangles = 1}

	pb: Playback
	defer destroy_playback(&pb)

	reset_playback(&pb, log)
	testing.expect_value(t, pb.vertex_count, 5)
	for vertex in 0 ..< pb.vertex_count {
		_, decoded := vertex_correction(&pb, vertex)
		testing.expectf(t, !decoded, "vertex %d should not have a correction before geometry", vertex)
	}
}

@(test)
test_spirale_reversi_reveals_only_decoded_components :: proc(t: ^testing.T) {
	// Two components. Spirale Reversi decodes component 0 first, then component
	// 1, and walks each component's steps from high to low. The viewport must
	// start empty and reveal triangles only once their step has been read.
	events := [?]ebk.Trace_Event {
		{kind = .MODE, text = "DECOMPRESS"},
		{kind = .DECODER, text = "SPIRALE_REVERSI"},
		{kind = .TRIANGLES, a = 4},
		{kind = .DEF_TABLE, text = "VERTICES", extra = "N", a = 4},
		{kind = .PHASE, phase = .NONE, text = "CONNECTIVITY"},
		{kind = .COMPONENT, phase = .CONNECTIVITY, a = 0, b = 0},
		{kind = .TRI, phase = .CONNECTIVITY, a = 3, b = 9},
		{kind = .T, phase = .CONNECTIVITY, a = 3, symbol = 'E'},
		{kind = .TRI, phase = .CONNECTIVITY, a = 2, b = 6},
		{kind = .T, phase = .CONNECTIVITY, a = 2, symbol = 'E'},
		{kind = .COMPONENT, phase = .CONNECTIVITY, a = 1, b = 0},
		{kind = .TRI, phase = .CONNECTIVITY, a = 1, b = 3},
		{kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'E'},
		{kind = .TRI, phase = .CONNECTIVITY, a = 0, b = 0},
		{kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'E'},
		{kind = .PHASE, phase = .CONNECTIVITY, text = "GEOMETRY"},
	}
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .DECOMPRESS,
		triangles  = 4,
		components = 2,
	}

	pb: Playback
	defer destroy_playback(&pb)

	// First frame: no triangle has been created yet.
	seek_playback(&pb, log, 4)
	for triangle in 0 ..< 4 {
		testing.expectf(t, !visible_triangle(&pb, triangle), "first frame showed triangle %d", triangle)
	}

	// Component 0 creates triangle 3 (step 3); the other component stays hidden.
	seek_playback(&pb, log, 6)
	testing.expectf(t, visible_triangle(&pb, 3), "step 3 triangle was not revealed")
	testing.expectf(t, !visible_triangle(&pb, 2), "step 2 triangle appeared too early")
	testing.expectf(t, !visible_triangle(&pb, 1), "component 1 appeared during component 0")
	testing.expectf(t, !visible_triangle(&pb, 0), "component 1 appeared during component 0")

	// Reading step 2 reveals its triangle while component 1 is still hidden.
	seek_playback(&pb, log, 9)
	testing.expectf(t, visible_triangle(&pb, 3), "decoded triangle 3 disappeared")
	testing.expectf(t, visible_triangle(&pb, 2), "step 2 triangle was not revealed")
	testing.expectf(t, !visible_triangle(&pb, 1), "component 1 appeared early")

	// Component 1 starts: component 0 remains decoded, its first step shows.
	seek_playback(&pb, log, 12)
	testing.expectf(t, visible_triangle(&pb, 3), "decoded component 0 triangle 3 disappeared")
	testing.expectf(t, visible_triangle(&pb, 2), "decoded component 0 triangle 2 disappeared")
	testing.expectf(t, visible_triangle(&pb, 1), "component 1 step 1 triangle was not revealed")
	testing.expectf(t, !visible_triangle(&pb, 0), "component 1 step 0 triangle appeared early")

	// Last step (and geometry) shows everything.
	seek_playback(&pb, log, 15)
	for triangle in 0 ..< 4 {
		testing.expectf(t, visible_triangle(&pb, triangle), "triangle %d missing at the end", triangle)
	}
}
