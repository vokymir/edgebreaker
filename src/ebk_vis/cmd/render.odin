package main

import vis "../"
import ct "../../corner_table"

import "core:c"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

FOVY :: f32(45)
// Leave room around the bounding sphere instead of touching the edge. The
// margin also covers the largest vertex displacement produced by replay jitter,
// so Fit still shows every vertex before decompression snaps them into place.
FRAME_MARGIN :: f32(1.3)
// Decompression replay starts from a small deterministic offset per vertex.
DISPLAY_JITTER_FRACTION :: f32(0.08)

FACE_COLOR :: rl.Color{232, 236, 242, 255}
EDGE_COLOR :: rl.Color{120, 132, 150, 255}
BOUNDARY_EDGE :: rl.Color{40, 44, 52, 255}
BACK_COLOR :: rl.Color{250, 250, 247, 255}
HILITE_FACE :: rl.Color{255, 216, 76, 255}
// Components that are not currently being decoded stay on screen but fade back.
COMPONENT_GHOST_FACE :: rl.Color{200, 212, 230, 60}
COMPONENT_GHOST_EDGE :: rl.Color{140, 158, 186, 110}
MAGENTA_EDGE :: rl.Color{228, 20, 150, 255}
VERTEX_COLOR :: rl.Color{28, 30, 36, 255}
CORNER_COLOR :: rl.Color{228, 20, 150, 255}
LABEL_TEXT :: rl.Color{24, 28, 36, 255}
LABEL_BG :: rl.Color{255, 255, 255, 235}

Camera_Mode :: enum u8 {
	ORBIT,
	FLY,
}

Camera :: struct {
	mode:  Camera_Mode,
	target: ct.Vec3,
	pos:   ct.Vec3,
	yaw:   f32,
	pitch: f32,
	dist:  f32,
	speed: f32,
	// Radius of the framed mesh in world units; used for clip planes.
	scene_radius: f32,
}

init_camera :: proc(c: ^Camera) {
	c^ = {
		mode         = .ORBIT,
		yaw          = 0.55,
		pitch        = 0.42,
		dist         = 6,
		speed        = 2,
		scene_radius = 1,
	}
}

camera_dir :: proc(c: Camera) -> ct.Vec3 {
	return {
		math.cos(c.pitch) * math.sin(c.yaw),
		math.sin(c.pitch),
		math.cos(c.pitch) * math.cos(c.yaw),
	}
}

camera_pos :: proc(c: Camera) -> ct.Vec3 {
	return c.pos if c.mode == .FLY else c.target + camera_dir(c) * c.dist
}

// Direction the camera looks along. Orbit places the eye on +dir and looks
// back at the target; fly stores the view direction directly in dir.
camera_forward :: proc(c: Camera) -> ct.Vec3 {
	return camera_dir(c) if c.mode == .FLY else -camera_dir(c)
}

// Screen-space right for the current view direction. Keeping this tied to the
// view direction (not to camera_dir) makes orbit pan and fly strafe agree.
camera_right :: proc(c: Camera) -> ct.Vec3 {
	return linalg.normalize(linalg.cross(camera_forward(c), ct.Vec3{0, 1, 0}))
}

camera3d :: proc(c: Camera) -> rl.Camera3D {
	pos := camera_pos(c)
	return {
		position   = pos,
		target     = pos + camera_dir(c) if c.mode == .FLY else c.target,
		up         = {0, 1, 0},
		fovy       = FOVY,
		projection = .PERSPECTIVE,
	}
}

/*
Orbit and fly store the same yaw/pitch with opposite view semantics: orbit looks
along -dir, fly along +dir. Flipping the direction and repositioning the target
keeps both the eye and the view direction unchanged across a toggle.
*/
toggle_camera_mode :: proc(c: ^Camera) {
	old_pos := camera_pos(c^)
	old_dir := camera_dir(c^)
	c.yaw += math.PI
	c.pitch = -c.pitch
	if c.mode == .ORBIT {
		c.pos = old_pos
		c.mode = .FLY
	} else {
		c.target = old_pos + old_dir * c.dist
		c.mode = .ORBIT
	}
}

/*
Fit a bounding sphere in the current viewport. The horizontal field of view is
narrower than the vertical one on tall viewports, so the limiting half-angle
must be used; otherwise a Fit that looks correct on a wide window clips the mesh
after the viewport panel is resized.
*/
fit_distance :: proc(radius: f32, aspect: f32) -> f32 {
	half_v := FOVY * math.RAD_PER_DEG / 2
	half_h := math.atan(math.tan(half_v) * max(aspect, 0.01))
	half := min(half_v, half_h)
	return FRAME_MARGIN * max(radius, 0.001) / max(math.sin(half), 0.001)
}

frame_camera :: proc(c: ^Camera, mesh: ^ct.Corner_Table, aspect := f32(16) / 9) {
	if c == nil {
		return
	}
	if mesh == nil || len(mesh.pos) == 0 {
		init_camera(c)
		return
	}

	lo, hi := mesh.pos[0], mesh.pos[0]
	for p in mesh.pos[1:] {
		for i in 0 ..< 3 {
			lo[i] = min(lo[i], p[i])
			hi[i] = max(hi[i], p[i])
		}
	}

	c.target = (lo + hi) / 2
	c.scene_radius = max(linalg.length(hi - lo) / 2, 0.001)
	c.dist = fit_distance(c.scene_radius, aspect)
	c.yaw = 0.55
	c.pitch = 0.42
	// Orbit keeps the mesh in front along +dir; fly looks along +dir from pos.
	c.pos = c.target + camera_dir(c^) * c.dist if c.mode == .ORBIT else
		c.target - camera_dir(c^) * c.dist
}

/*
Clip planes follow the framed scene instead of raylib's default 0.05..4000
range. Without this, meshes with large coordinates disappear entirely after a
Fit because their distance exceeds the fixed far plane.
*/
camera_clip_planes :: proc(c: Camera) -> (near, far: f32) {
	view_dist := max(linalg.length(camera_pos(c) - c.target), 0.001)
	radius := max(c.scene_radius, 0.001)
	near = max(min(view_dist * 0.01, radius * 0.5), 0.001)
	far = max(view_dist + radius * 4, view_dist * 2)
	return
}

// Aspect of the floating viewport, falling back to the window before results
// exist. Fit uses it so tall/narrow panels do not clip the model sideways.
viewport_aspect :: proc(app: ^App) -> f32 {
	if app.viewport.rect.width > 1 && app.viewport.rect.height > 1 {
		return app.viewport.rect.width / app.viewport.rect.height
	}
	return f32(app.win_width) / max(f32(app.win_height), 1)
}

update_camera :: proc(c: ^Camera, viewport: rl.Rectangle, keys_ok: bool, mouse_ok := true) {
	mouse := rl.GetMousePosition()
	delta := rl.GetMouseDelta()
	wheel := rl.GetMouseWheelMove()
	if mouse_ok && rl.CheckCollisionPointRec(mouse, viewport) {
		if c.mode == .ORBIT {
			if rl.IsMouseButtonDown(.LEFT) {
				// Grab-style orbit: the mesh follows the drag, so the camera
				// moves in the opposite direction.
				c.yaw -= delta.x * 0.008
				c.pitch += delta.y * 0.008
			}
			if rl.IsMouseButtonDown(.RIGHT) {
				right := camera_right(c^)
				k := max(c.dist, 0.1) * 0.002
				c.target = c.target - right * delta.x * k + ct.Vec3{0, delta.y * k, 0}
			}
			c.dist *= math.pow(f32(0.9), wheel)
		} else {
			if rl.IsMouseButtonDown(.LEFT) || rl.IsMouseButtonDown(.RIGHT) {
				// FPS-style look: the view follows the drag.
				c.yaw += delta.x * 0.006
				c.pitch -= delta.y * 0.006
			}
			c.speed *= math.pow(f32(1.1), wheel)
		}
	}

	if keys_ok {
		dt := rl.GetFrameTime()
		if c.mode == .ORBIT {
			if rl.IsKeyDown(.LEFT) {
				c.yaw += 1.5 * dt
			}
			if rl.IsKeyDown(.RIGHT) {
				c.yaw -= 1.5 * dt
			}
			if rl.IsKeyDown(.UP) {
				c.pitch -= 1.5 * dt
			}
			if rl.IsKeyDown(.DOWN) {
				c.pitch += 1.5 * dt
			}
		} else {
			forward := camera_forward(c^)
			right := camera_right(c^)
			step := c.speed * dt * (rl.IsKeyDown(.LEFT_SHIFT) ? 3 : 1)
			if rl.IsKeyDown(.W) {
				c.pos = c.pos + forward * step
			}
			if rl.IsKeyDown(.S) {
				c.pos = c.pos - forward * step
			}
			if rl.IsKeyDown(.D) {
				c.pos = c.pos + right * step
			}
			if rl.IsKeyDown(.A) {
				c.pos = c.pos - right * step
			}
			if rl.IsKeyDown(.E) {
				c.pos.y += step
			}
			if rl.IsKeyDown(.Q) {
				c.pos.y -= step
			}
		}
	}

	c.pitch = clamp(c.pitch, -1.55, 1.55)
	c.dist = max(c.dist, 0.01)
	c.speed = clamp(c.speed, 0.05, 100)
}

Viewport_Overlays :: struct {
	tri:   rl.Rectangle,
	vert:  rl.Rectangle,
	marks: rl.Rectangle,
}

viewport_overlay_rects :: proc(rect: rl.Rectangle) -> Viewport_Overlays {
	gap := f32(6)
	width := min(f32(98), max((rect.width - 36 - 2 * gap) / 3, 64))
	x := rect.x + rect.width - width * 3 - 2 * gap - 12
	y := rect.y + 36
	return {
		tri   = {x, y, width, 28},
		vert  = {x + width + gap, y, width, 28},
		marks = {x + 2 * (width + gap), y, width, 28},
	}
}

draw_viewport_content :: proc(app: ^App, rect: rl.Rectangle, interactive: bool = true) {
	r := current_result(app)
	if r == nil {
		rl.DrawRectangleRec(rect, BACK_COLOR)
		text := "No mesh yet. Run compression and both decoders first."
		text_buf: [128]u8
		rl.DrawTextEx(ui_font(app), cstr(text, text_buf[:]), {rect.x + 14, rect.y + 14}, UI_TEXT_SIZE, 1, LABEL_TEXT)
		return
	}

	overlays := viewport_overlay_rects(rect)
	mouse := rl.GetMousePosition()
	over_overlay := rl.CheckCollisionPointRec(mouse, overlays.tri) ||
		rl.CheckCollisionPointRec(mouse, overlays.vert) ||
		rl.CheckCollisionPointRec(mouse, overlays.marks)
	update_camera(
		&app.camera,
		rect,
		!app.path_edit && !app.output_edit && !app.event_focus,
		interactive && !over_overlay,
	)
	rl.DrawRectangleRec(rect, BACK_COLOR)
	rl.BeginScissorMode(i32(rect.x), i32(rect.y), i32(rect.width), i32(rect.height))
	defer rl.EndScissorMode()

	cam := camera3d(app.camera)
	near, far := camera_clip_planes(app.camera)
	aspect := max(rect.width, 1) / max(rect.height, 1)
	pb := &app.playback_state

	// Render into the floating viewport instead of the whole window. Raylib's
	// BeginMode3D always uses the window aspect, so the projection is replaced
	// explicitly with one matching the panel.
	win_h := f32(rl.GetScreenHeight())
	rlgl.SetClipPlanes(f64(near), f64(far))
	rlgl.Viewport(i32(rect.x), i32(win_h - rect.y - rect.height), i32(rect.width), i32(rect.height))
	rl.BeginMode3D(cam)
	rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))

	jitter := max(app.camera.scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION
	view_dist := max(linalg.length(camera_pos(app.camera) - app.camera.target), 0.1)

	n_tri := len(r.mesh.c2v) / 3
	// Active component first (opaque), then the other components translucent.
	// Drawing translucent faces second keeps their depth writes from hiding the
	// component that the replay is actually working on.
	multi_component := pb.mode == .DECOMPRESS && pb.component_count > 1 && !pb.finished
	for pass in 0 ..< 2 {
		ghost_pass := pass == 1
		if ghost_pass && !multi_component {
			break
		}
		for ti in 0 ..< n_tri {
			if !vis.visible_triangle(pb, ti) {
				continue
			}
			ghost := multi_component && vis.triangle_is_context(pb, ti)
			if ghost != ghost_pass {
				continue
			}
			a, b, c, ok := triangle_positions(pb, &r.mesh, ti, jitter)
			if !ok {
				continue
			}

			face := ghost ? COMPONENT_GHOST_FACE : FACE_COLOR
			if app.op_colors && !ghost {
				if color, has := operation_color(vis.operation_symbol(pb, ti)); has {
					face = color
				}
			}
			a2, b2, c2 := shrink_triangle(a, b, c, 0.965)
			rl.DrawTriangle3D(a2, b2, c2, face)
			draw_triangle_edges(pb, &r.mesh, ti, jitter, ghost ? 110 : 255)
		}
	}

	draw_current_edge(pb, &r.mesh, pb.current_corner, view_dist, jitter)

	dot_radius := max(view_dist * 0.009, 0.012)
	if pb.current_vertex >= 0 && pb.current_vertex < len(r.mesh.pos) {
		rl.DrawSphere(display_position(pb, &r.mesh, pb.current_vertex, jitter), dot_radius * 1.2, VERTEX_COLOR)
	}
	// Draw current corner last in 3D with depth test disabled so it never
	// z-fights or hides behind triangles.
	rl.EndMode3D()
	rl.BeginMode3D(cam)
	rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))
cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	rlgl.DisableDepthTest()
	draw_corner_marker(pb, &r.mesh, pb.current_corner, jitter, cam_pos)
	rlgl.EnableDepthTest()
	rl.EndMode3D()
	rlgl.Viewport(0, 0, i32(rl.GetScreenWidth()), i32(rl.GetScreenHeight()))

	// The overlays are drawn in 2D so dots, crosses and labels stay crisp at any
	// zoom level. Projection still uses the same viewport-relative camera.
	draw_vertex_marks(app, rect, cam, &r.mesh, jitter)
	draw_triangle_ids(app, rect, cam, &r.mesh, jitter)
	draw_vertex_ids(app, rect, cam, &r.mesh, jitter)

	rlgl.SetClipPlanes(0.05, 4000.0)

	info := fmt.tprintf(
		"%s   step %d/%d   triangle %d/%d   symbol %c",
		phase_name(pb.phase),
		max(pb.current_step, 0),
		max(n_tri - 1, 0),
		max(pb.current_triangle, 0),
		max(n_tri - 1, 0),
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
	)
	info_buf: [256]u8
	rl.DrawTextEx(ui_font(app), cstr(info, info_buf[:]), {rect.x + 12, rect.y + 10}, UI_TEXT_SIZE, 1, LABEL_TEXT)

	draw_wrap_direction_cue(app, rect)

	_ = rl.GuiToggle(overlays.tri, "Tri IDs", &app.show_triangle_ids)
	_ = rl.GuiToggle(overlays.vert, "Vert IDs", &app.show_vertex_ids)
	_ = rl.GuiToggle(overlays.marks, "Marks", &app.show_vertex_marks)
	draw_viewport_legend(app, rect)

	hint := "orbit: drag | pan: right-drag | zoom: wheel | arrows: orbit | R: reset" if app.camera.mode == .ORBIT && !app.event_focus else
		"events: up/down navigate | click viewport to release focus" if app.event_focus else
		"fly: WASD/QE | look: drag | speed: wheel | Shift: fast | R: reset"
	hint_buf: [256]u8
	rl.DrawTextEx(ui_font(app), cstr(hint, hint_buf[:]), {rect.x + 12, rect.y + rect.height - 28}, UI_SMALL_TEXT_SIZE, 1, rl.Color{70, 74, 82, 255})
}

/*
Wrap&Zip reads the CLERS string from the front, while Spirale Reversi works back
to front. The direction is easy to miss in a table, so draw an explicit left to
right cue over the mesh whenever Wrap&Zip is replaying.
*/
draw_wrap_direction_cue :: proc(app: ^App, rect: rl.Rectangle) {
	if vis.traversal_direction(&app.playback_state) != .LEFT_TO_RIGHT {
		return
	}
	font := ui_font(app)
	title_buf: [32]u8
	left_buf: [16]u8
	right_buf: [16]u8
	title := cstr("Wrap&Zip traversal", title_buf[:])
	left := cstr("LEFT", left_buf[:])
	right := cstr("RIGHT", right_buf[:])
	width := min(max(rect.width * 0.36, 240), 360)
	box := rl.Rectangle{rect.x + 12, rect.y + 36, width, 62}
	text_color := rl.Color{24, 30, 42, 255}
	accent := rl.Color{96, 154, 236, 255}
	rl.DrawRectangleRec(box, rl.Color{255, 255, 255, 225})
	rl.DrawRectangleLinesEx(box, 1, rl.Color{190, 196, 206, 220})
	rl.DrawTextEx(font, title, {box.x + 10, box.y + 5}, UI_SMALL_TEXT_SIZE, 0, text_color)

	label_y := box.y + 32
	rl.DrawTextEx(font, left, {box.x + 10, label_y}, UI_SMALL_TEXT_SIZE, 0, text_color)
	right_w := rl.MeasureTextEx(font, right, UI_SMALL_TEXT_SIZE, 0).x
	rl.DrawTextEx(font, right, {box.x + box.width - right_w - 10, label_y}, UI_SMALL_TEXT_SIZE, 0, text_color)

	line_start := rl.Vector2{box.x + 66, box.y + 44}
	line_end := rl.Vector2{box.x + box.width - 78, box.y + 44}
	rl.DrawLineEx(line_start, line_end, 2, accent)
	rl.DrawTriangle(
		{line_end.x + 10, line_end.y},
		{line_end.x - 2, line_end.y - 6},
		{line_end.x - 2, line_end.y + 6},
		accent,
	)
}

/*
Short legend for the colored markers drawn over the mesh. Without it the black
current-vertex dot, the magenta current-corner dot and the mark crosses look
arbitrary.
*/
draw_viewport_legend :: proc(app: ^App, rect: rl.Rectangle) {
	font := ui_font(app)
	size := f32(UI_SMALL_TEXT_SIZE)
	line1 := "black dot = current vertex     pink corner = active corner"
	line2 := "marks: black dot = unvisited   empty dot = border   X = visited"
	text_buf: [128]u8
	text2_buf: [128]u8
	cs1 := cstr(line1, text_buf[:])
	cs2 := cstr(line2, text2_buf[:])
	w1 := rl.MeasureTextEx(font, cs1, size, 1).x
	w2 := rl.MeasureTextEx(font, cs2, size, 1).x
	line_h := size + 4
	lines: i32 = app.show_vertex_marks ? 2 : 1
	w := app.show_vertex_marks ? max(w1, w2) : w1
	h := line_h * f32(lines) + 8
	x := rect.x + rect.width - w - 24
	y := rect.y + rect.height - h - 34
	if x < rect.x + 8 {
		x = rect.x + 8
	}
	rl.DrawRectangleRec({x - 6, y - 3, w + 12, h}, rl.Color{255, 255, 255, 200})
	rl.DrawRectangleLinesEx({x - 6, y - 3, w + 12, h}, 1, rl.Color{190, 196, 206, 220})
	rl.DrawTextEx(font, cs1, {x, y}, size, 1, LABEL_TEXT)
	if app.show_vertex_marks {
		rl.DrawTextEx(font, cs2, {x, y + line_h}, size, 1, LABEL_TEXT)
	}
}

/*
Draw the three edges of a triangle, marking mesh-boundary edges with a thicker
black line so the outline of the surface reads immediately.
*/
draw_triangle_edges :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	ti: int,
	jitter: f32,
	alpha: u8 = 255,
) {
	boundary_color := BOUNDARY_EDGE
	edge_color := EDGE_COLOR
	boundary_color.a = alpha
	edge_color.a = alpha
	for e in 0 ..< 3 {
		c := ct.Corner(3 * ti + e)
		if int(c) >= len(t.op) {
			continue
		}
		a := display_position(pb, t, int(t.c2v[ct.next(c)]), jitter)
		b := display_position(pb, t, int(t.c2v[ct.prev(c)]), jitter)
		boundary := t.op[c] == ct.INVALID_CORNER
		rlgl.SetLineWidth(boundary ? 2.5 : 1)
		rl.DrawLine3D(a, b, boundary ? boundary_color : edge_color)
	}
	rlgl.SetLineWidth(1)
}

/*
The gate edge is the current corner's opposite edge; the dashed magenta line is
the neighbouring gate across it. Both are intentionally louder than the mesh.
*/
draw_current_edge :: proc(pb: ^vis.Playback, t: ^ct.Corner_Table, corner: int, view_dist: f32, jitter: f32) {
	if corner < 0 || corner >= len(t.c2v) || corner >= len(t.op) {
		return
	}
	c := ct.Corner(corner)
	a := display_position(pb, t, int(t.c2v[ct.next(c)]), jitter)
	b := display_position(pb, t, int(t.c2v[ct.prev(c)]), jitter)
	rlgl.SetLineWidth(4)
	rl.DrawLine3D(a, b, MAGENTA_EDGE)
	rlgl.SetLineWidth(1)

	o := t.op[c]
	if o < 0 || int(o) >= len(t.c2v) {
		return
	}
	oa := display_position(pb, t, int(t.c2v[ct.next(o)]), jitter)
	ob := display_position(pb, t, int(t.c2v[ct.prev(o)]), jitter)
	draw_dashed_line_3d(oa, ob, MAGENTA_EDGE, max(view_dist * 0.025, 0.01))
}

draw_corner_marker :: proc(pb: ^vis.Playback, t: ^ct.Corner_Table, corner: int, jitter: f32, cam_pos: ct.Vec3) {
	if corner < 0 || corner >= len(t.c2v) {
		return
	}
	c := ct.Corner(corner)
	v := t.c2v[c]
	if int(v) < 0 || int(v) >= len(t.pos) {
		return
	}
	tip := display_position(pb, t, int(v), jitter)
	r := t.c2v[ct.next(c)]
	l := t.c2v[ct.prev(c)]
	if int(r) < 0 || int(r) >= len(t.pos) || int(l) < 0 || int(l) >= len(t.pos) {
		return
	}
	pr := display_position(pb, t, int(r), jitter)
	pl := display_position(pb, t, int(l), jitter)
	// Small triangle at corner: tip at vertex, two points at 1/3 of incident edges.
	a := tip + (pr - tip) * f32(1.0 / 3.0)
	b := tip + (pl - tip) * f32(1.0 / 3.0)
	// Nudge slightly toward the camera so the marker sits over the mesh surface.
	normal := linalg.normalize(linalg.cross(a - tip, b - tip))
	view_dir := cam_pos - tip
	if linalg.length(normal) < 0.0001 {
		normal = linalg.normalize(view_dir)
	} else if linalg.dot(normal, view_dir) < 0 {
		normal = -normal
	}
	offset := normal * max(linalg.length(view_dir) * 0.002, 0.002)
	tip = tip + offset
	a = a + offset
	b = b + offset
	rl.DrawTriangle3D(tip, a, b, MAGENTA_EDGE)
	rl.DrawTriangle3D(tip, b, a, MAGENTA_EDGE)
}

draw_dashed_line_3d :: proc(a, b: ct.Vec3, color: rl.Color, dash: f32) {
	length := linalg.length(b - a)
	if length <= 0.0001 {
		return
	}
	step := max(dash, 0.0001)
	for s := f32(0); s < length; s += step * 2 {
		e := min(s + step, length)
		rl.DrawLine3D(a + (b - a) * (s / length), a + (b - a) * (e / length), color)
	}
}

project_to_viewport :: proc(rect: rl.Rectangle, cam: rl.Camera3D, p: ct.Vec3) -> (rl.Vector2, bool) {
	// Points behind the camera project to mirrored coordinates, so reject them
	// before accepting the screen-space result.
	eye := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	forward := linalg.normalize(ct.Vec3{cam.target.x, cam.target.y, cam.target.z} - eye)
	if linalg.dot(p - eye, forward) <= 0.001 {
		return {}, false
	}

	screen := rl.GetWorldToScreenEx(p, cam, c.int(rect.width), c.int(rect.height))
	screen.x += rect.x
	screen.y += rect.y
	inside := screen.x >= rect.x && screen.x <= rect.x + rect.width &&
		screen.y >= rect.y && screen.y <= rect.y + rect.height
	return screen, inside
}

draw_vertex_marks :: proc(app: ^App, rect: rl.Rectangle, cam: rl.Camera3D, mesh: ^ct.Corner_Table, jitter: f32) {
	if !app.show_vertex_marks {
		return
	}
	pb := &app.playback_state
	for v in 0 ..< len(mesh.pos) {
		screen, ok := project_to_viewport(rect, cam, display_position(pb, mesh, v, jitter))
		if !ok {
			continue
		}
		mark := 0
		if v < len(pb.marks) {
			mark = pb.marks[v]
		}
		if mark == 0 {
			// before/without visit mark: black dot
			rl.DrawCircleV(screen, 2.8, VERTEX_COLOR)
		} else if mark == 2 {
			// marking phase: boundary/unvisited-in-traversal => empty dot (outline)
			rl.DrawCircleLinesV(screen, 3.2, VERTEX_COLOR)
		} else {
			// visited in connectivity
			rl.DrawLineEx({screen.x - 5, screen.y - 5}, {screen.x + 5, screen.y + 5}, 2, VERTEX_COLOR)
			rl.DrawLineEx({screen.x - 5, screen.y + 5}, {screen.x + 5, screen.y - 5}, 2, VERTEX_COLOR)
		}
	}
}

// IDs are drawn for every element currently visible in the viewport, not just
// the active triangle and its neighbours. Back-facing triangles are skipped to
// reduce clutter.
draw_triangle_ids :: proc(app: ^App, rect: rl.Rectangle, cam: rl.Camera3D, mesh: ^ct.Corner_Table, jitter: f32) {
	if !app.show_triangle_ids {
		return
	}
	pb := &app.playback_state
	n_triangles := len(mesh.c2v) / 3
	label_buf: [32]u8
	cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	for ti in 0 ..< n_triangles {
		if !vis.visible_triangle(pb, ti) {
			continue
		}
		a, b, c, ok := triangle_positions(pb, mesh, ti, jitter)
		if !ok {
			continue
		}
		center := (a + b + c) / 3
		normal := linalg.cross(b - a, c - a)
		if linalg.dot(normal, cam_pos - center) <= 0 {
			continue
		}
		screen, visible := project_to_viewport(rect, cam, center)
		if !visible {
			continue
		}
		step := pb.step_of_tri[ti] if ti < len(pb.step_of_tri) else -1
		if step >= 0 {
			_ = fmt.bprintf(label_buf[:], "T%d/%d", ti, step)
		} else {
			_ = fmt.bprintf(label_buf[:], "T%d/?", ti)
		}
		text := buffer_string(label_buf[:])
		text_cbuf: [64]u8
		cs := cstr(text, text_cbuf[:])
		size := f32(UI_SMALL_TEXT_SIZE)
		m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
		draw_tag(app, {screen.x - m.x / 2, screen.y - m.y / 2}, text)
	}
}

draw_vertex_ids :: proc(app: ^App, rect: rl.Rectangle, cam: rl.Camera3D, mesh: ^ct.Corner_Table, jitter: f32) {
	if !app.show_vertex_ids {
		return
	}
	pb := &app.playback_state
	cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	update_vertex_visibility(app, mesh, cam_pos, jitter)

	label_buf: [32]u8
	for v in 0 ..< len(mesh.pos) {
		if v < len(app.vertex_visible) && !app.vertex_visible[v] {
			continue
		}
		screen, visible := project_to_viewport(rect, cam, display_position(pb, mesh, v, jitter))
		if !visible {
			continue
		}
		new_id := pb.vertex_emit_of_orig[v] if v < len(pb.vertex_emit_of_orig) else -1
		if new_id >= 0 {
			_ = fmt.bprintf(label_buf[:], "V%d/%d", v, new_id)
		} else {
			_ = fmt.bprintf(label_buf[:], "V%d/?", v)
		}
		text := buffer_string(label_buf[:])
		size := f32(UI_SMALL_TEXT_SIZE)
		text_cbuf: [64]u8
		cs := cstr(text, text_cbuf[:])
		m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
		draw_tag(app, {screen.x - m.x / 2, screen.y + 8}, text)
	}
}

// A vertex is visible when at least one incident visible triangle faces the
// camera. This keeps vertex IDs in sync with decode reveal and culls back-facing
// clutter.
update_vertex_visibility :: proc(app: ^App, mesh: ^ct.Corner_Table, cam_pos: ct.Vec3, jitter: f32) {
	n := len(mesh.pos)
	if n <= 0 {
		return
	}
	if len(app.vertex_visible) < n {
		old := len(app.vertex_visible)
		resize(&app.vertex_visible, n)
		for i in old ..< n {
			app.vertex_visible[i] = false
		}
	}
	for i in 0 ..< n {
		app.vertex_visible[i] = false
	}

	pb := &app.playback_state
	n_triangles := len(mesh.c2v) / 3
	for ti in 0 ..< n_triangles {
		if !vis.visible_triangle(pb, ti) {
			continue
		}
		a, b, c, ok := triangle_positions(pb, mesh, ti, jitter)
		if !ok {
			continue
		}
		normal := linalg.cross(b - a, c - a)
		center := (a + b + c) / 3
		if linalg.dot(normal, cam_pos - center) <= 0 {
			continue
		}
		for e in 0 ..< 3 {
			v := int(mesh.c2v[3 * ti + e])
			if v >= 0 && v < n {
				app.vertex_visible[v] = true
			}
		}
	}
}

draw_tag :: proc(app: ^App, pos: rl.Vector2, text: string) {
	font := ui_font(app)
	size := f32(UI_SMALL_TEXT_SIZE)
	text_buf: [64]u8
	cs := cstr(text, text_buf[:])
	measure := rl.MeasureTextEx(font, cs, size, 1)
	rect := rl.Rectangle{pos.x - 2, pos.y - 1, measure.x + 4, measure.y + 2}
	rl.DrawRectangleRec(rect, LABEL_BG)
	rl.DrawTextEx(font, cs, pos, size, 1, LABEL_TEXT)
}

operation_color :: proc(symbol: u8) -> (rl.Color, bool) {
	switch symbol {
	case 'C':
		return rl.Color{236, 104, 96, 255}, true
	case 'L':
		return rl.Color{100, 196, 124, 255}, true
	case 'R':
		return rl.Color{96, 154, 236, 255}, true
	case 'S':
		return rl.Color{236, 190, 84, 255}, true
	case 'E':
		return rl.Color{190, 126, 230, 255}, true
	case:
		return {}, false
	}
}

triangle_positions :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	ti: int,
	jitter: f32,
) -> (
	a, b, c: ct.Vec3,
	ok: bool,
) {
	c0 := 3 * ti
	if ti < 0 || c0 + 2 >= len(t.c2v) {
		return
	}
	va, vb, vc := t.c2v[c0], t.c2v[c0 + 1], t.c2v[c0 + 2]
	if int(va) < 0 || int(vb) < 0 || int(vc) < 0 ||
	   int(va) >= len(t.pos) || int(vb) >= len(t.pos) || int(vc) >= len(t.pos) {
		return
	}
	return display_position(pb, t, int(va), jitter),
		display_position(pb, t, int(vb), jitter),
		display_position(pb, t, int(vc), jitter),
		true
}

/*
During decompression replay the final mesh already contains the decoded
positions, so no second geometry store is needed. A vertex is drawn at its
decoded position once its V event has been replayed; before that it keeps a
deterministic offset derived from its index. This makes the geometry phase read
as vertices snapping into place instead of the completed model appearing all at
once.
*/
display_position :: proc(pb: ^vis.Playback, t: ^ct.Corner_Table, v: int, jitter: f32) -> ct.Vec3 {
	if v < 0 || v >= len(t.pos) {
		return {}
	}
	if pb == nil || pb.mode != .DECOMPRESS {
		return t.pos[v]
	}
	if v < len(pb.vertex_done) && pb.vertex_done[v] {
		return t.pos[v]
	}
	return t.pos[v] + jitter_offset(v, jitter)
}

jitter_offset :: proc(v: int, amount: f32) -> ct.Vec3 {
	if amount <= 0 || v < 0 {
		return {}
	}
	seed := u32(v) * 3 + 1
	return {
		jitter_noise(seed) * amount,
		jitter_noise(seed + 1) * amount,
		jitter_noise(seed + 2) * amount,
	}
}

// Deterministic 32-bit hash -> [-1, 1]. No random state means seeking to the
// same event always produces exactly the same starting geometry.
jitter_noise :: proc(seed: u32) -> f32 {
	x := seed
	x = (x ~ (x >> 16)) * u32(0x7feb352d)
	x = (x ~ (x >> 15)) * u32(0x846ca68b)
	x = x ~ (x >> 16)
	return f32(x & 0xffff) / 65535.0 * 2 - 1
}

shrink_triangle :: proc(a, b, c: ct.Vec3, k: f32) -> (ct.Vec3, ct.Vec3, ct.Vec3) {
	mid := (a + b + c) / 3
	return mid + (a - mid) * k, mid + (b - mid) * k, mid + (c - mid) * k
}
