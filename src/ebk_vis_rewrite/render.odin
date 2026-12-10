package main

import ct "../corner_table"
import ebk "../ebk"

import "core:fmt"
import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

/*
Viewport rendering is a single pass over the visible mesh. Replay state decides
what is visible, which face is current and which marks to draw; nothing is
cached between frames.
*/
draw_viewport :: proc(app: ^App, rect: rl.Rectangle) {
	rl.DrawRectangleRec(rect, VIEWPORT_BG)
	r := current_result(app)
	if r == nil {
		draw_viewport_message(app, rect, "No mesh yet. Run a mesh from Settings.")
		return
	}

	pb := &app.replay
	controls := viewport_controls_rect(rect, pb)
	mouse := rl.GetMousePosition()
	over_controls := rl.CheckCollisionPointRec(mouse, controls)
	mouse_ok := !over_controls
	update_camera(&app.camera, rect, !app.path_edit && !app.output_edit && !app.event_focus, mouse_ok)

	cam := camera3d(app.camera)
	jitter := display_jitter(app)
	app.hover_triangle, app.hover_vertex = pick_triangle(app, pb, &r.mesh, cam, rect, jitter)
	handle_viewport_click(app, over_controls)

	near, far := camera_clip_planes(app.camera)
	aspect := max(rect.width, 1) / max(rect.height, 1)
	win_h := f32(rl.GetScreenHeight())

	rl.BeginScissorMode(i32(rect.x), i32(rect.y), i32(rect.width), i32(rect.height))
	defer rl.EndScissorMode()

	rlgl.SetClipPlanes(f64(near), f64(far))
	rlgl.Viewport(
		i32(rect.x),
		i32(win_h - rect.y - rect.height),
		i32(rect.width),
		i32(rect.height),
	)
	rl.BeginMode3D(cam)
	rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))
	draw_mesh(app, pb, &r.mesh, jitter)
	draw_free_arrows(app, pb, &r.mesh, jitter)
	draw_zip_flash(app, pb, &r.mesh, jitter)
	draw_marks(app, pb, &r.mesh, cam, jitter)
	rl.EndMode3D()
	rlgl.Viewport(0, 0, i32(rl.GetScreenWidth()), i32(rl.GetScreenHeight()))
	rlgl.SetClipPlanes(0.05, 4000.0)

	draw_id_labels(app, pb, &r.mesh, cam, rect, jitter)
	draw_viewport_header(app, pb, rect)
	draw_viewport_controls(app, pb, rect)
	draw_pick_info(app, pb, &r.mesh, rect, jitter)
	draw_viewport_hint(app, rect)
}

// Replay jitter is proportional to the framed scene, so it looks the same on a
// small mesh and a large one.
display_jitter :: proc(app: ^App) -> f32 {
	return max(app.camera.scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION
}

/*
Both decoders only know decoder-local ids: there is no original triangle or
vertex mapping to show, and the compression marks are meaningless to them. The
viewport drops the orig/new/Marks toggles and labels only local ids.
*/
decoder_ids_only :: proc(pb: ^Playback) -> bool {
	return pb != nil && pb.mode == .DECOMPRESS
}

// "Near" means close to the camera target, scaled by zoom and scene size.
id_near_ok :: proc(app: ^App, point: ct.Vec3) -> bool {
	if !app.show_only_near_ids {
		return true
	}
	limit := max(app.camera.dist * 0.45, app.camera.scene_radius * 0.20)
	return linalg.length(point - app.camera.target) <= limit
}

draw_viewport_message :: proc(app: ^App, rect: rl.Rectangle, text: string) {
	text_buf: [128]u8
	rl.DrawTextEx(
		ui_font(app),
		cstr(text, text_buf[:]),
		{rect.x + 14, rect.y + 14},
		UI_TEXT_SIZE,
		1,
		PANEL_TEXT,
	)
}

draw_mesh :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, jitter: f32) {
	if mesh == nil {
		return
	}
	triangle_count := len(mesh.c2v) / 3
	multi_component := pb.mode == .DECOMPRESS && pb.component_count > 1 && !pb.finished

	// Active component first, then the already-decoded components translucent.
	// Translucent faces must come second so they do not hide the component the
	// replay is actually working on.
	for pass in 0 ..< 2 {
		ghost_pass := pass == 1
		if ghost_pass && !multi_component {
			break
		}
		for triangle in 0 ..< triangle_count {
			if !visible_triangle(pb, triangle) {
				continue
			}
			ghost := multi_component && triangle_is_context(pb, triangle)
			if ghost != ghost_pass {
				continue
			}
			a, b, c, ok := triangle_positions(pb, mesh, triangle, jitter)
			if !ok {
				continue
			}
			face := COMPONENT_GHOST_FACE if ghost else face_color(app, pb, triangle)
			da, db, dc := shrink_triangle(a, b, c, TRIANGLE_FACE_INSET)
			rl.DrawTriangle3D(da, db, dc, face)
		}
	}

	// Edges in a second pair of passes so faces never cover them.
	for pass in 0 ..< 2 {
		ghost_pass := pass == 1
		if ghost_pass && !multi_component {
			break
		}
		for triangle in 0 ..< triangle_count {
			if !visible_triangle(pb, triangle) {
				continue
			}
			ghost := multi_component && triangle_is_context(pb, triangle)
			if ghost != ghost_pass {
				continue
			}
			c0 := triangle * 3
			for i in 0 ..< 3 {
				corner := c0 + i
				next := c0 + (i + 1) % 3
				a := wrap_corner_position(pb, mesh, corner, jitter)
				b := wrap_corner_position(pb, mesh, next, jitter)
				boundary := corner < len(mesh.op) && mesh.op[corner] < 0
				color := EDGE_COLOR
				if ghost {
					color = COMPONENT_GHOST_EDGE
				} else if boundary {
					color = BOUNDARY_EDGE
				}
				rl.DrawLine3D(a, b, color)
			}
		}
	}
}

face_color :: proc(app: ^App, pb: ^Playback, triangle: int) -> rl.Color {
	if triangle == app.hover_triangle || triangle == app.pinned_triangle {
		return FACE_HOVER
	}
	if color, ok := clers_face_color(app, pb, triangle); ok {
		return color
	}
	return FACE_CONTEXT if triangle_is_context(pb, triangle) else FACE_COLOR
}

/*
Processed triangles get their CLERS symbol color when the toggle is on.
`operation_symbol` already knows the traversal order: compression and Wrap & Zip
apply steps forward, Spirale Reversi walks each component backwards. Reusing it
keeps the face colors and the symbol panel in agreement.
*/
clers_face_color :: proc(app: ^App, pb: ^Playback, triangle: int) -> (rl.Color, bool) {
	if !app.show_clers_colors || pb == nil || triangle < 0 || triangle >= len(pb.step_of_tri) {
		return {}, false
	}
	switch operation_symbol(pb, triangle) {
	case 'C':
		return CLERS_C, true
	case 'L':
		return CLERS_L, true
	case 'E':
		return CLERS_E, true
	case 'R':
		return CLERS_R, true
	case 'S':
		return CLERS_S, true
	}
	return {}, false
}

shrink_triangle :: proc(a, b, c: ct.Vec3, k: f32) -> (ct.Vec3, ct.Vec3, ct.Vec3) {
	center := (a + b + c) / 3
	return center + (a - center) * k, center + (b - center) * k, center + (c - center) * k
}

/*
Marks are drawn in 3D so they stay attached to the mesh while the camera moves.
The X and ring are built in the camera plane to keep them readable from any
angle.
*/
draw_marks :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, cam: rl.Camera3D, jitter: f32) {
	if mesh == nil {
		return
	}
	radius := max(app.camera.scene_radius * 0.012, 0.008)
	forward := camera_forward(app.camera)
	right := camera_right(app.camera)
	up := linalg.normalize(linalg.cross(right, forward))

	// Marks describe the compression boundary walk; decoders only show their
	// local ids, so skip the mark pass entirely for them.
	if app.show_marks && !decoder_ids_only(pb) {
		for vertex in 0 ..< len(mesh.pos) {
			mark := pb.marks[vertex] if vertex < len(pb.marks) else 0
			pos := display_position(pb, mesh, vertex, jitter)
			switch mark {
			case 0:
				rl.DrawPoint3D(pos, MARK_UNVISITED)
			case 1:
				length := radius * 1.5
				draw_mark_cross(pos, right, up, length, MARK_VISITED)
			case 2:
				rl.DrawCircle3D(pos, radius, forward, 0, MARK_HOLE)
			}
		}
	}

	// One dot marks the current vertex. The current corner is drawn as a small
	// triangle instead of a second dot so the active gate/edge stays readable.
	if pb.current_vertex >= 0 && pb.current_vertex < len(mesh.pos) {
		pos := display_position(pb, mesh, pb.current_vertex, jitter)
		rl.DrawSphere(pos, radius * 2.2, CURRENT_VERTEX)
	}
	draw_corner_marker(pb, mesh, jitter, camera_pos(app.camera))
}

// Small filled triangle at the current corner, tucked along the two incident
// edges. It replaces the old current-corner dot and shows which corner/gate the
// replay is on without hiding the mesh.
draw_corner_marker :: proc(pb: ^Playback, mesh: ^ct.Corner_Table, jitter: f32, cam_pos: ct.Vec3) {
	corner := pb.current_corner
	if corner < 0 || corner >= len(mesh.c2v) {
		return
	}
	c := ct.Corner(corner)
	next_c := ct.next(c)
	prev_c := ct.prev(c)
	if int(next_c) < 0 || int(next_c) >= len(mesh.c2v) || int(prev_c) < 0 || int(prev_c) >= len(mesh.c2v) {
		return
	}
	tip := wrap_corner_position(pb, mesh, int(c), jitter)
	pr := wrap_corner_position(pb, mesh, int(next_c), jitter)
	pl := wrap_corner_position(pb, mesh, int(prev_c), jitter)
	// Points at one third of each incident edge.
	a := tip + (pr - tip) * f32(1.0 / 3.0)
	b := tip + (pl - tip) * f32(1.0 / 3.0)
	// Nudge toward the camera so the marker sits over the surface.
	normal := linalg.normalize(linalg.cross(a - tip, b - tip))
	view_dir := cam_pos - tip
	if linalg.length(normal) < 0.0001 {
		normal = linalg.normalize(view_dir)
	} else if linalg.dot(normal, view_dir) < 0 {
		normal = -normal
	}
	offset := normal * max(linalg.length(view_dir) * 0.002, 0.002)
	tip += offset
	a += offset
	b += offset
	rl.DrawTriangle3D(tip, a, b, CURRENT_CORNER)
	rl.DrawTriangle3D(tip, b, a, CURRENT_CORNER)
}

draw_mark_cross :: proc(center: ct.Vec3, right, up: ct.Vec3, length: f32, color: rl.Color) {
	rl.DrawLine3D(center - right * length, center + right * length, color)
	rl.DrawLine3D(center - up * length, center + up * length, color)
}

draw_id_labels :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, cam: rl.Camera3D, rect: rl.Rectangle, jitter: f32) {
	if app.show_tri_ids {
		draw_triangle_ids(app, pb, mesh, cam, rect, jitter)
	}
	if app.show_vert_ids || app.show_vertex_positions {
		draw_vertex_ids(app, pb, mesh, cam, rect, jitter)
	}
}

draw_triangle_ids :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, cam: rl.Camera3D, rect: rl.Rectangle, jitter: f32) {
	triangle_count := len(mesh.c2v) / 3
	cam_pos := camera_pos(app.camera)
	for triangle in 0 ..< triangle_count {
		if !visible_triangle(pb, triangle) {
			continue
		}
		a, b, c, triangle_ok := triangle_positions(pb, mesh, triangle, jitter)
		if !triangle_ok {
			continue
		}
		center := (a + b + c) / 3
		if !id_near_ok(app, center) {
			continue
		}
		if linalg.dot(linalg.cross(b - a, c - a), cam_pos - center) <= 0 {
			continue
		}
		screen, ok := world_to_viewport(center, cam, rect)
		if !ok {
			continue
		}

		text_buf: [32]u8
		step := -1
		if triangle < len(pb.step_of_tri) {
			step = pb.step_of_tri[triangle]
		}
		if decoder_ids_only(pb) {
			text := fmt.bprintf(text_buf[:], "T%d", step >= 0 ? step : triangle)
			size := rl.MeasureTextEx(ui_font(app), to_cstr(text_buf[:]), UI_SMALL_TEXT_SIZE, 1)
			draw_tag(app, {screen.x - size.x / 2, screen.y - size.y / 2}, text)
			continue
		}
		orig := app.show_tri_orig
		new := app.show_tri_new
		if !orig && !new {
			orig = true
			new = true
		}
		offset := f32(0)
		if orig {
			text := fmt.bprintf(text_buf[:], "T%d", triangle)
			size := rl.MeasureTextEx(ui_font(app), to_cstr(text_buf[:]), UI_SMALL_TEXT_SIZE, 1)
			draw_tag(app, {screen.x - size.x / 2, screen.y - size.y - 2 + offset}, text)
			offset += size.y + 2
		}
		if new {
			text := fmt.bprintf(text_buf[:], "T?")
			if step >= 0 {
				text = fmt.bprintf(text_buf[:], "T%d", step)
			}
			size := rl.MeasureTextEx(ui_font(app), to_cstr(text_buf[:]), UI_SMALL_TEXT_SIZE, 1)
			draw_tag(app, {screen.x - size.x / 2, screen.y - size.y / 2 + offset}, text)
		}
	}
}

draw_vertex_ids :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, cam: rl.Camera3D, rect: rl.Rectangle, jitter: f32) {
	row_h := f32(UI_SMALL_TEXT_SIZE) + 6
	for vertex in 0 ..< len(mesh.pos) {
		// Decoders only know the vertices that have already been decoded; an
		// undecoded vertex has no meaningful id or position to show yet.
		if decoder_ids_only(pb) && (vertex >= len(pb.vertex_done) || !pb.vertex_done[vertex]) {
			continue
		}
		pos := display_position(pb, mesh, vertex, jitter)
		if !id_near_ok(app, pos) {
			continue
		}
		screen, ok := world_to_viewport(pos, cam, rect)
		if !ok {
			continue
		}
		text_buf: [32]u8
		below_y := screen.y + 8
		if app.show_vert_ids {
			if decoder_ids_only(pb) {
				// Decoders only know the local vertex id.
				text := fmt.bprintf(text_buf[:], "V%d", vertex)
				draw_tag(app, {screen.x + 4, screen.y - 10}, text)
			} else {
				orig := app.show_vert_orig
				new := app.show_vert_new
				if !orig && !new {
					orig = true
					new = true
				}
				if orig {
					text := fmt.bprintf(text_buf[:], "V%d", vertex)
					draw_tag(app, {screen.x + 4, screen.y - 10}, text)
				}
				if new {
					emit := -1
					if vertex < len(pb.vertex_emit_of_orig) {
						emit = pb.vertex_emit_of_orig[vertex]
					}
					text := fmt.bprintf(text_buf[:], "V?")
					if emit >= 0 {
						text = fmt.bprintf(text_buf[:], "V%d", emit)
					}
					draw_tag(app, {screen.x + 4, below_y}, text)
					below_y += row_h
				}
			}
		}
		if app.show_vertex_positions {
			text := vertex_position_text(pb, mesh, vertex, jitter)
			pos_buf: [64]u8
			size := rl.MeasureTextEx(ui_font(app), cstr(text, pos_buf[:]), UI_SMALL_TEXT_SIZE, 1)
			draw_tag(app, {screen.x - size.x / 2, below_y}, text)
		}
	}
}

// The viewport shows the drawn position only; before a vertex is decoded it
// stays unknown even though the final mesh already has the coordinate.
vertex_position_text :: proc(pb: ^Playback, mesh: ^ct.Corner_Table, vertex: int, jitter: f32) -> string {
	if pb != nil &&
	   pb.mode == .DECOMPRESS &&
	   vertex >= 0 &&
	   vertex < len(pb.vertex_done) &&
	   !pb.vertex_done[vertex] {
		return "(?, ?, ?)"
	}
	drawn := display_position(pb, mesh, vertex, jitter)
	return fmt.tprintf("(%.3f %.3f %.3f)", drawn.x, drawn.y, drawn.z)
}

viewport_aspect :: proc(app: ^App) -> f32 {
	if app != nil && app.viewport.rect.width > 1 && app.viewport.rect.height > 1 {
		return app.viewport.rect.width / app.viewport.rect.height
	}
	if app == nil {
		return f32(16) / 9
	}
	return f32(app.win_width) / max(f32(app.win_height), 1)
}

phase_name :: proc(phase: ebk.Trace_Phase) -> string {
	switch phase {
	case .MARKING:
		return "marking"
	case .CONNECTIVITY:
		return "connectivity"
	case .GEOMETRY:
		return "geometry"
	case .NONE:
		return "initial"
	}
	return "initial"
}

world_to_viewport :: proc(point: ct.Vec3, cam: rl.Camera3D, rect: rl.Rectangle) -> (rl.Vector2, bool) {
	screen := rl.GetWorldToScreenEx(point, cam, i32(rect.width), i32(rect.height))
	screen.x += rect.x
	screen.y += rect.y
	inside :=
		screen.x >= rect.x &&
		screen.x <= rect.x + rect.width &&
		screen.y >= rect.y &&
		screen.y <= rect.y + rect.height
	return screen, inside
}

draw_tag :: proc(app: ^App, pos: rl.Vector2, text: string) {
	text_buf: [64]u8
	cs := cstr(text, text_buf[:])
	size := f32(UI_SMALL_TEXT_SIZE)
	measure := rl.MeasureTextEx(ui_font(app), cs, size, 1)
	rl.DrawRectangleRec({pos.x - 2, pos.y - 1, measure.x + 4, measure.y + 2}, LABEL_BG)
	rl.DrawTextEx(ui_font(app), cs, pos, size, 1, LABEL_TEXT)
}

draw_viewport_header :: proc(app: ^App, pb: ^Playback, rect: rl.Rectangle) {
	text_buf: [160]u8
	text := fmt.bprintf(
		text_buf[:],
		"phase: %s   step %d   triangle %d   symbol %c",
		phase_name(pb.phase),
		pb.current_step + 1,
		pb.current_triangle,
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
	)
	rl.DrawTextEx(ui_font(app), to_cstr(text_buf[:]), {rect.x + 12, rect.y + 8}, UI_SMALL_TEXT_SIZE, 1, PANEL_TEXT)

	// The decoders expose how far the replay has reached. Wrap & Zip also
	// tracks the last triangle; Spirale Reversi assigns vertices only.
	if decoder_ids_only(pb) {
		last_buf: [96]u8
		last := fmt.bprintf(last_buf[:], "last vertex %d", pb.last_vertex)
		if pb.decoder == .WRAP_AND_ZIP {
			last = fmt.bprintf(last_buf[:], "last_tri %d    last vertex %d", pb.last_tri, pb.last_vertex)
		}
		width := rl.MeasureTextEx(ui_font(app), to_cstr(last_buf[:]), UI_SMALL_TEXT_SIZE, 1).x
		rl.DrawTextEx(
			ui_font(app),
			to_cstr(last_buf[:]),
			{rect.x + rect.width - width - 12, rect.y + 8 + UI_SMALL_TEXT_SIZE + 4},
			UI_SMALL_TEXT_SIZE,
			1,
			STATUS_TEXT,
		)
	}
}

viewport_controls_rect :: proc(rect: rl.Rectangle, pb: ^Playback) -> rl.Rectangle {
	// Decoders use the row below the phase readout for their last-id line.
	y := rect.y + 32
	if decoder_ids_only(pb) {
		y += 22
	}
	// Two rows: identity toggles, then label filters.
	return {rect.x + 12, y, max(rect.width - 24, 1), 56}
}

draw_viewport_controls :: proc(app: ^App, pb: ^Playback, rect: rl.Rectangle) {
	x := rect.x + 12
	y := viewport_controls_rect(rect, pb).y
	if !decoder_ids_only(pb) {
		x = control_toggle(app, x, y, "Marks", &app.show_marks)
	}
	x = control_toggle(app, x, y, "Tri IDs", &app.show_tri_ids)
	if !decoder_ids_only(pb) {
		x = control_toggle(app, x, y, "orig", &app.show_tri_orig)
		x = control_toggle(app, x, y, "new", &app.show_tri_new)
	}
	x = control_toggle(app, x, y, "Vert IDs", &app.show_vert_ids)
	if !decoder_ids_only(pb) {
		x = control_toggle(app, x, y, "orig", &app.show_vert_orig)
		x = control_toggle(app, x, y, "new", &app.show_vert_new)
	}

	x = rect.x + 12
	y += 28
	x = control_toggle(app, x, y, "Only near IDs", &app.show_only_near_ids)
	x = control_toggle(app, x, y, "V positions", &app.show_vertex_positions)
}

// Draw one toggle and advance past its measured label, so neighbouring toggles
// keep an even gap instead of overlapping the text.
control_toggle :: proc(app: ^App, x, y: f32, label: string, value: ^bool) -> f32 {
	label_buf: [32]u8
	cs := cstr(label, label_buf[:])
	rl.GuiCheckBox({x, y, 20, 20}, cs, value)
	return x + 20 + 8 + rl.MeasureTextEx(ui_font(app), cs, UI_TEXT_SIZE, 1).x + 18
}

draw_viewport_hint :: proc(app: ^App, rect: rl.Rectangle) {
	hint := "orbit: drag | pan: right-drag | zoom: wheel | arrows: orbit | R: fit"
	if app.event_focus {
		hint = "events: up/down navigate | click viewport to release focus"
	}
	hint_buf: [160]u8
	rl.DrawTextEx(
		ui_font(app),
		cstr(hint, hint_buf[:]),
		{rect.x + 12, rect.y + rect.height - 26},
		UI_SMALL_TEXT_SIZE,
		1,
		STATUS_TEXT,
	)
}

/*
Picking uses the same projected triangles the user sees. It runs only while the
pointer is over the viewport and picks the nearest triangle whose screen
triangle contains the pointer.
*/
pick_triangle :: proc(
	app: ^App,
	pb: ^Playback,
	mesh: ^ct.Corner_Table,
	cam: rl.Camera3D,
	rect: rl.Rectangle,
	jitter: f32,
) -> (triangle: int, vertex: int) {
	triangle = -1
	vertex = -1
	mouse := rl.GetMousePosition()
	if !rl.CheckCollisionPointRec(mouse, rect) || mesh == nil {
		return
	}

	best_depth: f32 = 1e30
	for tri in 0 ..< len(mesh.c2v) / 3 {
		if !visible_triangle(pb, tri) {
			continue
		}
		c0 := tri * 3
		a, b, c, ok := triangle_positions(pb, mesh, tri, jitter)
		if !ok {
			continue
		}
		sa, da, oka := world_to_viewport_depth(a, cam, rect)
		sb, db, okb := world_to_viewport_depth(b, cam, rect)
		sc, dc, okc := world_to_viewport_depth(c, cam, rect)
		if !oka || !okb || !okc {
			continue
		}
		if !point_in_triangle(mouse, sa, sb, sc) {
			continue
		}
		depth := (da + db + dc) / 3
		if depth >= best_depth {
			continue
		}
		best_depth = depth
		triangle = tri
		vertex = nearest_vertex(mouse, mesh, c0, sa, sb, sc)
	}
	return
}

nearest_vertex :: proc(mouse: rl.Vector2, mesh: ^ct.Corner_Table, c0: int, sa, sb, sc: rl.Vector2) -> int {
	best := int(mesh.c2v[c0 + 0])
	best_d := f32(1e30)
	for i in 0 ..< 3 {
		point := sa if i == 0 else (sb if i == 1 else sc)
		d := (point.x - mouse.x) * (point.x - mouse.x) + (point.y - mouse.y) * (point.y - mouse.y)
		if d < best_d {
			best_d = d
			best = int(mesh.c2v[c0 + i])
		}
	}
	return best
}

point_in_triangle :: proc(p, a, b, c: rl.Vector2) -> bool {
	cross := proc(p, a, b: rl.Vector2) -> f32 {
		return (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y)
	}
	d1 := cross(p, a, b)
	d2 := cross(p, b, c)
	d3 := cross(p, c, a)
	has_negative := d1 < 0 || d2 < 0 || d3 < 0
	has_positive := d1 > 0 || d2 > 0 || d3 > 0
	return !(has_negative && has_positive)
}

world_to_viewport_depth :: proc(point: ct.Vec3, cam: rl.Camera3D, rect: rl.Rectangle) -> (rl.Vector2, f32, bool) {
	eye := camera_position(cam)
	forward := linalg.normalize(
		ct.Vec3{cam.target.x, cam.target.y, cam.target.z} - eye,
	)
	depth := linalg.dot(point - eye, forward)
	if depth <= 0.001 {
		return {}, 0, false
	}
	screen := rl.GetWorldToScreenEx(point, cam, i32(rect.width), i32(rect.height))
	screen.x += rect.x
	screen.y += rect.y
	inside :=
		screen.x >= rect.x &&
		screen.x <= rect.x + rect.width &&
		screen.y >= rect.y &&
		screen.y <= rect.y + rect.height
	return screen, depth, inside
}

camera_position :: proc(cam: rl.Camera3D) -> ct.Vec3 {
	return {cam.position.x, cam.position.y, cam.position.z}
}

/*
Click without dragging pins the hovered triangle. A second click on the same
triangle focuses the camera on it.
*/
handle_viewport_click :: proc(app: ^App, over_controls: bool) {
	mouse := rl.GetMousePosition()
	if over_controls {
		app.viewport_pressed = false
		return
	}
	if rl.IsMouseButtonPressed(.LEFT) {
		app.viewport_pressed = true
		app.press_position = mouse
	}
	if !app.viewport_pressed || !rl.IsMouseButtonReleased(.LEFT) {
		return
	}
	app.viewport_pressed = false
	moved := linalg.length(rl.Vector2{mouse.x - app.press_position.x, mouse.y - app.press_position.y})
	if moved > 4 {
		return
	}

	tri := app.hover_triangle
	if tri < 0 {
		app.pinned_triangle = -1
		app.pinned_vertex = -1
		return
	}
	app.pinned_triangle = tri
	app.pinned_vertex = app.hover_vertex

	now := rl.GetTime()
	if tri == app.last_click_tri && now - app.last_click_time < 0.35 {
		focus_triangle(app, tri)
	}
	app.last_click_tri = tri
	app.last_click_time = now
}

draw_pick_info :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, rect: rl.Rectangle, jitter: f32) {
	if app.hover_triangle < 0 && app.pinned_triangle < 0 {
		return
	}
	line: [160]u8
	y := rect.y + rect.height - 76
	if app.pinned_triangle >= 0 {
		text := triangle_info_text(line[:], pb, mesh, app.pinned_triangle, app.pinned_vertex, jitter)
		rl.DrawTextEx(ui_font(app), text, {rect.x + 12, y}, UI_SMALL_TEXT_SIZE, 1, PANEL_TEXT)
		y += 22
	}
	if app.hover_triangle >= 0 {
		text := triangle_info_text(line[:], pb, mesh, app.hover_triangle, app.hover_vertex, jitter)
		rl.DrawTextEx(ui_font(app), text, {rect.x + 12, y}, UI_SMALL_TEXT_SIZE, 1, STATUS_TEXT)
	}
}

/*
Identify the picked corner inside the triangle, then report its id and drawn
position next to the triangle/vertex ids.
*/
triangle_info_text :: proc(
	buf: []u8,
	pb: ^Playback,
	mesh: ^ct.Corner_Table,
	triangle: int,
	vertex: int,
	jitter: f32,
) -> cstring {
	step := -1
	if triangle >= 0 && triangle < len(pb.step_of_tri) {
		step = pb.step_of_tri[triangle]
	}

	corner := -1
	position := "(?, ?, ?)"
	if mesh != nil && triangle >= 0 && vertex >= 0 {
		c0 := triangle * 3
		if c0 + 2 < len(mesh.c2v) {
			for i in 0 ..< 3 {
				if int(mesh.c2v[c0 + i]) == vertex {
					corner = c0 + i
					break
				}
			}
		}
		decoded := true
		if pb.mode == .DECOMPRESS && vertex < len(pb.vertex_done) {
			decoded = pb.vertex_done[vertex]
		}
		if decoded && corner >= 0 {
			p := wrap_corner_position(pb, mesh, corner, jitter)
			position = fmt.tprintf("(%.3f %.3f %.3f)", p.x, p.y, p.z)
		}
	}

	if decoder_ids_only(pb) {
		// Decoders have no original triangle id; label the step they reached.
		if step >= 0 {
			_ = fmt.bprintf(buf, "T%d   V%d   C%d   %s", step, vertex, corner, position)
		} else {
			_ = fmt.bprintf(buf, "T?   V%d   C%d   %s", vertex, corner, position)
		}
		return to_cstr(buf)
	}
	if step >= 0 {
		_ = fmt.bprintf(
			buf,
			"T%d   V%d   C%d   %s   step %d",
			triangle,
			vertex,
			corner,
			position,
			step,
		)
	} else {
		_ = fmt.bprintf(buf, "T%d   V%d   C%d   %s", triangle, vertex, corner, position)
	}
	return to_cstr(buf)
}
