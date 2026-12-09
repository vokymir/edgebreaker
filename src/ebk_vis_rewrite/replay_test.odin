package main

import ebk "../ebk"

import "core:testing"

/*
Trace replay must be deterministic: reset applies setup only, seeking forward
reuses the current state, and seeking backward rebuilds exactly the same state.
*/

compression_events :: proc() -> [14]ebk.Trace_Event {
	return {
		0 = {kind = .DEF_TABLE, text = "VERTICES", a = 3},
		1 = {kind = .MODE, text = "COMPRESS"},
		2 = {kind = .DEF_TABLE, text = "SYMBOLS", extra = "DYN"},
		3 = {kind = .PHASE, phase = .MARKING, text = "MARKING"},
		4 = {kind = .MARK, phase = .MARKING, a = 0, text = "VISITED"},
		5 = {kind = .PHASE, phase = .CONNECTIVITY, text = "CONNECTIVITY"},
		6 = {kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'C'},
		7 = {kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'R'},
		8 = {kind = .PUSH, phase = .CONNECTIVITY, text = "STACK", a = 5},
		9 = {kind = .T, phase = .CONNECTIVITY, a = 2, symbol = 'L'},
		10 = {kind = .POP, phase = .CONNECTIVITY, text = "STACK"},
		11 = {kind = .PHASE, phase = .GEOMETRY, text = "GEOMETRY"},
		12 = {kind = .V, phase = .GEOMETRY, a = 0, b = 0, pos = {1, 2, 3}},
		13 = {kind = .DONE, phase = .GEOMETRY},
	}
}

decompression_events :: proc() -> [9]ebk.Trace_Event {
	return {
		0 = {kind = .DEF_TABLE, text = "VERTICES", a = 3},
		1 = {kind = .MODE, text = "DECOMPRESS"},
		2 = {kind = .DECODER, text = "WRAP_AND_ZIP"},
		3 = {kind = .PHASE, phase = .CONNECTIVITY, text = "CONNECTIVITY"},
		4 = {kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'C'},
		5 = {kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'R'},
		6 = {kind = .T, phase = .CONNECTIVITY, a = 2, symbol = 'L'},
		7 = {kind = .PHASE, phase = .GEOMETRY, text = "GEOMETRY"},
		8 = {kind = .DONE, phase = .GEOMETRY},
	}
}

@(test)
test_reset_applies_setup_only :: proc(t: ^testing.T) {
	events := compression_events()
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .COMPRESS,
		triangles  = 3,
		components = 1,
	}

	pb: Playback
	defer destroy_playback(&pb)

	reset_playback(&pb, log)
	testing.expect_value(t, pb.cursor, 2)
	testing.expect_value(t, pb.current_step, -1)
	testing.expect_value(t, len(pb.marks), 3)
	for mark in pb.marks {
		testing.expect_value(t, mark, 0)
	}
}

@(test)
test_seek_forward_and_backward_match :: proc(t: ^testing.T) {
	events := compression_events()
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .COMPRESS,
		triangles  = 3,
		components = 1,
	}

	pb: Playback
	defer destroy_playback(&pb)
	reset_playback(&pb, log)

	seek_playback(&pb, log, 9)
	testing.expect_value(t, pb.cursor, 9)
	testing.expect_value(t, pb.current_step, 2)
	testing.expect_value(t, string(pb.symbol_text[:]), "CRL")
	testing.expect_value(t, pb.marks[0], 1)

	// Backward seek rebuilds from the start and must drop later state.
	seek_playback(&pb, log, 6)
	testing.expect_value(t, pb.cursor, 6)
	testing.expect_value(t, pb.current_step, 0)
	testing.expect_value(t, string(pb.symbol_text[:]), "C")
	testing.expect_value(t, pb.marks[0], 1)

	seek_playback(&pb, log, 2)
	testing.expect_value(t, pb.cursor, 2)
	testing.expect_value(t, string(pb.symbol_text[:]), "")
	testing.expect_value(t, pb.marks[0], 0)

	// Forward seek again reuses the rebuilt state.
	seek_playback(&pb, log, 10)
	testing.expect_value(t, pb.cursor, 10)
	testing.expect_value(t, string(pb.symbol_text[:]), "CRL")
	testing.expect_value(t, len(pb.stack), 0)
}

@(test)
test_advance_reaches_done :: proc(t: ^testing.T) {
	events := compression_events()
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .COMPRESS,
		triangles  = 3,
		components = 1,
	}

	pb: Playback
	defer destroy_playback(&pb)
	reset_playback(&pb, log)
	pb.playing = true

	for pb.cursor < len(log.events) - 1 {
		advance_playback(&pb, log)
	}

	testing.expect_value(t, pb.cursor, len(log.events) - 1)
	testing.expect(t, pb.finished)
	testing.expect(t, !pb.playing)
}

@(test)
test_decompression_consumes_symbols :: proc(t: ^testing.T) {
	events := decompression_events()
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .DECOMPRESS,
		triangles  = 3,
		components = 1,
	}

	pb: Playback
	defer destroy_playback(&pb)
	reset_playback(&pb, log)

	testing.expect_value(t, string(remaining_symbols(&pb)), "CRL")

	seek_playback(&pb, log, 4)
	testing.expect_value(t, string(remaining_symbols(&pb)), "RL")

	seek_playback(&pb, log, 6)
	testing.expect_value(t, string(remaining_symbols(&pb)), "")
}

@(test)
test_spirale_glues_release_on_s_step :: proc(t: ^testing.T) {
	// Spirale Reversi receives topology glues before connectivity. Each pair is
	// visible from the start and disappears when its S step is replayed.
	events := [8]ebk.Trace_Event {
		0 = {kind = .DEF_TABLE, text = "VERTICES", a = 6},
		1 = {kind = .MODE, text = "DECOMPRESS"},
		2 = {kind = .DECODER, text = "SPIRALE_REVERSI"},
		3 = {kind = .GLUE, a = 2, b = 5},
		4 = {kind = .SET_TABLE, text = ebk.TABLE_HANDLE_S, a = 0, b = 3},
		5 = {kind = .PHASE, phase = .CONNECTIVITY, text = "CONNECTIVITY"},
		6 = {kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'S'},
		7 = {kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'C'},
	}
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .DECOMPRESS,
		triangles  = 2,
		components = 1,
	}

	pb: Playback
	defer destroy_playback(&pb)
	reset_playback(&pb, log)

	table := find_table(&pb, ebk.TABLE_GLUES)
	testing.expect(t, table != nil)
	testing.expect_value(t, pb.glues[2], 5)
	testing.expect_value(t, table.values[2], 5)

	// The S step consumes the preloaded pair.
	seek_playback(&pb, log, 6)
	testing.expect_value(t, pb.glues[2], -1)
	testing.expect_value(t, find_table(&pb, ebk.TABLE_GLUES).values[2], -1)

	// Rewinding replays the preload, so the pair is available again.
	seek_playback(&pb, log, 5)
	testing.expect_value(t, pb.glues[2], 5)
}
