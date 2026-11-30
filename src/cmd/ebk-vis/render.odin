package visualizer

import ct "../../pkg/corner_table"
import rr "../../pkg/runner"

import "core:fmt"
import "core:math"
import "core:math/linalg"
import rl "vendor:raylib"

FOVY :: f32(45)

FACE_COLOR :: rl.Color{64, 104, 168, 255}
EDGE_COLOR :: rl.Color{170, 195, 225, 255}
BACK_COLOR :: rl.Color{28, 36, 52, 255}
HILITE_FACE :: rl.Color{255, 205, 64, 255}
HILITE_EDGE :: rl.Color{255, 235, 120, 255}
VERTEX_COLOR :: rl.Color{90, 235, 180, 255}
CORNER_COLOR :: rl.Color{255, 120, 190, 255}
GRID_COLOR :: rl.Color{50, 62, 80, 255}

Orbit :: struct {
	target:     ct.Vec3,
	yaw:        f32,
	pitch:      f32,
	dist:       f32,
}

init_orbit :: proc(o: ^Orbit) {
	o^ = {
		yaw   = 0.55,
		pitch = 0.42,
		dist  = 6,
	}
}

orbit_dir :: proc(o: Orbit) -> ct.Vec3 {
	return {
		math.cos(o.pitch) * math.sin(o.yaw),
		math.sin(o.pitch),
		math.cos(o.pitch) * math.cos(o.yaw),
	}
}

to_camera :: proc(o: Orbit) -> rl.Camera3D {
	return {
		position = o.target + orbit_dir(o) * o.dist,
		target   = o.target,
		up       = {0, 1, 0},
		fovy     = FOVY,
		projection = .PERSPECTIVE,
	}
}

frame_mesh :: proc(o: ^Orbit, t: ^ct.Corner_Table) {
	lo := ct.Vec3{math.F32_MAX, math.F32_MAX, math.F32_MAX}
	hi := -lo

	for c in t.c2v {
		v := int(c)
		if v < 0 || v >= len(t.pos) {
			continue
		}
		p := t.pos[v]
		for i in 0 ..< 3 {
			lo[i] = min(lo[i], p[i])
			hi[i] = max(hi[i], p[i])
		}
	}

	if lo.x > hi.x {
		init_orbit(o)
		return
	}

	o.target = (lo + hi) / 2
	radius := max(linalg.length(hi - lo) / 2, 0.001)
	o.dist = 1.45 * radius / math.tan(FOVY * math.RAD_PER_DEG / 2)
	o.yaw = 0.55
	o.pitch = 0.42
}

update_orbit :: proc(o: ^Orbit, viewport: rl.Rectangle, keys_ok: bool) {
	mouse := rl.GetMousePosition()
	if rl.CheckCollisionPointRec(mouse, viewport) {
		if rl.IsMouseButtonDown(.LEFT) {
			d := rl.GetMouseDelta()
			o.yaw -= d.x * 0.008
			o.pitch += d.y * 0.008
		}
		o.dist *= math.pow(f32(0.9), rl.GetMouseWheelMove())
	}

	if keys_ok {
		dt := rl.GetFrameTime()
		if rl.IsKeyDown(.LEFT) {
			o.yaw -= 1.5 * dt
		}
		if rl.IsKeyDown(.RIGHT) {
			o.yaw += 1.5 * dt
		}
		if rl.IsKeyDown(.UP) {
			o.pitch += 1.5 * dt
		}
		if rl.IsKeyDown(.DOWN) {
			o.pitch -= 1.5 * dt
		}
	}

	o.pitch = clamp(o.pitch, -1.55, 1.55)
	o.dist = max(o.dist, 0.01)
}

draw_mesh :: proc(
	t: ^ct.Corner_Table,
	pb: ^Playback,
	o: Orbit,
	viewport: rl.Rectangle,
) {
	rl.DrawRectangleRec(viewport, BACK_COLOR)

	x := i32(viewport.x)
	y := i32(viewport.y)
	w := i32(viewport.width)
	h := i32(viewport.height)
	rl.BeginScissorMode(x, y, w, h)
	defer rl.EndScissorMode()

	cam := to_camera(o)
	rl.BeginMode3D(cam)

	scale := max(o.dist * 0.18, 0.25)
	rl.DrawGrid(20, scale)

	n_tri := len(t.c2v) / 3
	for ti in 0 ..< n_tri {
		if !visible_triangle(pb, ti) {
			continue
		}
		a, b, c, ok := triangle_positions(t, ti)
		if !ok {
			continue
		}

		current := ti == pb.current_triangle
		a2, b2, c2 := shrink_triangle(a, b, c, 0.96)
		rl.DrawTriangle3D(a2, b2, c2, current ? HILITE_FACE : FACE_COLOR)

		edge := current ? HILITE_EDGE : EDGE_COLOR
		rl.DrawLine3D(a, b, edge)
		rl.DrawLine3D(b, c, edge)
		rl.DrawLine3D(c, a, edge)
	}

	dot_radius := max(o.dist * 0.012, 0.015)
	if pb.current_vertex >= 0 && pb.current_vertex < len(t.pos) {
		rl.DrawSphere(t.pos[pb.current_vertex], dot_radius, VERTEX_COLOR)
	}
	if pb.current_corner >= 0 && pb.current_corner < len(t.c2v) {
		v := t.c2v[pb.current_corner]
		if int(v) >= 0 && int(v) < len(t.pos) {
			rl.DrawSphere(t.pos[v], dot_radius * 0.75, CORNER_COLOR)
		}
	}

	rl.EndMode3D()

	buf: [320]u8
	used := 0
	append_text(buf[:], &used, fmt_triangle_info(pb, n_tri))
	rl.DrawTextEx(rl.GetFontDefault(), to_cstr(buf[:]), {viewport.x + 12, viewport.y + 10}, 16, 1, rl.WHITE)
	rl.DrawTextEx(
		rl.GetFontDefault(),
		"drag: orbit | wheel: zoom | arrows: orbit | R: reset",
		{viewport.x + 12, viewport.y + viewport.height - 26},
		14,
		1,
		rl.Color{190, 200, 215, 255},
	)
}

triangle_positions :: proc(
	t: ^ct.Corner_Table,
	ti: int,
) -> (a, b, c: ct.Vec3, ok: bool) {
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

fmt_triangle_info :: proc(pb: ^Playback, n_tri: int) -> string {
	return fmt.tprintf(
		"step %d/%d   triangle %d/%d   symbol %c   vertex %d",
		max(pb.current_step, 0),
		max(n_tri - 1, 0),
		max(pb.current_triangle, 0),
		max(n_tri - 1, 0),
		pb.current_symbol == 0 ? '?' : rune(pb.current_symbol),
		max(pb.current_vertex, 0),
	)
}
