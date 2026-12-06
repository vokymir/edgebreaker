package main

import "core:c"
import "core:fmt"
import "core:strings"
import rl "vendor:raylib"

draw_settings :: proc(app: ^App) {
	w := f32(app.win_width)
	h := f32(app.win_height)

	rl.GuiLabel({28, 14, 700, 30}, "Edgebreaker Visualizer - Settings")
	if app.has_results {
		if rl.GuiButton({w - 190, 12, 162, 30}, "Back to mesh") {
			app.screen = .VIS
			return
		}
	}

	margin := f32(24)
	panel_w := max(min(w - 2 * margin, 760), 260)
	x := (w - panel_w) / 2
	y := f32(54)
	panel_h := max(h - y - 42, 240)

	run := rl.Rectangle{x, y, panel_w, panel_h}
	rl.GuiPanel(run, "Source & run")
	draw_run_panel(app, run)
	draw_status(app, 20, h - 28, w - 40)
}

draw_run_panel :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 20
	y := panel.y + 44
	width := max(panel.width - 40, 1)

	gui_label({x, y, width, 22}, "OBJ path")
	y += 26
	path_rect := rl.Rectangle{x, y, width, 32}
	if app.path_edit {
		_ = paste_clipboard(app.obj_path[:])
	}
	if rl.GuiTextBox(
		path_rect,
		to_cstr(app.obj_path[:]),
		c.int(len(app.obj_path) - 1),
		app.path_edit,
	) {
		app.path_edit = !app.path_edit
	}
	if app.path_edit {
		if rl.IsKeyPressed(.ENTER) {
			app.path_edit = false
		} else if rl.IsMouseButtonPressed(.LEFT) &&
		   !rl.CheckCollisionPointRec(rl.GetMousePosition(), path_rect) {
			app.path_edit = false
		}
	}
	y += 42

	draw_drop_zone(app, {x, y, width, 72})
	y += 84

	gui_label({x, y, width, 22}, "Output directory")
	y += 26
	output_rect := rl.Rectangle{x, y, width, 32}
	if app.output_edit {
		_ = paste_clipboard(app.output_dir[:])
	}
	if rl.GuiTextBox(
		output_rect,
		to_cstr(app.output_dir[:]),
		c.int(len(app.output_dir) - 1),
		app.output_edit,
	) {
		app.output_edit = !app.output_edit
	}
	if app.output_edit && rl.IsKeyPressed(.ENTER) {
		app.output_edit = false
	}
	y += 42

	// Developer mode is rarely used, so keep it compact rather than giving it
	// a full-width checkbox row.
	_ = rl.GuiCheckBox({x, y, 22, 22}, "", &app.dev_mode)
	gui_label({x + 28, y + 1, 150, 20}, "Dev mode (F1)")
	if !app.dev_mode {
		app.event_focus = false
	}
	y += 32

	if rl.GuiButton({x, y, width, 40}, "Run compression + both decoders") {
		run_all(app)
		return
	}
	y += 54

	gui_label({x, y, width, 24}, "Generated traces and meshes")
	y += 30
	if len(app.results.results) == 0 {
		gui_label({x, y, width, 24}, "No runs yet.")
		return
	}

	for r, i in app.results.results {
		state := "OK" if r.ok else "FAILED"
		label_buf: [PATH_CAP]u8
		label := fmt.bprintf(
			label_buf[:],
			"%-16s %-6s %4d events  %d issues",
			r.label,
			state,
			len(r.log.events),
			len(r.log.issues),
		)
		rl.GuiPanel({x, y, width, 36}, "")
		gui_label({x + 8, y + 7, width - 116, 24}, label)
		if len(r.log.events) > 0 && rl.GuiButton({x + width - 116, y + 4, 108, 28}, "View") {
			app.has_results = true
			app.screen = .VIS
			select_result(app, int(i))
			return
		}
		y += 42
		if r.error_message != "" {
			gui_label({x + 10, y, width - 20, 22}, r.error_message)
			y += 24
		}
		if y > panel.y + panel.height - 40 {
			gui_label({x, y, width, 22}, "... more results below")
			return
		}
	}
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
		rl.Color{60, 72, 90, 255},
	)
}

draw_drop_zone :: proc(app: ^App, rect: rl.Rectangle) {
	mouse := rl.GetMousePosition()
	hover := rl.CheckCollisionPointRec(mouse, rect)
	bg := rl.Color{232, 238, 245, 255} if !hover else rl.Color{220, 232, 246, 255}
	border := rl.Color{140, 160, 186, 255} if !hover else rl.Color{90, 140, 210, 255}
	rl.DrawRectangleRec(rect, bg)
	rl.DrawRectangleLinesEx(rect, 1, border)

	font := ui_font(app)
	title_buf: [64]u8
	hint_buf: [96]u8
	title := cstr("Drop an .obj here", title_buf[:])
	hint := cstr("or paste a path above", hint_buf[:])
	title_size := f32(UI_TEXT_SIZE)
	hint_size := f32(UI_SMALL_TEXT_SIZE)
	title_w := rl.MeasureTextEx(font, title, title_size, 0).x
	hint_w := rl.MeasureTextEx(font, hint, hint_size, 0).x
	rl.DrawTextEx(
		font,
		title,
		{rect.x + (rect.width - title_w) / 2, rect.y + 12},
		title_size,
		0,
		rl.Color{30, 38, 52, 255},
	)
	rl.DrawTextEx(
		font,
		hint,
		{rect.x + (rect.width - hint_w) / 2, rect.y + 40},
		hint_size,
		0,
		rl.Color{70, 86, 108, 255},
	)
}

// Raygui's text box consumes typed characters but not the clipboard, so paste
// is handled explicitly for the path and output fields.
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
