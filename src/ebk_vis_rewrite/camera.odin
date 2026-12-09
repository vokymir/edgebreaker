package main

import ct "../corner_table"

import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"

FOVY :: f32(45)
FRAME_MARGIN :: f32(1.3)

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

// Orbit looks along -dir; fly stores the view direction in the same field.
camera_forward :: proc(c: Camera) -> ct.Vec3 {
	return camera_dir(c) if c.mode == .FLY else -camera_dir(c)
}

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

// Flip the direction and reposition the target so both camera modes keep the
// same eye and view direction through the switch.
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
	c.pos = c.target + camera_dir(c^) * c.dist if c.mode == .ORBIT else c.target - camera_dir(c^) * c.dist
}

camera_clip_planes :: proc(c: Camera) -> (near, far: f32) {
	view_dist := max(linalg.length(camera_pos(c) - c.target), 0.001)
	radius := max(c.scene_radius, 0.001)
	near = max(min(view_dist * 0.01, radius * 0.5), 0.001)
	far = max(view_dist + radius * 4, view_dist * 2)
	return
}

update_camera :: proc(c: ^Camera, viewport: rl.Rectangle, keys_ok: bool, mouse_ok := true) {
	mouse := rl.GetMousePosition()
	delta := rl.GetMouseDelta()
	wheel := rl.GetMouseWheelMove()
	if mouse_ok && rl.CheckCollisionPointRec(mouse, viewport) {
		if c.mode == .ORBIT {
			if rl.IsMouseButtonDown(.LEFT) {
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

/*
Focus helpers used by pick and table double-click. They move the camera target
without touching playback, so replay stays where the user left it.
*/
focus_camera_on_point :: proc(app: ^App, point: ct.Vec3, radius: f32) {
	c := &app.camera
	c.target = point
	dist := max(fit_distance(max(radius, c.scene_radius * 0.12, 0.05), viewport_aspect(app)), 0.02)
	if c.mode == .ORBIT {
		c.dist = dist
	} else {
		c.pos = point - camera_forward(c^) * dist
	}
}

focus_vertex :: proc(app: ^App, vertex: int) {
	mesh := current_result_mesh(app)
	if mesh == nil || vertex < 0 || vertex >= len(mesh.pos) {
		return
	}
	focus_camera_on_point(app, mesh.pos[vertex], app.camera.scene_radius * 0.2)
	app.pinned_vertex = vertex
}

focus_corner :: proc(app: ^App, corner: int) {
	mesh := current_result_mesh(app)
	if mesh == nil || corner < 0 || corner >= len(mesh.c2v) {
		return
	}
	focus_vertex(app, int(mesh.c2v[corner]))
}

focus_triangle :: proc(app: ^App, triangle: int) {
	mesh := current_result_mesh(app)
	if mesh == nil || triangle < 0 || triangle * 3 + 2 >= len(mesh.c2v) {
		return
	}
	c0 := triangle * 3
	center := (
		(mesh.pos[mesh.c2v[c0 + 0]] +
				mesh.pos[mesh.c2v[c0 + 1]] +
				mesh.pos[mesh.c2v[c0 + 2]]) /
			3
	)
	focus_camera_on_point(app, center, app.camera.scene_radius * 0.22)
	app.pinned_triangle = triangle
}

focus_step_triangle :: proc(app: ^App, step: int) {
	if step < 0 || step >= len(app.replay.tri_of_step) {
		return
	}
	focus_triangle(app, app.replay.tri_of_step[step])
}
