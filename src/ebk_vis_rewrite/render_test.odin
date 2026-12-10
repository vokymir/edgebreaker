package main

import ebk "../ebk"

import "core:testing"

/*
Face colors follow the replay traversal, not a fixed step order. Wrap & Zip and
compression apply symbols front to back, while Spirale Reversi walks each
component backwards, so a triangle is colored once its step has been read.
*/
@(test)
test_clers_face_colors_follow_spirale_reverse_order :: proc(t: ^testing.T) {
	events := [12]ebk.Trace_Event {
		0 = {kind = .DEF_TABLE, text = "VERTICES", a = 0},
		1 = {kind = .MODE, text = "DECOMPRESS"},
		2 = {kind = .DECODER, text = "SPIRALE_REVERSI"},
		3 = {kind = .PHASE, phase = .CONNECTIVITY, text = "CONNECTIVITY"},
		4 = {kind = .TRI, phase = .CONNECTIVITY, a = 2, b = 6},
		5 = {kind = .T, phase = .CONNECTIVITY, a = 2, symbol = 'S'},
		6 = {kind = .TRI, phase = .CONNECTIVITY, a = 1, b = 3},
		7 = {kind = .T, phase = .CONNECTIVITY, a = 1, symbol = 'C'},
		8 = {kind = .TRI, phase = .CONNECTIVITY, a = 0, b = 0},
		9 = {kind = .T, phase = .CONNECTIVITY, a = 0, symbol = 'E'},
		10 = {kind = .PHASE, phase = .GEOMETRY, text = "GEOMETRY"},
		11 = {kind = .DONE, phase = .GEOMETRY},
	}
	log := ebk.Trace_Log {
		events     = events[:],
		mode       = .DECOMPRESS,
		triangles  = 3,
		components = 1,
	}

	pb: Playback
	defer destroy_playback(&pb)
	reset_playback(&pb, log)

	app := App {
		show_clers_colors = true,
		hover_triangle    = -1,
		pinned_triangle   = -1,
	}

	// Nothing has been read yet, so no triangle is colored.
	testing.expect(t, !has_clers_color(&app, &pb, 2))

	// Spirale starts at the last step of the component.
	seek_playback(&pb, log, 5)
	testing.expect(t, has_clers_color(&app, &pb, 2))
	testing.expect(t, !has_clers_color(&app, &pb, 1))
	testing.expect(t, !has_clers_color(&app, &pb, 0))

	seek_playback(&pb, log, 7)
	testing.expect(t, has_clers_color(&app, &pb, 2))
	testing.expect(t, has_clers_color(&app, &pb, 1))
	testing.expect(t, !has_clers_color(&app, &pb, 0))

	// The current triangle keeps the plain face color; only the gate marker
	// highlights the replay position.
	app.show_clers_colors = false
	testing.expect_value(t, face_color(&app, &pb, 2), FACE_COLOR)
	app.show_clers_colors = true

	// Hovering overrides any symbol color with the hover face.
	app.hover_triangle = 2
	testing.expect_value(t, face_color(&app, &pb, 2), FACE_HOVER)
}

has_clers_color :: proc(app: ^App, pb: ^Playback, triangle: int) -> bool {
	_, ok := clers_face_color(app, pb, triangle)
	return ok
}
