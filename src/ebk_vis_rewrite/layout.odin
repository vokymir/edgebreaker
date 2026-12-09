package main

import rl "vendor:raylib"

/*
The whole screen in one function, top to bottom.

To move a panel, edit its rectangle here. The live rectangle starts at `home`,
so dragging a panel changes `rect` without touching this layout.
*/
layout_panels :: proc(app: ^App) {
	w := f32(app.win_width)
	h := f32(app.win_height)

	left := GAP
	top := f32(MENU_H) + GAP
	bottom := h - 30
	avail_h := max(bottom - top, 200)

	// Left: mesh viewport. Right: one column of algorithm panels.
	table_w := clamp(w * 0.34, 300, 560)
	viewport_w := max(w - table_w - 3 * GAP, 200)
	right_x := left + viewport_w + GAP
	right_w := max(w - right_x - GAP, 240)

	place_panel(&app.viewport, "Viewport", {left, top, viewport_w, avail_h})

	// Right column heights: playback, symbols, stack/vertices, topology/components.
	playback_h := min(f32(170), avail_h * 0.24)
	symbols_h := min(f32(150), avail_h * 0.22)
	mid_h := min(f32(190), avail_h * 0.26)
	topo_h := max(avail_h - playback_h - symbols_h - mid_h - 3 * GAP, 80)
	half_w := (right_w - GAP) / 2

	y := top
	place_panel(&app.playback, "Playback", {right_x, y, right_w, playback_h})
	y += playback_h + GAP

	place_panel(&app.symbols, "SYMBOLS", {right_x, y, right_w, symbols_h})
	y += symbols_h + GAP

	place_panel(&app.stack, "STACK", {right_x, y, half_w, mid_h})
	place_panel(&app.vertices, "VERTICES", {right_x + half_w + GAP, y, half_w, mid_h})
	y += mid_h + GAP

	place_panel(&app.topology, "TOPOLOGY", {right_x, y, half_w, topo_h})
	place_panel(&app.components, "COMPONENTS", {right_x + half_w + GAP, y, half_w, topo_h})

	// Symbol history reads best when it keeps the newest symbol in view.
	app.symbols.follow = true
}

place_panel :: proc(p: ^Panel, title: string, rect: rl.Rectangle) {
	p^ = {
		title       = title,
		rect        = rect,
		home        = rect,
		open        = true,
		full_height = rect.height,
	}
}
