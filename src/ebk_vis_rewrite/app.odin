/*
Visualizer rewrite. Kept beside the original visualizer so both can be built
and run on the same mesh while this package grows.

Frame order is deliberately simple: input, update, layout, draw.
*/
package main

import ct "../corner_table"
import ebk "../ebk"

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import rl "vendor:raylib"

Screen :: enum {
	SETTINGS,
	VIS,
}

// A floating panel. `home` is the rectangle from `layout_panels`; the live
// `rect` starts there and may be dragged or resized by the user.
Panel :: struct {
	title:       string,
	// Backing store for per-frame titles such as "symbols 11/24". `title`
	// points into this buffer after `set_panel_title`.
	title_buf:   [96]u8,
	rect:        rl.Rectangle,
	home:        rl.Rectangle,
	open:        bool,
	minimized:   bool,
	full_height: f32,
	dragging:    bool,
	resizing:    bool,
	drag_offset: rl.Vector2,

	// Table/list state. `follow` auto-scrolls to the newest row until the user
	// moves the wheel.
	scroll:     int,
	follow:     bool,
	last_count: int,

	// Double-click tracking for table rows.
	last_click_row:  int,
	last_click_time: f64,

	// Event log: scroll follows the replay cursor until the user moves it.
	last_cursor: int,
}

App :: struct {
	screen:     Screen,
	win_width:  i32,
	win_height: i32,
	font:       Ui_Font,

	obj_path:    [PATH_CAP]u8,
	output_dir:  [PATH_CAP]u8,
	path_edit:   bool,
	output_edit: bool,

	results:      Results,
	results_live: bool,
	has_results:  bool,
	result_index: int,
	result_combo: c.int,
	result_text:  [RESULT_TEXT_CAP]u8,

	viewport:   Panel,
	playback:   Panel,
	symbols:    Panel,
	stack:      Panel,
	vertices:   Panel,
	topology:   Panel,
	components: Panel,
	glues:      Panel,
	holes:      Panel,
	events:     Panel,
	help:       Panel,

	distort_geometry: bool,
	show_clers_colors: bool,
	camera:           Camera,

	show_marks:     bool,
	show_tri_ids:   bool,
	show_tri_orig:  bool,
	show_tri_new:   bool,
	show_vert_ids:  bool,
	show_vert_orig: bool,
	show_vert_new:  bool,
	// Limit id/position labels to elements near the camera target.
	show_only_near_ids: bool,
	// Show the drawn position under each vertex label.
	show_vertex_positions: bool,

	// Developer mode adds the raw event log panel (F1).
	dev_mode:     bool,
	event_focus:  bool,

	// Viewport picking. `pinned_*` survives camera movement; `hover_*` is
	// rebuilt every frame.
	hover_triangle:  int,
	hover_vertex:    int,
	pinned_triangle: int,
	pinned_vertex:   int,
	viewport_pressed: bool,
	press_position:   rl.Vector2,
	last_click_tri:   int,
	last_click_time:  f64,

	// Replay state for the selected result. `replay_ready` distinguishes "no
	// result selected yet" from a valid empty replay.
	replay:            Playback,
	replay_ready:      bool,
	timeline_dragging: bool,

	status:     [STATUS_CAP]u8,
	status_len: int,
}

PANEL_COUNT :: 11

panel_list :: proc(app: ^App) -> [PANEL_COUNT]^Panel {
	return {
		&app.viewport,
		&app.playback,
		&app.symbols,
		&app.stack,
		&app.vertices,
		&app.topology,
		&app.components,
		&app.glues,
		&app.holes,
		&app.events,
		&app.help,
	}
}

main :: proc() {
	app: App
	init_app(&app)
	defer cleanup_app(&app)

	rl.InitWindow(app.win_width, app.win_height, "Edgebreaker Visualizer (rewrite)")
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
		if app.screen == .VIS && app.replay_ready {
			app.replay.distort_geometry = app.distort_geometry
			update_playback(&app.replay, current_log(&app), rl.GetFrameTime())
		}

		rl.BeginDrawing()
		rl.ClearBackground(BACKGROUND)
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
	app.result_index = -1
	app.result_combo = -1
	app.distort_geometry = true
	app.show_clers_colors = true
	app.show_marks = true
	app.hover_triangle = -1
	app.hover_vertex = -1
	app.pinned_triangle = -1
	app.pinned_vertex = -1
	app.last_click_tri = -1
	app.events.last_cursor = -1

	_ = copy_text(app.output_dir[:], "ebk-vis-out")
	init_camera(&app.camera)
	layout_panels(app)
}

cleanup_app :: proc(app: ^App) {
	destroy_playback(&app.replay)
	if app.results_live {
		destroy_results(&app.results)
	}
}

handle_global_keys :: proc(app: ^App) {
	// F1 toggles the raw event log everywhere, including from Settings, so the
	// layout immediately makes room for it (or gives the space back).
	if rl.IsKeyPressed(.F1) {
		app.dev_mode = !app.dev_mode
		if !app.dev_mode {
			app.event_focus = false
		}
		layout_panels(app)
	}
	if app.path_edit || app.output_edit {
		return
	}
	if app.help.open && rl.IsKeyPressed(.ESCAPE) {
		app.help.open = false
		return
	}
	if app.screen == .VIS && rl.IsKeyPressed(.ESCAPE) {
		app.screen = .SETTINGS
	}
	if app.screen == .VIS && rl.IsKeyPressed(.R) {
		frame_camera(&app.camera, current_result_mesh(app), viewport_aspect(app))
	}
	if app.screen == .VIS && app.replay_ready {
		handle_playback_keys(app)
	}
}

handle_playback_keys :: proc(app: ^App) {
	log := current_log(app)
	if len(log.events) == 0 {
		return
	}
	pb := &app.replay

	if rl.IsKeyPressed(.SPACE) {
		pb.playing = !pb.playing
	}
	if rl.IsKeyPressed(.ENTER) {
		pb.playing = false
		advance_playback(pb, log)
	}
	if rl.IsKeyPressed(.BACKSPACE) && pb.cursor >= 0 {
		pb.playing = false
		seek_playback(pb, log, pb.cursor - 1)
	}

	// While the event log has focus, Up/Down walk the trace one event at a
	// time; the playback panel's arrow scrub is suspended.
	if app.event_focus {
		if rl.IsKeyPressed(.UP) && pb.cursor >= 0 {
			pb.playing = false
			seek_playback(pb, log, pb.cursor - 1)
		}
		if rl.IsKeyPressed(.DOWN) {
			pb.playing = false
			advance_playback(pb, log)
		}
		return
	}

	// Arrow keys scrub only while the playback panel is under the pointer, so
	// they stay available to the orbit camera over the viewport.
	mouse := rl.GetMousePosition()
	if !rl.CheckCollisionPointRec(mouse, app.playback.rect) {
		return
	}
	if rl.IsKeyPressed(.RIGHT) {
		pb.playing = false
		advance_playback(pb, log)
	}
	if rl.IsKeyPressed(.LEFT) && pb.cursor >= 0 {
		pb.playing = false
		seek_playback(pb, log, pb.cursor - 1)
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
		defer delete(path)
		if is_obj_path(path) && os.is_file(path) {
			_ = copy_text(app.obj_path[:], path)
			app.path_edit = false
			set_statusf(app, "Selected %s", path)
			return
		}
	}
	set_status(app, "Dropped item is not an existing .obj file.")
}

current_result :: proc(app: ^App) -> ^Result {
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

current_log :: proc(app: ^App) -> ebk.Trace_Log {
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
	app.has_results = true
	r := &app.results.results[index]
	frame_camera(&app.camera, &r.mesh, viewport_aspect(app))

	destroy_playback(&app.replay)
	init_playback(&app.replay)
	if len(r.log.events) > 0 {
		reset_playback(&app.replay, r.log)
		app.replay_ready = true
	} else {
		app.replay_ready = false
	}
	layout_panels(app)
	set_statusf(app, "Showing %s: %d events, %d issues.", r.label, len(r.log.events), len(r.log.issues))
}

run_all :: proc(app: ^App) {
	source := buffer_string(app.obj_path[:])
	if source == "" {
		set_status(app, "Paste or drop an .obj file first.")
		return
	}
	if !is_obj_path(source) {
		set_statusf(app, "Not an .obj file: %s", source)
		return
	}
	if !os.is_file(source) {
		set_statusf(app, "OBJ file not found: %s", source)
		return
	}
	if app.results_live {
		destroy_results(&app.results)
	}
	app.results = run_obj(source, buffer_string(app.output_dir[:]))
	app.results_live = true
	app.has_results = len(app.results.results) > 0
	build_result_text(app)

	chosen := default_result_index(app.results)
	if chosen < 0 {
		message := app.results.error_message
		if message == "" {
			message = "no decoder produced a trace"
		}
		set_statusf(app, "Run failed: %s", message)
		return
	}
	select_result(app, chosen)
	set_statusf(
		app,
		"Run complete: %d result(s), showing %s.",
		len(app.results.results),
		app.results.results[chosen].label,
	)
}

build_result_text :: proc(app: ^App) {
	app.result_text = {}
	used := 0
	for r, i in app.results.results {
		if i > 0 {
			append_text(app.result_text[:], &used, ";")
		}
		append_text(app.result_text[:], &used, r.label)
	}
}

set_status :: proc(app: ^App, message: string) {
	if app == nil {
		return
	}
	app.status_len = copy_text(app.status[:], message)
}

set_statusf :: proc(app: ^App, format: string, args: ..any) {
	set_status(app, fmt.tprintf(format, ..args))
}
