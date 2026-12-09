package main

import ct "../corner_table"

import "core:math/linalg"
import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

/*
Wrap & Zip connectivity cues.

Each FREE marker is stored on the corner opposite its edge, like the decoder's
`op` table. The arrow sits inside the face, parallel to the edge: FREE_LEFT
points clockwise and FREE_RIGHT counter-clockwise, seen from the front.
*/
draw_free_arrows :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, jitter: f32) {
	if mesh == nil ||
	   pb == nil ||
	   pb.mode != .DECOMPRESS ||
	   pb.decoder != .WRAP_AND_ZIP {
		return
	}
	if pb.phase == .GEOMETRY || pb.finished {
		return
	}
	for triangle in 0 ..< len(mesh.c2v) / 3 {
		if !visible_triangle(pb, triangle) {
			continue
		}
		for i in 0 ..< 3 {
			corner := triangle * 3 + i
			marker := corner_free_marker(pb, corner)
			if marker == 0 {
				continue
			}
			draw_free_arrow(app, pb, mesh, corner, marker, jitter)
		}
		// The first triangle of a boundary component has no FREE marker on its
		// base edge, yet that edge is the starting gate. Mark it blue so the
		// entry edge is as readable as the later gates.
		if triangle_is_initial(pb, triangle) {
			tip := triangle * 3
			component := triangle_component(pb, triangle)
			current := component < 0 ||
				pb.current_component < 0 ||
				component == pb.current_component
			if current && corner_free_marker(pb, tip) == 0 {
				draw_free_arrow(app, pb, mesh, tip, 2, jitter)
			}
		}
	}
}

@(private)
draw_free_arrow :: proc(
	app: ^App,
	pb: ^Playback,
	mesh: ^ct.Corner_Table,
	corner: int,
	marker: u8,
	jitter: f32,
) {
	cam_pos := camera_pos(app.camera)
	c := ct.Corner(corner)
	tip := wrap_corner_position(pb, mesh, int(c), jitter)
	p1 := wrap_corner_position(pb, mesh, int(ct.next(c)), jitter)
	p2 := wrap_corner_position(pb, mesh, int(ct.prev(c)), jitter)
	center := (tip + p1 + p2) / 3

	edge := p1 - p2
	edge_len := linalg.length(edge)
	if edge_len < 0.0001 {
		return
	}
	// CCW (front-face winding) is next(c) -> prev(c); CW is the reverse.
	direction := edge / edge_len
	if marker == 2 {
		direction = -direction
	}
	normal := linalg.cross(p1 - tip, p2 - tip)
	normal_len := linalg.length(normal)
	if normal_len < 0.000001 {
		normal = ct.Vec3{0, 1, 0}
		normal_len = 1
	}
	normal = normal / normal_len
	// Keep the lift on the side the camera sees; otherwise the arrow can sink
	// behind the face at some orbit angles.
	if linalg.dot(normal, cam_pos - center) < 0 {
		normal = -normal
	}
	inward := linalg.cross(normal, direction)
	edge_mid := (p1 + p2) * 0.5
	if linalg.dot(inward, center - edge_mid) < 0 {
		inward = -inward
	}
	inward_len := linalg.length(inward)
	if inward_len < 0.000001 {
		return
	}
	inward = inward / inward_len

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

	tail := mid - direction * (arrow_len * 0.5)
	head_base := mid + direction * (shaft_len - arrow_len * 0.5)
	head_tip := head_base + direction * head_len
	tail_l := tail - inward * shaft_half_width
	tail_r := tail + inward * shaft_half_width
	hb_l := head_base - inward * shaft_half_width
	hb_r := head_base + inward * shaft_half_width

	color := FREE_LEFT_COLOR if marker == 1 else FREE_RIGHT_COLOR
	// A quad gives the shaft a consistent width; 3D line width is not reliable
	// on every GL backend.
	rl.DrawTriangle3D(tail_l, tail_r, hb_r, color)
	rl.DrawTriangle3D(tail_l, hb_r, hb_l, color)
	rl.DrawTriangle3D(tail_r, tail_l, hb_l, color)
	rl.DrawTriangle3D(tail_r, hb_l, hb_r, color)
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
draw_zip_flash :: proc(app: ^App, pb: ^Playback, mesh: ^ct.Corner_Table, jitter: f32) {
	if mesh == nil ||
	   pb == nil ||
	   pb.mode != .DECOMPRESS ||
	   pb.decoder != .WRAP_AND_ZIP {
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
		triangle := corner / 3
		if triangle == drawn || !visible_triangle(pb, triangle) {
			continue
		}
		drawn = triangle
		a, b, c, ok := triangle_positions(pb, mesh, triangle, jitter)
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
