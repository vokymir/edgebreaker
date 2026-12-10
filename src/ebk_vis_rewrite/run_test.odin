package main

import ebk "../ebk"

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:testing"

/*
End-to-end: one OBJ in, compression plus both decoder traces out. The traces
must all replay and must keep their own mode/decoder while seeking.
*/
@(test)
test_run_builds_replayable_results :: proc(t: ^testing.T) {
	tmp_root, tmp_err := os.temp_dir(context.allocator)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}
	defer delete(tmp_root)

	dir, dir_err := filepath.join(
		{tmp_root, fmt.tprintf("ebk_vis_rewrite_test_%d", os.get_pid())},
		context.allocator,
	)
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

	results := run_obj(source, dir)
	defer destroy_results(&results)

	if !ebk.TRACE {
		testing.expectf(t, results.error_message != "", "disabled tracing should explain why nothing ran")
		return
	}
	testing.expectf(
		t,
		len(results.results) == 3,
		"expected compression plus two decoders, got %d",
		len(results.results),
	)
	if len(results.results) != 3 {
		return
	}

	for result in results.results {
		testing.expectf(t, result.ok, "%s failed: %s", result.label, result.error_message)
		testing.expectf(t, len(result.log.events) > 0, "%s produced no trace events", result.label)
	}
	testing.expectf(t, results.results[0].log.mode == .COMPRESS, "compression trace has wrong mode")
	testing.expectf(t, results.results[1].log.decoder == "WRAP_AND_ZIP", "wrap-and-zip trace has wrong decoder")
	testing.expectf(t, results.results[2].log.decoder == "SPIRALE_REVERSI", "spirale-reversi trace has wrong decoder")
	testing.expectf(t, default_result_index(results) == 1, "default result should be a decoder")

	// Switching results must not leak state between traces, at reset, mid-seek,
	// or at the end of the event stream.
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

/*
The window set follows the mode: topology belongs to compression and Wrap & Zip,
while Spirale Reversi swaps in its handle mapping.
*/
@(test)
test_visible_tables_follow_mode :: proc(t: ^testing.T) {
	testing.expect(t, visible_table_name(.COMPRESS, .WRAP_AND_ZIP, ebk.TABLE_TOPOLOGY))
	testing.expect(t, visible_table_name(.DECOMPRESS, .WRAP_AND_ZIP, ebk.TABLE_TOPOLOGY))
	testing.expect(t, visible_table_name(.DECOMPRESS, .WRAP_AND_ZIP, ebk.TABLE_HOLES))
	testing.expect(t, !visible_table_name(.DECOMPRESS, .WRAP_AND_ZIP, ebk.TABLE_HANDLE_S))

	testing.expect(t, !visible_table_name(.DECOMPRESS, .SPIRALE_REVERSI, ebk.TABLE_TOPOLOGY))
	testing.expect(t, visible_table_name(.DECOMPRESS, .SPIRALE_REVERSI, ebk.TABLE_HANDLE_S))
	testing.expect(t, !visible_table_name(.DECOMPRESS, .SPIRALE_REVERSI, ebk.TABLE_HOLES))
	testing.expect(t, visible_table_name(.DECOMPRESS, .SPIRALE_REVERSI, ebk.TABLE_GLUES))
}

/*
Round-trip the sample meshes through the real run path. This is the automated
half of the parity check: it proves every trace replays and that both decoders
rebuild a mesh with the source's topology. Visual comparison still needs eyes.
*/
@(test)
test_run_round_trips_sample_meshes :: proc(t: ^testing.T) {
	meshes := []string{"paper.obj", "box.obj", "cesars_torus.obj", "multiple_meshes.obj"}

	tmp_root, tmp_err := os.temp_dir(context.allocator)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}
	defer delete(tmp_root)

	base, base_err := filepath.join(
		{tmp_root, fmt.tprintf("ebk_vis_rewrite_parity_%d", os.get_pid())},
		context.allocator,
	)
	if base_err != nil {
		testing.expectf(t, false, "cannot build temp dir: %v", base_err)
		return
	}
	defer delete(base)
	defer os.remove_all(base)

	for name in meshes {
		source, source_err := filepath.join({"assets/simple", name}, context.allocator)
		if source_err != nil {
			testing.expectf(t, false, "cannot build source path for %s: %v", name, source_err)
			continue
		}
		if !os.exists(source) {
			// Assets are optional for a source checkout; skip rather than fail.
			delete(source)
			continue
		}

		out, out_err := filepath.join({base, filepath.short_stem(name)}, context.allocator)
		if out_err != nil {
			testing.expectf(t, false, "cannot build output dir for %s: %v", name, out_err)
			delete(source)
			continue
		}

		results := run_obj(source, out)
		if len(results.results) != 3 {
			testing.expectf(t, false, "%s: expected 3 results, got %d", name, len(results.results))
			destroy_results(&results)
			delete(source)
			delete(out)
			continue
		}

		compression := results.results[0]
		testing.expectf(t, compression.ok, "%s compression failed: %s", name, compression.error_message)
		if !compression.ok {
			destroy_results(&results)
			delete(source)
			delete(out)
			continue
		}

		source_tris := len(compression.mesh.c2v) / 3
		source_verts := len(compression.mesh.pos)
		for decoder in results.results[1:] {
			testing.expectf(t, decoder.ok, "%s %s failed: %s", name, decoder.label, decoder.error_message)
			if !decoder.ok {
				continue
			}
			testing.expectf(
				t,
				len(decoder.mesh.c2v) / 3 == source_tris,
				"%s %s rebuilt %d triangles, source has %d",
				name,
				decoder.label,
				len(decoder.mesh.c2v) / 3,
				source_tris,
			)
			testing.expectf(
				t,
				len(decoder.mesh.pos) == source_verts,
				"%s %s rebuilt %d vertices, source has %d",
				name,
				decoder.label,
				len(decoder.mesh.pos),
				source_verts,
			)
			testing.expectf(
				t,
				len(decoder.log.events) > 0,
				"%s %s produced no trace events",
				name,
				decoder.label,
			)
		}

		destroy_results(&results)
		delete(source)
		delete(out)
	}
}
