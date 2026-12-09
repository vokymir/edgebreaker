package main

import ebk "../ebk"

import "core:fmt"
import rl "vendor:raylib"

/*
The playback panel is the only place that turns mouse input into replay seeks.
Everything else reads `app.replay` and draws the resulting state.
*/
draw_playback_panel :: proc(app: ^App, rect: rl.Rectangle) {
	r := current_result(app)
	if r == nil || !app.replay_ready || len(r.log.events) == 0 {
		gui_label({rect.x + 8, rect.y + 8, rect.width - 16, 24}, "No replay selected.")
		return
	}

	log := r.log
	pb := &app.replay
	x := rect.x + 8
	y := rect.y + 4
	button_w := (rect.width - 16 - 4 * 4) / 5

	if rl.GuiButton({x, y, button_w, 26}, "Reset") {
		pb.playing = false
		reset_playback(pb, log)
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 26}, "<<") {
		pb.playing = false
		if pb.cursor >= 0 {
			seek_playback(pb, log, pb.cursor - 1)
		}
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 26}, pb.playing ? "Pause" : "Play") {
		pb.playing = !pb.playing
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 26}, ">>") {
		pb.playing = false
		advance_playback(pb, log)
	}
	x += button_w + 4
	if rl.GuiButton({x, y, button_w, 26}, "End") {
		pb.playing = false
		seek_playback(pb, log, len(log.events) - 1)
	}

	y += 32
	draw_timeline(app, pb, log, {rect.x + 8, y, rect.width - 16, 20})

	y += 26
	speed := pb.speed
	speed_text: [64]u8
	slider := rl.Rectangle{rect.x + 60, y, max(rect.width - 76, 80), 16}
	if rl.GuiSliderBar(
		   slider,
		   "speed",
		   cstr(fmt.tprintf("x%g", speed), speed_text[:]),
		   &speed,
		   1,
		   100,
	   ) !=
	   0 {
		pb.speed = clamp(speed, 1, 100)
	}

	y += 22
	phase := ebk.trace_phase_name(pb.phase)
	readout: [128]u8
	if pb.current_symbol != 0 {
		_ = fmt.bprintf(
			readout[:],
			"phase: %s  step %d  symbol %c",
			phase,
			pb.current_step + 1,
			pb.current_symbol,
		)
	} else {
		_ = fmt.bprintf(readout[:], "phase: %s  step %d", phase, pb.current_step + 1)
	}
	rl.DrawTextEx(ui_font(app), to_cstr(readout[:]), {x, y}, UI_SMALL_TEXT_SIZE, 0, PANEL_TEXT)

	y += 20
	status_buf: [256]u8
	status := cstr(buffer_string(pb.status[:]), status_buf[:])
	rl.DrawTextEx(ui_font(app), status, {x, y}, UI_SMALL_TEXT_SIZE, 0, STATUS_TEXT)
}

/*
One draggable timeline for the whole trace. Phase segments show where marking,
connectivity and geometry begin; the cursor is the current event.
*/
draw_timeline :: proc(app: ^App, pb: ^Playback, log: ebk.Trace_Log, rect: rl.Rectangle) {
	total := len(log.events)
	if total == 0 {
		return
	}
	track := rl.Rectangle{rect.x, rect.y + 8, rect.width, max(rect.height - 8, 12)}
	hit := rl.Rectangle{track.x - 4, rect.y, track.width + 8, rect.height}
	mouse := rl.GetMousePosition()

	if rl.IsMouseButtonPressed(.LEFT) && rl.CheckCollisionPointRec(mouse, hit) {
		app.timeline_dragging = true
	}
	if !rl.IsMouseButtonDown(.LEFT) {
		app.timeline_dragging = false
	}
	if app.timeline_dragging {
		target := event_at_x(mouse.x, track, total)
		if target != pb.cursor {
			pb.playing = false
			seek_playback(pb, log, target)
		}
	}

	for segment in pb.phase_segments {
		if segment.count <= 0 {
			continue
		}
		segment_x := track.x + track.width * f32(segment.start) / f32(total)
		segment_w := track.width * f32(segment.count) / f32(total)
		rl.DrawRectangleRec({segment_x, track.y, max(segment_w, 1), track.height}, phase_color(segment.phase))
	}
	rl.DrawRectangleLinesEx(track, 1, PANEL_BORDER)

	cursor_x := track.x + track.width * clamp(f32(pb.cursor + 1) / f32(total), 0, 1)
	rl.DrawRectangleRec({cursor_x - 2, track.y - 2, 4, track.height + 4}, PANEL_TEXT)
}

event_at_x :: proc(x: f32, track: rl.Rectangle, total: int) -> int {
	if total <= 1 || track.width <= 0 {
		return 0
	}
	fraction := clamp((x - track.x) / track.width, 0, 1)
	return clamp(int(fraction * f32(total) + 0.5) - 1, 0, total - 1)
}

phase_color :: proc(phase: ebk.Trace_Phase) -> rl.Color {
	switch phase {
	case .MARKING:
		return PHASE_MARKING
	case .CONNECTIVITY:
		return PHASE_CONNECTIVITY
	case .GEOMETRY:
		return PHASE_GEOMETRY
	case .NONE:
		return PHASE_SETUP
	}
	return PHASE_SETUP
}
