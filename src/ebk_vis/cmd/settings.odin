package main

import vis "../"

import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import rl "vendor:raylib"

// One row in the OBJ browser: a folder to descend into or an .obj file to pick.
Browser_Entry :: struct {
	name:   string,
	path:   string,
	is_dir: bool,
}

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

	margin := f32(24)
	total_w := min(w - 2 * margin, 1120)
	x := (w - total_w) / 2
	y := f32(54)
	panel_h := max(h - y - 42, 240)
	gap := f32(16)
	browser_w := clamp(total_w * 0.46, 260, 620)
	run_w := max(total_w - browser_w - gap, 240)

	browser := rl.Rectangle{x, y, browser_w, panel_h}
	run := rl.Rectangle{x + browser_w + gap, y, run_w, panel_h}
	rl.GuiPanel(browser, "OBJ browser")
	draw_browser(app, browser)
	rl.GuiPanel(run, "Run")
	draw_run_panel(app, run)
	draw_status(app, 20, h - 28, w - 40)
}

/*
Directory browser with a hand-editable path. The field accepts either a folder
or a full .obj path, so pasting a path from the clipboard is a single action.
*/
draw_browser :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 18
	y := panel.y + 40
	width := max(panel.width - 36, 1)

	gui_label({x, y, width, 22}, "Directory / OBJ path")
	y += 26

	path_rect := rl.Rectangle{x, y, width, 32}
	if app.path_edit {
		_ = paste_clipboard(app.browser_path[:])
	}
	if rl.GuiTextBox(path_rect, to_cstr(app.browser_path[:]), c.int(len(app.browser_path) - 1), app.path_edit) {
		app.path_edit = !app.path_edit
	}

	mouse := rl.GetMousePosition()
	if app.path_edit {
		if rl.IsKeyPressed(.ENTER) {
			app.path_edit = false
			commit_browser_path(app)
		} else if rl.IsMouseButtonPressed(.LEFT) && !rl.CheckCollisionPointRec(mouse, path_rect) {
			app.path_edit = false
		}
	}
	y += 40

	if rl.GuiButton({x, y, 60, 30}, "Go") {
		app.path_edit = false
		commit_browser_path(app)
	}
	if rl.GuiButton({x + 68, y, 60, 30}, "Up") {
		go_up_directory(app)
	}
	if rl.GuiButton({x + 136, y, 90, 30}, "Refresh") {
		refresh_browser(app)
	}
	y += 40

	list_h := max(panel.y + panel.height - y - 12, 60)
	list_rect := rl.Rectangle{x, y, width, list_h}
	if len(app.browser_entries) == 0 {
		gui_label({list_rect.x + 4, list_rect.y + 4, list_rect.width - 8, 22}, "(no folders or .obj files)")
		return
	}

	layout := list_layout(list_rect, len(app.browser_entries), LIST_ROW_H, &app.browser_scroll, &app.browser_scrolling)
	if layout.clicked >= 0 {
		entry := app.browser_entries[layout.clicked]
		if entry.is_dir {
			_ = copy_text(app.browser_path[:], entry.path)
			refresh_browser(app)
		} else {
			select_file(app, entry.path)
		}
		return
	}

	rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
	font := ui_font(app)
	row_text: [PATH_CAP]u8
	for row in 0 ..< layout.visible {
		index := layout.scroll + row
		if index >= len(app.browser_entries) {
			break
		}
		row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * LIST_ROW_H, layout.rect.width, LIST_ROW_H}
		if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{28, 35, 48, 255})
		}
		entry := app.browser_entries[index]
		_ = fmt.bprintf(row_text[:], "%s %s", entry.is_dir ? "[DIR]" : "[OBJ]", entry.name)
		rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, UI_TEXT_SIZE, 0, rl.Color{205, 215, 230, 255})
	}
	rl.EndScissorMode()

	draw_vscrollbar(layout, len(app.browser_entries))
}

draw_run_panel :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 20
	y := panel.y + 44
	width := max(panel.width - 40, 1)

	gui_label({x, y, width, 22}, "Selected OBJ")
	y += 26
	selected := buffer_string(app.obj_path[:])
	selected_name := "(none selected)"
	if selected != "" {
		selected_name = filepath.base(selected)
	}
	gui_label({x, y, width, 24}, selected_name)
	y += 32

	draw_drop_zone(app, {x, y, width, 72})
	y += 84

	gui_label({x, y, width, 22}, "Output directory")
	y += 26
	output_rect := rl.Rectangle{x, y, width, 32}
	if app.output_edit {
		_ = paste_clipboard(app.output_dir[:])
	}
	if rl.GuiTextBox(output_rect, to_cstr(app.output_dir[:]), c.int(len(app.output_dir) - 1), app.output_edit) {
		app.output_edit = !app.output_edit
	}
	if app.output_edit && rl.IsKeyPressed(.ENTER) {
		app.output_edit = false
	}
	y += 42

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
	hint := cstr("or paste a path in the browser", hint_buf[:])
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

commit_browser_path :: proc(app: ^App) {
	path := buffer_string(app.browser_path[:])
	if path == "" {
		set_status(app, "Paste a directory or .obj path first.")
		return
	}
	if os.is_directory(path) {
		refresh_browser(app)
		return
	}
	if os.is_file(path) {
		if vis.is_obj_path(path) {
			select_file(app, path)
		} else {
			set_statusf(app, "Not an .obj file: %s", path)
		}
		return
	}
	set_statusf(app, "Path not found: %s", path)
}

go_up_directory :: proc(app: ^App) {
	current := buffer_string(app.browser_path[:])
	parent := os.dir(current)
	if parent == "" {
		// `os.dir` has no parent for a single relative component such as
		// "assets"; step back to the current working directory instead.
		if current == "" || current == "." {
			return
		}
		parent = "."
	}
	_ = copy_text(app.browser_path[:], parent)
	refresh_browser(app)
}

clear_browser_entries :: proc(app: ^App) {
	for entry in app.browser_entries {
		if entry.name != "" {
			delete(entry.name)
		}
		if entry.path != "" {
			delete(entry.path)
		}
	}
	clear(&app.browser_entries)
}

refresh_browser :: proc(app: ^App) {
	clear_browser_entries(app)

	dir := buffer_string(app.browser_path[:])
	if dir == "" || !os.is_directory(dir) {
		parent := os.dir(dir)
		dir = parent if parent != "" else "."
		_ = copy_text(app.browser_path[:], dir)
	}

	infos, err := os.read_all_directory_by_path(dir, context.allocator)
	if err != nil {
		app.browser_scroll = 0
		set_statusf(app, "Cannot read %s: %v", dir, err)
		return
	}
	defer os.file_info_slice_delete(infos, context.allocator)

	for info in infos {
		// Dot-files and dot-directories (notably .git) are not useful here and
		// make the sorted row order jump around.
		if info.name == "" || info.name[0] == '.' {
			continue
		}
		is_dir := info.type == .Directory
		if !is_dir && !vis.is_obj_path(info.name) {
			continue
		}
		name := strings.clone(info.name, context.allocator) or_else ""
		path := filepath.join({dir, info.name}, context.allocator) or_else ""
		if name == "" || path == "" {
			if name != "" {
				delete(name)
			}
			if path != "" {
				delete(path)
			}
			continue
		}
		append(&app.browser_entries, Browser_Entry{name = name, path = path, is_dir = is_dir})
	}

	sort_entries(app.browser_entries[:])
	app.browser_scroll = 0
}

sort_entries :: proc(entries: []Browser_Entry) {
	slice.sort_by(entries, entry_before)
}

entry_before :: proc(a, b: Browser_Entry) -> bool {
	if a.is_dir != b.is_dir {
		return a.is_dir
	}
	n := min(len(a.name), len(b.name))
	for i in 0 ..< n {
		ca := lower_byte(a.name[i])
		cb := lower_byte(b.name[i])
		if ca != cb {
			return ca < cb
		}
	}
	return len(a.name) < len(b.name)
}

lower_byte :: proc(c: u8) -> u8 {
	if c >= 'A' && c <= 'Z' {
		return c + 32
	}
	return c
}
