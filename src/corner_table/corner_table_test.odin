package corner_table

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:testing"

@(test)
test_lifecycle :: proc(t: ^testing.T) {
	table: Corner_Table
	init(&table)
	testing.expect_value(t, len(table.pos), 0)
	testing.expect_value(t, len(table.c2v), 0)
	testing.expect_value(t, len(table.op), 0)
	testing.expect_value(t, len(table.v2c), 0)
	destroy(&table)
}

@(test)
test_traversal_closed_tetra :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}},
		{{0, 1, 2}, {0, 3, 1}, {0, 2, 3}, {1, 3, 2}},
	)
	defer destroy(&table)

	testing.expect_value(t, next(Corner(2)), Corner(0))
	testing.expect_value(t, prev(Corner(0)), Corner(2))
	testing.expect_value(t, c2t(Corner(4)), Triangle(1))
	testing.expect_value(t, c2v(table, Corner(1)), Vertex(1))

	for c in 0 ..< Corner(len(table.c2v)) {
		opposite := op(table, c)
		testing.expect(t, opposite != INVALID_CORNER)
		testing.expect_value(t, op(table, opposite), c)
		testing.expect(t, c2v(table, opposite) != c2v(table, c))

		testing.expect(t, left(table, c) != INVALID_CORNER)
		testing.expect(t, right(table, c) != INVALID_CORNER)
	}

	for v in 0 ..< Vertex(len(table.pos)) {
		corners := make([dynamic]Corner)
		defer delete(corners)
		VC(table, v, &corners)
		testing.expect_value(t, len(corners), 3)
		testing.expect_value(t, border_v(table, v), false)
	}
}

@(test)
test_border_helpers :: proc(t: ^testing.T) {
	table := make_table(
		{{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 1, 0}},
		{{0, 1, 2}, {0, 2, 3}},
	)
	defer destroy(&table)

	for v in 0 ..< Vertex(len(table.pos)) {
		testing.expect_value(t, border_v(table, v), true)
	}

	for c in 0 ..< Corner(len(table.c2v)) {
		testing.expect_value(t, border_c(table, c), true)

		rightmost_c, on_border := rightmost(table, c)
		testing.expect_value(t, on_border, true)
		testing.expect_value(t, right(table, rightmost_c), INVALID_CORNER)

		border_corner, found := v2c_right_border(table, c2v(table, c))
		testing.expect_value(t, found, true)
		testing.expect_value(t, right(table, border_corner), INVALID_CORNER)

		next_corner, next_found := next_on_border(table, c)
		testing.expect_value(t, next_found, true)
		testing.expect(t, next_corner != INVALID_CORNER)
	}
}

@(test)
test_obj_load_save_roundtrip :: proc(t: ^testing.T) {
	tmp_root, tmp_err := os.temp_dir(context.allocator)
	if tmp_err != nil {
		testing.expectf(t, false, "cannot locate temp directory: %v", tmp_err)
		return
	}
	defer delete(tmp_root)

	source, source_err := filepath.join(
		{tmp_root, fmt.tprintf("corner_table_%v.obj", os.get_pid())},
		context.allocator,
	)
	if source_err != nil {
		testing.expectf(t, false, "cannot build source path: %v", source_err)
		return
	}
	defer delete(source)
	defer os.remove(source)

	output, output_err := filepath.join(
		{tmp_root, fmt.tprintf("corner_table_%v_out.obj", os.get_pid())},
		context.allocator,
	)
	if output_err != nil {
		testing.expectf(t, false, "cannot build output path: %v", output_err)
		return
	}
	defer delete(output)
	defer os.remove(output)

	obj := "v 0 0 0\n" +
		"v 1 0 0\n" +
		"v 0 1 0\n" +
		"v 0 0 1\n" +
		"f 1 2 3\n" +
		"f 1 4 2\n" +
		"f 1 3 4\n" +
		"f 2 4 3\n"
	if err := os.write_entire_file(source, obj); err != nil {
		testing.expectf(t, false, "cannot write fixture: %v", err)
		return
	}

	original: Corner_Table
	init(&original)
	defer destroy(&original)
	if !load(&original, source) {
		testing.expect(t, false, "cannot load fixture")
		return
	}
	testing.expect_value(t, len(original.pos), 4)
	testing.expect_value(t, len(original.c2v), 12)
	testing.expect_value(t, len(original.op), 12)
	testing.expect_value(t, len(original.v2c), 4)

	for c in 0 ..< Corner(len(original.c2v)) {
		testing.expect(t, original.op[c] != INVALID_CORNER)
	}

	if !save(original, output) {
		testing.expect(t, false, "cannot save mesh")
		return
	}

	reloaded: Corner_Table
	init(&reloaded)
	defer destroy(&reloaded)
	if !load(&reloaded, output) {
		testing.expect(t, false, "cannot reload saved mesh")
		return
	}

	testing.expect_value(t, len(reloaded.pos), len(original.pos))
	testing.expect_value(t, len(reloaded.c2v), len(original.c2v))
	for p, i in original.pos {
		testing.expect_value(t, reloaded.pos[i], p)
	}
	for v, i in original.c2v {
		testing.expect_value(t, reloaded.c2v[i], v)
	}
}

// mirrors the OBJ loader's topology step; tests stay independent of fixtures
make_table :: proc(pos: [][3]f32, tris: [][3]u32) -> Corner_Table {
	t: Corner_Table
	init(&t)
	for p in pos {append(&t.pos, p)}
	for tri in tris {
		append(&t.c2v, Vertex(tri[0]), Vertex(tri[1]), Vertex(tri[2]))
	}

	resize(&t.op, len(t.c2v))
	slice.fill(t.op[:], INVALID_CORNER)
	resize(&t.v2c, len(t.pos))
	slice.fill(t.v2c[:], INVALID_CORNER)

	Edge :: struct {a, b: Vertex}
	edges := make(map[Edge]Corner)
	defer delete(edges)
	for c in 0 ..< Corner(len(t.c2v)) {
		v := t.c2v[c]
		a, b := t.c2v[next(c)], t.c2v[prev(c)]
		t.v2c[v] = c
		if other, ok := edges[Edge{a, b}]; ok {
			t.op[c] = other
			t.op[other] = c
			delete_key(&edges, Edge{a, b})
		} else {
			edges[Edge{b, a}] = c
		}
	}
	return t
}
