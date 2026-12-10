package main

import rl "vendor:raylib"

/*
Help panel. Edit HELP_LINES below to fill in the real help text. Each entry is
drawn on its own line inside the panel; keep lines short enough to fit the
default width (about 55 characters at the small UI font).
*/
HELP_LINES := [?]string {
	"placeholder: help content goes here.",
	"",
	"Replace the entries of HELP_LINES in src/ebk_vis_rewrite/help.odin",
	"with the visualizer help text.",
	"",
	"orbit: grab-drag | pan: right-drag | zoom: wheel",
	"R: frame the mesh | F1: event log | Esc: close this panel",
}

HELP_PANEL_W :: f32(560)
HELP_PANEL_H :: f32(420)

// Open the help panel. If it is already open, bring a minimized panel back
// instead of resetting a rectangle the user may have dragged.
open_help_panel :: proc(app: ^App) {
	if app == nil {
		return
	}
	if app.help.open {
		if app.help.minimized {
			app.help.minimized = false
			app.help.rect.height = app.help.full_height
		}
		return
	}

	w := f32(app.win_width)
	h := f32(app.win_height)
	width := min(HELP_PANEL_W, max(w - 40, PANEL_MIN_W))
	height := min(HELP_PANEL_H, max(h - f32(MENU_H) - 80, PANEL_MIN_H))
	rect := rl.Rectangle{(w - width) / 2, f32(MENU_H) + 24, width, height}
	app.help.title = "Help"
	app.help.rect = rect
	app.help.home = rect
	app.help.full_height = height
	app.help.open = true
	app.help.minimized = false
	app.help.dragging = false
	app.help.resizing = false
}

draw_help_panel :: proc(app: ^App, rect: rl.Rectangle) {
	line_h := f32(UI_SMALL_TEXT_SIZE) + 6
	y := rect.y + 4
	text_buf: [256]u8
	for line in HELP_LINES {
		rl.DrawTextEx(
			ui_font(app),
			cstr(line, text_buf[:]),
			{rect.x + 8, y},
			UI_SMALL_TEXT_SIZE,
			1,
			PANEL_TEXT,
		)
		y += line_h
	}

	if rl.GuiButton({rect.x + 8, rect.y + rect.height - 34, 90, 26}, "Close") {
		app.help.open = false
	}
}

/*
Draw the help panel over a screen that does not run the normal panel list
(Settings). The visualizer screen draws it as a regular floating panel.
*/
draw_help_overlay :: proc(app: ^App) {
	if app == nil || !app.help.open {
		return
	}
	mouse := rl.GetMousePosition()
	focused :=
		rl.CheckCollisionPointRec(mouse, app.help.rect) || app.help.dragging || app.help.resizing
	if panel_begin(app, &app.help, focused) {
		draw_help_panel(app, panel_content(&app.help))
	}
}
