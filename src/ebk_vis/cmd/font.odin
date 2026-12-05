package main

import "core:c"
import rl "vendor:raylib"

/*
The UI font is embedded into the executable so the visualizer does not depend
on a system font or on the current working directory. IBM Plex Mono is licensed
under the SIL Open Font License; see assets/fonts/OFL.txt.
*/
FONT_DATA :: #load("../../../assets/fonts/IBMPlexMono-Regular.ttf")
FONT_BASE_SIZE :: 40

Ui_Font :: struct {
	font:   rl.Font,
	loaded: bool,
}

init_font :: proc(f: ^Ui_Font) {
	// Printable ASCII plus Latin-1 covers the accented characters that commonly
	// appear in file paths. The C1 control block (127..160) is skipped because
	// the font has no glyphs there and Raylib warns about every miss.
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
