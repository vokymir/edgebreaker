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
