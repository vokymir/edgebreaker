package ebk

import ct "../corner_table"
import "core:os"
import "core:testing"

@(test)
test_arithmetic_roundtrip :: proc(t: ^testing.T) {
	cases := [?][]Operation {
		{},
		{.C},
		{.C, .C, .C, .C, .C, .C, .C, .C, .C, .C},
		{.C, .S, .R, .L, .E},
		{.C, .C, .L, .C, .R, .C, .C, .S, .C, .C, .E, .C, .C, .C, .C, .L, .C, .R},
	}
	long := make([]Operation, 40000)
	for i in 0 ..< len(long) {
		switch i % 7 {
		case 0:
			long[i] = .C
		case 1, 2, 3:
			long[i] = .L
		case 4:
			long[i] = .S
		case 5:
			long[i] = .R
		case 6:
			long[i] = .E
		}
	}
	defer delete(long)

	all := [?][]Operation{cases[0], cases[1], cases[2], cases[3], cases[4], long}
	for symbols, i in all {
		coded := arith_encode_symbols(symbols)
		defer delete(coded)
		decoded, ok := arith_decode_symbols(coded[:], len(symbols))
		if !ok {
			testing.expectf(t, false, "case %d: arithmetic decode failed", i)
			delete(decoded)
			continue
		}
		testing.expectf(t, len(decoded) == len(symbols), "case %d: length mismatch", i)
		if len(decoded) == len(symbols) {
			for a, j in symbols {
				testing.expectf(t, decoded[j] == a, "case %d: symbol %d mismatch", i, j)
			}
		}
		delete(decoded)
	}
}

@(test)
test_binary_arithmetic_roundtrip :: proc(t: ^testing.T) {
	original, ok := load_table("../../assets/simple/box.obj")
	if !ok {
		testing.expect(t, false, "cannot load box")
		return
	}
	defer ct.destroy(&original)

	encoded, cerr := compress(original, .RAW)
	if cerr != .NONE {
		testing.expectf(t, false, "compress failed: %v", cerr)
		return
	}
	defer destroy_em(encoded)

	path := "test_binary_arithmetic.ebk"
	defer os.remove(path)
	if !write(encoded^, path) {
		testing.expect(t, false, "binary write failed")
		return
	}
	decoded, rok := read(path)
	if !rok {
		testing.expect(t, false, "binary read failed")
		return
	}
	defer destroy_em(decoded)

	testing.expectf(t, len(decoded.symbols) == len(encoded.symbols), "symbol count mismatch: %d vs %d", len(decoded.symbols), len(encoded.symbols))
	if len(decoded.symbols) == len(encoded.symbols) {
		for a, i in encoded.symbols {
			testing.expectf(t, decoded.symbols[i] == a, "symbol %d mismatch: %v vs %v", i, decoded.symbols[i], a)
		}
	}
}
