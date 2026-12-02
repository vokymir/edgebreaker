package main

import vis "../"
import ebk "../../ebk"

import "core:c"
import "core:fmt"
import rl "vendor:raylib"

TITLE_H :: 28
EVENT_ROW_H :: LIST_ROW_H
TABLE_FONT_SIZE :: 14
PANEL_BG :: rl.Color{24, 30, 42, 245}
TITLE_BG :: rl.Color{38, 48, 66, 255}
BORDER_COLOR :: rl.Color{70, 86, 110, 255}

init_panel :: proc(p: ^Panel, title: string, x, y, width, height: f32) {
	p^ = {
		title  = title,
		rect   = {x, y, width, height},
		full_h = height,
		open   = true,
	}
}

clamp_all_panels :: proc(app: ^App) {
	clamp_panel(app, &app.viewport)
	clamp_panel(app, &app.playback)
	clamp_panel(app, &app.events)
	clamp_panel(app, &app.tables)
}

clamp_panel :: proc(app: ^App, p: ^Panel) {
	max_w := max(f32(app.win_width) - 8, 220)
	max_h := max(f32(app.win_height) - MENU_H - 8, TITLE_H + 60)
	p.rect.width = clamp(p.rect.width, 220, max_w)
	p.full_h = clamp(p.full_h, TITLE_H + 60, max_h)
	if p.minimized {
		p.rect.height = TITLE_H
	} else {
		p.rect.height = clamp(p.rect.height, TITLE_H + 60, max_h)
		p.full_h = p.rect.height
	}
	p.rect.x = clamp(p.rect.x, 4, max(f32(app.win_width) - p.rect.width - 4, 4))
	p.rect.y = clamp(p.rect.y, MENU_H + 4, max(f32(app.win_height) - p.rect.height - 4, MENU_H + 4))
}

panel_content :: proc(p: ^Panel) -> rl.Rectangle {
	return {
		p.rect.x + 8,
		p.rect.y + TITLE_H + 6,
		max(p.rect.width - 16, 1),
		max(p.rect.height - TITLE_H - 14, 1),
	}
}

// Draws a movable, resizable, minimizable in-window panel.
draw_panel :: proc(app: ^App, p: ^Panel, min_w, min_h: f32) -> bool {
	if p == nil || !p.open {
		return false
	}
	clamp_panel(app, p)

	mouse := rl.GetMousePosition()
	close_rect := rl.Rectangle{p.rect.x + p.rect.width - 31, p.rect.y + 4, 26, 20}
	min_rect := rl.Rectangle{p.rect.x + p.rect.width - 62, p.rect.y + 4, 26, 20}
	title_rect := rl.Rectangle{p.rect.x + 4, p.rect.y + 4, max(p.rect.width - 70, 1), TITLE_H - 8}
	grip_rect := rl.Rectangle{p.rect.x + p.rect.width - 18, p.rect.y + p.rect.height - 18, 16, 16}

	if rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, title_rect) {
		p.dragging = true
		p.drag_off = {mouse.x - p.rect.x, mouse.y - p.rect.y}
	}
	if !p.minimized && rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, grip_rect) {
		p.resizing = true
	}
	if !rl.IsMouseButtonDown(.LEFT) {
		p.dragging = false
		p.resizing = false
	}
	if p.dragging {
		p.rect.x = mouse.x - p.drag_off.x
		p.rect.y = mouse.y - p.drag_off.y
		clamp_panel(app, p)
	}
	if p.resizing {
		p.rect.width = max(mouse.x - p.rect.x, min_w)
		p.rect.height = max(mouse.y - p.rect.y, min_h)
		clamp_panel(app, p)
	}

	rl.DrawRectangleRec(p.rect, PANEL_BG)
	rl.DrawRectangleLinesEx(p.rect, 1, BORDER_COLOR)
	rl.DrawRectangleRec({p.rect.x, p.rect.y, p.rect.width, TITLE_H}, TITLE_BG)
	gui_label({p.rect.x + 8, p.rect.y + 3, p.rect.width - 78, TITLE_H - 5}, p.title)

	if rl.GuiButton(min_rect, p.minimized ? "+" : "-") {
		p.minimized = !p.minimized
		p.rect.height = p.full_h if !p.minimized else TITLE_H
		clamp_panel(app, p)
		return false
	}
	if rl.GuiButton(close_rect, "x") {
		p.open = false
		return false
	}
	return !p.minimized
}

draw_vis :: proc(app: ^App) {
	draw_menu(app)
	if draw_panel(app, &app.viewport, 320, 200) {
		draw_viewport_content(app, panel_content(&app.viewport))
	}
	if draw_panel(app, &app.playback, 280, 148) {
		draw_playback_content(app, panel_content(&app.playback))
	}
	if draw_panel(app, &app.events, 280, 180) {
		draw_events_content(app, panel_content(&app.events))
	}
	if draw_panel(app, &app.tables, 280, 180) {
		draw_tables_content(app, panel_content(&app.tables))
	}
	draw_status(app, 8, f32(app.win_height) - 24, f32(app.win_width) - 16)
}

draw_menu :: proc(app: ^App) {
	w := f32(app.win_width)
	rl.GuiPanel({0, 0, w, MENU_H}, "")
	x := f32(8)
	if rl.GuiButton({x, 6, 70, 28}, "Run") {
		app.screen = .SETTINGS
		refresh_browser(app)
		return
	}
	x += 78
	menu_toggle(app, "Viewport", &app.viewport, &x)
	menu_toggle(app, "Playback", &app.playback, &x)
	menu_toggle(app, "Events", &app.events, &x)
	menu_toggle(app, "Tables", &app.tables, &x)

	button_buf: [160]u8
	colors_text := "Op colors: off" if !app.op_colors else "Op colors: on"
	if rl.GuiButton({x, 6, 120, 28}, cstr(colors_text, button_buf[:])) {
		app.op_colors = !app.op_colors
	}
	x += 128
	camera_text := "Camera: orbit" if app.camera.mode == .ORBIT else "Camera: fly"
	if rl.GuiButton({x, 6, 116, 28}, cstr(camera_text, button_buf[:])) {
		app.camera.mode = .FLY if app.camera.mode == .ORBIT else .ORBIT
		app.camera.pos = camera_pos(app.camera)
	}
	x += 124
	if rl.GuiButton({x, 6, 52, 28}, "Fit") {
		frame_camera(&app.camera, current_result_mesh(app))
	}

	if len(app.results.results) > 0 {
		rl.GuiLabel({w - 330, 10, 70, 20}, "Trace:")
		// Keep the combo's own active index; reconstructing it each frame makes
		// the selection snap back while the dropdown is open.
		_ = rl.GuiComboBox({w - 258, 6, 250, 28}, to_cstr(app.result_text[:]), &app.result_combo)
		if app.result_combo >= 0 &&
		   int(app.result_combo) < len(app.results.results) &&
		   int(app.result_combo) != app.result_index {
			select_result(app, int(app.result_combo))
		}
	}
}

menu_toggle :: proc(app: ^App, label: string, panel: ^Panel, x: ^f32) {
	_ = app
	buf: [160]u8
	_ = fmt.bprintf(buf[:], "%s %s", panel.open ? "[x]" : "[ ]", label)
	if rl.GuiButton({x^, 6, 112, 28}, to_cstr(buf[:])) {
		panel.open = !panel.open
		if panel.open {
			panel.minimized = false
			panel.rect.height = panel.full_h
		}
	}
	x^ += 120
}

draw_playback_content :: proc(app: ^App, rect: rl.Rectangle) {
	log := current_log(app)
	pb := &app.playback_state
	if len(log.events) == 0 {
		rl.GuiLabel({rect.x + 8, rect.y + 8, rect.width - 16, 24}, "No trace loaded.")
		return
	}

	x := rect.x + 6
	y := rect.y + 4
	button_w := (rect.width - 12 - 16) / 5
	if rl.GuiButton({x, y, button_w, 28}, "Reset") {
		vis.reset_playback(pb, log)
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, "<<") {
		pb.playing = false
		if pb.cursor > -1 {
			vis.seek_playback(pb, log, pb.cursor - 1)
		}
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, pb.playing ? "Pause" : "Play") {
		pb.playing = !pb.playing
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, ">>") {
		pb.playing = false
		vis.advance_playback(pb, log)
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, "End") {
		pb.playing = false
		vis.seek_playback(pb, log, len(log.events) - 1)
	}

	y += 36
	progress := f32(pb.cursor + 1)
	progress_buf: [64]u8
	if rl.GuiSlider(
		{rect.x + 8, y, rect.width - 16, 20},
		"step",
		cstr(fmt.tprintf("%d/%d", max(pb.cursor + 1, 0), len(log.events)), progress_buf[:]),
		&progress,
		0,
		f32(len(log.events)),
	) != 0 {
		pb.playing = false
		vis.seek_playback(pb, log, int(progress) - 1)
	}

	y += 26
	speed := pb.speed
	speed_buf: [64]u8
	if rl.GuiSliderBar({rect.x + 8, y, rect.width - 16, 18}, "slow", cstr(fmt.tprintf("x%g", speed), speed_buf[:]), &speed, 1, 60) != 0 {
		pb.speed = clamp(speed, 1, 60)
	}
}

draw_events_content :: proc(app: ^App, rect: rl.Rectangle) {
	log := current_log(app)
	app.event_text_len = 0
	app.event_text[0] = 0
	if len(log.events) == 0 {
		append_text(app.event_text[:], &app.event_text_len, "(empty trace)")
	} else {
		for ev in log.events {
			if app.event_text_len >= len(app.event_text) - 128 {
				append_text(app.event_text[:], &app.event_text_len, ";... truncated ...")
				break
			}
			append_text(app.event_text[:], &app.event_text_len, fmt.tprintf("%4d  %s;", ev.line, ebk.trace_format(ev)))
		}
	}

	app.event_active = c.int(clamp(app.playback_state.cursor, 0, max(len(log.events) - 1, 0)))
	visible_rows := max(int(rect.height / EVENT_ROW_H), 1)
	if app.event_scroll > app.event_active {
		app.event_scroll = app.event_active
	} else if app.event_active >= app.event_scroll + c.int(visible_rows) {
		app.event_scroll = app.event_active - c.int(visible_rows) + 1
	}
	app.event_scroll = max(app.event_scroll, 0)

	_ = rl.GuiListView(rect, to_cstr(app.event_text[:]), &app.event_scroll, &app.event_active)
	mouse := rl.GetMousePosition()
	if list_clicked(rect, mouse) {
		row := row_at(rect, mouse, app.event_scroll, EVENT_ROW_H)
		if row >= int(app.event_scroll) && row < int(app.event_scroll) + visible_rows && row < len(log.events) {
			if row != app.playback_state.cursor {
				app.playback_state.playing = false
				vis.seek_playback(&app.playback_state, log, row)
			}
		}
	}
	// GuiListView normalizes its active row while drawing; playback stays authoritative.
	app.event_active = c.int(clamp(app.playback_state.cursor, 0, max(len(log.events) - 1, 0)))
}

draw_tables_content :: proc(app: ^App, rect: rl.Rectangle) {
	pb := &app.playback_state
	log := current_log(app)

	buf: [8192]u8
	used := 0
	append_fmt_line(buf[:], &used, "mode %s   phase %s", ebk.trace_mode_name(pb.mode), ebk.trace_phase_name(pb.phase))
	append_fmt_line(buf[:], &used, "source %s", log.source)
	append_fmt_line(buf[:], &used, "event: %s", string(pb.status[:pb.status_len]))
	symbols_line(buf[:], &used, pb)
	append_fmt_line(buf[:], &used,
		"step=%d  tri=%d  vertex=%d  corner=%d  symbol=%c",
		pb.current_step,
		pb.current_triangle,
		pb.current_vertex,
		pb.current_corner,
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
	)
	append_line(buf[:], &used, "")
	int_pairs_line(buf[:], &used, "tri<-step", pb.step_of_tri[:], 10)
	int_pairs_line(buf[:], &used, "step<-tri", pb.tri_of_step[:], 10)
	append_fmt_line(buf[:], &used,
		"marks: visited=%d hole=%d plain=%d",
		vis.count_marks(pb, 1),
		vis.count_marks(pb, 2),
		vis.count_marks(pb, 0),
	)
	int_line(buf[:], &used, "stack", pb.stack[:])
	int_line(buf[:], &used, "glues", pb.glues[:])
	int_line(buf[:], &used, "zips", pb.zips[:])
	int_line(buf[:], &used, "holes", pb.holes[:])
	int_line(buf[:], &used, "hole_len", pb.hole_len[:])
	corner_vertex_line(buf[:], &used, pb.vid[:], 10)

	draw_text_lines(rect, buf[:], used)
}

symbols_line :: proc(buf: []u8, used: ^int, pb: ^vis.Playback) {
	append_text(buf, used, "symbols ")
	for i in 0 ..< min(len(pb.symbols), 96) {
		c := pb.symbols[i]
		append_byte(buf, used, c == 0 ? u8('?') : c)
	}
	append_byte(buf, used, '\n')
}

int_line :: proc(buf: []u8, used: ^int, label: string, values: []int) {
	append_text(buf, used, label)
	append_byte(buf, used, '[')
	count := 0
	for v in values {
		if v < 0 {
			continue
		}
		if count > 0 {
			append_text(buf, used, ", ")
		}
		append_int(buf, used, v)
		count += 1
		if count >= 16 {
			append_text(buf, used, ", ...")
			break
		}
	}
	append_byte(buf, used, ']')
	append_byte(buf, used, '\n')
}

int_pairs_line :: proc(buf: []u8, used: ^int, label: string, values: []int, limit: int) {
	append_text(buf, used, label)
	append_byte(buf, used, ' ')
	count := 0
	for v, i in values {
		if v < 0 {
			continue
		}
		if count > 0 {
			append_text(buf, used, "  ")
		}
		append_int(buf, used, i)
		append_byte(buf, used, ':')
		append_int(buf, used, v)
		count += 1
		if count >= limit {
			break
		}
	}
	if count == 0 {
		append_byte(buf, used, '-')
	}
	append_byte(buf, used, '\n')
}

corner_vertex_line :: proc(buf: []u8, used: ^int, values: []int, limit: int) {
	append_text(buf, used, "VID ")
	count := 0
	for v, corner in values {
		if v < 0 {
			continue
		}
		if count > 0 {
			append_text(buf, used, "  ")
		}
		append_int(buf, used, corner)
		append_text(buf, used, "->")
		append_int(buf, used, v)
		count += 1
		if count >= limit {
			break
		}
	}
	if count == 0 {
		append_byte(buf, used, '-')
	}
	append_byte(buf, used, '\n')
}

append_line :: proc(buf: []u8, used: ^int, text: string) {
	append_text(buf, used, text)
	append_text(buf, used, "\n")
}

append_fmt_line :: proc(buf: []u8, used: ^int, format: string, args: ..any) {
	tmp: [PATH_CAP]u8
	append_line(buf, used, fmt.bprintf(tmp[:], format, args))
}

draw_text_lines :: proc(rect: rl.Rectangle, buf: []u8, used: int) {
	if used <= 0 || used > len(buf) || rect.width <= 1 || rect.height <= 1 {
		return
	}
	rl.BeginScissorMode(i32(rect.x), i32(rect.y), i32(rect.width), i32(rect.height))
	defer rl.EndScissorMode()

	font := rl.GetFontDefault()
	y := rect.y
	start := 0
	max_lines := int(rect.height / TABLE_FONT_SIZE) + 1
	line := 0
	for i in 0 ..< used {
		if buf[i] != '\n' {
			continue
		}
		buf[i] = 0
		if line < max_lines && start < i {
			rl.DrawTextEx(font, cstring(&buf[start]), {rect.x + 2, y}, TABLE_FONT_SIZE, 1, rl.Color{205, 215, 230, 255})
			y += TABLE_FONT_SIZE
		}
		line += 1
		start = i + 1
	}
	if line < max_lines && start < used {
		rl.DrawTextEx(font, cstring(&buf[start]), {rect.x + 2, y}, TABLE_FONT_SIZE, 1, rl.Color{205, 215, 230, 255})
	}
}
