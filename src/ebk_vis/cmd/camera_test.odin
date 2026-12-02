package main

import ct "../../corner_table"

import "core:math"
import "core:math/linalg"
import "core:testing"

vec_close :: proc(a, b: ct.Vec3) -> bool {
	return math.abs(a.x - b.x) < 1e-4 && math.abs(a.y - b.y) < 1e-4 && math.abs(a.z - b.z) < 1e-4
}

view_forward :: proc(c: Camera) -> ct.Vec3 {
	cam := camera3d(c)
	return linalg.normalize(ct.Vec3{cam.target.x - cam.position.x, cam.target.y - cam.position.y, cam.target.z - cam.position.z})
}

@(test)
test_frame_camera_centers_orbit_target :: proc(t: ^testing.T) {
	mesh: ct.Corner_Table
	mesh.pos = make([dynamic]ct.Vec3, 4)
	defer delete(mesh.pos)
	mesh.pos[0] = {-1, 0, -1}
	mesh.pos[1] = {3, 0, -1}
	mesh.pos[2] = {-1, 2, -1}
	mesh.pos[3] = {-1, 0, 3}

	c: Camera
	init_camera(&c)
	frame_camera(&c, &mesh)

	testing.expectf(t, vec_close(c.target, {1, 1, 1}), "orbit target is not the mesh center: %v", c.target)
	cam := camera3d(c)
	testing.expectf(t, vec_close(ct.Vec3{cam.target.x, cam.target.y, cam.target.z}, c.target), "orbit camera does not look at its target")
	testing.expectf(t, linalg.length(camera_pos(c) - c.target) > 1, "orbit camera is too close to frame the mesh")
}

@(test)
test_camera_right_matches_view_direction :: proc(t: ^testing.T) {
	for mode in ([]Camera_Mode{.ORBIT, .FLY}) {
		c: Camera
		init_camera(&c)
		c.mode = mode
		c.yaw = 0.3
		c.pitch = 0.2

		forward := view_forward(c)
		expected := linalg.normalize(linalg.cross(forward, ct.Vec3{0, 1, 0}))
		right := camera_right(c)
		testing.expectf(t, vec_close(right, expected),
			"%v camera right %v does not match screen right %v", mode, right, expected)
	}
}

@(test)
test_frame_camera_handles_large_offset_meshes :: proc(t: ^testing.T) {
	mesh: ct.Corner_Table
	mesh.pos = make([dynamic]ct.Vec3, 2)
	defer delete(mesh.pos)
	mesh.pos[0] = {1e6 - 4e5, -2e6, 3e6}
	mesh.pos[1] = {1e6 + 4e5, -2e6 + 2e5, 3e6 + 2e5}

	c: Camera
	init_camera(&c)
	frame_camera(&c, &mesh, 0.4)

	testing.expectf(t, vec_close(c.target, {1e6, -2e6 + 1e5, 3e6 + 1e5}),
		"large-mesh target is wrong: %v", c.target)
	testing.expectf(t, c.scene_radius > 3e5, "scene radius was not recorded: %v", c.scene_radius)
	testing.expectf(t, c.dist > c.scene_radius, "camera is inside the large mesh: %v", c.dist)
	testing.expectf(t, !math.is_nan(c.dist) && c.dist < 1e9, "camera distance is invalid: %v", c.dist)

	near, far := camera_clip_planes(c)
	testing.expectf(t, near > 0 && near < far && far > c.dist,
		"clip planes do not contain the large mesh: near %v far %v dist %v", near, far, c.dist)
}

@(test)
test_fit_distance_uses_narrow_viewport_axis :: proc(t: ^testing.T) {
	wide := fit_distance(10, 2.0)
	tall := fit_distance(10, 0.4)
	testing.expectf(t, tall > wide, "a tall viewport needs more distance: wide %v tall %v", wide, tall)
}

@(test)
test_frame_margin_covers_replay_jitter :: proc(t: ^testing.T) {
	// A vertex can move by the per-axis jitter on all three axes at once.
	max_offset := 2 * DISPLAY_JITTER_FRACTION
	max_radius := 1 + math.sqrt(f32(3)) * max_offset
	testing.expectf(t, FRAME_MARGIN >= max_radius,
		"Fit can clip jittered vertices: margin %v, needed %v", FRAME_MARGIN, max_radius)
}

@(test)
test_toggle_camera_mode_preserves_view :: proc(t: ^testing.T) {
	c: Camera
	init_camera(&c)
	c.target = {2, -1, 4}
	c.dist = 9

	before_pos := camera_pos(c)
	before_forward := view_forward(c)
	toggle_camera_mode(&c)
	testing.expectf(t, c.mode == .FLY, "toggle did not enter fly mode")
	testing.expectf(t, vec_close(camera_pos(c), before_pos), "toggling to fly moved the camera")
	testing.expectf(t, linalg.dot(before_forward, view_forward(c)) > 0.999, "toggling to fly changed the view direction")

	toggle_camera_mode(&c)
	testing.expectf(t, c.mode == .ORBIT, "toggle did not return to orbit mode")
	testing.expectf(t, vec_close(camera_pos(c), before_pos), "toggling back to orbit moved the camera")
	testing.expectf(t, linalg.dot(before_forward, view_forward(c)) > 0.999, "toggling back to orbit changed the view direction")
}
