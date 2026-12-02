package main

import vis "../"

import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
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

	browser := rl.Rectangle{28, 54, min(650, w * 0.52), h - 100}
	details := rl.Rectangle{browser.x + browser.width + 18, 54, w - (browser.x + browser.width + 18) - 28, h - 100}

	rl.GuiPanel(browser, "OBJ browser")
	draw_browser(app, browser)
	rl.GuiPanel(details, "Run")
	draw_run_panel(app, details)
	draw_status(app, 20, h - 28, w - 40)
}

draw_browser :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 18
	y := panel.y + 40
	width := panel.width - 36

	rl.GuiLabel({x, y, 190, 22}, "Directory / OBJ path")
	path_rect := rl.Rectangle{x + 196, y, width - 196, 28}
	if app.path_edit {
		_ = paste_clipboard(app.browser_path[:])
	}
	if rl.GuiTextBox(path_rect, to_cstr(app.browser_path[:]), c.int(len(app.browser_path) - 1), app.path_edit) {
		app.path_edit = !app.path_edit
	}

	mouse := rl.GetMousePosition()
	if app.path_edit && (rl.IsKeyPressed(.ENTER) ||
	    (rl.IsMouseButtonPressed(.LEFT) && !rl.CheckCollisionPointRec(mouse, path_rect))) {
		app.path_edit = false
		typed := buffer_string(app.browser_path[:])
		picked_file := os.is_file(typed) && vis.is_obj_path(typed)
		commit_browser_path(app)
		if picked_file {
			return
		}
	}

	y += 38
	if rl.GuiButton({x, y, 70, 28}, "Go") {
		app.path_edit = false
		commit_browser_path(app)
		return
	}
	if rl.GuiButton({x + 78, y, 70, 28}, "Up") {
		if dir := os.dir(buffer_string(app.browser_path[:])); dir != "" {
			_ = copy_text(app.browser_path[:], dir)
			refresh_browser(app)
		}
	}
	if rl.GuiButton({x + 156, y, 90, 28}, "Refresh") {
		refresh_browser(app)
	}

	y += 38
	list_h := max(panel.height - (y - panel.y) - 76, 80)
	list_rect := rl.Rectangle{x, y, width, list_h}
	if len(app.entries) == 0 {
		label := "Cannot read directory" if app.list_text_len > 0 else "(no .obj files or folders)"
		gui_label({list_rect.x + 6, list_rect.y + 4, list_rect.width - 12, 22}, label)
	} else {
		layout := list_layout(list_rect, len(app.entries), LIST_ROW_H, &app.list_scroll, &app.list_scrolling)
		if layout.clicked >= 0 {
			app.list_active = c.int(layout.clicked)
			open_browser_entry(app)
			return
		}

		rl.BeginScissorMode(i32(layout.rect.x), i32(layout.rect.y), i32(layout.rect.width), i32(layout.rect.height))
		font := ui_font(app)
		row_text: [PATH_CAP]u8
		for row in 0 ..< layout.visible {
			index := layout.scroll + row
			if index >= len(app.entries) {
				break
			}
			row_rect := rl.Rectangle{layout.rect.x, layout.rect.y + f32(row) * LIST_ROW_H, layout.rect.width, LIST_ROW_H}
			if index == int(app.list_active) {
				rl.DrawRectangleRec(row_rect, rl.Color{62, 84, 118, 255})
			}
			entry := app.entries[index]
			_ = fmt.bprintf(row_text[:], "%s %s", entry.is_dir ? "[DIR]" : "[OBJ]", entry.name)
			rl.DrawTextEx(font, to_cstr(row_text[:]), {row_rect.x + 6, row_rect.y + 3}, UI_SMALL_TEXT_SIZE, 0, rl.Color{205, 215, 230, 255})
		}
		rl.EndScissorMode()
		draw_vscrollbar(layout, len(app.entries))
	}

	y += list_h + 10
	selected := app.selected_obj
	if selected == "" {
		selected = "(none selected)"
	}
	selected_buf: [PATH_CAP]u8
	rl.GuiLabelButton({x, y, width, 28}, cstr(selected, selected_buf[:]))
}

draw_run_panel :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 18
	y := panel.y + 40
	width := panel.width - 36

	gui_label({x, y, width, 22}, "Selected OBJ")
	y += 24
	selected := app.selected_obj
	if selected == "" {
		selected = "(drop a file or choose one on the left)"
	}
	gui_label({x, y, width, 24}, selected)

	y += 32
	draw_drop_zone(app, {x, y, width, 58})
	y += 70

	gui_label({x, y, 150, 22}, "Output directory")
	output_rect := rl.Rectangle{x + 156, y, width - 156, 28}
	if app.output_edit {
		_ = paste_clipboard(app.output_dir[:])
	}
	if rl.GuiTextBox(output_rect, to_cstr(app.output_dir[:]), c.int(len(app.output_dir) - 1), app.output_edit) {
		app.output_edit = !app.output_edit
	}
	if app.output_edit && rl.IsKeyPressed(.ENTER) {
		app.output_edit = false
	}
	y += 38

	if rl.GuiButton({x, y, width, 36}, "Run compression + both decoders") {
		app.path_edit = false
		run_all(app)
		return
	}
	y += 48

	gui_label({x, y, width, 22}, "Generated traces and meshes")
	y += 26
	if len(app.results.results) == 0 {
		gui_label({x, y, width, 22}, "No runs yet.")
		return
	}

	for r, i in app.results.results {
		state := "OK" if r.ok else "FAILED"
		label_buf: [PATH_CAP]u8
		label := fmt.bprintf(label_buf[:], "%-16s %-6s %4d events  %d issues", r.label, state, len(r.log.events), len(r.log.issues))
		rl.GuiPanel({x, y, width, 30}, "")
		gui_label({x + 8, y + 5, width - 110, 20}, label)
		if len(r.log.events) > 0 && rl.GuiButton({x + width - 96, y + 2, 92, 26}, "View") {
			app.has_results = true
			app.screen = .VIS
			select_result(app, int(i))
			return
		}
		y += 34
		if r.error_message != "" {
			gui_label({x + 10, y, width - 20, 20}, r.error_message)
			y += 22
		}
		if y > panel.y + panel.height - 40 {
			gui_label({x, y, width, 20}, "... more results below")
			return
		}
	}
}

draw_status :: proc(app: ^App, x, y, width: f32) {
	if app.status_len == 0 {
		return
	}
	rl.DrawTextEx(ui_font(app), to_cstr(app.status[:]), {x, y}, UI_SMALL_TEXT_SIZE, 1, rl.Color{190, 215, 235, 255})
}

clear_browser_entries :: proc(app: ^App) {
	for entry in app.entries {
		if entry.name != "" {
			delete(entry.name)
		}
		if entry.path != "" {
			delete(entry.path)
		}
	}
	clear(&app.entries)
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
		app.list_text_len = copy_text(app.list_text[:], "Cannot read directory")
		app.list_active = -1
		set_statusf(app, "Cannot read %s: %v", dir, err)
		return
	}
	defer os.file_info_slice_delete(infos, context.allocator)

	for info in infos {
		if info.name == "." || info.name == ".." {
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
			continue
		}
		append(&app.entries, Browser_Entry{name = name, path = path, is_dir = is_dir})
	}

	sort_entries(app.entries[:])
	app.list_text_len = 0
	app.list_text[0] = 0
	for entry in app.entries {
		append_text(app.list_text[:], &app.list_text_len, "[DIR] " if entry.is_dir else "[OBJ] ")
		append_text(app.list_text[:], &app.list_text_len, entry.name)
		append_text(app.list_text[:], &app.list_text_len, ";")
	}
	app.list_active = 0 if len(app.entries) > 0 else -1
	app.list_scroll = 0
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
	hint_buf: [64]u8
	title := cstr("Drop .obj here", title_buf[:])
	hint := cstr("or paste a full path above", hint_buf[:])
	title_size := f32(UI_TEXT_SIZE)
	hint_size := f32(UI_SMALL_TEXT_SIZE)
	title_w := rl.MeasureTextEx(font, title, title_size, 0).x
	hint_w := rl.MeasureTextEx(font, hint, hint_size, 0).x
	rl.DrawTextEx(font, title, {rect.x + (rect.width - title_w) / 2, rect.y + 10}, title_size, 0, rl.WHITE)
	rl.DrawTextEx(font, hint, {rect.x + (rect.width - hint_w) / 2, rect.y + 34}, hint_size, 0, rl.Color{170, 190, 215, 255})
}

// Raygui's text box consumes typed characters but not the clipboard, so paste
// is handled explicitly for the two path fields.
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
	if os.is_directory(path) {
		_ = copy_text(app.browser_path[:], path)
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

open_browser_entry :: proc(app: ^App) {
	if app.list_active < 0 || int(app.list_active) >= len(app.entries) {
		return
	}
	entry := app.entries[int(app.list_active)]
	if entry.is_dir {
		_ = copy_text(app.browser_path[:], entry.path)
		refresh_browser(app)
		return
	}
	select_file(app, entry.path)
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
