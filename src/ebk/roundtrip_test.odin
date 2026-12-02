package ebk

import ct "../corner_table"
import diag "../mesh_diagnose"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:testing"

@(test)
test_synthetic_roundtrip :: proc(t: ^testing.T) {
	meshes := [?]struct {
		name: string,
		obj:  string,
	} {
		{
			"open_square",
			"v 0 0 0\n" + "v 1 0 0\n" + "v 1 1 0\n" + "v 0 1 0\n" + "f 1 2 3\n" + "f 1 3 4\n",
		},
		{
			"closed_tetra",
			"v 0 0 0\n" +
			"v 1 0 0\n" +
			"v 0 1 0\n" +
			"v 0 0 1\n" +
			"f 1 2 3\n" +
			"f 1 4 2\n" +
			"f 1 3 4\n" +
			"f 2 4 3\n",
		},
	}

	tmp_root, tmp_err := os.temp_dir(context.allocator)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}
	defer delete(tmp_root)
	dir, dir_err := filepath.join({tmp_root, fmt.tprintf("ebk_test_%d", os.get_pid())}, context.allocator)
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

	for mesh in meshes {
		name := fmt.tprintf("ebk_%v_%v.obj", os.get_pid(), mesh.name)
		path, join_err := filepath.join({dir, name}, context.allocator)
		if join_err != nil {
			testing.expectf(t, false, "%v: cannot build fixture path: %v", mesh.name, join_err)
			continue
		}
		defer delete(path)
		defer os.remove(path)
		if err := os.write_entire_file(path, mesh.obj); err != nil {
			testing.expectf(t, false, "%v: cannot write fixture: %v", mesh.name, err)
			continue
		}

		original, ok := load_table(path)
		if !ok {
			testing.expectf(t, false, "%v: cannot load fixture", mesh.name)
			continue
		}
		defer ct.destroy(&original)

		for codec in ([]Vertex_Codec_Kind{.RAW, .DELTA_PARALLELOGRAM}) {
			for decoder in ([]Decoder_Kind{.WRAP_AND_ZIP, .SPIRALE_REVERSI}) {
				check_roundtrip(t, original, codec, decoder, mesh.name)
			}
		}
	}
}

@(test)
test_tracked_asset_roundtrip :: proc(t: ^testing.T) {
	assets := [?]string {
		"../../assets/simple/box.obj",
		"../../assets/simple/tetrahedron.obj",
		"../../assets/simple/hole.obj",
		"../../assets/simple/rectangle.obj",
		"../../assets/simple/cesars_torus.obj",
		"../../assets/simple/paper.obj",
	}

	for asset in assets {
		original, ok := load_table(asset)
		if !ok {
			testing.expectf(t, false, "%v: cannot load asset", asset)
			continue
		}
		defer ct.destroy(&original)

		for decoder in ([]Decoder_Kind{.WRAP_AND_ZIP, .SPIRALE_REVERSI}) {
			check_roundtrip(t, original, .DELTA_PARALLELOGRAM, decoder, asset)
		}
	}
}

check_roundtrip :: proc(
	t: ^testing.T,
	original: ct.Corner_Table,
	codec: Vertex_Codec_Kind,
	decoder: Decoder_Kind,
	label: string,
) {
	encoded, compress_err := compress(original, codec)
	if compress_err != .NONE {
		testing.expectf(t, false, "%v: compression failed with %v", label, compress_err)
		return
	}
	defer destroy_em(encoded)

	decoded: ct.Corner_Table
	ct.init(&decoded)
	defer ct.destroy(&decoded)

	decompress(encoded^, &decoded, decoder)

	mesh_err := diag.check_mesh(decoded, false)
	testing.expectf(
		t,
		mesh_err == .None,
		"%v: decoded mesh is invalid (%v), codec=%v decoder=%v",
		label,
		mesh_err,
		codec,
		decoder,
	)
	testing.expectf(
		t,
		diag.mesh_eq(original, decoded),
		"%v: decoded mesh differs, codec=%v decoder=%v",
		label,
		codec,
		decoder,
	)
}

load_table :: proc(path: string) -> (ct.Corner_Table, bool) {
	table: ct.Corner_Table
	ct.init(&table)
	if !ct.load(&table, path) {
		ct.destroy(&table)
		return {}, false
	}
	return table, true
}
