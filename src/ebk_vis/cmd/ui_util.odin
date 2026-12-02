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

/*
Shared geometry and input for virtualized rows.

`clicked` is the row under the mouse when it was pressed inside the text area,
or -1. Wheel and scrollbar input update `scroll`; callers only render the rows
they need and draw the thumb with `draw_vscrollbar`.
*/
List_Layout :: struct {
	rect:       rl.Rectangle,
	track:      rl.Rectangle,
	visible:    int,
	max_scroll: int,
	clicked:    int,
	scroll:     int,
}

list_layout :: proc(rect: rl.Rectangle, count: int, row_h: f32, scroll: ^c.int, scrolling: ^bool) -> List_Layout {
	bar_w := f32(14)
	layout := List_Layout {
		rect       = {rect.x, rect.y, max(rect.width - bar_w - 4, 1), rect.height},
		track      = {rect.x + rect.width - bar_w, rect.y, bar_w, rect.height},
		visible    = max(int(rect.height / row_h), 1),
		max_scroll = max(count - max(int(rect.height / row_h), 1), 0),
		clicked    = -1,
	}
	mouse := rl.GetMousePosition()

	if rl.CheckCollisionPointRec(mouse, layout.rect) {
		wheel := rl.GetMouseWheelMove()
		if wheel != 0 {
			scroll^ -= c.int(wheel * 3)
		}
	}
	scroll^ = clamp(scroll^, 0, c.int(layout.max_scroll))

	if layout.max_scroll > 0 {
		thumb_h := max(layout.track.height * f32(layout.visible) / f32(count), 24)
		if rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, layout.track) {
			scrolling^ = true
		}
		if scrolling^ {
			if rl.IsMouseButtonDown(.LEFT) {
				frac := clamp((mouse.y - layout.track.y - thumb_h * 0.5) / max(layout.track.height - thumb_h, 1), 0, 1)
				scroll^ = c.int(frac * f32(layout.max_scroll) + 0.5)
			} else {
				scrolling^ = false
			}
		}
		scroll^ = clamp(scroll^, 0, c.int(layout.max_scroll))
	} else {
		scrolling^ = false
	}

	if rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, layout.rect) {
		row := int((mouse.y - layout.rect.y) / row_h)
		index := int(scroll^) + row
		if index >= 0 && index < count {
			layout.clicked = index
		}
	}
	layout.scroll = int(scroll^)
	return layout
}

draw_vscrollbar :: proc(layout: List_Layout, count: int) {
	if layout.max_scroll <= 0 || count <= 0 {
		return
	}
	rl.DrawRectangleRec(layout.track, rl.Color{18, 23, 33, 255})
	thumb_h := max(layout.track.height * f32(layout.visible) / f32(count), 24)
	frac := f32(layout.scroll) / f32(layout.max_scroll)
	thumb_y := layout.track.y + frac * (layout.track.height - thumb_h)
	rl.DrawRectangleRec({layout.track.x + 2, thumb_y, layout.track.width - 4, thumb_h}, rl.Color{96, 116, 146, 255})
}
