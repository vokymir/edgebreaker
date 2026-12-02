package main

import vis "../"
import ebk "../../ebk"

import "core:c"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

TITLE_H :: 28
EVENT_ROW_H :: LIST_ROW_H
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
	for &window in app.alg_windows {
		clamp_panel(app, &window.panel)
	}
}

ensure_alg_window :: proc(app: ^App, name: string) -> ^Alg_Window {
	for &window in app.alg_windows {
		if window.name == name {
			return &window
		}
	}
	owned := strings.clone(name, context.allocator) or_else ""
	index := len(app.alg_windows)
	append(&app.alg_windows, Alg_Window{})
	window := &app.alg_windows[index]
	window.name = owned
	x := 150 + f32((index % 6) * 26)
	y := 120 + f32((index % 6) * 26)
	init_panel(&window.panel, owned, x, y, 300, 220)
	// Tables start closed; the manager panel is the entry point so a trace does
	// not immediately bury the viewport under a dozen windows.
	window.panel.open = false
	return window
}

sync_alg_windows :: proc(app: ^App) {
	for &table in app.playback_state.tables {
		_ = ensure_alg_window(app, table.name)
	}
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
	sync_alg_windows(app)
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
	for &window in app.alg_windows {
		if !window.panel.open || vis.find_table(&app.playback_state, window.name) == nil {
			continue
		}
		if draw_panel(app, &window.panel, 240, 160) {
			draw_alg_window_content(app, &window, panel_content(&window.panel))
		}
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
	if len(log.events) == 0 {
		rl.GuiLabel({rect.x + 8, rect.y + 8, rect.width - 16, 24}, "(empty trace)")
		return
	}

	// The list is virtualized: only visible rows are formatted, so a trace of
	// any size stays reachable and the scrollbar always has the right range.
	cursor := app.playback_state.cursor
	if cursor != app.event_cursor_seen {
		visible := max(int(rect.height / EVENT_ROW_H), 1)
		if cursor >= 0 {
			if cursor < int(app.event_scroll) {
				app.event_scroll = c.int(cursor)
			} else if cursor >= int(app.event_scroll) + visible {
				app.event_scroll = c.int(cursor - visible + 1)
			}
		}
		app.event_cursor_seen = cursor
	}

	layout := list_layout(rect, len(log.events), EVENT_ROW_H, &app.event_scroll, &app.event_scrolling)
	mouse := rl.GetMousePosition()
	if layout.clicked >= 0 {
		app.event_focus = true
		app.playback_state.playing = false
		if layout.clicked != cursor {
			vis.seek_playback(&app.playback_state, log, layout.clicked)
		}
		cursor = app.playback_state.cursor
	} else if rl.IsMouseButtonPressed(.LEFT) && !rl.CheckCollisionPointRec(mouse, app.events.rect) {
		app.event_focus = false
	}

	list_rect := layout.rect
	rl.BeginScissorMode(i32(list_rect.x), i32(list_rect.y), i32(list_rect.width), i32(list_rect.height))
	font := ui_font(app)
	row_text: [768]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= len(log.events) {
			break
		}
		row_rect := rl.Rectangle{list_rect.x, list_rect.y + f32(row) * EVENT_ROW_H, list_rect.width, EVENT_ROW_H}
		switch {
		case index == cursor:
			rl.DrawRectangleRec(row_rect, rl.Color{62, 84, 118, 255})
		case row % 2 == 1:
			rl.DrawRectangleRec(row_rect, rl.Color{28, 35, 48, 255})
		}
		ev := log.events[index]
		_ = fmt.bprintf(row_text[:], "%5d  %s", ev.line, ebk.trace_format(ev))
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, 14, 0, rl.Color{205, 215, 230, 255})
	}
	rl.EndScissorMode()

	draw_vscrollbar(layout, len(log.events))
	if app.event_focus {
		rl.DrawRectangleLinesEx(list_rect, 1, rl.Color{96, 154, 236, 255})
	}
}

draw_tables_content :: proc(app: ^App, rect: rl.Rectangle) {
	pb := &app.playback_state
	log := current_log(app)

	buf: [512]u8
	y := rect.y + 2
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "mode %s   phase %s", ebk.trace_mode_name(pb.mode), ebk.trace_phase_name(pb.phase)))
	y += 19
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "event: %s", string(pb.status[:pb.status_len])))
	y += 19
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:],
		"step %d   tri %d   vertex %d   symbol %c",
		pb.current_step,
		pb.current_triangle,
		pb.current_vertex,
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
	))
	y += 24

	if len(pb.tables) > 0 {
		if rl.GuiButton({rect.x, y, 76, 22}, "Show all") {
			for &table in pb.tables {
				window := ensure_alg_window(app, table.name)
				window.panel.open = true
			}
		}
		if rl.GuiButton({rect.x + 82, y, 76, 22}, "Hide all") {
			for &table in pb.tables {
				window := ensure_alg_window(app, table.name)
				window.panel.open = false
			}
		}
		y += 28
	}

	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, 24)}
	if len(pb.tables) == 0 {
		gui_label({list_rect.x + 4, list_rect.y + 2, list_rect.width - 8, 20}, "(no tables yet)")
		return
	}

	layout := list_layout(list_rect, len(pb.tables), 24, &app.table_scroll, &app.table_scrolling)
	row_text: [PATH_CAP]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= len(pb.tables) {
			break
		}
		table := &pb.tables[index]
		window := ensure_alg_window(app, table.name)
		row_rect := rl.Rectangle{list_rect.x, list_rect.y + f32(row) * 24, layout.rect.width, 24}
		checked := window.panel.open
		if rl.GuiCheckBox({row_rect.x, row_rect.y + 2, 20, 20}, "", &checked) {
			window.panel.open = checked
		} else if window.panel.open != checked {
			window.panel.open = checked
		}
		_ = fmt.bprintf(row_text[:], "%s   %s   %d values",
			table.name,
			table.is_dynamic ? "dynamic" : "fixed",
			len(table.values),
		)
		gui_label({row_rect.x + 28, row_rect.y + 2, row_rect.width - 32, 20}, buffer_string(row_text[:]))
	}
	draw_vscrollbar(layout, len(pb.tables))
}

draw_alg_window_content :: proc(app: ^App, window: ^Alg_Window, rect: rl.Rectangle) {
	table := vis.find_table(&app.playback_state, window.name)
	if table == nil {
		return
	}

	// Separate buffers: a formatted string may alias its buffer, so reusing one
	// here would make the second label overwrite the first.
	kind_buf: [64]u8
	last_buf: [64]u8
	y := rect.y + 2
	kind := table.is_dynamic ? "dynamic" : "fixed"
	last := ""
	if table.last_index >= 0 {
		last = fmt.bprintf(last_buf[:], "last [%d] = %d", table.last_index, table.last_value)
	}
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(kind_buf[:], "%s   %d values", kind, len(table.values)))
	y += 19
	if last != "" {
		gui_label({rect.x, y, rect.width, 20}, last)
	}
	y += 24

	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, 20)}
	if len(table.values) == 0 {
		gui_label({list_rect.x + 4, list_rect.y + 2, list_rect.width - 8, 20}, "(empty)")
		return
	}

	layout := list_layout(list_rect, len(table.values), 20, &window.scroll, &window.scrolling)
	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	font := ui_font(app)
	row_text: [128]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= len(table.values) {
			break
		}
		row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * 20, layout.rect.width, 20}
		if index == table.last_index {
			rl.DrawRectangleRec(row_rect, rl.Color{62, 84, 118, 255})
		} else if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{28, 35, 48, 255})
		}
		_ = fmt.bprintf(row_text[:], "%6d   %d", index, table.values[index])
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 2}, 14, 0, rl.Color{205, 215, 230, 255})
	}
	rl.EndScissorMode()
	draw_vscrollbar(layout, len(table.values))
}
