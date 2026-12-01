package main

import vis "../"

import "core:c"
import "core:fmt"
import rl "vendor:raylib"

PATH_CAP :: 1024
LIST_TEXT_CAP :: 32768
STATUS_CAP :: 512
COMBO_CAP :: 1024
LIST_ROW_H :: 22

copy_text :: vis.copy_text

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

append_byte :: proc(buf: []u8, used: ^int, b: u8) {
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
	buf[used^] = b
	used^ += 1
	buf[used^] = 0
}

append_int :: proc(buf: []u8, used: ^int, v: int) {
	tmp: [32]u8
	append_text(buf, used, fmt.bprintf(tmp[:], "%d", v))
}

buffer_string :: proc(buf: []u8) -> string {
	n := 0
	for n < len(buf) && buf[n] != 0 {
		n += 1
	}
	return string(buf[:n])
}

gui_label :: proc(rect: rl.Rectangle, text: string) {
	buf: [PATH_CAP]u8
	rl.GuiLabel(rect, cstr(text, buf[:]))
}

// GuiListView only changes `active` for a different row, so clicks need the
// row under the cursor directly.
list_clicked :: proc(rect: rl.Rectangle, mouse: rl.Vector2) -> bool {
	return rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, rect) &&
		mouse.x < rect.x + rect.width - 12
}

row_at :: proc(rect: rl.Rectangle, mouse: rl.Vector2, scroll: c.int, row_h: f32) -> int {
	return int((mouse.y - rect.y - 1) / row_h) + int(scroll)
}
