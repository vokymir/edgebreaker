/*
Edgebreaker visualizer GUI.

`ebk_vis` owns compression orchestration and trace replay; this executable only
owns windows, input and drawing. All panels float inside the main window and can
be closed/reopened from the top menu.
*/
package main

import vis "../"
import ct "../../corner_table"

import "core:c"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import rl "vendor:raylib"

Screen :: enum {
	SETTINGS,
	VIS,
}

Panel :: struct {
	title:     string,
	rect:      rl.Rectangle,
	full_h:    f32,
	open:      bool,
	minimized: bool,
	dragging:  bool,
	resizing:  bool,
	drag_off:  rl.Vector2,
}

// One floating window per algorithm table. Values live in Playback::tables;
// only geometry and scroll state live here.
Alg_Window :: struct {
	name:      string,
	panel:     Panel,
	scroll:    c.int,
	scrolling: bool,
}

App :: struct {
	screen:    Screen,
	win_width: i32,
	win_height: i32,

	obj_path:    [PATH_CAP]u8,
	output_dir:  [PATH_CAP]u8,
	path_edit:   bool,
	output_edit: bool,

	browser_path:      [PATH_CAP]u8,
	browser_entries:   [dynamic]Browser_Entry,
	browser_scroll:    c.int,
	browser_scrolling: bool,

	event_scroll:      c.int,
	event_cursor_seen: int,
	event_focus:       bool,
	event_scrolling:   bool,
	dev_mode:          bool,

	results:       vis.Results,
	results_live:  bool,
	has_results:   bool,
	result_index:  int,
	result_combo:  c.int,
	result_text:   [COMBO_CAP]u8,
	result_text_len: int,

	viewport:        Panel,
	playback:        Panel,
	tables:          Panel,
	events:          Panel,
	table_scroll:    c.int,
	table_scrolling: bool,
	alg_windows:     [dynamic]Alg_Window,
	playback_state:  vis.Playback,
	camera:          Camera,
	op_colors:       bool,

	show_triangle_ids: bool,
	show_vertex_ids:   bool,
	show_vertex_marks: bool,
	// Scratch bitmap: a vertex gets an ID label when at least one incident
	// triangle is currently visible.
	vertex_visible:    [dynamic]bool,

	status:     [STATUS_CAP]u8,
	status_len: int,

	font: Ui_Font,
}

MENU_H :: 46

main :: proc() {
	app: App
	init_app(&app)
	defer cleanup_app(&app)

	rl.InitWindow(app.win_width, app.win_height, "Edgebreaker Visualizer")
	defer rl.CloseWindow()
	init_font(&app.font)
	defer destroy_font(&app.font)
	rl.SetWindowState(rl.ConfigFlags{.WINDOW_RESIZABLE})
	rl.SetTargetFPS(60)
	apply_style(&app)

	for !rl.WindowShouldClose() {
		if rl.IsWindowResized() {
			app.win_width = rl.GetScreenWidth()
			app.win_height = rl.GetScreenHeight()
			clamp_all_panels(&app)
		}

		handle_dropped_files(&app)
		handle_global_keys(&app)
		if app.screen == .VIS {
			vis.update_playback(&app.playback_state, current_log(&app), rl.GetFrameTime())
		}

		rl.BeginDrawing()
		rl.ClearBackground(rl.Color{16, 20, 28, 255})
		if app.screen == .SETTINGS {
			draw_settings(&app)
		} else {
			draw_vis(&app)
		}
		rl.EndDrawing()
	}
}

init_app :: proc(app: ^App) {
	app^ = {}
	app.screen = .SETTINGS
	app.win_width = 1280
	app.win_height = 800
	app.event_cursor_seen = -1
	app.result_index = -1
	app.result_combo = -1
	app.show_vertex_marks = true

	cache, cache_err := os.user_cache_dir(context.allocator)
	out_path := "ebk-vis-out"
	joined := ""
	if cache_err == nil && cache != "" {
		joined, _ = filepath.join({cache, "ebk-vis"}, context.allocator)
		if joined != "" {
			out_path = joined
		}
	}
	_ = copy_text(app.output_dir[:], out_path)
	if joined != "" {
		delete(joined)
	}
	if cache_err == nil && cache != "" {
		delete(cache)
	}

	// Start in ./assets when the visualizer is launched from the repository
	// root; otherwise fall back to the user's home directory.
	start_dir := "."
	if os.is_directory("assets") {
		start_dir = "assets"
	} else {
		home, home_err := os.user_home_dir(context.allocator)
		if home_err == nil && home != "" {
			start_dir = home
			defer delete(home)
		}
	}
	_ = copy_text(app.browser_path[:], start_dir)
	refresh_browser(app)

	w, h := f32(app.win_width), f32(app.win_height)
	init_panel(&app.viewport, "Viewport", 16, MENU_H + 8, w * 0.56, h - MENU_H - 56)
	init_panel(&app.playback, "Playback", w * 0.58, MENU_H + 8, w * 0.40, 158)
	tables_h := clamp(h * 0.32, 200, 320)
	init_panel(&app.tables, "Replayed tables", app.playback.rect.x, app.playback.rect.y + 168, app.playback.rect.width, tables_h)
	events_y := app.tables.rect.y + app.tables.rect.height + 10
	init_panel(&app.events, "Event log", app.playback.rect.x, events_y, app.playback.rect.width, max(h - events_y - 40, 140))

	vis.init_playback(&app.playback_state)
	init_camera(&app.camera)
	set_status(app, "Paste or drop an .obj file, then run compression and both decoders.")
}

cleanup_app :: proc(app: ^App) {
	if app.results_live {
		vis.destroy_results(&app.results)
	}
	for &window in app.alg_windows {
		delete(window.name)
	}
	delete(app.alg_windows)
	delete(app.vertex_visible)
	clear_browser_entries(app)
	delete(app.browser_entries)
	vis.destroy_playback(&app.playback_state)
}

apply_style :: proc(app: ^App) {
	rl.GuiSetFont(ui_font(app))
	rl.GuiSetStyle(.DEFAULT, c.int(rl.GuiDefaultProperty.TEXT_SIZE), UI_TEXT_SIZE)
	rl.GuiSetStyle(.LISTVIEW, c.int(rl.GuiListViewProperty.LIST_ITEMS_HEIGHT), LIST_ROW_H)
}

handle_global_keys :: proc(app: ^App) {
	if app.screen == .VIS && rl.IsKeyPressed(.ESCAPE) {
		app.screen = .SETTINGS
		return
	}
	if rl.IsKeyPressed(.F1) {
		app.dev_mode = !app.dev_mode
		if !app.dev_mode {
			app.event_focus = false
		}
	}
	if app.path_edit || app.output_edit {
		return
	}

	if app.screen == .VIS && rl.IsKeyPressed(.R) {
		frame_camera(&app.camera, current_result_mesh(app), viewport_aspect(app))
	}
	if app.screen != .VIS || !app.has_results {
		return
	}
	if !app.dev_mode || !app.events.open || app.events.minimized {
		app.event_focus = false
	}
	if app.event_focus {
		// Up/Down walk the trace while the event list has focus; the camera
		// arrows stay out of the way until focus moves elsewhere.
		if rl.IsKeyPressed(.UP) {
			app.playback_state.playing = false
			vis.seek_playback(&app.playback_state, current_log(app), app.playback_state.cursor - 1)
		}
		if rl.IsKeyPressed(.DOWN) {
			app.playback_state.playing = false
			vis.seek_playback(&app.playback_state, current_log(app), app.playback_state.cursor + 1)
		}
	}
	if rl.IsKeyPressed(.SPACE) {
		app.playback_state.playing = !app.playback_state.playing
	}
	if rl.IsKeyPressed(.ENTER) {
		app.playback_state.playing = false
		vis.advance_playback(&app.playback_state, current_log(app))
	}
	if rl.IsKeyPressed(.BACKSPACE) && app.playback_state.cursor > 0 {
		app.playback_state.playing = false
		vis.seek_playback(&app.playback_state, current_log(app), app.playback_state.cursor - 1)
	}
}

handle_dropped_files :: proc(app: ^App) {
	if !rl.IsFileDropped() {
		return
	}
	files := rl.LoadDroppedFiles()
	defer rl.UnloadDroppedFiles(files)
	if int(files.count) == 0 || files.paths == nil {
		return
	}
	for i in 0 ..< int(files.count) {
		path, err := strings.clone_from_cstring(files.paths[i])
		if err != nil {
			continue
		}
		if vis.is_obj_path(path) && os.is_file(path) {
			select_file(app, path)
			if int(files.count) > 1 {
				set_statusf(app, "Selected %s (first .obj of %d dropped files).", path, files.count)
			}
			delete(path)
			return
		}
		delete(path)
	}
	set_status(app, "Dropped item is not an existing .obj file.")
}

current_result :: proc(app: ^App) -> ^vis.Result {
	if app == nil || app.result_index < 0 || app.result_index >= len(app.results.results) {
		return nil
	}
	return &app.results.results[app.result_index]
}

current_result_mesh :: proc(app: ^App) -> ^ct.Corner_Table {
	if r := current_result(app); r != nil {
		return &r.mesh
	}
	return nil
}

current_log :: proc(app: ^App) -> vis.Trace_Log {
	if r := current_result(app); r != nil {
		return r.log
	}
	return {}
}

select_result :: proc(app: ^App, index: int) {
	if index < 0 || index >= len(app.results.results) {
		return
	}
	app.result_index = index
	app.result_combo = c.int(index)
	r := &app.results.results[index]
	vis.reset_playback(&app.playback_state, r.log)
	app.event_scroll = 0
	app.event_cursor_seen = -1
	frame_camera(&app.camera, &r.mesh, viewport_aspect(app))
	set_statusf(app, "Showing %s: %d events, %d issues.", r.label, len(r.log.events), len(r.log.issues))
}

run_all :: proc(app: ^App) {
	source := buffer_string(app.obj_path[:])
	if source == "" {
		set_status(app, "Paste or drop an .obj file first.")
		return
	}
	if !vis.is_obj_path(source) {
		set_statusf(app, "Not an .obj file: %s", source)
		return
	}
	if !os.is_file(source) {
		set_statusf(app, "OBJ file not found: %s", source)
		return
	}
	app.path_edit = false
	app.output_edit = false
	if app.results_live {
		vis.destroy_results(&app.results)
	}
	app.results = vis.run(source, buffer_string(app.output_dir[:]))
	app.results_live = true
	app.has_results = len(app.results.results) > 0
	build_result_text(app)

	chosen := vis.default_result_index(app.results)
	if chosen < 0 {
		message := app.results.error_message
		if message == "" {
			message = "no decoder produced a trace"
		}
		set_statusf(app, "Run failed: %s", message)
		return
	}

	// Stay on the run screen so the options and the generated results stay
	// visible; the user opens a replay explicitly with "View" or "Replay".
	select_result(app, chosen)
	set_statusf(
		app,
		"Run complete. %d replay%s ready; choose View to open one.",
		len(app.results.results),
		len(app.results.results) == 1 ? "" : "s",
	)
}

build_result_text :: proc(app: ^App) {
	app.result_text_len = 0
	for r, i in app.results.results {
		if i > 0 {
			append_text(app.result_text[:], &app.result_text_len, ";")
		}
		append_text(app.result_text[:], &app.result_text_len, r.label)
	}
}

select_file :: proc(app: ^App, path: string) {
	if !vis.is_obj_path(path) {
		set_statusf(app, "Not an .obj file: %s", path)
		return
	}
	if !os.is_file(path) {
		set_statusf(app, "OBJ file not found: %s", path)
		return
	}
	// `path` may alias browser_path or obj_path; clone it before changing
	// either buffer, then keep the browser on the selected file's directory.
	owned := strings.clone(path, context.allocator) or_else ""
	if owned == "" {
		set_status(app, "Could not copy the selected path.")
		return
	}
	defer delete(owned)

	_ = copy_text(app.obj_path[:], owned)
	app.path_edit = false
	if dir := os.dir(owned); dir != "" {
		_ = copy_text(app.browser_path[:], dir)
	}
	refresh_browser(app)
	set_statusf(app, "Selected %s", owned)
}

set_status :: proc(app: ^App, message: string) {
	if app == nil {
		return
	}
	app.status_len = copy_text(app.status[:], message)
}

set_statusf :: proc(app: ^App, format_string: string, args: ..any) {
	set_status(app, fmt.tprintf(format_string, ..args))
}
