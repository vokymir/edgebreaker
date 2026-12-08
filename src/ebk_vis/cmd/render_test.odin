package main

import vis "../"
import ct "../../corner_table"

import "core:math/linalg"
import "core:testing"

@(test)
test_decompression_jitter_is_deterministic_and_snaps :: proc(t: ^testing.T) {
	mesh: ct.Corner_Table
	mesh.pos = make([dynamic]ct.Vec3, 3)
	defer delete(mesh.pos)
	mesh.pos[0] = {1, 2, 3}
	mesh.pos[1] = {-4, 5, 6}
	mesh.pos[2] = {7, 8, 9}

	pb: vis.Playback
	vis.init_playback(&pb)
	defer vis.destroy_playback(&pb)
	pb.mode = .DECOMPRESS
	pb.decoder = .SPIRALE_REVERSI
	pb.vertex_done = make([dynamic]bool, 3)
	pb.vertex_done[1] = true

	jitter := f32(0.5)
	first := display_position(&pb, &mesh, 0, jitter)
	second := display_position(&pb, &mesh, 0, jitter)
	testing.expectf(t, vec_close(first, second), "jitter is not deterministic: %v vs %v", first, second)
	testing.expectf(t, linalg.length(first - mesh.pos[0]) > 0.0001, "undecoded vertex was not displaced")

	snapped := display_position(&pb, &mesh, 1, jitter)
	testing.expectf(t, vec_close(snapped, mesh.pos[1]), "decoded vertex did not snap: %v", snapped)

	// Wrap&Zip intentionally avoids random per-vertex jitter (can cause intersections).
	pb.decoder = .WRAP_AND_ZIP
	wrap_undecoded := display_position(&pb, &mesh, 0, jitter)
	testing.expectf(t, vec_close(wrap_undecoded, mesh.pos[0]), "wrap&zip undecoded vertex should stay at true position: %v", wrap_undecoded)

	pb.mode = .COMPRESS
	testing.expectf(t, vec_close(display_position(&pb, &mesh, 0, jitter), mesh.pos[0]),
		"compression replay should show final positions")
}

@(test)
test_jitter_offset_stays_within_amount :: proc(t: ^testing.T) {
	for v in 0 ..< 64 {
		offset := jitter_offset(v, 0.25)
		testing.expectf(t,
			abs(offset.x) <= 0.25 && abs(offset.y) <= 0.25 && abs(offset.z) <= 0.25,
			"vertex %d jittered outside its range: %v", v, offset)
	}
}
