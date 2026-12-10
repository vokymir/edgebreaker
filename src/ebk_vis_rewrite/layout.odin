package main

import rl "vendor:raylib"

/*
The whole screen in one function, top to bottom.

To move a panel, edit its rectangle here. The live rectangle starts at `home`,
so dragging a panel changes `rect` without touching this layout. Compression and
decompression use separate row stacks because they show different tables.
*/
layout_panels :: proc(app: ^App) {
	w := f32(app.win_width)
	h := f32(app.win_height)

	left := GAP
	top := f32(MENU_H) + GAP
	bottom := h - 30
	avail_h := max(bottom - top, 200)

	table_w := clamp(w * 0.34, 300, 560)
	viewport_w := max(w - table_w - 3 * GAP, 200)
	right_x := left + viewport_w + GAP
	right_w := max(w - right_x - GAP, 240)
	half_w := (right_w - GAP) / 2

	place_panel(&app.viewport, "Viewport", {left, top, viewport_w, avail_h})

	// Developer mode takes a slice at the bottom of the right column; the
	// tables above it shrink instead of overlapping.
	right_avail := avail_h
	if app.dev_mode {
		events_h := clamp(avail_h * 0.26, 140, 230)
		place_panel(&app.events, "Events", {right_x, top + avail_h - events_h, right_w, events_h})
		right_avail = max(avail_h - events_h - GAP, 240)
	} else {
		app.events.open = false
	}

	if app.replay_ready && app.replay.mode == .DECOMPRESS {
		layout_decoder_panels(app, right_x, right_w, half_w, top, right_avail)
	} else {
		layout_compression_panels(app, right_x, right_w, half_w, top, right_avail)
	}
}

/*
Compression: playback, symbol history, stack/vertices, topology/components.
*/
layout_compression_panels :: proc(
	app: ^App,
	right_x, right_w, half_w, top, avail_h: f32,
) -> f32 {
	playback_h := min(f32(170), avail_h * 0.24)
	symbols_h := min(f32(150), avail_h * 0.22)
	mid_h := min(f32(190), avail_h * 0.26)
	topo_h := max(avail_h - playback_h - symbols_h - mid_h - 3 * GAP, 80)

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

	app.symbols.follow = true
	app.glues.open = false
	app.holes.open = false
	return y + topo_h
}

/*
Decompression: received symbols and vertices first, then the temporary
connectivity tables. Wrap & Zip also shows topology; Spirale Reversi replaces it
with its preloaded GLUES and HANDLE_S mapping.
*/
layout_decoder_panels :: proc(
	app: ^App,
	right_x, right_w, half_w, top, avail_h: f32,
) -> f32 {
	wz := app.replay.decoder == .WRAP_AND_ZIP

	playback_h := clamp(avail_h * 0.20, 120, 170)
	symbols_h := clamp(avail_h * 0.15, 70, 110)
	mid_h := clamp(avail_h * 0.18, 90, 130)
	topo_h := clamp(avail_h * 0.10, 50, 80) if wz else 0
	stack_h := clamp(avail_h * 0.13, 60, 100)

	y := top
	place_panel(&app.playback, "Playback", {right_x, y, right_w, playback_h})
	y += playback_h + GAP

	place_panel(&app.symbols, "SYMBOLS", {right_x, y, right_w, symbols_h})
	y += symbols_h + GAP

	place_panel(&app.vertices, "VERTICES", {right_x, y, half_w, mid_h})
	place_panel(&app.components, "COMPONENTS", {right_x + half_w + GAP, y, half_w, mid_h})
	y += mid_h + GAP

	app.topology.open = wz
	if wz {
		place_panel(&app.topology, "TOPOLOGY", {right_x, y, right_w, topo_h})
		y += topo_h + GAP
	}

	place_panel(&app.stack, "STACK", {right_x, y, right_w, stack_h})
	y += stack_h + GAP

	pair_h := max(top + avail_h - y, 60)
	holes_title := "HOLES / HANDLES" if !wz else "HOLES"
	place_panel(&app.glues, "GLUES", {right_x, y, half_w, pair_h})
	place_panel(&app.holes, holes_title, {right_x + half_w + GAP, y, half_w, pair_h})

	app.symbols.follow = true
	return y + pair_h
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
