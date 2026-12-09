package main

import ct "../corner_table"

import "core:math/linalg"
import "core:testing"

/*
Display positions are deterministic: the same playback state and mesh must draw
the same vertex offset. Distortion off always returns the true decoded position.
*/

@(test)
test_display_position_is_deterministic :: proc(t: ^testing.T) {
	mesh: ct.Corner_Table
	ct.init(&mesh)
	defer ct.destroy(&mesh)
	append(&mesh.pos, ct.Vec3{1, 2, 3})

	pb := Playback {
		mode             = .DECOMPRESS,
		decoder          = .SPIRALE_REVERSI,
		distort_geometry = true,
	}

	first := display_position(&pb, &mesh, 0, 0.1)
	second := display_position(&pb, &mesh, 0, 0.1)
	testing.expect(t, linalg.length(first - second) == 0)
	testing.expect(t, linalg.length(first - mesh.pos[0]) > 0)
}

@(test)
test_display_position_respects_distort_and_snap :: proc(t: ^testing.T) {
	mesh: ct.Corner_Table
	ct.init(&mesh)
	defer ct.destroy(&mesh)
	append(&mesh.pos, ct.Vec3{1, 2, 3})

	pb := Playback {
		mode             = .DECOMPRESS,
		decoder          = .WRAP_AND_ZIP,
		distort_geometry = true,
	}
	defer destroy_playback(&pb)

	// Wrap & Zip never jitters an undecoded vertex; it uses replay groups.
	testing.expect_value(t, display_position(&pb, &mesh, 0, 0.1), mesh.pos[0])

	pb.distort_geometry = false
	testing.expect_value(t, display_position(&pb, &mesh, 0, 0.1), mesh.pos[0])

	// Once the geometry pass snaps the vertex, the offset is gone.
	pb.decoder = .SPIRALE_REVERSI
	pb.distort_geometry = true
	append(&pb.vertex_done, false)
	pb.vertex_done[0] = true
	testing.expect_value(t, display_position(&pb, &mesh, 0, 0.1), mesh.pos[0])
}
