package main

import vis "../"

import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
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

	rl.GuiLabel({x, y, 90, 22}, "Directory")
	path_rect := rl.Rectangle{x + 92, y, width - 92, 28}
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
	_ = rl.GuiListView(list_rect, to_cstr(app.list_text[:]), &app.list_scroll, &app.list_active)
	// Use the clicked row directly: GuiListView only reports changes to `active`,
	// so clicking the highlighted row would otherwise do nothing.
	if rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, list_rect) &&
	   mouse.x < list_rect.x + list_rect.width - 12 {
		row := int((mouse.y - list_rect.y - 1) / LIST_ROW_H) + int(app.list_scroll)
		if row >= 0 && row < len(app.entries) {
			app.list_active = c.int(row)
			open_browser_entry(app)
		}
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

	rl.GuiLabel({x, y, width, 22}, "Selected OBJ")
	y += 24
	selected := app.selected_obj
	if selected == "" {
		selected = "(drop a file or choose one on the left)"
	}
	selected_buf: [PATH_CAP]u8
	rl.GuiLabel({x, y, width, 24}, cstr(selected, selected_buf[:]))

	y += 34
	rl.GuiLabel({x, y, 140, 22}, "Output directory")
	output_rect := rl.Rectangle{x + 146, y, width - 146, 28}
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

	rl.GuiLabel({x, y, width, 22}, "Generated traces and meshes")
	y += 26
	if len(app.results.results) == 0 {
		rl.GuiLabel({x, y, width, 22}, "No runs yet.")
		return
	}

	for r, i in app.results.results {
		label_buf: [PATH_CAP]u8
		state := "OK" if r.ok else "FAILED"
		label := fmt.tprintf("%-16s %-6s %4d events  %d issues", r.label, state, len(r.log.events), len(r.log.issues))
		rl.GuiPanel({x, y, width, 30}, "")
		rl.GuiLabel({x + 8, y + 5, width - 110, 20}, cstr(label, label_buf[:]))
		if len(r.log.events) > 0 && rl.GuiButton({x + width - 96, y + 2, 92, 26}, "View") {
			app.has_results = true
			app.screen = .VIS
			select_result(app, int(i))
			return
		}
		y += 34
		if r.error_message != "" {
			err_buf: [PATH_CAP]u8
			rl.GuiLabel({x + 10, y, width - 20, 20}, cstr(r.error_message, err_buf[:]))
			y += 22
		}
		if y > panel.y + panel.height - 40 {
			rl.GuiLabel({x, y, width, 20}, "... more results below")
			return
		}
	}
}

draw_status :: proc(app: ^App, x, y, width: f32) {
	if app.status_len == 0 {
		return
	}
	buf: [STATUS_CAP]u8
	copy_text(buf[:], string(app.status[:app.status_len]))
	rl.DrawTextEx(rl.GetFontDefault(), to_cstr(buf[:]), {x, y}, 14, 1, rl.Color{190, 215, 235, 255})
}

refresh_browser :: proc(app: ^App) {
	for entry in app.entries {
		if entry.name != "" {
			delete(entry.name)
		}
		if entry.path != "" {
			delete(entry.path)
		}
	}
	clear(&app.entries)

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

commit_browser_path :: proc(app: ^App) {
	path := buffer_string(app.browser_path[:])
	if os.is_directory(path) {
		_ = copy_text(app.browser_path[:], path)
		refresh_browser(app)
		return
	}
	if os.is_file(path) && vis.is_obj_path(path) {
		select_file(app, path)
		return
	}
	set_status(app, "Path is neither a directory nor an .obj file.")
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
	for i in 1 ..< len(entries) {
		key := entries[i]
		j := i - 1
		for j >= 0 && entry_before(key, entries[j]) {
			entries[j + 1] = entries[j]
			j -= 1
		}
		entries[j + 1] = key
	}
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
