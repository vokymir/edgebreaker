package main

import ebk "../ebk"

import "core:fmt"
import rl "vendor:raylib"

EVENT_ROW_H :: f32(22)

/*
Developer event log. Every trace event is one row; clicking a row seeks the
replay there. Up/Down walk the log while it has focus, so scrubbing one event at
a time does not depend on the playback panel.

Only visible rows are formatted, so a million-event trace stays responsive.
*/
draw_events_panel :: proc(app: ^App, p: ^Panel, rect: rl.Rectangle) {
	log := current_log(app)
	pb := &app.replay

	header: [96]u8
	_ = fmt.bprintf(header[:], "EVENTS   %d   click to seek", len(log.events))
	rl.DrawTextEx(
		ui_font(app),
		to_cstr(header[:]),
		{rect.x + 4, rect.y + 2},
		UI_SMALL_TEXT_SIZE,
		0,
		PANEL_TEXT,
	)

	content := rl.Rectangle{rect.x, rect.y + 26, rect.width, max(rect.height - 26 - 6, 20)}
	if len(log.events) == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, "(empty trace)")
		return
	}

	visible := max(int(content.height / EVENT_ROW_H), 1)

	// Follow the replay cursor when it moves; a wheel scroll stays where the
	// user put it until the next seek.
	if pb.cursor != p.last_cursor {
		if pb.cursor >= 0 {
			if pb.cursor < p.scroll {
				p.scroll = pb.cursor
			} else if pb.cursor >= p.scroll + visible {
				p.scroll = pb.cursor - visible + 1
			}
		}
		p.last_cursor = pb.cursor
	}

	list := row_list(p, content, len(log.events), EVENT_ROW_H)

	mouse := rl.GetMousePosition()
	clicked := -1
	if rl.CheckCollisionPointRec(mouse, list.rect) && rl.IsMouseButtonPressed(.LEFT) {
		row := int((mouse.y - list.rect.y) / EVENT_ROW_H)
		index := list.first + row
		if row >= 0 && row < list.visible && index >= 0 && index < len(log.events) {
			clicked = index
		}
	}
	if clicked >= 0 {
		app.event_focus = true
		pb.playing = false
		if clicked != pb.cursor {
			seek_playback(pb, log, clicked)
		}
	} else if rl.IsMouseButtonPressed(.LEFT) && !rl.CheckCollisionPointRec(mouse, p.rect) {
		app.event_focus = false
	}

	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	font := ui_font(app)
	row_text: [768]u8
	for row in 0 ..< list.visible {
		index := list.first + row
		if index >= len(log.events) {
			break
		}
		row_rect := rl.Rectangle {
			list.rect.x,
			list.rect.y + f32(row) * EVENT_ROW_H,
			list.rect.width,
			EVENT_ROW_H,
		}
		switch {
		case index == pb.cursor:
			rl.DrawRectangleRec(row_rect, rl.Color{255, 235, 170, 255})
		case row % 2 == 1:
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		ev := log.events[index]
		_ = fmt.bprintf(row_text[:], "%5d  %s", ev.line, ebk.trace_format(ev))
		rl.DrawTextEx(
			font,
			to_cstr(row_text[:]),
			{row_rect.x + 4, row_rect.y + 2},
			UI_SMALL_TEXT_SIZE,
			0,
			PANEL_TEXT,
		)
	}
	draw_scrollbar(list)

	if app.event_focus {
		rl.DrawRectangleLinesEx(list.rect, 1, rl.Color{96, 154, 236, 255})
	}
}
