package visualizer

import "core:fmt"

PATH_CAP :: 1024
LIST_TEXT_CAP :: 32768
STATUS_CAP :: 512

/*
Copy `s` into a byte buffer and NUL-terminate it. Returns the string length
actually copied. All raygui text buffers use this helper so string literals and
formatted strings can share the same code path.
*/
copy_text :: proc(dst: []u8, s: string) -> int {
	if len(dst) == 0 {
		return 0
	}
	n := min(len(s), len(dst) - 1)
	if n > 0 {
		copy(dst[0:n], s[:n])
	}
	dst[n] = 0
	return n
}

to_cstr :: proc(buf: []u8) -> cstring {
	if len(buf) == 0 {
		return ""
	}
	return cstring(&buf[0])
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

set_status :: proc(app: ^App, message: string) {
	if app == nil {
		return
	}
	app.status_len = copy_text(app.status[:], message)
}

set_statusf :: proc(app: ^App, format_string: string, args: ..any) {
	set_status(app, fmt.tprintf(format_string, ..args))
}
