package main

import vis "../"
import ct "../../corner_table"

import "core:fmt"
import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

FOVY :: f32(45)
// Leave a little room around the bounding sphere instead of touching the edge.
FRAME_MARGIN :: f32(1.12)

FACE_COLOR :: rl.Color{64, 104, 168, 255}
EDGE_COLOR :: rl.Color{170, 195, 225, 255}
BACK_COLOR :: rl.Color{28, 36, 52, 255}
HILITE_FACE :: rl.Color{255, 205, 64, 255}
HILITE_EDGE :: rl.Color{255, 235, 120, 255}
VERTEX_COLOR :: rl.Color{90, 235, 180, 255}
CORNER_COLOR :: rl.Color{255, 120, 190, 255}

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

update_camera :: proc(c: ^Camera, viewport: rl.Rectangle, keys_ok: bool) {
	mouse := rl.GetMousePosition()
	delta := rl.GetMouseDelta()
	wheel := rl.GetMouseWheelMove()
	if rl.CheckCollisionPointRec(mouse, viewport) {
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

draw_viewport_content :: proc(app: ^App, rect: rl.Rectangle) {
	r := current_result(app)
	if r == nil {
		rl.DrawRectangleRec(rect, BACK_COLOR)
		text := "No mesh yet. Run compression and both decoders first."
		text_buf: [128]u8
		rl.DrawTextEx(ui_font(app), cstr(text, text_buf[:]), {rect.x + 14, rect.y + 14}, UI_TEXT_SIZE, 1, rl.WHITE)
		return
	}

	update_camera(&app.camera, rect, !app.path_edit && !app.output_edit && !app.event_focus)
	rl.DrawRectangleRec(rect, BACK_COLOR)
	rl.BeginScissorMode(i32(rect.x), i32(rect.y), i32(rect.width), i32(rect.height))
	defer rl.EndScissorMode()

	cam := camera3d(app.camera)
	near, far := camera_clip_planes(app.camera)
	aspect := max(rect.width, 1) / max(rect.height, 1)

	// Render into the floating viewport instead of the whole window. Raylib's
	// BeginMode3D always uses the window aspect, so the projection is replaced
	// explicitly with one matching the panel.
	win_h := f32(rl.GetScreenHeight())
	rlgl.SetClipPlanes(f64(near), f64(far))
	rlgl.Viewport(i32(rect.x), i32(win_h - rect.y - rect.height), i32(rect.width), i32(rect.height))
	rl.BeginMode3D(cam)
	rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))

	view_dist := max(linalg.length(camera_pos(app.camera) - app.camera.target), 0.1)
	rl.DrawGrid(20, max(view_dist * 0.18, 0.25))

	n_tri := len(r.mesh.c2v) / 3
	for ti in 0 ..< n_tri {
		if !vis.visible_triangle(&app.playback_state, ti) {
			continue
		}
		a, b, c, ok := triangle_positions(&r.mesh, ti)
		if !ok {
			continue
		}

		current := ti == app.playback_state.current_triangle
		face := FACE_COLOR
		if app.op_colors {
			if color, has := operation_color(vis.operation_symbol(&app.playback_state, ti)); has {
				face = color
			}
		}
		a2, b2, c2 := shrink_triangle(a, b, c, 0.96)
		rl.DrawTriangle3D(a2, b2, c2, current ? HILITE_FACE : face)

		edge := current ? HILITE_EDGE : EDGE_COLOR
		rl.DrawLine3D(a, b, edge)
		rl.DrawLine3D(b, c, edge)
		rl.DrawLine3D(c, a, edge)
	}

	dot_radius := max(view_dist * 0.012, 0.015)
	pb := &app.playback_state
	if pb.current_vertex >= 0 && pb.current_vertex < len(r.mesh.pos) {
		rl.DrawSphere(r.mesh.pos[pb.current_vertex], dot_radius, VERTEX_COLOR)
	}
	if pb.current_corner >= 0 && pb.current_corner < len(r.mesh.c2v) {
		v := r.mesh.c2v[pb.current_corner]
		if int(v) >= 0 && int(v) < len(r.mesh.pos) {
			rl.DrawSphere(r.mesh.pos[v], dot_radius * 0.75, CORNER_COLOR)
		}
	}

	rl.EndMode3D()
	rlgl.Viewport(0, 0, i32(rl.GetScreenWidth()), i32(rl.GetScreenHeight()))
	rlgl.SetClipPlanes(0.05, 4000.0)

	info := fmt.tprintf(
		"step %d/%d   triangle %d/%d   symbol %c",
		max(pb.current_step, 0),
		max(n_tri - 1, 0),
		max(pb.current_triangle, 0),
		max(n_tri - 1, 0),
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
	)
	info_buf: [256]u8
	rl.DrawTextEx(ui_font(app), cstr(info, info_buf[:]), {rect.x + 12, rect.y + 10}, UI_TEXT_SIZE, 1, rl.WHITE)
	hint := "orbit: drag | pan: right-drag | zoom: wheel | arrows: orbit | R: reset" if app.camera.mode == .ORBIT && !app.event_focus else
		"events: up/down navigate | click viewport to release focus" if app.event_focus else
		"fly: WASD/QE | look: drag | speed: wheel | Shift: fast | R: reset"
	hint_buf: [256]u8
	rl.DrawTextEx(ui_font(app), cstr(hint, hint_buf[:]), {rect.x + 12, rect.y + rect.height - 28}, UI_SMALL_TEXT_SIZE, 1, rl.Color{190, 200, 215, 255})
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

triangle_positions :: proc(t: ^ct.Corner_Table, ti: int) -> (a, b, c: ct.Vec3, ok: bool) {
	c0 := 3 * ti
	if c0 + 2 >= len(t.c2v) {
		return
	}
	va, vb, vc := t.c2v[c0], t.c2v[c0 + 1], t.c2v[c0 + 2]
	if int(va) < 0 || int(vb) < 0 || int(vc) < 0 ||
	   int(va) >= len(t.pos) || int(vb) >= len(t.pos) || int(vc) >= len(t.pos) {
		return
	}
	return t.pos[va], t.pos[vb], t.pos[vc], true
}

shrink_triangle :: proc(a, b, c: ct.Vec3, k: f32) -> (ct.Vec3, ct.Vec3, ct.Vec3) {
	mid := (a + b + c) / 3
	return mid + (a - mid) * k, mid + (b - mid) * k, mid + (c - mid) * k
}
