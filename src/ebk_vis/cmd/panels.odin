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
PANEL_BG :: rl.Color{246, 248, 251, 248}
TITLE_BG :: rl.Color{228, 234, 242, 255}
BORDER_COLOR :: rl.Color{150, 164, 184, 255}
ROW_TEXT_COLOR :: rl.Color{36, 44, 58, 255}
CELL_BG :: rl.Color{255, 255, 252, 255}
CELL_ACTIVE_BG :: rl.Color{255, 235, 170, 255}
CELL_BORDER :: rl.Color{120, 132, 150, 255}
CELL_TEXT :: rl.Color{28, 30, 34, 255}
HISTORY_ACTIVE_BG :: rl.Color{255, 224, 96, 255}
GRIP_COLOR :: rl.Color{110, 130, 158, 255}
PHASE_INIT_COLOR :: rl.Color{176, 184, 196, 255}
PHASE_MARKING_COLOR :: rl.Color{110, 156, 206, 255}
PHASE_CONNECTIVITY_COLOR :: rl.Color{226, 154, 60, 255}
PHASE_GEOMETRY_COLOR :: rl.Color{78, 176, 118, 255}
WINDOW_SAVED_BG :: rl.Color{236, 246, 238, 248}
WINDOW_TEMP_BG :: rl.Color{248, 242, 232, 248}
WINDOW_SAVED_TITLE :: rl.Color{214, 232, 218, 255}
WINDOW_TEMP_TITLE :: rl.Color{238, 228, 208, 255}

init_panel :: proc(p: ^Panel, title: string, x, y, width, height: f32) {
	p^ = {
		title  = title,
		rect   = {x, y, width, height},
		full_h = height,
		open   = true,
	}
}

// Higher z means drawn later and allowed to receive input first.
focus_panel :: proc(app: ^App, p: ^Panel) {
	if app == nil || p == nil {
		return
	}
	app.next_z += 1
	p.z = app.next_z
}

// Topmost open panel under the mouse. Panels that are being dragged or resized
// keep the mouse captured even when the pointer leaves their rectangle.
frontmost_panel :: proc(panels: []^Panel, mouse: rl.Vector2) -> ^Panel {
	best: ^Panel
	for p in panels {
		if p == nil || !p.open || !rl.CheckCollisionPointRec(mouse, p.rect) {
			continue
		}
		if best == nil || p.z > best.z {
			best = p
		}
	}
	return best
}

captured_panel :: proc(panels: []^Panel) -> ^Panel {
	for p in panels {
		if p != nil && (p.dragging || p.resizing) {
			return p
		}
	}
	return nil
}

// Custom controls keep their drag capture outside the panel rectangle, so they
// also have to keep the panel interactive until the mouse button is released.
input_capture_panel :: proc(app: ^App) -> ^Panel {
	if app.step_slider_dragging {
		return &app.playback
	}
	if app.event_scrolling {
		return &app.events
	}
	for &window in app.alg_windows {
		if window.scrolling {
			return &window.panel
		}
	}
	return nil
}

sort_panels_by_z :: proc(panels: []^Panel) {
	for i in 1 ..< len(panels) {
		key := panels[i]
		j := i
		for j > 0 && panels[j - 1].z > key.z {
			panels[j] = panels[j - 1]
			j -= 1
		}
		panels[j] = key
	}
}

clamp_all_panels :: proc(app: ^App) {
	clamp_panel(app, &app.viewport)
	clamp_panel(app, &app.playback)
	clamp_panel(app, &app.events)
	for &window in app.alg_windows {
		clamp_panel(app, &window.panel)
	}
}

/*
Tiling used when a table window is first opened. Compression layout (top to
bottom): Playback, then STACK+VERTICES, then SYMBOLS, then TOPOLOGY+COMPONENTS.
Gaps are uniform and the bottom row aligns with the viewport bottom.
*/
default_alg_window_rect :: proc(app: ^App, name: string) -> rl.Rectangle {
	gap := f32(10)
	left := app.playback.rect.x
	right := f32(app.win_width) - 16
	top := app.playback.rect.y + app.playback.rect.height + gap
	viewport_bottom := app.viewport.rect.y + app.viewport.rect.height
	bottom := viewport_bottom
	if bottom <= top + 220 {
		bottom = f32(app.win_height) - 16
	}
	avail := max(bottom - top, 220)
	inner_w := max(right - left, 220)
	half := (inner_w - gap) / 2

	// Standardized 3-row layout (explicit names so it is easy to tweak).
	row1_h := clamp(avail * 0.34, 150, 240) // STACK / VERTICES
	row2_h := clamp(avail * 0.16, 90, 130)  // SYMBOLS
	row3_y := top + row1_h + gap + row2_h + gap
	row3_h := bottom - row3_y // TOPOLOGY / COMPONENTS
	if row3_h < 90 {
		// Keep windows non-overlapping: shrink symbols first, then top row.
		shrink := 90 - row3_h
		take_symbols := min(shrink, max(row2_h - 80, 0))
		row2_h -= take_symbols
		shrink -= take_symbols
		row1_h = max(row1_h - shrink, 130)
		row3_y = top + row1_h + gap + row2_h + gap
		row3_h = bottom - row3_y
	}
	if row3_h < 80 {
		row3_h = 80
		row3_y = bottom - row3_h
	}

	row1_y := top
	row2_y := top + row1_h + gap
	left_col := rl.Rectangle{left, 0, half, 0}
	right_col := rl.Rectangle{left + half + gap, 0, half, 0}
	_ = left_col
	_ = right_col

	switch name {
	case ebk.TABLE_STACK:
		return {left, row1_y, half, row1_h}
	case ebk.TABLE_VERTICES:
		return {left + half + gap, row1_y, half, row1_h}
	case ebk.TABLE_SYMBOLS:
		return {left, row2_y, inner_w, row2_h}
	case ebk.TABLE_TOPOLOGY:
		return {left, row3_y, half, row3_h}
	case ebk.TABLE_COMPONENTS:
		return {left + half + gap, row3_y, half, row3_h}
	case ebk.TABLE_GLUES, ebk.TABLE_HANDLE_S:
		return {left, row3_y, half, row3_h}
	case ebk.TABLE_HOLES:
		return {left + half + gap, row3_y, half, row3_h}
	}
	return {left, row1_y, inner_w, row1_h}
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
	window.panel.open = true
	focus_panel(app, &window.panel)
	return window
}

window_kind_label :: proc(name: string) -> string {
	switch name {
	case ebk.TABLE_SYMBOLS, ebk.TABLE_TOPOLOGY, ebk.TABLE_VERTICES, ebk.TABLE_COMPONENTS:
		return "saved"
	case ebk.TABLE_STACK:
		return "temporary"
	}
	return "table"
}

window_bg :: proc(name: string) -> rl.Color {
	switch name {
	case ebk.TABLE_SYMBOLS, ebk.TABLE_TOPOLOGY, ebk.TABLE_VERTICES, ebk.TABLE_COMPONENTS:
		return WINDOW_SAVED_BG
	case ebk.TABLE_STACK:
		return WINDOW_TEMP_BG
	}
	return PANEL_BG
}

window_title_bg :: proc(name: string) -> rl.Color {
	switch name {
	case ebk.TABLE_SYMBOLS, ebk.TABLE_TOPOLOGY, ebk.TABLE_VERTICES, ebk.TABLE_COMPONENTS:
		return WINDOW_SAVED_TITLE
	case ebk.TABLE_STACK:
		return WINDOW_TEMP_TITLE
	}
	return TITLE_BG
}

reset_alg_windows :: proc(app: ^App) {
	for &window in app.alg_windows {
		delete(window.name)
	}
	clear(&app.alg_windows)
}

sync_alg_windows :: proc(app: ^App) {
	pb := &app.playback_state
	for &table in pb.tables {
		if vis.visible_table_name(pb.mode, pb.decoder, table.name) {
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

draw_panel :: proc(app: ^App, p: ^Panel, min_w, min_h: f32, interactive: bool = true) -> bool {
	return draw_panel_colored(app, p, min_w, min_h, interactive, PANEL_BG, TITLE_BG)
}

// Draws a movable, resizable, minimizable in-window panel. Only the frontmost
// panel under the mouse is interactive; the others are drawn with raygui locked
// so they cannot steal clicks from the panel on top.
draw_panel_colored :: proc(app: ^App, p: ^Panel, min_w, min_h: f32, interactive: bool, bg, title_bg: rl.Color) -> bool {
	if p == nil || !p.open {
		return false
	}
	clamp_panel(app, p)

	mouse := rl.GetMousePosition()
	min_rect := rl.Rectangle{p.rect.x + p.rect.width - 33, p.rect.y + 5, 28, 24}
	title_rect := rl.Rectangle{p.rect.x + 6, p.rect.y + 5, max(p.rect.width - 42, 1), TITLE_H - 10}
	grip_rect := panel_grip_rect(p)

	if interactive {
		if rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, title_rect) {
			p.dragging = true
			p.drag_off = {mouse.x - p.rect.x, mouse.y - p.rect.y}
		}
		if !p.minimized && rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, grip_rect) {
			p.resizing = true
		}
	}
	if !rl.IsMouseButtonDown(.LEFT) {
		p.dragging = false
		p.resizing = false
	}
	if interactive && p.dragging {
		p.rect.x = mouse.x - p.drag_off.x
		p.rect.y = mouse.y - p.drag_off.y
		clamp_panel(app, p)
	}
	if interactive && p.resizing {
		p.rect.width = max(mouse.x - p.rect.x, min_w)
		p.rect.height = max(mouse.y - p.rect.y, min_h)
		clamp_panel(app, p)
	}

	rl.DrawRectangleRec(p.rect, bg)
	rl.DrawRectangleLinesEx(p.rect, 1, BORDER_COLOR)
	rl.DrawRectangleRec({p.rect.x, p.rect.y, p.rect.width, TITLE_H}, title_bg)
	gui_label({p.rect.x + 8, p.rect.y + 6, p.rect.width - 42, TITLE_H - 10}, p.title)

	if rl.GuiButton(min_rect, p.minimized ? "+" : "-") {
		p.minimized = !p.minimized
		p.rect.height = p.full_h if !p.minimized else TITLE_H
		clamp_panel(app, p)
		return false
	}
	return !p.minimized
}

PANEL_LIMIT :: 16

collect_panels :: proc(app: ^App, panels: []^Panel) -> int {
	count := 0
	if count < len(panels) {
		panels[count] = &app.viewport
		count += 1
	}
	if count < len(panels) {
		panels[count] = &app.playback
		count += 1
	}
	if app.dev_mode && count < len(panels) {
		panels[count] = &app.events
		count += 1
	}
	pb := &app.playback_state
	for &window in app.alg_windows {
		if count >= len(panels) {
			break
		}
		if !window.panel.open {
			continue
		}
		if vis.find_table(pb, window.name) == nil ||
		   !vis.visible_table_name(pb.mode, pb.decoder, window.name) {
			continue
		}
		panels[count] = &window.panel
		count += 1
	}
	return count
}

draw_one_panel :: proc(app: ^App, p: ^Panel, interactive: bool) {
	min_w, min_h: f32 = 240, 160
	if p == &app.viewport {
		min_w, min_h = 320, 200
	} else if p == &app.playback {
		min_w, min_h = 280, 164
	} else if p == &app.events {
		min_w, min_h = 280, 180
	}

	bg := PANEL_BG
	title_bg := TITLE_BG
	kind := ""
	for &window in app.alg_windows {
		if &window.panel == p {
			bg = window_bg(window.name)
			title_bg = window_title_bg(window.name)
			kind = window_kind_label(window.name)
			break
		}
	}
	old_title := p.title
	title_buf: [160]u8
	if kind != "" {
		p.title = fmt.bprintf(title_buf[:], "%s (%s)", old_title, kind)
	}
	if draw_panel_colored(app, p, min_w, min_h, interactive, bg, title_bg) {
		if p == &app.viewport {
			draw_viewport_content(app, panel_content(p), interactive)
		} else if p == &app.playback {
			draw_playback_content(app, panel_content(p), interactive)
		} else if p == &app.events {
			draw_events_content(app, panel_content(p), interactive)
		} else {
			for &window in app.alg_windows {
				if &window.panel == p {
					draw_alg_window_content(app, &window, panel_content(p), interactive)
					break
				}
			}
		}
	}
	p.title = old_title
	draw_panel_grip(p)
}

draw_vis :: proc(app: ^App) {
	draw_menu(app)
	sync_alg_windows(app)

	panels: [PANEL_LIMIT]^Panel
	count := collect_panels(app, panels[:])
	mouse := rl.GetMousePosition()
	if rl.IsMouseButtonPressed(.LEFT) {
		if top := frontmost_panel(panels[:count], mouse); top != nil {
			focus_panel(app, top)
		}
	}
	sort_panels_by_z(panels[:count])

	// A panel that is already dragging or resizing keeps the mouse even when
	// the pointer moves outside its rectangle. Otherwise the topmost panel under
	// the mouse owns input and every panel below it is drawn with raygui locked.
	target := captured_panel(panels[:count])
	if target == nil {
		target = input_capture_panel(app)
	}
	if target == nil {
		target = frontmost_panel(panels[:count], mouse)
	}
	for p in panels[:count] {
		interactive := target == nil || p == target
		if !interactive {
			rl.GuiLock()
		}
		draw_one_panel(app, p, interactive)
		if !interactive {
			rl.GuiUnlock()
		}
	}
	draw_status(app, 8, f32(app.win_height) - 24, f32(app.win_width) - 16)
}

draw_menu :: proc(app: ^App) {
	w := f32(app.win_width)
	rl.GuiPanel({0, 0, w, MENU_H}, "")
	x := f32(8)
	if rl.GuiButton({x, 6, 96, 28}, "Settings") {
		app.screen = .SETTINGS
		return
	}
	x += 104
	if app.dev_mode {
		menu_toggle(app, "Events", &app.events, &x)
	}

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
		rl.GuiLabel({w - 336, 10, 76, 20}, "Replay:")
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
	buf: [160]u8
	_ = fmt.bprintf(buf[:], "%s %s", panel.open ? "[x]" : "[ ]", label)
	if rl.GuiButton({x^, 6, 128, 28}, to_cstr(buf[:])) {
		panel.open = !panel.open
		if panel.open {
			panel.minimized = false
			panel.rect.height = panel.full_h
			focus_panel(app, panel)
		}
	}
	x^ += 134
}

// Maps a mouse x coordinate on the step track to an event index. The track
// represents progress cursor+1 out of the total, so the inverse is
// round(fraction * total) - 1, clamped to a real event.
step_from_position :: proc(x: f32, track: rl.Rectangle, total: int) -> int {
	if total <= 1 || track.width <= 0 {
		return 0
	}
	fraction := clamp((x - track.x) / track.width, 0, 1)
	return clamp(int(fraction * f32(total) + 0.5) - 1, 0, total - 1)
}

/*
Single playback slider: draggable position + phase info in one control.
*/
draw_step_slider :: proc(
	app: ^App,
	pb: ^vis.Playback,
	log: vis.Trace_Log,
	rect: rl.Rectangle,
	interactive: bool,
) {
	total := len(log.events)
	if total <= 0 {
		return
	}
	label_h := f32(16)
	track := rl.Rectangle{rect.x, rect.y + label_h + 2, rect.width, max(rect.height - label_h - 2, 10)}
	hit := rl.Rectangle{track.x - 6, rect.y, track.width + 12, rect.height}
	mouse := rl.GetMousePosition()

	if interactive && rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, hit) {
		app.step_slider_dragging = true
	}
	if !rl.IsMouseButtonDown(.LEFT) {
		app.step_slider_dragging = false
	}
	if app.step_slider_dragging {
		target := step_from_position(mouse.x, track, total)
		if target != pb.cursor {
			pb.playing = false
			vis.seek_playback(pb, log, target)
		}
	}

	// phase-colored background segments
	for segment in pb.phase_segments {
		if segment.count <= 0 { continue }
		x := track.x + track.width * f32(segment.start) / f32(total)
		w := track.width * f32(segment.count) / f32(total)
		rl.DrawRectangleRec({x, track.y, max(w, 1), track.height}, phase_color(segment.phase))
	}
	rl.DrawRectangleLinesEx(track, 1, BORDER_COLOR)

	progress := clamp(f32(pb.cursor + 1) / f32(total), 0, 1)
	cursor_x := track.x + track.width * progress
	rl.DrawRectangleRec({cursor_x - 2, track.y - 2, 4, track.height + 4}, rl.Color{40, 44, 52, 255})

	label_buf: [128]u8
	phase := phase_name(pb.phase)
	_ = fmt.bprintf(label_buf[:], "phase: %s   step %d/%d", phase, max(pb.cursor + 1, 0), total)
	rl.DrawTextEx(ui_font(app), to_cstr(label_buf[:]), {rect.x, rect.y - 1}, UI_SMALL_TEXT_SIZE, 0, ROW_TEXT_COLOR)
}


draw_playback_content :: proc(app: ^App, rect: rl.Rectangle, interactive: bool = true) {
	log := current_log(app)
	pb := &app.playback_state
	if len(log.events) == 0 {
			rl.GuiLabel({rect.x + 8, rect.y + 8, rect.width - 16, 24}, "No replay loaded.")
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
	draw_step_slider(app, pb, log, {rect.x + 8, y, rect.width - 16, 28}, interactive)

	y += 34
	speed := pb.speed
	speed_buf: [64]u8
	// Keep speed control inside panel bounds and aligned with content.
	slider := rl.Rectangle{rect.x + 52, y, max(rect.width - 120, 80), 18}
	if rl.GuiSliderBar(slider, "speed", cstr(fmt.tprintf("x%g", speed), speed_buf[:]), &speed, 1, 100) != 0 {
		pb.speed = clamp(speed, 1, 100)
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

draw_events_content :: proc(app: ^App, rect: rl.Rectangle, interactive: bool = true) {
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

	layout := list_layout(
		rect,
		len(log.events),
		EVENT_ROW_H,
		&app.event_scroll,
		&app.event_scrolling,
		interactive,
	)
	mouse := rl.GetMousePosition()
	if layout.clicked >= 0 {
		app.event_focus = true
		app.playback_state.playing = false
		if layout.clicked != cursor {
			vis.seek_playback(&app.playback_state, log, layout.clicked)
		}
		cursor = app.playback_state.cursor
	} else if interactive && rl.IsMouseButtonPressed(.LEFT) && !rl.CheckCollisionPointRec(mouse, app.events.rect) {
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
			rl.DrawRectangleRec(row_rect, rl.Color{255, 235, 170, 255})
		case row % 2 == 1:
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		ev := log.events[index]
		_ = fmt.bprintf(row_text[:], "%5d  %s", ev.line, ebk.trace_format(ev))
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, UI_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	}
	rl.EndScissorMode()

	draw_vscrollbar(layout, len(log.events))
	if app.event_focus {
		rl.DrawRectangleLinesEx(list_rect, 1, rl.Color{96, 154, 236, 255})
	}
}

draw_alg_window_content :: proc(
	app: ^App,
	window: ^Alg_Window,
	rect: rl.Rectangle,
	interactive: bool = true,
) {
	table := vis.find_table(&app.playback_state, window.name)
	if table == nil {
		return
	}

	switch window.name {
	case ebk.TABLE_SYMBOLS:
		draw_symbol_history(app, window, rect, interactive)
	case ebk.TABLE_STACK:
		draw_stack_cells(app, window, table, rect, interactive)
	case ebk.TABLE_VERTICES:
		draw_vertices_window(app, window, rect, interactive)
	case ebk.TABLE_TOPOLOGY:
		draw_topology_window(app, window, rect, interactive)
	case:
		draw_table_rows(app, window, table, rect, interactive)
	}
}

draw_vertices_window :: proc(app: ^App, window: ^Alg_Window, rect: rl.Rectangle, interactive: bool = true) {
	pb := &app.playback_state
	count := len(pb.vertex_rows)
	row_h := f32(LIST_ROW_H)
	header_h := f32(24)
	y := rect.y
	buf: [128]u8
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "Vertices (saved)   %d emitted", count))
	y += header_h
	if count == 0 {
		gui_label({rect.x, y, rect.width, 20}, "(no vertices emitted yet)")
		return
	}
	header := rl.Rectangle{rect.x, y, rect.width, 22}
	rl.DrawRectangleRec(header, rl.Color{228, 234, 242, 255})
	rl.DrawTextEx(ui_font(app), "new\torig\t(correction)", {header.x + 6, header.y + 2}, UI_SMALL_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	y += 24
	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, row_h)}
	layout := list_layout(list_rect, count, row_h, &window.scroll, &window.scrolling, interactive)
	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	font := ui_font(app)
	row_text: [192]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= count {
			break
		}
		row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * row_h, layout.rect.width, row_h}
		if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		if layout.clicked == layout.scroll + row && double_clicked(app, panel_row_key(&window.panel, index)) {
			orig := pb.vertex_row_orig[index] if index < len(pb.vertex_row_orig) else -1
			if orig >= 0 {
				focus_vertex(app, orig)
			}
		}
		orig := pb.vertex_row_orig[index] if index < len(pb.vertex_row_orig) else -1
		val := pb.vertex_rows[index]
		text := fmt.bprintf(row_text[:], "%d\t%d\t(%.2f %.2f %.2f)", index, orig, val[0], val[1], val[2])
		row_text[len(text)] = 0
		rl.DrawTextEx(font, cstring(&row_text[0]), {row_rect.x + 6, row_rect.y + 3}, UI_SMALL_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	}
	rl.EndScissorMode()
	draw_vscrollbar(layout, count)
}

draw_topology_window :: proc(app: ^App, window: ^Alg_Window, rect: rl.Rectangle, interactive: bool = true) {
	pb := &app.playback_state
	count := len(pb.topology_rows)
	row_h := f32(LIST_ROW_H)
	y := rect.y
	buf: [96]u8
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "TOPOLOGY   %d entries", count))
	y += 24
	if count == 0 {
		gui_label({rect.x, y, rect.width, 20}, "(no topology yet)")
		return
	}
	header := rl.Rectangle{rect.x, y, rect.width, 22}
	rl.DrawRectangleRec(header, rl.Color{228, 234, 242, 255})
	rl.DrawTextEx(ui_font(app), "triangles\thole length", {header.x + 6, header.y + 2}, UI_SMALL_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	y += 24
	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, row_h)}
	layout := list_layout(list_rect, count, row_h, &window.scroll, &window.scrolling, interactive)
	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	font := ui_font(app)
	row_text: [128]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= count { break }
		row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * row_h, layout.rect.width, row_h}
		if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		v := pb.topology_rows[index]
		side: u8 = 'R'
		if index < len(pb.topology_sides) && pb.topology_sides[index] != 0 { side = pb.topology_sides[index] }
		if layout.clicked == layout.scroll + row && double_clicked(app, panel_row_key(&window.panel, index)) {
			// Topology stores NEW/step IDs; map step -> original triangle before focus.
			focus_step_triangle(app, v[1])
		}
		// s_step L <> arrival{side}   hole_len
		_ = fmt.bprintf(row_text[:], "%dL <> %d%c\t%d", v[0], v[1], side, v[2])
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, UI_SMALL_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	}
	rl.EndScissorMode()
	draw_vscrollbar(layout, count)
}

draw_symbol_history :: proc(app: ^App, window: ^Alg_Window, rect: rl.Rectangle, interactive: bool = true) {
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
	per_line := max(int((content.width - 18) / char_w), 1)
	total_lines := (symbol_count + per_line - 1) / per_line
	visible_lines := max(int(content.height / line_h), 1)
	max_scroll := max(total_lines - visible_lines, 0)
	// Auto-follow when new symbols arrive (or when content shrinks after seek).
	if symbol_count != window.last_symbol_len {
		window.scroll = c.int(max_scroll)
		window.last_symbol_len = symbol_count
	} else if window.scroll > c.int(max_scroll) {
		window.scroll = c.int(max_scroll)
	}
	layout := list_layout(content, total_lines, line_h, &window.scroll, &window.scrolling, interactive)

	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))

	// Double-click a symbol to focus its triangle (best-effort). No playback seek.
	if layout.clicked >= 0 {
		mouse := rl.GetMousePosition()
		line := layout.scroll + (layout.clicked - layout.scroll)
		// compute from actual click row
		clicked_row := int((mouse.y - layout.rect.y) / line_h)
		clicked_line := layout.scroll + clicked_row
		if clicked_line >= 0 && clicked_line < total_lines {
			col := int((mouse.x - layout.rect.x) / char_w)
			idx := clicked_line * per_line + col
			if idx >= 0 && idx < symbol_count && double_clicked(app, panel_row_key(&window.panel, idx + 1_000_000)) {
				focus_symbol_index(app, idx)
			}
		}
		_ = line
	}

	row_text: [2]u8
	for row in 0 ..< layout.visible {
		line := layout.scroll + row
		if line >= total_lines {
			break
		}
		start := line * per_line
		end := min(start + per_line, symbol_count)
		line_y := layout.rect.y + f32(row) * line_h
		for i in start ..< end {
			// Compression grows a history and highlights the newest symbol.
			// Decoding removes symbols, so there is nothing to highlight.
			active := !decoding && i == symbol_count - 1
			x := layout.rect.x + f32(i - start) * char_w
			if active {
				rl.DrawRectangleRec({x - 1, line_y - 2, char_w + 2, line_h}, HISTORY_ACTIVE_BG)
			}
			row_text[0] = symbols[i]
			row_text[1] = 0
			color := CELL_TEXT if active else ROW_TEXT_COLOR
			rl.DrawTextEx(font, to_cstr(row_text[:]), {x, line_y}, size, 1, color)
		}
	}
	rl.EndScissorMode()
	draw_vscrollbar(layout, total_lines)
}

/*
The symbol table is deliberately not a list of (index, value) rows. It is one
CLERS history string, so the sequence reads like the algorithm does.
*/

draw_stack_cells :: proc(
	app: ^App,
	window: ^Alg_Window,
	table: ^vis.Alg_Table,
	rect: rl.Rectangle,
	interactive: bool = true,
) {
	buf: [96]u8
	y := rect.y + 2
	gui_label({rect.x, y, rect.width, 20}, fmt.bprintf(buf[:], "STACK   %d gates", len(table.values)))
	y += 26

	list_rect := rl.Rectangle{rect.x, y, rect.width, max(rect.y + rect.height - y, 20)}
	if len(table.values) == 0 {
		gui_label({list_rect.x + 4, list_rect.y + 2, list_rect.width - 8, 20}, "(empty)")
		return
	}

	layout := list_layout(
		list_rect,
		len(table.values),
		STACK_CELL_H,
		&window.scroll,
		&window.scrolling,
		interactive,
	)
	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	defer rl.EndScissorMode()

	font := ui_font(app)
	gate_buf: [64]u8
	idx_text: [32]u8
	idx_cstr: [32]u8
	for row in 0 ..< layout.visible {
		index := len(table.values) - 1 - (layout.scroll + row)
		if index < 0 {
			break
		}
		gate := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * STACK_CELL_H, layout.rect.width, STACK_CELL_H - 3}
		active := index == table.last_index
		rl.DrawRectangleRec(gate, active ? CELL_ACTIVE_BG : CELL_BG)
		rl.DrawRectangleLinesEx(gate, 1, CELL_BORDER)
		if layout.clicked == layout.scroll + row && double_clicked(app, panel_row_key(&window.panel, index)) {
			focus_corner(app, table.values[index])
		}
		_ = fmt.bprintf(gate_buf[:], "%d", table.values[index])
		rl.DrawTextEx(font, to_cstr(gate_buf[:]), {gate.x + 10, gate.y + 4}, UI_TEXT_SIZE, 1, CELL_TEXT)
		_ = fmt.bprintf(idx_text[:], "[%d]", index)
		rl.DrawTextEx(font, cstr(buffer_string(idx_text[:]), idx_cstr[:]), {gate.x + gate.width - 54, gate.y + 5}, UI_SMALL_TEXT_SIZE, 1, rl.Color{110, 116, 126, 255})
	}
	draw_vscrollbar(layout, len(table.values))
}

draw_table_rows :: proc(
	app: ^App,
	window: ^Alg_Window,
	table: ^vis.Alg_Table,
	rect: rl.Rectangle,
	interactive: bool = true,
) {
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

	layout := list_layout(
		list_rect,
		len(table.values),
		LIST_ROW_H,
		&window.scroll,
		&window.scrolling,
		interactive,
	)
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
			rl.DrawRectangleRec(row_rect, rl.Color{255, 235, 170, 255})
		} else if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		if layout.clicked == layout.scroll + row && double_clicked(app, panel_row_key(&window.panel, index)) {
			// COMPONENTS table stores (index -> outer boundary vertex id).
			if window.name == ebk.TABLE_COMPONENTS {
				focus_vertex(app, table.values[index])
			} else {
				focus_vertex(app, table.values[index])
			}
		}
		row_s := fmt.bprintf(row_text[:], "%d\t%d", index, table.values[index])
		row_text[len(row_s)] = 0
		rl.DrawTextEx(font, cstring(&row_text[0]), {row_rect.x + 6, row_rect.y + 3}, UI_TEXT_SIZE, 0, ROW_TEXT_COLOR)
	}
	rl.EndScissorMode()
	draw_vscrollbar(layout, len(table.values))
}
