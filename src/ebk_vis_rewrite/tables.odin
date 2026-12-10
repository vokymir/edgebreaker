package main

import ebk "../ebk"

import "core:fmt"
import rl "vendor:raylib"

/*
Panel titles carry the live counts (for example "symbols 11/24"), so the table
drawers do not waste their first content line on a redundant header. Layout
names are the plain lowercase fallbacks used before a replay exists.
*/
set_panel_title :: proc(p: ^Panel, format: string, args: ..any) {
	if p == nil {
		return
	}
	p.title = fmt.bprintf(p.title_buf[:], format, ..args)
}

update_panel_titles :: proc(app: ^App) {
	if app == nil {
		return
	}
	if !app.replay_ready {
		set_panel_title(&app.symbols, "symbols")
		set_panel_title(&app.stack, "stack")
		set_panel_title(&app.vertices, "vertices")
		set_panel_title(&app.topology, "topology")
		set_panel_title(&app.components, "components")
		set_panel_title(&app.glues, "glues")
		set_panel_title(&app.holes, "holes")
		return
	}

	pb := &app.replay
	if pb.mode == .DECOMPRESS {
		set_panel_title(&app.symbols, "symbols %d/%d", len(remaining_symbols(pb)), pb.symbol_total)
	} else {
		set_panel_title(&app.symbols, "symbols %d", len(pb.symbol_text))
	}

	set_panel_title(&app.stack, "stack %d", len(pb.stack))

	if pb.mode == .DECOMPRESS {
		count := max(pb.vertex_count, len(pb.correction_set))
		decoded := 0
		for done in pb.correction_set {
			if done {
				decoded += 1
			}
		}
		set_panel_title(&app.vertices, "vertices %d/%d", decoded, count)
	} else {
		set_panel_title(&app.vertices, "vertices %d", len(pb.vertex_rows))
	}

	set_panel_title(&app.topology, "topology %d", len(pb.topology_rows))

	components := find_table(pb, ebk.TABLE_COMPONENTS)
	set_panel_title(&app.components, "components %d", components == nil ? 0 : len(components.values))

	glues := find_table(pb, ebk.TABLE_GLUES)
	set_panel_title(&app.glues, "glues %d", glues == nil ? 0 : active_count(glues.values[:], false))

	if pb.decoder == .SPIRALE_REVERSI {
		handles := find_table(pb, ebk.TABLE_HANDLE_S)
		set_panel_title(
			&app.holes,
			"holes / handles %d",
			handles == nil ? 0 : active_count(handles.values[:], false),
		)
	} else {
		holes := find_table(pb, ebk.TABLE_HOLES)
		set_panel_title(&app.holes, "holes %d", holes == nil ? 0 : active_count(holes.values[:], true))
	}
}

/*
One table window per algorithm table. Each drawer reads replay state directly;
there is no table cache or layout pass in between.
*/
draw_table_panel :: proc(app: ^App, p: ^Panel, rect: rl.Rectangle) {
	r := current_result(app)
	if r == nil || !app.replay_ready {
		gui_label({rect.x + 8, rect.y + 8, rect.width - 16, 24}, "No replay selected.")
		return
	}
	pb := &app.replay

	switch p {
	case &app.symbols:
		draw_symbols_table(app, p, pb, rect)
	case &app.stack:
		draw_stack_table(app, p, pb, rect)
	case &app.vertices:
		draw_vertices_table(app, p, pb, rect)
	case &app.topology:
		draw_topology_table(app, p, pb, rect)
	case &app.components:
		draw_components_table(app, p, pb, rect)
	case &app.glues:
		draw_glues_table(app, p, pb, rect)
	case &app.holes:
		draw_holes_table(app, p, pb, rect)
	}
}

Row_List :: struct {
	rect:      rl.Rectangle,
	first:     int,
	visible:   int,
	row_h:     f32,
	count:     int,
	max_first: int,
}

/*
Shared list scrolling: wheel over the panel moves by one row per notch, and
`follow` keeps the newest row visible until the user scrolls away from it.
*/
row_list :: proc(p: ^Panel, rect: rl.Rectangle, count: int, row_h: f32) -> Row_List {
	visible := max(int(rect.height / row_h), 1)
	max_first := max(count - visible, 0)

	mouse := rl.GetMousePosition()
	if rl.CheckCollisionPointRec(mouse, p.rect) {
		if wheel := rl.GetMouseWheelMove(); wheel != 0 {
			p.scroll -= int(wheel)
		}
	}

	if p.follow && count != p.last_count {
		p.scroll = max_first
	}
	p.last_count = count
	p.scroll = clamp(p.scroll, 0, max_first)

	return {
		rect      = rect,
		first     = p.scroll,
		visible   = visible,
		row_h     = row_h,
		count     = count,
		max_first = max_first,
	}
}

draw_scrollbar :: proc(list: Row_List) {
	if list.max_first <= 0 || list.count <= 0 {
		return
	}
	bar := rl.Rectangle{list.rect.x + list.rect.width - 5, list.rect.y, 5, list.rect.height}
	rl.DrawRectangleRec(bar, rl.Color{226, 231, 238, 255})
	thumb_h := max(bar.height * f32(list.visible) / f32(list.count), 12)
	thumb_y := bar.y + (bar.height - thumb_h) * f32(list.first) / f32(list.max_first)
	rl.DrawRectangleRec({bar.x, thumb_y, bar.width, thumb_h}, rl.Color{150, 162, 180, 255})
}

draw_row :: proc(app: ^App, rect: rl.Rectangle, text: string, highlight: bool) {
	text_buf: [256]u8
	rl.DrawTextEx(
		ui_font(app),
		cstr(text, text_buf[:]),
		{rect.x + 6, rect.y + 3},
		UI_SMALL_TEXT_SIZE,
		0,
		highlight ? rl.Color{30, 36, 46, 255} : PANEL_TEXT,
	)
}

row_double_clicked :: proc(p: ^Panel, row: int, rect: rl.Rectangle) -> bool {
	mouse := rl.GetMousePosition()
	if !rl.CheckCollisionPointRec(mouse, rect) || !rl.IsMouseButtonPressed(.LEFT) {
		return false
	}
	now := rl.GetTime()
	hit := p.last_click_row == row && now - p.last_click_time < 0.35
	p.last_click_row = row
	p.last_click_time = now
	return hit
}

draw_symbols_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	decoding := pb.mode == .DECOMPRESS
	symbols := pb.symbol_text[:]
	if decoding {
		symbols = remaining_symbols(pb)
	}

	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height, 18)}
	if len(symbols) == 0 {
		gui_label(
			{content.x + 4, content.y + 2, content.width - 8, 20},
			decoding ? "(all symbols consumed)" : "(no symbols yet)",
		)
		return
	}

	font := ui_font(app)
	size := f32(UI_TEXT_SIZE)
	line_h := size + 6
	char_w := max(rl.MeasureTextEx(font, "C", size, 1).x, 1)
	per_line := max(int((content.width - 18) / char_w), 1)
	total_lines := (len(symbols) + per_line - 1) / per_line
	list := row_list(p, content, total_lines, line_h)

	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	char_buf: [2]u8
	for row in 0 ..< list.visible {
		line := list.first + row
		if line >= total_lines {
			break
		}
		start := line * per_line
		end := min(start + per_line, len(symbols))
		line_y := list.rect.y + f32(row) * line_h
		for i in start ..< end {
			active := i == len(symbols) - 1 if !decoding else i == 0
			x := list.rect.x + f32(i - start) * char_w
			if active {
				rl.DrawRectangleRec({x - 1, line_y - 2, char_w + 2, line_h}, rl.Color{255, 235, 170, 255})
			}
			char_buf[0] = symbols[i]
			char_buf[1] = 0
			rl.DrawTextEx(font, to_cstr(char_buf[:]), {x, line_y}, size, 1, PANEL_TEXT)
		}
	}
	draw_scrollbar(list)
}

draw_stack_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height, 20)}
	if len(pb.stack) == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, "(empty)")
		return
	}

	row_h := f32(30)
	list := row_list(p, content, len(pb.stack), row_h)
	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	row_text: [64]u8
	for row in 0 ..< list.visible {
		index := len(pb.stack) - 1 - (list.first + row)
		if index < 0 {
			break
		}
		row_rect := rl.Rectangle{list.rect.x, list.rect.y + f32(row) * row_h, list.rect.width, row_h - 3}
		if row_double_clicked(p, index, row_rect) {
			focus_corner(app, pb.stack[index])
		}
		rl.DrawRectangleRec(row_rect, rl.Color{250, 246, 236, 255})
		rl.DrawRectangleLinesEx(row_rect, 1, PANEL_BORDER)
		_ = fmt.bprintf(row_text[:], "%d", pb.stack[index])
		rl.DrawTextEx(ui_font(app), to_cstr(row_text[:]), {row_rect.x + 10, row_rect.y + 4}, UI_TEXT_SIZE, 1, PANEL_TEXT)
		_ = fmt.bprintf(row_text[:], "[%d]", index)
		rl.DrawTextEx(
			ui_font(app),
			to_cstr(row_text[:]),
			{row_rect.x + row_rect.width - 56, row_rect.y + 5},
			UI_SMALL_TEXT_SIZE,
			1,
			STATUS_TEXT,
		)
	}
	draw_scrollbar(list)
}

draw_vertices_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	if pb.mode == .DECOMPRESS {
		draw_decoder_vertices_table(app, p, pb, rect)
		return
	}
	count := len(pb.vertex_rows)
	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height - 24, 20)}
	if count == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, "(no vertices emitted yet)")
		return
	}

	header_rect := rl.Rectangle{content.x, content.y, content.width, 22}
	rl.DrawRectangleRec(header_rect, rl.Color{228, 234, 242, 255})
	draw_row(app, header_rect, "new\torig\t(correction)", false)
	content.y += 24
	content.height = max(content.height - 24, 20)

	row_h := f32(26)
	list := row_list(p, content, count, row_h)
	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	row_text: [160]u8
	for row in 0 ..< list.visible {
		index := list.first + row
		if index >= count {
			break
		}
		row_rect := rl.Rectangle{list.rect.x, list.rect.y + f32(row) * row_h, list.rect.width, row_h}
		orig := pb.vertex_row_orig[index] if index < len(pb.vertex_row_orig) else -1
		if row_double_clicked(p, index, row_rect) {
			focus_vertex(app, orig if orig >= 0 else index)
		}
		if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		value := pb.vertex_rows[index]
		_ = fmt.bprintf(row_text[:], "%d\t%d\t(%.2f %.2f %.2f)", index, orig, value[0], value[1], value[2])
		draw_row(app, row_rect, string(row_text[:]), false)
	}
	draw_scrollbar(list)
}

/*
The decoder knows every vertex id from the start. Rows stay visible with a
placeholder correction until the geometry pass reaches them.
*/
draw_decoder_vertices_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	count := max(pb.vertex_count, len(pb.correction_set))

	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height - 24, 20)}
	if count == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, "(no vertices declared)")
		return
	}

	header_rect := rl.Rectangle{content.x, content.y, content.width, 22}
	rl.DrawRectangleRec(header_rect, rl.Color{228, 234, 242, 255})
	draw_row(app, header_rect, "vertex\tcorrection", false)
	content.y += 24
	content.height = max(content.height - 24, 20)

	row_h := f32(26)
	list := row_list(p, content, count, row_h)
	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	row_text: [160]u8
	for row in 0 ..< list.visible {
		vertex := list.first + row
		if vertex >= count {
			break
		}
		row_rect := rl.Rectangle{list.rect.x, list.rect.y + f32(row) * row_h, list.rect.width, row_h}
		if row_double_clicked(p, vertex, row_rect) {
			focus_vertex(app, vertex)
		}
		if vertex == pb.current_vertex {
			rl.DrawRectangleRec(row_rect, rl.Color{255, 235, 170, 255})
		} else if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		decoded := vertex < len(pb.correction_set) && pb.correction_set[vertex]
		if decoded && vertex < len(pb.corrections) {
			correction := pb.corrections[vertex]
			_ = fmt.bprintf(
				row_text[:],
				"%d\t(%.3f %.3f %.3f)",
				vertex,
				correction[0],
				correction[1],
				correction[2],
			)
		} else {
			_ = fmt.bprintf(row_text[:], "%d\t(?, ?, ?)", vertex)
		}
		draw_row(app, row_rect, string(row_text[:]), vertex == pb.current_vertex)
	}
	draw_scrollbar(list)
}

draw_topology_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	count := len(pb.topology_rows)
	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height - 24, 20)}
	if count == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, "(no topology yet)")
		return
	}

	header_rect := rl.Rectangle{content.x, content.y, content.width, 22}
	rl.DrawRectangleRec(header_rect, rl.Color{228, 234, 242, 255})
	draw_row(app, header_rect, "s\tarrival\thole", false)
	content.y += 24
	content.height = max(content.height - 24, 20)

	row_h := f32(26)
	list := row_list(p, content, count, row_h)
	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	row_text: [96]u8
	for row in 0 ..< list.visible {
		index := list.first + row
		if index >= count {
			break
		}
		row_rect := rl.Rectangle{list.rect.x, list.rect.y + f32(row) * row_h, list.rect.width, row_h}
		value := pb.topology_rows[index]
		if row_double_clicked(p, index, row_rect) {
			focus_step_triangle(app, value[1])
		}
		if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		side: u8 = 'R'
		if index < len(pb.topology_sides) && pb.topology_sides[index] != 0 {
			side = pb.topology_sides[index]
		}
		_ = fmt.bprintf(row_text[:], "%dL <> %d%c\t%d", value[0], value[1], side, value[2])
		draw_row(app, row_rect, string(row_text[:]), false)
	}
	draw_scrollbar(list)
}

draw_components_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	table := find_table(pb, ebk.TABLE_COMPONENTS)
	if table == nil {
		gui_label({rect.x + 4, rect.y + 2, rect.width - 8, 20}, "No components table.")
		return
	}
	count := len(table.values)
	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height, 20)}
	if count == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, "(no components yet)")
		return
	}

	row_h := f32(26)
	list := row_list(p, content, count, row_h)
	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	row_text: [64]u8
	for row in 0 ..< list.visible {
		index := list.first + row
		if index >= count {
			break
		}
		row_rect := rl.Rectangle{list.rect.x, list.rect.y + f32(row) * row_h, list.rect.width, row_h}
		if row_double_clicked(p, index, row_rect) {
			focus_vertex(app, table.values[index])
		}
		if index == pb.current_component {
			rl.DrawRectangleRec(row_rect, rl.Color{255, 235, 170, 255})
		} else if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		_ = fmt.bprintf(row_text[:], "%d\t%d", index, table.values[index])
		draw_row(app, row_rect, string(row_text[:]), index == pb.current_component)
	}
	draw_scrollbar(list)
}

/*
Sparse algorithm tables. A negative value means "not present"; a zero-length
handle is still a real row, so `drop_negative` is the only filter.
*/
active_count :: proc(values: []int, drop_negative: bool) -> int {
	count := 0
	for value in values {
		active := value > 0 if drop_negative else value >= 0
		if active {
			count += 1
		}
	}
	return count
}

nth_active :: proc(values: []int, k: int, drop_negative: bool) -> int {
	if k < 0 {
		return -1
	}
	seen := 0
	for value, i in values {
		active := value >= 0 if !drop_negative else value > 0
		if !active {
			continue
		}
		if seen == k {
			return i
		}
		seen += 1
	}
	return -1
}

draw_glues_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	table := find_table(pb, ebk.TABLE_GLUES)
	if table == nil {
		gui_label({rect.x + 4, rect.y + 2, rect.width - 8, 20}, "(no glues)")
		return
	}
	spirale := pb.decoder == .SPIRALE_REVERSI
	message := "(no glues yet)"
	if spirale {
		message = "(all glues applied)" if len(table.values) > 0 else "(no glues)"
	}
	draw_sparse_table(
		app,
		p,
		rect,
		table.values[:],
		"corner <> corner",
		false,
		true,
		table_message = message,
	)
}

draw_holes_table :: proc(app: ^App, p: ^Panel, pb: ^Playback, rect: rl.Rectangle) {
	if pb.decoder == .SPIRALE_REVERSI {
		table := find_table(pb, ebk.TABLE_HANDLE_S)
		if table == nil {
			gui_label({rect.x + 4, rect.y + 2, rect.width - 8, 20}, "(no handles yet)")
			return
		}
		draw_sparse_table(
			app,
			p,
			rect,
			table.values[:],
			"s step\thole len",
			false,
			false,
			table_message = "(no handles yet)",
		)
		return
	}

	table := find_table(pb, ebk.TABLE_HOLES)
	if table == nil {
		gui_label({rect.x + 4, rect.y + 2, rect.width - 8, 20}, "(no holes yet)")
		return
	}
	draw_sparse_table(
		app,
		p,
		rect,
		table.values[:],
		"tip corner\thole len",
		true,
		false,
		focus_corners = true,
		table_message = "(no holes yet)",
	)
}

draw_sparse_table :: proc(
	app: ^App,
	p: ^Panel,
	rect: rl.Rectangle,
	values: []int,
	header_text: string,
	drop_negative: bool,
	pair: bool,
	table_message: string,
	focus_corners := false,
) {
	count := active_count(values, drop_negative)

	content := rl.Rectangle{rect.x, rect.y, rect.width, max(rect.height - 24, 20)}
	if count == 0 {
		gui_label({content.x + 4, content.y + 2, content.width - 8, 20}, table_message)
		return
	}

	header_rect := rl.Rectangle{content.x, content.y, content.width, 22}
	rl.DrawRectangleRec(header_rect, rl.Color{228, 234, 242, 255})
	draw_row(app, header_rect, header_text, false)
	content.y += 24
	content.height = max(content.height - 24, 20)

	row_h := f32(26)
	list := row_list(p, content, count, row_h)
	rl.BeginScissorMode(
		i32(list.rect.x),
		i32(list.rect.y),
		i32(list.rect.width),
		i32(list.rect.height),
	)
	defer rl.EndScissorMode()

	row_text: [64]u8
	for row in 0 ..< list.visible {
		k := list.first + row
		if k >= count {
			break
		}
		index := nth_active(values, k, drop_negative)
		if index < 0 {
			break
		}
		row_rect := rl.Rectangle{list.rect.x, list.rect.y + f32(row) * row_h, list.rect.width, row_h}
		if row_double_clicked(p, index, row_rect) && focus_corners {
			focus_corner(app, index)
		}
		if row % 2 == 1 {
			rl.DrawRectangleRec(row_rect, rl.Color{236, 240, 245, 255})
		}
		if pair {
			_ = fmt.bprintf(row_text[:], "%d <> %d", index, values[index])
		} else {
			_ = fmt.bprintf(row_text[:], "%d\t%d", index, values[index])
		}
		draw_row(app, row_rect, string(row_text[:]), false)
	}
	draw_scrollbar(list)
}
