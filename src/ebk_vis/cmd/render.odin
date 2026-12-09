package main

import vis "../"
import ct "../../corner_table"

import "core:c"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

FOVY :: f32(45)
// Leave room around the bounding sphere instead of touching the edge. The
// margin also covers the largest vertex displacement produced by replay jitter,
// so Fit still shows every vertex before decompression snaps them into place.
FRAME_MARGIN :: f32(1.3)
// Decompression replay starts from a small deterministic offset per vertex.
// Keep it subtle: a large offset visibly deforms undecoded triangles. Wrap & Zip
// opts out entirely, so this mainly tunes Spirale Reversi.
DISPLAY_JITTER_FRACTION :: f32(0.04)

FACE_COLOR :: rl.Color{232, 236, 242, 255}
EDGE_COLOR :: rl.Color{120, 132, 150, 255}
BOUNDARY_EDGE :: rl.Color{40, 44, 52, 255}
BACK_COLOR :: rl.Color{250, 250, 247, 255}
HILITE_FACE :: rl.Color{255, 216, 76, 255}
// Components that are not currently being decoded stay on screen but fade back.
COMPONENT_GHOST_FACE :: rl.Color{200, 212, 230, 60}
COMPONENT_GHOST_EDGE :: rl.Color{140, 158, 186, 110}
GATE_COLOR :: rl.Color{255, 0, 255, 255}
VERTEX_COLOR :: rl.Color{28, 30, 36, 255}
CORNER_COLOR :: rl.Color{255, 0, 255, 255}
LABEL_TEXT :: rl.Color{24, 28, 36, 255}
LABEL_BG :: rl.Color{255, 255, 255, 235}
// Wrap & zip connectors. LEFT/RIGHT match the FREE_LEFT/FREE_RIGHT markers
// stored on the corner table's opposite corners.
FREE_LEFT_COLOR :: rl.Color{32, 156, 96, 255}
FREE_RIGHT_COLOR :: rl.Color{42, 112, 214, 255}
ZIP_FLASH_COLOR :: rl.Color{236, 42, 72, 255}
WRAP_TIP_JITTER_BASE :: 1_000_000

Camera_Mode :: enum u8 {
	ORBIT,
	FLY,
}

Camera :: struct {
	mode:         Camera_Mode,
	target:       ct.Vec3,
	pos:          ct.Vec3,
	yaw:          f32,
	pitch:        f32,
	dist:         f32,
	speed:        f32,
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
		position = pos,
		target = pos + camera_dir(c) if c.mode == .FLY else c.target,
		up = {0, 1, 0},
		fovy = FOVY,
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
	c.pos =
		c.target + camera_dir(c^) * c.dist if c.mode == .ORBIT else c.target - camera_dir(c^) * c.dist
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
	tri:       rl.Rectangle,
	tri_orig:  rl.Rectangle,
	tri_new:   rl.Rectangle,
	vert:      rl.Rectangle,
	vert_orig: rl.Rectangle,
	vert_new:  rl.Rectangle,
	marks:     rl.Rectangle,
	near:      rl.Rectangle,
	pos:       rl.Rectangle,
}

viewport_overlay_rects :: proc(rect: rl.Rectangle) -> Viewport_Overlays {
	// GuiCheckBox bounds are the box itself; label is drawn by raygui to the right.
	box :: f32(18)
	col1 := rect.x + 10
	col2 := rect.x + 110
	col3 := rect.x + 176
	col4 := rect.x + 250
	y1 := rect.y + 36
	y2 := rect.y + 60
	y3 := rect.y + 84
	return {
		tri = {col1, y1, box, box},
		tri_orig = {col2, y1, box, box},
		tri_new = {col3, y1, box, box},
		vert = {col1, y2, box, box},
		vert_orig = {col2, y2, box, box},
		vert_new = {col3, y2, box, box},
		marks = {col1, y3, box, box},
		near = {col4, y3, box, box},
		pos = {col2, y3, box, box},
	}
}

draw_viewport_content :: proc(app: ^App, rect: rl.Rectangle, interactive: bool = true) {
	r := current_result(app)
	if r == nil {
		rl.DrawRectangleRec(rect, BACK_COLOR)
		text := "No mesh yet. Run compression and both decoders first."
		text_buf: [128]u8
		rl.DrawTextEx(
			ui_font(app),
			cstr(text, text_buf[:]),
			{rect.x + 14, rect.y + 14},
			UI_TEXT_SIZE,
			1,
			LABEL_TEXT,
		)
		return
	}

	overlays := viewport_overlay_rects(rect)
	mouse := rl.GetMousePosition()
	// Wrap & Zip only exposes decoder-local ids; Spirale Reversi also shows
	// only the "new" ids now. Hide the extra toggles and their hit areas.
	wrap_zip := is_wrap_zip(app)
	hide_id_options := wrap_zip || is_spirale(app)
	over_overlay := rl.CheckCollisionPointRec(mouse, overlays.tri)
	if !hide_id_options {
		over_overlay =
			over_overlay ||
			rl.CheckCollisionPointRec(mouse, overlays.tri_orig) ||
			rl.CheckCollisionPointRec(mouse, overlays.tri_new) ||
			rl.CheckCollisionPointRec(mouse, overlays.vert_orig) ||
			rl.CheckCollisionPointRec(mouse, overlays.vert_new) ||
			rl.CheckCollisionPointRec(mouse, overlays.marks)
	}
	over_overlay =
		over_overlay ||
		rl.CheckCollisionPointRec(mouse, overlays.vert) ||
		rl.CheckCollisionPointRec(mouse, overlays.near) ||
		rl.CheckCollisionPointRec(mouse, overlays.pos)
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
	rlgl.Viewport(
		i32(rect.x),
		i32(win_h - rect.y - rect.height),
		i32(rect.width),
		i32(rect.height),
	)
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
	if wrap_zip {
		draw_free_arrows(app, pb, &r.mesh, jitter)
		draw_zip_flash(app, pb, &r.mesh, jitter)
	}

	dot_radius := max(app.camera.scene_radius * 0.012, 0.008)
	if pb.current_vertex >= 0 && pb.current_vertex < len(r.mesh.pos) {
		pos := display_position(pb, &r.mesh, pb.current_vertex, jitter)
		cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
		d := cam_pos - pos
		l := linalg.length(d)
		if l > 0.0001 {
			pos = pos + d / l * dot_radius * 0.2
		}
		rl.DrawSphere(pos, dot_radius, VERTEX_COLOR)
	}
	// Draw current corner last in 3D with depth test disabled so it never
	// z-fights or hides behind triangles.
	rl.EndMode3D()
	rl.BeginMode3D(cam)
	rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))
	corner_cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	rlgl.DisableDepthTest()
	draw_corner_marker(pb, &r.mesh, pb.current_corner, jitter, corner_cam_pos)
	rlgl.EnableDepthTest()
	rl.EndMode3D()
	rlgl.Viewport(0, 0, i32(rl.GetScreenWidth()), i32(rl.GetScreenHeight()))

	// Marks are 3D so they respect depth. Labels remain 2D for readability
	// but use a low-res CPU depth buffer to avoid drawing through closer faces.
	{
		rl.BeginScissorMode(i32(rect.x), i32(rect.y), i32(rect.width), i32(rect.height))
		rlgl.Viewport(
			i32(rect.x),
			i32(rl.GetScreenHeight()) - i32(rect.y + rect.height),
			i32(rect.width),
			i32(rect.height),
		)
		rl.BeginMode3D(cam)
		rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))
		if !hide_id_options {
			draw_vertex_marks_3d(app, cam, &r.mesh, jitter)
		}
		rl.EndMode3D()
		rlgl.Viewport(0, 0, i32(rl.GetScreenWidth()), i32(rl.GetScreenHeight()))
		rl.EndScissorMode()
	}
	build_depth_buffer(&app.depth, rect, cam, pb, &r.mesh, jitter)
	cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	update_vertex_visibility(app, &r.mesh, cam_pos, jitter)
	update_viewport_hover(app, rect, cam, &r.mesh, jitter)
	handle_viewport_info_press(app, rect, interactive, over_overlay)
	draw_triangle_ids(app, rect, cam, &r.mesh, jitter)
	draw_vertex_ids(app, rect, cam, &r.mesh, jitter)
	draw_hover_strip(app, rect, jitter)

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
	rl.DrawTextEx(
		ui_font(app),
		cstr(info, info_buf[:]),
		{rect.x + 12, rect.y + 10},
		UI_TEXT_SIZE,
		1,
		LABEL_TEXT,
	)
	if wrap_zip || is_spirale(app) {
		header := fmt.tprintf("last_tri %d    last vertex %d", pb.last_tri, pb.last_vertex)
		if is_spirale(app) {
			header = fmt.tprintf("last vertex %d", pb.last_vertex)
		}
		header_buf: [128]u8
		cs := cstr(header, header_buf[:])
		size := f32(UI_TEXT_SIZE)
		w := rl.MeasureTextEx(ui_font(app), cs, size, 1).x
		// One line below the phase/step readout on the left.
		header_y := rect.y + 10 + size + 4
		rl.DrawTextEx(
			ui_font(app),
			cs,
			{rect.x + rect.width - w - 12, header_y},
			size,
			1,
			LABEL_TEXT,
		)
	}


	rl.GuiCheckBox(overlays.tri, "Tri IDs", &app.show_triangle_ids)
	if !hide_id_options {
		rl.GuiCheckBox(overlays.tri_orig, "orig", &app.show_triangle_orig)
		rl.GuiCheckBox(overlays.tri_new, "new", &app.show_triangle_new)
	}
	rl.GuiCheckBox(overlays.vert, "Vert IDs", &app.show_vertex_ids)
	if !hide_id_options {
		rl.GuiCheckBox(overlays.vert_orig, "orig", &app.show_vertex_orig)
		rl.GuiCheckBox(overlays.vert_new, "new", &app.show_vertex_new)
		rl.GuiCheckBox(overlays.marks, "Marks", &app.show_vertex_marks)
	}
	rl.GuiCheckBox(overlays.near, "Only near IDs", &app.show_only_near_ids)
	rl.GuiCheckBox(overlays.pos, "V positions", &app.show_vertex_positions)
	draw_viewport_legend(app, rect)

	hint :=
		"orbit: drag | pan: right-drag | zoom: wheel | arrows: orbit | R: reset" if app.camera.mode == .ORBIT && !app.event_focus else "events: up/down navigate | click viewport to release focus" if app.event_focus else "fly: WASD/QE | look: drag | speed: wheel | Shift: fast | R: reset"
	hint_buf: [256]u8
	rl.DrawTextEx(
		ui_font(app),
		cstr(hint, hint_buf[:]),
		{rect.x + 12, rect.y + rect.height - 28},
		UI_SMALL_TEXT_SIZE,
		1,
		rl.Color{70, 74, 82, 255},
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
	wrap_zip := is_wrap_zip(app)
	line1 :=
		"green arrow = FREE_LEFT     blue arrow = FREE_RIGHT     red = ZIP snap" if wrap_zip else "black dot = current vertex     pink corner = active corner"
	line2 :=
		"attached triangles snap into place on ZIP" if wrap_zip else "marks: black dot = unvisited   empty dot = border   X = visited"
	text_buf: [128]u8
	text2_buf: [128]u8
	cs1 := cstr(line1, text_buf[:])
	cs2 := cstr(line2, text2_buf[:])
	w1 := rl.MeasureTextEx(font, cs1, size, 1).x
	w2 := rl.MeasureTextEx(font, cs2, size, 1).x
	line_h := size + 4
	show_second := wrap_zip || (!is_spirale(app) && app.show_vertex_marks)
	lines: i32 = show_second ? 2 : 1
	w := show_second ? max(w1, w2) : w1
	h := line_h * f32(lines) + 8
	x := rect.x + rect.width - w - 24
	y := rect.y + rect.height - h - 62
	if x < rect.x + 8 {
		x = rect.x + 8
	}
	rl.DrawRectangleRec({x - 6, y - 3, w + 12, h}, rl.Color{255, 255, 255, 200})
	rl.DrawRectangleLinesEx({x - 6, y - 3, w + 12, h}, 1, rl.Color{190, 196, 206, 220})
	rl.DrawTextEx(font, cs1, {x, y}, size, 1, LABEL_TEXT)
	if show_second {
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
		a := wrap_corner_position(pb, t, int(ct.next(c)), jitter)
		b := wrap_corner_position(pb, t, int(ct.prev(c)), jitter)
		boundary := t.op[c] == ct.INVALID_CORNER
		rlgl.SetLineWidth(boundary ? 2.5 : 1)
		rl.DrawLine3D(a, b, boundary ? boundary_color : edge_color)
	}
	rlgl.SetLineWidth(1)
}

/*
Wrap & zip free-edge arrows. Each FREE marker is stored on the corner opposite
its edge, like the decoder's `op` table. Arrow sits inside the face, shorter
than the edge. FREE_LEFT points CW, FREE_RIGHT points CCW (seen from front).
*/
draw_free_arrows :: proc(app: ^App, pb: ^vis.Playback, t: ^ct.Corner_Table, jitter: f32) {
	if pb == nil || pb.mode != .DECOMPRESS || pb.decoder != .WRAP_AND_ZIP {
		return
	}
	if pb.phase == .GEOMETRY || pb.finished {
		return
	}
	n_triangles := len(t.c2v) / 3
	for ti in 0 ..< n_triangles {
		if !vis.visible_triangle(pb, ti) {
			continue
		}
		for e in 0 ..< 3 {
			corner := 3 * ti + e
			marker := vis.corner_free_marker(pb, corner)
			if marker == 0 {
				continue
			}
			draw_free_arrow(app, pb, t, corner, marker, jitter)
		}
		// The first triangle of a boundary component has no FREE marker on its
		// base edge, yet that edge is the starting gate. Mark it blue so the
		// component's entry edge is just as readable as the later gates.
		if vis.triangle_is_initial(pb, ti) {
			tip := 3 * ti
			component := vis.triangle_component(pb, ti)
			current := component < 0 || pb.current_component < 0 ||
				component == pb.current_component
			if current && vis.corner_free_marker(pb, tip) == 0 {
				draw_free_arrow(app, pb, t, tip, 2, jitter)
			}
		}
	}
}

@(private)
draw_free_arrow :: proc(
	app: ^App,
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	corner: int,
	marker: u8,
	jitter: f32,
) {
	cam_pos := camera_pos(app.camera)
	c := ct.Corner(corner)
	tip := wrap_corner_position(pb, t, int(c), jitter)
	p1 := wrap_corner_position(pb, t, int(ct.next(c)), jitter)
	p2 := wrap_corner_position(pb, t, int(ct.prev(c)), jitter)
	center := (tip + p1 + p2) / 3

	edge := p1 - p2
	edge_len := linalg.length(edge)
	if edge_len < 0.0001 {
		return
	}
	// CCW (front-face winding) = next(c)->prev(c), CW = prev(c)->next(c).
	dir := edge / edge_len // CW: p2 -> p1
	if marker == 2 { // FREE_RIGHT = CCW
		dir = -dir
	}
	normal := linalg.cross(p1 - tip, p2 - tip)
	n_len := linalg.length(normal)
	if n_len < 0.000001 {
		normal = ct.Vec3{0, 1, 0}
		n_len = 1
	}
	normal = normal / n_len
	// Keep the lift on the side the camera actually sees; otherwise the
	// arrow can sink behind the face at some orbit angles.
	if linalg.dot(normal, cam_pos - center) < 0 {
		normal = -normal
	}
	inward := linalg.cross(normal, dir)
	edge_mid := (p1 + p2) * 0.5
	if linalg.dot(inward, center - edge_mid) < 0 {
		inward = -inward
	}
	inward_len := linalg.length(inward)
	if inward_len < 0.000001 {
		return
	}
	inward = inward / inward_len

	// Compact arrow well inside the face, parallel to the edge.
	arrow_len := edge_len * 0.42
	head_len := arrow_len * 0.38
	shaft_len := arrow_len - head_len
	shaft_half_width := max(edge_len * 0.022, jitter * 0.012)
	head_half_width := shaft_half_width * 2.2
	inset := min(max(edge_len * 0.05, head_half_width * 1.2), edge_len * 0.40)
	mid := edge_mid + inward * inset
	// Lift along the face normal so the arrow never z-fights with the face.
	lift := normal * max(edge_len * 0.035, jitter * 0.05)
	mid = mid + lift

	tail := mid - dir * (arrow_len * 0.5)
	head_base := mid + dir * (shaft_len - arrow_len * 0.5)
	head_tip := head_base + dir * head_len
	tail_l := tail - inward * shaft_half_width
	tail_r := tail + inward * shaft_half_width
	hb_l := head_base - inward * shaft_half_width
	hb_r := head_base + inward * shaft_half_width

	color := FREE_LEFT_COLOR if marker == 1 else FREE_RIGHT_COLOR
	// Draw the shaft as a thin quad: 3D line width is not reliable on all
	// GL backends, while a quad gives a consistent, slightly thicker arrow.
	rl.DrawTriangle3D(tail_l, tail_r, hb_r, color)
	rl.DrawTriangle3D(tail_l, hb_r, hb_l, color)
	rl.DrawTriangle3D(tail_r, tail_l, hb_l, color)
	rl.DrawTriangle3D(tail_r, hb_l, hb_r, color)
	// Filled flat head lies in the same plane as the shaft and face.
	rl.DrawTriangle3D(
		head_tip,
		head_base + inward * head_half_width,
		head_base - inward * head_half_width,
		color,
	)
	rl.DrawTriangle3D(
		head_tip,
		head_base - inward * head_half_width,
		head_base + inward * head_half_width,
		color,
	)
}

// One-frame pulse around the triangles touched by the last ZIP event.
draw_zip_flash :: proc(app: ^App, pb: ^vis.Playback, t: ^ct.Corner_Table, jitter: f32) {
	if pb == nil || pb.mode != .DECOMPRESS || pb.decoder != .WRAP_AND_ZIP {
		return
	}
	if pb.last_kind != .ZIP || pb.zip_corner_a < 0 {
		return
	}
	corners := [2]int{pb.zip_corner_a, pb.zip_corner_b}
	drawn := -1
	for corner in corners {
		if corner < 0 {
			continue
		}
		ti := corner / 3
		if ti == drawn || !vis.visible_triangle(pb, ti) {
			continue
		}
		drawn = ti
		a, b, c, ok := triangle_positions(pb, t, ti, jitter)
		if !ok {
			continue
		}
		rlgl.SetLineWidth(5)
		rl.DrawLine3D(a, b, ZIP_FLASH_COLOR)
		rl.DrawLine3D(b, c, ZIP_FLASH_COLOR)
		rl.DrawLine3D(c, a, ZIP_FLASH_COLOR)
		rlgl.SetLineWidth(1)
	}
}

/*
The gate edge is the current corner's opposite edge; the dashed magenta line is
the neighbouring gate across it. Both are intentionally louder than the mesh.
*/
draw_current_edge :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	corner: int,
	view_dist: f32,
	jitter: f32,
) {
	if corner < 0 || corner >= len(t.c2v) || corner >= len(t.op) {
		return
	}
	c := ct.Corner(corner)
	a := wrap_corner_position(pb, t, int(ct.next(c)), jitter)
	b := wrap_corner_position(pb, t, int(ct.prev(c)), jitter)
	rlgl.SetLineWidth(4)
	rl.DrawLine3D(a, b, GATE_COLOR)
	rlgl.SetLineWidth(1)

	o := t.op[c]
	if o < 0 || int(o) >= len(t.c2v) {
		return
	}
	oa := wrap_corner_position(pb, t, int(ct.next(o)), jitter)
	ob := wrap_corner_position(pb, t, int(ct.prev(o)), jitter)
	draw_dashed_line_3d(oa, ob, GATE_COLOR, max(view_dist * 0.025, 0.01))
}

draw_corner_marker :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
	cam_pos: ct.Vec3,
) {
	if corner < 0 || corner >= len(t.c2v) {
		return
	}
	c := ct.Corner(corner)
	v := t.c2v[c]
	if int(v) < 0 || int(v) >= len(t.pos) {
		return
	}
	tip := wrap_corner_position(pb, t, int(c), jitter)
	r := t.c2v[ct.next(c)]
	l := t.c2v[ct.prev(c)]
	if int(r) < 0 || int(r) >= len(t.pos) || int(l) < 0 || int(l) >= len(t.pos) {
		return
	}
	pr := wrap_corner_position(pb, t, int(ct.next(c)), jitter)
	pl := wrap_corner_position(pb, t, int(ct.prev(c)), jitter)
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
	rl.DrawTriangle3D(tip, a, b, GATE_COLOR)
	rl.DrawTriangle3D(tip, b, a, GATE_COLOR)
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


project_to_viewport :: proc(
	rect: rl.Rectangle,
	cam: rl.Camera3D,
	p: ct.Vec3,
) -> (
	rl.Vector2,
	bool,
) {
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
	inside :=
		screen.x >= rect.x &&
		screen.x <= rect.x + rect.width &&
		screen.y >= rect.y &&
		screen.y <= rect.y + rect.height
	return screen, inside
}

project_to_viewport_depth :: proc(
	rect: rl.Rectangle,
	cam: rl.Camera3D,
	p: ct.Vec3,
) -> (
	rl.Vector2,
	f32,
	bool,
) {
	eye := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	forward := linalg.normalize(ct.Vec3{cam.target.x, cam.target.y, cam.target.z} - eye)
	depth := linalg.dot(p - eye, forward)
	if depth <= 0.001 {
		return {}, 0, false
	}
	screen := rl.GetWorldToScreenEx(p, cam, c.int(rect.width), c.int(rect.height))
	screen.x += rect.x
	screen.y += rect.y
	inside :=
		screen.x >= rect.x &&
		screen.x <= rect.x + rect.width &&
		screen.y >= rect.y &&
		screen.y <= rect.y + rect.height
	return screen, depth, inside
}

request_focus_camera :: proc(
	app: ^App,
	point: ct.Vec3,
	radius_hint: f32 = 0,
	view_dir: ct.Vec3 = {},
) {
	app.focus_pending = true
	app.focus_point = point
	app.focus_radius = radius_hint
	app.focus_dir = view_dir
}

// Move/zoom camera to a point without changing playback state.
focus_camera_on_point :: proc(
	app: ^App,
	point: ct.Vec3,
	radius_hint: f32 = 0,
	view_dir: ct.Vec3 = {},
) {
	c := &app.camera
	radius := max(radius_hint, c.scene_radius * 0.18, 0.05)
	dist := max(fit_distance(radius, viewport_aspect(app)), 0.02)
	if linalg.length(view_dir) > 0.0001 {
		outward := linalg.normalize(view_dir)
		// Orbit stores target->eye in camera_dir(). Fly stores view-forward in camera_dir().
		dir := outward if c.mode == .ORBIT else -outward
		c.yaw = math.atan2(dir.x, dir.z)
		c.pitch = clamp(math.asin(clamp(dir.y, -1, 1)), -1.55, 1.55)
	}
	c.target = point
	if c.mode == .ORBIT {
		c.dist = dist
	} else {
		c.pos = point - camera_forward(c^) * dist
	}
}

triangle_center :: proc(
	pb: ^vis.Playback,
	mesh: ^ct.Corner_Table,
	ti: int,
	jitter: f32,
) -> (
	ct.Vec3,
	bool,
) {
	a, b, c, ok := triangle_positions(pb, mesh, ti, jitter)
	if !ok {
		return {}, false
	}
	return (a + b + c) / 3, true
}

corner_focus_point :: proc(
	pb: ^vis.Playback,
	mesh: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
) -> (
	ct.Vec3,
	bool,
) {
	if corner < 0 || corner >= len(mesh.c2v) {
		return {}, false
	}
	c := ct.Corner(corner)
	v := int(mesh.c2v[c])
	if v < 0 || v >= len(mesh.pos) {
		return {}, false
	}
	// Focus near the corner vertex but biased into the triangle for context.
	p := display_position(pb, mesh, v, jitter)
	if ti_center, ok := triangle_center(pb, mesh, int(c / 3), jitter); ok {
		return p + (ti_center - p) * 0.25, true
	}
	return p, true
}

focus_corner :: proc(app: ^App, corner: int) {
	r := current_result(app)
	if r == nil {return}
	jitter := max(app.camera.scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION
	if p, ok := corner_focus_point(&app.playback_state, &r.mesh, corner, jitter); ok {
		view_dir := ct.Vec3{}
		if a, b, c, tok := triangle_positions(&app.playback_state, &r.mesh, corner / 3, jitter);
		   tok {
			n := linalg.cross(b - a, c - a)
			if linalg.length(n) > 0.0001 {
				view_dir = linalg.normalize(n)
			}
		}
		focus_camera_on_point(app, p, app.camera.scene_radius * 0.12, view_dir)
	}
}

focus_vertex :: proc(app: ^App, vertex: int) {
	r := current_result(app)
	if r == nil || vertex < 0 || vertex >= len(r.mesh.pos) {return}
	pb := &app.playback_state
	jitter := max(app.camera.scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION
	p := display_position(pb, &r.mesh, vertex, jitter)
	// Pick a visible incident triangle normal so double-click also rotates.
	view_dir := ct.Vec3{}
	cam_pos := camera_pos(app.camera)
	n_triangles := len(r.mesh.c2v) / 3
	for ti in 0 ..< n_triangles {
		if !vis.visible_triangle(pb, ti) {continue}
		hit := false
		for e in 0 ..< 3 {
			if int(r.mesh.c2v[3 * ti + e]) == vertex {hit = true; break}
		}
		if !hit {continue}
		a, b, c, ok := triangle_positions(pb, &r.mesh, ti, jitter)
		if !ok {continue}
		n := linalg.cross(b - a, c - a)
		if linalg.length(n) <= 0.0001 {continue}
		n = linalg.normalize(n)
		center := (a + b + c) / 3
		front := linalg.dot(n, cam_pos - center) > 0
		if !front {
			n = -n
			front = true
		}
		view_dir = n
		if front {break}
	}
	focus_camera_on_point(app, p, app.camera.scene_radius * 0.10, view_dir)
}

focus_triangle :: proc(app: ^App, tri: int) {
	r := current_result(app)
	if r == nil {return}
	jitter := max(app.camera.scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION
	a, b, c, ok := triangle_positions(&app.playback_state, &r.mesh, tri, jitter)
	if !ok {return}
	center := (a + b + c) / 3
	n := linalg.cross(b - a, c - a)
	if linalg.length(n) < 0.0001 {
		n = camera_pos(app.camera) - center
	}
	if linalg.length(n) < 0.0001 {
		n = {0, 1, 0}
	}
	// Winding/front normal: this is the side the mesh renders as front-facing.
	focus_camera_on_point(app, center, app.camera.scene_radius * 0.16, linalg.normalize(n))
}

focus_step_triangle :: proc(app: ^App, step: int) {
	pb := &app.playback_state
	if step < 0 || step >= len(pb.tri_of_step) {return}
	tri := pb.tri_of_step[step]
	if tri >= 0 {
		focus_triangle(app, tri)
	}
}

focus_symbol_index :: proc(app: ^App, symbol_index: int) {
	pb := &app.playback_state
	if symbol_index < 0 {return}
	// Compression symbol history is in traversal/step order.
	if pb.mode == .COMPRESS {
		if symbol_index >= 0 && symbol_index < len(pb.tri_of_step) {
			focus_triangle(app, pb.tri_of_step[symbol_index])
		}
		return
	}
	// Decompression remaining string is shown in traversal order; best-effort map
	// by counting non-consumed symbols in the same order.
	if pb.reverse {
		// Spirale Reversi consumes from back; remaining is still front-to-back.
		// Map displayed index to the nth remaining step in forward order.
		remaining := 0
		for step in 0 ..< len(pb.decode_symbols) {
			consumed := step < len(pb.decode_consumed) && pb.decode_consumed[step]
			if consumed {continue}
			if remaining == symbol_index {
				focus_step_triangle(app, step)
				return
			}
			remaining += 1
		}
	} else {
		remaining := 0
		for step in 0 ..< len(pb.decode_symbols) {
			consumed := step < len(pb.decode_consumed) && pb.decode_consumed[step]
			if consumed {continue}
			if remaining == symbol_index {
				focus_step_triangle(app, step)
				return
			}
			remaining += 1
		}
	}
}

Depth_Buffer :: struct {
	w, h:  int,
	depth: [dynamic]f32,
}

depth_clear :: proc(db: ^Depth_Buffer, w, h: int) {
	if w <= 0 || h <= 0 {return}
	db.w = w
	db.h = h
	need := w * h
	if len(db.depth) != need {
		resize(&db.depth, need)
	}
	for i in 0 ..< need {
		db.depth[i] = 1e30
	}
}

depth_set :: proc(db: ^Depth_Buffer, x, y: int, d: f32) {
	if x < 0 || y < 0 || x >= db.w || y >= db.h {return}
	i := y * db.w + x
	if d < db.depth[i] {
		db.depth[i] = d
	}
}

depth_sample :: proc(db: ^Depth_Buffer, rect: rl.Rectangle, p: rl.Vector2, d: f32) -> bool {
	if db.w <= 0 || db.h <= 0 {return false}
	x := int((p.x - rect.x) / rect.width * f32(db.w))
	y := int((p.y - rect.y) / rect.height * f32(db.h))
	if x < 0 || y < 0 || x >= db.w || y >= db.h {return true}
	// small tolerance avoids hiding labels on their own surface
	return d > db.depth[y * db.w + x] + max(d * 0.01, 0.01)
}

depth_raster_tri :: proc(
	db: ^Depth_Buffer,
	rect: rl.Rectangle,
	a, b, c: rl.Vector2,
	da, dbb, dc: f32,
) {
	min_x := clamp(
		int(math.floor(min(a.x, min(b.x, c.x)) - rect.x) / rect.width * f32(db.w)),
		0,
		db.w - 1,
	)
	max_x := clamp(
		int(math.ceil(max(a.x, max(b.x, c.x)) - rect.x) / rect.width * f32(db.w)),
		0,
		db.w - 1,
	)
	min_y := clamp(
		int(math.floor(min(a.y, min(b.y, c.y)) - rect.y) / rect.height * f32(db.h)),
		0,
		db.h - 1,
	)
	max_y := clamp(
		int(math.ceil(max(a.y, max(b.y, c.y)) - rect.y) / rect.height * f32(db.h)),
		0,
		db.h - 1,
	)
	area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
	if abs(area) < 0.0001 {return}
	for py in min_y ..= max_y {
		sy := rect.y + (f32(py) + 0.5) / f32(db.h) * rect.height
		for px in min_x ..= max_x {
			sx := rect.x + (f32(px) + 0.5) / f32(db.w) * rect.width
			w0 := ((b.x - a.x) * (sy - a.y) - (b.y - a.y) * (sx - a.x)) / area
			w1 := ((c.x - b.x) * (sy - b.y) - (c.y - b.y) * (sx - b.x)) / area
			w2 := 1 - w0 - w1
			if w0 < -0.01 || w1 < -0.01 || w2 < -0.01 {continue}
			d := w1 * da + w2 * dbb + w0 * dc
			depth_set(db, px, py, d)
		}
	}
}

build_depth_buffer :: proc(
	db: ^Depth_Buffer,
	rect: rl.Rectangle,
	cam: rl.Camera3D,
	pb: ^vis.Playback,
	mesh: ^ct.Corner_Table,
	jitter: f32,
) {
	// Low-res depth buffer: cheap occlusion test for 2D labels.
	// Rasterize the shrunken visible face shape (same as rendered) so labels
	// don't "pop through" the intentional edge gaps.
	w := clamp(int(rect.width / 3), 96, 640)
	h := clamp(int(rect.height / 3), 96, 480)
	depth_clear(db, w, h)
	eye := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	n_triangles := len(mesh.c2v) / 3
	for ti in 0 ..< n_triangles {
		if !vis.visible_triangle(pb, ti) {continue}
		a, b, c, ok := triangle_positions(pb, mesh, ti, jitter)
		if !ok {continue}
		normal := linalg.cross(b - a, c - a)
		center := (a + b + c) / 3
		if linalg.dot(normal, eye - center) <= 0 {continue}
		a2, b2, c2 := shrink_triangle(a, b, c, 0.965)
		sa, da, oka := project_to_viewport_depth(rect, cam, a2)
		sb, dbb, okb := project_to_viewport_depth(rect, cam, b2)
		sc, dc, okc := project_to_viewport_depth(rect, cam, c2)
		if !oka || !okb || !okc {continue}
		depth_raster_tri(db, rect, sa, sb, sc, da, dbb, dc)
	}
}

draw_vertex_marks_3d :: proc(app: ^App, cam: rl.Camera3D, mesh: ^ct.Corner_Table, jitter: f32) {
	if !app.show_vertex_marks {
		return
	}
	pb := &app.playback_state
	cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}
	size := max(app.camera.scene_radius * 0.012, 0.008)
	for v in 0 ..< len(mesh.pos) {
		pos := display_position(pb, mesh, v, jitter)
		if !vertex_visible_for_marks(app, pb, mesh, v, cam_pos, jitter) {
			continue
		}
		offset_dir := cam_pos - pos
		olen := linalg.length(offset_dir)
		if olen <= 0.0001 {
			continue
		}
		p := pos + offset_dir / olen * size * 0.15
		mark := 0
		if v < len(pb.marks) {
			mark = pb.marks[v]
		}
		if mark == 0 {
			rl.DrawSphere(p, size * 0.55, VERTEX_COLOR)
		} else if mark == 2 {
			draw_billboard_ring(p, cam, size * 0.75, VERTEX_COLOR)
		} else {
			draw_billboard_x(p, cam, size * 0.85, VERTEX_COLOR)
		}
	}
}

vertex_visible_for_marks :: proc(
	app: ^App,
	pb: ^vis.Playback,
	mesh: ^ct.Corner_Table,
	v: int,
	cam_pos: ct.Vec3,
	jitter: f32,
) -> bool {
	if app.show_vertex_ids && v >= 0 && v < len(app.vertex_visible) {
		return app.vertex_visible[v]
	}
	// Fallback: visible if any incident visible triangle faces camera.
	n_triangles := len(mesh.c2v) / 3
	for ti in 0 ..< n_triangles {
		if !vis.visible_triangle(pb, ti) {continue}
		hit := false
		for e in 0 ..< 3 {
			if int(mesh.c2v[3 * ti + e]) == v {hit = true; break}
		}
		if !hit {continue}
		a, b, c, ok := triangle_positions(pb, mesh, ti, jitter)
		if !ok {continue}
		normal := linalg.cross(b - a, c - a)
		center := (a + b + c) / 3
		if linalg.dot(normal, cam_pos - center) > 0 {return true}
	}
	return false
}

draw_billboard_x :: proc(center: ct.Vec3, cam: rl.Camera3D, size: f32, color: rl.Color) {
	right := linalg.normalize(linalg.cross(camera_forward_from_cam(cam), ct.Vec3{0, 1, 0}))
	up := linalg.normalize(linalg.cross(right, camera_forward_from_cam(cam)))
	a := right + up
	b := right - up
	rl.DrawLine3D(center - a * size, center + a * size, color)
	rl.DrawLine3D(center - b * size, center + b * size, color)
}

draw_billboard_ring :: proc(center: ct.Vec3, cam: rl.Camera3D, radius: f32, color: rl.Color) {
	right := linalg.normalize(linalg.cross(camera_forward_from_cam(cam), ct.Vec3{0, 1, 0}))
	up := linalg.normalize(linalg.cross(right, camera_forward_from_cam(cam)))
	segments :: 12
	prev := center + right * radius
	for i in 1 ..= segments {
		ang := f32(i) / f32(segments) * math.TAU
		p := center + right * (math.cos(ang) * radius) + up * (math.sin(ang) * radius)
		rl.DrawLine3D(prev, p, color)
		prev = p
	}
}

camera_forward_from_cam :: proc(cam: rl.Camera3D) -> ct.Vec3 {
	return linalg.normalize(
		ct.Vec3{cam.target.x, cam.target.y, cam.target.z} -
		ct.Vec3{cam.position.x, cam.position.y, cam.position.z},
	)
}

// IDs are drawn for every element currently visible in the viewport, not just
// the active triangle and its neighbours. Back-facing triangles are skipped to
// reduce clutter.
id_near_ok :: proc(app: ^App, p: ct.Vec3) -> bool {
	if !app.show_only_near_ids {
		return true
	}
	// "Near" = close to current camera target, scaled by zoom/scene.
	limit := max(app.camera.dist * 0.45, app.camera.scene_radius * 0.20)
	return linalg.length(p - app.camera.target) <= limit
}

draw_triangle_ids :: proc(
	app: ^App,
	rect: rl.Rectangle,
	cam: rl.Camera3D,
	mesh: ^ct.Corner_Table,
	jitter: f32,
) {
	if !app.show_triangle_ids {
		return
	}
	pb := &app.playback_state
	n_triangles := len(mesh.c2v) / 3
	label_buf: [32]u8
	text_cbuf: [64]u8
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
		if !id_near_ok(app, center) {
			continue
		}
		normal := linalg.cross(b - a, c - a)
		if linalg.dot(normal, cam_pos - center) <= 0 {
			continue
		}
		screen, depth, visible := project_to_viewport_depth(rect, cam, center)
		if !visible || depth_sample(&app.depth, rect, screen, depth) {
			continue
		}
		step := pb.step_of_tri[ti] if ti < len(pb.step_of_tri) else -1
		if is_wrap_zip(app) || is_spirale(app) {
			// Both decoders only know decoder-local ids; there is no original
			// triangle id. Show the "new" (step) id only.
			text := ""
			if step >= 0 {
				text = fmt.bprintf(label_buf[:], "T%d", step)
			} else {
				text = fmt.bprintf(label_buf[:], "T%d", ti)
			}
			cs := cstr(text, text_cbuf[:])
			size := f32(UI_SMALL_TEXT_SIZE)
			m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
			draw_tag(app, {screen.x - m.x / 2, screen.y - m.y / 2}, text)
			continue
		}
		show_orig := app.show_triangle_orig
		show_new := app.show_triangle_new
		if !show_orig && !show_new {
			show_orig = true
			show_new = true
		}
		both := show_orig && show_new
		if show_orig {
			text := fmt.bprintf(label_buf[:], "T%d", ti)
			cs := cstr(text, text_cbuf[:])
			size := f32(UI_SMALL_TEXT_SIZE)
			m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
			y := screen.y - m.y / 2 - (m.y / 2 + 2 if both else 0)
			draw_tag(app, {screen.x - m.x / 2, y}, text)
		}
		if show_new {
			text := ""
			if step >= 0 {
				text = fmt.bprintf(label_buf[:], "T%d", step)
			} else {
				text = fmt.bprintf(label_buf[:], "T?")
			}
			cs := cstr(text, text_cbuf[:])
			size := f32(UI_SMALL_TEXT_SIZE)
			m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
			y := screen.y - m.y / 2 + (m.y / 2 + 2 if both else 0)
			draw_tag(app, {screen.x - m.x / 2, y}, text)
		}
	}
}

draw_vertex_ids :: proc(
	app: ^App,
	rect: rl.Rectangle,
	cam: rl.Camera3D,
	mesh: ^ct.Corner_Table,
	jitter: f32,
) {
	if !app.show_vertex_ids && !app.show_vertex_positions {
		return
	}
	pb := &app.playback_state
	label_buf: [32]u8
	text_cbuf: [64]u8
	pos_cbuf: [192]u8
	row_h := f32(UI_SMALL_TEXT_SIZE) + 6
	for v in 0 ..< len(mesh.pos) {
		if v < len(app.vertex_visible) && !app.vertex_visible[v] {
			continue
		}
		pos := display_position(pb, mesh, v, jitter)
		if !id_near_ok(app, pos) {
			continue
		}
		screen, depth, visible := project_to_viewport_depth(rect, cam, pos)
		if !visible || depth_sample(&app.depth, rect, screen, depth) {
			continue
		}
		below_y := screen.y + 8
		if app.show_vertex_ids {
			if is_wrap_zip(app) || is_spirale(app) {
				// Decoder-local (new) vertex id only; no original mapping is
				// shown for these decoders anymore.
				text := fmt.bprintf(label_buf[:], "V%d", v)
				cs := cstr(text, text_cbuf[:])
				size := f32(UI_SMALL_TEXT_SIZE)
				m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
				draw_tag(app, {screen.x - m.x / 2, below_y}, text)
				below_y += row_h
			} else {
				new_id := pb.vertex_emit_of_orig[v] if v < len(pb.vertex_emit_of_orig) else -1
				show_orig := app.show_vertex_orig
				show_new := app.show_vertex_new
				if !show_orig && !show_new {
					show_orig = true
					show_new = true
				}
				both := show_orig && show_new
				if show_orig {
					text := fmt.bprintf(label_buf[:], "V%d", v)
					cs := cstr(text, text_cbuf[:])
					size := f32(UI_SMALL_TEXT_SIZE)
					m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
					y := screen.y - 10 - m.y - (2 if both else 0)
					if !both {
						y = below_y
						below_y += row_h
					} else {
						// orig above, new below
						y = screen.y - m.y - 8
					}
					draw_tag(app, {screen.x - m.x / 2, y}, text)
				}
				if show_new {
					text := ""
					if new_id >= 0 {
						text = fmt.bprintf(label_buf[:], "V%d", new_id)
					} else {
						text = fmt.bprintf(label_buf[:], "V?")
					}
					cs := cstr(text, text_cbuf[:])
					size := f32(UI_SMALL_TEXT_SIZE)
					m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
					draw_tag(app, {screen.x - m.x / 2, below_y}, text)
					below_y += row_h
				}
			}
		}
		if app.show_vertex_positions {
			text := vertex_position_text(pb, mesh, v, jitter)
			cs := cstr(text, pos_cbuf[:])
			size := f32(UI_SMALL_TEXT_SIZE)
			m := rl.MeasureTextEx(ui_font(app), cs, size, 1)
			draw_tag(app, {screen.x - m.x / 2, below_y}, text)
		}
	}
}

// Viewport overlay: show the current drawn position only. Before a vertex is
// decoded, show unknown coords (selection/info panels keep full details).
vertex_position_text :: proc(
	pb: ^vis.Playback,
	mesh: ^ct.Corner_Table,
	v: int,
	jitter: f32,
) -> string {
	if pb != nil &&
	   pb.mode == .DECOMPRESS &&
	   v >= 0 &&
	   v < len(pb.vertex_done) &&
	   !pb.vertex_done[v] {
		return "(?, ?, ?)"
	}
	drawn := display_position(pb, mesh, v, jitter)
	return fmt.tprintf("(%.3f %.3f %.3f)", drawn.x, drawn.y, drawn.z)
}

// A vertex is visible when at least one incident visible triangle faces the
// camera. This keeps vertex IDs in sync with decode reveal and culls back-facing
// clutter.
update_vertex_visibility :: proc(
	app: ^App,
	mesh: ^ct.Corner_Table,
	cam_pos: ct.Vec3,
	jitter: f32,
) {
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
	text_buf: [192]u8
	cs := cstr(text, text_buf[:])
	measure := rl.MeasureTextEx(font, cs, size, 1)
	rect := rl.Rectangle{pos.x - 2, pos.y - 1, measure.x + 4, measure.y + 2}
	rl.DrawRectangleRec(rect, LABEL_BG)
	rl.DrawTextEx(font, cs, pos, size, 1, LABEL_TEXT)
}

operation_color :: proc(symbol: u8) -> (rl.Color, bool) {
	switch symbol {
	case 'C':
		return rl.Color{255, 220, 0, 255}, true // #ffdc00
	case 'L':
		return rl.Color{217, 160, 102, 255}, true // #d9a066
	case 'R':
		return rl.Color{111, 168, 240, 255}, true // #6fa8f0
	case 'S':
		return rl.Color{95, 224, 95, 255}, true // #5fe05f
	case 'E':
		return rl.Color{240, 64, 64, 255}, true // #f04040
	case 'M':
		return rl.Color{197, 138, 249, 255}, true // #c58af9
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
	if int(va) < 0 ||
	   int(vb) < 0 ||
	   int(vc) < 0 ||
	   int(va) >= len(t.pos) ||
	   int(vb) >= len(t.pos) ||
	   int(vc) >= len(t.pos) {
		return
	}
	return wrap_corner_position(pb, t, c0, jitter),
		wrap_corner_position(pb, t, c0 + 1, jitter),
		wrap_corner_position(pb, t, c0 + 2, jitter),
		true
}

/*
During decompression replay the final mesh already contains the decoded
positions, so no second geometry store is needed. A vertex is drawn at its
decoded position once its V event has been replayed; before that it keeps a
deterministic offset derived from its index. This makes the geometry phase read
as vertices snapping into place instead of the completed model appearing all at
once. Wrap&zip connectivity uses this same offset as base (no phase jump).
*/
display_position :: proc(pb: ^vis.Playback, t: ^ct.Corner_Table, v: int, jitter: f32) -> ct.Vec3 {
	if v < 0 || v >= len(t.pos) {
		return {}
	}
	if pb == nil || pb.mode != .DECOMPRESS || !pb.distort_geometry {
		return t.pos[v]
	}
	if v < len(pb.vertex_done) && pb.vertex_done[v] {
		return t.pos[v]
	}
	// Non-wrap decompression keeps the deterministic pre-snap offset.
	// Wrap&Zip: no random jitter (caused broken/intersecting mesh); keep true pos.
	if pb.decoder == .WRAP_AND_ZIP {
		return t.pos[v]
	}
	return t.pos[v] + jitter_offset(v, jitter)
}

// Position of a triangle corner during wrap & zip replay. Vertex copies stay
// separate (each with its own deterministic jitter) until a GLUE/ZIP event
// unifies them. A merged group is anchored by its oldest triangle, so at a ZIP
// only the newer triangle's shared-edge corners move onto the older displayed
// edge; the older triangle keeps its position and nothing snaps to the final
// decoded geometry (that is the later geometry pass).
wrap_corner_position :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
) -> ct.Vec3 {
	if corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	v := int(t.c2v[corner])
	if pb == nil ||
	   pb.mode != .DECOMPRESS ||
	   pb.decoder != .WRAP_AND_ZIP ||
	   !pb.distort_geometry {
		return display_position(pb, t, v, jitter)
	}
	// Wrap&Zip keeps the detached/jittered connectivity shape during geometry
	// until each vertex is explicitly snapped by a V event. Returning to plain
	// display_position at phase boundary would jump every still-pending vertex.
	if pb.phase != .CONNECTIVITY && pb.phase != .GEOMETRY {
		return display_position(pb, t, v, jitter)
	}
	return wrap_corner_group_position(pb, t, corner, jitter, 0)
}

wrap_corner_group_position :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
	depth: int,
) -> ct.Vec3 {
	if corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	// The peel offset below inspects the group root's gate edge, and those gate
	// corners can themselves be roots of other merged groups. That recursion
	// revisits the same corners exponentially on large meshes (the W&Z freeze).
	// Cache each corner's position for the current playback state instead.
	ensure_corner_position_cache(pb, t, jitter)
	if depth <= 64 {
		switch pb.corner_pos_state[corner] {
		case 2:
			return pb.corner_pos_cache[corner]
		case 1:
			// A merge cycle cannot be resolved by peeling forever; fall back to
			// the unpeeled base at the point where the path closes.
			return wrap_corner_plain_position(t, corner)
		}
		pb.corner_pos_state[corner] = 1
	}
	position := wrap_corner_group_position_uncached(pb, t, corner, jitter, depth)
	if depth <= 64 {
		pb.corner_pos_cache[corner] = position
		pb.corner_pos_state[corner] = 2
	}
	return position
}

ensure_corner_position_cache :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	jitter: f32,
) {
	if pb == nil {
		return
	}
	if pb.corner_pos_serial == pb.state_serial &&
	   pb.corner_pos_jitter == jitter &&
	   pb.corner_pos_mesh == t &&
	   len(pb.corner_pos_cache) == len(t.c2v) &&
	   len(pb.corner_pos_state) == len(t.c2v) {
		return
	}
	resize(&pb.corner_pos_cache, len(t.c2v))
	resize(&pb.corner_pos_state, len(t.c2v))
	for &state in pb.corner_pos_state {
		state = 0
	}
	pb.corner_pos_serial = pb.state_serial
	pb.corner_pos_jitter = jitter
	pb.corner_pos_mesh = t
}

// Unpeeled position used at the depth limit and when a merge cycle closes.
// Wrap&Zip does not jitter undecoded vertices, so the plain position is the
// true mesh position regardless of `vertex_done`.
wrap_corner_plain_position :: proc(t: ^ct.Corner_Table, corner: int) -> ct.Vec3 {
	if corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	v := int(t.c2v[corner])
	if v < 0 || v >= len(t.pos) {
		return {}
	}
	return t.pos[v]
}

wrap_corner_group_position_uncached :: proc(
	pb: ^vis.Playback,
	t: ^ct.Corner_Table,
	corner: int,
	jitter: f32,
	depth: int,
) -> ct.Vec3 {
	if corner < 0 || corner >= len(t.c2v) {
		return {}
	}
	if depth > 64 {
		return wrap_corner_plain_position(t, corner)
	}
	root := vis.corner_group_root(pb, corner)
	if root < 0 || root >= len(t.c2v) {
		root = corner
	}
	v := int(t.c2v[corner])
	if v < 0 || v >= len(t.pos) {
		v = int(t.c2v[root])
	}
	if v < 0 || v >= len(t.pos) {
		return {}
	}
	if v < len(pb.vertex_done) && pb.vertex_done[v] {
		return t.pos[v]
	}
	base := t.pos[v]
	// Peel only corners that still belong to an unmerged tip-root group.
	// Root selection is by replay-time union-find (older triangle authoritative).
	if root % 3 != 0 {
		return base
	}
	c := ct.Corner(root)
	root_v := int(t.c2v[root])
	if root_v < 0 || root_v >= len(t.pos) {
		return base
	}
	root_base := t.pos[root_v]
	gate_next := wrap_corner_group_position(pb, t, int(ct.next(c)), jitter, depth + 1)
	gate_prev := wrap_corner_group_position(pb, t, int(ct.prev(c)), jitter, depth + 1)
	gate_mid := (gate_next + gate_prev) * 0.5
	away := root_base - gate_mid
	away_len := linalg.length(away)
	if away_len > 0.000001 {
		away = away / away_len
	} else {
		normal := linalg.cross(gate_next - root_base, gate_prev - root_base)
		n_len := linalg.length(normal)
		away = normal / n_len if n_len > 0.000001 else ct.Vec3{0, 1, 0}
	}
	gate_len := linalg.length(gate_next - gate_prev)
	peel := clamp(gate_len * 0.18, max(jitter * 0.05, 0.008), max(jitter * 0.18, 0.02))
	return base + away * peel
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

/*
Selection info shared by the bottom hover strip and the right-click window.
`element_info_text` returns one line per fact; `element_summary_text` is the
single-line form for the strip.
*/
element_info_text :: proc(
	app: ^App,
	kind: Info_Kind,
	tri, vertex: int,
	context_step: int,
	context_symbol: u8,
	jitter: f32,
) -> string {
	sb := strings.builder_make(context.temp_allocator)
	r := current_result(app)
	if r == nil || kind == .NONE {
		fmt.sbprintln(&sb, "Nothing pinned.")
		fmt.sbprintln(&sb, "Right-click a triangle or vertex in the viewport.")
		return strings.to_string(sb)
	}
	pb := &app.playback_state
	mesh := &r.mesh
	symbol := context_symbol == 0 ? rune('?') : rune(context_symbol)
	switch kind {
	case .VERTEX:
		if vertex < 0 || vertex >= len(mesh.pos) {
			fmt.sbprintln(&sb, "Vertex out of range.")
		} else {
			if is_wrap_zip(app) || is_spirale(app) {
				fmt.sbprintf(&sb, "Vertex  V%d\n", vertex)
			} else {
				new_id :=
					pb.vertex_emit_of_orig[vertex] if vertex < len(pb.vertex_emit_of_orig) else -1
				fmt.sbprintf(&sb, "Vertex  V%d\n", vertex)
				if new_id >= 0 {
					fmt.sbprintf(&sb, "new     V%d\n", new_id)
				} else {
					fmt.sbprintln(&sb, "new     V?")
				}
			}
			final := mesh.pos[vertex]
			drawn := display_position(pb, mesh, vertex, jitter)
			fmt.sbprintf(&sb, "pos     (%.3f, %.3f, %.3f)\n", final.x, final.y, final.z)
			if linalg.length(drawn - final) > 0.0005 {
				fmt.sbprintf(&sb, "drawn   (%.3f, %.3f, %.3f)\n", drawn.x, drawn.y, drawn.z)
			}
		}
	case .TRIANGLE:
		if tri < 0 || tri >= len(mesh.c2v) / 3 {
			fmt.sbprintln(&sb, "Triangle out of range.")
		} else {
			step := pb.step_of_tri[tri] if tri < len(pb.step_of_tri) else -1
			if is_wrap_zip(app) || is_spirale(app) {
				if step >= 0 {
					fmt.sbprintf(&sb, "Triangle  T%d\n", step)
				} else {
					fmt.sbprintln(&sb, "Triangle  T?")
				}
			} else {
				fmt.sbprintf(&sb, "orig    T%d\n", tri)
				if step >= 0 {
					fmt.sbprintf(&sb, "new     T%d\n", step)
				} else {
					fmt.sbprintln(&sb, "new     T?")
				}
			}
			if a, b, c, ok := triangle_positions(pb, mesh, tri, jitter); ok {
				center := (a + b + c) / 3
				fmt.sbprintf(&sb, "center  (%.3f, %.3f, %.3f)\n", center.x, center.y, center.z)
				va := int(mesh.c2v[3 * tri])
				vb := int(mesh.c2v[3 * tri + 1])
				vc := int(mesh.c2v[3 * tri + 2])
				fmt.sbprintf(&sb, "verts   V%d V%d V%d\n", va, vb, vc)
			}
		}
	case .NONE:
	}
	fmt.sbprintf(&sb, "step %d   symbol %c\n", context_step, symbol)
	return strings.to_string(sb)
}

element_summary_text :: proc(app: ^App, kind: Info_Kind, tri, vertex: int, jitter: f32) -> string {
	if kind == .NONE {
		return ""
	}
	r := current_result(app)
	if r == nil {
		return ""
	}
	pb := &app.playback_state
	mesh := &r.mesh
	switch kind {
	case .VERTEX:
		if vertex < 0 || vertex >= len(mesh.pos) {
			return ""
		}
		final := mesh.pos[vertex]
		drawn := display_position(pb, mesh, vertex, jitter)
		if linalg.length(drawn - final) > 0.0005 {
			return fmt.tprintf(
				"V%d   pos (%.3f, %.3f, %.3f)   drawn (%.3f, %.3f, %.3f)",
				vertex,
				final.x,
				final.y,
				final.z,
				drawn.x,
				drawn.y,
				drawn.z,
			)
		}
		return fmt.tprintf("V%d   pos (%.3f, %.3f, %.3f)", vertex, final.x, final.y, final.z)
	case .TRIANGLE:
		if tri < 0 || tri >= len(mesh.c2v) / 3 {
			return ""
		}
		step := pb.step_of_tri[tri] if tri < len(pb.step_of_tri) else -1
		a, b, c, ok := triangle_positions(pb, mesh, tri, jitter)
		if !ok {
			return ""
		}
		center := (a + b + c) / 3
		if is_wrap_zip(app) || is_spirale(app) {
			if step >= 0 {
				return fmt.tprintf(
					"T%d   center (%.3f, %.3f, %.3f)",
					step,
					center.x,
					center.y,
					center.z,
				)
			}
			return fmt.tprintf("T?   center (%.3f, %.3f, %.3f)", center.x, center.y, center.z)
		}
		return fmt.tprintf(
			"orig T%d   new T%d   center (%.3f, %.3f, %.3f)",
			tri,
			step,
			center.x,
			center.y,
			center.z,
		)
	case .NONE:
	}
	return ""
}

point_in_triangle_2d :: proc(p, a, b, c: rl.Vector2) -> bool {
	d1 := (p.x - b.x) * (a.y - b.y) - (a.x - b.x) * (p.y - b.y)
	d2 := (p.x - c.x) * (b.y - c.y) - (b.x - c.x) * (p.y - c.y)
	d3 := (p.x - a.x) * (c.y - a.y) - (c.x - a.x) * (p.y - a.y)
	has_neg := d1 < 0 || d2 < 0 || d3 < 0
	has_pos := d1 > 0 || d2 > 0 || d3 > 0
	return !(has_neg && has_pos)
}

/*
Picks the element under the pointer: a visible vertex within a small screen
radius wins, otherwise the nearest front-facing triangle containing the point.
*/
update_viewport_hover :: proc(
	app: ^App,
	rect: rl.Rectangle,
	cam: rl.Camera3D,
	mesh: ^ct.Corner_Table,
	jitter: f32,
) {
	app.hover_kind = .NONE
	app.hover_tri = -1
	app.hover_vertex = -1
	mouse := rl.GetMousePosition()
	if !rl.CheckCollisionPointRec(mouse, rect) {
		return
	}
	pb := &app.playback_state
	cam_pos := ct.Vec3{cam.position.x, cam.position.y, cam.position.z}

	best_dist := f32(14)
	for v in 0 ..< len(mesh.pos) {
		if v < len(app.vertex_visible) && !app.vertex_visible[v] {
			continue
		}
		pos := display_position(pb, mesh, v, jitter)
		screen, depth, visible := project_to_viewport_depth(rect, cam, pos)
		if !visible || depth_sample(&app.depth, rect, screen, depth) {
			continue
		}
		dx := screen.x - mouse.x
		dy := screen.y - mouse.y
		dist := math.sqrt(dx * dx + dy * dy)
		if dist <= best_dist {
			best_dist = dist
			app.hover_vertex = v
		}
	}
	if app.hover_vertex >= 0 {
		app.hover_kind = .VERTEX
		return
	}

	best_depth := f32(1.0e30)
	n_triangles := len(mesh.c2v) / 3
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
		sa, da, oka := project_to_viewport_depth(rect, cam, a)
		sb, db, okb := project_to_viewport_depth(rect, cam, b)
		sc, dc, okc := project_to_viewport_depth(rect, cam, c)
		if !oka || !okb || !okc {
			continue
		}
		if !point_in_triangle_2d(mouse, sa, sb, sc) {
			continue
		}
		depth := (da + db + dc) / 3
		if depth < best_depth {
			best_depth = depth
			app.hover_tri = ti
		}
	}
	if app.hover_tri >= 0 {
		app.hover_kind = .TRIANGLE
	}
}

pin_viewport_info :: proc(app: ^App, kind: Info_Kind, tri, vertex: int) {
	if kind == .NONE {
		return
	}
	if !app.info_panel.open {
		x := max(f32(app.win_width) - 320, 20)
		init_panel(&app.info_panel, "Selection info", x, f32(MENU_H) + 60, 290, 176)
	}
	app.info_panel.open = true
	app.info_kind = kind
	app.info_tri = tri
	app.info_vertex = vertex
	pb := &app.playback_state
	app.info_step = pb.current_step
	app.info_symbol = pb.current_symbol
	focus_panel(app, &app.info_panel)
}

/*
Right-drag pans the camera, so only a right-click that barely moves pins the
element hovered when the button went down. This keeps both interactions usable
on the same button.
*/
handle_viewport_info_press :: proc(
	app: ^App,
	rect: rl.Rectangle,
	interactive: bool,
	over_overlay: bool,
) {
	mouse := rl.GetMousePosition()
	inside := rl.CheckCollisionPointRec(mouse, rect)
	if !interactive || !inside || over_overlay {
		if rl.IsMouseButtonReleased(.RIGHT) {
			app.info_press = false
		}
		return
	}
	if rl.IsMouseButtonPressed(.RIGHT) {
		app.info_press = true
		app.info_press_pos = mouse
		app.info_press_kind = app.hover_kind
		app.info_press_tri = app.hover_tri
		app.info_press_vertex = app.hover_vertex
	}
	if app.info_press && rl.IsMouseButtonReleased(.RIGHT) {
		app.info_press = false
		if app.info_press_kind == .NONE {
			return
		}
		dx := mouse.x - app.info_press_pos.x
		dy := mouse.y - app.info_press_pos.y
		if dx * dx + dy * dy > 25 {
			return
		}
		pin_viewport_info(app, app.info_press_kind, app.info_press_tri, app.info_press_vertex)
	}
}

draw_hover_strip :: proc(app: ^App, rect: rl.Rectangle, jitter: f32) {
	if app.hover_kind == .NONE {
		return
	}
	text := element_summary_text(app, app.hover_kind, app.hover_tri, app.hover_vertex, jitter)
	if text == "" {
		return
	}
	const_h := f32(24)
	bar := rl.Rectangle{rect.x + 8, rect.y + rect.height - const_h - 30, rect.width - 16, const_h}
	rl.DrawRectangleRec(bar, rl.Color{255, 255, 255, 226})
	rl.DrawRectangleLinesEx(bar, 1, rl.Color{190, 196, 206, 220})
	text_buf: [256]u8
	cs := cstr(text, text_buf[:])
	rl.DrawTextEx(ui_font(app), cs, {bar.x + 8, bar.y + 2}, UI_SMALL_TEXT_SIZE, 1, LABEL_TEXT)
}

// Right-click info window content. The lines come from the same builder as the
// hover strip, so panel and strip always agree.
draw_info_content :: proc(app: ^App, rect: rl.Rectangle) {
	jitter := max(app.camera.scene_radius, 0.001) * 2 * DISPLAY_JITTER_FRACTION
	text := element_info_text(
		app,
		app.info_kind,
		app.info_tri,
		app.info_vertex,
		app.info_step,
		app.info_symbol,
		jitter,
	)
	lines := strings.split(text, "\n", context.temp_allocator)
	y := rect.y + 4
	line_buf: [192]u8
	for line in lines {
		if line == "" {
			continue
		}
		cs := cstr(line, line_buf[:])
		rl.DrawTextEx(ui_font(app), cs, {rect.x + 8, y}, UI_SMALL_TEXT_SIZE, 0, ROW_TEXT_COLOR)
		y += f32(UI_SMALL_TEXT_SIZE) + 4
	}
	if y < rect.y + rect.height - 20 {
		hint := "right-click a mesh element to re-pin"
		hint_buf: [64]u8
		rl.DrawTextEx(
			ui_font(app),
			cstr(hint, hint_buf[:]),
			{rect.x + 8, rect.y + rect.height - 22},
			UI_SMALL_TEXT_SIZE,
			0,
			rl.Color{110, 122, 140, 255},
		)
	}
}
