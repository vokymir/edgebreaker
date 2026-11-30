package visualizer

import eb "../../edgebreaker"

import "core:c"
import "core:fmt"
import "core:math"
import rl "vendor:raylib"

EVENT_ROW_HEIGHT :: 22
TABLE_FONT_SIZE :: 14

/*
The VIS screen is deliberately a live replay of an offline log. The left side
shows the mesh with the current triangle/vertex highlighted; the right side
shows the playback controls, the event stream and replayed table state.
*/
draw_vis :: proc(app: ^App) {
	w := f32(app.win_width)
	h := f32(app.win_height)

	rl.GuiLabel({20, 14, 500, 30}, "Edgebreaker Visualizer - Trace Replay")
	if rl.GuiButton({w - 220, 12, 100, 30}, "Settings") {
		app.screen = .SETTINGS
		refresh_browser(app)
		return
	}
	if rl.IsKeyPressed(.ESCAPE) {
		app.screen = .SETTINGS
		return
	}

	active := c.int(max(app.result_index, 0))
	chosen := rl.GuiComboBox(
		{w - 400, 12, 170, 30},
		"COMPRESSION;WRAP & ZIP;SPIRALE REVERSI",
		&active,
	)
	if chosen >= 0 && int(chosen) != app.result_index {
		select_result(app, int(chosen))
	}

	if !app.has_results {
		rl.GuiLabel({20, 60, w - 40, 28}, "No trace available. Return to Settings and run the algorithms first.")
		draw_status(app, 20, h - 26, w - 40)
		return
	}

	mesh_rect := rl.Rectangle{18, 56, max(w * 0.61, 320), h - 96}
	side_x := mesh_rect.x + mesh_rect.width + 14
	side_width := max(w - side_x - 18, 260)
	side_rect := rl.Rectangle{side_x, 56, side_width, h - 96}

	draw_mesh_at(app, mesh_rect)
	draw_playback_panel(app, side_rect)
	draw_event_panel(app, side_rect)
	draw_table_panel(app, side_rect)
	draw_status(app, 20, h - 28, w - 40)
}

draw_mesh_at :: proc(app: ^App, rect: rl.Rectangle) {
	r := current_result(app)
	if r == nil {
		rl.DrawRectangleRec(rect, BACK_COLOR)
		rl.DrawTextEx(rl.GetFontDefault(), "No mesh", {rect.x + 16, rect.y + 16}, 16, 1, rl.WHITE)
		return
	}

	update_orbit(&app.orbit, rect, !app.path_edit && !app.output_edit)
	draw_mesh(&r.mesh, &app.playback, app.orbit, rect)
}

draw_playback_panel :: proc(app: ^App, side: rl.Rectangle) {
	panel := rl.Rectangle{side.x, side.y, side.width, 108}
	rl.GuiPanel(panel, "Playback")
	pb := &app.playback
	log := current_log(app)

	x := panel.x + 12
	y := panel.y + 30
	button_w := (panel.width - 24 - 16) / 5

	if rl.GuiButton({x, y, button_w, 28}, "Reset") {
		reset_playback(pb, log)
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, "<<") {
		pb.playing = false
		if pb.cursor > 0 {
			seek_playback(pb, log, pb.cursor - 1)
		}
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, pb.playing ? "Pause" : "Play") {
		pb.playing = !pb.playing
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, ">>") {
		pb.playing = false
		advance_playback(pb, log)
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 28}, "End") {
		pb.playing = false
		seek_playback(pb, log, len(log.events) - 1)
	}

	y += 36
	progress := f32(pb.cursor + 1)
	progress_max := f32(max(len(log.events), 1))
	progress_buf: [64]u8
	if rl.GuiSlider(
		{panel.x + 12, y, panel.width - 24, 20},
		"step",
		cstr(fmt.tprintf("%d/%d", max(pb.cursor + 1, 0), len(log.events)), progress_buf[:]),
		&progress,
		1,
		progress_max,
	) != 0 {
		pb.playing = false
		seek_playback(pb, log, int(progress) - 1)
	}

	y += 26
	speed := pb.speed
	speed_buf: [64]u8
	if rl.GuiSliderBar(
		{panel.x + 12, y, panel.width - 24, 18},
		"slow",
		cstr(fmt.tprintf("x%g", speed), speed_buf[:]),
		&speed,
		1,
		60,
	) != 0 {
		pb.speed = clamp(speed, 1, 60)
	}
}

draw_event_panel :: proc(app: ^App, side: rl.Rectangle) {
	y := side.y + 114
	panel_h := max((side.height - 114) * 0.55, 160)
	panel := rl.Rectangle{side.x, y, side.width, panel_h}
	rl.GuiPanel(panel, "Event log")

	list_rect := rl.Rectangle{panel.x + 10, panel.y + 30, panel.width - 20, panel.height - 40}
	log := current_log(app)
	build_event_text(app, log)

	app.event_active = c.int(clamp(app.playback.cursor, 0, max(len(log.events) - 1, 0)))
	rows := max(int(list_rect.height / EVENT_ROW_HEIGHT) - 1, 1)
	if app.event_scroll > app.event_active {
		app.event_scroll = app.event_active
	} else if app.event_active >= app.event_scroll + c.int(rows) {
		app.event_scroll = app.event_active - c.int(rows) + 1
	}
	if app.event_scroll < 0 {
		app.event_scroll = 0
	}

	selection := rl.GuiListView(
		list_rect,
		to_cstr(app.event_text[:]),
		&app.event_scroll,
		&app.event_active,
	)

	// GuiListView may clamp or normalize `active` while drawing. Only treat a
	// selection as a real seek when the user actually clicked inside the list.
	mouse := rl.GetMousePosition()
	clicked := rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, list_rect)
	if clicked && selection >= 0 && int(selection) < len(log.events) {
		target := int(selection)
		if target != app.playback.cursor {
			app.playback.playing = false
			seek_playback(&app.playback, log, target)
		}
	}
	app.event_active = c.int(clamp(app.playback.cursor, 0, max(len(log.events) - 1, 0)))
}

build_event_text :: proc(app: ^App, log: eb.Trace_Log) {
	app.event_text_len = 0
	app.event_text[0] = 0
	if len(log.events) == 0 {
		append_text(app.event_text[:], &app.event_text_len, "(empty trace)")
		return
	}

	for ev in log.events {
		if app.event_text_len >= len(app.event_text) - 128 {
			append_text(app.event_text[:], &app.event_text_len, ";... truncated ...")
			break
		}
		append_text(app.event_text[:], &app.event_text_len, fmt.tprintf("%4d  %s;", ev.line, eb.trace_format(ev)))
	}
}

draw_table_panel :: proc(app: ^App, side: rl.Rectangle) {
	y := side.y + 114 + max((side.height - 114) * 0.55, 160) + 10
	if y >= side.y + side.height - 24 {
		return
	}
	panel := rl.Rectangle{side.x, y, side.width, side.y + side.height - y}
	rl.GuiPanel(panel, "Replayed tables")

	pb := &app.playback
	r := current_result(app)
	source := ""
	if r != nil {
		source = r.log.source
	}

	buf: [8192]u8
	used := 0
	append_line(buf[:], &used, fmt.tprintf("mode %s   phase %s", eb.trace_mode_name(pb.mode), eb.trace_phase_name(pb.phase)))
	append_line(buf[:], &used, fmt.tprintf("source %s", source))
	append_line(buf[:], &used, fmt.tprintf("event: %s", string(pb.status[:pb.status_len])))
	append_line(buf[:], &used, symbols_line(pb))
	append_line(buf[:], &used, fmt.tprintf(
		"step=%d  tri=%d  vertex=%d  corner=%d  symbol=%c",
		pb.current_step,
		pb.current_triangle,
		pb.current_vertex,
		pb.current_corner,
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
	))
	append_line(buf[:], &used, "")
	append_line(buf[:], &used, int_pairs_line("tri<-step", pb.step_of_tri[:], 10))
	append_line(buf[:], &used, int_pairs_line("step<-tri", pb.tri_of_step[:], 10))
	append_line(buf[:], &used, fmt.tprintf(
		"marks: visited=%d hole=%d plain=%d",
		count_marks(pb, 1),
		count_marks(pb, 2),
		count_marks(pb, 0),
	))
	append_line(buf[:], &used, int_line("stack", pb.stack[:]))
	append_line(buf[:], &used, int_line("glues", pb.glues[:]))
	append_line(buf[:], &used, int_line("zips", pb.zips[:]))
	append_line(buf[:], &used, int_line("holes", pb.holes[:]))
	append_line(buf[:], &used, int_line("hole_len", pb.hole_len[:]))
	append_line(buf[:], &used, corner_vertex_line(pb.vid[:], 10))

	text_rect := rl.Rectangle{panel.x + 10, panel.y + 30, panel.width - 20, panel.height - 40}
	draw_text_lines(text_rect, buf[:], used)
}

symbols_line :: proc(pb: ^Playback) -> string {
	buf: [320]u8
	used := 0
	append_text(buf[:], &used, "symbols ")
	for i in 0 ..< min(len(pb.symbols), 96) {
		c := pb.symbols[i]
		append_text(buf[:], &used, fmt.tprintf("%c", c == 0 ? '?' : rune(c)))
	}
	return fmt.tprintf("%s", string(buf[:used]))
}

int_line :: proc(label: string, values: []int) -> string {
	buf: [320]u8
	used := 0
	append_text(buf[:], &used, fmt.tprintf("%s [", label))
	count := 0
	for v in values {
		if v < 0 {
			continue
		}
		if count > 0 {
			append_text(buf[:], &used, ", ")
		}
		append_text(buf[:], &used, fmt.tprintf("%d", v))
		count += 1
		if count >= 16 {
			append_text(buf[:], &used, ", ...")
			break
		}
	}
	append_text(buf[:], &used, "]")
	return fmt.tprintf("%s", string(buf[:used]))
}

int_pairs_line :: proc(label: string, values: []int, limit: int) -> string {
	buf: [320]u8
	used := 0
	append_text(buf[:], &used, fmt.tprintf("%s ", label))
	count := 0
	for v, i in values {
		if v < 0 {
			continue
		}
		if count > 0 {
			append_text(buf[:], &used, "  ")
		}
		append_text(buf[:], &used, fmt.tprintf("%d:%d", i, v))
		count += 1
		if count >= limit {
			break
		}
	}
	if count == 0 {
		append_text(buf[:], &used, "-")
	}
	return fmt.tprintf("%s", string(buf[:used]))
}

corner_vertex_line :: proc(values: []int, limit: int) -> string {
	buf: [320]u8
	used := 0
	append_text(buf[:], &used, "VID ")
	count := 0
	for v, corner in values {
		if v < 0 {
			continue
		}
		if count > 0 {
			append_text(buf[:], &used, "  ")
		}
		append_text(buf[:], &used, fmt.tprintf("%d->%d", corner, v))
		count += 1
		if count >= limit {
			break
		}
	}
	if count == 0 {
		append_text(buf[:], &used, "-")
	}
	return fmt.tprintf("%s", string(buf[:used]))
}

append_line :: proc(buf: []u8, used: ^int, text: string) {
	append_text(buf, used, text)
	append_text(buf, used, "\n")
}

draw_text_lines :: proc(rect: rl.Rectangle, buf: []u8, used: int) {
	if used <= 0 || used > len(buf) {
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
