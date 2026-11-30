/*
Edgebreaker visualizer.

Two screens:
  Settings: browse/drop an OBJ, choose an output directory, run every decoder.
  Vis:       replay the generated logs with a 3D mesh, event list and tables.

The app does not spawn the CLI. It uses pkg/runner, which loads the OBJ and
emits offline logs through the public edgebreaker API.
*/
package visualizer

import rr "../../pkg/runner"
import tr "../../pkg/trace"

import "core:c"
import "core:os"
import "core:path/filepath"
import "core:strings"
import rl "vendor:raylib"

Screen :: enum {
	SETTINGS,
	VIS,
}

Browser_Entry :: struct {
	name:   string,
	path:   string,
	is_dir: bool,
}

App :: struct {
	screen: Screen,
	win_width: i32,
	win_height: i32,

	browser_path: [PATH_CAP]u8,
	browser_path_len: int,
	output_dir: [PATH_CAP]u8,
	output_dir_len: int,
	path_edit: bool,
	output_edit: bool,

	entries: [dynamic]Browser_Entry,
	list_text: [LIST_TEXT_CAP]u8,
	list_text_len: int,
	list_scroll: c.int,
	list_active: c.int,

	event_text: [LIST_TEXT_CAP]u8,
	event_text_len: int,
	event_scroll: c.int,
	event_active: c.int,

	selected_obj: string,
	results: rr.Results,
	results_live: bool,
	has_results: bool,
	result_index: int,
	right_tab: int,

	playback: Playback,
	orbit: Orbit,

	status: [STATUS_CAP]u8,
	status_len: int,
}

main :: proc() {
	app: App
	init_app(&app)
	defer cleanup_app(&app)

	rl.InitWindow(app.win_width, app.win_height, "Edgebreaker Visualizer")
	rl.SetWindowState(rl.ConfigFlags{.WINDOW_RESIZABLE})
	rl.SetTargetFPS(60)
	defer rl.CloseWindow()
	apply_style()

	for !rl.WindowShouldClose() {
		if rl.IsWindowResized() {
			app.win_width = rl.GetScreenWidth()
			app.win_height = rl.GetScreenHeight()
		}

		handle_dropped_files(&app)
		handle_global_keys(&app)
		if app.screen == .VIS {
			update_vis(&app)
		}

		rl.BeginDrawing()
		rl.ClearBackground(rl.Color{16, 20, 28, 255})

		switch app.screen {
		case .SETTINGS:
			draw_settings(&app)
		case .VIS:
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
	app.list_active = -1
	app.event_active = -1
	app.event_scroll = 0
	app.result_index = -1

	home, home_err := os.user_home_dir(context.allocator)
	home_path := home
	if home_err != nil || home == "" {
		home_path = "."
	}
	app.browser_path_len = copy_text(app.browser_path[:], home_path)
	if home_err == nil && home != "" {
		delete(home)
	}

	cache, cache_err := os.user_cache_dir(context.allocator)
	out_path := "ebk-vis-out"
	joined: string = ""
	if cache_err == nil && cache != "" {
		joined, _ = filepath.join({cache, "ebk-vis"}, context.allocator)
		if joined != "" {
			out_path = joined
		}
	}
	app.output_dir_len = copy_text(app.output_dir[:], out_path)
	if joined != "" {
		delete(joined)
	}
	if cache_err == nil && cache != "" {
		delete(cache)
	}

	app.entries = make([dynamic]Browser_Entry, 0, 64)
	refresh_browser(app)
	init_playback(&app.playback)
	init_orbit(&app.orbit)
	set_status(app, "Select an .obj file, then run compression and both decoders.")
}

cleanup_app :: proc(app: ^App) {
	if app == nil {
		return
	}
	if app.selected_obj != "" {
		delete(app.selected_obj)
	}
	for entry in app.entries {
		if entry.name != "" {
			delete(entry.name)
		}
		if entry.path != "" {
			delete(entry.path)
		}
	}
	delete(app.entries)
	if app.results_live {
		rr.destroy_results(&app.results)
	}
	destroy_playback(&app.playback)
}

apply_style :: proc() {
	rl.GuiSetStyle(.DEFAULT, c.int(rl.GuiDefaultProperty.TEXT_SIZE), 16)
	rl.GuiSetStyle(.LISTVIEW, c.int(rl.GuiListViewProperty.LIST_ITEMS_HEIGHT), 22)
}

handle_global_keys :: proc(app: ^App) {
	editing := app.path_edit || app.output_edit
	if editing {
		return
	}
	if rl.IsKeyPressed(.R) && app.screen == .VIS {
		init_orbit(&app.orbit)
		if r := current_result(app); r != nil {
			if len(r.mesh.pos) > 0 {
				frame_mesh(&app.orbit, &r.mesh)
			}
		}
	}
	if app.screen != .VIS || !app.has_results {
		return
	}
	if rl.IsKeyPressed(.SPACE) {
		app.playback.playing = !app.playback.playing
	}
	if rl.IsKeyPressed(.ENTER) {
		app.playback.playing = false
		advance_playback(&app.playback, current_log(app))
	}
	if rl.IsKeyPressed(.BACKSPACE) {
		app.playback.playing = false
		if app.playback.cursor > 0 {
			seek_playback(&app.playback, current_log(app), app.playback.cursor - 1)
		}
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
	path, err := strings.clone_from_cstring(files.paths[0])
	if err == nil {
		select_file(app, path)
		delete(path)
	}
}

update_vis :: proc(app: ^App) {
	if !app.has_results {
		return
	}
	update_playback(&app.playback, current_log(app), rl.GetFrameTime())
}

current_result :: proc(app: ^App) -> ^rr.Result {
	if app == nil || !app.has_results || app.result_index < 0 || app.result_index >= len(app.results.results) {
		return nil
	}
	return &app.results.results[app.result_index]
}

current_log :: proc(app: ^App) -> tr.Log {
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
	r := &app.results.results[index]
	reset_playback(&app.playback, r.log)
	if len(r.mesh.pos) > 0 {
		frame_mesh(&app.orbit, &r.mesh)
	}
	set_statusf(app, "Showing %s: %d events, %d issues.", r.label, len(r.log.events), len(r.log.issues))
}

run_all :: proc(app: ^App) {
	if app.selected_obj == "" {
		set_status(app, "Choose an .obj file first.")
		return
	}
	if app.results_live {
		rr.destroy_results(&app.results)
	}
	app.results = rr.run(app.selected_obj, buffer_string(app.output_dir[:]))
	app.results_live = true
	app.has_results = app.results.ok && len(app.results.results) > 0
	if !app.has_results {
		message := app.results.error_message
		if message == "" {
			message = "run failed"
		}
		set_statusf(app, "Run failed: %s", message)
		return
	}

	chosen := 0
	for r, i in app.results.results {
		if r.ok && len(r.log.events) > 0 {
			chosen = i
			break
		}
	}
	app.screen = .VIS
	select_result(app, chosen)
}

select_file :: proc(app: ^App, path: string) {
	if !is_obj_path(path) {
		set_status(app, "Only .obj files can be visualized.")
		return
	}
	if app.selected_obj != "" {
		delete(app.selected_obj)
	}
	app.selected_obj = strings.clone(path, context.allocator) or_else ""

	dir := os.dir(path)
	if dir != "" {
		app.browser_path_len = copy_text(app.browser_path[:], dir)
		refresh_browser(app)
	}
	set_statusf(app, "Selected %s", path)
}

buffer_string :: proc(buf: []u8) -> string {
	n := 0
	for n < len(buf) && buf[n] != 0 {
		n += 1
	}
	return string(buf[:n])
}

is_obj_path :: proc(path: string) -> bool {
	switch os.ext(path) {
	case ".obj", ".OBJ", ".Obj", ".oBj":
		return true
	case:
		return false
	}
}
