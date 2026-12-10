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

	table_w := clamp(w * 0.34, 2 * PANEL_MIN_W + GAP, 560)
	viewport_w := max(w - table_w - 3 * GAP, 200)
	right_x := left + viewport_w + GAP
	right_w := max(w - right_x - GAP, 240)
	half_w := (right_w - GAP) / 2

	place_panel(&app.viewport, "Viewport", {left, top, viewport_w, avail_h})

	// Developer mode takes a slice at the bottom of the right column; the
	// tables above it shrink instead of overlapping.
	right_avail := avail_h
	if app.dev_mode {
		events_h := clamp(avail_h * 0.26, 120, 230)
		place_panel(&app.events, "Events", {right_x, top + avail_h - events_h, right_w, events_h})
		right_avail = max(avail_h - events_h - GAP, 1)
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
One height per row so the whole stack, including the GAPs between rows, fits
`avail_h`. Earlier rows take `weights[i]` of the space but never less than
`mins[i]`; the last row absorbs whatever is left. If even the minimums do not
fit, every row shrinks by the same factor so the stack stays on screen instead
of overlapping or running off the bottom.
*/
stack_heights :: proc(avail_h: f32, weights, mins, out: []f32) {
	n := len(weights)
	usable := max(avail_h - f32(n - 1) * GAP, f32(n))

	total_weight: f32
	for w in weights {
		total_weight += w
	}

	sum: f32
	for i in 0 ..< n - 1 {
		h := max(weights[i] / total_weight * usable, mins[i])
		out[i] = h
		sum += h
	}
	out[n - 1] = max(usable - sum, mins[n - 1])
	sum += out[n - 1]

	if sum > usable {
		scale := usable / sum
		for i in 0 ..< n {
			out[i] *= scale
		}
	}
}

/*
Compression: playback, symbol history, stack/vertices, topology/components.
The playback panel is fixed-height; the remaining rows share what is left.
*/
layout_compression_panels :: proc(
	app: ^App,
	right_x, right_w, half_w, top, avail_h: f32,
) -> f32 {
	rest := max(avail_h - PLAYBACK_PANEL_H - GAP, 1)
	weights := [3]f32{0.35, 0.35, 0.30}
	mins := [3]f32{90, 110, 90}
	h: [3]f32
	stack_heights(rest, weights[:], mins[:], h[:])

	y := top
	place_panel(&app.playback, "playback", {right_x, y, right_w, PLAYBACK_PANEL_H})
	y += PLAYBACK_PANEL_H + GAP

	place_panel(&app.symbols, "symbols", {right_x, y, right_w, h[0]})
	y += h[0] + GAP

	place_panel(&app.stack, "stack", {right_x, y, half_w, h[1]})
	place_panel(&app.vertices, "vertices", {right_x + half_w + GAP, y, half_w, h[1]})
	y += h[1] + GAP

	place_panel(&app.topology, "topology", {right_x, y, half_w, h[2]})
	place_panel(&app.components, "components", {right_x + half_w + GAP, y, half_w, h[2]})

	app.symbols.follow = true
	app.glues.open = false
	app.holes.open = false
	return y + h[2]
}

/*
Decompression: received symbols and vertices first, then the temporary
connectivity tables. Wrap & Zip also shows topology; Spirale Reversi replaces it
with its preloaded GLUES and HANDLE_S mapping. The playback panel keeps its
fixed content height and the rest of the column shares what remains.
*/
layout_decoder_panels :: proc(
	app: ^App,
	right_x, right_w, half_w, top, avail_h: f32,
) -> f32 {
	wz := app.replay.decoder == .WRAP_AND_ZIP
	rest := max(avail_h - PLAYBACK_PANEL_H - GAP, 1)

	// Rows after playback: symbols, vertices/components, [topology], stack,
	// glues/holes. The topology row only exists for Wrap & Zip.
	n := 4
	if wz {
		n = 5
	}
	weights: [5]f32
	mins: [5]f32
	h: [5]f32
	weights[0], mins[0] = 0.18, 70 // symbols
	weights[1], mins[1] = 0.22, 90 // vertices / components
	idx := 2
	if wz {
		weights[2], mins[2] = 0.12, 50 // topology
		idx = 3
	}
	weights[idx], mins[idx] = 0.16, 60 // stack
	weights[idx + 1], mins[idx + 1] = 0.32, 60 // glues / holes

	stack_heights(rest, weights[:n], mins[:n], h[:n])

	y := top
	place_panel(&app.playback, "playback", {right_x, y, right_w, PLAYBACK_PANEL_H})
	y += PLAYBACK_PANEL_H + GAP

	place_panel(&app.symbols, "symbols", {right_x, y, right_w, h[0]})
	y += h[0] + GAP

	place_panel(&app.vertices, "vertices", {right_x, y, half_w, h[1]})
	place_panel(&app.components, "components", {right_x + half_w + GAP, y, half_w, h[1]})
	y += h[1] + GAP

	app.topology.open = wz
	if wz {
		place_panel(&app.topology, "topology", {right_x, y, right_w, h[2]})
		y += h[2] + GAP
	}

	place_panel(&app.stack, "stack", {right_x, y, right_w, h[idx]})
	y += h[idx] + GAP

	holes_title := "holes / handles" if !wz else "holes"
	place_panel(&app.glues, "glues", {right_x, y, half_w, h[idx + 1]})
	place_panel(&app.holes, holes_title, {right_x + half_w + GAP, y, half_w, h[idx + 1]})

	app.symbols.follow = true
	return y + h[idx + 1]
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
