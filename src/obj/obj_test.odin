package obj

import "core:encoding/endian"
import "core:testing"

@(test)
test_detect_format :: proc(t: ^testing.T) {
	testing.expect_value(t, detect_format("scan.stx"), Format.STX)
	testing.expect_value(t, detect_format("scan.STX"), Format.STX)
	testing.expect_value(t, detect_format("scan.obj"), Format.Unknown)
}

@(test)
test_stx_16bit_indices_to_obj :: proc(t: ^testing.T) {
	data := make_stx(true)
	defer delete(data)

	out, err := convert(data, .STX)
	defer delete(out)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, string(out), expected_obj)
}

@(test)
test_stx_32bit_indices_to_obj :: proc(t: ^testing.T) {
	data := make_stx(false)
	defer delete(data)

	out, err := convert(data, .STX)
	defer delete(out)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, string(out), expected_obj)
}

@(test)
test_stx_errors :: proc(t: ^testing.T) {
	_, err := convert(nil, .Unknown)
	testing.expect_value(t, err, Error.Unsupported_Format)

	no_geometry := make([]byte, 20)
	defer delete(no_geometry)
	_, err = convert(no_geometry, .STX)
	testing.expect_value(t, err, Error.No_Geometry)

	bad_pointer := make([]byte, 20)
	defer delete(bad_pointer)
	assert(endian.put_i64(bad_pointer[4:], .Little, 999))
	_, err = convert(bad_pointer, .STX)
	testing.expect_value(t, err, Error.Bad_Stx)

	truncated := make_stx(true)
	defer delete(truncated)
	_, err = convert(truncated[:len(truncated)-1], .STX)
	testing.expect_value(t, err, Error.Bad_Stx)
}

expected_obj :: "v 0 0 0\n" +
	"v 1 0 0\n" +
	"v 0 1 0\n" +
	"f 1 2 3\n"

make_stx :: proc(narrow: bool) -> []byte {
	stride := 2 if narrow else 4
	payload_size := 4 + 4 + 3 * 12 + 4 + 1 + 3 * stride
	record_size := 4 + payload_size
	size := 20 + 12 + record_size
	data := make([]byte, size)

	assert(endian.put_i32(data[0:], .Little, 1)) // version
	assert(endian.put_i64(data[4:], .Little, 20)) // geometry block offset
	assert(endian.put_i64(data[12:], .Little, 0)) // notused
	assert(endian.put_i32(data[20:], .Little, STX_BUFFER_DATA))
	assert(endian.put_i32(data[24:], .Little, i32(record_size)))
	assert(endian.put_i32(data[28:], .Little, 1)) // buffer count

	at := 32
	assert(endian.put_i32(data[at:], .Little, i32(payload_size)))
	at += 4
	assert(endian.put_f32(data[at:], .Little, 1.0))
	at += 4
	assert(endian.put_i32(data[at:], .Little, 3))
	at += 4

	positions := [3][3]f32{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}}
	for p in positions {
		for value in p {
			assert(endian.put_f32(data[at:], .Little, value))
			at += 4
		}
	}

	assert(endian.put_i32(data[at:], .Little, 1))
	at += 4
	data[at] = 1 if narrow else 0
	at += 1

	for i in 0 ..< 3 {
		if narrow {
			assert(endian.put_u16(data[at:], .Little, u16(i)))
			at += 2
		} else {
			assert(endian.put_u32(data[at:], .Little, u32(i)))
			at += 4
		}
	}

	return data
}
