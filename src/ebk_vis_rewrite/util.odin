package main

import "core:c"
import "core:strings"
import rl "vendor:raylib"

to_cstr :: proc(buf: []u8) -> cstring {
	return len(buf) == 0 ? "" : cstring(&buf[0])
}

cstr :: proc(s: string, buf: []u8) -> cstring {
	copy_text(buf, s)
	return to_cstr(buf)
}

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

gui_label :: proc(rect: rl.Rectangle, text: string) {
	buf: [PATH_CAP]u8
	rl.GuiLabel(rect, cstr(text, buf[:]))
}

// Raygui's text box consumes typed characters but not the clipboard.
paste_clipboard :: proc(buf: []u8) -> bool {
	ctrl :=
		rl.IsKeyDown(.LEFT_CONTROL) ||
		rl.IsKeyDown(.RIGHT_CONTROL) ||
		rl.IsKeyDown(.LEFT_SUPER) ||
		rl.IsKeyDown(.RIGHT_SUPER)
	if !ctrl || !rl.IsKeyPressed(.V) {
		return false
	}
	clip := rl.GetClipboardText()
	if clip == nil {
		return false
	}
	text, err := strings.clone_from_cstring(clip)
	if err != nil {
		return false
	}
	defer delete(text)
	trimmed := strings.trim_space(text)
	if trimmed == "" {
		return false
	}
	_ = copy_text(buf, trimmed)
	return true
}

draw_status :: proc(app: ^App, x, y, width: f32) {
	_ = width
	if app.status_len == 0 {
		return
	}
	rl.DrawTextEx(
		ui_font(app),
		to_cstr(app.status[:]),
		{x, y},
		UI_SMALL_TEXT_SIZE,
		1,
		STATUS_TEXT,
	)
}
