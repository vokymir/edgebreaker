package visualizer

import eb "../../edgebreaker"

import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import rl "vendor:raylib"

draw_settings :: proc(app: ^App) {
	w := f32(app.win_width)
	h := f32(app.win_height)

	rl.GuiLabel({28, 20, 700, 34}, "Edgebreaker Visualizer - Settings")
	rl.GuiLabel({28, 52, 900, 24}, "Pick any .obj file, run compression and both decoders, then choose a trace to replay.")

	browser := rl.Rectangle{28, 90, min(650, w * 0.52), h - 140}
	details := rl.Rectangle{browser.x + browser.width + 18, 90, w - (browser.x + browser.width + 18) - 28, h - 140}

	rl.GuiPanel(browser, "OBJ browser")
	draw_browser(app, browser)

	rl.GuiPanel(details, "Run")
	draw_run_panel(app, details)

	draw_status(app, 20, h - 34, w - 40)
}

draw_browser :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 18
	y := panel.y + 42
	width := panel.width - 36

	rl.GuiLabel({x, y, 90, 22}, "Directory")
	if rl.GuiTextBox(
		{x + 92, y, width - 92, 28},
		to_cstr(app.browser_path[:]),
		c.int(len(app.browser_path) - 1),
		app.path_edit,
	) {
		app.path_edit = !app.path_edit
	}
	if app.path_edit && rl.IsKeyPressed(.ENTER) {
		app.path_edit = false
		commit_browser_path(app)
	}

	y += 38
	if rl.GuiButton({x, y, 70, 28}, "Go") {
		app.path_edit = false
		commit_browser_path(app)
	}
	if rl.GuiButton({x + 78, y, 70, 28}, "Up") {
		dir := os.dir(buffer_string(app.browser_path[:]))
		if dir != "" {
			set_buffer(app.browser_path[:], dir)
			refresh_browser(app)
		}
	}
	if rl.GuiButton({x + 156, y, 96, 28}, "Refresh") {
		refresh_browser(app)
	}

	y += 38
	list_h := max(panel.height - (y - panel.y) - 76, 80)
	old_active := app.list_active
	rl.GuiListView(
		{x, y, width, list_h},
		to_cstr(app.list_text[:]),
		&app.list_scroll,
		&app.list_active,
	)
	if int(app.list_active) >= 0 && int(app.list_active) < len(app.entries) {
		if rl.IsMouseButtonPressed(.LEFT) && app.list_active != old_active {
			open_browser_entry(app)
		}
	}

	y += list_h + 10
	selected := app.selected_obj
	if selected == "" {
		selected = "(none selected)"
	}
	buf: [PATH_CAP]u8
	rl.GuiLabelButton({x, y, width, 28}, cstr(selected, buf[:]))
}

draw_run_panel :: proc(app: ^App, panel: rl.Rectangle) {
	x := panel.x + 18
	y := panel.y + 42
	width := panel.width - 36

	rl.GuiLabel({x, y, width, 22}, "Selected OBJ")
	y += 24
	selected_buf: [PATH_CAP]u8
	selected := app.selected_obj
	if selected == "" {
		selected = "(drop a file or choose one on the left)"
	}
	rl.GuiLabel({x, y, width, 24}, cstr(selected, selected_buf[:]))

	y += 34
	rl.GuiLabel({x, y, 140, 22}, "Output directory")
	if rl.GuiTextBox(
		{x + 146, y, width - 146, 28},
		to_cstr(app.output_dir[:]),
		c.int(len(app.output_dir) - 1),
		app.output_edit,
	) {
		app.output_edit = !app.output_edit
	}
	y += 38

	if rl.GuiButton({x, y, width, 36}, "Run compression + both decoders") {
		app.output_edit = false
		run_all(app)
	}
	y += 48

	if len(app.entries) == 0 {
		rl.GuiLabel({x, y, width, 22}, "Tip: folders and .obj files are listed on the left.")
		y += 26
	}
	rl.GuiLabel({x, y, width, 22}, "Generated traces and meshes")
	y += 26

	if !app.results_live || len(app.results.results) == 0 {
		rl.GuiLabel({x, y, width, 22}, "No runs yet.")
		y += 24
	} else {
		for r, i in app.results.results {
			row := rl.Rectangle{x, y, width, 30}
			state := "OK" if r.ok else "FAILED"
			label_buf: [PATH_CAP]u8
			label := fmt_label(r.label, state, len(r.log.events), len(r.log.issues))
			rl.GuiPanel(row, "")
			rl.GuiLabel({x + 8, y + 5, width - 110, 20}, cstr(label, label_buf[:]))
			if rl.GuiButton({x + width - 96, y + 2, 92, 26}, "View") {
				app.has_results = app.results.ok || len(app.results.results) > 0
				app.screen = .VIS
				select_result(app, int(i))
			}
			y += 34
			if r.error_message != "" {
				err_buf: [PATH_CAP]u8
				rl.GuiLabel({x + 10, y, width - 20, 20}, cstr(r.error_message, err_buf[:]))
				y += 22
			}
		}
	}

	y += 12
	rl.GuiLabel({x, y, width, 20}, "Logs are written next to the decoded OBJ files so they can be inspected directly.")
}

fmt_label :: proc(label, state: string, events, issues: int) -> string {
	return fmt.tprintf("%-16s %-6s %4d events  %d issues", label, state, events, issues)
}

draw_status :: proc(app: ^App, x, y, width: f32) {
	if app.status_len == 0 {
		return
	}
	buf: [STATUS_CAP]u8
	copy_text(buf[:], string(app.status[:app.status_len]))
	rl.DrawTextEx(rl.GetFontDefault(), to_cstr(buf[:]), {x, y}, 15, 1, rl.Color{190, 215, 235, 255})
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
		app.browser_path_len = set_buffer(app.browser_path[:], dir)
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
		if !is_dir && !is_obj_path(info.name) {
			continue
		}

		name, name_err := strings.clone(info.name, context.allocator)
		if name_err != nil {
			continue
		}
		path, path_err := filepath.join({dir, info.name}, context.allocator)
		if path_err != nil {
			delete(name)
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

commit_browser_path :: proc(app: ^App) {
	path := buffer_string(app.browser_path[:])
	if os.is_directory(path) {
		app.browser_path_len = set_buffer(app.browser_path[:], path)
		refresh_browser(app)
		return
	}
	if os.is_file(path) && is_obj_path(path) {
		select_file(app, path)
		return
	}
	set_status(app, "Path is neither a directory nor an .obj file.")
}

open_browser_entry :: proc(app: ^App) {
	active := int(app.list_active)
	if active < 0 || active >= len(app.entries) {
		return
	}
	entry := app.entries[active]
	if entry.is_dir {
		app.browser_path_len = set_buffer(app.browser_path[:], entry.path)
		refresh_browser(app)
		return
	}
	select_file(app, entry.path)
}

set_buffer :: proc(buf: []u8, s: string) -> int {
	return copy_text(buf, s)
}
