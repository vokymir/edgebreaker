package obj

import "core:encoding/endian"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"

Error :: enum {
	None,
	Unsupported_Format,
	Read_Failed,
	Write_Failed,
	Bad_Stx,
	No_Geometry,
}

Format :: enum {
	Unknown,
	STX,
}

Mesh :: struct {
	pos: [][3]f32,
	tri: [][3]u32,
}

init_mesh :: proc(m: ^Mesh, n_pos, n_tri: int, allocator := context.allocator, loc := #caller_location) {
	m.pos = make([][3]f32, n_pos, allocator, loc)
	m.tri = make([][3]u32, n_tri, allocator, loc)
}

destroy_mesh :: proc(m: ^Mesh, allocator := context.allocator, loc := #caller_location) {
	delete(m.pos, allocator, loc)
	delete(m.tri, allocator, loc)
	m^ = {}
}

detect_format :: proc(path: string) -> Format {
	if strings.equal_fold(filepath.ext(path), ".stx") {
		return .STX
	}
	return .Unknown
}

convert :: proc(
	data: []byte,
	format: Format,
	allocator := context.allocator,
	loc := #caller_location,
) -> ([]byte, Error) {
	if format != .STX {
		return nil, .Unsupported_Format
	}

	m, err := read_stx(data, allocator, loc)
	if err != .None {
		return nil, err
	}
	defer destroy_mesh(&m, allocator, loc)

	return write_obj(m, allocator), .None
}

convert_file :: proc(src, dst: string, allocator := context.allocator, loc := #caller_location) -> Error {
	format := detect_format(src)
	if format == .Unknown {
		return .Unsupported_Format
	}

	data, read_err := os.read_entire_file(src, allocator, loc)
	if read_err != nil {
		return .Read_Failed
	}
	defer delete(data, allocator, loc)

	out, err := convert(data, format, allocator, loc)
	if err != .None {
		return err
	}
	defer delete(out, allocator, loc)

	if os.write_entire_file(dst, out) != nil {
		return .Write_Failed
	}
	return .None
}

STX_BUFFER_DATA :: 18

Buffer :: struct {
	level: f32,
	pos_at: int,
	tri_at: int,
	n_pos: int,
	n_tri: int,
	narrow: bool,
}

read_stx :: proc(data: []byte, allocator := context.allocator, loc := #caller_location) -> (m: Mesh, err: Error) {
	r := Reader{data = data, ok = true}

	_ = read_i32(&r)
	pointer := read_i64(&r)
	// now we are skipping over notused info
	_ = read_i64(&r)
	if !r.ok {
		return {}, .Bad_Stx
	}
	if pointer == 0 {
		return {}, .No_Geometry
	}
	if pointer < 0 || pointer >= i64(len(data)) {
		return {}, .Bad_Stx
	}

	r.pos = int(pointer)
	if read_i32(&r) != STX_BUFFER_DATA {
		return {}, .Bad_Stx
	}
	_ = read_i32(&r)
	count := read_i32(&r)
	if !r.ok || count < 0 {
		return {}, .Bad_Stx
	}

	found := false
	chosen: Buffer
	for _ in 0 ..< int(count) {
		_ = read_i32(&r)
		level := read_f32(&r)
		n_pos := read_i32(&r)
		if !r.ok || n_pos < 0 {
			return {}, .Bad_Stx
		}

		pos_at := r.pos
		if !skip(&r, int(n_pos) * 12) {
			return {}, .Bad_Stx
		}

		n_tri := read_i32(&r)
		narrow := read_u8(&r)
		if !r.ok || n_tri < 0 {
			return {}, .Bad_Stx
		}

		tri_at := r.pos
		stride := 2 if narrow != 0 else 4
		if !skip(&r, int(n_tri) * 3 * stride) {
			return {}, .Bad_Stx
		}

		if level == 1.0 {
			chosen = {
				level  = level,
				pos_at = pos_at,
				tri_at = tri_at,
				n_pos  = int(n_pos),
				n_tri  = int(n_tri),
				narrow = narrow != 0,
			}
			found = true
		}
	}
	if !found {
		return {}, .Bad_Stx
	}

	init_mesh(&m, chosen.n_pos, chosen.n_tri, allocator, loc)
	defer if err != .None {
		destroy_mesh(&m, allocator, loc)
	}

	for i in 0 ..< chosen.n_pos {
		at := chosen.pos_at + i * 12
		for k in 0 ..< 3 {
			value, ok := endian.get_f32(data[at+k*4:], .Little)
			if !ok || math.is_nan(value) || math.is_inf(value) {
				err = .Bad_Stx
				return
			}
			m.pos[i][k] = value
		}
	}

	stride := 2 if chosen.narrow else 4
	for i in 0 ..< chosen.n_tri {
		for k in 0 ..< 3 {
			at := chosen.tri_at + (i*3+k) * stride
			if chosen.narrow {
				value, ok := endian.get_u16(data[at:], .Little)
				if !ok {
					err = .Bad_Stx
					return
				}
				m.tri[i][k] = u32(value)
			} else {
				value, ok := endian.get_u32(data[at:], .Little)
				if !ok {
					err = .Bad_Stx
					return
				}
				m.tri[i][k] = value
			}
			if m.tri[i][k] >= u32(chosen.n_pos) {
				err = .Bad_Stx
				return
			}
		}
	}

	return m, .None
}

write_obj :: proc(m: Mesh, allocator := context.allocator) -> []byte {
	sb: strings.Builder
	strings.builder_init(&sb, allocator)

	buf: [32]byte
	for p in m.pos {
		strings.write_byte(&sb, 'v')
		for c in p {
			v := c
			if v == 0 {
				v = 0 // canonicalize -0
			}
			strings.write_byte(&sb, ' ')
			strings.write_float(&sb, f64(v), 'f', -1, 32)
		}
		strings.write_byte(&sb, '\n')
	}
	for t in m.tri {
		strings.write_byte(&sb, 'f')
		for idx in t {
			strings.write_byte(&sb, ' ')
			strings.write_string(&sb, strconv.write_uint(buf[:], u64(idx) + 1, 10))
		}
		strings.write_byte(&sb, '\n')
	}
	return sb.buf[:]
}

Reader :: struct {
	data: []byte,
	pos:  int,
	ok:   bool,
}

take :: proc(r: ^Reader, n: int) -> []byte {
	if !r.ok || n < 0 || r.pos < 0 || r.pos > len(r.data) || n > len(r.data)-r.pos {
		r.ok = false
		return nil
	}
	s := r.data[r.pos : r.pos+n]
	r.pos += n
	return s
}

skip :: proc(r: ^Reader, n: int) -> bool {
	_ = take(r, n)
	return r.ok
}

read_u8 :: proc(r: ^Reader) -> u8 {
	s := take(r, 1)
	if !r.ok {
		return 0
	}
	return s[0]
}

read_i32 :: proc(r: ^Reader) -> i32 {
	s := take(r, 4)
	value, ok := endian.get_i32(s, .Little)
	if !ok {
		r.ok = false
		return 0
	}
	return value
}

read_i64 :: proc(r: ^Reader) -> i64 {
	s := take(r, 8)
	value, ok := endian.get_i64(s, .Little)
	if !ok {
		r.ok = false
		return 0
	}
	return value
}

read_f32 :: proc(r: ^Reader) -> f32 {
	s := take(r, 4)
	value, ok := endian.get_f32(s, .Little)
	if !ok {
		r.ok = false
		return 0
	}
	return value
}
