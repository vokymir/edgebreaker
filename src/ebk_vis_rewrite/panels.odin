package main

import "core:fmt"
import rl "vendor:raylib"

PANEL_MIN_W :: f32(240)
PANEL_MIN_H :: f32(120)
GRIP_SIZE :: f32(16)

clamp_panel :: proc(app: ^App, p: ^Panel) {
	if p == nil {
		return
	}
	p.rect.width = max(p.rect.width, PANEL_MIN_W)
	p.rect.height = max(p.rect.height, TITLE_H)
	p.rect.x = clamp(p.rect.x, 0, max(f32(app.win_width) - p.rect.width, 0))
	p.rect.y = clamp(
		p.rect.y,
		f32(MENU_H),
		max(f32(app.win_height) - 30 - p.rect.height, f32(MENU_H)),
	)
}

clamp_all_panels :: proc(app: ^App) {
	for p in panel_list(app) {
		clamp_panel(app, p)
	}
}

// Last panel in draw order wins, matching the order panels are drawn.
panel_at :: proc(panels: []^Panel, mouse: rl.Vector2) -> ^Panel {
	result: ^Panel
	for p in panels {
		if p != nil && p.open && rl.CheckCollisionPointRec(mouse, p.rect) {
			result = p
		}
	}
	return result
}

panel_content :: proc(p: ^Panel) -> rl.Rectangle {
	return {
		p.rect.x + 6,
		p.rect.y + TITLE_H,
		max(p.rect.width - 12, 1),
		max(p.rect.height - TITLE_H - 6, 1),
	}
}

panel_grip :: proc(p: ^Panel) -> rl.Rectangle {
	return {
		p.rect.x + p.rect.width - GRIP_SIZE - 2,
		p.rect.y + p.rect.height - GRIP_SIZE - 2,
		GRIP_SIZE,
		GRIP_SIZE,
	}
}

panel_colors :: proc(app: ^App, p: ^Panel) -> (bg, title_bg: rl.Color) {
	if p == &app.stack {
		return TEMP_BG, TEMP_TITLE
	}
	if p == &app.symbols ||
	   p == &app.vertices ||
	   p == &app.topology ||
	   p == &app.components {
		return SAVED_BG, SAVED_TITLE
	}
	return PANEL_BG, PANEL_TITLE_BG
}

/*
Draw one panel frame and handle drag, resize and minimize. Returns true when
the content should be drawn. Only the panel under the pointer (or one already
dragging/resizing) gets input.
*/
panel_begin :: proc(app: ^App, p: ^Panel, focused: bool, min_w := PANEL_MIN_W, min_h := PANEL_MIN_H) -> bool {
	if p == nil || !p.open {
		return false
	}
	clamp_panel(app, p)

	mouse := rl.GetMousePosition()
	title_rect := rl.Rectangle{p.rect.x + 6, p.rect.y + 5, max(p.rect.width - 42, 1), TITLE_H - 10}
	min_rect := rl.Rectangle{p.rect.x + p.rect.width - 33, p.rect.y + 5, 28, 24}
	grip_rect := panel_grip(p)

	if focused && rl.IsMouseButtonPressed(.LEFT) {
		if rl.CheckCollisionPointRec(mouse, title_rect) {
			p.dragging = true
			p.drag_offset = {mouse.x - p.rect.x, mouse.y - p.rect.y}
		} else if !p.minimized && rl.CheckCollisionPointRec(mouse, grip_rect) {
			p.resizing = true
		}
	}
	if !rl.IsMouseButtonDown(.LEFT) {
		p.dragging = false
		p.resizing = false
	}
	if focused && p.dragging {
		p.rect.x = mouse.x - p.drag_offset.x
		p.rect.y = mouse.y - p.drag_offset.y
		clamp_panel(app, p)
	}
	if focused && p.resizing {
		p.rect.width = max(mouse.x - p.rect.x, min_w)
		p.rect.height = max(mouse.y - p.rect.y, min_h)
		p.full_height = p.rect.height
		clamp_panel(app, p)
	}

	bg, title_bg := panel_colors(app, p)
	rl.DrawRectangleRec(p.rect, bg)
	rl.DrawRectangleLinesEx(p.rect, 1, PANEL_BORDER)
	rl.DrawRectangleRec({p.rect.x, p.rect.y, p.rect.width, TITLE_H}, title_bg)
	gui_label({p.rect.x + 8, p.rect.y + 6, p.rect.width - 42, TITLE_H - 10}, p.title)

	if !p.minimized {
		grip := panel_grip(p)
		rl.DrawRectangleRec(grip, PANEL_TITLE_BG)
		rl.DrawRectangleLinesEx(grip, 1, PANEL_BORDER)
	}

	if rl.GuiButton(min_rect, p.minimized ? "+" : "-") {
		if p.minimized {
			p.minimized = false
			p.rect.height = p.full_height
		} else {
			p.full_height = p.rect.height
			p.minimized = true
			p.rect.height = TITLE_H
		}
		clamp_panel(app, p)
		return !p.minimized
	}
	return !p.minimized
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

	if rl.GuiButton({x, 6, 132, 28}, "Reset layout") {
		layout_panels(app)
	}
	x += 140

	camera_text := "Cam: orbit" if app.camera.mode == .ORBIT else "Cam: fly"
	button_buf: [64]u8
	if rl.GuiButton({x, 6, 120, 28}, cstr(camera_text, button_buf[:])) {
		toggle_camera_mode(&app.camera)
	}
	x += 128

	if rl.GuiButton({x, 6, 50, 28}, "Fit") {
		frame_camera(&app.camera, current_result_mesh(app), viewport_aspect(app))
	}
	x += 58

	if len(app.results.results) > 0 {
		rl.GuiLabel({w - 336, 10, 76, 20}, "Replay:")
		_ = rl.GuiComboBox({w - 258, 6, 250, 28}, to_cstr(app.result_text[:]), &app.result_combo)
		if app.result_combo >= 0 &&
		   int(app.result_combo) < len(app.results.results) &&
		   int(app.result_combo) != app.result_index {
			select_result(app, int(app.result_combo))
		}
	}
}

draw_vis :: proc(app: ^App) {
	draw_menu(app)
	panels := panel_list(app)
	mouse := rl.GetMousePosition()
	target := panel_at(panels[:], mouse)

	for p in panels {
		focused := target == p || p.dragging || p.resizing
		if !panel_begin(app, p, focused) {
			continue
		}
		content := panel_content(p)
		if p == &app.viewport {
			draw_viewport(app, content)
		} else if p == &app.playback {
			draw_playback_panel(app, content)
		} else {
			draw_table_panel(app, p, content)
		}
	}
	draw_status(app, 8, f32(app.win_height) - 24, f32(app.win_width) - 16)
}

draw_playback_panel :: proc(app: ^App, rect: rl.Rectangle) {
	r := current_result(app)
	if r == nil || !app.replay_ready {
		gui_label({rect.x + 8, rect.y + 8, rect.width - 16, 24}, "No replay selected.")
		return
	}
	log := r.log
	cursor := app.replay.cursor + 1
	gui_label(
		{rect.x + 8, rect.y + 8, rect.width - 16, 24},
		fmt.tprintf("%s  event %d / %d", r.label, cursor, len(log.events)),
	)
	gui_label({rect.x + 8, rect.y + 40, rect.width - 16, 24}, buffer_string(app.replay.status[:]))
	gui_label({rect.x + 8, rect.y + 72, rect.width - 16, 24}, "Controls arrive in phase 4.")
}

draw_table_panel :: proc(app: ^App, p: ^Panel, rect: rl.Rectangle) {
	_ = app
	gui_label({rect.x + 8, rect.y + 8, rect.width - 16, 24}, fmt.tprintf("%s rows arrive in phase 5.", p.title))
}
