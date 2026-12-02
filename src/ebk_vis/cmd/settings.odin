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
		if rl.GuiButton({w - 150, 12, 122, 30}, "Replay") {
			app.screen = .VIS
			return
		}
	}

	panel_w := min(w - 56, 760)
	panel := rl.Rectangle{(w - panel_w) / 2, 54, panel_w, h - 96}
	rl.GuiPanel(panel, "Run")
	draw_run_panel(app, panel)
	draw_status(app, 20, h - 28, w - 40)
}

draw_run_panel :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 24
	y := panel.y + 44
	width := panel.width - 48

	gui_label({x, y, width, 24}, "OBJ file path")
	y += 28

	path_rect := rl.Rectangle{x, y, width, 34}
	if app.path_edit {
		_ = paste_clipboard(app.obj_path[:])
	}
	if rl.GuiTextBox(path_rect, to_cstr(app.obj_path[:]), c.int(len(app.obj_path) - 1), app.path_edit) {
		app.path_edit = !app.path_edit
	}
	mouse := rl.GetMousePosition()
	if app.path_edit {
		enter := rl.IsKeyPressed(.ENTER)
		clicked_out := rl.IsMouseButtonPressed(.LEFT) && !rl.CheckCollisionPointRec(mouse, path_rect)
		if enter || clicked_out {
			app.path_edit = false
			if enter {
				commit_obj_path(app)
			}
		}
	}
	y += 42

	if rl.GuiButton({x, y, 76, 30}, "Use path") {
		app.path_edit = false
		commit_obj_path(app)
	}
	if rl.GuiButton({x + 84, y, 76, 30}, "Clear") {
		app.obj_path[0] = 0
		app.path_edit = false
		set_status(app, "OBJ path cleared.")
	}
	y += 42

	draw_drop_zone(app, {x, y, width, 72})
	y += 84

	gui_label({x, y, 170, 24}, "Output directory")
	y += 28
	output_rect := rl.Rectangle{x, y, width, 34}
	if app.output_edit {
		_ = paste_clipboard(app.output_dir[:])
	}
	if rl.GuiTextBox(output_rect, to_cstr(app.output_dir[:]), c.int(len(app.output_dir) - 1), app.output_edit) {
		app.output_edit = !app.output_edit
	}
	if app.output_edit && rl.IsKeyPressed(.ENTER) {
		app.output_edit = false
	}
	y += 46

	_ = rl.GuiCheckBox({x, y, min(width, 320), 24}, "Developer mode (event log, F1)", &app.dev_mode)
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
		label := fmt.bprintf(label_buf[:], "%-16s %-6s %4d events  %d issues", r.label, state, len(r.log.events), len(r.log.issues))
		rl.GuiPanel({x, y, width, 36}, "")
		gui_label({x + 8, y + 7, width - 116, 24}, label)
		if len(r.log.events) > 0 && rl.GuiButton({x + width - 100, y + 4, 92, 28}, "View") {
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
	rl.DrawTextEx(ui_font(app), to_cstr(app.status[:]), {x, y}, UI_SMALL_TEXT_SIZE, 1, rl.Color{190, 215, 235, 255})
}

draw_drop_zone :: proc(app: ^App, rect: rl.Rectangle) {
	mouse := rl.GetMousePosition()
	hover := rl.CheckCollisionPointRec(mouse, rect)
	bg := rl.Color{34, 46, 64, 255} if !hover else rl.Color{46, 66, 92, 255}
	border := rl.Color{86, 110, 142, 255} if !hover else rl.Color{110, 170, 240, 255}
	rl.DrawRectangleRec(rect, bg)
	rl.DrawRectangleLinesEx(rect, 1, border)

	font := ui_font(app)
	title_buf: [64]u8
	hint_buf: [96]u8
	title := cstr("Drop an .obj here", title_buf[:])
	hint := cstr("or paste a full path above", hint_buf[:])
	title_size := f32(UI_TEXT_SIZE)
	hint_size := f32(UI_SMALL_TEXT_SIZE)
	title_w := rl.MeasureTextEx(font, title, title_size, 0).x
	hint_w := rl.MeasureTextEx(font, hint, hint_size, 0).x
	rl.DrawTextEx(font, title, {rect.x + (rect.width - title_w) / 2, rect.y + 12}, title_size, 0, rl.WHITE)
	rl.DrawTextEx(font, hint, {rect.x + (rect.width - hint_w) / 2, rect.y + 40}, hint_size, 0, rl.Color{170, 190, 215, 255})
}

// Raygui's text box consumes typed characters but not the clipboard, so paste
// is handled explicitly for the path and output fields.
paste_clipboard :: proc(buf: []u8) -> bool {
	ctrl := rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL) ||
		rl.IsKeyDown(.LEFT_SUPER) || rl.IsKeyDown(.RIGHT_SUPER)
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

commit_obj_path :: proc(app: ^App) {
	path := buffer_string(app.obj_path[:])
	if path == "" {
		set_status(app, "Paste or drop an .obj file first.")
		return
	}
	select_file(app, path)
}
