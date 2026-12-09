package main

import ct "../corner_table"

import "core:math"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

draw_viewport :: proc(app: ^App, rect: rl.Rectangle) {
	rl.DrawRectangleRec(rect, VIEWPORT_BG)
	r := current_result(app)
	if r == nil {
		text := "No mesh yet. Run a mesh from Settings."
		buf: [128]u8
		rl.DrawTextEx(ui_font(app), cstr(text, buf[:]), {rect.x + 14, rect.y + 14}, UI_TEXT_SIZE, 1, PANEL_TEXT)
		return
	}

	update_camera(&app.camera, rect, !app.path_edit && !app.output_edit, true)

	cam := camera3d(app.camera)
	near, far := camera_clip_planes(app.camera)
	aspect := max(rect.width, 1) / max(rect.height, 1)
	win_h := f32(rl.GetScreenHeight())

	rl.BeginScissorMode(i32(rect.x), i32(rect.y), i32(rect.width), i32(rect.height))
	defer rl.EndScissorMode()

	// Raylib's BeginMode3D uses the window aspect; replace the projection so
	// the mesh is not stretched inside the panel.
	rlgl.SetClipPlanes(f64(near), f64(far))
	rlgl.Viewport(
		i32(rect.x),
		i32(win_h - rect.y - rect.height),
		i32(rect.width),
		i32(rect.height),
	)
	rl.BeginMode3D(cam)
	rlgl.SetMatrixProjection(rl.MatrixPerspective(FOVY * math.RAD_PER_DEG, aspect, near, far))
	draw_mesh(&r.mesh)
	rl.EndMode3D()
	rlgl.Viewport(0, 0, i32(rl.GetScreenWidth()), i32(rl.GetScreenHeight()))
	rlgl.SetClipPlanes(0.05, 4000.0)
}

draw_mesh :: proc(mesh: ^ct.Corner_Table) {
	if mesh == nil {
		return
	}
	triangles := len(mesh.c2v) / 3

	for triangle in 0 ..< triangles {
		c0 := triangle * 3
		a := mesh.pos[mesh.c2v[c0 + 0]]
		b := mesh.pos[mesh.c2v[c0 + 1]]
		c := mesh.pos[mesh.c2v[c0 + 2]]
		rl.DrawTriangle3D(a, b, c, FACE_COLOR)
	}

	// Edges in a second pass so later faces cannot cover them.
	for triangle in 0 ..< triangles {
		for i in 0 ..< 3 {
			corner := triangle * 3 + i
			next := triangle * 3 + (i + 1) % 3
			a := mesh.pos[mesh.c2v[corner]]
			b := mesh.pos[mesh.c2v[next]]
			boundary := corner < len(mesh.op) && mesh.op[corner] < 0
			color := BOUNDARY_EDGE if boundary else EDGE_COLOR
			rl.DrawLine3D(a, b, color)
		}
	}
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
