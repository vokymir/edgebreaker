package main

PATH_CAP :: 1024
LIST_TEXT_CAP :: 32768
STATUS_CAP :: 512
COMBO_CAP :: 1024
LIST_ROW_H :: 22

copy_text :: proc(dst: []u8, s: string) -> int {
	if len(dst) == 0 {
		return 0
	}
	n := min(len(s), len(dst) - 1)
	if n > 0 {
		copy(dst[:n], s[:n])
	}
	dst[n] = 0
	return n
}

to_cstr :: proc(buf: []u8) -> cstring {
	return len(buf) == 0 ? "" : cstring(&buf[0])
}

cstr :: proc(s: string, buf: []u8) -> cstring {
	copy_text(buf, s)
	return to_cstr(buf)
}

append_text :: proc(buf: []u8, used: ^int, s: string) {
	if len(buf) == 0 {
		return
	}
	if used^ < 0 {
		used^ = 0
	}
	if used^ >= len(buf) - 1 {
		used^ = len(buf) - 1
		buf[used^] = 0
		return
	}
	n := min(len(s), len(buf) - 1 - used^)
	if n > 0 {
		copy(buf[used^ : used^ + n], s[:n])
		used^ += n
	}
	buf[used^] = 0
}

buffer_string :: proc(buf: []u8) -> string {
	n := 0
	for n < len(buf) && buf[n] != 0 {
		n += 1
	}
	return string(buf[:n])
}
