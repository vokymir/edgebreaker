package main

import vis "../"
import ebk "../../ebk"

import "core:c"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

TITLE_H :: 34
EVENT_ROW_H :: LIST_ROW_H
STACK_CELL_H :: 34
PANEL_BG :: rl.Color{24, 30, 42, 245}
TITLE_BG :: rl.Color{38, 48, 66, 255}
BORDER_COLOR :: rl.Color{70, 86, 110, 255}
ROW_TEXT_COLOR :: rl.Color{205, 215, 230, 255}
CELL_BG :: rl.Color{248, 248, 245, 255}
CELL_ACTIVE_BG :: rl.Color{250, 214, 236, 255}
CELL_BORDER :: rl.Color{90, 96, 108, 255}
CELL_TEXT :: rl.Color{28, 30, 34, 255}
HISTORY_ACTIVE_BG :: rl.Color{255, 224, 96, 255}
GRIP_COLOR :: rl.Color{132, 154, 184, 255}
PHASE_INIT_COLOR :: rl.Color{120, 132, 150, 255}
PHASE_MARKING_COLOR :: rl.Color{96, 140, 186, 255}
PHASE_CONNECTIVITY_COLOR :: rl.Color{226, 154, 60, 255}
PHASE_GEOMETRY_COLOR :: rl.Color{78, 176, 118, 255}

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
	clamp_panel(app, &app.tables)
	clamp_panel(app, &app.events)
	for &window in app.alg_windows {
		clamp_panel(app, &window.panel)
	}
}

/*
Tiling used when a table window is first opened. The viewport is split into a
wide left column (symbols + algorithm-specific table + holes) and a narrow right
rail (connectivity stack + components), so the default layout never overlaps and
still leaves the mesh visible through the gaps.
*/
default_alg_window_rect :: proc(app: ^App, name: string) -> rl.Rectangle {
	vp := app.viewport.rect
	pad := f32(12)
	gap := f32(10)
	inner_x := vp.x + pad
	inner_y := vp.y + pad
	inner_w := max(vp.width - 2 * pad, 240)
	inner_h := max(vp.height - 2 * pad, 220)

	right_w := clamp(inner_w * 0.30, 190, 260)
	left_w := max(inner_w - right_w - gap, 220)
	right_x := inner_x + inner_w - right_w

	symbols_h := clamp(inner_h * 0.16, 96, 130)
	main_h := clamp(inner_h * 0.34, 150, 230)
	stack_h := clamp(inner_h * 0.42, 180, 300)
	components_h := clamp(inner_h * 0.26, 130, 190)

	main_y := inner_y + symbols_h + gap
	lower_y := main_y + main_h + gap
	lower_h := max(inner_h - (symbols_h + 2 * gap + main_h), 120)

	switch name {
	case ebk.TABLE_SYMBOLS:
		return {inner_x, inner_y, left_w, symbols_h}
	case ebk.TABLE_STACK:
		return {right_x, inner_y, right_w, stack_h}
	case ebk.TABLE_TOPOLOGY, ebk.TABLE_GLUES, ebk.TABLE_HANDLE_S:
		return {inner_x, main_y, left_w, main_h}
	case ebk.TABLE_COMPONENTS:
		return {right_x, inner_y + stack_h + gap, right_w, components_h}
	case ebk.TABLE_HOLES:
		return {inner_x, lower_y, left_w, min(lower_h, 190)}
	}
	return {inner_x, inner_y, left_w, main_h}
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
	rect := default_alg_window_rect(app, name)
	init_panel(&window.panel, owned, rect.x, rect.y, rect.width, rect.height)
	// New table windows stay closed; the "Replayed tables" manager is the
	// entry point that opens the curated tables the user wants to inspect.
	window.panel.open = false
	return window
}

sync_alg_windows :: proc(app: ^App) {
	for &table in app.playback_state.tables {
		if vis.visible_table_name(app.playback_state.mode, table.name) {
			_ = ensure_alg_window(app, table.name)
		}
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

panel_grip_rect :: proc(p: ^Panel) -> rl.Rectangle {
	return {p.rect.x + p.rect.width - 20, p.rect.y + p.rect.height - 20, 18, 18}
}

// Visible resize affordance in the bottom-right corner. It is drawn after the
// panel content so wide tables cannot hide it.
draw_panel_grip :: proc(p: ^Panel) {
	if p == nil || !p.open || p.minimized {
		return
	}
	rect := panel_grip_rect(p)
	rl.DrawRectangleRec(rect, TITLE_BG)
	rl.DrawRectangleLinesEx(rect, 1, BORDER_COLOR)
	for i in 0 ..< 3 {
		inset := f32(5 + i * 4)
		rl.DrawLineEx(
			{rect.x + inset, rect.y + rect.height - 4},
			{rect.x + rect.width - 4, rect.y + inset},
			1,
			GRIP_COLOR,
		)
	}
}

// Draws a movable, resizable, minimizable in-window panel.
draw_panel :: proc(app: ^App, p: ^Panel, min_w, min_h: f32) -> bool {
	if p == nil || !p.open {
		return false
	}
	clamp_panel(app, p)

	mouse := rl.GetMousePosition()
	close_rect := rl.Rectangle{p.rect.x + p.rect.width - 33, p.rect.y + 5, 28, 24}
	min_rect := rl.Rectangle{p.rect.x + p.rect.width - 65, p.rect.y + 5, 28, 24}
	title_rect := rl.Rectangle{p.rect.x + 6, p.rect.y + 5, max(p.rect.width - 74, 1), TITLE_H - 10}
	grip_rect := panel_grip_rect(p)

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
	gui_label({p.rect.x + 8, p.rect.y + 6, p.rect.width - 80, TITLE_H - 10}, p.title)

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
	draw_panel_grip(&app.viewport)
	if draw_panel(app, &app.playback, 280, 164) {
		draw_playback_content(app, panel_content(&app.playback))
	}
	draw_panel_grip(&app.playback)
	if draw_panel(app, &app.tables, 280, 180) {
		draw_tables_content(app, panel_content(&app.tables))
	}
	draw_panel_grip(&app.tables)
	if app.dev_mode && draw_panel(app, &app.events, 280, 180) {
		draw_events_content(app, panel_content(&app.events))
	}
	draw_panel_grip(&app.events)
	for &window in app.alg_windows {
		if !window.panel.open ||
		   vis.find_table(&app.playback_state, window.name) == nil ||
		   !vis.visible_table_name(app.playback_state.mode, window.name) {
			continue
		}
		if draw_panel(app, &window.panel, 240, 160) {
			draw_alg_window_content(app, &window, panel_content(&window.panel))
		}
		draw_panel_grip(&window.panel)
	}
	draw_status(app, 8, f32(app.win_height) - 24, f32(app.win_width) - 16)
}

draw_menu :: proc(app: ^App) {
	w := f32(app.win_width)
	rl.GuiPanel({0, 0, w, MENU_H}, "")
	x := f32(8)
	if rl.GuiButton({x, 6, 70, 28}, "Run") {
		app.screen = .SETTINGS
		return
	}
	x += 78
	menu_toggle(app, "Viewport", &app.viewport, &x)
	menu_toggle(app, "Playback", &app.playback, &x)
	if app.dev_mode {
		menu_toggle(app, "Events", &app.events, &x)
	}
	menu_toggle(app, "Tables", &app.tables, &x)

	button_buf: [160]u8
	colors_text := "Colors: off" if !app.op_colors else "Colors: on"
	if rl.GuiButton({x, 6, 132, 28}, cstr(colors_text, button_buf[:])) {
		app.op_colors = !app.op_colors
	}
	x += 140
	camera_text := "Cam: orbit" if app.camera.mode == .ORBIT else "Cam: fly"
	if rl.GuiButton({x, 6, 120, 28}, cstr(camera_text, button_buf[:])) {
		toggle_camera_mode(&app.camera)
	}
	x += 128
	if rl.GuiButton({x, 6, 50, 28}, "Fit") {
		frame_camera(&app.camera, current_result_mesh(app), viewport_aspect(app))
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
	if rl.GuiButton({x^, 6, 128, 28}, to_cstr(buf[:])) {
		panel.open = !panel.open
		if panel.open {
			panel.minimized = false
			panel.rect.height = panel.full_h
		}
	}
	x^ += 134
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
	draw_phase_timeline(app, pb, {rect.x + 8, y, rect.width - 16, 20}, len(log.events))
	y += 24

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

/*
Phase bar: setup/connectivity/geometry as one contiguous strip. Segment widths
follow event counts, and the current cursor gets a bright marker so scrubbing
stays readable without the developer event log.
*/
draw_phase_timeline :: proc(app: ^App, pb: ^vis.Playback, rect: rl.Rectangle, total: int) {
	if total <= 0 || rect.width <= 0 || rect.height <= 0 {
		return
	}
	rl.DrawRectangleRec(rect, PHASE_INIT_COLOR)
	font := ui_font(app)
	text_buf: [32]u8
	for segment in pb.phase_segments {
		if segment.count <= 0 {
			continue
		}
		x := rect.x + rect.width * f32(segment.start) / f32(total)
		w := rect.width * f32(segment.count) / f32(total)
		color := phase_color(segment.phase)
		rl.DrawRectangleRec({x, rect.y, max(w, 1), rect.height}, color)

		label := phase_name(segment.phase)
		label_cstr := cstr(label, text_buf[:])
		label_w := rl.MeasureTextEx(font, label_cstr, UI_SMALL_TEXT_SIZE, 0).x
		if w > label_w + 8 {
			text_x := x + (w - label_w) / 2
			rl.DrawTextEx(font, label_cstr, {text_x, rect.y + 1}, UI_SMALL_TEXT_SIZE, 0, rl.WHITE)
		}
	}
	rl.DrawRectangleLinesEx(rect, 1, BORDER_COLOR)
	if pb.cursor >= 0 {
		cursor_x := rect.x + rect.width * f32(min(pb.cursor + 1, total)) / f32(total)
		rl.DrawRectangleRec({cursor_x - 1, rect.y - 2, 2, rect.height + 4}, rl.Color{255, 255, 255, 255})
	}
}

phase_color :: proc(phase: ebk.Trace_Phase) -> rl.Color {
	switch phase {
	case .MARKING:
		return PHASE_MARKING_COLOR
	case .CONNECTIVITY:
		return PHASE_CONNECTIVITY_COLOR
	case .GEOMETRY:
		return PHASE_GEOMETRY_COLOR
	case .NONE:
		return PHASE_INIT_COLOR
	}
	return PHASE_INIT_COLOR
}

phase_name :: proc(phase: ebk.Trace_Phase) -> string {
	switch phase {
	case .MARKING:
		return "marking"
	case .CONNECTIVITY:
		return "connectivity"
	case .GEOMETRY:
		return "geometry"
	case .NONE:
		return "initial"
	}
	return "initial"
}

/*
Manager for the per-table floating windows. It stays a normal floating panel so
it can be moved aside; the actual table values are always rendered in their own
windows, never inside this list.
*/
draw_tables_content :: proc(app: ^App, rect: rl.Rectangle) {
	pb := &app.playback_state
	buf: [160]u8
	y := rect.y + 2
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "%s   %s", ebk.trace_mode_name(pb.mode), ebk.trace_phase_name(pb.phase)))
	y += 22

	visible_count := 0
	for table in pb.tables {
		if vis.visible_table_name(pb.mode, table.name) {
			visible_count += 1
		}
	}
	if visible_count > 0 {
		if rl.GuiButton({rect.x, y, 92, 26}, "Show all") {
			for &table in pb.tables {
				if !vis.visible_table_name(pb.mode, table.name) {
					continue
				}
				window := ensure_alg_window(app, table.name)
				window.panel.open = true
				window.panel.minimized = false
				window.panel.rect.height = window.panel.full_h
			}
		}
		if rl.GuiButton({rect.x + 100, y, 92, 26}, "Hide all") {
			for &table in pb.tables {
				if !vis.visible_table_name(pb.mode, table.name) {
					continue
				}
				window := ensure_alg_window(app, table.name)
				window.panel.open = false
			}
		}
		y += 32
	} else {
		y += 8
	}

	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, 24)}
	if visible_count == 0 {
		gui_label({list_rect.x + 4, list_rect.y + 2, list_rect.width - 8, 20}, "(no curated tables yet)")
		return
	}

	layout := list_layout(list_rect, visible_count, LIST_ROW_H, &app.table_scroll, &app.table_scrolling)
	font := ui_font(app)
	row_text: [PATH_CAP]u8
	visible_row := 0
	for &table in pb.tables {
		if !vis.visible_table_name(pb.mode, table.name) {
			continue
		}
		if visible_row >= layout.scroll + layout.visible {
			break
		}
		if visible_row >= layout.scroll {
			display_row := visible_row - layout.scroll
			row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(display_row) * LIST_ROW_H, layout.rect.width, LIST_ROW_H}
			window := ensure_alg_window(app, table.name)
			checked := window.panel.open
			if rl.GuiCheckBox({row_rect.x, row_rect.y + 4, 22, 22}, "", &checked) {
				window.panel.open = checked
				if checked {
					window.panel.minimized = false
					window.panel.rect.height = window.panel.full_h
				}
			}
			_ = fmt.bprintf(
				row_text[:],
				"%s   %s   %d values",
				table.name,
				table.is_dynamic ? "dynamic" : "fixed",
				len(table.values),
			)
			rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 30, row_rect.y + 2}, UI_TEXT_SIZE, 0, ROW_TEXT_COLOR)
		}
		visible_row += 1
	}
	draw_vscrollbar(layout, visible_count)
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
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, UI_TEXT_SIZE, 0, rl.Color{205, 215, 230, 255})
	}
	rl.EndScissorMode()

	draw_vscrollbar(layout, len(log.events))
	if app.event_focus {
		rl.DrawRectangleLinesEx(list_rect, 1, rl.Color{96, 154, 236, 255})
	}
}

draw_alg_window_content :: proc(app: ^App, window: ^Alg_Window, rect: rl.Rectangle) {
	table := vis.find_table(&app.playback_state, window.name)
	if table == nil {
		return
	}

	switch window.name {
	case ebk.TABLE_SYMBOLS:
		draw_symbol_history(app, rect)
	case ebk.TABLE_STACK:
		draw_stack_cells(app, window, table, rect)
	case:
		draw_table_rows(app, window, table, rect)
	}
}

/*
The symbol table is deliberately not a list of (index, value) rows. It is one
CLERS history string, so the sequence reads like the algorithm does.
*/
draw_symbol_history :: proc(app: ^App, rect: rl.Rectangle) {
	pb := &app.playback_state
	decoding := pb.mode == .DECOMPRESS
	symbols: []u8
	symbol_count := 0
	if decoding {
		symbols = vis.remaining_symbols(pb)
		symbol_count = len(symbols)
	} else {
		symbols = pb.symbol_text[:]
		symbol_count = len(symbols)
	}
	buf: [96]u8
	y := rect.y + 2
	if decoding {
		gui_label(
			{rect.x, y, rect.width, 20},
			fmt.bprintf(buf[:], "CLERS remaining   %d / %d", symbol_count, pb.symbol_total),
		)
	} else {
		gui_label(
			{rect.x, y, rect.width, 20},
			fmt.bprintf(buf[:], "CLERS history   %d symbols", symbol_count),
		)
	}
	y += 26

	content := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, 18)}
	if symbol_count == 0 {
		message := "(all symbols consumed)" if decoding else "(no symbols yet)"
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, message)
		return
	}

	font := ui_font(app)
	size := f32(UI_TEXT_SIZE)
	line_h := size + 6
	char_w := max(rl.MeasureTextEx(font, "C", size, 1).x, 1)
	per_line := max(int(content.width / char_w), 1)
	total_lines := (symbol_count + per_line - 1) / per_line
	visible_lines := max(int(content.height / line_h), 1)
	first_line := max(total_lines - visible_lines, 0)

	rl.BeginScissorMode(i32(content.x), i32(content.y), i32(content.width), i32(content.height))
	defer rl.EndScissorMode()

	row_text: [2]u8
	for line in first_line ..< total_lines {
		start := line * per_line
		end := min(start + per_line, symbol_count)
		line_y := content.y + f32(line - first_line) * line_h
		for i in start ..< end {
			// Compression grows a history and highlights the newest symbol.
			// Decoding removes symbols, so there is nothing to highlight.
			active := !decoding && i == symbol_count - 1
			x := content.x + f32(i - start) * char_w
			if active {
				rl.DrawRectangleRec({x - 1, line_y - 2, char_w + 2, line_h}, HISTORY_ACTIVE_BG)
			}
			row_text[0] = symbols[i]
			row_text[1] = 0
			color := CELL_TEXT if active else ROW_TEXT_COLOR
			rl.DrawTextEx(font, to_cstr(row_text[:]), {x, line_y}, size, 1, color)
		}
	}
}

/*
The stack is shown as vertical cells, newest cell first, matching the diagram
where the active gate is at the top of a stack drawn on the right.
*/
draw_stack_cells :: proc(app: ^App, window: ^Alg_Window, table: ^vis.Alg_Table, rect: rl.Rectangle) {
	buf: [96]u8
	y := rect.y + 2
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "STACK   %d cells", len(table.values)))
	y += 26

	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, 20)}
	if len(table.values) == 0 {
		gui_label({list_rect.x + 4, list_rect.y + 2, list_rect.width - 8, 20}, "(empty)")
		return
	}

	layout := list_layout(list_rect, len(table.values), STACK_CELL_H, &window.scroll, &window.scrolling)
	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	defer rl.EndScissorMode()

	font := ui_font(app)
	cell_buf: [64]u8
	idx_text: [32]u8
	idx_cstr: [32]u8
	for row in 0 ..< layout.visible {
		index := len(table.values) - 1 - (layout.scroll + row)
		if index < 0 {
			break
		}
		cell := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * STACK_CELL_H, layout.rect.width, STACK_CELL_H - 3}
		active := index == table.last_index
		rl.DrawRectangleRec(cell, active ? CELL_ACTIVE_BG : CELL_BG)
		rl.DrawRectangleLinesEx(cell, 1, CELL_BORDER)
		_ = fmt.bprintf(cell_buf[:], "%d", table.values[index])
		rl.DrawTextEx(font, to_cstr(cell_buf[:]), {cell.x + 10, cell.y + 4}, UI_TEXT_SIZE, 1, CELL_TEXT)
		_ = fmt.bprintf(idx_text[:], "[%d]", index)
		rl.DrawTextEx(font, cstr(buffer_string(idx_text[:]), idx_cstr[:]), {cell.x + cell.width - 54, cell.y + 5}, UI_SMALL_TEXT_SIZE, 1, rl.Color{110, 116, 126, 255})
	}
	draw_vscrollbar(layout, len(table.values))
}

draw_table_rows :: proc(app: ^App, window: ^Alg_Window, table: ^vis.Alg_Table, rect: rl.Rectangle) {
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

	layout := list_layout(list_rect, len(table.values), LIST_ROW_H, &window.scroll, &window.scrolling)
	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	font := ui_font(app)
	row_text: [128]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= len(table.values) {
			break
		}
		row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * LIST_ROW_H, layout.rect.width, LIST_ROW_H}
		if index == table.last_index {
			rl.DrawRectangleRec(row_rect, rl.Color{62, 84, 118, 255})
		} else if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{28, 35, 48, 255})
		}
		_ = fmt.bprintf(row_text[:], "%6d   %d", index, table.values[index])
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, UI_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	}
	rl.EndScissorMode()
	draw_vscrollbar(layout, len(table.values))
}
