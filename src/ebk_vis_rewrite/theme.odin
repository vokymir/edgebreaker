package main

import "core:c"
import rl "vendor:raylib"

MENU_H :: 46
GAP :: f32(10)
TITLE_H :: f32(34)
// The playback panel has a fixed, content-sized height: transport buttons,
// timeline and speed slider.
PLAYBACK_PANEL_H :: f32(122)
PATH_CAP :: 1024
STATUS_CAP :: 512
RESULT_TEXT_CAP :: 512
UI_TEXT_SIZE :: 20
UI_SMALL_TEXT_SIZE :: 18
LIST_ROW_H :: 30
// Replay starts from a small deterministic offset per vertex, proportional to
// the framed scene. Kept subtle so undecoded triangles still read as mesh.
DISPLAY_JITTER_FRACTION :: f32(0.04)

BACKGROUND :: rl.Color{238, 242, 246, 255}
MENU_BG :: rl.Color{246, 248, 251, 255}
PANEL_BG :: rl.Color{246, 248, 251, 248}
PANEL_TITLE_BG :: rl.Color{228, 234, 242, 255}
PANEL_BORDER :: rl.Color{150, 164, 184, 255}
PANEL_TEXT :: rl.Color{36, 44, 58, 255}
STATUS_TEXT :: rl.Color{60, 72, 90, 255}
VIEWPORT_BG :: rl.Color{250, 250, 247, 255}
FACE_COLOR :: rl.Color{232, 236, 242, 255}
FACE_CONTEXT :: rl.Color{232, 236, 242, 40}
// Already-decoded components stay on screen but fade behind the active one.
COMPONENT_GHOST_FACE :: rl.Color{200, 212, 230, 60}
COMPONENT_GHOST_EDGE :: rl.Color{140, 158, 186, 110}
FREE_LEFT_COLOR :: rl.Color{32, 156, 96, 255}
FREE_RIGHT_COLOR :: rl.Color{42, 112, 214, 255}
ZIP_FLASH_COLOR :: rl.Color{236, 42, 72, 255}
FACE_HOVER :: rl.Color{198, 204, 212, 255}
EDGE_COLOR :: rl.Color{120, 132, 150, 255}

// CLERS face colors. Only already-processed triangles get these.
CLERS_C :: rl.Color{255, 226, 140, 255}
CLERS_L :: rl.Color{170, 220, 170, 255}
CLERS_E :: rl.Color{255, 185, 170, 255}
CLERS_R :: rl.Color{170, 205, 245, 255}
CLERS_S :: rl.Color{220, 190, 245, 255}

// Face inset keeps a visible gap between triangles so edges read clearly.
TRIANGLE_FACE_INSET :: f32(0.965)
BOUNDARY_EDGE :: rl.Color{40, 44, 52, 255}
MARK_UNVISITED :: rl.Color{50, 56, 66, 255}
MARK_VISITED :: rl.Color{220, 120, 30, 255}
MARK_HOLE :: rl.Color{70, 160, 100, 255}
CURRENT_VERTEX :: rl.Color{255, 210, 40, 255}
CURRENT_CORNER :: rl.Color{220, 80, 180, 255}
LABEL_BG :: rl.Color{250, 250, 247, 225}
LABEL_TEXT :: rl.Color{36, 44, 58, 255}
SAVED_BG :: rl.Color{236, 246, 238, 248}
SAVED_TITLE :: rl.Color{214, 232, 218, 255}
TEMP_BG :: rl.Color{248, 242, 232, 248}
TEMP_TITLE :: rl.Color{238, 228, 208, 255}
PHASE_SETUP :: rl.Color{210, 216, 226, 255}
PHASE_MARKING :: rl.Color{110, 156, 206, 255}
PHASE_CONNECTIVITY :: rl.Color{120, 186, 150, 255}
PHASE_GEOMETRY :: rl.Color{222, 178, 106, 255}

/*
The UI font is embedded so the executable does not depend on a system font or
the working directory. IBM Plex Mono is under the SIL Open Font License; see
assets/fonts/OFL.txt.
*/
FONT_DATA :: #load("../../assets/fonts/IBMPlexMono-Regular.ttf")
FONT_BASE_SIZE :: 40

Ui_Font :: struct {
	font:   rl.Font,
	loaded: bool,
}

init_font :: proc(f: ^Ui_Font) {
	codepoints: [190]rune
	n := 0
	for cp in 32 ..= 126 {
		codepoints[n] = rune(cp)
		n += 1
	}
	for cp in 161 ..= 255 {
		codepoints[n] = rune(cp)
		n += 1
	}

	f.font = rl.LoadFontFromMemory(
		".ttf",
		raw_data(FONT_DATA),
		c.int(len(FONT_DATA)),
		FONT_BASE_SIZE,
		&codepoints[0],
		c.int(len(codepoints)),
	)
	f.loaded = rl.IsFontValid(f.font)
	if !f.loaded {
		f.font = rl.GetFontDefault()
	} else {
		rl.SetTextureFilter(f.font.texture, .BILINEAR)
	}
}

destroy_font :: proc(f: ^Ui_Font) {
	if f.loaded {
		rl.UnloadFont(f.font)
		f.loaded = false
		f.font = rl.GetFontDefault()
	}
}

ui_font :: proc(app: ^App) -> rl.Font {
	return app.font.font
}

apply_style :: proc(app: ^App) {
	rl.GuiSetFont(ui_font(app))
	rl.GuiSetStyle(.DEFAULT, c.int(rl.GuiDefaultProperty.TEXT_SIZE), UI_TEXT_SIZE)
	rl.GuiSetStyle(.LISTVIEW, c.int(rl.GuiListViewProperty.LIST_ITEMS_HEIGHT), LIST_ROW_H)
}
