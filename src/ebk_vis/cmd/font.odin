package main

import "core:c"
import rl "vendor:raylib"

/*
The UI font is embedded into the executable so the visualizer does not depend
on a system font or on the current working directory. IBM Plex Mono is licensed
under the SIL Open Font License; see assets/fonts/OFL.txt.
*/
FONT_DATA :: #load("../../../assets/fonts/IBMPlexMono-Regular.ttf")
FONT_BASE_SIZE :: 32

Ui_Font :: struct {
	font:   rl.Font,
	loaded: bool,
}

init_font :: proc(f: ^Ui_Font) {
	// Latin-1 covers the accented characters that commonly appear in file
	// paths; characters outside it still work as input, they just render as '?'.
	codepoints: [224]rune
	for i in 0 ..< len(codepoints) {
		codepoints[i] = rune(32 + i)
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
