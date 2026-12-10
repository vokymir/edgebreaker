package main

import "core:fmt"
import "core:testing"
import rl "vendor:raylib"

Layout_Size :: struct {
	w: i32,
	h: i32,
}

Layout_Case :: struct {
	name:     string,
	decoder:  bool,
	wz:       bool,
	dev_mode: bool,
}

/*
Default layouts must fit the window and must not overlap each other. Panels can
overlap after the user drags them, but the rectangles produced by `layout_panels`
are the contract that the two-column screen is readable.
*/
@(test)
test_default_layouts_do_not_overlap :: proc(t: ^testing.T) {
	sizes := []Layout_Size {
		{1280, 800},
		{800, 600},
	}

	cases := []Layout_Case {
		{"compression", false, true, false},
		{"wrap_and_zip", true, true, false},
		{"spirale_reversi", true, false, false},
		{"compression_dev", false, true, true},
		{"wrap_and_zip_dev", true, true, true},
	}

	for size in sizes {
		for c in cases {
			app: App
			app.win_width = size.w
			app.win_height = size.h
			app.dev_mode = c.dev_mode
			if c.decoder {
				app.replay_ready = true
				app.replay.mode = .DECOMPRESS
				app.replay.decoder = c.wz ? .WRAP_AND_ZIP : .SPIRALE_REVERSI
			}

			layout_panels(&app)
			// The app clamps every panel each frame, so the steady-state screen
			// is the layout rectangles after clamping, not before.
			clamp_all_panels(&app)

			label := fmt.tprintf("%dx%d %s", size.w, size.h, c.name)
			assert_layout_fits(t, &app, label)
			assert_layout_disjoint(t, &app, label)
		}
	}
}

assert_layout_fits :: proc(t: ^testing.T, app: ^App, label: string) {
	w := f32(app.win_width)
	h := f32(app.win_height)
	for p in panel_list(app) {
		if !p.open || p.minimized {
			continue
		}
		testing.expectf(
			t,
			p.rect.x >= -0.5 && p.rect.y >= f32(MENU_H) - 0.5,
			"%s: %q starts off screen at (%.1f, %.1f)",
			label,
			p.title,
			p.rect.x,
			p.rect.y,
		)
		testing.expectf(
			t,
			p.rect.x + p.rect.width <= w + 0.5,
			"%s: %q runs off the right edge (%.1f > %.1f)",
			label,
			p.title,
			p.rect.x + p.rect.width,
			w,
		)
		testing.expectf(
			t,
			p.rect.y + p.rect.height <= h - 30 + 0.5,
			"%s: %q runs off the bottom edge (%.1f > %.1f)",
			label,
			p.title,
			p.rect.y + p.rect.height,
			h - 30,
		)
	}
}

assert_layout_disjoint :: proc(t: ^testing.T, app: ^App, label: string) {
	panels := panel_list(app)
	for i in 0 ..< len(panels) {
		a := panels[i]
		if !a.open || a.minimized {
			continue
		}
		for j in i + 1 ..< len(panels) {
			b := panels[j]
			if !b.open || b.minimized {
				continue
			}
			if rects_overlap(a.rect, b.rect) {
				testing.expectf(t, false, "%s: %q overlaps %q", label, a.title, b.title)
			}
		}
	}
}

rects_overlap :: proc(a, b: rl.Rectangle) -> bool {
	// Treat edge contact as disjoint; only interior overlap counts.
	return a.x + a.width > b.x + 0.5 &&
	       b.x + b.width > a.x + 0.5 &&
	       a.y + a.height > b.y + 0.5 &&
	       b.y + b.height > a.y + 0.5
}
